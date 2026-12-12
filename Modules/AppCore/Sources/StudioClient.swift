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

/// 검증에 실패한 이벤트에는 상품 정보나 완료 핸들러를 전달하지 않는다.
public enum StudioUpdate: Sendable {
    case verified(StudioTransaction)
    case unverified
}

public struct StudioClient: Sendable {
    public static let productID = "ios.inho.ChalNa.studio.lifetime"

    public var loadPrice: @Sendable () async throws -> String
    public var entitlement: @Sendable () async throws -> Bool
    public var purchase: @Sendable () async throws -> StudioPurchase
    public var restore: @Sendable () async throws -> Void
    public var updates: @Sendable () -> AsyncStream<StudioUpdate>

    public init(
        loadPrice: @escaping @Sendable () async throws -> String,
        entitlement: @escaping @Sendable () async throws -> Bool,
        purchase: @escaping @Sendable () async throws -> StudioPurchase,
        restore: @escaping @Sendable () async throws -> Void,
        updates: @escaping @Sendable () -> AsyncStream<StudioUpdate>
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
                var failed = false
                for await result in StoreKit.Transaction.currentEntitlements {
                    try Task.checkCancellation()
                    guard let event = update(for: result) else { continue }
                    switch event {
                    case let .verified(transaction):
                        if transaction.isActive { return true }
                    case .unverified:
                        failed = true
                    }
                }
                try Task.checkCancellation()
                if failed { throw StudioClientError.unverified }
                return false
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
                            guard let event = update(for: result) else { continue }
                            if case .terminated = continuation.yield(event) { break }
                        }
                    }
                    continuation.onTermination = { _ in observer.cancel() }
                }
            }
        )
    }

    private static func update(for result: VerificationResult<StoreKit.Transaction>) -> StudioUpdate? {
        switch result {
        case let .verified(transaction):
            return update(productID: transaction.productID, verified: try? verify(result))
        case let .unverified(transaction, _):
            // 서명이 확인되지 않은 필드는 무관한 상품을 거르는 데만 쓴다.
            return update(productID: transaction.productID, verified: nil)
        }
    }

    static func update(productID: String, verified: StudioTransaction?) -> StudioUpdate? {
        guard productID == Self.productID else { return nil }
        if let verified { return .verified(verified) }
        return .unverified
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
