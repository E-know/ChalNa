import SwiftUI

/// 조리개 날개의 배치.
///
/// 날개는 실제 조리개처럼 안쪽 모서리가 둥근 초승달 모양이다. 날개 `index` 는 가운데에서 `normal` 쪽으로
/// 비켜난 자리에서 들어와, 반지름 `edgeRadius` 인 원(`edgeCircle`)의 **바깥**을 가린다. 구멍은 그 원들이
/// 겹치는 자리라 모서리가 둥근 다각형이 된다. `opening` 1 이면 구멍이 화면보다 커서 날개가 보이지 않고,
/// 0 이면 모든 날개가 가운데에서 맞물린다. 닫히는 동안 날개가 `sweep` 만큼 돌면서 들어와, 화면 모퉁이에서
/// 사선으로 감겨 든다. 그림(`ChalNaShutterView`)과 테스트가 이 값을 같이 쓴다.
public struct ChalNaShutter: Equatable, Sendable {
    /// 날개 수. 여섯 장이면 구멍이 둥근 육각형이라 카메라 조리개로 바로 읽힌다.
    public static let bladeCount = 6
    /// 다 열렸을 때 날개가 놓인 각(도).
    static let restAngle: CGFloat = 18
    /// 닫히는 동안 날개가 도는 각(도).
    static let sweep: CGFloat = 52

    public let blades: Int
    public let center: CGPoint
    /// 가운데에서 구멍 가장자리까지 가장 가까운 거리. 다 닫히면 날개가 서로 조금 겹쳐 0 보다 작다.
    public let apothem: CGFloat
    /// 날개가 돌아간 각(라디안).
    public let rotation: CGFloat
    /// 날개 안쪽 모서리가 그리는 원의 반지름.
    public let edgeRadius: CGFloat
    /// 가운데에서 화면 모서리까지의 거리.
    public let reach: CGFloat

    public init(size: CGSize, opening: CGFloat, blades: Int = ChalNaShutter.bladeCount) {
        let opening = min(max(opening, 0), 1)
        self.blades = max(blades, 3)
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        reach = (size.width * size.width + size.height * size.height).squareRoot() / 2
        edgeRadius = reach * 1.45
        // 다 열렸을 때는 구멍이 화면 모서리보다 크고, 다 닫혔을 때는 날개가 가운데에서 조금 겹친다.
        apothem = reach * (1.021 * opening - 0.001)
        rotation = (Self.restAngle + Self.sweep * (1 - opening)) * .pi / 180
    }

    /// 날개 `index` 가 들어오는 방향의 반대쪽, 곧 가운데에서 그 날개를 바라보는 방향.
    private func normal(_ index: Int) -> CGVector {
        let angle = rotation + CGFloat(index) * 2 * .pi / CGFloat(blades)
        return CGVector(dx: cos(angle), dy: sin(angle))
    }

    private func point(_ index: Int, distance: CGFloat) -> CGPoint {
        let direction = normal(index)
        return CGPoint(x: center.x + direction.dx * distance, y: center.y + direction.dy * distance)
    }

    /// 날개 `index` 의 안쪽 모서리가 그리는 원의 중심.
    private func edgeCenter(_ index: Int) -> CGPoint {
        point(index, distance: apothem - edgeRadius)
    }

    /// 그 자리가 날개 `index` 에 덮이는지(다른 날개 밑에 있어도 덮인 것으로 본다).
    public func isUnder(_ index: Int, _ point: CGPoint) -> Bool {
        let origin = edgeCenter(index)
        let dx = point.x - origin.x, dy = point.y - origin.y
        return dx * dx + dy * dy >= edgeRadius * edgeRadius
    }

    /// 그 자리가 날개에 가려지는지. 구멍 밖이면 가려진다.
    public func covers(_ point: CGPoint) -> Bool {
        (0..<blades).contains { isUnder($0, point) }
    }

    /// 그 자리에서 맨 위에 보이는 날개. 구멍 안이면 nil 이다.
    /// 두 날개가 겹치는 자리는 다음 번호 날개가 위에 온다. 모든 날개가 같은 방향으로 맞물린다.
    public func blade(at point: CGPoint) -> Int? {
        let top = (0..<blades).first { isUnder($0, point) && !isUnder(($0 + 1) % blades, point) }
        // 모든 날개가 한꺼번에 겹치는 자리는 다 닫힌 가운데의 한 점뿐이다.
        return top ?? (covers(point) ? blades - 1 : nil)
    }

    /// 날개 `index` 의 안쪽 모서리가 그리는 원. 이 원의 바깥이 날개다.
    public func edgeCircle(_ index: Int) -> Path {
        let origin = edgeCenter(index)
        return Path(ellipseIn: CGRect(
            x: origin.x - edgeRadius, y: origin.y - edgeRadius, width: edgeRadius * 2, height: edgeRadius * 2
        ))
    }

    /// 날개 `index` 의 모양. 화면을 넉넉히 덮는 사각형에서 `edgeCircle` 을 뺀 것이라
    /// **짝홀 채우기**(`FillStyle(eoFill: true)`)로 그려야 한다.
    public func bladePath(_ index: Int) -> Path {
        var path = Path(CGRect(
            x: center.x - reach * 1.5, y: center.y - reach * 1.5, width: reach * 3, height: reach * 3
        ))
        path.addPath(edgeCircle(index))
        return path
    }

    /// 날개 `index` 의 끝. 구멍 가장자리에서 가운데에 가장 가까운 점이다.
    public func tip(_ index: Int) -> CGPoint {
        point(index, distance: apothem)
    }

    /// 날개 `index` 의 뿌리 쪽. 끝에서 바깥으로 화면 반지름만큼 나간 점이다.
    public func root(_ index: Int) -> CGPoint {
        point(index, distance: apothem + reach)
    }

    /// 날개가 아래 날개와 바탕에 드리우는 그림자의 번짐.
    public var shadowRadius: CGFloat { reach * 0.03 }
}
