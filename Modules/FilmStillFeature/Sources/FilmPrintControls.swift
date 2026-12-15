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

    /// 라이브 포토카드 합본에만 배치 탭이 있다.
    private var showsLayout: Bool { store.photoCount > 1 && store.isStrip }

    private var tabCount: Int {
        if store.isPanorama { return 2 }
        return 3 + (store.canFramePhoto || showsLayout ? 1 : 0)
    }

    var body: some View {
        HStack(spacing: 0) {
            if store.isPanorama {
                tab("구도", selected: !store.isGrading, id: "composition", action: .gradingChanged(false))
            } else {
                tab(store.photoCount == 0 ? "장면" : "사진",
                    selected: !store.isGrading && !store.isDesigningCover && !store.isFraming && !store.isLayoutEditing,
                    id: "scene", action: .gradingChanged(false))
            }
            if store.canFramePhoto {
                tab("구도", selected: store.isFraming, id: "framing", action: .framingTapped)
            }
            if showsLayout {
                tab("배치", selected: store.isLayoutEditing, id: "layout", action: .layoutEditorChanged(true))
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
                if id == "color" && store.grade.style != .original && tabCount < 4 {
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
            if store.photoCount > 1 { GradeScopeControls(store: store) }
            FilmColorPicker(grade: store.activeGrade, swatches: store.swatches, idPrefix: "filmStill",
                            select: { store.send(.printSelected($0)) },
                            intensityChanged: { store.send(.intensityChanged($0)) })
        }
    }
}

/// 색감 범위. `모든 사진` 이나 사진 하나를 고르고, 사진 하나에 준 색감은 그 사진에만 남는다.
struct GradeScopeControls: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                scope(nil)
                ForEach(0..<store.photoCount, id: \.self) { scope($0) }
            }
            .padding(3)
            .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
            HStack(spacing: 8) {
                note
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let id = store.gradeScope, store.gradeOverrides[id] != nil {
                    Button("모든 사진과 같게") { store.send(.gradeMatchAllTapped) }
                        .buttonStyle(.chalNa(.ghost, size: .sm))
                        .accessibilityIdentifier("photoPrint.gradeMatchAll")
                }
            }
            .frame(minHeight: 36)
        }
    }

    @ViewBuilder private var note: some View {
        let numbers = store.overriddenPhotoNumbers
        if numbers.isEmpty {
            if store.isStrip || store.isSeries {
                Text(store.photoCount == 2 ? LocalizedStringKey("두 컷에 같은 색감을 적용해요") : "세 컷에 같은 색감을 적용해요")
            }
        } else {
            Text("\(numbers.map(String.init).joined(separator: "·"))번 사진은 따로 정한 색감이에요")
        }
    }

    private func scope(_ index: Int?) -> some View {
        let selected = store.gradeScopeIndex == index
        let custom = index.map { store.overriddenPhotoNumbers.contains($0 + 1) } ?? false
        return Button { store.send(.gradeScopeSelected(index)) } label: {
            HStack(spacing: 4) {
                if let index {
                    Text(verbatim: String(index + 1))
                } else {
                    Text("모든 사진").lineLimit(1).minimumScaleFactor(0.7)
                }
                if custom {
                    Circle().fill(ChalNaColor.accent).frame(width: 6, height: 6).accessibilityHidden(true)
                }
            }
            .font(ChalNaTypography.label)
            .fontWeight(selected ? .bold : .medium)
            .foregroundStyle(selected ? ChalNaColor.textPrimary : ChalNaColor.textSecondary)
            .frame(maxWidth: index == nil ? .infinity : 72, minHeight: 38)
            .background(selected ? ChalNaColor.surfaceRaised : .clear, in: RoundedRectangle(cornerRadius: ChalNaRadius.xs))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(index.map { Text(StillScrubber.title(for: $0)) } ?? Text("모든 사진"))
        .accessibilityValue(custom ? Text("따로 정한 색감") : Text(verbatim: ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(index.map { "photoPrint.gradeScope.\($0)" } ?? "photoPrint.gradeScope.all")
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
