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
        jpeg: @escaping @Sendable (Double, FilmStillFormat) async throws -> Data = { _, _ in Data([2]) },
        stripJPEG: @escaping @Sendable (FilmStripSelection, FilmStillFormat) async throws -> Data = { _, _ in Data([3]) }
    ) -> FilmStillFeature.State {
        var state = FilmStillFeature.State(url: url)
        state.duration = 3
        state.jpeg = Data([1])
        state.source = FilmStillSource(url: url, duration: { 3 }, jpeg: jpeg, stripJPEG: stripJPEG, thumbnails: { _ in [] })
        return state
    }

    @Test func firstFrameCanBeSharedWhileEightThumbnailsLoad() async {
        let (gate, completion) = AsyncStream<Void>.makeStream()
        defer { completion.finish() }
        let source = FilmStillSource(url: url, duration: { 3 }, jpeg: { time, format in
            #expect(time == 0 && format == .story)
            return Data([1])
        }, stripJPEG: { _, _ in throw CocoaError(.featureUnsupported) }, thumbnails: { count in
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
        #expect(store.state.thumbnails.isEmpty)
        completion.finish()
        await store.receive(\.thumbnailsLoaded)
        #expect(store.state.thumbnails.count == 8)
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
                }, jpeg: { _, _ in Data([1]) }, stripJPEG: { _, _ in throw CocoaError(.featureUnsupported) },
                   thumbnails: { _ in throw CocoaError(.fileReadCorruptFile) })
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
        #expect(store.state.thumbnails.isEmpty)
        await store.finish()
    }

    @Test func dragCoalescesRequestsClampsToMovieAndRejectsStaleData() async {
        let clock = TestClock()
        let rendered = LockIsolated<[Double]>([])
        let state = loadedState(jpeg: { seconds, _ in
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
        let state = loadedState(jpeg: { seconds, format in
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
        var state = loadedState(stripJPEG: { selection, format in
            Data([selection.frames[1].seconds == 2 && format == .feed && selection.paper == .ink ? 7 : 3])
        })
        state.isStrip = true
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
        var state = loadedState(jpeg: { seconds, format in
            #expect(seconds == 1.25 && format == .feed)
            return Data([2])
        }, stripJPEG: { strip, format in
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
        var state = loadedState(stripJPEG: { _, _ in
            Issue.record("Superseded changes should not render")
            return Data([3])
        })
        state.isStrip = true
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
        let state = loadedState(stripJPEG: { _, _ in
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

    @Test func closingClearsTheRendererAndCancelsPendingFrameWork() async {
        let clock = TestClock()
        let state = loadedState(jpeg: { _, _ in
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
}
