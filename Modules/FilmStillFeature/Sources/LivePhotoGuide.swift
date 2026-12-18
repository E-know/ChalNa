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

    /// ‘잘 찍는 법’ 그림의 시간표. `lead`와 `tail`은 실제 Live Photo와 같은 1.5초다.
    public enum CaptureLoop {
        /// 셔터를 누르기 전에 담기는 시간.
        public static let lead: TimeInterval = 1.5
        /// 셔터를 누른 뒤에 담기는 시간. 이 동안 카메라 화면에 `LIVE` 표시가 떠 있다.
        public static let tail: TimeInterval = 1.5
        /// 표시가 사라진 뒤 다음 반복까지 쉬는 시간.
        public static let rest: TimeInterval = 1.2
        public static let period = lead + tail + rest
        /// 동작 줄이기에서 멈춰 보이는 순간. `LIVE` 표시가 떠 있는 구간의 한가운데다.
        public static let stillTime = lead + tail / 2
        /// 셔터 버튼이 눌린 모습으로 보이는 시간.
        public static let pressDuration: TimeInterval = 0.2

        public struct Moment: Equatable, Sendable {
            /// 3초 띠 위의 위치. 0은 담기기 시작한 때, 0.5는 셔터, 1은 담기기가 끝난 때다.
            public var progress: Double
            /// 셔터를 누른 뒤 아직 담는 중인지. 그림의 `LIVE` 표시와 같다.
            public var isRecordingTail: Bool
            public var shutterPressed: Bool
        }

        /// 음수나 한 주기를 넘는 시간은 한 주기 안으로 접는다.
        public static func moment(at elapsed: TimeInterval) -> Moment {
            guard elapsed.isFinite else { return moment(at: 0) }
            var time = elapsed.truncatingRemainder(dividingBy: period)
            if time < 0 { time += period }
            let recorded = lead + tail
            return Moment(
                progress: min(time / recorded, 1),
                isRecordingTail: time >= lead && time < recorded,
                shutterPressed: time >= lead && time < lead + pressDuration
            )
        }
    }
}
