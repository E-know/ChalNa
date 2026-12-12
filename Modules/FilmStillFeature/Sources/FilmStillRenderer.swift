import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UIKit

public enum FilmStillFormat: String, CaseIterable, Sendable {
    case story, feed

    public var width: Int { 1080 }
    public var height: Int { self == .story ? 1920 : 1350 }
}

/// 날짜와 자막까지 합성된 영상에서 한 장을 꺼낸다. 원본 클립이나 편집 세션은 필요 없다.
public actor FilmStillRenderer {
    private let asset: AVURLAsset
    private var videoRange: CMTimeRange?
    private var stripFrames: [Double: CGImage] = [:]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    public init(url: URL) {
        asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }

    public func duration() async throws -> Double {
        try await playableRange().duration.seconds
    }

    public func jpeg(at seconds: Double, format: FilmStillFormat) async throws -> Data {
        guard seconds.isFinite else { throw CocoaError(.fileReadInvalidFileName) }
        let range = try await playableRange()
        let decoder = FrameDecoder(asset: asset, maximumSize: CGSize(width: 1080, height: 1920))
        let frame = try await decoder.image(at: seconds, in: range)
        let data = try autoreleasepool {
            let image = compose(CIImage(cgImage: frame), format: format)
            return try encode(image, quality: 0.95)
        }
        try Task.checkCancellation()
        return data
    }

    func stripJPEG(_ strip: FilmStripSelection, format: FilmStillFormat) async throws -> Data {
        try Task.checkCancellation()
        guard strip.frames.count == 3, strip.frames.allSatisfy({
            $0.seconds.isFinite && $0.position.isFinite && (0...1).contains($0.position)
        }) else { throw CocoaError(.coderInvalidValue) }

        // 새 구도·인화지·비율에서 같은 장면을 다시 디코딩하지 않는다.
        // 선택에서 빠진 시각은 다음 디코딩 전에 해제한다. 같은 시각의 두 칸도 한 장만 보관한다.
        let times = Set(strip.frames.map(\.seconds))
        var frames = stripFrames.filter { times.contains($0.key) }
        stripFrames = frames
        if frames.count < times.count {
            let range = try await playableRange()
            let decoder = FrameDecoder(asset: asset, maximumSize: CGSize(width: 1080, height: 1920))
            for selection in strip.frames where frames[selection.seconds] == nil {
                let image = try await decoder.image(at: selection.seconds, in: range)
                try Task.checkCancellation()
                frames[selection.seconds] = image
                stripFrames = frames
            }
        }

        let data = try autoreleasepool {
            let geometry = FilmStripGeometry(format: format)
            let canvas = CGRect(x: 0, y: 0, width: format.width, height: format.height)
            let paper = CIColor(cgColor: UIColor(strip.paper.color).cgColor)
            var output = CIImage(color: paper).cropped(to: canvas)
            for (index, selection) in strip.frames.enumerated() {
                try Task.checkCancellation()
                guard let frame = frames[selection.seconds] else { throw CocoaError(.fileReadCorruptFile) }
                let source = CIImage(cgImage: frame)
                let rect = geometry.rect(for: index)
                // 편집기는 좌상단, Core Image는 좌하단이 원점이다. 위치 0이면 영상 위쪽을 남긴다.
                let cell = CGRect(x: rect.minX, y: canvas.height - rect.maxY, width: rect.width, height: rect.height)
                let scale = max(cell.width / source.extent.width, cell.height / source.extent.height)
                let overflow = source.extent.height * scale - cell.height
                let transform = CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale,
                    tx: cell.midX - source.extent.midX * scale,
                    ty: cell.minY - overflow * CGFloat(1 - selection.position)
                )
                let row = source.clampedToExtent()
                    .transformed(by: transform, highQualityDownsample: true)
                    .cropped(to: cell)
                output = row.composited(over: output)
            }
            return try encode(output.cropped(to: canvas), quality: 0.95)
        }
        try Task.checkCancellation()
        return data
    }

    public func thumbnails(count: Int) async throws -> [Data] {
        try Task.checkCancellation()
        guard count > 0 else { return [] }
        let range = try await playableRange()
        let decoder = FrameDecoder(asset: asset, maximumSize: CGSize(width: 144, height: 256))
        var images: [Data] = []
        for index in 0..<count {
            let seconds = range.duration.seconds * (Double(index) + 0.5) / Double(count)
            let frame = try await decoder.image(at: seconds, in: range)
            // 타임라인에는 작은 JPEG만 남긴다. 디코딩한 프레임을 배열에 모으지 않는다.
            images.append(try autoreleasepool { try encode(CIImage(cgImage: frame), quality: 0.75) })
        }
        try Task.checkCancellation()
        return images
    }

    private func playableRange() async throws -> CMTimeRange {
        try Task.checkCancellation()
        if let videoRange { return videoRange }
        guard asset.url.isFileURL, try await asset.load(.isPlayable),
              let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw CocoaError(.fileReadCorruptFile) }
        // 오디오가 더 길어도 마지막 선택 지점은 영상 트랙 안에 있어야 한다.
        let range = try await track.load(.timeRange)
        try Task.checkCancellation()
        guard range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else {
            throw CocoaError(.fileReadCorruptFile)
        }
        videoRange = range
        return range
    }

    private func compose(_ source: CIImage, format: FilmStillFormat) -> CIImage {
        let canvas = CGRect(x: 0, y: 0, width: format.width, height: format.height)
        let scaleX = canvas.width / source.extent.width
        let scaleY = canvas.height / source.extent.height
        func centered(_ scale: CGFloat) -> CGAffineTransform {
            CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                              tx: canvas.midX - source.extent.midX * scale,
                              ty: canvas.midY - source.extent.midY * scale)
        }

        // 가장자리 픽셀을 연장해 확대나 블러가 모서리를 검게 만들지 않도록 한다.
        let expanded = source.clampedToExtent()
        let fit = centered(min(scaleX, scaleY))
        let bounds = source.extent.applying(fit).integral.intersection(canvas)
        let foreground = expanded.transformed(by: fit, highQualityDownsample: true).cropped(to: bounds)
        guard bounds != canvas else { return foreground }
        let background = expanded.transformed(by: centered(max(scaleX, scaleY)))
            .applyingGaussianBlur(sigma: 40)
            .cropped(to: canvas)
        return foreground.composited(over: background).cropped(to: canvas)
    }

    private func encode(_ image: CIImage, quality: Double) throws -> Data {
        let key = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let data = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [key: quality])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

/// 요청마다 독립적인 생성기를 쓴다. 설정은 초기화 후 바꾸지 않고, 순차 추출 도중
/// 다른 스레드에서 실행할 수 있는 유일한 작업은 해당 요청의 취소다.
private struct FrameDecoder: @unchecked Sendable {
    private let generator: AVAssetImageGenerator

    init(asset: AVAsset, maximumSize: CGSize) {
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
    }

    func image(at seconds: Double, in range: CMTimeRange) async throws -> CGImage {
        // 영상 구간의 끝은 포함되지 않는다. 끝점에서는 마지막 프레임 안쪽을 요청한다.
        let scale = max(60_000, range.duration.timescale)
        let last = max(.zero, range.duration - CMTime(value: 1, timescale: scale))
        let offset = CMTime(seconds: min(max(seconds, 0), range.duration.seconds), preferredTimescale: scale)
        let time = range.start + min(offset, last)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do {
                let result = try await generator.image(at: time)
                try Task.checkCancellation()
                return result.image
            } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
    }
}
