import ComposableArchitecture
import DesignSystem
import SwiftUI

struct PanoramaCountPicker: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        HStack(spacing: 12) {
            Text("피드 4:5")
                .font(ChalNaTypography.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(2...3, id: \.self) { count in
                    Button {
                        store.send(.panoramaCountChanged(count))
                    } label: {
                        Text(count == 2 ? LocalizedStringKey("두 장") : "세 장")
                    }
                    .buttonStyle(PanoramaSegment(selected: count == store.panoramaCount))
                    .accessibilityAddTraits(count == store.panoramaCount ? .isSelected : [])
                    .accessibilityIdentifier("panorama.count.\(count)")
                }
            }
            .padding(3)
            .frame(maxWidth: 208)
            .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
        }
        .disabled(store.saveStatus == .saving)
    }
}

struct PanoramaPagePicker: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0...store.panoramaCount, id: \.self) { number in
                let index: Int? = number == 0 ? nil : number - 1
                let current = store.panoramaPage == index
                Button {
                    store.send(.panoramaPageSelected(index))
                } label: {
                    if number == 0 {
                        Text("전체")
                    } else {
                        Text(verbatim: String(number)).monospacedDigit()
                    }
                }
                .buttonStyle(PanoramaSegment(selected: current))
                .accessibilityLabel(Text(number == 0 ? "전체" : StillScrubber.title(for: index)))
                .accessibilityAddTraits(current ? .isSelected : [])
                .accessibilityIdentifier("panorama.page.\(number)")
            }
        }
        .padding(3)
        .frame(maxWidth: 270)
        .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
        .disabled(store.saveStatus == .saving)
    }
}

private struct PanoramaSegment: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ChalNaTypography.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(selected ? ChalNaColor.textPrimary : ChalNaColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(selected ? ChalNaColor.surfaceRaised : .clear, in: RoundedRectangle(cornerRadius: ChalNaRadius.xs))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}
