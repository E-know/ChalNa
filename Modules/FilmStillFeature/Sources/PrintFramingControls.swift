import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 한 컷·따로 저장의 구도 탭. 전체 보기와 채우기를 고르고, 채우기면 `위치 조정` 화면에서 사진을 옮기고 키운다.
struct PrintFramingControls: View {
    let store: StoreOf<FilmStillFeature>
    let adjust: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                option("전체 보기", fill: false)
                option("채우기", fill: true)
            }
            if store.activeFraming.fill {
                position
            } else {
                Text("사진 전체가 보이게 여백을 채워요")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
        }
    }

    /// 미리보기를 눌러도 같은 화면이 열린다. 가운데 맞추기는 확대도 1배로 되돌린다.
    private var position: some View {
        let centered = store.activeFraming.crop.isCentered
        return HStack(spacing: 8) {
            Button("위치 조정", action: adjust)
                .buttonStyle(.chalNa(.secondary, size: .md, fillWidth: true))
                .accessibilityHint(Text("칸 안에서 사진을 옮기고 키워요"))
                .accessibilityIdentifier("framing.adjust")
                .disabled(store.photoAdjustment == nil)
            if !centered, let id = store.selectedPhotoID {
                Button("가운데 맞추기") { store.send(.photoAdjusted(id: id, PrintCellFraming())) }
                    .buttonStyle(.chalNa(.ghost, size: .md))
                    .accessibilityIdentifier("framing.center")
            }
        }
        .frame(minHeight: 44)
    }

    private func option(_ title: LocalizedStringKey, fill: Bool) -> some View {
        let selected = store.activeFraming.fill == fill
        return Button {
            store.send(.fillChanged(fill))
        } label: {
            Text(title)
                .font(ChalNaTypography.headline)
                .foregroundStyle(selected ? ChalNaColor.accent : ChalNaColor.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? ChalNaColor.selection : ChalNaColor.surface,
                            in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(fill ? Text("가장자리를 잘라 사진으로 채워요") : Text("사진 전체가 보이게 여백을 채워요"))
        .accessibilityIdentifier(fill ? "framing.fill" : "framing.fit")
    }
}
