import Foundation

/// Live Photo 촬영 안내에서 화면 없이 검사할 수 있는 부분.
/// 설계: `docs/plans/2026-12-15-live-photo-guide.md`
public enum LivePhotoGuide {
    /// 카메라 화면에서 Live Photo 버튼이 놓이는 방식.
    public enum CameraStyle: Equatable, Sendable {
        /// iOS 26 이상. 위쪽 가운데 표시기 줄에 있고 켜지면 노란색이다. 표시기를 꺼 두면 화면에 없다.
        case indicators
        /// iOS 18. 오른쪽 위에 항상 있고 켜져도 흰색이다.
        case topBar

        public init(majorVersion: Int) {
            self = majorVersion >= 26 ? .indicators : .topBar
        }

        public static var current: CameraStyle {
            CameraStyle(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        }

        /// 버튼이 화면에 없을 수 있는 화면에서만 찾는 방법을 덧붙인다.
        public var explainsHiddenButton: Bool { self == .indicators }
    }

    /// 셔터를 누른 시점에는 이미 앞쪽 1.5초가 담겨 있다. 뒤쪽만 한 번 진행한다.
    enum CapturePractice: Equatable {
        case ready
        case recording(since: Date)
        case finished

        static let duration: TimeInterval = 1.5

        var isRecording: Bool {
            if case .recording = self { return true }
            return false
        }

        mutating func press(at now: Date) {
            guard !isRecording else { return }
            self = .recording(since: now)
        }

        func progress(at now: Date) -> Double {
            switch self {
            case .ready: 0
            case let .recording(start): min(1, max(0, now.timeIntervalSince(start) / Self.duration))
            case .finished: 1
            }
        }
    }
}
