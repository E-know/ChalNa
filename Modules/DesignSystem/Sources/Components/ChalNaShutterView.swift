import SwiftUI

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
    ChalNaShutterView(progress: 0.35, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: "ChalNa"))
        .ignoresSafeArea()
}

#Preview("닫히는 중") {
    ChalNaShutterView(progress: 0.55, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: "ChalNa"))
        .ignoresSafeArea()
}

#Preview("뒤집힌 뒤") {
    ChalNaShutterView(progress: 1, title: Text(verbatim: "찰나"), invertedTitle: Text(verbatim: "ChalNa"))
        .ignoresSafeArea()
}
