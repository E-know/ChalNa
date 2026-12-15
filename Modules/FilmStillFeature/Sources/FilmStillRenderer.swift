import AVFoundation
import CoreImage
import Foundation
import Models
import UIKit

public enum FilmStillFormat: String, CaseIterable, Sendable {
    case story, feed

    public var width: Int { 1080 }
    public var height: Int { self == .story ? 1920 : 1350 }
}

/// 완성한 영상과 선택한 사진이 색감, 구도, 표지, JPEG 처리를 공유한다.
public actor FilmStillRenderer {
    enum Input {
        case movie(AVURLAsset)
        case photos(PrintPhotoSet)
    }

    private(set) var input: Input
    private var video: StillVideo?
    private var rawFrames: [Double: CGImage] = [:]
    let context = CIContext(options: [.cacheIntermediates: false])
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// 움직이는 인화의 임시 파일. 편집기를 닫아 렌더러가 해제되면 함께 지운다.
    let motionDirectory = MotionPrintFiles.sessionDirectory()
    var motionRequestDirectory: URL?

    deinit {
        try? FileManager.default.removeItem(at: motionDirectory)
    }

    public init(url: URL) {
        input = .movie(AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
    }

    init(photos: PrintPhotoSet) {
        input = .photos(photos)
    }

    /// 편집기에서 사진 묶음을 바꾸면 새 묶음으로 바꾼다. 늦게 도착한 옛 묶음은 받지 않는다.
    func update(photos: PrintPhotoSet) {
        guard case let .photos(current) = input, current.id == photos.id, photos.revision > current.revision
        else { return }
        input = .photos(photos)
    }

    public func duration() async throws -> Double {
        try Task.checkCancellation()
        if case .photos = input { return 0 }
        return try await playableVideo().range.duration.seconds
    }

    public func jpeg(at seconds: Double, format: FilmStillFormat) async throws -> Data {
        try await jpeg(at: seconds, format: format, grade: .init())
    }

    func jpeg(at seconds: Double, format: FilmStillFormat, grade: FilmGrade,
              cover: PrintCover = .init(), framing: PrintFraming = .init()) async throws -> Data {
        guard let frame = try await frames(at: [seconds])[seconds] else { throw CocoaError(.fileReadCorruptFile) }
        return try fullFrameJPEG(frame, format: format, grade: grade, cover: cover, framing: framing)
    }

    /// 같은 구도와 색감의 한 사진에서 4:5 페이지를 왼쪽부터 잘라 낸다.
    func panoramaJPEGs(count: Int, position: Double, grade: FilmGrade) async throws -> [Data] {
        try Task.checkCancellation()
        guard case let .photos(photos) = input, photos.images.count == 1,
              (2...3).contains(count), position.isFinite, (0...1).contains(position)
        else { throw CocoaError(.coderInvalidValue) }

        let source = grade.apply(to: sourceImage(photos.images[0]))
        let format = FilmStillFormat.feed
        let page = CGRect(x: 0, y: 0, width: format.width, height: format.height)
        let width = page.width * CGFloat(count)
        let scale = max(width / source.extent.width, page.height / source.extent.height)
        let extraX = max(0, source.extent.width * scale - width)
        let extraY = max(0, source.extent.height * scale - page.height)
        // Core Image의 원점은 좌하단이다. 위치 0에서 왼쪽이나 위쪽이 보이도록 한다.
        let transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: -extraX * CGFloat(position), ty: -extraY * CGFloat(1 - position)
        )
        let panorama = source.clampedToExtent().transformed(by: transform, highQualityDownsample: true)
        var pages: [Data] = []
        for index in 0..<count {
            try Task.checkCancellation()
            // 원본에서 각 경계를 반올림하면 이어지는 픽셀이 어긋난다. 출력 좌표에서만 자른다.
            let data = try autoreleasepool {
                let rect = page.offsetBy(dx: page.width * CGFloat(index), dy: 0)
                let tile = panorama.cropped(to: rect)
                    .transformed(by: CGAffineTransform(translationX: -rect.minX, y: 0))
                return try context.filmJPEG(tile, colorSpace: colorSpace, quality: 0.95)
            }
            guard !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
            pages.append(data)
        }
        try Task.checkCancellation()
        return pages
    }

    /// 칸의 순서를 지키고 합본 구도는 적용하지 않는다. 표지가 있으면 각 사진의 순번을 새긴다.
    func seriesJPEGs(_ strip: FilmStripSelection, format: FilmStillFormat, grade: FilmGrade = .init(),
                     cover: PrintCover = .init(), framing: [PrintFraming] = []) async throws -> [Data] {
        try Task.checkCancellation()
        if case let .photos(set) = input, !framing.isEmpty {
            guard framing.count == set.images.count, framing.allSatisfy(\.isValid)
            else { throw CocoaError(.coderInvalidValue) }
        }
        let times = strip.frames.map(\.seconds)
        let sources = try await frames(for: strip)
        var photos: [Data] = []
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            if cover.paper == .none, let previous = times[..<index].firstIndex(of: time),
               strip.frames[previous].grade == strip.frames[index].grade {
                photos.append(photos[previous])
                continue
            }
            guard let frame = sources[time] else { throw CocoaError(.fileReadCorruptFile) }
            // 구도는 연작의 쪽 번호가 아닌 선택 당시의 사진 인덱스에 귀속된다.
            var layout = PrintFraming()
            if case .photos = input, !framing.isEmpty {
                guard let sourceIndex = Int(exactly: time), framing.indices.contains(sourceIndex)
                else { throw CocoaError(.coderInvalidValue) }
                layout = framing[sourceIndex]
            }
            photos.append(try fullFrameJPEG(frame, format: format, grade: strip.frames[index].grade ?? grade, cover: cover,
                                            framing: layout, page: index + 1, pageCount: times.count))
        }
        try Task.checkCancellation()
        return photos
    }

    /// 한 장씩 압축하고 다음 장을 시작하기 전에 중간 렌더링 자원을 해제한다.
    private func fullFrameJPEG(_ frame: CGImage, format: FilmStillFormat, grade: FilmGrade,
                               cover: PrintCover, framing: PrintFraming, page: Int? = nil, pageCount: Int = 3) throws -> Data {
        try Task.checkCancellation()
        let data = try autoreleasepool {
            let source = sourceImage(frame)
            let composition = try fullFrameComposition(source, format: format, grade: grade, cover: cover,
                                                       framing: framing, page: page, pageCount: pageCount)
            try Task.checkCancellation()
            return try context.filmJPEG(composition.image([source]), colorSpace: colorSpace, quality: 0.95)
        }
        try Task.checkCancellation()
        return data
    }

    /// 대표 프레임으로 고정된 인화지·팔레트·흐린 여백을 정하고, 사진 칸에 놓는 변환을 만든다.
    /// 정지 JPEG와 움직이는 인화의 모든 프레임이 이 배치를 공유한다.
    func fullFrameComposition(_ key: CIImage, format: FilmStillFormat, grade: FilmGrade,
                              cover: PrintCover, framing: PrintFraming, page: Int? = nil,
                              pageCount: Int = 3) throws -> PrintComposition {
        // 같은 원본에 먼저 색감을 적용해야 피드의 흐린 여백도 같은 톤이 된다.
        let canvas = PrintCoverGeometry(format: format, paper: cover.paper).photoInCoreImage
        let source = grade.apply(to: key)
        var fill: CGAffineTransform?
        // 필름에서 뽑은 장면은 이미 구도와 글자가 확정되어 있다.
        if case .photos = input, framing.fill {
            guard framing.isValid else { throw CocoaError(.coderInvalidValue) }
            fill = framing.fillTransform(from: source.extent, to: canvas)
        }
        let cell: PrintComposition.Cell
        let sample: CIImage
        if let fill {
            func place(_ image: CIImage) -> CIImage {
                image.clampedToExtent().transformed(by: fill, highQualityDownsample: true).cropped(to: canvas)
            }
            sample = place(source)
            let visible = canvas.applying(fill.inverted()).intersection(key.extent)
            cell = PrintComposition.Cell(reference: key.extent, movingRect: canvas, visible: visible) {
                place(grade.apply(to: $0))
            }
        } else {
            let fit = FitLayout(source, canvas: canvas)
            sample = source
            cell = PrintComposition.Cell(reference: key.extent, movingRect: fit.bounds, visible: key.extent) {
                fit.compose(grade.apply(to: $0))
            }
        }
        // 잘린 바깥 부분과 전체 보기의 흐린 복제 여백은 색 표본에 포함하지 않는다.
        let palette = cover.paper == .palette
            ? try PrintPalette(photos: [sample], context: context, colorSpace: colorSpace) : nil
        let sheet = try cover.background(format: format, page: page, pageCount: pageCount, palette: palette)
        return PrintComposition(canvas: CGRect(x: 0, y: 0, width: format.width, height: format.height),
                                background: sheet, cells: [cell], cropsToCanvas: false)
    }

    func stripJPEG(_ strip: FilmStripSelection, format: FilmStillFormat, grade: FilmGrade = .init(),
                   cover: PrintCover = .init()) async throws -> Data {
        try Task.checkCancellation()
        guard strip.frames.allSatisfy({
            $0.position.isFinite && (0...1).contains($0.position) && $0.cell.isValid
        }) else { throw CocoaError(.coderInvalidValue) }
        let frames = try await self.frames(for: strip)

        let data = try autoreleasepool {
            var sources: [CIImage] = []
            for selection in strip.frames {
                guard let frame = frames[selection.seconds] else { throw CocoaError(.fileReadCorruptFile) }
                sources.append(sourceImage(frame))
            }
            let composition = try stripComposition(sources, strip: strip, format: format, grade: grade, cover: cover)
            try Task.checkCancellation()
            return try context.filmJPEG(composition.image(sources), colorSpace: colorSpace, quality: 0.95)
        }
        try Task.checkCancellation()
        return data
    }

    /// 합본의 칸마다 대표 프레임 기준 위치를 정한다. 인화지와 칸 사이는 모든 프레임에서 같다.
    func stripComposition(_ keys: [CIImage], strip: FilmStripSelection, format: FilmStillFormat,
                          grade: FilmGrade, cover: PrintCover) throws -> PrintComposition {
        guard keys.count == strip.frames.count else { throw CocoaError(.coderInvalidValue) }
        let canvas = CGRect(x: 0, y: 0, width: format.width, height: format.height)
        let rects: [CGRect]
        var layout: PrintLayout?
        if case .photos = input, let chosen = strip.layout {
            // 라이브 포토카드: 사진 비율로 칸을 계산한다. 미리보기의 칸 터치 영역도 같은 함수를 쓴다.
            let area = PrintLayoutGeometry.area(format: format, paper: cover.paper)
            rects = PrintLayoutGeometry.rects(chosen.shape, aspects: keys.map { $0.extent.width / $0.extent.height },
                                              area: area, style: chosen.style)
            guard rects.count == keys.count else { throw CocoaError(.coderInvalidValue) }
            layout = chosen
        } else {
            let geometry = FilmStripGeometry(format: format, paper: cover.paper, count: strip.frames.count)
            rects = strip.frames.indices.map(geometry.rect(for:))
        }
        var cells: [PrintComposition.Cell] = []
        var rows: [CIImage] = []
        for (index, selection) in strip.frames.enumerated() {
            try Task.checkCancellation()
            // 색감은 사진에만 입힌다. 인화지와 칸 사이는 원래 색을 유지한다.
            let look = selection.grade ?? grade
            let source = look.apply(to: keys[index])
            let rect = rects[index]
            // 편집기는 좌상단, Core Image는 좌하단이 원점이다. 위치 0이면 왼쪽 또는 위쪽을 남긴다.
            let cell = CGRect(x: rect.minX, y: canvas.height - rect.maxY, width: rect.width, height: rect.height)
            let transform: CGAffineTransform
            if layout != nil {
                transform = selection.cell.transform(from: source.extent, to: cell)
            } else {
                let geometry = FilmStripGeometry(format: format, paper: cover.paper, count: strip.frames.count)
                let scale = max(cell.width / source.extent.width, cell.height / source.extent.height)
                let position = CGFloat(selection.position)
                let overflowY = source.extent.height * scale - cell.height
                var tx = cell.midX - source.extent.midX * scale
                if case .photos = input, geometry.isHorizontal(aspect: source.extent.width / source.extent.height) {
                    let overflowX = source.extent.width * scale - cell.width
                    tx -= overflowX * (position - 0.5)
                }
                transform = CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale, tx: tx,
                    ty: cell.minY - overflowY * (1 - position)
                )
            }
            func place(_ image: CIImage) -> CIImage {
                image.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: cell)
            }
            rows.append(place(source))
            let visible = cell.applying(transform.inverted()).intersection(keys[index].extent)
            cells.append(PrintComposition.Cell(reference: keys[index].extent, movingRect: cell, visible: visible) {
                place(look.apply(to: $0))
            })
        }
        // 실제 칸에 남긴 영역만 위에서 아래 순서로 읽는다. CIImage는 압축 전의 연산을 공유한다.
        let palette = cover.paper == .palette
            ? try PrintPalette(photos: rows, context: context, colorSpace: colorSpace) : nil
        let paper = CIColor(cgColor: UIColor(strip.paper.color).cgColor)
        let background = try cover.background(format: format, palette: palette) ?? CIImage(color: paper).cropped(to: canvas)
        return PrintComposition(canvas: canvas, background: background, cells: cells, cropsToCanvas: true)
    }

    func sourceImage(_ frame: CGImage) -> CIImage {
        let image = CIImage(cgImage: frame)
        // 선택기에서 회전·반전은 이미 픽셀에 반영했다. 원본의 위치와 촬영 정보는 출력에 전달하지 않는다.
        guard case .photos = input else { return image }
        return image.settingProperties([:])
    }

    /// 영상의 반복 장면은 유효하지만 사진 목록은 선택한 항목이 하나씩 모두 있어야 한다.
    func frames(for strip: FilmStripSelection) async throws -> [Double: CGImage] {
        let times = strip.frames.map(\.seconds)
        switch input {
        case .movie:
            guard times.count == 3 else { throw CocoaError(.coderInvalidValue) }
        case let .photos(photos):
            guard (2...3).contains(times.count), times.count == photos.images.count, Set(times).count == times.count
            else { throw CocoaError(.coderInvalidValue) }
        }
        return try await frames(at: times)
    }

    func photo(_ photos: PrintPhotoSet, at seconds: Double) throws -> CGImage {
        guard let index = Int(exactly: seconds), photos.images.indices.contains(index)
        else { throw CocoaError(.coderInvalidValue) }
        return photos.images[index]
    }

    /// 사진은 선택할 때 이미 축소했다. 영상은 현재 선택의 원본만 최대 세 장 보관한다.
    func frames(at seconds: [Double]) async throws -> [Double: CGImage] {
        try Task.checkCancellation()
        guard seconds.allSatisfy(\.isFinite), seconds.count <= 3 else { throw CocoaError(.coderInvalidValue) }
        let requested = Set(seconds)
        if case let .photos(photos) = input {
            return try requested.reduce(into: [:]) { result, time in
                result[time] = try photo(photos, at: time)
            }
        }
        var selected = rawFrames.filter { requested.contains($0.key) }
        rawFrames = selected
        guard selected.count < requested.count else { return selected }
        let video = try await playableVideo()
        let decoder = FrameDecoder(video: video, maximumSize: CGSize(width: 1080, height: 1920))
        for time in seconds where selected[time] == nil {
            let image = try await decoder.image(at: time)
            try Task.checkCancellation()
            selected[time] = image
            rawFrames = selected
        }
        return selected
    }

    func swatches(at seconds: Double) async throws -> [Data] {
        try Task.checkCancellation()
        guard seconds.isFinite else { throw CocoaError(.coderInvalidValue) }
        let frame: CGImage
        if case let .photos(photos) = input {
            frame = try photo(photos, at: seconds)
        } else if let cached = rawFrames[seconds] {
            frame = cached
        } else {
            // 최종 사진과 견본을 동시에 요청해도 견본이 세 컷의 캐시를 밀어내지 않는다.
            let video = try await playableVideo()
            let decoder = FrameDecoder(video: video, maximumSize: CGSize(width: 320, height: 570))
            frame = try await decoder.image(at: seconds)
        }
        return try FilmColorSwatches.make(source: sourceImage(frame), context: context, colorSpace: colorSpace)
    }

    public func thumbnails(count: Int) async throws -> [Data] {
        try Task.checkCancellation()
        guard count > 0 else { return [] }
        if case let .photos(photos) = input { return Array(photos.thumbnails.prefix(count)) }
        let video = try await playableVideo()
        let decoder = FrameDecoder(video: video, maximumSize: CGSize(width: 144, height: 256))
        var images: [Data] = []
        for index in 0..<count {
            let seconds = video.range.duration.seconds * (Double(index) + 0.5) / Double(count)
            let frame = try await decoder.image(at: seconds)
            // 타임라인에는 작은 JPEG만 남긴다. 디코딩한 프레임을 배열에 모으지 않는다.
            images.append(try autoreleasepool {
                try context.filmJPEG(CIImage(cgImage: frame), colorSpace: colorSpace, quality: 0.75)
            })
        }
        try Task.checkCancellation()
        return images
    }

    func playableVideo() async throws -> StillVideo {
        try Task.checkCancellation()
        if let video { return video }
        guard case let .movie(asset) = input, asset.url.isFileURL, try await asset.load(.isPlayable),
              let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw CocoaError(.fileReadCorruptFile) }
        // 오디오가 더 길어도 마지막 선택 지점은 영상 트랙 안에 있어야 한다.
        let range = try await track.load(.timeRange)
        try Task.checkCancellation()
        guard range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // 찰나의 피드 출력과 일치할 때만 여백을 제거한다. 방향이나 크기가 다른 원본은 보존한다.
        let hasFeedMargins: Bool
        if let size = try? await track.load(.naturalSize),
           FilmOutputResolution.allCases.contains(where: { $0.outputSize(for: .feed) == size }),
           let transform = try? await track.load(.preferredTransform), transform.isIdentity,
           let fps = try? await track.load(.nominalFrameRate), abs(fps - 30) < 0.01 {
            hasFeedMargins = true
        } else {
            hasFeedMargins = false
        }
        try Task.checkCancellation()
        let result = StillVideo(asset: asset, range: range, hasFeedMargins: hasFeedMargins)
        video = result
        return result
    }

}

