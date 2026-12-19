import ComposableArchitecture
import Foundation
import Models
import Testing
@testable import FilmStillFeature

@MainActor
@Suite(.serialized)
struct FilmStillFeatureTests {
    private let url = URL(fileURLWithPath: "/tmp/film-still.mp4")

    private func loadedState(
        jpeg: @escaping @Sendable (Double, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data = { _, _, _, _ in Data([2]) },
        stripJPEG: @escaping @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data = { _, _, _, _ in Data([3]) },
        seriesJPEGs: @escaping @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> [Data] = { _, _, _, _ in
            [Data([1]), Data([2]), Data([3])]
        },
        swatches: @escaping @Sendable (Double) async throws -> [Data] = { _ in [] }
    ) -> FilmStillFeature.State {
        var state = FilmStillFeature.State(url: url)
        state.duration = 3
        state.renderedJPEGs = [Data([1])]
        state.source = FilmStillSource(url: url, duration: { 3 }, jpeg: jpeg, stripJPEG: stripJPEG,
                                       seriesJPEGs: seriesJPEGs, swatches: swatches, thumbnails: { _ in [] })
        return state
    }

    @Test func firstFrameCanBeSharedWhileEightThumbnailsLoad() async {
        let (gate, completion) = AsyncStream<Void>.makeStream()
        defer { completion.finish() }
        let source = FilmStillSource(url: url, duration: { 3 }, jpeg: { time, format, _, _ in
            #expect(time == 0 && format == .story)
            return Data([1])
        }, stripJPEG: { _, _, _, _ in throw CocoaError(.featureUnsupported) }, seriesJPEGs: { _, _, _, _ in [] },
           swatches: { _ in [] }, thumbnails: { count in
            #expect(count == 8)
            var iterator = gate.makeAsyncIterator()
            _ = await iterator.next()
            return Array(repeating: Data([3]), count: count)
        })
        let store = TestStore(initialState: FilmStillFeature.State(url: url)) { FilmStillFeature() } withDependencies: {
            $0.stillSource = { url in
                #expect(url == source.url)
                return source
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.durationLoaded)
        await store.receive(\.frameRendered)
        #expect(store.state.duration == 3)
        #expect(store.state.jpeg == Data([1]) && !store.state.isRendering)
        #expect(store.state.thumbnails.isEmpty && store.state.isLoadingThumbnails)
        completion.finish()
        await store.receive(\.thumbnailsLoaded)
        #expect(store.state.thumbnails.count == 8 && !store.state.isLoadingThumbnails)
        #expect(store.state.jpeg == Data([1]))
        await store.finish()
    }

    @Test(arguments: [0, -1, Double.nan, Double.infinity])
    func invalidDurationAllowsRetryAndThumbnailFailureDoesNotBlockPreview(_ duration: Double) async {
        let attempts = LockIsolated(0)
        let store = TestStore(initialState: FilmStillFeature.State(url: url)) { FilmStillFeature() } withDependencies: {
            $0.stillSource = { url in
                FilmStillSource(url: url, duration: {
                    attempts.withValue { count in
                        count += 1
                        return count == 1 ? duration : 3
                    }
                }, jpeg: { _, _, _, _ in Data([1]) }, stripJPEG: { _, _, _, _ in throw CocoaError(.featureUnsupported) },
                   seriesJPEGs: { _, _, _, _ in [] }, swatches: { _ in [] }, thumbnails: { _ in throw CocoaError(.fileReadCorruptFile) })
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.durationLoaded)
        #expect(store.state.loadFailed && !store.state.isRendering)
        #expect(store.state.duration == 0 && store.state.jpeg == nil)
        await store.send(.retryTapped)
        await store.receive(\.durationLoaded)
        await store.receive(\.frameRendered)
        #expect(!store.state.loadFailed && store.state.jpeg == Data([1]))
        if store.state.isLoadingThumbnails { await store.receive(\.thumbnailsLoaded) }
        #expect(store.state.thumbnails.isEmpty && !store.state.isLoadingThumbnails)
        await store.finish()
    }

    @Test func dragCoalescesRequestsClampsToMovieAndRejectsStaleData() async {
        let clock = TestClock()
        let rendered = LockIsolated<[Double]>([])
        let state = loadedState(jpeg: { seconds, _, _, _ in
            rendered.withValue { $0.append(seconds) }
            return Data([2])
        })
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
            $0.stillWriter = { _ in
                Issue.record("A stale frame was saved")
                return .denied
            }
        }
        await store.send(.seek(.nan))
        await store.send(.seek(.infinity))
        await store.send(.seek(-1))
        store.exhaustivity = .off
        await store.send(.seek(1))
        let oldID = store.state.requestID
        await clock.advance(by: .milliseconds(60))
        await store.send(.seek(9))
        #expect(store.state.seconds == 3 && store.state.isRendering)
        #expect(store.state.jpeg == nil)
        await store.send(.frameRendered(oldID, Data([9])))
        await store.send(.saveTapped)
        #expect(store.state.saveStatus == .idle && store.state.jpeg == nil)
        await clock.advance(by: .milliseconds(79))
        #expect(rendered.value.isEmpty)
        await clock.advance(by: .milliseconds(1))
        await store.receive(\.frameRendered)
        #expect(rendered.value == [3])
        #expect(store.state.jpeg == Data([2]) && !store.state.isRendering)
        await store.send(.frameRendered(oldID, nil))
        #expect(!store.state.loadFailed && store.state.jpeg == Data([2]))
        await store.finish()
    }

    @Test func formatChangeCancelsPendingSeekAndRetriesTheSameSelection() async {
        let attempts = LockIsolated(0)
        let clock = TestClock()
        let state = loadedState(jpeg: { seconds, format, _, _ in
            #expect(seconds == 1.5 && format == .feed)
            return attempts.withValue { count in
                count += 1
                return count == 1 ? Data() : Data([4])
            }
        })
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.seek(1.5))
        await store.send(.formatSelected(.feed))
        await store.receive(\.frameRendered)
        #expect(store.state.loadFailed && store.state.jpeg == nil)
        await store.send(.retryTapped)
        await store.receive(\.frameRendered)
        await clock.advance(by: .seconds(1))
        #expect(store.state.jpeg == Data([4]) && !store.state.loadFailed)
        #expect(attempts.value == 2)
        await store.finish()
    }

    @Test func saveFreezesSelectionDeduplicatesAndAllowsPermissionAndFailureRetries() async {
        let (results, continuation) = AsyncStream<FilmPhotoSaveResult>.makeStream()
        defer { continuation.finish() }
        let writes = LockIsolated<[Data]>([])
        let store = TestStore(initialState: loadedState()) { FilmStillFeature() } withDependencies: {
            $0.stillWriter = { data in
                writes.withValue { $0.append(data) }
                var iterator = results.makeAsyncIterator()
                return await iterator.next() ?? .denied
            }
        }
        store.exhaustivity = .off
        await store.send(.saveTapped)
        let first = store.state.requestID
        await store.send(.saveTapped)
        await store.send(.seek(2))
        await store.send(.formatSelected(.feed))
        await store.send(.retryTapped)
        #expect(store.state.seconds == 0 && store.state.format == .story)
        #expect(store.state.saveStatus == .saving)
        continuation.yield(.denied)
        await store.receive(\.saveFinished)
        #expect(store.state.saveStatus == .denied)
        await store.send(.retryTapped)
        await store.send(.saveFinished(first, .ok(localIdentifier: "old")))
        #expect(store.state.saveStatus == .saving)
        continuation.yield(.failed("space"))
        await store.receive(\.saveFinished)
        #expect(store.state.saveStatus == .failed)
        await store.send(.saveTapped)
        continuation.yield(.ok(localIdentifier: "photo"))
        await store.receive(\.saveFinished)
        #expect(store.state.saveStatus == .saved)
        await store.send(.saveTapped)
        await store.send(.retryTapped)
        #expect(writes.value == Array(repeating: Data([1]), count: 3))
        await store.send(.formatSelected(.feed))
        await store.receive(\.frameRendered)
        #expect(store.state.saveStatus == .idle && store.state.jpeg == Data([2]))
        await store.finish()
    }

    @Test func rapidFormatAndCropChangesAlwaysRenderTheLastChoice() async {
        var state = loadedState(stripJPEG: { selection, format, _, _ in
            Data([selection.frames[1].seconds == 2 && format == .feed && selection.paper == .ink ? 7 : 3])
        })
        state.mode = .strip
        state.strip = FilmStripSelection(duration: state.duration)
        // 실제 사용 중에는 테스트 스토어처럼 액션 사이에 다음 런 루프를 기다리지 않는다.
        for _ in 0..<5 {
            let store = Store(initialState: state) { FilmStillFeature() } withDependencies: {
                $0.continuousClock = ContinuousClock()
            }
            store.send(.paperChanged(.ink))
            store.send(.selectFrame(1))
            store.send(.formatSelected(.feed))
            await store.send(.seek(2)).finish()
            #expect(store.jpeg == Data([7]))
            #expect(!store.isRendering)
        }
    }

    @Test func stripKeepsThreeChoicesAndSingleTimeAcrossModeAndFormatChanges() async throws {
        let clock = TestClock()
        let renders = LockIsolated<[FilmStripSelection]>([])
        var state = loadedState(jpeg: { seconds, format, _, _ in
            #expect(seconds == 1.25 && format == .feed)
            return Data([2])
        }, stripJPEG: { strip, format, _, _ in
            renders.withValue { $0.append(strip) }
            return format == .story ? Data([3]) : Data([4])
        })
        state.seconds = 1.25
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.stripModeChanged(true))
        await store.receive(\.frameRendered)
        let defaults = try #require(store.state.strip)
        #expect(defaults.frames.map(\.seconds) == [0.5, 1.5, 2.5])
        #expect(store.state.activeSeconds == 0.5 && store.state.jpeg == Data([3]))
        await store.send(.selectFrame(2))
        #expect(store.state.activeSeconds == 2.5 && store.state.jpeg == Data([3]))
        await store.send(.seek(20))
        await store.send(.positionChanged(index: 2, position: 2))
        await store.send(.positionChanged(index: 0, position: -1))
        #expect(store.state.selectedIndex == 0)
        await store.send(.seek(-1))
        #expect(store.state.jpeg == nil && store.state.isRendering)
        await clock.advance(by: .milliseconds(80))
        await store.receive(\.frameRendered)
        #expect(renders.value.count == 2)
        let edited = try #require(renders.value.last)
        #expect(edited.frames.map(\.seconds) == [0, 1.5, 3])
        #expect(edited.frames.map(\.position) == [0, 0.5, 1])
        await store.send(.paperChanged(.ink))
        await store.receive(\.frameRendered)
        await store.send(.formatSelected(.feed))
        await store.receive(\.frameRendered)
        let feed = try #require(renders.value.last)
        #expect(feed.frames == edited.frames && feed.paper == .ink)
        #expect(store.state.jpeg == Data([4]))
        await store.send(.selectFrame(2))
        await store.send(.stripModeChanged(false))
        await store.receive(\.frameRendered)
        #expect(store.state.activeSeconds == 1.25 && store.state.jpeg == Data([2]))
        await store.send(.paperChanged(.light))
        await store.send(.positionChanged(index: 2, position: 0))
        await store.send(.selectFrame(1))
        await store.send(.stripModeChanged(true))
        await store.receive(\.frameRendered)
        #expect(store.state.strip == feed && store.state.selectedIndex == 2)
        #expect(store.state.activeSeconds == 3 && store.state.format == .feed)
        await store.finish()
    }

