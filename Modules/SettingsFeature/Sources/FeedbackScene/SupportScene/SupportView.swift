import SwiftUI
import MessageUI
import ComposableArchitecture
import DesignSystem
import Models

/// 문의·신고 화면. 분류와 내용을 준비한 뒤 사용자가 메일 앱에서 직접 보낸다.
public struct SupportView: View {
    @Environment(\.openURL) private var openURL
    @State private var copied: CopyTarget?
    private enum CopyTarget { case address, body }

    @Bindable var store: StoreOf<SupportFeature>

    private let placeholder = String(localized: "불편한 점이나 제안을 자유롭게 적어주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)

    public init(store: StoreOf<SupportFeature>) {
        self.store = store
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                categoryPicker
                editor
                contact
                composeButton
                if store.needsCopy { copyHelp }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 64)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("완료") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
                .accessibilityIdentifier("support.done")
            }
        }
        .chalNaScreen()
        .onChange(of: store.text) { _, _ in copied = nil }
        .onChange(of: store.opening?.id, initial: true) { _, _ in
            guard let draft = store.opening, let url = draft.mailtoURL else { return }
            openURL(url) { accepted in
                Task { @MainActor in store.send(.externalAppOpened(draft.id, accepted: accepted)) }
            }
        }
        .sheet(item: Binding(
            get: { store.composing },
            set: { value in
                if value == nil, let draft = store.composing {
                    store.send(.composerFinished(draft.id, .cancelled))
                }
            }
        )) { draft in
            SupportMailComposer(draft: draft) { result in
                store.send(.composerFinished(draft.id, result))
            }
            .ignoresSafeArea()
            .interactiveDismissDisabled()
        }
        .navigationTitle("문의·신고")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "알림",
            isPresented: Binding(
                get: { store.alert != nil },
                set: { if !$0 { store.send(.alertDismissed) } }
            ),
            presenting: store.alert
        ) { _ in
            Button("확인", role: .cancel) {
                // 성공 시 화면 닫기 판단은 reducer(alertDismissed)가 한다.
                store.send(.alertDismissed)
            }
        } message: { info in
            Text(info.message)
        }
        .sheet(
            isPresented: Binding(
                get: { store.isRedeemPresented },
                set: { store.send(.redeemPresentedChanged($0)) }
            )
        ) {
            redeemCodeSheet
                .presentationDetents([.height(280)])
                .presentationDragIndicator(.visible)
                .presentationBackground(ChalNaColor.surfaceRaised)
                // RootView 의 전역 Dynamic Type 상한(.dynamicTypeSize(...accessibility1))은
                // sheet 경계를 넘어 전달되지 않는다(실측 확인) — 여기서 다시 건다.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    // MARK: - Category

    private var categoryPicker: some View {
        HStack(spacing: 8) {
            ForEach(FeedbackCategory.allCases, id: \.self) { category in
                Button {
                    store.send(.categorySelected(category))
                } label: {
                    categoryChip(category)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(store.category == category ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    /// 아이콘 없는 텍스트 전용 선택 칩.
    private func categoryChip(_ category: FeedbackCategory) -> some View {
        let isSelected = store.category == category
        return Text(verbatim: category.koreanName)
            .font(ChalNaTypography.label)
            .foregroundColor(isSelected ? ChalNaColor.accent : ChalNaColor.textSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? ChalNaColor.selection : ChalNaColor.surface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? ChalNaColor.accent : ChalNaColor.border, lineWidth: 1)
            )
            .contentShape(Capsule())
    }

    // MARK: - Editor

    private var editor: some View {
        ChalNaTextArea(placeholder: placeholder, minHeight: 180,
                       text: $store.text.sending(\.textChanged))
    }

    private var contact: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    address
                    Spacer(minLength: 0)
                    copyAddress
                }
                VStack(alignment: .leading, spacing: 4) { address; copyAddress }
            }
            Text("메일 앱에서 내용을 확인하고 보내세요. 보내는 사람의 이메일 주소가 함께 전달돼요.")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var address: some View {
        Text(verbatim: SupportMailDraft.recipient)
            .font(ChalNaTypography.body)
            .foregroundStyle(ChalNaColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var copyAddress: some View {
        Button {
            copy(SupportMailDraft.recipient, target: .address)
        } label: {
            Text(copied == .address ? LocalizedStringKey("주소 복사 완료") : "주소 복사")
        }
        .buttonStyle(.chalNa(.ghost, size: .md))
        .accessibilityIdentifier("support.copyAddress")
    }

    private var composeButton: some View {
        Button("이메일 작성") {
            copied = nil
            store.send(.composeTapped(canCompose: MFMailComposeViewController.canSendMail()))
        }
        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
        .disabled(store.busy || store.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("support.compose")
    }

    private var copyHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("메일 앱을 열 수 없어요")
                .font(ChalNaTypography.headline)
                .foregroundStyle(ChalNaColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text("주소와 내용을 복사해 사용 중인 메일 앱에 붙여넣어 주세요.")
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textSecondary)
            Button {
                copy(store.text, target: .body)
            } label: {
                Text(copied == .body ? LocalizedStringKey("내용 복사 완료") : "내용 복사")
            }
            .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
            .accessibilityIdentifier("support.copyBody")
        }
        .padding(.top, 8)
    }

    private func copy(_ text: String, target: CopyTarget) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        copied = target
    }

    private var redeemCodeSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("리딤 코드")
                .font(ChalNaTypography.title)
                .foregroundColor(ChalNaColor.textPrimary)

            Text("코드를 입력하면 2026년까지 영상 생성 제한이 해제돼요.")
                .font(ChalNaTypography.label)
                .foregroundColor(ChalNaColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ChalNaTextField(
                placeholder: String(localized: "리딤 코드", bundle: AppLocalization.bundle, locale: AppLocalization.locale),
                errorText: store.redeemError,
                text: $store.redeemCode.sending(\.redeemCodeChanged)
            )

            Button {
                store.send(.redeemSubmitted)
            } label: {
                Text("적용")
            }
            .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
            .disabled(store.redeemCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ChalNaColor.surfaceRaised.ignoresSafeArea())
    }
}

#Preview {
    SupportView(store: Store(initialState: SupportFeature.State()) { SupportFeature() })
}
