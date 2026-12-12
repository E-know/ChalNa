import AppCore
import ComposableArchitecture
import Foundation
import Models
import Testing
@testable import TimelineFeature

@MainActor
struct LyricsFeatureTests {
    private func example() throws -> LyricsTrack {
        try #require(LyricsTrack(id: 7, title: "곡", artist: "가수", album: "앨범", duration: 42,
                                 syncedLyrics: "[00:30.10] 첫 줄\n[00:31.00] 다음 줄"))
    }

    @Test func searchRequiresExplicitSubmissionAndSelectionDefaultsToZero() async throws {
        let track = try example()
        let store = TestStore(initialState: LyricsFeature.State(lyrics: nil)) { LyricsFeature() } withDependencies: {
            $0.lyricsClient.search = { query in
                #expect(query == "가수")
                return [track]
            }
        }
        await store.send(.searchTapped)
        await store.send(.queryChanged(" 가수 ")) { $0.query = " 가수 " }
        await store.send(.searchTapped) { $0.search = .loading }
        await store.receive(\.searchFinished) { $0.search = .results([track]) }
        await store.send(.selected(track)) { $0.track = track }
        #expect(store.state.draft?.startSeconds == 0)
        #expect(store.state.draft?.firstText(during: 30.1) == nil)
        #expect(store.state.draft?.firstText(during: 31) == "첫 줄")
        for invalid in ["", "-1", "42", "NaN", "3e1", "30..5"] {
            await store.send(.startChanged(invalid)) { $0.start = invalid }
            #expect(store.state.draft == nil)
        }
        await store.send(.startChanged("30.5")) { $0.start = "30.5" }
        #expect(store.state.draft?.text(at: 0) == "첫 줄")
    }

    @Test func emptyResultsAndErrorsAllowAnotherSearch() async {
        let store = TestStore(initialState: LyricsFeature.State(lyrics: nil)) { LyricsFeature() } withDependencies: {
            $0.lyricsClient.search = { query in
                switch query {
                case "empty": return []
                case "limited": throw LyricsClientError.rateLimited
                default: throw URLError(.notConnectedToInternet)
                }
            }
        }
        let cases: [(String, LyricsFeature.Search)] = [
            ("empty", .results([])), ("limited", .limited), ("offline", .failed)
        ]
        for (query, expected) in cases {
            await store.send(.queryChanged(query)) {
                $0.query = query
                $0.search = .idle
            }
            await store.send(.searchTapped) { $0.search = .loading }
            await store.receive(\.searchFinished) { $0.search = expected }
            #expect(store.state.canSearch && store.state.draft == nil)
        }
    }

    @Test func pausesAndOnlyUpdatesFilmOnApplyOrRemove() async throws {
        let track = try example()
        let session = EditSession()
        let store = TestStore(initialState: TimelineFeature.State(playbackState: .playing)) {
            TimelineFeature()
        } withDependencies: {
            $0.editSession = session
        }
        store.exhaustivity = .off
        await store.send(.lyricsTapped)
        #expect(!store.state.isPlaying)
        await store.send(.lyricsEditor(.presented(.selected(track))))
        await store.send(.lyricsEditor(.presented(.startChanged("30.25"))))
        #expect(session.lyrics == nil)
        await store.send(.lyricsEditor(.presented(.applyTapped)))
        await store.finish()
        #expect(store.state.lyricsEditor == nil)
        #expect(session.lyrics?.startSeconds == 30.25)

        await store.send(.lyricsTapped)
        #expect(store.state.lyricsEditor?.start == "30.25")
        await store.send(.lyricsEditor(.presented(.startChanged("1"))))
        await store.send(.lyricsEditor(.dismiss))
        #expect(session.lyrics?.startSeconds == 30.25)
        await store.send(.lyricsTapped)
        await store.send(.lyricsEditor(.presented(.removeTapped)))
        await store.finish()
        #expect(session.lyrics == nil)
        #expect(store.state.lyricsEditor == nil)
    }
}
