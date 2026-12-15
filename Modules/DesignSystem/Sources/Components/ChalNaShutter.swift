import SwiftUI

/// 셔터 날개 네 장의 배치.
///
/// 날개는 화면 가운데에 놓인 정사각형 구멍의 네 변을 하나씩 맡는다. `opening` 1 이면 구멍이 화면보다
/// 커서 날개가 보이지 않고, 0 이면 구멍이 닫혀 네 장이 가운데에서 맞물린다. 닫히는 동안 구멍이
/// 조금 돌아 날개가 바람개비처럼 감겨 든다. 그림(`ChalNaShutterView`)과 테스트가 이 값을 같이 쓴다.
public struct ChalNaShutter: Equatable, Sendable {
    public static let bladeCount = 4

    public let center: CGPoint
    /// 가운데에서 구멍의 변까지의 거리.
    public let apothem: CGFloat
    /// 구멍이 돌아간 각(라디안).
    public let rotation: CGFloat
    /// 가운데에서 화면 모서리까지의 거리.
    private let reach: CGFloat

    public init(size: CGSize, opening: CGFloat) {
        let opening = min(max(opening, 0), 1)
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        reach = (size.width * size.width + size.height * size.height).squareRoot() / 2
        // 다 열렸을 때는 구멍이 어느 각도로 놓여도 화면 모서리가 그 안에 들어온다.
        apothem = reach * 1.02 * opening
        rotation = (12 + 40 * (1 - opening)) * .pi / 180
    }

    /// 날개 `index` 가 맡은 변의 바깥쪽 방향.
    private func normal(_ index: Int) -> CGVector {
        let angle = rotation + CGFloat(index) * .pi / 2
        return CGVector(dx: cos(angle), dy: sin(angle))
    }

    private func distance(_ point: CGPoint, along index: Int) -> CGFloat {
        let direction = normal(index)
        return (point.x - center.x) * direction.dx + (point.y - center.y) * direction.dy
    }

    /// 그 자리가 날개에 가려지는지. 구멍 밖이면 가려진다.
    public func covers(_ point: CGPoint) -> Bool {
        (0..<Self.bladeCount).contains { distance(point, along: $0) >= apothem }
    }

    /// 그 자리를 가리는 날개. 구멍 안이면 nil 이다.
    /// 두 날개가 겹치는 모퉁이는 다음 번호 날개가 위에 온다. 네 장이 같은 방향으로 맞물린다.
    public func blade(at point: CGPoint) -> Int? {
        (0..<Self.bladeCount).first { index in
            distance(point, along: index) >= apothem
                && distance(point, along: (index + 1) % Self.bladeCount) < apothem
        }
    }

    /// 날개 한 장의 모양. `fill` 은 맡은 변 바깥쪽 전부이고, `clip` 은 다음 날개 밑으로 들어가는 쪽을
    /// 잘라 내는 영역이다.
    public func bladeShape(_ index: Int) -> (fill: Path, clip: Path) {
        let far = reach * 4
        return (
            band(normal(index), from: apothem, to: far, side: far),
            band(normal((index + 1) % Self.bladeCount), from: -far, to: apothem, side: far)
        )
    }

    /// 날개 `index` 의 모서리(구멍의 변을 화면 밖까지 늘인 선).
    public func edge(_ index: Int) -> Path {
        let direction = normal(index)
        let far = reach * 4
        var path = Path()
        path.move(to: point(direction, along: apothem, side: -far))
        path.addLine(to: point(direction, along: apothem, side: far))
        return path
    }

    private func point(_ direction: CGVector, along: CGFloat, side: CGFloat) -> CGPoint {
        CGPoint(
            x: center.x + direction.dx * along - direction.dy * side,
            y: center.y + direction.dy * along + direction.dx * side
        )
    }

    private func band(_ direction: CGVector, from: CGFloat, to: CGFloat, side: CGFloat) -> Path {
        var path = Path()
        path.addLines([
            point(direction, along: from, side: -side),
            point(direction, along: from, side: side),
            point(direction, along: to, side: side),
            point(direction, along: to, side: -side),
        ])
        path.closeSubpath()
        return path
    }
}

/// 부팅 화면 셔터의 시간표.
///
/// 움직임 값 `progress`(0...1)를 `duration` 동안 **일정한 빠르기로** 올린다. 이름이 나타나고, 날개가
/// 닫히고, 닫힌 사이에 화면이 뒤집히고, 날개가 다시 열리는 굴곡은 여기서 만든다.
public enum ChalNaShutterTimeline {
    /// 이름이 나타나는 시간(초).
    static let titleIn: Double = 0.25
    /// 이름을 읽을 틈.
    static let read: Double = 0.4
    /// 날개가 닫히는 시간. 점점 빨라진다.
    static let close: Double = 0.24
    /// 다 닫힌 채 머무는 시간. 이 사이에 화면이 뒤집힌다.
    static let shut: Double = 0.06
    /// 날개가 다시 열리는 시간. 빠르게 떠나 부드럽게 멎는다.
    static let open: Double = 0.34

    public static let duration: Double = titleIn + read + close + shut + open

    private static func time(_ progress: CGFloat) -> Double {
        Double(min(max(progress, 0), 1)) * duration
    }

    /// 날개가 열린 정도. 1 이면 화면 밖, 0 이면 다 닫힌 것이다.
    public static func opening(progress: CGFloat) -> CGFloat {
        let time = time(progress)
        let closeStart = titleIn + read
        let openStart = closeStart + close + shut
        if time <= closeStart { return 1 }
        if time < closeStart + close {
            let x = (time - closeStart) / close
            return CGFloat(1 - x * x)
        }
        if time <= openStart { return 0 }
        let x = min((time - openStart) / open, 1)
        return CGFloat(1 - (1 - x) * (1 - x))
    }

    /// 화면이 뒤집혔는지. 날개가 다 닫혀 있는 사이의 한가운데에서 바뀐다.
    public static func isInverted(progress: CGFloat) -> Bool {
        time(progress) >= titleIn + read + close + shut / 2
    }

    /// 이름의 불투명도. 런치 화면에는 글자가 없으므로 처음에 서서히 나타난다.
    public static func titleOpacity(progress: CGFloat) -> CGFloat {
        let x = min(max(time(progress) / titleIn, 0), 1)
        return CGFloat(x * x * (3 - 2 * x))
    }

    /// 날개 없이 넘어갈 때(동작 줄이기) 뒤집힌 화면이 겹치는 정도.
    public static func fadeMix(progress: CGFloat) -> CGFloat {
        let start = titleIn + read
        let x = min(max((time(progress) - start) / (close + shut + open), 0), 1)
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

    /// - Parameters:
    ///   - title: 셔터가 닫히기 전의 이름.
    ///   - invertedTitle: 날개가 다시 열린 뒤 뒤집힌 화면의 이름.
    ///   - movesBlades: false 면 날개 없이 두 화면을 서서히 겹친다(동작 줄이기).
    public init(progress: CGFloat, title: Text, invertedTitle: Text, movesBlades: Bool = true) {
        self.progress = progress
        self.title = title
        self.invertedTitle = invertedTitle
        self.movesBlades = movesBlades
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
                    let shutter = ChalNaShutter(size: size, opening: opening)
                    for index in 0..<ChalNaShutter.bladeCount {
                        let shape = shutter.bladeShape(index)
                        var layer = context
                        layer.clip(to: shape.clip)
                        layer.fill(shape.fill, with: .color(ChalNaShutterPalette.blade(index)))
                        layer.stroke(shutter.edge(index), with: .color(ChalNaShutterPalette.edge), lineWidth: 1)
                    }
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
