import Testing
import Foundation
import ComposableArchitecture
import AppCore
@testable import SettingsFeature

@MainActor
struct SupportFeatureTests {
    @Test func emptyTextDoesNotPresentAnEmail() async {
        let store = TestStore(initialState: SupportFeature.State()) { SupportFeature() }
        await store.send(.composeTapped(canCompose: true))
        await store.send(.composeTapped(canCompose: false))
    }

    @Test func onlyMailSentConfirmsSubmission() async throws {
        var initial = SupportFeature.State()
        initial.text = "버그를 발견했어요"
        let store = TestStore(initialState: initial) { SupportFeature() }
        store.exhaustivity = .off
        await store.send(.composeTapped(canCompose: true))
        let draft = try #require(store.state.composing)
        #expect(draft.body == initial.text)
        await store.send(.composeTapped(canCompose: false))
        await store.send(.textChanged("중복 입력"))
        await store.send(.composerFinished(UUID(), .sent))
        #expect(store.state.composing == draft)
        #expect(store.state.text == initial.text)
        await store.send(.composerFinished(draft.id, .sent))
        #expect(store.state.composing == nil)
        #expect(store.state.text.isEmpty)
        #expect(store.state.alert?.isSuccess == true)
    }

    @Test(arguments: [SupportFeature.MailResult.cancelled, .saved, .failed])
    func preservesDraftIfNotSent(result: SupportFeature.MailResult) async throws {
        var initial = SupportFeature.State()
        initial.text = "  문의\n내용  "
        let store = TestStore(initialState: initial) { SupportFeature() }
        store.exhaustivity = .off
        await store.send(.composeTapped(canCompose: true))
        let draft = try #require(store.state.composing)
        await store.send(.composerFinished(draft.id, result))
        #expect(store.state.composing == nil)
        #expect(store.state.text == initial.text)
        #expect(store.state.alert == nil)
        #expect(store.state.needsCopy == (result == .failed))
    }

    @Test(arguments: [true, false])
    func handoffToMailAppAlwaysKeepsOriginalText(accepted: Bool) async throws {
        var initial = SupportFeature.State()
        initial.text = "  제목&본문 ✨  "
        let store = TestStore(initialState: initial) { SupportFeature() }
        store.exhaustivity = .off
        await store.send(.composeTapped(canCompose: false))
        let draft = try #require(store.state.opening)
        await store.send(.externalAppOpened(UUID(), accepted: !accepted))
        #expect(store.state.opening == draft)
        await store.send(.externalAppOpened(draft.id, accepted: accepted))
        #expect(store.state.needsCopy == !accepted)
        #expect(store.state.text == initial.text)
        #expect(store.state.alert == nil)
        #expect(!store.state.busy)
        await store.send(.composeTapped(canCompose: true))
        #expect(store.state.composing?.body == initial.text)
        #expect(!store.state.needsCopy)
    }

    @Test func longMessageDoesNotOpenATruncatedMailURL() async {
        var initial = SupportFeature.State()
        initial.text = String(repeating: "여행 사진", count: 400)
        let store = TestStore(initialState: initial) { SupportFeature() }
        await store.send(.composeTapped(canCompose: false)) { $0.needsCopy = true }
        #expect(store.state.text == initial.text)
        await store.send(.textChanged("")) {
            $0.text = ""
            $0.needsCopy = false
        }
    }

    @Test func fiveConsecutiveOtherSelectionsShowRedeemSheet() async {
        let store = TestStore(initialState: SupportFeature.State()) { SupportFeature() }
        store.exhaustivity = .off

        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))

        #expect(store.state.isRedeemPresented)
    }

    @Test func nonOtherSelectionResetsHiddenRedeemCounter() async {
        let store = TestStore(initialState: SupportFeature.State()) { SupportFeature() }
        store.exhaustivity = .off

        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.bug))
        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))
        await store.send(.categorySelected(.other))

        #expect(!store.state.isRedeemPresented)
    }

    @Test func correctRedeemCodeUnlocksQuota() async {
        let redeemedCodes = LockIsolated<[String]>([])
        var initial = SupportFeature.State()
        initial.isRedeemPresented = true
        initial.redeemCode = "test-fixture-only"
        let store = TestStore(initialState: initial) {
            SupportFeature()
        } withDependencies: {
            $0.exportQuotaClient.redeem = { code in
                redeemedCodes.withValue { $0.append(code) }
                return true
            }
        }
        store.exhaustivity = .off

        await store.send(.redeemSubmitted)

        #expect(redeemedCodes.value == ["test-fixture-only"])
        #expect(!store.state.isRedeemPresented)
        #expect(store.state.alert?.message == "2026년까지 영상 생성 제한이 해제됐어요.")
    }
}
