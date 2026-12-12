import ComposableArchitecture
import Foundation
import Testing
@testable import AppCore

@MainActor
struct StudioStoreTests {
    private func client(
        loadPrice: @escaping @Sendable () async throws -> String = { "₩7,700" },
        entitlement: @escaping @Sendable () async throws -> Bool = { false },
        purchase: @escaping @Sendable () async throws -> StudioPurchase = { .cancelled },
        restore: @escaping @Sendable () async throws -> Void = {},
        updates: @escaping @Sendable () -> AsyncStream<StudioUpdate> = { AsyncStream { $0.finish() } }
    ) -> StudioClient {
        StudioClient(loadPrice: loadPrice, entitlement: entitlement, purchase: purchase,
                     restore: restore, updates: updates)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        try #require(condition())
    }

    @Test func startsOnlyOneListenerAndNeverRestoresWithoutARequest() async throws {
        let subscriptions = LockIsolated(0)
        let reads = LockIsolated(0)
        let access = StudioAccess()
        let store = StudioStore(client: client(entitlement: {
            reads.withValue { $0 += 1 }
            return false
        }, restore: {
            Issue.record("Unexpected sync")
        }, updates: {
            subscriptions.withValue { $0 += 1 }
            return AsyncStream { $0.finish() }
        }), access: access)
        #expect(!access.isPurchased && !access.canOffer && store.price == nil)
        store.start()
        store.start()
        try await waitUntil { !store.isBusy }
        #expect(store.price == "₩7,700" && store.canPurchase && access.canOffer)
        #expect(subscriptions.value == 1 && reads.value == 1)
        await store.refresh()
        #expect(reads.value == 2 && subscriptions.value == 1)
    }

    @Test func latestPriceWinsAndAnEarlierPriceCannotBePurchasedDuringRefresh() async throws {
        let access = StudioAccess()
        let calls = LockIsolated(0)
        let stale = AsyncStream<String>.makeStream()
        defer { stale.continuation.finish() }
        let store = StudioStore(client: client(loadPrice: {
            let call = calls.withValue { value in
                value += 1
                return value
            }
            switch call {
            case 1: return "₩7,700"
            case 2:
                var iterator = stale.stream.makeAsyncIterator()
                return await iterator.next() ?? ""
            default: return "₩9,900"
            }
        }, purchase: {
            Issue.record("Stale price")
            return .cancelled
        }), access: access)
        await store.refresh()
        #expect(store.canPurchase)
        let older = Task { await store.refresh() }
        try await waitUntil { calls.value == 2 }
        #expect(store.isBusy && !store.canPurchase && !access.canOffer)
        await store.purchase()
        await store.refresh()
        stale.continuation.yield("₩8,800")
        await older.value
        #expect(store.price == "₩9,900" && store.canPurchase && access.canOffer)
    }

    @Test func unavailableProductCannotBePurchasedButDoesNotBlockExistingRights() async {
        let owns = LockIsolated(false)
        let access = StudioAccess()
        let store = StudioStore(client: client(loadPrice: {
            throw StudioClientError.unavailable
        }, entitlement: { owns.value }, purchase: {
            Issue.record("Missing product")
            return .cancelled
        }), access: access)
        await store.refresh()
        #expect(!store.isPurchased && !access.canOffer)
        #expect(store.price == nil && store.notice == .unavailable)
        await store.purchase()
        owns.withValue { $0 = true }
        await store.refresh()
        #expect(store.isPurchased && access.isPurchased && store.notice == nil)
        #expect(!access.canOffer && store.price == nil)
        owns.withValue { $0 = false }
        await store.refresh()
        #expect(!store.isPurchased && !access.isPurchased)
    }

    @Test func verificationFailureDoesNotEnablePurchaseOrGrantAccess() async {
        let access = StudioAccess()
        let store = StudioStore(client: client(entitlement: {
            throw StudioClientError.unverified
        }, purchase: {
            Issue.record("Unknown ownership")
            return .cancelled
        }), access: access)
        await store.refresh()
        await store.purchase()
        #expect(!access.canOffer && !access.isPurchased && !store.isPurchased)
        #expect(store.notice == .verificationFailed)
        await store.restore()
        #expect(store.notice == .verificationFailed && !access.isPurchased)
    }

