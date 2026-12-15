import DesignSystem
import SwiftUI

/// Live Photo를 켜고 찍는 법과 앞뒤 1.5초까지 잘 담는 요령.
/// 설계: `docs/plans/2026-12-15-live-photo-guide.md`
public struct LivePhotoGuideView: View {
    @Environment(\.dismiss) private var dismiss
    private let style: LivePhotoGuide.CameraStyle

    public init(style: LivePhotoGuide.CameraStyle = .current) {
        self.style = style
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Live Photo는 셔터를 누르기 1.5초 전부터 누른 뒤 1.5초까지, 3초를 소리와 함께 담아요.")
                        .font(ChalNaTypography.body)
                        .foregroundStyle(ChalNaColor.textPrimary)
                    howToShoot
                    howToShootWell
                    Divider()
                    whenUnavailable
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .chalNaScreen()
            .navigationTitle("Live Photo 찍는 법")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("livePhotoGuide.close")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ChalNaBottomBar {
                    Button("확인") { dismiss() }
                        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("livePhotoGuide.done")
                }
            }
        }
    }

    // MARK: - 찍는 법

    private var howToShoot: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("찍는 법")
            LivePhotoButtonIllustration(style: style)
            step(1, "카메라를 열고 사진 모드로 맞춰요.")
            step(2, "화면 위쪽의 Live Photo 버튼을 확인해요.",
                 detail: "버튼에 빗금이 있으면 꺼진 상태예요. 눌러서 켜 주세요.",
                 hint: style.explainsHiddenButton
                    ? "버튼이 보이지 않으면 사진 모드 글자를 위로 쓸어올려 Live를 켜세요. 설정 > 카메라 > 표시기에서 Live Photo를 켜 두면 버튼이 항상 보여요."
                    : nil)
            step(3, "셔터를 짧게 한 번 눌러요.", detail: "길게 누르면 동영상 촬영이 시작돼요.")
        }
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, detail: LocalizedStringKey? = nil,
                      hint: LocalizedStringKey? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(number)")
                .font(ChalNaTypography.fixed(13))
                .foregroundStyle(ChalNaColor.onAccent)
                .frame(width: 24, height: 24)
                .background(ChalNaColor.accentFill, in: Circle())
                .accessibilityLabel(Text("\(number)단계"))
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(ChalNaTypography.headline)
                    .foregroundStyle(ChalNaColor.textPrimary)
                    .frame(minHeight: 24)
                if let detail {
                    Text(detail)
                        .font(ChalNaTypography.body)
                        .foregroundStyle(ChalNaColor.textSecondary)
                }
                if let hint {
                    Text(hint)
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                        .padding(.top, 4)
                        .accessibilityIdentifier("livePhotoGuide.hiddenButtonHint")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - 잘 찍는 법

    private var howToShootWell: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("잘 찍는 법")
            LivePhotoCaptureIllustration(style: style)
            VStack(alignment: .leading, spacing: 6) {
                Text("LIVE 표시가 사라질 때까지 그대로")
                    .font(ChalNaTypography.headline)
                    .foregroundStyle(ChalNaColor.accent)
                Text("셔터를 누르면 화면 위에 노란 LIVE 표시가 떠요. 표시가 떠 있는 동안은 아직 녹화 중이에요. 사라질 때까지 카메라를 내리지 마세요.")
                    .font(ChalNaTypography.body)
                    .foregroundStyle(ChalNaColor.textPrimary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChalNaColor.selection, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("livePhotoGuide.keyTip")
            tip("누르기 전에도 잠깐 멈추기",
                "누르기 전 1.5초도 함께 담겨요. 구도를 잡고 하나, 둘 센 뒤 눌러 보세요.")
            tip("움직임이 있는 순간 고르기",
                "파도, 바람에 날리는 머리카락, 웃는 얼굴처럼 움직이는 장면이 잘 어울려요. 이 3초가 찰나의 움직이는 사진이 돼요.")
            tip("소리도 함께 담겨요", "셔터 앞뒤의 소리가 같이 녹음돼요.")
        }
    }

    private func tip(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(ChalNaTypography.headline)
                .foregroundStyle(ChalNaColor.textPrimary)
            Text(detail)
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - 켜지지 않을 때

    private var whenUnavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Live Photo가 켜지지 않을 때")
                .font(ChalNaTypography.headline)
                .foregroundStyle(ChalNaColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            bullet("ProRAW나 HEIF 최대가 켜져 있으면 Live Photo를 찍을 수 없어요.")
            bullet("꺼 둔 Live Photo가 계속 꺼져 있다면 설정 > 카메라 > 설정 유지에서 Live Photo를 확인해 보세요.")
            Text("찍은 사진은 사진 앱에서 길게 누르면 움직임을 볼 수 있어요.")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .padding(.top, 8)
        }
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "·").accessibilityHidden(true)
            Text(text)
        }
        .font(ChalNaTypography.label)
        .foregroundStyle(ChalNaColor.textSecondary)
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(ChalNaTypography.title)
            .foregroundStyle(ChalNaColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 홈에서 촬영 안내를 여는 줄. 제목과 설명을 한 번에 읽는 버튼이다.
public struct LivePhotoGuideRow: View {
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ChalNaIcon(.livePhoto, size: 20)
                    .foregroundStyle(ChalNaColor.textPrimary)
                    .padding(8)
                    .background(ChalNaColor.bg, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Photo 찍는 법")
                        .font(ChalNaTypography.headline)
                        .foregroundStyle(ChalNaColor.textPrimary)
                    Text("셔터 앞뒤 1.5초까지 담는 요령")
                        .font(ChalNaTypography.caption)
                        .foregroundStyle(ChalNaColor.textSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                ChalNaIcon(.chevronRight, size: 13)
                    .foregroundStyle(ChalNaColor.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
            .contentShape(RoundedRectangle(cornerRadius: ChalNaRadius.sm))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.livePhotoGuide")
    }
}

/// 홈의 가로·세로 레이아웃이 바뀌어도 안내 시트는 같은 위치에서 유지한다.
/// 글자 크기 상한은 프레젠테이션 경계를 넘지 못하므로 시트 내용에 다시 건다.
public struct LivePhotoGuidePresentation: ViewModifier {
    @Binding private var isPresented: Bool

    public init(isPresented: Binding<Bool>) {
        _isPresented = isPresented
    }

    public func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) {
                LivePhotoGuideView()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
    }
}

#Preview("iOS 26 이상") {
    LivePhotoGuideView(style: .indicators)
}

#Preview("iOS 18") {
    LivePhotoGuideView(style: .topBar)
}

#Preview("홈의 줄") {
    LivePhotoGuideRow {}
        .padding(24)
        .background(ChalNaColor.bg)
}
