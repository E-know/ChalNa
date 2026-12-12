#if targetEnvironment(simulator)
import AppCore
import Foundation
import StoreKit
import StoreKitTest
import Testing

/// 테스트 번들의 로컬 상품과 격리된 시뮬레이터에서만 실행한다.
@Suite(.serialized)
struct StudioStoreKitTests {
    private final class BundleMarker: NSObject {}

    private actor Updates {
        var revocation: StudioTransaction?

        func record(_ stream: AsyncStream<StudioTransaction>) async {
            for await transaction in stream where !transaction.isActive {
                revocation = transaction
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func localLifetimePurchaseSurvivesNewClientAndRefundRevokesAccess() async throws {
        let bundle = Bundle(for: BundleMarker.self)
        let url = try #require(bundle.url(forResource: "StudioTest", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let client = StudioClient.live
        let stream = client.updates()
        let updates = Updates()
        let listener = Task { await updates.record(stream) }
        defer { listener.cancel() }

        let before = try await client.entitlement()
        try #require(!before)
        await #expect(throws: StudioClientError.unavailable) { _ = try await client.purchase() }
        #expect(session.allTransactions().isEmpty)

        // 테스트 전용 상품명이 일치하는지 먼저 확인한다. 다른 상점 환경에서는 결제를 시도하지 않는다.
        let products = try await Product.products(for: [StudioClient.productID])
        let local = try #require(products.first)
        try #require(local.id == StudioClient.productID && local.type == .nonConsumable)
        try #require(local.displayName == "Studio Simulator Fixture 5C24F838")
        let displayedPrice = try await client.loadPrice()
        try #require(!displayedPrice.isEmpty && displayedPrice == local.displayPrice)

        guard case let .verified(purchase) = try await client.purchase() else {
            Issue.record("로컬 비소모성 구입이 검증되지 않았습니다.")
            return
        }
        try #require(purchase.isActive)
        let transactions = session.allTransactions().filter { $0.productIdentifier == StudioClient.productID }
        try #require(transactions.count == 1)
        let row = try #require(transactions.first)
        try await eventually { try await client.entitlement() }
        await purchase.finish()

        // 상품을 다시 조회하거나 구입 복원을 호출하지 않아도, 새 인스턴스가 현재 권한을 읽어야 한다.
        let reopened = StudioClient.live
        let hasAccess = try await reopened.entitlement()
        try #require(hasAccess)

        try session.refundTransaction(identifier: row.identifier)
        try await eventually { await updates.revocation != nil }
        let event = await updates.revocation
        let refund = try #require(event)
        #expect(refund.id == purchase.id)
        #expect(!refund.isActive)
        try await eventually { try await reopened.entitlement() == false }
        await refund.finish()
    }

    @Test(.timeLimit(.minutes(1))) @MainActor
    func approvalThenRefundRestoresTheExistingFreeLimit() async throws {
        let bundle = Bundle(for: BundleMarker.self)
        let url = try #require(bundle.url(forResource: "StudioTest", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.askToBuyEnabled = true
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }
        let products = try await Product.products(for: [StudioClient.productID])
        try #require(products.first?.displayName == "Studio Simulator Fixture 5C24F838")

        let access = StudioAccess()
        let studio = StudioStore(client: .live, access: access)
        let now = Date()
        let quota = ExportQuotaClient.tracking(ExportQuotaLedger(exportedAt: [now, now]),
                                               isStudio: { access.isPurchased })
        studio.start()
        try await eventually { access.canOffer }
        #expect(quota.checkExport() == .blocked(.dailyLimit))
        await studio.purchase()
        try #require(studio.pending)
        #expect(!access.isPurchased && !access.canOffer)
        #expect(quota.checkExport() == .blocked(.dailyLimit))
        let row = try #require(session.allTransactions().first { $0.productIdentifier == StudioClient.productID })
        try session.approveAskToBuyTransaction(identifier: row.identifier)
        try await eventually { access.isPurchased }
        #expect(!studio.pending && quota.checkExport() == .allowed)
        let id = UUID()
        #expect(quota.reserveExport(id) == .allowed)
        quota.finishExport(id, true)
        let current = try #require(session.allTransactions().last { $0.productIdentifier == StudioClient.productID })
        try session.refundTransaction(identifier: current.identifier)
        try await eventually { !access.isPurchased }
        #expect(quota.checkExport() == .blocked(.dailyLimit))
    }

    /// StoreKit의 비동기 권한 갱신을 기다리되 응답이 없으면 테스트를 종료한다.
    private func eventually(_ condition: () async throws -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while clock.now < deadline {
            if try await condition() { return }
            try await clock.sleep(for: .milliseconds(75))
        }
        let satisfied = try await condition()
        try #require(satisfied)
    }
}
#endif
