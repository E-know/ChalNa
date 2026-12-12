import ComposableArchitecture

/// 구매 증명은 StoreKit에만 둔다. 한도 확인에 필요한 두 값은 한 번에 바꾼다.
public final class StudioAccess: Sendable {
    public static let shared = StudioAccess()

    private struct Snapshot {
        var isPurchased = false
        var canOffer = false
    }

    private let current = LockIsolated(Snapshot())
    public init() {}
    public var isPurchased: Bool { current.value.isPurchased }
    public var canOffer: Bool { current.value.canOffer }

    public func update(isPurchased: Bool, canOffer: Bool) {
        current.setValue(Snapshot(isPurchased: isPurchased, canOffer: !isPurchased && canOffer))
    }
}
