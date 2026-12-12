import AnalyticsService
import AppCore
import AVFoundation
import ComposableArchitecture
import Foundation
import Models

@Reducer
public struct FilmDetailFeature {
    public init() {}

    public enum VideoAction: Equatable, Sendable {
        case play, share, still
    }

    public struct VideoRequest: Equatable, Sendable {
        let id: UUID
        let assetID: String
        let action: VideoAction
    }

    public enum StillSource: Equatable, Identifiable, Sendable {
        case archived(URL)
        case temporary(URL)

        public var id: URL { url }
        public var url: URL {
            switch self {
            case let .archived(url), let .temporary(url): return url
            }
        }
    }

    @ObservableState
    public struct State: Equatable {
        public let filmID: UUID
        public var film: ArchivedFilm?
        public var isLoading = true
        public var loadError: String?
        public var videoAvailability: PhotoVideoAvailability?
        public var isRequestingPhotoAccess = false
        public var videoRequest: VideoRequest?
        public var isLoadingVideo: Bool { videoRequest != nil }
        public var isPlayable: Bool { film?.appMovieURL != nil || videoAvailability == .available }
        public var videoLoadFailed = false
        public var playerItem: AVPlayerItem?
        public var shareURL: URL?
        public var still: StillSource?
        public var isDeleteAlertPresented = false
        public var isDeleting = false
        public var deleteError: String?

        public init(filmID: UUID) { self.filmID = filmID }
    }

    public enum Action: Equatable {
        case task
        case filmChanged(ArchivedFilm?)
        case readFailed(String)
        case backTapped
        case videoAvailabilityChanged
        case photoAccessTapped
        case photoAccessCompleted
        case videoTapped(VideoAction)
        case cancelVideoLoadTapped
        case playerItemLoaded(VideoRequest, item: AVPlayerItem?)
        case videoCopyLoaded(VideoRequest, url: URL?)
        case playerDismissed
        case shareDismissed(URL)
        case stillDismissed(StillSource)
        case deleteAlertPresentedChanged(Bool)
        case deleteConfirmed
        case deleted
        case deleteFailed(String)
    }

    @Dependency(\.analyticsTracker) var analyticsTracker
    @Dependency(\.filmReader) var reader
    @Dependency(\.filmRemoval) var removal
    @Dependency(\.filmVideo) var video
    @Dependency(\.uuid) var uuid
    @Dependency(\.dismiss) var dismiss