    @Test func stripRejectsInvalidEditsAndCannotReplaceSingleWithLateJPEG() async {
        let clock = TestClock()
        var state = loadedState(stripJPEG: { _, _, _, _ in
            Issue.record("Superseded changes should not render")
            return Data([3])
        })
        state.mode = .strip
        state.strip = FilmStripSelection(duration: state.duration)
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        await store.send(.selectFrame(-1))
        await store.send(.selectFrame(3))
        await store.send(.positionChanged(index: 3, position: 0))
        await store.send(.positionChanged(index: 1, position: .infinity))
        await store.send(.positionChanged(index: 1, position: .nan))
        await store.send(.seek(.nan))
        await store.send(.paperChanged(.light))
        await store.send(.stripModeChanged(true))
        store.exhaustivity = .off
        await store.send(.positionChanged(index: 1, position: 0.7))
        let oldID = store.state.requestID
        await store.send(.stripModeChanged(false))
        await store.receive(\.frameRendered)
        await store.send(.frameRendered(oldID, Data([3])))
        await clock.advance(by: .seconds(1))
        #expect(!store.state.isStrip && store.state.jpeg == Data([2]))
        await store.finish()
    }

    @Test func failedStripDoesNotSavePartialPhotoAndSavingLocksAllControls() async {
        let attempts = LockIsolated(0)
        let writes = LockIsolated<[Data]>([])
        let (results, completion) = AsyncStream<FilmPhotoSaveResult>.makeStream()
        defer { completion.finish() }
        let state = loadedState(stripJPEG: { _, _, _, _ in
            let count = attempts.withValue { $0 += 1; return $0 }
            if count == 1 { throw CocoaError(.fileReadCorruptFile) }
            return Data([5])
        })
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.stillWriter = { data in
                writes.withValue { $0.append(data) }
                var iterator = results.makeAsyncIterator()
                return await iterator.next() ?? .denied
            }
        }
        store.exhaustivity = .off
        await store.send(.stripModeChanged(true))
        await store.receive(\.frameRendered)
        #expect(store.state.loadFailed && store.state.jpeg == nil)
        await store.send(.saveTapped)
        #expect(writes.value.isEmpty)
        await store.send(.retryTapped)
        await store.receive(\.frameRendered)
        await store.send(.saveTapped)
        #expect(store.state.saveStatus == .saving)
        store.exhaustivity = .on
        await store.send(.selectFrame(1))
        await store.send(.positionChanged(index: 2, position: 0))
        await store.send(.seek(2))
        await store.send(.stripModeChanged(false))
        await store.send(.paperChanged(.ink))
        await store.send(.formatSelected(.feed))
        await store.send(.saveTapped)
        completion.yield(.ok(localIdentifier: "strip"))
        await store.receive(\.saveFinished) { $0.saveStatus = .saved }
        await store.send(.selectFrame(2)) { $0.selectedIndex = 2 }
        await store.send(.saveTapped)
        #expect(writes.value == [Data([5])])
        await store.finish()
    }

    @Test func swatchesFollowTheSelectedSceneOnlyWhenGradingIsOpen() async {
        let requested = LockIsolated<[Double]>([])
        var state = loadedState(swatches: { seconds in
            requested.withValue { $0.append(seconds) }
            return FilmPrint.allCases.map { _ in Data([UInt8(seconds * 10)]) }
        })
        state.seconds = 1
        let store = Store(initialState: state) { FilmStillFeature() }
        await store.send(.formatSelected(.feed)).finish()
        #expect(requested.value.isEmpty && store.swatches.isEmpty)
        await store.send(.gradingChanged(true)).finish()
        let first = store.swatchID
        let firstSwatches = store.swatches
        #expect(firstSwatches.count == FilmPrint.allCases.count && firstSwatches.first == Data([10]))
        await store.send(.gradingChanged(true)).finish()
        await store.send(.printSelected(.tide)).finish()
        await store.send(.formatSelected(.story)).finish()
        #expect(requested.value == [1])
        await store.send(.stripModeChanged(true)).finish()
        #expect(store.swatches.first == Data([5]))
        store.send(.swatchesLoaded(first, firstSwatches))
        store.send(.selectFrame(2))
        store.send(.seek(3))
        store.send(.positionChanged(index: 2, position: 1))
        #expect(store.activeSeconds == 0.5 && store.swatches.first == Data([5]))
        await store.send(.gradingChanged(false)).finish()
        #expect(store.swatches.isEmpty)
        store.send(.selectFrame(2))
        #expect(requested.value == [1, 0.5])
        await store.send(.gradingChanged(true)).finish()
        #expect(store.swatches.first == Data([25]))
        await store.send(.stripModeChanged(false)).finish()
        #expect(store.swatches == firstSwatches)
        #expect(requested.value == [1, 0.5, 2.5, 1])
        #expect(store.grade.style == .tide)
    }

    @Test func intensityClampsAndDebouncesWithoutExposingStaleJPEG() async {
        let clock = TestClock()
        let rendered = LockIsolated<[FilmGrade]>([])
        var state = loadedState(jpeg: { _, _, grade, _ in
            rendered.withValue { $0.append(grade) }
            return Data([UInt8(grade.intensity)])
        })
        state.editor = .grading
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
            $0.stillWriter = { _ in
                Issue.record("A stale print was saved")
                return .denied
            }
        }
        await store.send(.intensityChanged(1))
        await store.send(.printSelected(.original))
        store.exhaustivity = .off
        await store.send(.printSelected(.sunset))
        await store.receive(\.frameRendered)
        await store.send(.intensityChanged(-50))
        let oldID = store.state.requestID
        #expect(store.state.grade.intensity == 0)
        await store.send(.intensityChanged(101))
        #expect(store.state.grade.intensity == 100)
        await store.send(.intensityChanged(37))
        let latestID = store.state.requestID
        await store.send(.intensityChanged(37))
        await store.send(.frameRendered(oldID, Data([0])))
        await store.send(.saveTapped)
        #expect(store.state.requestID == latestID && store.state.jpeg == nil)
        #expect(store.state.isRendering && store.state.saveStatus == .idle)
        await clock.advance(by: .milliseconds(50))
        await store.receive(\.frameRendered)
        #expect(store.state.jpeg == Data([37]))
        #expect(rendered.value.map(\.intensity) == [100, 37])
        await store.send(.printSelected(.original))
        await store.receive(\.frameRendered)
        await store.send(.intensityChanged(94))
        await store.send(.printSelected(.silver))
        await store.receive(\.frameRendered)
        #expect(rendered.value.last == FilmGrade(style: .silver, intensity: 37))
        await store.finish()
    }

    @Test func rapidSynchronousGradeAndModeChangesKeepTheLastRequest() async {
        let state = loadedState(jpeg: { _, _, grade, _ in
            Data([UInt8(grade.intensity)])
        }, stripJPEG: { _, format, grade, _ in
            Data([grade.style == .silver && format == .feed ? UInt8(grade.intensity) : 0])
        }, swatches: { seconds in
            FilmPrint.allCases.map { _ in Data([UInt8(seconds * 10)]) }
        })
        for _ in 0..<5 {
            let store = Store(initialState: state) { FilmStillFeature() } withDependencies: {
                $0.continuousClock = ContinuousClock()
            }
            store.send(.gradingChanged(true))
            store.send(.printSelected(.sunset))
            store.send(.intensityChanged(15))
            store.send(.stripModeChanged(true))
            store.send(.formatSelected(.feed))
            store.send(.printSelected(.silver))
            await store.send(.intensityChanged(62)).finish()
            #expect(!store.isRendering && store.jpeg == Data([62]))
            await store.send(.stripModeChanged(false)).finish()
            #expect(store.grade == FilmGrade(style: .silver, intensity: 62))
            #expect(store.jpeg == Data([62]) && store.swatches.first == Data([0]))
        }
    }

    @Test func closingGradingCancelsSwatchesAndRejectsLateResults() async {
        let (gate, completion) = AsyncStream<Void>.makeStream()
        defer { completion.finish() }
        let state = loadedState(swatches: { _ in
            var iterator = gate.makeAsyncIterator()
            _ = await iterator.next()
            return FilmPrint.allCases.map { _ in Data([3]) }
        })
        let store = TestStore(initialState: state) { FilmStillFeature() }
        store.exhaustivity = .off
        await store.send(.gradingChanged(true))
        let oldID = store.state.swatchID
        #expect(store.state.isLoadingSwatches)
        await store.send(.gradingChanged(false))
        #expect(!store.state.isLoadingSwatches)
        await store.send(.swatchesLoaded(oldID, FilmPrint.allCases.map { _ in Data([1]) }))
        await store.finish()
        #expect(store.state.swatches.isEmpty && store.state.jpeg == Data([1]))
    }

    @Test func unavailableSwatchesNeverBlockSavingOrAllowEditsDuringSave() async {
        let (results, completion) = AsyncStream<FilmPhotoSaveResult>.makeStream()
        defer { completion.finish() }
        var state = loadedState(swatches: { _ in throw CocoaError(.fileReadCorruptFile) })
        state.grade = FilmGrade(style: .tide, intensity: 78)
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.stillWriter = { data in
                #expect(data == Data([1]))
                var iterator = results.makeAsyncIterator()
                return await iterator.next() ?? .denied
            }
        }
        store.exhaustivity = .off
        await store.send(.gradingChanged(true))
        await store.receive(\.swatchesLoaded)
        await store.finish()
        #expect(store.state.swatches.isEmpty && !store.state.loadFailed)
        #expect(!store.state.isLoadingSwatches)
        await store.send(.saveTapped)
        store.exhaustivity = .on
        await store.send(.gradingChanged(false))
        await store.send(.printSelected(.silver))
        await store.send(.intensityChanged(0))
        completion.yield(.ok(localIdentifier: "print"))
        await store.receive(\.saveFinished) { $0.saveStatus = .saved }
        await store.finish()
    }

    @Test func seriesPreservesSlotOrderDuplicateTimesAndStripFraming() async throws {
        let count = LockIsolated(0)
        let clock = TestClock()
        var state = loadedState(seriesJPEGs: { selection, format, grade, _ in
            count.withValue { $0 += 1 }
            #expect(format == .feed && grade.style == .tide && grade.intensity == 55)
            return selection.frames.map { Data([UInt8($0.seconds * 10)]) }
        })
        state.seconds = 1.25
        state.grade = FilmGrade(style: .tide, intensity: 55)
        state.format = .feed
        state.mode = .strip
        state.strip = FilmStripSelection(frames: [
            FilmStripFrame(seconds: 3, position: 1), FilmStripFrame(seconds: 0), FilmStripFrame(seconds: 3, position: 0)
        ], paper: .ink)
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.seriesModeChanged(true))
        await store.receive(\.seriesRendered)
        #expect(store.state.isSeries && !store.state.isStrip)
        #expect(store.state.seriesJPEGs == [Data([30]), Data([0]), Data([30])])
        await store.send(.selectFrame(1))
        #expect(store.state.jpeg == Data([0]) && store.state.activeSeconds == 0)
        await store.send(.selectFrame(-1))
        await store.send(.selectFrame(3))
        await store.send(.paperChanged(.light))
        await store.send(.positionChanged(index: 0, position: 0))
        #expect(store.state.selectedIndex == 1 && count.value == 1)
        await store.send(.seek(2))
        #expect(store.state.seriesJPEGs.isEmpty && store.state.jpeg == nil)
        await store.send(.selectFrame(2))
        await clock.advance(by: .milliseconds(80))
        await store.receive(\.seriesRendered)
        #expect(store.state.seriesJPEGs == [Data([30]), Data([20]), Data([30])])
        #expect(store.state.jpeg == Data([30]) && count.value == 2)
        await store.send(.seriesModeChanged(false))
        await store.receive(\.frameRendered)
        #expect(store.state.isStrip && !store.state.isSeries && store.state.seriesJPEGs.isEmpty)
        let restored = try #require(store.state.strip)
        #expect(restored.frames.map(\.position) == [1, 0.5, 0] && restored.paper == .ink)
        #expect(restored.frames.map(\.seconds) == [3, 2, 3])
        await store.send(.seriesModeChanged(true))
        await store.receive(\.seriesRendered)
        await store.send(.stripModeChanged(false))
        await store.receive(\.frameRendered)
        #expect(!store.state.isStrip && !store.state.isSeries && store.state.activeSeconds == 1.25)
        await store.finish()
    }

    @Test func incompleteSeriesCannotBeSavedOrSharedAndRetryUsesAllThree() async {
        let attempts = LockIsolated(0)
        let state = loadedState(seriesJPEGs: { _, _, _, _ in
            let index = attempts.withValue { $0 += 1; return $0 }
            switch index {
            case 1: throw CocoaError(.fileReadCorruptFile)
            case 2: return [Data([1]), Data([2])]
            case 3: return [Data([1]), Data(), Data([3])]
            default: return [Data([3]), Data([2]), Data([1])]
            }
        })
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.seriesWriter = { _ in
                Issue.record("Partial batch was saved")
                return .failed
            }
        }
        store.exhaustivity = .off
        await store.send(.seriesModeChanged(true))
        for _ in 0..<3 {
            await store.receive(\.seriesRendered)
            #expect(store.state.loadFailed && store.state.seriesJPEGs.isEmpty && store.state.jpeg == nil)
            await store.send(.saveTapped)
            #expect(store.state.saveStatus == .idle)
            await store.send(.retryTapped)
        }
        await store.receive(\.seriesRendered)
        #expect(!store.state.loadFailed && store.state.jpeg == Data([3]))
        #expect(store.state.seriesJPEGs.count == 3)
        await store.finish()
    }

    @Test func batchSaveKeepsAllItemsLocksEditingAndIgnoresLateResults() async {
        let (results, completion) = AsyncStream<FilmPhotoBatchResult>.makeStream()
        defer { completion.finish() }
        let writes = LockIsolated<[[Data]]>([])
        let batch = [Data([4]), Data([2]), Data([4])]
        let state = loadedState(seriesJPEGs: { _, _, _, _ in batch })
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.stillWriter = { _ in
                Issue.record("Series must use the batch writer")
                return .denied
            }
            $0.seriesWriter = { images in
                writes.withValue { $0.append(images) }
                var iterator = results.makeAsyncIterator()
                return await iterator.next() ?? .failed
            }
        }
        store.exhaustivity = .off
        await store.send(.seriesModeChanged(true))
        await store.receive(\.seriesRendered)
        await store.send(.selectFrame(1))
        await store.send(.saveTapped)
        let first = store.state.requestID
        store.exhaustivity = .on
        await store.send(.seriesModeChanged(false))
        await store.send(.stripModeChanged(true))
        await store.send(.stripModeChanged(false))
        await store.send(.selectFrame(2))
        await store.send(.seek(3))
        await store.send(.formatSelected(.feed))
        await store.send(.gradingChanged(true))
        await store.send(.saveTapped)
        await store.send(.saveFinished(first, .ok(localIdentifier: "wrong")))
        completion.yield(.denied)
        await store.receive(\.seriesSaveFinished) { $0.saveStatus = .denied }
        #expect(store.state.seriesJPEGs == batch && store.state.jpeg == batch[1])
        store.exhaustivity = .off
        await store.send(.retryTapped)
        await store.send(.seriesSaveFinished(first, .saved))
        #expect(store.state.saveStatus == .saving)
        completion.yield(.failed)
        await store.receive(\.seriesSaveFinished)
        #expect(store.state.saveStatus == .failed)
        await store.send(.saveTapped)
        completion.yield(.saved)
        await store.receive(\.seriesSaveFinished)
        await store.send(.selectFrame(2))
        await store.send(.saveTapped)
        #expect(store.state.saveStatus == .saved && store.state.jpeg == batch[2])
        #expect(writes.value == [batch, batch, batch])
        await store.finish()
    }

    @Test func seriesSelectionRefreshesOnlySwatchesAndLateBatchesCannotReplaceLatestEdit() async {
        let renders = LockIsolated(0)
        let state = loadedState(seriesJPEGs: { _, format, grade, _ in
            renders.withValue { $0 += 1 }
            let tag: UInt8 = format == .feed && grade.style == .silver ? 9 : 0
            return [Data([1]), Data([2]), Data([tag])]
        }, swatches: { seconds in FilmPrint.allCases.map { _ in Data([UInt8(seconds * 10)]) } })
        let store = Store(initialState: state) { FilmStillFeature() }
        await store.send(.seriesModeChanged(true)).finish()
        let oldID = store.requestID
        let oldBatch = store.seriesJPEGs
        await store.send(.gradingChanged(true)).finish()
        await store.send(.selectFrame(2)).finish()
        #expect(store.swatches.first == Data([25]) && renders.value == 1)
        store.send(.stripModeChanged(true))
        store.send(.seriesModeChanged(true))
        store.send(.formatSelected(.feed))
        await store.send(.printSelected(.silver)).finish()
        store.send(.seriesRendered(oldID, oldBatch))
        #expect(store.jpeg == Data([9]) && store.seriesJPEGs.count == 3)
        await store.send(.stripModeChanged(true)).finish()
        store.send(.seriesRendered(oldID, oldBatch))
        #expect(store.isStrip && !store.isSeries && store.jpeg == Data([3]) && store.seriesJPEGs.isEmpty)
    }

    @Test func coverSuggestionIsOptionalSingleLineAndStopsAtWholeGraphemes() {
        let title = "제주\r\n겨울\t여행 "
        let suggested = FilmStillFeature.State(url: url, title: title)
        #expect(suggested.cover.paper == .none)
        #expect(suggested.cover.title == "제주 겨울 여행 ")
        #expect(FilmStillFeature.State(url: url).cover.title.isEmpty)
        let expected = String(repeating: "눈", count: 22) + "👩🏽‍🚀e\u{301}"
        let pasted = expected + String(repeating: "あ", count: 10_000)
        let cut = FilmStillFeature.State(url: url, title: pasted)
        #expect(cut.cover.title.count == 24 && cut.cover.title == expected)
    }

    @Test func coverTabCancelsSwatchesWithoutChangingPhotoOrSaveStatus() async {
        let (gate, completion) = AsyncStream<Void>.makeStream()
        defer { completion.finish() }
        var state = loadedState(swatches: { _ in
            var iterator = gate.makeAsyncIterator()
            _ = await iterator.next()
            return FilmPrint.allCases.map { _ in Data([3]) }
        })
        state.saveStatus = .saved
        let store = TestStore(initialState: state) { FilmStillFeature() }
        store.exhaustivity = .off
        await store.send(.gradingChanged(true))
        let oldID = store.state.swatchID
        await store.send(.coverEditorChanged(true))
        await store.send(.swatchesLoaded(oldID, FilmPrint.allCases.map { _ in Data([3]) }))
        #expect(store.state.swatches.isEmpty && store.state.isDesigningCover && !store.state.isGrading)
        await store.send(.gradingChanged(false))
        #expect(!store.state.isDesigningCover && !store.state.isGrading)
        await store.send(.coverEditorChanged(true))
        await store.send(.gradingChanged(true))
        #expect(store.state.isGrading && !store.state.isDesigningCover)
        await store.send(.gradingChanged(false))
        #expect(store.state.requestID == state.requestID && store.state.jpeg == state.jpeg)
        #expect(store.state.saveStatus == .saved)
        await store.finish()
    }

    @Test func typingCoverTitleKeepsTrailingSpaceAndInvalidatesThePreviousPhotoImmediately() async {
        let clock = TestClock()
        let renders = LockIsolated<[PrintCover]>([])
        var state = loadedState(jpeg: { _, _, _, cover in
            renders.withValue { $0.append(cover) }
            return Data([7])
        })
        state.editor = .cover
        state.cover = PrintCover(paper: .white, title: "제주")
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
            $0.stillWriter = { _ in
                Issue.record("Previous cover was saved during typing")
                return .failed("stale")
            }
        }
        store.exhaustivity = .off
        await store.send(.coverTitleChanged("제주 "))
        let oldID = store.state.requestID
        #expect(store.state.cover.title == "제주 ")
        #expect(store.state.jpeg == nil && store.state.isRendering)
        await store.send(.saveTapped)
        await store.send(.coverTitleChanged("제주\n밤"))
        let latest = store.state.requestID
        await store.send(.coverTitleChanged("제주 밤"))
        await store.send(.frameRendered(oldID, Data([8])))
        #expect(store.state.requestID == latest && store.state.jpeg == nil)
        await clock.advance(by: .milliseconds(99))
        #expect(renders.value.isEmpty)
        await clock.advance(by: .milliseconds(1))
        await store.receive(\.frameRendered)
        #expect(renders.value.map(\.title) == ["제주 밤"])
        #expect(store.state.jpeg == Data([7]))
        await store.send(.coverTitleChanged(""))
        await clock.advance(by: .milliseconds(100))
        await store.receive(\.frameRendered)
        #expect(renders.value.last?.title == "")
        await store.finish()
    }

    @Test func coverFlowsThroughEveryLayoutWithoutOverwritingStripPaperOrHiddenTitle() async {
        let covers = LockIsolated<[PrintCover]>([])
        var state = loadedState(jpeg: { _, _, _, cover in
            covers.withValue { $0.append(cover) }
            return Data([1])
        }, stripJPEG: { strip, _, _, cover in
            #expect(strip.paper == .ink)
            covers.withValue { $0.append(cover) }
            return Data([2])
        }, seriesJPEGs: { _, _, _, cover in
            covers.withValue { $0.append(cover) }
            return [Data([3]), Data([4]), Data([5])]
        })
        state.cover.title = "겨울 바다"
        state.strip = FilmStripSelection(duration: state.duration)
        state.strip?.paper = .ink
        let store = Store(initialState: state) { FilmStillFeature() }
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.coverPaperSelected(.white)).finish()
        await store.send(.stripModeChanged(true)).finish()
        await store.send(.gradingChanged(false)).finish()
        await store.send(.paperChanged(.light)).finish()
        await store.send(.seriesModeChanged(true)).finish()
        store.send(.selectFrame(1))
        #expect(store.jpeg == Data([4]))
        #expect(covers.value == Array(repeating: PrintCover(paper: .white, title: "겨울 바다"), count: 3))
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.coverPaperSelected(.none)).finish()
        store.send(.coverTitleChanged(""))
        await store.send(.stripModeChanged(true)).finish()
        #expect(store.strip?.paper == .ink && store.cover.title == "겨울 바다")
        await store.send(.coverPaperSelected(.ink)).finish()
        #expect(covers.value.last == PrintCover(paper: .ink, title: "겨울 바다"))
    }

    @Test func rapidSeriesCoverChangesClearWholeBatchAndRetryWithTheLatestTitle() async {
        let clock = TestClock()
        let attempts = LockIsolated<[PrintCover]>([])
        var state = loadedState(seriesJPEGs: { _, _, _, cover in
            let count = attempts.withValue { $0.append(cover); return $0.count }
            if count == 1 { throw CocoaError(.fileReadCorruptFile) }
            return Array(repeating: Data([9]), count: 3)
        })
        state.editor = .cover
        state.cover = PrintCover(paper: .ink, title: "첫 제목")
        state.mode = .series
        state.strip = FilmStripSelection(duration: state.duration)
        state.renderedJPEGs = [Data([1]), Data([2]), Data([3])]
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.coverTitleChanged("중간"))
        #expect(store.state.seriesJPEGs.isEmpty && store.state.jpeg == nil)
        await store.send(.coverTitleChanged("마지막"))
        await store.send(.coverPaperSelected(.white))
        await store.receive(\.seriesRendered)
        #expect(store.state.loadFailed && store.state.seriesJPEGs.isEmpty)
        await store.send(.retryTapped)
        await store.receive(\.seriesRendered)
        await clock.advance(by: .milliseconds(200))
        #expect(attempts.value == Array(repeating: PrintCover(paper: .white, title: "마지막"), count: 2))
        #expect(store.state.seriesJPEGs.count == 3 && !store.state.loadFailed)
        await store.finish()
    }

    @Test func photoWriteLocksCoverAndTitle() async {
        var state = loadedState()
        state.editor = .cover
        state.cover = PrintCover(paper: .white, title: "기록")
        state.saveStatus = .saving
        let store = TestStore(initialState: state) { FilmStillFeature() }
        await store.send(.coverEditorChanged(false))
        await store.send(.gradingChanged(false))
        await store.send(.gradingChanged(true))
        await store.send(.coverPaperSelected(.ink))
        await store.send(.coverTitleChanged("변경"))
    }

    @Test func openingAnotherFilmReadsStyleWithoutApplyingIt() async {
        let saved = SavedPrintStyle(format: .feed, grade: .init(style: .sunset, intensity: 57),
                                    coverPaper: .ink, stripPaper: .ink)
        let initial = FilmStillFeature.State(url: url, title: "새 필름")
        let store = TestStore(initialState: initial) { FilmStillFeature() } withDependencies: {
            $0.savedPrintStyle.read = { saved }
            $0.stillSource = { url in
                FilmStillSource(url: url, duration: { 3 }, jpeg: { seconds, format, grade, cover in
                    #expect(seconds == 0 && format == .story && grade == FilmGrade())
                    #expect(cover == PrintCover(paper: .none, title: "새 필름"))
                    return Data([1])
                }, stripJPEG: { _, _, _, _ in throw CocoaError(.featureUnsupported) },
                   seriesJPEGs: { _, _, _, _ in [] }, swatches: { _ in [] },
                   thumbnails: { _ in throw CocoaError(.fileReadCorruptFile) })
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.durationLoaded)
        await store.receive(\.frameRendered)
        #expect(store.state.savedStyle == saved && store.state.currentStyle == initial.currentStyle)
        #expect(store.state.strip == nil && store.state.cover.title == "새 필름")
        await store.finish()
    }

    @Test func bookmarkNormalizesOriginalAndOnlyChangesOnSuccessfulWrites() async {
        let previous = SavedPrintStyle(format: .feed, grade: .init(style: .tide), coverPaper: .white, stripPaper: .ink)
        let stored = LockIsolated<SavedPrintStyle?>(previous)
        let writes = LockIsolated<[SavedPrintStyle?]>([])
        let allow = LockIsolated(false)
        var state = loadedState()
        state.grade = FilmGrade(style: .original, intensity: 34)
        state.cover.title = "다른 필름으로 넘기지 않는 제목"
        state.saveStatus = .saved
        let style = state.currentStyle
        #expect(style.grade == FilmGrade())
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.savedPrintStyle.read = { stored.value }
            $0.savedPrintStyle.write = { style in
                writes.withValue { $0.append(style) }
                guard allow.value else { return false }
                stored.withValue { $0 = style }
                return true
            }
        }
        await store.send(.refreshStyle) { $0.savedStyle = previous }
        await store.send(.bookmarkStyle) { $0.styleWriteFailed = true }
        #expect(stored.value == previous)
        allow.withValue { $0 = true }
        await store.send(.bookmarkStyle) {
            $0.styleWriteFailed = false
            $0.savedStyle = style
        }
        await store.send(.bookmarkStyle)
        await store.send(.applyStyle)
        #expect(store.state.grade.intensity == 34 && stored.value == style)
        allow.withValue { $0 = false }
        await store.send(.removeStyle) { $0.styleWriteFailed = true }
        #expect(stored.value == style)
        allow.withValue { $0 = true }
        await store.send(.removeStyle) {
            $0.styleWriteFailed = false
            $0.savedStyle = nil
        }
        await store.send(.removeStyle)
        await store.send(.applyStyle)
        #expect(stored.value == nil && writes.value == [style, style, nil, nil])
        #expect(store.state.jpeg == state.jpeg && store.state.saveStatus == .saved)
    }

    @Test func applyingStyleRendersOnceAndKeepsSeriesSelectionTitleAndPosition() async {
        let style = SavedPrintStyle(format: .feed, grade: .init(style: .silver, intensity: 55),
                                    coverPaper: .ink, stripPaper: .ink)
        let expected = FilmStripSelection(frames: [
            FilmStripFrame(seconds: 2, position: 1), FilmStripFrame(seconds: 0), FilmStripFrame(seconds: 2, position: 0)
        ], paper: .ink)
        let requests = LockIsolated(0)
        var state = loadedState(seriesJPEGs: { strip, format, grade, cover in
            requests.withValue { $0 += 1 }
            #expect(strip == expected && format == style.format && grade == style.grade)
            #expect(cover == PrintCover(paper: .ink, title: "현재 필름"))
            return [Data([1]), Data([2]), Data([3])]
        })
        state.cover.title = "현재 필름"
        state.seconds = 1.25
        state.mode = .series
        state.selectedIndex = 2
        state.strip = FilmStripSelection(frames: expected.frames, paper: .light)
        state.savedStyle = style
        state.saveStatus = .saved
        state.renderedJPEGs = Array(repeating: Data([9]), count: 3)
        let store = TestStore(initialState: state) { FilmStillFeature() }
        store.exhaustivity = .off
        await store.send(.applyStyle)
        #expect(store.state.seriesJPEGs.isEmpty && store.state.isRendering && store.state.saveStatus == .idle)
        await store.receive(\.seriesRendered)
        #expect(store.state.activeSeconds == 2 && store.state.seconds == 1.25 && store.state.jpeg == Data([3]))
        #expect(store.state.currentStyle == style && store.state.strip == expected)
        await store.send(.applyStyle)
        await store.finish()
        #expect(requests.value == 1 && store.state.requestID == state.requestID + 1)
    }

    @Test func hiddenPaperAndZeroStrengthDoNotInvalidateSavedPhoto() async {
        var state = loadedState(stripJPEG: { selection, _, _, _ in
            #expect(selection.paper == .ink)
            return Data([3])
        })
        state.saveStatus = .saved
        state.savedStyle = SavedPrintStyle(format: .story, grade: .init(style: .sunset, intensity: 0),
                                           coverPaper: .none, stripPaper: .ink)
        let store = TestStore(initialState: state) { FilmStillFeature() }
        store.exhaustivity = .off
        await store.send(.applyStyle)
        #expect(store.state.currentStyle == store.state.savedStyle)
        #expect(store.state.jpeg == state.jpeg && store.state.requestID == state.requestID)
        #expect(store.state.saveStatus == .saved && store.state.mode == .single)
        await store.send(.stripModeChanged(true))
        await store.receive(\.frameRendered)
        #expect(store.state.strip?.paper == .ink && store.state.jpeg == Data([3]))
        await store.finish()
    }

    @Test(arguments: [PrintPaper.none, .white])
    func stripPaperOnlyRendersIfVisible(cover: PrintPaper) async {
        var state = loadedState()
        state.mode = .strip
        state.cover.paper = cover
        state.strip = FilmStripSelection(duration: state.duration)
        state.savedStyle = SavedPrintStyle(format: state.format, grade: state.grade, coverPaper: cover, stripPaper: .ink)
        let store = Store(initialState: state) { FilmStillFeature() }
        await store.send(.applyStyle).finish()
        #expect(store.strip?.paper == .ink)
        #expect(store.requestID == (cover == .none ? 1 : 0))
        #expect(store.jpeg == (cover == .none ? Data([3]) : state.jpeg))
    }

    @Test func photoWriteLocksStyleCommands() async {
        var state = loadedState()
        state.saveStatus = .saving
        state.savedStyle = SavedPrintStyle(format: .feed, grade: .init(), coverPaper: .ink, stripPaper: .ink)
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.savedPrintStyle.write = { _ in
                Issue.record("Photo save must lock style changes")
                return true
            }
        }
        await store.send(.refreshStyle)
        await store.send(.bookmarkStyle)
        await store.send(.applyStyle)
        await store.send(.removeStyle)
    }

    @Test func closingClearsTheRendererAndCancelsPendingFrameWork() async {
        let clock = TestClock()
        let state = loadedState(jpeg: { _, _, _, _ in
            Issue.record("A closed screen started decoding")
            return Data()
        })
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.seek(2))
        let oldID = store.state.requestID
        await store.send(.cancelTapped)
        await store.send(.frameRendered(oldID, Data([1])))
        await clock.advance(by: .seconds(1))
        #expect(store.state.source == nil && store.state.jpeg == nil)
        #expect(!store.state.isRendering && store.state.thumbnails.isEmpty)
        await store.finish()
    }

    @Test func shareItemsKeepTheExactBytesAndNumbersEvenWhenTwoMomentsMatch() {
        let images = [Data([9]), Data([1]), Data([9])]
        let items = SharedStill.numbered(images)
        #expect(items.map(\.data) == images)
        #expect(items.map(\.filename) == ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
    }
}