/// 한 출력 장의 배치. 대표 프레임으로 한 번 만들고 정지 JPEG와 영상의 모든 프레임이 공유한다.
struct PrintComposition {
    struct Cell {
        /// 대표 프레임의 원본 범위. 다른 프레임은 이 범위에 맞춘 뒤 `place` 에 넣는다.
        let reference: CGRect
        /// 실제로 움직이는 영역(Core Image 좌표, 좌하단 원점).
        let movingRect: CGRect
        /// 칸에 보이는 원본 영역(`reference` 좌표). 움직임이 없는 칸은 이 안에서 확대한다.
        let visible: CGRect
        /// 색감을 입히기 전의 원본 → 칸에 놓인 사진.
        let place: (CIImage) -> CIImage
    }

    let canvas: CGRect
    /// 표지 종이·글자·팔레트·합본 종이. 모든 프레임에서 고정이다.
    let background: CIImage?
    let cells: [Cell]
    let cropsToCanvas: Bool

    func image(_ sources: [CIImage]) -> CIImage {
        var output = background
        for (cell, source) in zip(cells, sources) {
            let placed = cell.place(source)
            output = output.map { placed.composited(over: $0) } ?? placed
        }
        guard let output else { return CIImage.empty() }
        return cropsToCanvas ? output.cropped(to: canvas) : output
    }
}

