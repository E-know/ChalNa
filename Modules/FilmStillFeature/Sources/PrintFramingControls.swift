import ComposableArchitecture
import DesignSystem
import SwiftUI

struct PrintFramingControls: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                option("전체 보기", fill: false)
                option("채우기", fill: true)
            }
            if let axis = store.framingAxis {
                position(axis)
            } else {
                Text(store.activeFraming.fill
                     ? LocalizedStringKey("사진이 인화지에 꼭 맞아요")
                     : "사진 전체가 보이게 여백을 채워요")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
        }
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

    private func position(_ axis: PrintFraming.Axis) -> some View {
        let title: LocalizedStringKey = axis == .horizontal ? "좌우 위치" : "위아래 위치"
        let framing = store.activeFraming
        let value = axis == .horizontal ? framing.horizontal : framing.vertical
        let indicator = Text(verbatim: "\(Int((value * 100).rounded()))%")
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .accessibilityHidden(true)
                Spacer(minLength: 4)
                Button("가운데 맞추기") { store.send(.framingCentered) }
                    .font(ChalNaTypography.headline)
                    .foregroundStyle(value == 0.5 ? ChalNaColor.textSecondary : ChalNaColor.accent)
                    .frame(minHeight: 44)
                    .disabled(value == 0.5)
                    .accessibilityIdentifier("framing.center")
            }
            .font(ChalNaTypography.label)

            ChalNaSlider(value: Binding(
                get: { value },
                set: { store.send(.framingPositionChanged($0)) }
            ), step: 0.01)
            .frame(minHeight: 44)
            .accessibilityLabel(Text(title))
            .accessibilityValue(indicator)
            .accessibilityHint(axis == .horizontal
                               ? Text("값을 높이면 오른쪽이 더 보여요")
                               : Text("값을 높이면 아래쪽이 더 보여요"))
            .accessibilityIdentifier("framing.position")
        }
    }
}
