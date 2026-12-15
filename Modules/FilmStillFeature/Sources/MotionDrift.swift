import CoreGraphics
import Foundation

/// 실제 움직임이 없는 칸의 반복. 일반 사진과 장면이 너무 짧은 필름 칸이 여기에 해당한다.
/// 칸에 보이는 영역 안의 한 점을 기준으로 천천히 확대했다가 주기 끝에서 원래 크기로 돌아온다.
/// - 0번 프레임은 확대하지 않으므로 정지 인화와 같다.
/// - 배율이 코사인 곡선이라 주기 끝과 처음에서 속도가 0이다. 이어 붙여도 튀지 않는다.
/// - 기준점이 보이는 영역 안에 있으면 확대한 칸은 보이는 영역 밖을 읽지 않는다. 가장자리가 비지 않는다.
struct MotionDrift: Equatable, Sendable {
    /// 가장 크게 확대할 때의 배율에서 1을 뺀 값.
    static let amplitude = 0.05
    /// 칸 순서마다 고르는 기준점(보이는 영역 안의 비율 위치, 좌하단 원점).
    /// 같은 장의 칸들이 똑같이 커지지 않고 저마다 조금씩 다른 쪽으로 다가간다.
    static let anchors = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.35, y: 0.6), CGPoint(x: 0.65, y: 0.4)]

    /// 확대 기준점(원본 좌표).
    let anchor: CGPoint
    let period: Int

    /// `visible` 은 칸에 보이는 원본 영역, `slot` 은 장 안의 칸 순서(연작은 장 순서)다.
    init(visible: CGRect, slot: Int, period: Int) {
        let unit = Self.anchors[((slot % Self.anchors.count) + Self.anchors.count) % Self.anchors.count]
        anchor = CGPoint(x: visible.minX + visible.width * unit.x, y: visible.minY + visible.height * unit.y)
        self.period = max(1, period)
    }

    /// 출력 `frame` 번의 배율. 0번과 주기의 배수에서 1이고 주기의 가운데에서 가장 크다.
    static func scale(frame: Int, period: Int) -> Double {
        let period = max(1, period)
        let phase = Double(((frame % period) + period) % period) / Double(period)
        return 1 + amplitude * (1 - cos(2 * .pi * phase)) / 2
    }

    /// 원본을 기준점에서 `scale` 배로 키우는 변환. 기준점은 제자리에 남는다.
    func transform(frame: Int) -> CGAffineTransform {
        let scale = CGFloat(Self.scale(frame: frame, period: period))
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                 tx: anchor.x * (1 - scale), ty: anchor.y * (1 - scale))
    }
}