/// 전체 보기. 사진을 칸 안에 맞추고 남는 곳은 대표 프레임의 흐린 확대본으로 채운다.
struct FitLayout {
    let canvas: CGRect
    let fit: CGAffineTransform
    let bounds: CGRect
    /// 흐린 여백. 대표 프레임에서 한 번만 만들어 움직이는 동안 깜박이지 않게 한다.
    let underlay: CIImage?

    init(_ source: CIImage, canvas: CGRect) {
        let scaleX = canvas.width / source.extent.width
        let scaleY = canvas.height / source.extent.height
        func centered(_ scale: CGFloat) -> CGAffineTransform {
            CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                              tx: canvas.midX - source.extent.midX * scale,
                              ty: canvas.midY - source.extent.midY * scale)
        }
        self.canvas = canvas
        fit = centered(min(scaleX, scaleY))
        bounds = source.extent.applying(fit).integral.intersection(canvas)
        // 가장자리 픽셀을 연장해 확대나 블러가 모서리를 검게 만들지 않도록 한다.
        underlay = bounds == canvas ? nil : source.clampedToExtent()
            .transformed(by: centered(max(scaleX, scaleY)))
            .applyingGaussianBlur(sigma: 40)
            .cropped(to: canvas)
    }

    func compose(_ source: CIImage) -> CIImage {
        let foreground = source.clampedToExtent().transformed(by: fit, highQualityDownsample: true).cropped(to: bounds)
        guard let underlay else { return foreground }
        return foreground.composited(over: underlay).cropped(to: canvas)
    }
}

