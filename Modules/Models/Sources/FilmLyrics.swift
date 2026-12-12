import Foundation

public struct LyricsTrack: Identifiable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let artist: String
    public let album: String
    public let duration: TimeInterval
    fileprivate let lines: [Line]

    fileprivate struct Line: Equatable, Sendable {
        let time: TimeInterval
        let text: String
    }

    public init?(id: Int, title: String, artist: String, album: String, duration: TimeInterval, syncedLyrics: String) {
        guard duration.isFinite, duration > 0 else { return nil }
        var textByTime: [TimeInterval: String] = [:]
        for raw in syncedLyrics.split(whereSeparator: \.isNewline) {
            var row = raw.trimmingCharacters(in: .whitespaces)[...]
            var times: [TimeInterval] = []
            // 한 행에 여러 시각이 붙을 수 있다. 시각만 있는 행은 이전 가사를 지운다.
            while let tag = row.prefixMatch(of: #/\[([0-9]{1,3}):([0-5][0-9](?:\.[0-9]{1,3})?)\]/#),
                  let minutes = Double(tag.1), let seconds = Double(tag.2) {
                let time = minutes * 60 + seconds
                if time < duration { times.append(time) }
                row = row[tag.range.upperBound...].drop(while: \.isWhitespace)
            }
            let text = String(row)
            for time in times { textByTime[time] = text }
        }
        guard textByTime.values.contains(where: { !$0.isEmpty }) else { return nil }
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.lines = textByTime.map { Line(time: $0.key, text: $0.value) }.sorted { $0.time < $1.time }
    }
}

public struct FilmLyrics: Equatable, Sendable {
    public let track: LyricsTrack
    public let startSeconds: TimeInterval

    public init?(track: LyricsTrack, startSeconds: TimeInterval) {
        guard startSeconds >= 0, startSeconds < track.duration else { return nil }
        self.track = track
        self.startSeconds = startSeconds
    }

    /// elapsed는 원본 클립 시간이 아닌 편집된 필름의 누적 재생 초다.
    public func text(at elapsed: TimeInterval) -> String? {
        let time = trackTime(at: elapsed)
        guard elapsed >= 0, time < track.duration,
              let line = track.lines.last(where: { $0.time <= time }), !line.text.isEmpty else { return nil }
        return line.text
    }

    /// 각 가사가 시작된 뒤 처음 만나는 출력 프레임만 검사한다. 공백이나 다음 줄로
    /// 이미 바뀌었다면 그 가사는 완성한 영상에 한 프레임도 나오지 않는다.
    public func firstText(during filmDuration: TimeInterval) -> String? {
        guard filmDuration.isFinite, filmDuration > 0 else { return nil }
        let fps = Double(FilmVideoOutput.framesPerSecond)
        for (index, line) in track.lines.enumerated() where !line.text.isEmpty {
            // 영상 시작 전부터 이어지는 가사는 0번 프레임에서 판정한다.
            // 초 단위 뺄셈 오차를 피하려고 가장 가까운 프레임이 이른 경우에만 한 칸 옮긴다.
            let frame = (max(0, line.time - startSeconds) * fps).rounded()
            let candidate = frame / fps
            let elapsed = trackTime(at: candidate) < line.time ? (frame + 1) / fps : candidate
            let time = trackTime(at: elapsed)
            guard elapsed < filmDuration, time < track.duration else { return nil }
            let next = index + 1
            if next < track.lines.count, track.lines[next].time <= time { continue }
            return line.text
        }
        return nil
    }

    private func trackTime(at elapsed: TimeInterval) -> TimeInterval {
        // 소수 초를 더할 때 경계보다 한 ULP 작아지는 경우를 보정한다.
        (startSeconds + elapsed).nextUp
    }
}
