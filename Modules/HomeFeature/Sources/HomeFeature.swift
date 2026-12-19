import AnalyticsService
import AppCore
import ComposableArchitecture
import Foundation

@Reducer
public struct HomeFeature {
    public init() {}

    @ObservableState
    public struct State: Equatable {
        public var films: [ArchivedFilm] = []
        /// 완성한 라이브 포토카드. 최신순이다.
        public var photocards: [ArchivedPhotocard] = []
        var waitingForFilms = true
        var waitingForPhotocards = true
        // 한쪽의 빈 목록이 먼저 도착해도 다른 쪽의 첫 결과까지 빈 보관함 안내를 미룬다.
        public var isLoading: Bool {
            films.isEmpty && photocards.isEmpty && !readFailed && (waitingForFilms || waitingForPhotocards)
        }
        public var readFailed = false
        public init() {}
    }

    public enum Action {
        case onAppear
        case task
        case filmsLoaded([ArchivedFilm])
        case photocardsLoaded([ArchivedPhotocard])
        case photocardReadEnded
        case photocardDeleteConfirmed(id: UUID)
        case readFailed
        case retryTapped
        case disappeared
        case newVlogButtonTapped
        case settingsButtonTapped
        case filmTapped(filmID: UUID)
        case livePhotoGuideTapped
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case newVlogRequested
            case settingsRequested
            case livePhotoGuideRequested
            case filmDetailRequested(filmID: UUID)
        }
    }

    private enum CancelID { case library, photocards }
    @Dependency(\.analyticsTracker) var analyticsTracker
    @Dependency(\.filmReader) var filmReader
    @Dependency(\.photocardReader) var photocardReader
    @Dependency(\.photocardRemoval) var photocardRemoval

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                analyticsTracker.log(.homeViewed)
                return .none
            case .task, .retryTapped:
                if state.readFailed { state.waitingForFilms = true }
                state.readFailed = false
                let films = Effect<Action>.run { send in
                    do {
                        for try await films in filmReader.films() {
                            await send(.filmsLoaded(films))
                        }
                    } catch {
                        if !Task.isCancelled { await send(.readFailed) }
                    }
                }.cancellable(id: CancelID.library, cancelInFlight: true)
                // 포토카드를 읽지 못해도 필름 보관함은 그대로 보인다.
                let cards = Effect<Action>.run { send in
                    do {
                        for try await cards in photocardReader.photocards() {
                            await send(.photocardsLoaded(cards))
                        }
                    } catch {}
                    if !Task.isCancelled { await send(.photocardReadEnded) }
                }.cancellable(id: CancelID.photocards, cancelInFlight: true)
                return .merge(films, cards)
            case let .filmsLoaded(films):
                state.films = films
                state.waitingForFilms = false
                state.readFailed = false
                return .none
            case let .photocardsLoaded(cards):
                state.photocards = cards
                state.waitingForPhotocards = false
                return .none
            case .photocardReadEnded:
                state.waitingForPhotocards = false
                return .none
            case let .photocardDeleteConfirmed(id):
                state.photocards.removeAll { $0.id == id }
                return .run { _ in try? await photocardRemoval.removePhotocard(id: id) }
            case .readFailed:
                state.waitingForFilms = false
                state.readFailed = true
                return .none
            case .disappeared:
                return .merge(.cancel(id: CancelID.library), .cancel(id: CancelID.photocards))
            case .newVlogButtonTapped:
                analyticsTracker.log(.newVlogTapped)
                return .send(.delegate(.newVlogRequested))
            case .settingsButtonTapped:
                return .send(.delegate(.settingsRequested))
            case let .filmTapped(filmID):
                return .send(.delegate(.filmDetailRequested(filmID: filmID)))
            case .livePhotoGuideTapped:
                analyticsTracker.log(.livePhotoGuideOpened(source: state.films.isEmpty ? .homeEmpty : .home))
                return .send(.delegate(.livePhotoGuideRequested))
            case .delegate:
                return .none
            }
        }
    }
}