struct StillVideo: Sendable {
    let asset: AVURLAsset
    let range: CMTimeRange
    let hasFeedMargins: Bool
}

/// 요청마다 독립적인 생성기를 쓴다. 설정은 초기화 후 바꾸지 않고, 순차 추출 도중
/// 다른 스레드에서 실행할 수 있는 유일한 작업은 해당 요청의 취소다.
private struct FrameDecoder: @unchecked Sendable {
    private let generator: AVAssetImageGenerator
    private let video: StillVideo

    init(video: StillVideo, maximumSize: CGSize) {
        self.video = video
        generator = AVAssetImageGenerator(asset: video.asset)
        generator.appliesPreferredTrackTransform = true
        // 1920 높이의 4:5 영상에서는 1536 너비로 읽어야 중앙의 1080 픽셀을 온전히 얻는다.
        generator.maximumSize = video.hasFeedMargins
            ? CGSize(width: (maximumSize.height * 4 / 5).rounded(.up), height: maximumSize.height)
            : maximumSize
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
    }

    func image(at seconds: Double) async throws -> CGImage {
        // 영상 구간의 끝은 포함되지 않는다. 끝점에서는 마지막 프레임 안쪽을 요청한다.
        let range = video.range
        let scale = max(60_000, range.duration.timescale)
        let last = max(.zero, range.duration - CMTime(value: 1, timescale: scale))
        let offset = CMTime(seconds: min(max(seconds, 0), range.duration.seconds), preferredTimescale: scale)
        let time = range.start + min(offset, last)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do {
                let result = try await generator.image(at: time)
                try Task.checkCancellation()
                guard video.hasFeedMargins else { return result.image }
                // 디코딩된 실제 높이를 기준으로 양쪽 경계를 안쪽 정수 픽셀로 맞춘다.
                // 단일 사진, 세 컷, 견본, 탐색 막대 모두 이 원본을 공유한다.
                let image = result.image
                let inset = (image.width - image.height * 9 / 16 + 1) / 2
                let width = image.width - 2 * inset
                guard inset > 0, width > 0,
                      let center = image.cropping(to: CGRect(x: inset, y: 0, width: width, height: image.height))
                else { throw CocoaError(.fileReadCorruptFile) }
                return center
            } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
    }
}
