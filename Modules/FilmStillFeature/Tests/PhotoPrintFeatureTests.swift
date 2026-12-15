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

    @Test func movieUsesItsOwnTimelineAndIgnoresPickerSelections() async {
        let url = URL(fileURLWithPath: "/tmp/existing-film.mov")
        var state = FilmStillFeature.State(url: url, title: "영화")
        state.duration = 3
        state.seconds = 1.5
        let store = TestStore(initialState: state) { FilmStillFeature() }
        await store.send(.photoSelected(1))
        #expect(store.state.url == url && store.state.photos == nil && store.state.photoCount == 0)
        #expect(store.state.frameCount == 3 && store.state.activeSeconds == 1.5)
    }

    @Test func onePhotoStartsWithPrintsAndNeverRequestsVideoMetadata() async throws {
        let input = try photos(1)
        let store = editor(input)
        #expect(store.isReady && store.mode == .single && store.isGrading)
        #expect(store.url == nil && store.photoCount == 1 && store.frameCount == 1)
        #expect(store.duration == 0 && store.seconds == 0 && store.cover.title.isEmpty)
        await store.send(.task).finish()
        #expect(store.thumbnails == input.thumbnails && store.jpeg == input.thumbnails.first)
        #expect(store.swatches.count == FilmPrint.allCases.count)
        let id = store.requestID
        await store.send(.task).finish()
        // 한 장에도 사진 탭이 있다(교체·추가). 합본·따로 저장으로는 바뀌지 않는다.
        store.send(.gradingChanged(false))
        store.send(.stripModeChanged(true))
        store.send(.seriesModeChanged(true))
        store.send(.photoSelected(1))
        store.send(.selectFrame(1))
        store.send(.seek(2))
        store.send(.thumbnailsLoaded([Data([9])]))
        store.send(.removeTapped)
        store.send(.layoutEditorChanged(true))
        #expect(store.requestID == id && store.mode == .single && store.editor == .scene)
        #expect(store.duration == 0 && store.thumbnails == input.thumbnails && store.photoCount == 1)
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.gradingChanged(true)).finish()
        #expect(store.isGrading && !store.swatches.isEmpty)
        await store.send(.cancelTapped).finish()
        store.send(.frameRendered(id, Data([9])))
        await store.send(.task).finish()
        #expect(store.photos == nil && store.source == nil && !store.isReady)
        #expect(store.jpeg == nil && store.thumbnails.isEmpty && store.swatches.isEmpty)
    }

    @Test(arguments: [2, 3])
    func layoutChangesKeepOrderCropAndSelectedPhoto(count: Int) async throws {
        let input = try photos(count)
        let store = editor(input)
        await store.send(.task).finish()
        let last = count - 1
        #expect(store.isStrip && store.editor == .scene && store.frameCount == count)
        #expect(store.jpeg == Data([42]) && store.cover.title.isEmpty)
        store.send(.photoSelected(last))
        #expect(store.selectedIndex == 0)
        store.send(.selectFrame(last))
        store.send(.seek(0))
        // 라이브 포토카드의 칸은 한 방향 밀기 대신 칸 구도를 쓴다.
        await store.send(.positionChanged(index: last, position: 0.8)).finish()
        #expect(store.strip?.frames[last].position == 0.5)
        await store.send(.cellFramingChanged(PrintCellFraming(zoom: 2, x: 0.2, y: 0.8))).finish()
        await store.send(.paperChanged(.ink)).finish()
        let selection = try #require(store.renderStrip)
        #expect(selection.frames.map(\.seconds) == (0..<count).map { Double($0) })
        #expect(selection.frames[last].cell == PrintCellFraming(zoom: 2, x: 0.2, y: 0.8) && selection.paper == .ink)
        #expect(selection.layout?.shape.count == count && selection.layout?.style == .fill)
        await store.send(.stripModeChanged(false)).finish()
        #expect(store.mode == .single && store.selectedIndex == last)
        #expect(store.jpeg == input.thumbnails[last] && store.activeSeconds == 0)
        let id = store.requestID
        store.send(.selectFrame(0))
        store.send(.photoSelected(-1))
        store.send(.photoSelected(count))
        store.send(.photoSelected(last))
        #expect(store.selectedIndex == last && store.requestID == id)
        await store.send(.gradingChanged(true)).finish()
        #expect(store.swatches.first == input.thumbnails[last])
        await store.send(.photoSelected(0)).finish()
        #expect(store.jpeg == input.thumbnails.first && store.swatches.first == input.thumbnails.first)
        await store.send(.printSelected(.tide)).finish()
        await store.send(.seriesModeChanged(true)).finish()
        #expect(store.grade.style == .tide && store.seriesJPEGs == input.thumbnails)
        let seriesID = store.requestID
        await store.send(.selectFrame(last)).finish()
        #expect(store.requestID == seriesID && store.jpeg == input.thumbnails[last])
        #expect(store.swatches.first == input.thumbnails[last])
        store.send(.photoSelected(0))
        #expect(store.selectedIndex == last)
        await store.send(.stripModeChanged(true)).finish()
        #expect(store.renderStrip == selection && store.grade.style == .tide)
        #expect(store.selectedIndex == last && store.thumbnails == input.thumbnails)
    }

    @Test(arguments: [1, 2, 3])
    func savedStyleAndCurrentTitleWorkForEveryPhotoCount(count: Int) async throws {
        let style = SavedPrintStyle(format: .feed, grade: .init(style: .silver, intensity: 41),
                                    coverPaper: .white, stripPaper: .ink)
        let input = try photos(count)
        let store = editor(input, style: style)
        await store.send(.task).finish()
        #expect(store.savedStyle == style && store.format == .story)
        if count > 1 { store.send(.selectFrame(count - 1)) }
        await store.send(.applyStyle).finish()
        #expect(store.currentStyle == style && store.selectedIndex == count - 1)
        #expect(store.cover.title.isEmpty && store.strip?.frames.count == count)
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.coverTitleChanged("겨울\n바다")).finish()
        if count > 1 { await store.send(.seriesModeChanged(true)).finish() }
        #expect(store.currentStyle == style && store.cover.title == "겨울 바다")
        #expect(store.jpeg == input.thumbnails.last)
        let pages = SharedStill.numbered(store.renderedJPEGs)
        #expect(pages.map(\.data) == input.thumbnails)
        #expect(pages.map(\.filename) == (1...count).map { "ChalNa-0\($0).jpg" })
    }

    @Test func rapidPhotoChangesRejectStaleVideoAndImageResponses() async throws {
        let input = try photos(3)
        let store = editor(input)
        await store.send(.task).finish()
        await store.send(.stripModeChanged(false)).finish()
        await store.send(.gradingChanged(true)).finish()
        let first = store.send(.photoSelected(1))
        let oldID = store.requestID
        let oldSwatches = store.swatchID
        let latest = store.send(.photoSelected(2))
        store.send(.durationLoaded(store.requestID, 20))
        store.send(.frameRendered(oldID, input.thumbnails[1]))
        store.send(.swatchesLoaded(oldSwatches, FilmPrint.allCases.map { _ in input.thumbnails[1] }))
        store.send(.saveTapped)
        #expect(store.isRendering && store.jpeg == nil && store.swatches.isEmpty)
        #expect(store.saveStatus == .idle && store.duration == 0)
        await first.finish()
        await latest.finish()
        #expect(store.selectedIndex == 2 && store.jpeg == input.thumbnails[2])
        #expect(store.swatches.first == input.thumbnails[2])
    }

    @Test(arguments: [1, 3])
    func twoPageSeriesRejectsWrongCountAndWritesOnlyACompleteRetry(_ wrongCount: Int) async throws {
        let input = try photos(2)
        let renders = LockIsolated(0)
        let writes = LockIsolated<[[Data]]>([])
        let source = self.source(input, series: { strip, _, _, _ in
            #expect(strip.frames.map(\.seconds) == [0, 1])
            let attempt = renders.withValue { count in
                count += 1
                return count
            }
            return attempt == 1 ? Array(repeating: Data([9]), count: wrongCount) : input.thumbnails
        })
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { _ in source }
            $0.seriesWriter = { images in
                let attempt = writes.withValue { values in
                    values.append(images)
                    return values.count
                }
                if attempt == 1 { return .failed }
                var iterator = gate.stream.makeAsyncIterator()
                _ = await iterator.next()
                return .saved
            }
        }
        await store.send(.task).finish()
        await store.send(.seriesModeChanged(true)).finish()
        #expect(store.loadFailed && store.jpeg == nil && store.seriesJPEGs.isEmpty)
        await store.send(.saveTapped).finish()
        #expect(writes.value.isEmpty)
        await store.send(.retryTapped).finish()
        #expect(!store.loadFailed && store.seriesJPEGs == input.thumbnails)
        await store.send(.saveTapped).finish()
        #expect(store.saveStatus == .failed)
        let writing = store.send(.retryTapped)
        #expect(store.saveStatus == .saving)
        store.send(.saveTapped)
        store.send(.photoSelected(1))
        store.send(.selectFrame(1))
        store.send(.stripModeChanged(false))
        store.send(.formatSelected(.feed))
        store.send(.cancelTapped)
        #expect(store.isSeries && store.selectedIndex == 0 && store.format == .story)
        gate.continuation.yield(())
        await writing.finish()
        store.send(.selectFrame(1))
        await store.send(.saveTapped).finish()
        #expect(store.jpeg == input.thumbnails[1] && store.saveStatus == .saved)
        #expect(renders.value == 2 && writes.value == [input.thumbnails, input.thumbnails])
    }
}
