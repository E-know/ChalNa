import ComposableArchitecture
import Foundation
import Models

@Reducer
public struct LyricsFeature {
    public enum Search: Equatable, Sendable {
        case idle, loading, failed, limited
        case results([LyricsTrack])
    }

    @ObservableState
    public struct State: Equatable {
        var query = ""
        var search: Search = .idle
        var track: LyricsTrack?
        var start: String
        let canRemove: Bool

        init(lyrics: FilmLyrics?) {
            track = lyrics?.track
            start = (lyrics?.startSeconds ?? 0).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
            canRemove = lyrics != nil
        }

        var canSearch: Bool {
            !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && search != .loading
        }

        var draft: FilmLyrics? {
            let input = start.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard let track, input.wholeMatch(of: #/[0-9]+(?:\.[0-9]{0,3})?/#) != nil,
                  let seconds = Double(input) else { return nil }
            return FilmLyrics(track: track, startSeconds: seconds)
        }
    }

    public enum Action {
        case queryChanged(String)
        case searchTapped
        case searchFinished(Search)
        case selected(LyricsTrack?)
        case startChanged(String)
        case applyTapped
        case removeTapped
    }

    @Dependency(\.lyricsClient) private var client
    private enum CancelID { case search }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .queryChanged(query):
                state.query = query
                state.search = .idle
                return .cancel(id: CancelID.search)
            case .searchTapped:
                guard state.canSearch else { return .none }
                let query = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                state.search = .loading
                return .run { send in
                    do {
                        let tracks = try await client.search(query)
                        await send(.searchFinished(.results(tracks)))
                    } catch LyricsClientError.rateLimited {
                        await send(.searchFinished(.limited))
                    } catch {
                        await send(.searchFinished(.failed))
                    }
                }
                .cancellable(id: CancelID.search, cancelInFlight: true)
            case let .searchFinished(result):
                state.search = result
                return .none
            case let .selected(track):
                state.track = track
                state.start = "0"
                return .none
            case let .startChanged(start):
                state.start = start
                return .none
            case .applyTapped, .removeTapped:
                return .none
            }
        }
    }
}
