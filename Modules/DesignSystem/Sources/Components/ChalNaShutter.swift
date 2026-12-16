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

/// 부팅 화면 셔터의 시간표.
///
/// 움직임 값 `progress`(0...1)를 `duration` 동안 **일정한 빠르기로** 올린다. 이름이 나타나고, 날개가
/// 닫히고, 닫힌 사이에 화면이 뒤집히고, 날개가 다시 열리는 굴곡은 여기서 만든다.
public enum ChalNaShutterTimeline {
    /// 이름이 나타나는 시간(초).
    static let titleIn: Double = 0.25
    /// 이름을 읽을 틈.
    static let read: Double = 0.35
    /// 날개가 닫히는 시간. 점점 빨라진다.
    static let close: Double = 0.28
    /// 다 닫힌 채 머무는 시간. 이 사이에 화면이 뒤집힌다.
    static let shut: Double = 0.08
    /// 날개가 다시 열리는 시간. 빠르게 떠나 부드럽게 멎는다.
    static let open: Double = 0.38

    /// 날개가 닫히기 시작하는 때(초).
    public static let closeStart: Double = titleIn + read
    /// 날개가 다 닫히는 때.
    public static let shutStart: Double = closeStart + close
    /// 날개가 다시 열리기 시작하는 때.
    public static let openStart: Double = shutStart + shut
    public static let duration: Double = openStart + open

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
        time(progress) >= shutStart + shut / 2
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

/// 부팅 화면 한 장. 종이색 바탕의 이름이 셔터 한 번에 먹색 바탕으로 뒤집힌다.
///
/// `progress` 는 움직임 값이다. `withAnimation(.linear(duration: ChalNaShutterTimeline.duration))` 안에서
/// 0 을 1 로 바꾸면 프레임마다 다시 그려진다. 0 은 글자 없는 종이색 화면(런치 화면과 같은 그림)이다.
public struct ChalNaShutterView: View, Animatable {
    private var progress: CGFloat
    private let title: Text
    private let invertedTitle: Text
    private let movesBlades: Bool
    private let blades: Int

    /// - Parameters:
    ///   - title: 셔터가 닫히기 전의 이름.
    ///   - invertedTitle: 날개가 다시 열린 뒤 뒤집힌 화면의 이름.
    ///   - movesBlades: false 면 날개 없이 두 화면을 서서히 겹친다(동작 줄이기).
    ///   - blades: 날개 수.
    public init(
        progress: CGFloat, title: Text, invertedTitle: Text, movesBlades: Bool = true,
        blades: Int = ChalNaShutter.bladeCount
    ) {
        self.progress = progress
        self.title = title
        self.invertedTitle = invertedTitle
        self.movesBlades = movesBlades
        self.blades = blades
    }

    public nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    public var body: some View {
        let opening = ChalNaShutterTimeline.opening(progress: progress)
        ZStack {
            if movesBlades {
                face(inverted: ChalNaShutterTimeline.isInverted(progress: progress))
                Canvas { context, size in
                    guard opening < 1 else { return }
                    Self.draw(ChalNaShutter(size: size, opening: opening, blades: blades), in: context)
                }
                .accessibilityHidden(true)
            } else {
                // 바탕은 서서히 겹치고, 이름은 앞 절반에 사라졌다가 뒤 절반에 나타난다.
                // 두 이름이 다를 때 글자가 겹쳐 보이지 않는다.
                let mix = ChalNaShutterTimeline.fadeMix(progress: progress)
                face(inverted: false, titleOpacity: 1 - min(mix * 2, 1))
                    .accessibilityHidden(mix >= 0.5)
                face(inverted: true, titleOpacity: max(mix * 2 - 1, 0))
                    .opacity(mix)
                    .accessibilityHidden(mix < 0.5)
            }
        }
    }

    /// 날개를 그린다. 날개마다 다음 번호 날개 밑으로 들어가고, 위에 놓인 날개의 그림자를 받는다.
    private static func draw(_ shutter: ChalNaShutter, in context: GraphicsContext) {
        let evenOdd = FillStyle(eoFill: true)
        let shadow = ChalNaShutterPalette.shadow
        let indices = 0..<shutter.blades

        // 구멍 안쪽: 날개가 바탕에 드리우는 그림자. 날개 자체는 구멍 밖이라 그림자만 남는다.
        var hole = context
        for index in indices { hole.clip(to: shutter.edgeCircle(index)) }
        hole.addFilter(.shadow(color: shadow.opacity(0.28), radius: shutter.shadowRadius))
        for index in indices { hole.fill(shutter.bladePath(index), with: .color(shadow), style: evenOdd) }

        // 밑칠. 다 닫힌 가운데처럼 모든 날개가 겹치는 자리에 틈이 남지 않는다.
        for index in indices {
            context.fill(shutter.bladePath(index), with: .color(ChalNaShutterPalette.bladeRoot), style: evenOdd)
        }

        for index in indices {
            let next = (index + 1) % shutter.blades
            let blade = shutter.bladePath(index)
            var layer = context
            layer.clip(to: shutter.edgeCircle(next))
            layer.clip(to: blade, style: evenOdd)
            layer.fill(
                blade,
                with: .linearGradient(
                    ChalNaShutterPalette.bladeGradient, startPoint: shutter.tip(index), endPoint: shutter.root(index)
                ),
                style: evenOdd
            )
            // 위에 놓인 다음 날개의 그림자. 그 날개 자체는 잘라 낸 영역 밖이다.
            layer.addFilter(.shadow(color: shadow.opacity(0.5), radius: shutter.shadowRadius))
            layer.fill(shutter.bladePath(next), with: .color(shadow), style: evenOdd)
        }

        // 날개 모서리에 걸리는 가는 빛. 몸통을 다 그린 뒤에 얹어야 이웃 날개에 덮이지 않는다.
        for index in indices {
            var layer = context
            layer.clip(to: shutter.edgeCircle((index + 1) % shutter.blades))
            layer.stroke(shutter.edgeCircle(index), with: .color(ChalNaShutterPalette.edge), lineWidth: 1)
        }
    }

    private func face(inverted: Bool, titleOpacity: CGFloat = 1) -> some View {
        ZStack {
            (inverted ? ChalNaColor.textPrimary : ChalNaColor.bg)
            (inverted ? invertedTitle : title)
                .font(ChalNaTypography.fixed(48))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(inverted ? ChalNaColor.bg : ChalNaColor.textPrimary)
                .padding(.horizontal, 24)
                .opacity(ChalNaShutterTimeline.titleOpacity(progress: progress) * titleOpacity)
                .accessibilityIdentifier("splash.title")
        }
    }
}

#Preview("처음") {
    ChalNaShutterView(progress: 0.4, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: "ChalNa"))
        .ignoresSafeArea()
}

#Preview("닫히는 중") {
    ChalNaShutterView(progress: 0.62, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: "ChalNa"))
        .ignoresSafeArea()
}

#Preview("뒤집힌 뒤") {
    ChalNaShutterView(progress: 1, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: "ChalNa"))
        .ignoresSafeArea()
}
