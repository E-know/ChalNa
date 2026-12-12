import Foundation
import Models

/// 장면 선택 화면을 거쳐 돌아올 때도 같은 사진의 이전 구간만 건네는 복원 기록.
public struct PhotoPaceHistory: Equatable, Sendable {
    fileprivate let previous: [Clip.ID: PhotoPace.Timing]
    fileprivate let applied: [Clip.ID: PhotoPace.Timing]

    public func matches(_ clips: [Clip]) -> Bool {
        PhotoPace.timings(in: clips) == applied
    }
}

/// 사진별 구간을 시트 안에서만 바꾼다. 최근 편집을 되돌릴 때는 장면 ID로 원래 구간을 찾는다.
struct PhotoPace: Equatable, Sendable, Identifiable {
    static let options: [Double] = [0.5, 1, 1.5, 2, 3]

    /// 원본의 임시 파일 수명을 늘리지 않도록 복원에 필요한 정보만 보관한다.
    fileprivate struct Timing: Equatable, Sendable {
        let selectionID: UUID?
        let sourceURL: URL
        let sourceDuration: TimeInterval
        var range: ClosedRange<TimeInterval>
    }

    let id: UUID
    let currentDuration: TimeInterval
    private let motionDuration: TimeInterval
    private let original: [Clip.ID: Timing]
    private let previous: [Clip.ID: Timing]?
    private var proposed: [Clip.ID: Timing]
    private(set) var selectedSeconds: Double?
    private(set) var isRestoring = false

    var photoCount: Int { original.count }
    var canRestore: Bool { previous != nil }
    var canApply: Bool { proposed != original }
    var proposedDuration: TimeInterval {
        guard canApply else { return currentDuration }
        return proposed.values.reduce(motionDuration) { $0 + ($1.range.upperBound - $1.range.lowerBound) }
    }

    init?(id: UUID, clips: [Clip], history: PhotoPaceHistory?) {
        guard let original = Self.timings(in: clips), let first = original.values.first else { return nil }
        self.id = id
        self.original = original
        proposed = original
        previous = history?.applied == original ? history?.previous : nil
        currentDuration = clips.reduce(0) { $0 + $1.duration }
        motionDuration = clips.reduce(0) { $0 + ($1.kind == .photo ? 0 : $1.duration) }
        if first.range.lowerBound == 0, Self.options.contains(first.range.upperBound),
           original.values.allSatisfy({ $0.range == first.range }) {
            selectedSeconds = first.range.upperBound
        }
    }

    mutating func select(_ seconds: Double) {
        guard Self.options.contains(seconds) else { return }
        selectedSeconds = seconds
        isRestoring = false
        proposed = original.mapValues { timing in
            var next = timing
            next.range = 0...min(seconds, timing.sourceDuration)
            return next
        }
    }

    mutating func selectRestore() {
        guard let previous else { return }
        selectedSeconds = nil
        isRestoring = true
        proposed = previous
    }

    /// 잘못된 원본이 하나라도 섞이면 일부만 반영하지 않는다.
    fileprivate static func timings(in clips: [Clip]) -> [Clip.ID: Timing]? {
        var result = [Clip.ID: Timing]()
        for clip in clips where clip.kind == .photo {
            guard let url = clip.videoURL, clip.canTrim, result[clip.id] == nil else { return nil }
            result[clip.id] = Timing(selectionID: clip.selectionID, sourceURL: url,
                                     sourceDuration: clip.sourceDuration, range: clip.trimRange)
        }
        return result
    }

    fileprivate func applying(to clips: [Clip]) -> (clips: [Clip], history: PhotoPaceHistory?)? {
        guard canApply, Self.timings(in: clips) == original else { return nil }
        var updated = clips
        for index in updated.indices where updated[index].kind == .photo {
            guard let target = proposed[updated[index].id] else { return nil }
            updated[index].setTrimRange(target.range)
        }
        let history = isRestoring ? nil : PhotoPaceHistory(previous: original, applied: proposed)
        return (updated, history)
    }
}

extension TimelineFeature.State {
    var photoCount: Int { clips.lazy.filter { $0.kind == .photo }.count }

    var canEditPhotoPace: Bool {
        !isPlaying && photoPace == nil && trimEditorClip == nil && labelEditorClip == nil
            && deleteAlert == nil && lyricsEditor == nil && currentClip != nil && photoCount > 0
            && clips.allSatisfy { $0.kind != .photo || $0.canTrim }
    }

    mutating func invalidatePhotoPaceIfNeeded() {
        photoPace = nil
        if photoPaceHistory?.matches(clips) == false { photoPaceHistory = nil }
    }

    mutating func applyPhotoPace() -> Bool {
        guard !isPlaying, let draft = photoPace, draft.canApply, let currentClip else { return false }
        photoPace = nil
        guard let result = draft.applying(to: clips) else {
            invalidatePhotoPaceIfNeeded()
            return false
        }
        // AVPlayer는 현재 구간이 달라진 경우에만 그 장면의 시작점으로 다시 이동한다.
        let elapsed = min(currentClip.duration, max(0, playheadSeconds - cumulativeStart(ofClipAt: currentIndex)))
        let changed = result.clips[currentIndex].trimRange != currentClip.trimRange
        clips = result.clips
        photoPaceHistory = result.history
        playheadSeconds = cumulativeStart(ofClipAt: currentIndex) + (changed ? 0 : elapsed)
        return true
    }
}
