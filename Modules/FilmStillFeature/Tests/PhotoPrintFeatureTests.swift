import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

@MainActor
@Suite(.serialized)
struct PhotoPrintFeatureTests {
    private func photos(_ count: Int) throws -> PrintPhotoSet {
        let images = try (0..<count).map { index in
            let bitmap = try #require(CGContext(data: nil, width: 16 + index, height: 17,
                                                bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(bitmap.makeImage())
        }
        return try PrintPhotoSet(images: images, thumbnails: (0..<count).map { Data([UInt8($0 + 1)]) })
    }

    private func source(
        _ photos: PrintPhotoSet,
        series: (@Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> [Data])? = nil
    ) -> FilmStillSource {
        let pages = photos.thumbnails
        let keys = pages.indices.map { Double($0) }
        let orderedPages: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> [Data] = {
            strip, _, _, _ in
            #expect(strip.frames.map(\.seconds) == keys)
            return pages
        }
        return FilmStillSource(
            url: nil, photoID: photos.id,
            duration: {
                Issue.record("A photo has no video duration")
                throw CocoaError(.featureUnsupported)
            },
            jpeg: { key, _, _, _ in
                let index = try #require(keys.firstIndex(of: key))
                return pages[index]
            },
            stripJPEG: { strip, _, _, _ in
                #expect(strip.frames.map(\.seconds) == keys)
                return Data([42])
            },
            seriesJPEGs: series ?? orderedPages,
            swatches: { key in
                let index = try #require(keys.firstIndex(of: key))
                return FilmPrint.allCases.map { _ in pages[index] }
            },
            thumbnails: { _ in
                Issue.record("The picker already provided thumbnails")
                return []
            }
        )
    }

    private func editor(
        _ photos: PrintPhotoSet, style: SavedPrintStyle? = nil
    ) -> StoreOf<FilmStillFeature> {
        let source = self.source(photos)
        return Store(initialState: FilmStillFeature.State(photos: photos)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ContinuousClock()
            $0.savedPrintStyle.read = { style }
            $0.photoPrintSource = { input in
                #expect(input.id == photos.id)
                return source
            }
            $0.stillSource = { _ in
                Issue.record("Photo editing must not open a movie")
                return source
            }
        }
    }

    @Test func movieUsesItsOwnTimelineAndIgnoresPhotoEditing() async {
        let url = URL(fileURLWithPath: "/tmp/existing-film.mov")
        var state = FilmStillFeature.State(url: url, title: "영화")
        state.duration = 3
        state.seconds = 1.5
        let store = TestStore(initialState: state) { FilmStillFeature() }
        await store.send(.addTapped)
        await store.send(.removeTapped)
        await store.send(.trimTapped)
        #expect(store.state.url == url && store.state.photos == nil && store.state.photoCount == 0)
        #expect(store.state.frameCount == 3 && store.state.activeSeconds == 1.5)
    }

