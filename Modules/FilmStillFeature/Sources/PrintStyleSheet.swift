import ComposableArchitecture
import DesignSystem
import SwiftUI

struct PrintStyleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReplace = false
    @State private var confirmRemoval = false
    let store: StoreOf<FilmStillFeature>

    private var saved: SavedPrintStyle? { store.savedStyle }
    private var matches: Bool { saved == store.currentStyle }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("내 사진 스타일")
                        .font(ChalNaTypography.title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("닫기", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .buttonStyle(.plain)
                        .background(ChalNaColor.surface, in: Circle())
                        .accessibilityIdentifier("style.close")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("비율과 색감, 종이를 다시 쓸 수 있어요.")
                    Text("사진과 제목은 저장하지 않아요.")
                }
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textSecondary)

                if let saved {
                    summary("보관한 스타일", saved)
                    Divider()
                }
                summary("현재 스타일", store.currentStyle)
                if store.styleWriteFailed {
                    Text("스타일을 변경하지 못했어요. 다시 시도해 주세요.")
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.danger)
                }
                if saved == nil {
                    Button("현재 스타일 보관") {
                        store.send(.bookmarkStyle)
                        if !store.styleWriteFailed { dismiss() }
                    }
                    .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                    .accessibilityIdentifier("style.save")
                } else {
                    Button(matches ? LocalizedStringKey("이미 같은 스타일이에요") : "보관한 스타일 적용") {
                        store.send(.applyStyle)
                        dismiss()
                    }
                    .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                    .disabled(matches)
                    .accessibilityIdentifier("style.apply")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { management }
                        VStack(alignment: .leading, spacing: 4) { management }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(ChalNaColor.textPrimary)
        .chalNaScreen()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(saved == nil ? 296 : 410), .large])
        .alert("보관한 스타일을 바꿀까요?", isPresented: $confirmReplace) {
            Button("교체", role: .destructive) {
                store.send(.bookmarkStyle)
                if !store.styleWriteFailed { dismiss() }
            }
            .accessibilityIdentifier("style.confirmReplace")
            Button("취소", role: .cancel) {}
        } message: {
            Text("이전에 보관한 스타일은 사라져요.")
        }
        .alert("보관한 스타일을 지울까요?", isPresented: $confirmRemoval) {
            Button("삭제", role: .destructive) {
                store.send(.removeStyle)
                if !store.styleWriteFailed { dismiss() }
            }
            .accessibilityIdentifier("style.confirmRemove")
            Button("취소", role: .cancel) {}
        } message: {
            Text("지금 편집 중인 사진은 그대로 유지돼요.")
        }
    }

    @ViewBuilder private var management: some View {
        if !matches {
            Button("현재 스타일로 교체") { confirmReplace = true }
                .buttonStyle(.chalNa(.ghost, size: .md))
                .accessibilityIdentifier("style.replace")
        }
        Button(role: .destructive) { confirmRemoval = true } label: {
            Text("보관 삭제")
                .font(ChalNaTypography.headline)
                .foregroundStyle(ChalNaColor.danger)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("style.remove")
    }

    private func summary(_ title: LocalizedStringKey, _ style: SavedPrintStyle) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    format(style)
                    Text(verbatim: "·")
                    color(style)
                    Text(verbatim: "·")
                    paper(style)
                }
                VStack(alignment: .leading, spacing: 4) {
                    format(style)
                    color(style)
                    paper(style)
                }
            }
            .font(ChalNaTypography.headline)
        }
        .accessibilityElement(children: .combine)
    }

    private func format(_ style: SavedPrintStyle) -> Text {
        Text(style.format == .story ? LocalizedStringKey("스토리 9:16") : "피드 4:5")
    }

    private func color(_ style: SavedPrintStyle) -> some View {
        HStack(spacing: 3) {
            Text(style.grade.style.title)
            if style.grade.style != .original {
                Text(verbatim: "\(style.grade.intensity)%").monospacedDigit()
            }
        }
    }

    private func paper(_ style: SavedPrintStyle) -> Text {
        if style.coverPaper == .none {
            return Text(style.stripPaper == .light ? LocalizedStringKey("흰색 인화지") : "검정 인화지")
        }
        if style.coverPaper == .palette { return Text("팔레트 표지") }
        if style.coverPaper == .custom { return Text("직접 고른 색 표지") }
        return Text(style.coverPaper == .ink ? LocalizedStringKey("먹지 표지") : "백지 표지")
    }
}
