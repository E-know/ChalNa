import Foundation
import Observation

@MainActor
@Observable
public final class StudioStore {
    public static let shared = StudioStore(client: .live, access: .shared)

    public enum Notice: Equatable, Sendable {
        case unavailable, notFound, verificationFailed, purchaseFailed, restoreFailed, restored
    }

    /// 최초 소유 여부 확인은 가격 표시가 준비되기 전에 끝날 수 있다.
    public private(set) var checkingFirstEntitlement = false
    public private(set) var isPurchased: Bool
    public private(set) var price: String?
    public private(set) var pending = false
    public private(set) var isBusy = false
    public private(set) var isCheckingOut = false
    public private(set) var notice: Notice?
    public var canPurchase: Bool {
        entitlementKnown && !isPurchased && !isBusy && price != nil && !pending
    }

    private let client: StudioClient
    private let access: StudioAccess
    private var entitlementKnown = false
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var verificationTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UInt64 = 0
    @ObservationIgnored private var transactionRevision: UInt64 = 0
    @ObservationIgnored private var entitlementRevision: UInt64 = 0
    @ObservationIgnored private var applied: [UInt64: Bool] = [:]

    public init(client: StudioClient, access: StudioAccess) {
        self.client = client
        self.access = access
        self.isPurchased = access.isPurchased
    }

    deinit {
        listener?.cancel()
        verificationTask?.cancel()
    }

    public func start() {
        guard listener == nil else { return }
        checkingFirstEntitlement = !entitlementKnown
        let stream = client.updates()
        listener = Task { [weak self] in
            for await update in stream {
                guard !Task.isCancelled, let self else { return }
                switch update {
                case let .verified(transaction):
                    await self.apply(transaction)
                case .unverified:
                    self.recheckUnverifiedPurchase()
                }
            }
        }
        _ = beginRefresh()
    }

    public func refresh() async {
        await beginRefresh()?.value
    }

    // 설정 화면의 수명과 무관하게 앱이 시작한 조회와 결제를 마친다.
    private func beginRefresh() -> Task<Void, Never>? {
        guard !isCheckingOut else { return nil }
        let id = beginRequest()
        let revision = transactionRevision
        let ownership = entitlementRevision
        return Task {
            async let loadedPrice = try? client.loadPrice()
            do {
                let purchased = try await client.entitlement()
                guard requestID == id else { return }
                if transactionRevision == revision, entitlementRevision == ownership {
                    setEntitlement(purchased)
                }
            } catch {
                guard requestID == id else { return }
                if transactionRevision == revision, entitlementRevision == ownership {
                    markVerificationFailed()
                }
            }
            let value = await loadedPrice
            guard requestID == id else { return }
            price = value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? value : nil
            if !isPurchased, !pending, price == nil, notice == nil {
                notice = .unavailable
            }
            endRequest()
        }
    }

    public func purchase() async {
        guard canPurchase else { return }
        isCheckingOut = true
        _ = beginRequest()
        let revision = transactionRevision
        let ownership = entitlementRevision
        await Task {
            defer { endRequest() }
            do {
                switch try await client.purchase() {
                case .cancelled:
                    break
                case .pending:
                    if transactionRevision == revision, entitlementRevision == ownership { pending = true }
                case let .verified(transaction):
                    await apply(transaction)
                }
            } catch is CancellationError {
                return
            } catch {
                guard transactionRevision == revision, entitlementRevision == ownership else { return }
                switch error as? StudioClientError {
                case .unverified:
                    recheckUnverifiedPurchase()
                case .priceChanged, .unavailable:
                    price = nil
                    notice = .unavailable
                default:
                    notice = .purchaseFailed
                }
            }
        }.value
    }

