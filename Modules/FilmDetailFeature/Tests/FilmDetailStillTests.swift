import AppCore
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

    @Test func archivedMovieOpensDirectlyAndIsNeverRemoved() async throws {
        let url = try makeMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TestStore(initialState: detail(appMovieURL: url)) { FilmDetailFeature() }
        await store.send(.videoTapped(.still)) { $0.still = .archived(url) }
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
