import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

@MainActor
@Suite(.serialized)
struct PanoramaFeatureTests {
    private func loadedPhoto(
        count: Int = 1,
        panorama: @escaping @Sendable (Int, Double, FilmGrade) async throws -> [Data] = { count, _, _ in
            (1...count).map { Data([UInt8($0)]) }
        }
    ) throws -> FilmStillFeature.State {
        let context = try #require(CGContext(data: nil, width: 30, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let photos = try PrintPhotoSet(images: Array(repeating: image, count: count),
                                       thumbnails: Array(repeating: Data([9]), count: count))
        var state = FilmStillFeature.State(photos: photos)
        state.renderedJPEGs = [Data([9])]
        state.source = FilmStillSource(
            url: nil, photoID: photos.id,
            duration: { throw CocoaError(.featureUnsupported) },
            jpeg: { key, _, _, _ in
                #expect(key == 0)
                return Data([9])
            },
            stripJPEG: { _, _, _, _ in throw CocoaError(.featureUnsupported) },
            seriesJPEGs: { _, _, _, _ in throw CocoaError(.featureUnsupported) },
            panoramaJPEGs: panorama,
            swatches: { key in
                #expect(key == 0)
                return FilmPrint.allCases.map { _ in Data([7]) }
            },
            thumbnails: { _ in [] }
        )
        return state
    }

    @Test(arguments: [0, 2, 3])
    func onlyOnePickedPhotoAllowsPanorama(photoCount: Int) async throws {
        var state: FilmStillFeature.State
        if photoCount == 0 {
            state = FilmStillFeature.State(url: URL(fileURLWithPath: "/tmp/film.mp4"))
            state.duration = 3
        } else {
            state = try loadedPhoto(count: photoCount)
        }
        let store = TestStore(initialState: state) { FilmStillFeature() }
        await store.send(.panoramaChanged(true))
        await store.send(.panoramaCountChanged(3))
        await store.send(.panoramaPositionChanged(0))
        await store.send(.panoramaPageSelected(1))
        await store.send(.panoramaChanged(false))
        #expect(store.state == state)
    }

    @Test func panoramaSharesTheGradeAndPreservesTheOriginalCoverAndStyle() async throws {
        let grades = LockIsolated<[FilmGrade]>([])
        var state = try loadedPhoto { count, position, grade in
            #expect(count == 2 && position == 0.5)
            grades.withValue { $0.append(grade) }
            return [Data([1]), Data([2])]
        }
        state.editor = .cover
        state.cover = PrintCover(paper: .ink, title: "동해")
        state.grade = FilmGrade(style: .tide, intensity: 70)
        state.savedStyle = SavedPrintStyle(format: .feed, grade: .init(), coverPaper: .white, stripPaper: .ink)
        let store = Store(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.savedPrintStyle.write = { _ in
                Issue.record("Panorama must not write a still style")
                return true
            }
            $0.savedPrintStyle.read = {
                Issue.record("Panorama must not reload a still style")
                return nil
            }
        }
        await store.send(.panoramaChanged(true)).finish()
        #expect(store.isPanorama && !store.isSeries && !store.isStrip)
        #expect(store.outputCount == 2 && store.frameCount == 1 && store.editor == .scene)
        #expect(store.panoramaPage == nil && store.seriesJPEGs == [Data([1]), Data([2])])
        let id = store.requestID
        store.send(.formatSelected(.feed))
        store.send(.coverEditorChanged(true))
        store.send(.coverPaperSelected(.white))
        store.send(.coverTitleChanged("다른 제목"))
        store.send(.applyStyle)
        store.send(.bookmarkStyle)
        store.send(.removeStyle)
        store.send(.refreshStyle)
        store.send(.stripModeChanged(true))
        store.send(.seriesModeChanged(true))
        store.send(.panoramaChanged(true))
        #expect(store.editor == .scene && store.requestID == id)
        #expect(store.format == .story && store.cover == state.cover && store.savedStyle == state.savedStyle)
        await store.send(.gradingChanged(true)).finish()
        #expect(store.isGrading && store.swatches.count == FilmPrint.allCases.count)
        await store.send(.printSelected(.sunset)).finish()
        #expect(grades.value == [state.grade, FilmGrade(style: .sunset, intensity: 70)])
        await store.send(.gradingChanged(false)).finish()
        #expect(store.editor == .scene && store.swatches.isEmpty)
        await store.send(.panoramaChanged(false)).finish()
        #expect(store.mode == .single && store.outputCount == 1 && store.isDesigningCover)
        #expect(store.cover == state.cover && store.format == .story)
        #expect(store.grade == FilmGrade(style: .sunset, intensity: 70))
        #expect(store.seriesJPEGs.isEmpty && store.jpeg == Data([9]))
    }

    @Test func pageZoomDoesNotChangeTheBatchOrTriggerRendering() async throws {
        let state = try loadedPhoto()
        let store = Store(initialState: state) { FilmStillFeature() }
        await store.send(.panoramaChanged(true)).finish()
        let first = store.requestID
        store.send(.panoramaCountChanged(1))
        store.send(.panoramaCountChanged(4))
        store.send(.panoramaCountChanged(2))
        store.send(.panoramaPageSelected(-1))
        store.send(.panoramaPageSelected(2))
        #expect(store.panoramaPage == nil && store.requestID == first)
        store.send(.panoramaPageSelected(1))
        #expect(store.jpeg == Data([2]) && store.requestID == first)
        await store.send(.panoramaCountChanged(3)).finish()
        #expect(store.panoramaPage == nil && store.panoramaCount == 3 && store.outputCount == 3)
        let current = store.requestID
        store.send(.panoramaPageSelected(2))
        #expect(store.jpeg == Data([3]) && store.selectedIndex == 0)
        let files = SharedStill.numbered(store.seriesJPEGs)
        #expect(files.map(\.data) == [Data([1]), Data([2]), Data([3])])
        #expect(files.map(\.filename) == ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
        store.send(.panoramaPageSelected(nil))
        #expect(store.panoramaPage == nil && store.requestID == current)
        store.send(.panoramaPageSelected(2))
        await store.send(.panoramaCountChanged(2)).finish()
        #expect(store.panoramaPage == nil && store.outputCount == 2 && store.jpeg == Data([1]))
    }

    @Test func rapidDragClampsCoordinatesAndCancelsPriorWork() async throws {
        let positions = LockIsolated<[Double]>([])
        let clock = TestClock()
        let state = try loadedPhoto { _, position, _ in
            positions.withValue { $0.append(position) }
            return [Data([1]), Data([2])]
        }
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.panoramaChanged(true))
        await store.receive(\.seriesRendered)
        let initial = store.state.requestID
        await store.send(.panoramaPositionChanged(.nan))
        await store.send(.panoramaPositionChanged(.infinity))
        await store.send(.panoramaPositionChanged(0.5))
        #expect(store.state.requestID == initial)
        await store.send(.panoramaPositionChanged(-2))
        let stale = store.state.requestID
        #expect(store.state.panoramaPosition == 0)
        await store.send(.panoramaPositionChanged(8))
        let current = store.state.requestID
        #expect(store.state.panoramaPosition == 1)
        await store.send(.seriesRendered(stale, [Data([9]), Data([9])]))
        await store.send(.frameRendered(current, Data([9])))
        await store.send(.saveTapped)
        #expect(store.state.isRendering && store.state.jpeg == nil && store.state.seriesJPEGs.isEmpty)
        #expect(store.state.saveStatus == .idle)
        await clock.advance(by: .milliseconds(15))
        #expect(positions.value == [0.5])
        await clock.advance(by: .milliseconds(1))
        await store.receive(\.seriesRendered)
        #expect(positions.value == [0.5, 1])
        await store.send(.panoramaPositionChanged(0.5))
        let closing = store.state.requestID
        await store.send(.cancelTapped)
        await store.send(.seriesRendered(closing, [Data([4]), Data([5])]))
        await clock.advance(by: .seconds(1))
        #expect(store.state.photos == nil && store.state.seriesJPEGs.isEmpty && store.state.source == nil)
        #expect(positions.value == [0.5, 1])
        await store.finish()
    }

    @Test func returningToSingleRejectsLatePagesAndRestoresThePrintTools() async throws {
        let state = try loadedPhoto()
        let store = Store(initialState: state) { FilmStillFeature() }
        let start = store.send(.panoramaChanged(true))
        let id = store.requestID
        let back = store.send(.panoramaChanged(false))
        store.send(.seriesRendered(id, [Data([2]), Data([3])]))
        await start.finish()
        await back.finish()
        #expect(store.isGrading && store.swatches.count == FilmPrint.allCases.count)
        #expect(store.jpeg == Data([9]) && store.seriesJPEGs.isEmpty && !store.loadFailed)
    }

    @Test(arguments: [0, 1, 2])
    func retryRequiresEveryPageAndSavesOnceEvenWhenZoomed(failure: Int) async throws {
        let renders = LockIsolated(0)
        let batches = LockIsolated<[[Data]]>([])
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let pages = [Data([1]), Data([2])]
        let state = try loadedPhoto { _, _, _ in
            let first = renders.withValue { count in
                count += 1
                return count == 1
            }
            guard first else { return pages }
            if failure == 0 { throw CocoaError(.fileReadCorruptFile) }
            return failure == 1 ? [Data([1])] : [Data([1]), Data()]
        }
        let store = Store(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.stillWriter = { _ in
                Issue.record("A zoomed page is never saved by itself")
                return .denied
            }
            $0.seriesWriter = { images in
                let attempt = batches.withValue { writes in
                    writes.append(images)
                    return writes.count
                }
                if attempt == 1 { return .denied }
                if attempt == 2 { return .failed }
                var iterator = gate.stream.makeAsyncIterator()
                _ = await iterator.next()
                return .saved
            }
        }
        await store.send(.panoramaChanged(true)).finish()
        #expect(store.loadFailed && store.jpeg == nil && store.seriesJPEGs.isEmpty)
        await store.send(.saveTapped).finish()
        #expect(batches.value.isEmpty)
        await store.send(.retryTapped).finish()
        store.send(.panoramaPageSelected(1))
        await store.send(.saveTapped).finish()
        #expect(store.saveStatus == .denied)
        await store.send(.retryTapped).finish()
        #expect(store.saveStatus == .failed)
        let saving = store.send(.retryTapped)
        #expect(store.saveStatus == .saving)
        let id = store.requestID
        store.send(.saveTapped)
        store.send(.panoramaChanged(false))
        store.send(.panoramaCountChanged(3))
        store.send(.panoramaPositionChanged(0))
        store.send(.panoramaPageSelected(0))
        store.send(.gradingChanged(true))
        store.send(.cancelTapped)
        store.send(.saveFinished(id, .denied))
        #expect(store.isPanorama && store.editor == .scene && store.panoramaPage == 1)
        #expect(store.panoramaPosition == 0.5 && store.outputCount == 2 && store.saveStatus == .saving)
        gate.continuation.yield(())
        await saving.finish()
        store.send(.panoramaPageSelected(nil))
        await store.send(.saveTapped).finish()
        #expect(store.saveStatus == .saved && store.requestID == id)
        #expect(renders.value == 2 && batches.value == [pages, pages, pages])
    }
}
