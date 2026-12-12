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

    @Test func halfSecondPhotoHasFifteenFrames() throws {
        #expect(FilmVideoOutput.framesPerSecond == 30)
        let early = try #require(track("[00:00.460] 마지막 프레임\n[00:00.467]"))
        let late = try #require(track("[00:00.490] 다음 프레임"))
        let visible = try #require(FilmLyrics(track: early, startSeconds: 0))
        let hidden = try #require(FilmLyrics(track: late, startSeconds: 0))
        #expect(visible.firstText(during: 0.5) == "마지막 프레임")
        #expect(hidden.firstText(during: 0.5) == nil)
        #expect(hidden.firstText(during: 0.501) == "다음 프레임")
        let song = try #require(track("[00:04.990] 다음 사진"))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 0))
        #expect(lyrics.firstText(during: 10 * 0.5) == nil)
        #expect(lyrics.firstText(during: 11 * 0.5) == "다음 사진")
    }

    @Test func skipsClearedAndReplacedLinesBetweenFrames() throws {
        let song = try #require(track("""
        [00:00.001] 지워질 줄
        [00:00.030]
        [00:00.046] 바뀔 줄
        [00:00.057] 실제 첫 줄
        [00:00.067]
        """))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 0))
        #expect(lyrics.firstText(during: 2.0 / 30) == nil)
        #expect(lyrics.firstText(during: 0.067) == "실제 첫 줄")
        let midway = try #require(FilmLyrics(track: song, startSeconds: 0.02))
        #expect(midway.firstText(during: 0.5) == "지워질 줄")
    }

    @Test func offsetKeepsOneFrameLineAndExcludesSongEnd() throws {
        let song = try #require(track("[00:00.400] 한 프레임\n[00:00.401]\n[01:04.990] 끝"))
        let lyrics = try #require(FilmLyrics(track: song, startSeconds: 0.1))
        #expect(lyrics.firstText(during: 0.3) == nil)
        #expect(lyrics.firstText(during: 0.301) == "한 프레임")
        let late = try #require(FilmLyrics(track: song, startSeconds: 64.5))
        #expect(late.firstText(during: 1) == nil)
        let current = try #require(FilmLyrics(track: song, startSeconds: 64.995))
        #expect(current.firstText(during: 1) == "끝")
        for duration in [-1, 0, .nan, .infinity] as [TimeInterval] {
            #expect(current.firstText(during: duration) == nil)
        }
    }

    @Test func previewMatchesFirstVisiblePlaybackSample() throws {
        let song = try #require(track("""
        [00:00.002] 잠깐
        [00:00.023]
        [00:00.058] 첫 줄
        [00:00.066]
        [00:00.200] 둘째 줄
        [00:00.201]
        [00:00.489] 셋째 줄
        [00:00.500]
        [00:00.710] 마지막 줄
        """))
        for start in [0.0, 0.001, 0.023, 0.1, 0.125, 0.406, 0.499, 0.5] {
            let lyrics = try #require(FilmLyrics(track: song, startSeconds: start))
            for duration in [0.001, 1.0 / 30, 0.034, 0.1, 0.49, 0.5, 0.501, 1.0] {
                var expected: String?
                for frame in 0..<30 {
                    let elapsed = Double(frame) / 30
                    guard elapsed < duration else { break }
                    if let text = lyrics.text(at: elapsed) {
                        expected = text
                        break
                    }
                }
                #expect(lyrics.firstText(during: duration) == expected)
            }
        }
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