    public func restore() async {
        guard !isCheckingOut else { return }
        // 복원은 상품 조회와 독립적이다. 중단된 조회 이전의 가격으로 구입하지 않는다.
        if isBusy { price = nil }
        isCheckingOut = true
        _ = beginRequest()
        let revision = transactionRevision
        let beforeSync = entitlementRevision
        await Task {
            defer { endRequest() }
            do {
                try await client.restore()
            } catch is CancellationError {
                return
            } catch {
                if transactionRevision == revision, entitlementRevision == beforeSync {
                    if (error as? StudioClientError) == .unverified { markVerificationFailed() }
                    else { notice = .restoreFailed }
                }
                return
            }
            let afterSync = entitlementRevision
            do {
                let purchased = try await client.entitlement()
                if transactionRevision == revision, entitlementRevision == afterSync {
                    // 사용자가 직접 동기화한 결과가 미보유라면 다시 구입할 수 있게 한다.
                    pending = false
                    setEntitlement(purchased)
                }
                if !pending, entitlementKnown { notice = isPurchased ? .restored : .notFound }
            } catch {
                if transactionRevision == revision, entitlementRevision == afterSync {
                    markVerificationFailed()
                }
            }
        }.value
    }

    private func beginRequest() -> UInt64 {
        cancelVerification()
        requestID &+= 1
        isBusy = true
        notice = nil
        publishAccess()
        return requestID
    }

    private func endRequest() {
        checkingFirstEntitlement = false
        isCheckingOut = false
        isBusy = false
        publishAccess()
    }

    private func setEntitlement(_ purchased: Bool) {
        cancelVerification()
        entitlementRevision &+= 1
        isPurchased = purchased
        entitlementKnown = true
        // 승인 대기 거래는 currentEntitlements에 아직 나타나지 않는다.
        if purchased { pending = false }
        publishAccess()
        checkingFirstEntitlement = false
    }

    private func markVerificationFailed() {
        cancelVerification()
        entitlementRevision &+= 1
        pending = false
        entitlementKnown = false
        notice = .verificationFailed
        publishAccess()
        checkingFirstEntitlement = false
    }

    private func cancelVerification() {
        verificationTask?.cancel()
        verificationTask = nil
    }

    private func recheckUnverifiedPurchase() {
        guard verificationTask == nil else { return }
        markVerificationFailed()
        // 갱신 수신은 계속한다. 검증된 구매·환불이나 명시적 복원이 도착하면 이 조회를 폐기한다.
        verificationTask = Task { [weak self, client] in
            let purchased = try? await client.entitlement()
            guard !Task.isCancelled, let self else { return }
            self.verificationTask = nil
            // 미검증 직후의 빈 결과만으로 이미 보유한 권한을 잃거나 새 결제를 제안하지 않는다.
            guard purchased == true else { return }
            self.notice = nil
            self.setEntitlement(true)
        }
    }

    private func publishAccess() {
        access.update(isPurchased: isPurchased, canOffer: canPurchase)
    }

    private func apply(_ transaction: StudioTransaction) async {
        // 같은 ID의 철회는 반영하되 늦은 구입 응답이 철회를 되돌리면 안 된다.
        if let active = applied[transaction.id], !active || transaction.isActive {
            // 같은 권한을 다시 확인했으면 경고만 지운다. 이미 끝낸 거래를 재처리하지 않는다.
            if active, isPurchased, !entitlementKnown {
                notice = nil
                setEntitlement(true)
            }
            return
        }
        cancelVerification()
        applied[transaction.id] = transaction.isActive
        transactionRevision &+= 1
        notice = nil
        if transaction.isActive {
            setEntitlement(true)
        } else {
            // 한 거래의 환불 뒤에도 새로 구입한 다른 거래가 유효할 수 있다.
            // 확인하는 동안 도착한 구입·복원·갱신은 늦게 끝난 조회보다 우선한다.
            let revision = entitlementRevision
            do {
                let purchased = try await client.entitlement()
                if entitlementRevision == revision { setEntitlement(purchased) }
            } catch {
                if entitlementRevision == revision {
                    if !applied.values.contains(true) { isPurchased = false }
                    markVerificationFailed()
                }
            }
        }
        await transaction.finish()
    }
}
