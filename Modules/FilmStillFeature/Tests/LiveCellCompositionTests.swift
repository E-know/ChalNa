import AVFoundation
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

/// 라이브 포토카드 칸의 색감 합성(`LiveCellPlayerView.gradedComposition`). 아이폰 Live Photo 쌍 영상은 가로로 기록하고
/// `preferredTransform` 으로 세우므로, 합성을 거쳐도 회전이 적용된 채로 나와야 칸에 바로 선다.
@Suite(.serialized)
struct LiveCellCompositionTests {
    /// 기록은 가로 320×180(왼쪽 빨강, 오른쪽 파랑), 재생은 90° 돌린 세로 180×320 인 영상.
    private static func rotatedMovie() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let width = 320, height = 180
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        for index in 0..<15 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let frame = try #require(buffer)
            CVPixelBufferLockBaseAddress(frame, [])
            let base = try #require(CVPixelBufferGetBaseAddress(frame)).assumingMemoryBound(to: UInt32.self)
            let row = CVPixelBufferGetBytesPerRow(frame) / 4
            for y in 0..<height {
                for x in 0..<width {
                    // BGRA little-endian: 0xAARRGGBB
                    base[y * row + x] = x < width / 2 ? 0xFFE0_2020 : 0xFF20_20E0
                }
            }
            CVPixelBufferUnlockBaseAddress(frame, [])
            try #require(adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }

    private static func frame(_ asset: AVAsset, composition: AVVideoComposition?) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.videoComposition = composition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(value: 5, timescale: 30)).image
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [Int] {
        var rgba = [UInt8](repeating: 0, count: 4)
        guard let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return rgba.prefix(3).map(Int.init)
    }

    @Test func rotatedLivePhotoStaysUprightThroughTheGrade() async throws {
        let url = try await Self.rotatedMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let reference = try await Self.frame(asset, composition: nil)
        #expect(reference.width == 180 && reference.height == 320)

        let original = try await LiveCellPlayerView.gradedComposition(asset) { FilmGrade() }
        let graded = try await Self.frame(asset, composition: original)
        #expect(graded.width == reference.width && graded.height == reference.height)
        // 위·아래 끝의 색이 회전을 적용한 화면과 같다(돌지 않았으면 왼쪽·오른쪽으로 갈린다).
        for point in [(90, 20), (90, 300), (20, 100), (160, 220)] {
            let expected = Self.pixel(reference, x: point.0, y: point.1)
            let actual = Self.pixel(graded, x: point.0, y: point.1)
            #expect(zip(expected, actual).allSatisfy { abs($0 - $1) <= 12 }, "\(point): \(expected) → \(actual)")
        }
    }

    @Test func gradeIsReadForEveryFrame() async throws {
        let url = try await Self.rotatedMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let silver = try await LiveCellPlayerView.gradedComposition(asset) { FilmGrade(style: .silver) }
        let image = try await Self.frame(asset, composition: silver)
        // 흑백 색감은 빨강·파랑 칸을 회색으로 만든다.
        for point in [(90, 20), (90, 300)] {
            let rgb = Self.pixel(image, x: point.0, y: point.1)
            #expect(rgb.count == 3 && (rgb.max()! - rgb.min()!) <= 24, "\(point): \(rgb)")
        }
    }
}
