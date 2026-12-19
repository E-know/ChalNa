import ComposableArchitecture
import DesignSystem
import SwiftUI

/// Live Photo를 켜고 찍는 법과 앞뒤 1.5초까지 잘 담는 요령.
/// 내비게이션 스택에 올려 쓰는 화면이라 닫기는 시스템 뒤로 가기가 맡는다.
/// 설계: `docs/plans/2026-12-15-live-photo-guide.md`
public struct LivePhotoGuideView: View {
    private let style: LivePhotoGuide.CameraStyle

    public init(style: LivePhotoGuide.CameraStyle = .current) {
        self.style = style
    }

    public var body: some View {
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
            Text("구도를 잡고 하나, 둘 센 뒤 아래 셔터로 연습해 보세요. 사진은 저장되지 않아요.")
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textPrimary)
            LivePhotoCapturePractice()
            VStack(alignment: .leading, spacing: 6) {
                Text("LIVE 표시가 사라질 때까지 그대로")
                    .font(ChalNaTypography.headline)
                    .foregroundStyle(ChalNaColor.accent)
                Text("셔터를 누르기 전 1.5초도 함께 담겨요. 누른 뒤에는 노란 LIVE 표시가 사라질 때까지 카메라를 가만히 잡아 주세요.")
                    .font(ChalNaTypography.body)
                    .foregroundStyle(ChalNaColor.textPrimary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChalNaColor.selection, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("livePhotoGuide.keyTip")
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

/// 홈의 내비게이션 스택에 올리는 촬영 안내 화면. 상태와 동작이 없어 스택의 한 칸 역할만 한다.
@Reducer
public struct LivePhotoGuideFeature {
    public init() {}

    @ObservableState
    public struct State: Equatable {
        public init() {}
    }

    public enum Action {}

    public var body: some ReducerOf<Self> {
        EmptyReducer()
    }
}

#Preview("iOS 26 이상") {
    NavigationStack { LivePhotoGuideView(style: .indicators) }
}

#Preview("iOS 18") {
    NavigationStack { LivePhotoGuideView(style: .topBar) }
}
