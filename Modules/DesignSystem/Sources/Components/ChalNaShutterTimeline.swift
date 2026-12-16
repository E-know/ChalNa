import Foundation

/// 부팅 화면 셔터의 시간표.
///
/// 움직임 값 `progress`(0...1)를 `duration` 동안 **일정한 빠르기로** 올린다. 이름이 나타나고, 날개가
/// 닫히고, 닫힌 사이에 화면이 뒤집히고, 날개가 다시 열리는 굴곡은 여기서 만든다.
///
/// 값은 **두 번에 나눠** 올린다: 0 에서 `flipProgress` 까지(`flipTime` 초), 그 움직임이 끝나면
/// 1 까지(`duration - flipTime` 초). 한 번에 올리면 프레임이 80ms 넘게 밀렸을 때 다 닫힌 그림을
/// 건너뛰어, 열린 구멍 안에서 바탕이 뒤집히는 것이 보인다. 나눠 올리면 첫 움직임의 끝값
/// (`flipProgress`, 다 닫힌 그림)이 반드시 한 번 그려진다.
public enum ChalNaShutterTimeline {
    /// 이름이 나타나는 시간(초).
    static let titleIn: Double = 0.25
    /// 이름을 읽을 틈.
    static let read: Double = 0.35
    /// 날개가 닫히는 시간. 점점 빨라진다.
    static let close: Double = 0.40
    /// 다 닫힌 채 머무는 시간. 이 사이에 화면이 뒤집힌다.
    static let shut: Double = 0.08
    /// 날개가 다시 열리는 시간. 빠르게 떠나 부드럽게 멎는다.
    static let open: Double = 0.52

    /// 날개가 닫히기 시작하는 때(초).
    public static let closeStart: Double = titleIn + read
    /// 날개가 다 닫히는 때.
    public static let shutStart: Double = closeStart + close
    /// 날개가 다시 열리기 시작하는 때.
    public static let openStart: Double = shutStart + shut
    public static let duration: Double = openStart + open
    /// 화면이 뒤집히는 때. 날개가 다 닫혀 있는 사이의 한가운데다.
    public static let flipTime: Double = shutStart + shut / 2
    /// 화면이 뒤집히는 움직임 값. 움직임을 여기서 한 번 끊는다.
    public static let flipProgress = CGFloat(flipTime / duration)

    private static func time(_ progress: CGFloat) -> Double {
        Double(min(max(progress, 0), 1)) * duration
    }

    /// 날개가 열린 정도. 1 이면 화면 밖, 0 이면 다 닫힌 것이다.
    public static func opening(progress: CGFloat) -> CGFloat {
        let time = time(progress)
        if time <= closeStart { return 1 }
        if time < shutStart {
            let x = (time - closeStart) / close
            return CGFloat(1 - x * x)
        }
        if time <= openStart { return 0 }
        let x = min((time - openStart) / open, 1)
        return CGFloat(1 - (1 - x) * (1 - x))
    }

    /// 화면이 뒤집혔는지. 날개가 다 닫혀 있는 사이의 한가운데에서 바뀐다.
    public static func isInverted(progress: CGFloat) -> Bool {
        progress >= flipProgress
    }

    /// 이름의 불투명도. 런치 화면에는 글자가 없으므로 처음에 서서히 나타난다.
    public static func titleOpacity(progress: CGFloat) -> CGFloat {
        let x = min(max(time(progress) / titleIn, 0), 1)
        return CGFloat(x * x * (3 - 2 * x))
    }

    /// 날개 없이 넘어갈 때(동작 줄이기) 뒤집힌 화면이 겹치는 정도.
    public static func fadeMix(progress: CGFloat) -> CGFloat {
        let x = min(max((time(progress) - closeStart) / (duration - closeStart), 0), 1)
        return CGFloat(x * x * (3 - 2 * x))
    }
}