    @Test(arguments: [3, 4])
    func photosStartAsACardAndNeverRequestVideoMetadata(count: Int) async throws {
        let input = try photos(count)
        let store = editor(input)
        #expect(store.isReady && store.isStrip && store.editor == .scene)
        #expect(store.url == nil && store.photoCount == count && store.frameCount == count)
        #expect(store.duration == 0 && store.seconds == 0 && store.cover.title.isEmpty)
        await store.send(.task).finish()
        #expect(store.thumbnails == input.thumbnails && store.jpeg == Data([42]))
        let id = store.requestID
        // 필름 전용 동작(모드 전환·영상 탐색)은 받지 않는다.
        store.send(.stripModeChanged(false))
        store.send(.seriesModeChanged(true))
        store.send(.seek(2))
        store.send(.thumbnailsLoaded([Data([9])]))
        #expect(store.requestID == id && store.isStrip && store.outputCount == 1)
        #expect(store.duration == 0 && store.thumbnails == input.thumbnails && store.photoCount == count)
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.gradingChanged(true)).finish()
        #expect(store.isGrading && store.swatches.count == FilmPrint.allCases.count)
        await store.send(.cancelTapped).finish()
        store.send(.frameRendered(id, Data([9])))
        await store.send(.task).finish()
        #expect(store.photos == nil && store.source == nil && !store.isReady)
        #expect(store.jpeg == nil && store.thumbnails.isEmpty && store.swatches.isEmpty)
    }

    @Test(arguments: [3, 4])
    func cardEditsKeepOrderCropAndSelectedPhoto(count: Int) async throws {
        let input = try photos(count)
        let store = editor(input)
        await store.send(.task).finish()
        let last = count - 1
        #expect(store.isStrip && store.editor == .scene && store.frameCount == count)
        #expect(store.jpeg == Data([42]) && store.cover.title.isEmpty)
        store.send(.selectFrame(last))
        store.send(.seek(0))
        // 라이브 포토카드의 칸은 한 방향 밀기 대신 칸 구도를 쓴다.
        await store.send(.positionChanged(index: last, position: 0.8)).finish()
        #expect(store.strip?.frames[last].position == 0.5)
        await store.send(.cellFramingChanged(PrintCellFraming(zoom: 2, x: 0.2, y: 0.8))).finish()
        // 라이브 포토카드는 늘 표지가 있어(기본 먹지) 칸 사이 인화지 색을 따로 고르지 않는다.
        await store.send(.paperChanged(.ink)).finish()
        let selection = try #require(store.renderStrip)
        #expect(selection.frames.map(\.seconds) == (0..<count).map { Double($0) })
        #expect(selection.frames[last].cell == PrintCellFraming(zoom: 2, x: 0.2, y: 0.8) && selection.paper == .light)
        #expect(store.cover.paper == .ink)
        #expect(selection.layout?.shape.count == count && selection.layout?.style == .fill)
        await store.send(.gradingChanged(true)).finish()
        #expect(store.swatches.first == input.thumbnails[last])
        await store.send(.printSelected(.tide)).finish()
        #expect(store.grade.style == .tide && store.jpeg == Data([42]))
        #expect(store.renderStrip?.frames.map(\.cell) == selection.frames.map(\.cell))
        #expect(store.selectedIndex == last && store.thumbnails == input.thumbnails)
    }

    @Test(arguments: [3, 4])
    func savedStyleAndCurrentTitleWorkForEveryPhotoCount(count: Int) async throws {
        let style = SavedPrintStyle(format: .feed, grade: .init(style: .silver, intensity: 41),
                                    coverPaper: .white, stripPaper: .ink)
        let input = try photos(count)
        let store = editor(input, style: style)
        await store.send(.task).finish()
        #expect(store.savedStyle == style && store.format == .story)
        store.send(.selectFrame(count - 1))
        await store.send(.applyStyle).finish()
        #expect(store.currentStyle == style && store.selectedIndex == count - 1)
        #expect(store.cover.title.isEmpty && store.strip?.frames.count == count)
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.coverTitleChanged("겨울\n바다")).finish()
        #expect(store.currentStyle == style && store.cover.title == "겨울 바다")
        #expect(store.renderedJPEGs == [Data([42])])
        #expect(SharedStill(data: Data([42])).filename == "ChalNa.jpg")
    }

    @Test func rapidEditsRejectStaleImageAndSwatchResponses() async throws {
        let input = try photos(3)
        let store = editor(input)
        await store.send(.task).finish()
        await store.send(.gradingChanged(true)).finish()
        let first = store.send(.gradeScopeSelected(1))
        let oldSwatches = store.swatchID
        let latest = store.send(.gradeScopeSelected(2))
        store.send(.swatchesLoaded(oldSwatches, FilmPrint.allCases.map { _ in input.thumbnails[1] }))
        let tide = store.send(.printSelected(.tide))
        let oldID = store.requestID
        let silver = store.send(.printSelected(.silver))
        store.send(.durationLoaded(store.requestID, 20))
        store.send(.frameRendered(oldID, Data([9])))
        store.send(.saveTapped)
        #expect(store.isRendering && store.jpeg == nil)
        #expect(store.saveStatus == .idle && store.duration == 0)
        await first.finish()
        await latest.finish()
        await tide.finish()
        await silver.finish()
        #expect(store.selectedIndex == 2 && store.jpeg == Data([42]))
        #expect(store.swatches.first == input.thumbnails[2])
        #expect(store.withState { $0.grade(at: 2) }.style == .silver && store.grade.style == .original)
    }
}
