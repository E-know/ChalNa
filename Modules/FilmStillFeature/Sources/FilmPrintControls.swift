import ComposableArchitecture
import DesignSystem
import SwiftUI

private extension FilmPrint {
    var title: LocalizedStringKey {
        switch self {
        case .original: "원본"
        case .sunset: "노을"
        case .tide: "물빛"
        case .silver: "은염"
        }
    }
}

struct StillTools: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        HStack(spacing: 0) {
            tab("장면", selected: !store.isGrading && !store.isDesigningCover,
                id: "scene", action: .gradingChanged(false))
            tab("색감", selected: store.isGrading, id: "color", action: .gradingChanged(true))
            tab("표지", selected: store.isDesigningCover, id: "cover", action: .coverEditorChanged(true))
        }
        .background(alignment: .bottom) { Rectangle().fill(ChalNaColor.border).frame(height: 1) }
    }

    private func tab(_ title: LocalizedStringKey, selected: Bool,
                     id: String, action: FilmStillFeature.Action) -> some View {
        Button {
            store.send(action)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if id == "color" && store.grade.style != .original {
                    Text(verbatim: "·")
                    Text(store.grade.style.title)
                }
            }
            .font(ChalNaTypography.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .foregroundStyle(selected ? ChalNaColor.textPrimary : ChalNaColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(alignment: .bottom) {
                if selected { Rectangle().fill(ChalNaColor.accent).frame(height: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filmStill.\(id)")
    }
}

struct FilmPrintControls: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ForEach(Array(FilmPrint.allCases.enumerated()), id: \.element) { index, style in
                    sample(style, index: index)
                }
            }

            if store.grade.style != .original {
                let intensity = store.grade.intensity
                HStack(spacing: 12) {
                    Text("강도")
                    ChalNaSlider(value: Binding(
                        get: { Double(store.grade.intensity) },
                        set: { store.send(.intensityChanged(Int($0.rounded()))) }
                    ), range: 0...100, step: 1)
                    .accessibilityLabel("색감 강도")
                    .accessibilityValue(Text(verbatim: "\(intensity)%"))
                    .accessibilityIdentifier("filmStill.intensity")
                    Text(verbatim: "\(intensity)%")
                        .monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .frame(minHeight: 44)
            } else {
                Text("색감을 고르면 강도를 조절할 수 있어요")
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
        }
        .font(ChalNaTypography.label)
    }

    private func sample(_ style: FilmPrint, index: Int) -> some View {
        let selected = style == store.grade.style
        let outline = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
        return Button {
            store.send(.printSelected(style))
        } label: {
            VStack(spacing: 6) {
                outline.fill(ChalNaColor.surface)
                    .frame(height: 52)
                    .overlay {
                        if store.swatches.indices.contains(index), let image = UIImage(data: store.swatches[index]) {
                            Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
                        }
                    }
                    .clipShape(outline)
                    .overlay {
                        if selected { outline.stroke(ChalNaColor.accent, lineWidth: 2) }
                    }
                Text(style.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(selected ? ChalNaColor.accent : ChalNaColor.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(style.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filmStill.print.\(style.rawValue)")
    }
}