    @Test(arguments: [StudioClientError.unverified, .priceChanged, .unavailable, .purchaseInProgress])
    func failedPurchaseDoesNotUnlock(error: StudioClientError) async {
        let access = StudioAccess()
        let store = StudioStore(client: client(purchase: { throw error }), access: access)
        await store.refresh()
        await store.purchase()
        #expect(!access.isPurchased && !store.isPurchased && !store.isBusy && !store.pending)
        switch error {
        case .unverified:
            #expect(store.notice == .verificationFailed && !access.canOffer)
        case .unavailable, .priceChanged:
            #expect(store.notice == .unavailable && store.price == nil && !access.canOffer)
        case .purchaseInProgress:
            #expect(store.notice == .purchaseFailed)
        }
    }

    @Test func cancellationIsSilentAndDoesNotPreventRetry() async {
        let access = StudioAccess()
        let store = StudioStore(client: client(), access: access)
        await store.refresh()
        await store.purchase()
        #expect(store.notice == nil && !store.isBusy && !store.pending)
        #expect(!access.isPurchased && access.canOffer)
    }

    @Test func pendingSurvivesRefreshAndUpdatesFinishOnceAfterApplyingEachChange() async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        defer { updates.continuation.finish() }
        let purchases = LockIsolated(0)
        let finishes = LockIsolated<[Bool]>([])
        let store = StudioStore(client: client(purchase: {
            purchases.withValue { $0 += 1 }
            return .pending
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        await store.purchase()
        await store.refresh()
        await store.purchase()
        #expect(store.pending && !access.isPurchased && !access.canOffer && purchases.value == 1)
        let active = StudioTransaction(id: 7, isActive: true) {
            finishes.withValue { $0.append(access.isPurchased) }
        }
        updates.continuation.yield(.verified(active))
        updates.continuation.yield(.verified(active))
        try await waitUntil { !finishes.value.isEmpty }
        #expect(!store.pending && store.isPurchased && !access.canOffer)
        await store.purchase()
        #expect(purchases.value == 1)
        updates.continuation.yield(.verified(StudioTransaction(id: 7, isActive: false) {
            finishes.withValue { $0.append(access.isPurchased) }
        }))
        try await waitUntil { finishes.value.last == false }
        #expect(finishes.value == [true, false])
        #expect(!store.isPurchased && !access.isPurchased && access.canOffer)
    }

    @Test func closingTheSheetDoesNotCancelOrDuplicateAnApprovedPurchase() async throws {
        let access = StudioAccess()
        let count = LockIsolated(0)
        let approval = AsyncStream<Void>.makeStream()
        defer { approval.continuation.finish() }
        let finished = LockIsolated(false)
        let store = StudioStore(client: client(purchase: {
            count.withValue { $0 += 1 }
            var iterator = approval.stream.makeAsyncIterator()
            guard await iterator.next() != nil else { return .cancelled }
            return .verified(StudioTransaction(id: 12, isActive: true) {
                finished.withValue { $0 = access.isPurchased }
            })
        }, restore: { Issue.record("Concurrent restore") }), access: access)
        await store.refresh()
        let sheet = Task { await store.purchase() }
        try await waitUntil { count.value == 1 }
        sheet.cancel()
        #expect(store.isBusy && store.isCheckingOut && !access.canOffer)
        await store.purchase()
        await store.restore()
        await store.refresh()
        approval.continuation.yield(())
        await sheet.value
        #expect(finished.value && store.isPurchased && !store.isBusy && !store.isCheckingOut)
        #expect(count.value == 1 && !access.canOffer)
    }

    @Test func refundWinsAgainstDelayedPurchaseForTheSameTransaction() async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let result = AsyncStream<Void>.makeStream()
        defer {
            updates.continuation.finish()
            result.continuation.finish()
        }
        let refunded = LockIsolated(false)
        let store = StudioStore(client: client(purchase: {
            var iterator = result.stream.makeAsyncIterator()
            _ = await iterator.next()
            return .verified(StudioTransaction(id: 15, isActive: true) {
                Issue.record("Stale purchase was applied")
            })
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        let purchase = Task { await store.purchase() }
        try await waitUntil { store.isBusy }
        updates.continuation.yield(.verified(StudioTransaction(id: 15, isActive: false) {
            refunded.withValue { $0 = true }
        }))
        try await waitUntil { refunded.value }
        result.continuation.yield(())
        await purchase.value
        #expect(!store.isPurchased && !access.isPurchased)
    }

    @Test(arguments: [false, true])
    func lateEntitlementReadCannotUndoAPurchaseOrRefund(activated: Bool) async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let read = AsyncStream<Bool>.makeStream()
        defer {
            updates.continuation.finish()
            read.continuation.finish()
        }
        let completed = LockIsolated(false)
        let reads = LockIsolated(0)
        let store = StudioStore(client: client(entitlement: {
            let initial = reads.withValue { count in
                count += 1
                return count == 1
            }
            guard initial else { return false }
            var iterator = read.stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { reads.value == 1 }
        updates.continuation.yield(.verified(StudioTransaction(id: 21, isActive: activated) {
            completed.withValue { $0 = true }
        }))
        try await waitUntil { completed.value }
        read.continuation.yield(!activated)
        try await waitUntil { !store.isBusy }
        #expect(store.isPurchased == activated && access.isPurchased == activated)
        #expect(access.canOffer == !activated)
    }

    @Test func delayedRefundOfAnOlderTransactionKeepsTheNewPurchase() async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        defer { updates.continuation.finish() }
        let owns = LockIsolated(false)
        let checks = LockIsolated(0)
        let finished = LockIsolated<[Bool]>([])
        let store = StudioStore(client: client(entitlement: {
            checks.withValue { $0 += 1 }
            return owns.value
        }, purchase: {
            owns.withValue { $0 = true }
            return .verified(StudioTransaction(id: 102, isActive: true) {
                finished.withValue { $0.append(access.isPurchased) }
            })
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        await store.purchase()
        updates.continuation.yield(.verified(StudioTransaction(id: 101, isActive: false) {
            finished.withValue { $0.append(access.isPurchased) }
        }))
        try await waitUntil { finished.value.count == 2 }
        #expect(checks.value == 2 && finished.value == [true, true])
        #expect(store.isPurchased && access.isPurchased && !store.canPurchase)
        owns.withValue { $0 = false }
        updates.continuation.yield(.verified(StudioTransaction(id: 102, isActive: false) {
            finished.withValue { $0.append(access.isPurchased) }
        }))
        try await waitUntil { finished.value.count == 3 }
        #expect(!store.isPurchased && !access.isPurchased && store.canPurchase)
        #expect(finished.value == [true, true, false])
    }

    @Test func purchaseArrivingDuringARefundRecheckSupersedesItsStaleResult() async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let stale = AsyncStream<Bool>.makeStream()
        defer {
            updates.continuation.finish()
            stale.continuation.finish()
        }
        let checks = LockIsolated(0)
        let finished = LockIsolated(false)
        let store = StudioStore(client: client(entitlement: {
            let first = checks.withValue { count in
                count += 1
                return count == 1
            }
            guard !first else { return false }
            var iterator = stale.stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }, purchase: {
            .verified(StudioTransaction(id: 202, isActive: true, finish: {}))
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        updates.continuation.yield(.verified(StudioTransaction(id: 201, isActive: false) {
            finished.withValue { $0 = true }
        }))
        try await waitUntil { checks.value == 2 }
        await store.purchase()
        stale.continuation.yield(false)
        try await waitUntil { finished.value }
        #expect(store.isPurchased && access.isPurchased && !store.canPurchase)
    }

    @Test func explicitRestoreClearsUnconfirmedPendingAndLaterApprovalStillApplies() async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        defer { updates.continuation.finish() }
        let purchases = LockIsolated(0)
        let approved = LockIsolated(false)
        let store = StudioStore(client: client(purchase: {
            purchases.withValue { $0 += 1 }
            return .pending
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        await store.purchase()
        await store.refresh()
        #expect(store.pending && !store.canPurchase)
        await store.restore()
        #expect(!store.pending && store.canPurchase && access.canOffer && store.notice == .notFound)
        await store.purchase()
        #expect(purchases.value == 2 && store.pending)
        updates.continuation.yield(.verified(StudioTransaction(id: 301, isActive: true) {
            approved.withValue { $0 = access.isPurchased }
        }))
        try await waitUntil { approved.value }
        #expect(store.isPurchased && store.notice == nil && !store.pending && !store.canPurchase)
    }

    @Test func restoreReadsOwnershipAfterSyncEvenWithoutAPrice() async {
        let access = StudioAccess()
        let count = LockIsolated(0)
        let store = StudioStore(client: client(entitlement: {
            count.value == 2
        }, restore: {
            count.withValue { $0 += 1 }
        }), access: access)
        await store.restore()
        #expect(store.notice == .notFound && !access.isPurchased)
        await store.restore()
        #expect(store.notice == .restored && access.isPurchased && !access.canOffer)
        #expect(store.price == nil && count.value == 2)
    }

    @Test func oldReadCannotUndoRestoredEntitlement() async throws {
        let access = StudioAccess()
        let reads = LockIsolated(0)
        let stale = AsyncStream<Bool>.makeStream()
        defer { stale.continuation.finish() }
        let store = StudioStore(client: client(entitlement: {
            let isFirstRead = reads.withValue { count in
                count += 1
                return count == 1
            }
            guard isFirstRead else { return true }
            var iterator = stale.stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }), access: access)
        let older = Task { await store.refresh() }
        try await waitUntil { reads.value == 1 }
        #expect(store.isBusy && !store.isCheckingOut)
        await store.restore()
        stale.continuation.yield(false)
        await older.value
        #expect(store.isPurchased && access.isPurchased && !store.canPurchase)
        #expect(store.notice == .restored && !store.isBusy)
    }

    @Test func restoreDoesNotWaitForAPriceAndRejectsItsLateResponse() async throws {
        let access = StudioAccess()
        let reads = LockIsolated(0)
        let price = AsyncStream<String>.makeStream()
        let sync = AsyncStream<Void>.makeStream()
        defer {
            price.continuation.finish()
            sync.continuation.finish()
        }
        let store = StudioStore(client: client(loadPrice: {
            reads.withValue { $0 += 1 }
            var iterator = price.stream.makeAsyncIterator()
            return await iterator.next() ?? ""
        }, restore: {
            var iterator = sync.stream.makeAsyncIterator()
            _ = await iterator.next()
        }), access: access)
        let older = Task { await store.refresh() }
        try await waitUntil { reads.value == 1 }
        #expect(store.isBusy && !store.isCheckingOut)
        let restoring = Task { await store.restore() }
        try await waitUntil { store.isCheckingOut }
        sync.continuation.yield(())
        await restoring.value
        #expect(!store.isBusy && !store.isCheckingOut && store.notice == .notFound)
        price.continuation.yield("₩9,900")
        await older.value
        #expect(store.price == nil && store.notice == .notFound)
        #expect(!store.canPurchase && !access.canOffer)
    }

    @Test func failedRestoreDoesNotDiscardEarlierVerifiedRights() async {
        let access = StudioAccess()
        let store = StudioStore(client: client(entitlement: { true }, restore: {
            throw CocoaError(.fileReadUnknown)
        }), access: access)
        await store.refresh()
        await store.restore()
        #expect(store.isPurchased && access.isPurchased && !store.isBusy)
        #expect(store.notice == .restoreFailed)
    }
}

extension StudioStoreTests {
    @Test func onlyStudioUpdatesReachTheStoreAndUnverifiedOnesHaveNoTransaction() {
        let transaction = StudioTransaction(id: 801, isActive: true) {
            Issue.record("Filtering must not finish transactions")
        }
        #expect(StudioClient.update(productID: "other", verified: transaction) == nil)
        #expect(StudioClient.update(productID: "other", verified: nil) == nil)
        guard case .unverified? = StudioClient.update(productID: StudioClient.productID, verified: nil),
              case let .verified(received)? = StudioClient.update(productID: StudioClient.productID, verified: transaction)
        else { Issue.record("Unexpected update type"); return }
        #expect(received.id == transaction.id && received.isActive)
    }

    @Test func unverifiedApprovalStopsPendingAndDoesNotBlockLaterVerifiedApproval() async throws {
        let access = StudioAccess()
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let slow = AsyncStream<Bool>.makeStream()
        defer {
            updates.continuation.finish()
            slow.continuation.finish()
        }
        let checks = LockIsolated(0)
        let attempts = LockIsolated(0)
        let finishes = LockIsolated(0)
        let store = StudioStore(client: client(entitlement: {
            let read = checks.withValue { $0 += 1; return $0 }
            if read == 1 { return false }
            var iterator = slow.stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }, purchase: {
            attempts.withValue { $0 += 1 }
            return .pending
        }, restore: {
            Issue.record("A verification error must not request account sync")
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { store.canPurchase }
        await store.purchase()
        try #require(store.pending)
        updates.continuation.yield(.unverified)
        try await waitUntil { checks.value == 2 }
        #expect(store.notice == .verificationFailed && !store.pending)
        #expect(!store.canPurchase && !access.canOffer && !access.isPurchased)
        await store.purchase()
        #expect(attempts.value == 1)
        updates.continuation.yield(.unverified)
        let approval = StudioTransaction(id: 802, isActive: true) {
            #expect(access.isPurchased)
            finishes.withValue { $0 += 1 }
        }
        updates.continuation.yield(.verified(approval))
        updates.continuation.yield(.verified(approval))
        try await waitUntil { finishes.value == 1 }
        #expect(checks.value == 2 && store.notice == nil && !store.pending && store.isPurchased)
        #expect(access.isPurchased && !access.canOffer)
    }

    @Test(arguments: [false, true])
    func onlyAnIndependentEntitlementCanRecoverAnUnverifiedPurchase(direct: Bool) async throws {
        let updates = AsyncStream<StudioUpdate>.makeStream()
        defer { updates.continuation.finish() }
        let access = StudioAccess()
        let reads = LockIsolated(0)
        let prices = LockIsolated(0)
        let store = StudioStore(client: client(loadPrice: {
            prices.withValue { $0 += 1 }
            return "₩1,000"
        }, entitlement: {
            reads.withValue { $0 += 1; return $0 > 1 }
        }, purchase: {
            throw StudioClientError.unverified
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { access.canOffer }
        if direct { await store.purchase() }
        else { updates.continuation.yield(.unverified) }
        try await waitUntil { access.isPurchased }
        #expect(reads.value == 2 && prices.value == 1)
        #expect(store.isPurchased && !store.canPurchase && !access.canOffer && store.notice == nil)
    }

    @Test func repeatingAPreviouslyAppliedVerifiedUpdateClearsTheWarningWithoutFinishingAgain() async throws {
        let updates = AsyncStream<StudioUpdate>.makeStream()
        defer { updates.continuation.finish() }
        let access = StudioAccess()
        let finishes = LockIsolated(0)
        let store = StudioStore(client: client(updates: { updates.stream }), access: access)
        let purchase = StudioTransaction(id: 805, isActive: true) { finishes.withValue { $0 += 1 } }
        store.start()
        try await waitUntil { !store.isBusy }
        updates.continuation.yield(.verified(purchase))
        try await waitUntil { finishes.value == 1 }
        updates.continuation.yield(.unverified)
        try await waitUntil { store.notice == .verificationFailed }
        #expect(access.isPurchased && !access.canOffer)
        updates.continuation.yield(.verified(purchase))
        try await waitUntil { store.notice == nil }
        #expect(finishes.value == 1 && access.isPurchased && !store.canPurchase)
    }

    @Test(arguments: [true, false])
    func failedRecheckKeepsEarlierRightsAndBlocksNewOffersUntilRefresh(owned: Bool) async throws {
        let updates = AsyncStream<StudioUpdate>.makeStream()
        defer { updates.continuation.finish() }
        let access = StudioAccess()
        let checks = LockIsolated(0)
        let store = StudioStore(client: client(entitlement: {
            let read = checks.withValue { $0 += 1; return $0 }
            if read == 2 {
                if owned { return false }
                throw StudioClientError.unverified
            }
            return owned
        }, purchase: {
            Issue.record("Purchasing without a verified ownership check")
            return .cancelled
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        updates.continuation.yield(.unverified)
        try await waitUntil { checks.value == 2 && store.notice == .verificationFailed }
        await store.purchase()
        #expect(!access.canOffer && !store.canPurchase && !store.pending)
        #expect(access.isPurchased == owned && store.isPurchased == owned)
        await store.refresh()
        #expect(store.notice == nil && store.canPurchase == !owned && access.canOffer == !owned)
    }

    @Test(arguments: [true, false])
    func delayedStartupOrRestoreReadCannotResolveANewerVerificationFailure(restoring: Bool) async throws {
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let delayed = AsyncStream<Bool>.makeStream()
        defer {
            updates.continuation.finish()
            delayed.continuation.finish()
        }
        let access = StudioAccess()
        let checks = LockIsolated(0)
        let staleRead = restoring ? 2 : 1
        let store = StudioStore(client: client(entitlement: {
            let read = checks.withValue { $0 += 1; return $0 }
            guard read == staleRead else { return false }
            var iterator = delayed.stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }, updates: { updates.stream }), access: access)
        store.start()
        if restoring { try await waitUntil { store.canPurchase } }
        let restore = Task { if restoring { await store.restore() } }
        try await waitUntil { checks.value == staleRead }
        updates.continuation.yield(.unverified)
        try await waitUntil { checks.value == staleRead + 1 }
        delayed.continuation.yield(true)
        await restore.value
        try await waitUntil { !store.isBusy }
        #expect(!access.isPurchased && !access.canOffer && !store.isPurchased)
        #expect(store.notice == .verificationFailed && !store.pending)
    }

    @Test(arguments: [true, false])
    func delayedCheckoutCanOnlyRecoverWithAVerifiedResult(approved: Bool) async throws {
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let delayed = AsyncStream<Void>.makeStream()
        defer {
            updates.continuation.finish()
            delayed.continuation.finish()
        }
        let access = StudioAccess()
        let finished = LockIsolated(false)
        let store = StudioStore(client: client(purchase: {
            var iterator = delayed.stream.makeAsyncIterator()
            _ = await iterator.next()
            guard approved else { return .pending }
            return .verified(StudioTransaction(id: 803, isActive: true) {
                finished.setValue(access.isPurchased)
            })
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { access.canOffer }
        let checkout = Task { await store.purchase() }
        try await waitUntil { store.isCheckingOut }
        updates.continuation.yield(.unverified)
        try await waitUntil { store.notice == .verificationFailed }
        delayed.continuation.yield(())
        await checkout.value
        #expect(!store.pending && !store.isCheckingOut && !access.canOffer)
        #expect(store.isPurchased == approved && access.isPurchased == approved && finished.value == approved)
        #expect(store.notice == (approved ? nil : .verificationFailed))
    }

    @Test(arguments: [true, false])
    func newerRestoreOrRefundDiscardsDelayedPositiveRecheck(refunding: Bool) async throws {
        let updates = AsyncStream<StudioUpdate>.makeStream()
        let delayed = AsyncStream<Bool>.makeStream()
        defer {
            updates.continuation.finish()
            delayed.continuation.finish()
        }
        let access = StudioAccess()
        let checks = LockIsolated(0)
        let returned = LockIsolated(false)
        let finished = LockIsolated(false)
        // 취소 신호를 무시하고 응답하는 상점 조회를 재현한다.
        let response = Task {
            var iterator = delayed.stream.makeAsyncIterator()
            return await iterator.next() ?? false
        }
        let store = StudioStore(client: client(entitlement: {
            let read = checks.withValue { $0 += 1; return $0 }
            if read == 1 { return refunding }
            guard read == 2 else { return false }
            let answer = await response.value
            returned.setValue(true)
            return answer
        }, updates: { updates.stream }), access: access)
        store.start()
        try await waitUntil { !store.isBusy }
        updates.continuation.yield(.unverified)
        try await waitUntil { checks.value == 2 }
        if refunding {
            updates.continuation.yield(.verified(StudioTransaction(id: 804, isActive: false) {
                finished.setValue(true)
            }))
            try await waitUntil { finished.value }
        } else {
            await store.restore()
        }
        delayed.continuation.yield(true)
        try await waitUntil { returned.value }
        await Task.yield()
        #expect(checks.value == 3 && !access.isPurchased && !store.isPurchased)
        #expect(access.canOffer && store.canPurchase && store.notice == (refunding ? nil : .notFound))
    }

    @Test(arguments: [true, false])
    func launchOwnershipIsResolvedBeforePriceAndCanFailWithoutAnOffer(verified: Bool) async throws {
        let access = StudioAccess()
        let now = Date()
        let quota = ExportQuotaClient.tracking(
            ExportQuotaLedger(exportedAt: [now, now]), isStudio: { access.isPurchased }
        )
        let blockPrice = AsyncStream<String>.makeStream()
        defer { blockPrice.continuation.finish() }
        let blockOwnership = AsyncStream<Bool>.makeStream()
        defer { blockOwnership.continuation.finish() }
        let store = StudioStore(client: client(loadPrice: {
            var iterator = blockPrice.stream.makeAsyncIterator()
            return await iterator.next() ?? ""
        }, entitlement: {
            var iterator = blockOwnership.stream.makeAsyncIterator()
            guard await iterator.next() == true else { throw StudioClientError.unverified }
            return true
        }), access: access)
        store.start()
        #expect(store.checkingFirstEntitlement && quota.checkExport() == .blocked(.dailyLimit))
        blockOwnership.continuation.yield(verified)
        try await waitUntil { !store.checkingFirstEntitlement }
        #expect(store.isBusy && store.price == nil)
        #expect(access.isPurchased == verified && !access.canOffer)
        #expect(quota.checkExport() == (verified ? .allowed : .blocked(.dailyLimit)))
        blockPrice.continuation.yield("₩7,700")
        try await waitUntil { !store.isBusy }
        #expect(!store.canPurchase && !access.canOffer)
        #expect(store.notice == (verified ? nil : .verificationFailed))
    }
}
