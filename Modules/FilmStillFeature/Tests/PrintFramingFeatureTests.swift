import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

// 기존 영상·합본 등의 테스트는 구도를 다루지 않는다. 구도 인자를 무시하는 어댑터는 테스트에서만 제공한다.
extension FilmStillSource {
    init(
        url: URL?, photoID: UUID? = nil,
        duration: @escaping @Sendable () async throws -> Double,
        jpeg: @escaping @Sendable (Double, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data,
        stripJPEG: @escaping @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data,
        seriesJPEGs: @escaping @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> [Data],
        panoramaJPEGs: @escaping @Sendable (Int, Double, FilmGrade) async throws -> [Data] = { _, _, _ in
            throw CocoaError(.featureUnsupported)
        },
        swatches: @escaping @Sendable (Double) async throws -> [Data],
        thumbnails: @escaping @Sendable (Int) async throws -> [Data]
    ) {
        self.init(
            url: url, photoID: photoID, duration: duration,
            jpeg: { key, format, grade, cover, _ in try await jpeg(key, format, grade, cover) },
            stripJPEG: stripJPEG,
            seriesJPEGs: { strip, format, grade, cover, _ in try await seriesJPEGs(strip, format, grade, cover) },
            panoramaJPEGs: panoramaJPEGs, swatches: swatches, thumbnails: thumbnails
        )
    }
}

@MainActor
@Suite(.serialized)
struct PrintFramingFeatureTests {
    private func photos(_ sizes: [(Int, Int)]) throws -> PrintPhotoSet {
        let images = try sizes.map { width, height in
            let context = try #require(CGContext(data: nil, width: width, height: height,
                                                bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(context.makeImage())
        }
        return try PrintPhotoSet(images: images, thumbnails: images.indices.map { Data([UInt8($0)]) })
    }

    // 결과에 원본 번호와 구도를 담아 미리보기·공유·저장의 바이트와 순서를 대조한다.
    private nonisolated static func page(_ index: Int, _ framing: PrintFraming) -> Data {
        Data("\(index)/\(framing.fill)/\(framing.horizontal)/\(framing.vertical)".utf8)
    }

    private nonisolated static func source(
        _ photos: PrintPhotoSet,
        onSingle: @escaping @Sendable (PrintFraming) throws -> Void = { _ in }
    ) -> FilmStillSource {
        FilmStillSource(
            url: nil, photoID: photos.id, duration: { throw CocoaError(.featureUnsupported) },
            jpeg: { key, _, _, _, framing in
                try onSingle(framing)
                return Self.page(Int(key), framing)
            },
            stripJPEG: { _, _, _, _ in Data([77]) },
            seriesJPEGs: { strip, _, _, _, framings in
                #expect(strip.frames.map(\.seconds) == photos.images.indices.map { Double($0) })
                #expect(framings.count == photos.images.count)
                return framings.enumerated().map { Self.page($0.offset, $0.element) }
            },
            panoramaJPEGs: { count, _, _ in Array(repeating: Data([99]), count: count) },
            swatches: { _ in FilmPrint.allCases.map { _ in Data([7]) } },
            thumbnails: { _ in [] }
        )
    }

    @Test func onlyPhotosInSingleAndSeriesCanBeFramed() async throws {
        var movie = FilmStillFeature.State(url: URL(fileURLWithPath: "/tmp/movie.mov"))
        movie.duration = 3
        var series = movie
        series.mode = .series
        let strip = try FilmStillFeature.State(photos: photos([(16, 9), (9, 16)]))
        for state in [movie, series, strip] {
            let store = TestStore(initialState: state) { FilmStillFeature() }
            await store.send(.framingTapped)
            await store.send(.fillChanged(true))
            await store.send(.framingPositionChanged(1))
            await store.send(.framingCentered)
            #expect(!store.state.canFramePhoto && !store.state.isFraming && store.state.framingAxis == nil)
        }
    }

