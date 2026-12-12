import Models
import ComposableArchitecture
import DesignSystem
import SwiftUI

public extension FilmPrint {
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
            if store.isPanorama {
                tab("구도", selected: !store.isGrading, id: "composition", action: .gradingChanged(false))
            } else if store.photoCount != 1 {
                tab(store.photoCount == 0 ? "장면" : "사진", selected: !store.isGrading && !store.isDesigningCover && !store.isFraming,
                    id: "scene", action: .gradingChanged(false))
            }
            if store.canFramePhoto {
                tab("구도", selected: store.isFraming, id: "framing", action: .framingTapped)
            }
            tab("색감", selected: store.isGrading, id: "color", action: .gradingChanged(true))
            if !store.isPanorama {
                tab("표지", selected: store.isDesigningCover, id: "cover", action: .coverEditorChanged(true))
            }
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
                if id == "color" && store.grade.style != .original && !(store.canFramePhoto && store.photoCount > 1) {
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
        FilmColorPicker(grade: store.grade, swatches: store.swatches, idPrefix: "filmStill",
                        select: { store.send(.printSelected($0)) },
                        intensityChanged: { store.send(.intensityChanged($0)) })
    }
}

/// 같은 장면으로 색감을 비교한다. 사진과 영상의 편집 상태는 각 화면에서 관리한다.
public struct FilmColorPicker: View {
    private let grade: FilmGrade
    private let swatches: [Data]
    private let idPrefix: String
    private let select: (FilmPrint) -> Void
    private let intensityChanged: (Int) -> Void

    public init(grade: FilmGrade, swatches: [Data], idPrefix: String,
                select: @escaping (FilmPrint) -> Void, intensityChanged: @escaping (Int) -> Void) {
        self.grade = grade
        self.swatches = swatches
        self.idPrefix = idPrefix
        self.select = select
        self.intensityChanged = intensityChanged
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ForEach(Array(FilmPrint.allCases.enumerated()), id: \.element) { index, style in
                    sample(style, index: index)
                }
            }

            if grade.style != .original {
                let intensity = grade.intensity
                HStack(spacing: 12) {
                    Text("강도")
                    ChalNaSlider(value: Binding(
                        get: { Double(grade.intensity) },
                        set: { intensityChanged(Int($0.rounded())) }
                    ), range: 0...100, step: 1)
                    .accessibilityLabel("색감 강도")
                    .accessibilityValue(Text(verbatim: "\(intensity)%"))
                    .accessibilityIdentifier("\(idPrefix).intensity")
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
        let selected = style == grade.style
        let outline = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
        return Button {
            select(style)
        } label: {
            VStack(spacing: 6) {
                outline.fill(ChalNaColor.surface)
                    .frame(height: 52)
                    .overlay {
                        if swatches.indices.contains(index), let image = UIImage(data: swatches[index]) {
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
        .accessibilityIdentifier("\(idPrefix).print.\(style.rawValue)")
    }
}
