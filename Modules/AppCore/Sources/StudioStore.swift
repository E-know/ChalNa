import Foundation
import Observation

@MainActor
@Observable
public final class StudioStore {
    public static let shared = StudioStore(client: .live, access: .shared)

    public enum Notice: Equatable, Sendable {
        case unavailable, notFound, verificationFailed, purchaseFailed, restoreFailed, restored
    }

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
    @ObservationIgnored private var requestID: UInt64 = 0
    @ObservationIgnored private var transactionRevision: UInt64 = 0
    @ObservationIgnored private var entitlementRevision: UInt64 = 0
    @ObservationIgnored private var applied: [UInt64: Bool] = [:]

    public init(client: StudioClient, access: StudioAccess) {
        self.client = client
        self.access = access
        self.isPurchased = access.isPurchased
    }

    deinit { listener?.cancel() }

    public func start() {
        guard listener == nil else { return }
        let stream = client.updates()
        listener = Task { [weak self] in
            for await transaction in stream {
                guard !Task.isCancelled, let self else { return }
                await self.apply(transaction)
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
        return Task {
            async let loadedPrice = try? client.loadPrice()
            do {
                let purchased = try await client.entitlement()
                guard requestID == id else { return }
                if transactionRevision == revision {
                    setEntitlement(purchased)
                }
            } catch {
                guard requestID == id else { return }
                if transactionRevision == revision {
                    entitlementKnown = false
                    notice = .verificationFailed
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
        await Task {
            defer { endRequest() }
            do {
                switch try await client.purchase() {
                case .cancelled:
                    break
                case .pending:
                    if transactionRevision == revision { pending = true }
                case let .verified(transaction):
                    await apply(transaction)
                }
            } catch is CancellationError {
                return
            } catch {
                guard transactionRevision == revision else { return }
                switch error as? StudioClientError {
                case .unverified:
                    entitlementKnown = false
                    notice = .verificationFailed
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
        await Task {
            defer { endRequest() }
            do {
                try await client.restore()
            } catch is CancellationError {
                return
            } catch {
                if transactionRevision == revision {
                    notice = (error as? StudioClientError) == .unverified ? .verificationFailed : .restoreFailed
                }
                return
            }
            do {
                let purchased = try await client.entitlement()
                if transactionRevision == revision {
                    // 사용자가 직접 동기화한 결과가 미보유라면 다시 구입할 수 있게 한다.
                    pending = false
                    setEntitlement(purchased)
                }
                if !pending { notice = isPurchased ? .restored : .notFound }
            } catch {
                if transactionRevision == revision {
                    entitlementKnown = false
                    notice = .verificationFailed
                }
            }
        }.value
    }

    private func beginRequest() -> UInt64 {
        requestID &+= 1
        isBusy = true
        notice = nil
        publishAccess()
        return requestID
    }

    private func endRequest() {
        isCheckingOut = false
        isBusy = false
        publishAccess()
    }

    private func setEntitlement(_ purchased: Bool) {
        entitlementRevision &+= 1
        isPurchased = purchased
        entitlementKnown = true
        // 승인 대기 거래는 currentEntitlements에 아직 나타나지 않는다.
        if purchased { pending = false }
        publishAccess()
    }

    private func publishAccess() {
        access.update(isPurchased: isPurchased, canOffer: canPurchase)
    }

    private func apply(_ transaction: StudioTransaction) async {
        // 같은 ID의 철회는 반영하되 늦은 구입 응답이 철회를 되돌리면 안 된다.
        if let active = applied[transaction.id], !active || transaction.isActive { return }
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
                    entitlementKnown = false
                    notice = .verificationFailed
                    publishAccess()
                }
            }
        }
        await transaction.finish()
    }
}