    private enum CancelID: Hashable, Sendable { case library, photoChanges, videoLoad(UUID) }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                state.loadError = nil
                if state.film == nil { state.isLoading = true }
                return .merge(
                    .run { [id = state.filmID] send in
                        do {
                            for try await films in reader.films() {
                                await send(.filmChanged(films.first { $0.id == id }))
                            }
                        } catch {
                            if !Task.isCancelled { await send(.readFailed(error.localizedDescription)) }
                        }
                    }
                    .cancellable(id: CancelID.library, cancelInFlight: true),
                    .run { send in
                        for await _ in video.changes() {
                            await send(.videoAvailabilityChanged)
                        }
                    }
                    .cancellable(id: CancelID.photoChanges, cancelInFlight: true)
                )
            case let .filmChanged(film):
                let changedSource = state.film?.appMovieURL != film?.appMovieURL
                    || (film?.appMovieURL == nil && state.film?.photoAssetIdentifier != film?.photoAssetIdentifier)
                state.film = film
                state.isLoading = false
                refreshVideoAvailability(state: &state)
                return changedSource || !state.isPlayable ? resetVideo(state: &state) : .none
            case let .readFailed(message):
                state.isLoading = false
                state.loadError = message
                return .none
            case .backTapped:
                return .merge(cancelVideoLoad(state: &state), .run { _ in await dismiss() })
            case .videoAvailabilityChanged:
                refreshVideoAvailability(state: &state)
                return state.isPlayable ? .none : resetVideo(state: &state)
            case .photoAccessTapped:
                refreshVideoAvailability(state: &state)
                guard state.videoAvailability == .authorizationRequired, !state.isRequestingPhotoAccess else { return .none }
                state.isRequestingPhotoAccess = true
                return .run { send in
                    await video.requestAccess()
                    await send(.photoAccessCompleted)
                }
            case .photoAccessCompleted:
                state.isRequestingPhotoAccess = false
                refreshVideoAvailability(state: &state)
                return state.isPlayable ? .none : cancelVideoLoad(state: &state)
            case .cancelVideoLoadTapped:
                return cancelVideoLoad(state: &state)
            case let .videoTapped(action):
                guard !state.isLoadingVideo, !state.isDeleting, state.playerItem == nil,
                      state.shareURL == nil, state.still == nil,
                      let film = state.film else { return .none }
                if let url = film.appMovieURL {
                    if action == .play { state.playerItem = AVPlayerItem(url: url) }
                    if action == .still { state.still = .archived(url) }
                    return .none
                }
                guard let assetID = film.photoAssetIdentifier else { return .none }
                refreshVideoAvailability(state: &state)
                guard state.videoAvailability == .available else { return .none }
                let request = VideoRequest(id: uuid(), assetID: assetID, action: action)
                state.videoRequest = request
                state.videoLoadFailed = false
                return .run { send in
                    guard !Task.isCancelled else { return }
                    switch action {
                    case .play:
                        let item = await video.loadPlayerItem(assetID)
                        guard !Task.isCancelled else { return }
                        await send(.playerItemLoaded(request, item: item))
                    case .share, .still:
                        let url = await video.loadShareURL(assetID)
                        await MainActor.run {
                            if Task.isCancelled {
                                if let url { Self.removeTemporaryCopy(url) }
                            } else {
                                send(.videoCopyLoaded(request, url: url))
                            }
                        }
                    }
                }
                .cancellable(id: CancelID.videoLoad(request.id))
            case let .playerItemLoaded(request, item):
                guard request.action == .play, finishLoadingVideo(request, state: &state) else { return .none }
                state.playerItem = item
                state.videoLoadFailed = item == nil
                return .none
            case let .videoCopyLoaded(request, url):
                guard request.action != .play, finishLoadingVideo(request, state: &state) else {
                    if let url { removeUnusedCopy(url, state: state) }
                    return .none
                }
                state.videoLoadFailed = url == nil
                if request.action == .still {
                    state.still = url.map(StillSource.temporary)
                } else {
                    state.shareURL = url
                }
                return .none
            case .playerDismissed:
                state.playerItem = nil
                return .none
            case let .shareDismissed(url):
                guard state.shareURL == url else { return .none }
                state.shareURL = nil
                removeUnusedCopy(url, state: state)
                return .none
            case let .stillDismissed(source):
                guard state.still == source else { return .none }
                state.still = nil
                if case let .temporary(url) = source { removeUnusedCopy(url, state: state) }
                return .none
            case let .deleteAlertPresentedChanged(presented):
                state.isDeleteAlertPresented = presented
                return .none
            case .deleteConfirmed:
                guard !state.isDeleting else { return .none }
                state.isDeleting = true
                state.isDeleteAlertPresented = false
                state.deleteError = nil
                let cancel = cancelVideoLoad(state: &state)
                return .merge(cancel, .run { [id = state.filmID] send in
                    do {
                        try await removal.remove(id: id)
                        await send(.deleted)
                    } catch { await send(.deleteFailed(error.localizedDescription)) }
                })
            case .deleted:
                state.isDeleting = false
                analyticsTracker.log(.filmDeleted(filmID: state.filmID))
                return .run { _ in await dismiss() }
            case let .deleteFailed(message):
                state.isDeleting = false
                state.deleteError = message
                return .none
            }
        }
    }

    private func refreshVideoAvailability(state: inout State) {
        guard state.film?.appMovieURL == nil, let assetID = state.film?.photoAssetIdentifier else {
            state.videoAvailability = nil
            return
        }
        state.videoAvailability = video.availability(assetID)
        if state.videoAvailability != .available {
            state.playerItem = nil
            state.videoLoadFailed = false
        }
    }

    private func finishLoadingVideo(_ request: VideoRequest, state: inout State) -> Bool {
        guard state.videoRequest == request else { return false }
        state.videoRequest = nil
        guard state.film?.appMovieURL == nil, state.film?.photoAssetIdentifier == request.assetID else { return false }
        refreshVideoAvailability(state: &state)
        return state.videoAvailability == .available
    }

    private func cancelVideoLoad(state: inout State) -> Effect<Action> {
        // 같은 원본을 곧바로 다시 열어도 이전 취소가 새 요청에 닿지 않는다.
        guard let request = state.videoRequest else { return .none }
        state.videoRequest = nil
        state.videoLoadFailed = false
        return .cancel(id: CancelID.videoLoad(request.id))
    }

    private func resetVideo(state: inout State) -> Effect<Action> {
        let cancel = cancelVideoLoad(state: &state)
        state.videoLoadFailed = false
        state.playerItem = nil
        let share = state.shareURL
        let still = state.still
        state.shareURL = nil
        state.still = nil
        if let share { removeUnusedCopy(share, state: state) }
        if case let .temporary(url) = still { removeUnusedCopy(url, state: state) }
        return cancel
    }

    private func removeUnusedCopy(_ url: URL, state: State) {
        // 중복 응답이 이미 표시 중인 영상이나 앱 보관본을 지우지 않도록 보호한다.
        let copies = [state.film?.appMovieURL, state.shareURL, state.still?.url]
        guard !copies.contains(where: { $0?.standardizedFileURL == url.standardizedFileURL }) else { return }
        Self.removeTemporaryCopy(url)
    }

    private static func removeTemporaryCopy(_ url: URL) {
        // loadShareURL은 요청마다 임시 폴더에 고유한 파일을 만든다. 앱 보관 폴더는 건드리지 않는다.
        let files = FileManager.default
        guard url.isFileURL,
              url.standardizedFileURL.deletingLastPathComponent().path == files.temporaryDirectory.standardizedFileURL.path,
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return }
        try? files.removeItem(at: url)
    }
}
