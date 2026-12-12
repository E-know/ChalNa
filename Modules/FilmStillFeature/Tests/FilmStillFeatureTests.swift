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
        jpeg: @escaping @Sendable (Double, FilmStillFormat) async throws -> Data = { _, _ in Data([2]) }
    ) -> FilmStillFeature.State {
        var state = FilmStillFeature.State(url: url)
        state.duration = 3
        state.jpeg = Data([1])
        state.source = FilmStillSource(url: url, duration: { 3 }, jpeg: jpeg, thumbnails: { _ in [] })
        return state
    }

    @Test func firstFrameCanBeSharedWhileEightThumbnailsLoad() async {
        let (gate, completion) = AsyncStream<Void>.makeStream()
        defer { completion.finish() }
        let source = FilmStillSource(url: url, duration: { 3 }, jpeg: { time, format in
            #expect(time == 0 && format == .story)
            return Data([1])
        }, thumbnails: { count in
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
                }, jpeg: { _, _ in Data([1]) }, thumbnails: { _ in throw CocoaError(.fileReadCorruptFile) })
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
        let state = loadedState { seconds, _ in
            rendered.withValue { $0.append(seconds) }
            return Data([2])
        }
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
        let state = loadedState { seconds, format in
            #expect(seconds == 1.5 && format == .feed)
            return attempts.withValue { count in
                count += 1
                return count == 1 ? Data() : Data([4])
            }
        }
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

    @Test func closingClearsTheRendererAndCancelsPendingFrameWork() async {
        let clock = TestClock()
        let state = loadedState { _, _ in
            Issue.record("A closed screen started decoding")
            return Data()
        }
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
