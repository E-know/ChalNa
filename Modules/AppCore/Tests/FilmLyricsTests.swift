import AppCore
import Foundation
import Models
import Testing

struct FilmLyricsTests {
    private func track(_ lrc: String) -> LyricsTrack? {
        LyricsTrack(id: 1, title: "노래", artist: "가수", album: "앨범", duration: 65, syncedLyrics: lrc)
    }

    @Test func startsMidLineAndStopsAtGapsAndSongEnd() throws {
        let song = try #require(track("""
        [ar:artist]
        [00:30.10] 첫 줄
        [00:33.125] 둘째 줄
        [00:35.00]
        [01:00.5] 마지막 줄
        """))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 31))
        #expect(lyrics.text(at: -1) == nil)
        #expect(lyrics.text(at: 0) == "첫 줄")
        #expect(lyrics.text(at: 2.124) == "첫 줄")
        #expect(lyrics.text(at: 2.125) == "둘째 줄")
        #expect(lyrics.text(at: 4) == nil)
        #expect(lyrics.text(at: 29.499) == nil)
        #expect(lyrics.text(at: 29.5) == "마지막 줄")
        #expect(lyrics.text(at: 34) == nil)
        #expect(lyrics.text(at: 60) == nil)
    }

    @Test func repeatedTimestampsAndUnorderedLines() throws {
        let song = try #require(track("[00:04][00:00.80] 반복\r\n잘못된 행\r\n[00:02.00] 중간"))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 0.1))
        #expect(lyrics.text(at: 0) == nil)
        #expect(lyrics.text(at: 0.7) == "반복")
        #expect(lyrics.text(at: 1.9) == "중간")
        #expect(lyrics.text(at: 3.9) == "반복")
    }

    @Test func previewUsesSameTimestampAndExclusiveEndAsPlayback() throws {
        let song = try #require(track("[00:01.20] 이전\n[00:01.20] 새 줄"))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 0.1))
        #expect(lyrics.firstText(during: 1.1) == nil)
        #expect(lyrics.firstText(during: 1.11) == "새 줄")
        #expect(lyrics.text(at: 1.1) == "새 줄")
        #expect(track("[00:01] 이전\n[00:01]") == nil)
    }

    @Test func rejectsInvalidTracksAndOffsets() throws {
        for lrc in ["", "[ar:name]", "[00:01] ", "시간 없음", "[00:61] 오류", "[01:05] 곡 끝"] {
            #expect(track(lrc) == nil)
        }
        let song = try #require(track("[00:00.00] 시작"))
        for offset in [-1, 65, 100, .nan, .infinity] as [TimeInterval] {
            #expect(FilmLyrics(track: song, startSeconds: offset) == nil)
        }
    }

    @Test func lyricsAreScopedToOneFilm() throws {
        let session = EditSession()
        let song = try #require(track("[00:00] 시작"))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 0))
        session.lyrics = lyrics
        session.replace(clips: [], title: "새 필름")
        #expect(session.lyrics == nil)
        session.lyrics = lyrics
        session.clear()
        #expect(session.lyrics == nil)
    }
}
