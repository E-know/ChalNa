import DesignSystem
import SwiftUI

/// 라이브 포토카드를 사진 앱에 저장하면 뜨는 완성 알림. 만든 카드와 `완성되었습니다`를 보이고 `홈으로`에서 흐름을 닫는다.
/// 영상 카드는 저장한 영상을 소리 없이 반복 재생한다(동작 줄이기에서는 대표 장면에 멈춰 있다).
/// 시스템 알림은 사진을 넣을 수 없어 직접 그린다. 뒤의 편집기는 가려 누를 수 없다.
struct PhotocardDoneAlert: View {
    let image: UIImage?
    let videoURL: URL?
    /// 카드의 가로 ÷ 세로.
    let aspect: CGFloat
    let message: LocalizedStringKey
    let onHome: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var titleFocused: Bool
    /// 알림 상자가 살짝 커지며 놓인다. 바탕은 편집기 쪽에서 흐려지며 나타난다.
    @State private var appeared = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ChalNaColor.scrim
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                VStack(spacing: 20) {
                    card
                        .frame(maxHeight: max(160, proxy.size.height * 0.48))
                    VStack(spacing: 6) {
                        Text("완성되었습니다")
                            .font(ChalNaTypography.title)
                            .foregroundStyle(ChalNaColor.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityFocused($titleFocused)
                        Text(message)
                            .font(ChalNaTypography.label)
                            .foregroundStyle(ChalNaColor.textSecondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    Button("홈으로", action: onHome)
                        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                        .accessibilityIdentifier("photocard.home")
                }
                .padding(24)
                .frame(maxWidth: 340)
                .background(ChalNaColor.bg, in: RoundedRectangle(cornerRadius: ChalNaRadius.lg, style: .continuous))
                .chalNaShadow(ChalNaShadow.floating)
                .padding(24)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("photocard.done")
                .scaleEffect(appeared || reduceMotion ? 1 : 0.96)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onAppear {
            withAnimation(ChalNaMotion.standard) { appeared = true }
            titleFocused = true
        }
    }

    /// 만든 카드. 자르지 않고 비율 그대로 보인다.
    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.sm, style: .continuous)
        return Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .background(ChalNaColor.surface)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            }
            .overlay {
                if let videoURL {
                    PrintLoopPlayer(url: videoURL, playing: scenePhase == .active && !reduceMotion)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(ChalNaColor.border, lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("완성한 라이브 포토카드"))
            .accessibilityAddTraits(.isImage)
    }
}
