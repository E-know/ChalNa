import AppCore
import AVFoundation
import ComposableArchitecture
import Foundation
import Models
import Testing
@testable import FilmDetailFeature

@MainActor
struct FilmDetailStillTests {
    private func detail(appMovieURL: URL? = nil) -> FilmDetailFeature.State {
        let id = UUID()
        var state = FilmDetailFeature.State(filmID: id)
        state.film = ArchivedFilm(
            id: id, title: "겨울", createdAt: .distantPast,
            photoAssetIdentifier: "movie", appMovieURL: appMovieURL,
            thumbnailData: nil, clipCount: 1, liveCount: 1, totalDurationSeconds: 3
        )
        state.isLoading = false
        state.videoAvailability = appMovieURL == nil ? .available : nil
        return state
    }

    private func makeMovie() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        try Data([1, 2, 3]).write(to: url)
        return url
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while !condition(), clock.now < deadline {
            try await clock.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }

    @Test func archivedMovieOpensDirectlyAndIsNeverRemoved() async throws {
        let url = try makeMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TestStore(initialState: detail(appMovieURL: url)) { FilmDetailFeature() }
        await store.send(.videoTapped(.still)) { $0.still = .archived(url) }
        await store.send(.cancelVideoLoadTapped)
        await store.send(.videoAvailabilityChanged)
        let stale = FilmDetailFeature.VideoRequest(id: UUID(), assetID: "movie", action: .still)
        await store.send(.videoCopyLoaded(stale, url: url))
        await store.send(.videoTapped(.play))
        await store.send(.stillDismissed(.temporary(url)))
        await store.send(.stillDismissed(.archived(url))) { $0.still = nil }
        #expect(FileManager.default.fileExists(atPath: url.path))

        await store.send(.videoTapped(.still)) { $0.still = .archived(url) }
        await store.send(.filmChanged(nil)) {
            $0.film = nil
            $0.still = nil
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: [FilmDetailFeature.VideoAction.still, .share])
    func photoCopyHasOneOwnerAndSurvivesDuplicateResponses(action: FilmDetailFeature.VideoAction) async throws {
        let url = try makeMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let request = FilmDetailFeature.VideoRequest(id: UUID(), assetID: "movie", action: action)
        let store = TestStore(initialState: detail()) { FilmDetailFeature() } withDependencies: {
            $0.uuid = .constant(request.id)
            $0.filmVideo.availability = { _ in .available }
            $0.filmVideo.loadShareURL = { id in
                #expect(id == "movie")
                return url
            }
        }
        await store.send(.videoTapped(action)) { $0.videoRequest = request }
        await store.receive(.videoCopyLoaded(request, url: url)) {
            $0.videoRequest = nil
            if action == .still { $0.still = .temporary(url) }
            else { $0.shareURL = url }
        }
        await store.send(.videoTapped(.still))
        await store.send(.videoTapped(.share))
        await store.send(.cancelVideoLoadTapped)
        await store.send(.videoAvailabilityChanged)
        await store.send(.videoCopyLoaded(request, url: url))
        #expect(FileManager.default.fileExists(atPath: url.path))
        if action == .still {
            await store.send(.stillDismissed(.temporary(url))) { $0.still = nil }
        } else {
            await store.send(.shareDismissed(url)) { $0.shareURL = nil }
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func staleResultForSameAssetDoesNotFinishNewRequest() async throws {
        let url = try makeMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = FilmDetailFeature.VideoRequest(id: UUID(), assetID: "movie", action: .still)
        var state = detail()
        state.videoRequest = .init(id: UUID(), assetID: "movie", action: .still)
        let store = TestStore(initialState: state) { FilmDetailFeature() }
        await store.send(.videoTapped(.share))
        await store.send(.videoCopyLoaded(old, url: url))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(store.state.isLoadingVideo)
    }

    @Test(arguments: [FilmDetailFeature.VideoAction.play, .still, .share])
    func cancellationReachesLoaderAndDoesNotStopImmediateRetry(action: FilmDetailFeature.VideoAction) async throws {
        let abandoned = try makeMovie()
        let retry = try makeMovie()
        let oldGate = AsyncStream<Void>.makeStream()
        let newGate = AsyncStream<Void>.makeStream()
        defer {
            oldGate.continuation.finish()
            newGate.continuation.finish()
            try? FileManager.default.removeItem(at: abandoned)
            try? FileManager.default.removeItem(at: retry)
        }
        let calls = LockIsolated(0)
        let cancelled = LockIsolated(false)
        let load: @Sendable (String) async -> URL = { assetID in
            #expect(assetID == "movie")
            let first = calls.withValue { count in
                count += 1
                return count == 1
            }
            if first {
                // 취소 신호는 받았지만 원본 복사가 이미 끝나 URL이 반환되는 상황이다.
                var iterator = oldGate.stream.makeAsyncIterator()
                _ = await iterator.next()
                cancelled.withValue { $0 = Task.isCancelled }
                return abandoned
            }
            var iterator = newGate.stream.makeAsyncIterator()
            _ = await iterator.next()
            #expect(!Task.isCancelled)
            return retry
        }
        let store = Store(initialState: detail()) { FilmDetailFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.filmVideo.availability = { _ in .available }
            $0.filmVideo.loadShareURL = { await load($0) }
            $0.filmVideo.loadPlayerItem = { id in
                let url = await load(id)
                return AVPlayerItem(url: url)
            }
        }
        let firstTask = store.send(.videoTapped(action))
        let oldRequest = try #require(store.videoRequest)
        try await waitUntil { calls.value == 1 }
        store.send(.cancelVideoLoadTapped)
        #expect(!store.isLoadingVideo && !store.videoLoadFailed)
        store.send(.cancelVideoLoadTapped)
        let retryTask = store.send(.videoTapped(action))
        let newRequest = try #require(store.videoRequest)
        #expect(oldRequest.id != newRequest.id)
        try await waitUntil { cancelled.value && calls.value == 2 }
        await firstTask.finish()
        if action == .play {
            store.send(.playerItemLoaded(oldRequest, item: AVPlayerItem(url: abandoned)))
            #expect(FileManager.default.fileExists(atPath: abandoned.path))
        } else {
            try await waitUntil { !FileManager.default.fileExists(atPath: abandoned.path) }
            store.send(.videoCopyLoaded(oldRequest, url: nil))
        }
        #expect(store.videoRequest == newRequest && !store.videoLoadFailed)
        #expect(store.playerItem == nil && store.still == nil && store.shareURL == nil)
        newGate.continuation.yield(())
        await retryTask.finish()
        #expect(!store.isLoadingVideo && !store.videoLoadFailed)
        store.send(.cancelVideoLoadTapped)
        store.send(.videoAvailabilityChanged)
        switch action {
        case .play:
            #expect(store.playerItem != nil)
            store.send(.playerDismissed)
        case .still:
            store.send(.videoCopyLoaded(oldRequest, url: retry))
            #expect(store.still == .temporary(retry))
            #expect(FileManager.default.fileExists(atPath: retry.path))
            store.send(.stillDismissed(.temporary(retry)))
        case .share:
            store.send(.videoCopyLoaded(oldRequest, url: retry))
            #expect(store.shareURL == retry)
            #expect(FileManager.default.fileExists(atPath: retry.path))
            store.send(.shareDismissed(retry))
        }
        #expect(FileManager.default.fileExists(atPath: retry.path) == (action == .play))
    }

    @Test(arguments: [PhotoVideoAvailability.missing, .accessRequired, .authorizationRequired])
    func sourceUnavailableDuringLoadCancelsAndDoesNotPresentAnError(availability: PhotoVideoAvailability) async throws {
        let request = FilmDetailFeature.VideoRequest(id: UUID(), assetID: "movie", action: .still)
        let access = LockIsolated(PhotoVideoAvailability.available)
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let began = LockIsolated(false)
        let cancelled = LockIsolated(false)
        let store = TestStore(initialState: detail()) { FilmDetailFeature() } withDependencies: {
            $0.uuid = .constant(request.id)
            $0.filmVideo.availability = { _ in access.value }
            $0.filmVideo.loadShareURL = { _ in
                began.withValue { $0 = true }
                var iterator = gate.stream.makeAsyncIterator()
                _ = await iterator.next()
                cancelled.withValue { $0 = Task.isCancelled }
                return nil
            }
        }
        await store.send(.videoTapped(.still)) { $0.videoRequest = request }
        try await waitUntil { began.value }
        await store.send(.videoAvailabilityChanged)
        access.withValue { $0 = availability }
        await store.send(.videoAvailabilityChanged) {
            $0.videoAvailability = availability
            $0.videoRequest = nil
        }
        try await waitUntil { cancelled.value }
        await store.send(.videoCopyLoaded(request, url: nil))
        await store.send(.cancelVideoLoadTapped)
        await store.finish()
        #expect(!store.state.videoLoadFailed && store.state.still == nil)
    }

    @Test(arguments: [true, false])
    func losingSourceOrPermissionClosesEditorAndRemovesOnlyTheCopy(sourceRemoved: Bool) async throws {
        let url = try makeMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        var state = detail()
        state.still = .temporary(url)
        let store = TestStore(initialState: state) { FilmDetailFeature() } withDependencies: {
            $0.filmVideo.availability = { _ in .accessRequired }
        }
        if sourceRemoved {
            await store.send(.filmChanged(nil)) {
                $0.film = nil
                $0.still = nil
                $0.videoAvailability = nil
            }
        } else {
            await store.send(.videoAvailabilityChanged) {
                $0.still = nil
                $0.videoAvailability = .accessRequired
            }
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: [PhotoVideoAvailability.missing, .accessRequired, .authorizationRequired])
    func unavailableMovieNeverLoadsOrPresents(availability: PhotoVideoAvailability) async {
        let store = TestStore(initialState: detail()) { FilmDetailFeature() } withDependencies: {
            $0.filmVideo.availability = { _ in availability }
        }
        await store.send(.videoTapped(.still)) { $0.videoAvailability = availability }
        #expect(!store.state.isPlayable)
    }

    @Test func copyFailureClearsBusyStateAndAllowsRetry() async {
        let request = FilmDetailFeature.VideoRequest(id: UUID(), assetID: "movie", action: .still)
        let store = TestStore(initialState: detail()) { FilmDetailFeature() } withDependencies: {
            $0.uuid = .constant(request.id)
            $0.filmVideo.availability = { _ in .available }
            $0.filmVideo.loadShareURL = { _ in nil }
        }
        for _ in 0..<2 {
            await store.send(.videoTapped(.still)) {
                $0.videoRequest = request
                $0.videoLoadFailed = false
            }
            await store.receive(.videoCopyLoaded(request, url: nil)) {
                $0.videoRequest = nil
                $0.videoLoadFailed = true
            }
        }
    }
}