    @Test func axisUsesCurrentPaperAndFormatWithoutResettingAnotherAxisOrWritingCropToStyle() async throws {
        let input = try photos([(17, 20)]) // 0.85는 피드 전체(0.8)와 표지 안쪽(약 0.87) 사이
        let saved = SavedPrintStyle(format: .feed, grade: .init(style: .tide, intensity: 50),
                                    coverPaper: .palette, stripPaper: .ink)
        let writes = LockIsolated<[SavedPrintStyle]>([])
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source($0) }
            $0.continuousClock = ContinuousClock()
            $0.savedPrintStyle.read = { saved }
            $0.savedPrintStyle.write = { style in
                guard let style else { return false }
                writes.withValue { $0.append(style) }
                return true
            }
        }
        await store.send(.task).finish()
        #expect(store.canFramePhoto && store.isGrading && !store.swatches.isEmpty)
        let initial = store.requestID
        store.send(.fillChanged(true))
        await store.send(.framingTapped).finish()
        store.send(.framingPositionChanged(0))
        #expect(store.isFraming && store.swatches.isEmpty && store.requestID == initial)
        #expect(store.activeFraming == PrintFraming() && store.framingAxis == nil)
        await store.send(.fillChanged(true)).finish()
        await store.send(.formatSelected(.feed)).finish()
        #expect(store.framingAxis == .horizontal)
        await store.send(.framingPositionChanged(0.2)).finish()
        await store.send(.applyStyle).finish()
        #expect(store.currentStyle == saved && store.framingAxis == .vertical)
        await store.send(.framingPositionChanged(0.9)).finish()
        let adjusted = PrintFraming(fill: true, horizontal: 0.2, vertical: 0.9)
        #expect(store.activeFraming == adjusted && store.jpeg == Self.page(0, adjusted))
        store.send(.bookmarkStyle)
        #expect(writes.value.isEmpty)
        await store.send(.formatSelected(.story)).finish()
        #expect(store.framingAxis == .horizontal && store.activeFraming == adjusted)
        await store.send(.framingCentered).finish()
        let centered = PrintFraming(fill: true, vertical: 0.9)
        #expect(store.activeFraming == centered)
        await store.send(.fillChanged(false)).finish()
        store.send(.framingCentered)
        #expect(store.framingAxis == nil)
        await store.send(.fillChanged(true)).finish()
        #expect(store.activeFraming == centered)
        store.send(.bookmarkStyle)
        #expect(writes.value == [store.currentStyle])
        let fresh = try FilmStillFeature.State(photos: photos([(17, 20)]))
        #expect(fresh.activeFraming == PrintFraming())
    }

    @Test func exactAspectHasNoPositionAndPanoramaKeepsItsOwnCrop() async throws {
        let input = try photos([(9, 16)])
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source($0) }
            $0.continuousClock = ContinuousClock()
        }
        await store.send(.task).finish()
        await store.send(.framingTapped).finish()
        await store.send(.fillChanged(true)).finish()
        let same = store.requestID
        store.send(.framingPositionChanged(0))
        store.send(.framingCentered)
        #expect(store.requestID == same && store.framingAxis == nil)
        await store.send(.formatSelected(.feed)).finish()
        await store.send(.framingPositionChanged(1)).finish()
        let framed = try #require(store.jpeg)
        await store.send(.panoramaChanged(true)).finish()
        store.send(.framingTapped)
        store.send(.fillChanged(false))
        store.send(.framingPositionChanged(0))
        #expect(!store.canFramePhoto && !store.isFraming && store.framingAxis == nil)
        #expect(store.panoramaPosition == 0.5 && store.seriesJPEGs == [Data([99]), Data([99])])
        await store.send(.panoramaPositionChanged(0.3)).finish()
        await store.send(.panoramaChanged(false)).finish()
        #expect(store.isFraming && store.activeFraming == PrintFraming(fill: true, vertical: 1))
        #expect(store.jpeg == framed && store.panoramaPosition == 0.3)
    }

    @Test(arguments: [2, 3])
    func singleAndSeriesShareOnlyTheirOwnCropsAndSaveExactlyTheSharedFiles(count: Int) async throws {
        let input = try photos(Array([(16, 9), (8, 20), (16, 16)].prefix(count)))
        let single = LockIsolated<[Data]>([])
        let batches = LockIsolated<[[Data]]>([])
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source($0) }
            $0.continuousClock = ContinuousClock()
            $0.stillWriter = { data in
                single.withValue { $0.append(data) }
                return .ok(localIdentifier: "framed-photo")
            }
            $0.seriesWriter = { images in
                batches.withValue { $0.append(images) }
                return .saved
            }
        }
        await store.send(.task).finish()
        store.send(.selectFrame(1))
        await store.send(.cellFramingChanged(PrintCellFraming(zoom: 1.5, y: 0.75))).finish()
        let strip = try #require(store.renderStrip)
        #expect(strip.frames[1].cell == PrintCellFraming(zoom: 1.5, y: 0.75) && strip.layout != nil)
        await store.send(.stripModeChanged(false)).finish()
        await store.send(.framingTapped).finish()
        await store.send(.fillChanged(true)).finish()
        await store.send(.framingPositionChanged(0.1)).finish()
        let second = PrintFraming(fill: true, vertical: 0.1)
        #expect(store.selectedIndex == 1 && store.activeFraming == second && store.framingAxis == .vertical)
        let preview = try #require(store.jpeg)
        let sharing = SharedStill(data: preview)
        await store.send(.saveTapped).finish()
        #expect(single.value == [sharing.data] && preview == Self.page(1, second))
        await store.send(.photoSelected(0)).finish()
        #expect(store.activeFraming == PrintFraming() && store.jpeg == Self.page(0, PrintFraming()))
        await store.send(.seriesModeChanged(true)).finish()
        #expect(store.isFraming && store.canFramePhoto && store.saveStatus == .idle)
        await store.send(.fillChanged(true)).finish()
        await store.send(.framingPositionChanged(0.8)).finish()
        let first = PrintFraming(fill: true, horizontal: 0.8)
        let id = store.requestID
        let expected = Array([Self.page(0, first), Self.page(1, second), Self.page(2, PrintFraming())].prefix(count))
        #expect(store.seriesJPEGs == expected && store.jpeg == expected[0])
        store.send(.selectFrame(1))
        #expect(store.requestID == id && store.activeFraming == second && store.jpeg == expected[1])
        let shared = SharedStill.numbered(store.seriesJPEGs)
        let saving = store.send(.saveTapped)
        store.send(.fillChanged(false))
        store.send(.framingPositionChanged(0))
        store.send(.framingCentered)
        store.send(.selectFrame(0))
        store.send(.stripModeChanged(true))
        store.send(.saveTapped)
        #expect(store.saveStatus == .saving && store.isSeries && store.activeFraming == second)
        await saving.finish()
        #expect(store.saveStatus == .saved && batches.value == [shared.map(\.data)])
        await store.send(.stripModeChanged(true)).finish()
        #expect(store.editor == .scene && !store.canFramePhoto && store.renderStrip == strip && store.jpeg == Data([77]))
        await store.send(.stripModeChanged(false)).finish()
        #expect(store.activeFraming == second && store.jpeg == preview)
        await store.send(.photoSelected(0)).finish()
        #expect(store.activeFraming == first && store.jpeg == expected[0])
    }

    @Test func latestDragWinsAndRetryKeepsTheRequestedPosition() async throws {
        let input = try photos([(24, 16)])
        let positions = LockIsolated<[Double]>([])
        var state = FilmStillFeature.State(photos: input)
        state.source = Self.source(input) { framing in
            let attempt = positions.withValue { values in
                values.append(framing.horizontal)
                return values.count
            }
            if attempt == 2 { throw CocoaError(.fileReadCorruptFile) }
        }
        let clock = TestClock()
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.framingTapped)
        await store.send(.fillChanged(true))
        await store.receive(\.frameRendered)
        let initial = store.state.requestID
        await store.send(.fillChanged(true))
        await store.send(.framingPositionChanged(.nan))
        await store.send(.framingPositionChanged(.infinity))
        await store.send(.framingPositionChanged(0.5))
        #expect(store.state.requestID == initial)
        await store.send(.framingPositionChanged(-1))
        #expect(store.state.activeFraming.horizontal == 0)
        let stale = store.state.requestID
        await store.send(.framingPositionChanged(7))
        #expect(store.state.activeFraming.horizontal == 1)
        await store.send(.frameRendered(stale, Data([90])))
        await store.send(.saveTapped)
        #expect(store.state.isRendering && store.state.jpeg == nil && store.state.saveStatus == .idle)
        await clock.advance(by: .milliseconds(15))
        #expect(positions.value == [0.5])
        await clock.advance(by: .milliseconds(1))
        await store.receive(\.frameRendered)
        #expect(store.state.loadFailed && store.state.jpeg == nil)
        await store.send(.retryTapped)
        await store.receive(\.frameRendered)
        let expected = Self.page(0, PrintFraming(fill: true, horizontal: 1))
        #expect(positions.value == [0.5, 1, 1] && store.state.jpeg == expected)
        await store.send(.framingCentered)
        let closing = store.state.requestID
        await store.send(.cancelTapped)
        await store.send(.frameRendered(closing, Data([53])))
        await clock.advance(by: .seconds(1))
        #expect(store.state.jpeg == nil && !store.state.canFramePhoto && positions.value == [0.5, 1, 1])
        await store.finish()
    }

    @Test func staleSeriesCannotPublishAfterSelectingAnotherPhotoAndSwitchingModes() async throws {
        let input = try photos([(20, 10), (12, 12)])
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source($0) }
            $0.continuousClock = ContinuousClock()
        }
        await store.send(.task).finish()
        await store.send(.seriesModeChanged(true)).finish()
        await store.send(.framingTapped).finish()
        await store.send(.fillChanged(true)).finish()
        let drag = store.send(.framingPositionChanged(0.2))
        let stale = store.requestID
        store.send(.selectFrame(1))
        let change = store.send(.fillChanged(true))
        store.send(.seriesRendered(stale, [Data([23]), Data([24])]))
        store.send(.saveTapped)
        #expect(store.jpeg == nil && store.seriesJPEGs.isEmpty && store.saveStatus == .idle)
        let second = store.requestID
        let back = store.send(.stripModeChanged(false))
        store.send(.seriesRendered(second, [Data([22]), Data([23])]))
        await drag.finish()
        await change.finish()
        await back.finish()
        #expect(store.mode == .single && store.selectedIndex == 1 && store.isFraming)
        #expect(store.jpeg == Self.page(1, PrintFraming(fill: true)) && store.seriesJPEGs.isEmpty)
        await store.send(.seriesModeChanged(true)).finish()
        #expect(store.seriesJPEGs == [Self.page(0, PrintFraming(fill: true, horizontal: 0.2)),
                                     Self.page(1, PrintFraming(fill: true))])
    }
}
