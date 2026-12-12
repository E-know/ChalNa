import CoreGraphics
import CoreMedia
import Foundation

public enum ClipKind: String, Hashable, Sendable {
    case live
    case video
    case photo
}

/// 불러온 장면과 그 복제본이 모두 사라질 때까지 로컬 작업 파일을 보관한다.
/// 원본의 위치를 해석하지 않고 생성자가 소유한 파일의 정리 동작만 실행한다.
public final class ClipSourceLease: Hashable, Sendable {
    private let cleanup: @Sendable () -> Void

    public init(cleanup: @escaping @Sendable () -> Void) { self.cleanup = cleanup }
    deinit { cleanup() }

    public static func == (lhs: ClipSourceLease, rhs: ClipSourceLease) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

public struct Clip: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let kind: ClipKind
    public let capturedAt: Date
    /// 촬영 정보가 없으면 정렬용 시각을 사진이나 영상에 인쇄하지 않는다.
    public let hasCaptureDate: Bool
    public let lease: ClipSourceLease?
    /// 편집 중 같은 원본에서 나온 장면을 묶는다. 보관함이나 출력 파일에 저장하지 않는다.
    public let selectionID: UUID?
    /// 파일 안에서 실제 영상이 시작하는 시각. 편집·가사·재생 길이는 이 값을 제외한 상대 초다.
    public let sourceStart: TimeInterval
    public let sourceDuration: TimeInterval
    public private(set) var trimRange: ClosedRange<TimeInterval>
    public var duration: TimeInterval { trimRange.upperBound - trimRange.lowerBound }
    public var canTrim: Bool { videoURL != nil && sourceDuration > 0 }
    private var minimumTrimDuration: TimeInterval { min(0.5, sourceDuration) }
    public let preset: ThumbnailPreset
    public var thumbnailData: Data?
    /// 실제 영상 합성에 사용할 로컬 파일 URL. nil이면 합성을 중단하고 누락된 클립 번호를 안내한다.
    public let videoURL: URL?
    public let locationNote: String?
    /// 원본 영상에 `preferredTransform`을 적용한 후의 표시상 사이즈(width × height).
    /// 합성 시 출력 캔버스 결정과 가운데 정렬용. 샘플데이터/메타 미추출 시 nil.
    public let displaySize: CGSize?

    public init(
        id: UUID = UUID(),
        kind: ClipKind,
        capturedAt: Date,
        duration: TimeInterval?,
        preset: ThumbnailPreset,
        thumbnailData: Data? = nil,
        videoURL: URL? = nil,
        locationNote: String? = nil,
        displaySize: CGSize? = nil,
        hasCaptureDate: Bool = true,
        lease: ClipSourceLease? = nil,
        selectionID: UUID? = nil,
        sourceStart: TimeInterval = 0
    ) {
        self.id = id
        self.kind = kind
        self.capturedAt = capturedAt
        self.hasCaptureDate = hasCaptureDate
        self.lease = lease
        self.selectionID = selectionID
        // 길이 미상 클립의 기존 타임라인 재생값은 실제 편집 가능한 원본 길이와 구분한다.
        let seconds = duration ?? 0
        let valid = sourceStart.isFinite && sourceStart >= 0 && seconds.isFinite
            && seconds >= 0 && (sourceStart + seconds).isFinite
        self.sourceStart = valid ? sourceStart : 0
        self.sourceDuration = valid ? seconds : 0
        self.trimRange = 0...(duration == nil && valid ? 3 : sourceDuration)
        self.preset = preset
        self.thumbnailData = thumbnailData
        self.videoURL = videoURL
        self.locationNote = locationNote
        self.displaySize = displaySize
    }
}

public extension Clip {
    /// AVFoundation에 파일 시각을 건넬 때만 사용한다. 길이·탐색 허용 오차에 시작점을 더하지 않는다.
    func fileTime(for relativeSeconds: TimeInterval) -> TimeInterval {
        sourceStart + relativeSeconds
    }

    var fileTrimRange: ClosedRange<TimeInterval> {
        fileTime(for: trimRange.lowerBound)...fileTime(for: trimRange.upperBound)
    }

    /// 파일 범위 밖으로 나간 편집 정보와 소리만 남은 구간을 제외한다.
    static func playableVideoRange(fileDuration: CMTime, trackRange: CMTimeRange) -> CMTimeRange? {
        guard fileDuration.isNumeric, fileDuration > .zero,
              trackRange.start.isNumeric, trackRange.duration.isNumeric, trackRange.duration > .zero,
              trackRange.end.isNumeric else { return nil }
        let file = CMTimeRange(start: .zero, duration: fileDuration)
        let playable = CMTimeRangeGetIntersection(file, otherRange: trackRange)
        guard playable.start.isNumeric, playable.start >= .zero,
              playable.duration.isNumeric, playable.duration > .zero else { return nil }
        return playable
    }

    mutating func setTrimRange(_ range: ClosedRange<TimeInterval>) {
        guard canTrim, range.lowerBound.isFinite, range.upperBound.isFinite else { return }
        let start = min(max(0, range.lowerBound), sourceDuration - minimumTrimDuration)
        let end = min(sourceDuration, max(start + minimumTrimDuration, range.upperBound))
        trimRange = start...end
    }

    mutating func setTrimStart(_ seconds: TimeInterval) {
        guard canTrim, seconds.isFinite else { return }
        let start = min(max(0, seconds), trimRange.upperBound - minimumTrimDuration)
        trimRange = start...trimRange.upperBound
    }

    mutating func setTrimEnd(_ seconds: TimeInterval) {
        guard canTrim, seconds.isFinite else { return }
        let end = min(sourceDuration, max(trimRange.lowerBound + minimumTrimDuration, seconds))
        trimRange = trimRange.lowerBound...end
    }

    /// "3.0s" 형태.
    var durationSecondsLabel: String {
        String(format: String(localized: "%.1fs", bundle: AppLocalization.bundle, locale: AppLocalization.locale), duration)
    }

    /// "MM:SS" 형태.
    var durationClockLabel: String {
        let m = Int(duration) / 60
        let s = Int(duration) % 60
        return String(format: "%02d:%02d", m, s)
    }
}
