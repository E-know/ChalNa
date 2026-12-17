import ComposableArchitecture
import DesignSystem
import SwiftUI

struct PrintCoverControls: View {
    let store: StoreOf<FilmStillFeature>
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    /// `색 고르기` 뒤에서 iOS 색 선택기를 띄운다.
    @State private var colorPicker = PrintPaperColorPicker.Anchor()

    var body: some View {
        VStack(spacing: 10) {
            if typeSize >= .xxLarge {
                twoRows
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ForEach(store.paperChoices, id: \.self) { choice($0) }
                    }
                    .frame(minWidth: 302)
                    twoRows
                }
            }
            if store.cover.paper == .none {
                Text("종이를 고르면 사진 아래에 제목을 넣을 수 있어요")
                    .multilineTextAlignment(.center)
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .frame(minHeight: 46)
            } else {
                field
                if store.isSeries && store.saveStatus == .idle {
                    Text("오른쪽 아래에 순번이 들어가요")
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                }
            }
        }
    }

    private var twoRows: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
            ForEach(store.paperChoices, id: \.self) { choice($0) }
        }
    }

    private func choice(_ paper: PrintPaper) -> some View {
        let selected = paper == store.cover.paper
        let title: LocalizedStringKey = switch paper {
        case .none: "없음"
        case PrintPaper.white: "백지"
        case .ink: "먹지"
        case .palette: "팔레트"
        case .custom: "색 고르기"
        }
        return Button {
            store.send(.coverPaperSelected(paper))
            // 고른 적 있는 색을 바로 입히고 선택기를 연다. 닫으면 그 색이 남는다.
            if paper == .custom {
                colorPicker.present(color: store.cover.color) { store.send(.coverColorChanged($0)) }
            }
        } label: {
            HStack(spacing: 6) {
                switch paper {
                case .none, .palette:
                    EmptyView()
                case .custom:
                    CustomPaperSwatch(color: store.cover.color)
                default:
                    RoundedRectangle(cornerRadius: ChalNaRadius.xxs)
                        .fill(paper == .ink ? ChalNaColor.textPrimary : ChalNaColor.surfaceRaised)
                        .overlay(RoundedRectangle(cornerRadius: ChalNaRadius.xxs).stroke(ChalNaColor.border))
                        .frame(width: 18, height: 18)
                }
                Text(title)
                    .font(ChalNaTypography.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(selected ? ChalNaColor.accent : ChalNaColor.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? ChalNaColor.selection : ChalNaColor.surface,
                        in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            if paper == .custom {
                PrintPaperColorPicker(anchor: colorPicker)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(Text(title))
        .accessibilityHint(hint(paper))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filmStill.cover.\(paper.rawValue)")
    }

    private func hint(_ paper: PrintPaper) -> Text {
        switch paper {
        case .palette: Text("사진에서 뽑은 색으로 종이와 색 띠를 만들어요")
        case .custom: Text("색 선택기에서 고른 색으로 종이를 칠해요")
        default: Text(verbatim: "")
        }
    }

    private var field: some View {
        HStack(spacing: 4) {
            TextField("표지 제목", text: Binding(
                get: { store.cover.title },
                set: { store.send(.coverTitleChanged($0)) }
            ))
            .font(ChalNaTypography.body)
            .foregroundStyle(ChalNaColor.textPrimary)
            .tint(ChalNaColor.accent)
            .focused($focused)
            .submitLabel(.done)
            .onSubmit { focused = false }
            .accessibilityHint("한 줄에 24자까지 입력할 수 있어요")
            .accessibilityIdentifier("filmStill.coverTitle")

            if !store.cover.title.isEmpty {
                Button {
                    store.send(.coverTitleChanged(""))
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("제목 지우기")
                .accessibilityIdentifier("filmStill.clearTitle")
            }
            Text(verbatim: "\(store.cover.title.count) / 24")
                .font(ChalNaTypography.label)
                .monospacedDigit()
                .fixedSize()
        }
        .foregroundStyle(ChalNaColor.textSecondary)
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(ChalNaColor.surfaceRaised, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
        .overlay {
            RoundedRectangle(cornerRadius: ChalNaRadius.sm)
                .strokeBorder(focused ? ChalNaColor.accent : ChalNaColor.border, lineWidth: focused ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }
}

/// `색 고르기`의 견본. iOS 색 우물처럼 색상환 테두리 안에 지금 고른 종이색을 보인다.
private struct CustomPaperSwatch: View {
    let color: PrintPaperColor

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(AngularGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 6).map {
                    Color(hue: $0, saturation: 0.85, brightness: 0.95)
                }, center: .center), lineWidth: 2.5)
            Circle()
                .fill(Color(cgColor: color.cgColor))
                .padding(4)
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}
