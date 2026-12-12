import ComposableArchitecture
import Foundation
import AnalyticsService
import AppCore
import Models

/// 문의·신고 화면. 자유 텍스트 + 분류로 사용자가 확인할 메일 초안을 준비한다.
@Reducer
public struct SupportFeature {
    public init() {}

    @ObservableState
    public struct State: Equatable {
        public var text = ""
        public var category: FeedbackCategory = .bug
        var composing: SupportMailDraft?
        var opening: SupportMailDraft?
        var needsCopy = false
        var busy: Bool { composing != nil || opening != nil }
        /// 성공 알림을 확인하면 설정 목록으로 돌아간다.
        public var alert: AlertInfo?
        public var otherCategoryTapCount = 0
        public var isRedeemPresented = false
        public var redeemCode = ""
        public var redeemError: String?
        public init() {}
    }

    /// 전송 결과 알림. 실패하면 문안을 그대로 두어 다시 전송할 수 있다.
    public struct AlertInfo: Equatable {
        public let message: String
        public let isSuccess: Bool
    }

    public enum MailResult: Sendable { case cancelled, saved, sent, failed }

    public enum Action {
        case textChanged(String)
        case categorySelected(FeedbackCategory)
        case composeTapped(canCompose: Bool)
        case composerFinished(UUID, MailResult)
        case externalAppOpened(UUID, accepted: Bool)
        case alertDismissed
        case redeemPresentedChanged(Bool)
        case redeemCodeChanged(String)
        case redeemSubmitted
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            case finished
        }
    }

    @Dependency(\.analyticsTracker) var analyticsTracker
    @Dependency(\.exportQuotaClient) var exportQuotaClient

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .textChanged(value):
                guard !state.busy else { return .none }
                state.text = value
                if value.isEmpty { state.needsCopy = false }
                return .none

            case let .categorySelected(category):
                guard !state.busy else { return .none }
                state.category = category
                if category == .other {
                    state.otherCategoryTapCount += 1
                    if state.otherCategoryTapCount >= 5 {
                        state.otherCategoryTapCount = 0
                        state.redeemCode = ""
                        state.redeemError = nil
                        state.isRedeemPresented = true
                    }
                } else {
                    state.otherCategoryTapCount = 0
                }
                return .none

            case let .composeTapped(canCompose):
                guard !state.busy, state.alert == nil,
                      let draft = SupportMailDraft(text: state.text, category: state.category) else { return .none }
                state.needsCopy = false
                if canCompose {
                    state.composing = draft
                } else if draft.mailtoURL != nil {
                    state.opening = draft
                } else {
                    state.needsCopy = true
                }
                return .none

            case let .externalAppOpened(id, accepted):
                guard state.opening?.id == id else { return .none }
                state.opening = nil
                // 다른 앱이 URL을 받아도 사용자가 메일을 보냈는지는 알 수 없다.
                state.needsCopy = !accepted
                return .none

            case let .composerFinished(id, result):
                guard state.composing?.id == id else { return .none }
                state.composing = nil
                switch result {
                case .sent:
                    analyticsTracker.log(.feedbackSubmitted(category: state.category.rawValue))
                    state.text = ""
                    state.alert = AlertInfo(message: String(localized: "메일 앱에 전송을 요청했어요.",
                                                           bundle: AppLocalization.bundle, locale: AppLocalization.locale),
                                            isSuccess: true)
                case .failed:
                    analyticsTracker.log(.feedbackSendFailed(reason: "mail_composer"))
                    state.needsCopy = true
                case .cancelled, .saved:
                    break
                }
                return .none

            case .alertDismissed:
                let wasSuccess = state.alert?.isSuccess == true
                state.alert = nil
                return wasSuccess ? .send(.delegate(.finished)) : .none

            case let .redeemPresentedChanged(isPresented):
                state.isRedeemPresented = isPresented
                if !isPresented {
                    state.redeemCode = ""
                    state.redeemError = nil
                }
                return .none

            case let .redeemCodeChanged(code):
                state.redeemCode = code
                state.redeemError = nil
                return .none

            case .redeemSubmitted:
                let code = state.redeemCode.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !code.isEmpty else {
                    state.redeemError = String(localized: "리딤 코드를 입력해 주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
                    return .none
                }
                guard exportQuotaClient.redeem(code) else {
                    state.redeemError = String(localized: "리딤 코드가 맞지 않아요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
                    return .none
                }
                state.isRedeemPresented = false
                state.redeemCode = ""
                state.redeemError = nil
                state.alert = AlertInfo(message: String(localized: "2026년까지 영상 생성 제한이 해제됐어요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale), isSuccess: false)
                return .none

            case .delegate:
                return .none
            }
        }
    }
}
