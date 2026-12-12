import Foundation
import StoreKit

public enum StudioClientError: Error, Equatable, Sendable {
    case unavailable
    case priceChanged
    case unverified
    case purchaseInProgress
}

public struct StudioTransaction: Sendable {
    public let id: UInt64
    public let isActive: Bool
    public let finish: @Sendable () async -> Void

    public init(id: UInt64, isActive: Bool, finish: @escaping @Sendable () async -> Void) {
        self.id = id
        self.isActive = isActive
        self.finish = finish
    }
}

public enum StudioPurchase: Sendable {
    case cancelled
    case pending
    case verified(StudioTransaction)
}

public struct StudioClient: Sendable {
    public static let productID = "ios.inho.ChalNa.studio.lifetime"

    public var loadPrice: @Sendable () async throws -> String
    public var entitlement: @Sendable () async throws -> Bool
    public var purchase: @Sendable () async throws -> StudioPurchase
    public var restore: @Sendable () async throws -> Void
    public var updates: @Sendable () -> AsyncStream<StudioTransaction>

    public init(
        loadPrice: @escaping @Sendable () async throws -> String,
        entitlement: @escaping @Sendable () async throws -> Bool,
        purchase: @escaping @Sendable () async throws -> StudioPurchase,
        restore: @escaping @Sendable () async throws -> Void,
        updates: @escaping @Sendable () -> AsyncStream<StudioTransaction>
    ) {
        self.loadPrice = loadPrice
        self.entitlement = entitlement
        self.purchase = purchase
        self.restore = restore
        self.updates = updates
    }

    /// 화면에 표시한 상품은 같은 클라이언트에서만 구입할 수 있다. 권한 조회에는 상품 조회가 필요 없다.
    public static var live: Self {
        let offer = StudioOffer()
        return Self(
            loadPrice: { try await offer.loadPrice() },
            entitlement: {
                var active = false
                for await result in StoreKit.Transaction.currentEntitlements {
                    try Task.checkCancellation()
                    // 다른 정상 상품은 이 권한과 무관하다. 서명 검증 실패를 미보유로 바꾸지 않는다.
                    if case let .verified(other) = result, other.productID != productID { continue }
                    let transaction = try verify(result)
                    if transaction.isActive { active = true }
                }
                try Task.checkCancellation()
                return active
            },
            purchase: { try await offer.purchase() },
            restore: {
                try Task.checkCancellation()
                do {
                    try await AppStore.sync()
                } catch StoreKitError.userCancelled {
                    throw CancellationError()
                }
            },
            updates: {
                AsyncStream { continuation in
                    let observer = Task {
                        defer { continuation.finish() }
                        for await result in StoreKit.Transaction.updates {
                            guard !Task.isCancelled else { break }
                            guard let transaction = try? verify(result) else { continue }
                            if case .terminated = continuation.yield(transaction) { break }
                        }
                    }
                    continuation.onTermination = { _ in observer.cancel() }
                }
            }
        )
    }

    /// 환불·철회도 검증된 갱신이다. 권한을 반영한 호출자가 그 뒤에 완료 처리한다.
    fileprivate static func verify(_ result: VerificationResult<StoreKit.Transaction>) throws -> StudioTransaction {
        guard case let .verified(transaction) = result,
              transaction.productID == productID, transaction.productType == .nonConsumable,
              transaction.expirationDate == nil, !transaction.isUpgraded else {
            throw StudioClientError.unverified
        }
        return StudioTransaction(id: transaction.id, isActive: transaction.revocationDate == nil) {
            await transaction.finish()
        }
    }
}

private actor StudioOffer {
    private var presentedProduct: Product?
    private var requestID = 0
    private var purchasing = false

    private func loadProduct() async throws -> Product {
        try Task.checkCancellation()
        let products = try await Product.products(for: [StudioClient.productID])
        try Task.checkCancellation()
        guard let product = products.first(where: { $0.id == StudioClient.productID }),
              product.type == .nonConsumable, !product.displayPrice.isEmpty else {
            throw StudioClientError.unavailable
        }
        return product
    }

    func loadPrice() async throws -> String {
        guard !purchasing else { throw StudioClientError.purchaseInProgress }
        requestID &+= 1
        let id = requestID
        presentedProduct = nil
        let product = try await loadProduct()
        guard id == requestID else { throw CancellationError() }
        presentedProduct = product
        return product.displayPrice
    }

    func purchase() async throws -> StudioPurchase {
        guard !purchasing else { throw StudioClientError.purchaseInProgress }
        guard let displayed = presentedProduct else { throw StudioClientError.unavailable }
        purchasing = true
        defer { purchasing = false }

        // 새로 받은 상품은 가격 확인에만 쓴다. 달라졌다면 가격을 다시 보여준 뒤에만 진행한다.
        let latest = try await loadProduct()
        guard latest.price == displayed.price,
              latest.displayPrice == displayed.displayPrice,
              latest.priceFormatStyle.currencyCode == displayed.priceFormatStyle.currencyCode else {
            presentedProduct = nil
            throw StudioClientError.priceChanged
        }

        try Task.checkCancellation()
        do {
            switch try await displayed.purchase(options: [.onStorefrontChange { _ in false }]) {
            case let .success(result):
                let transaction = try StudioClient.verify(result)
                guard transaction.isActive else { throw StudioClientError.unverified }
                return .verified(transaction)
            case .userCancelled:
                return .cancelled
            case .pending:
                return .pending
            @unknown default:
                throw StudioClientError.unavailable
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        }
    }
}
