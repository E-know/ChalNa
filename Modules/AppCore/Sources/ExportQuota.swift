import ComposableArchitecture
import CryptoKit
import Foundation
import Models

public enum ExportQuotaDecision: Equatable, Sendable {
    case allowed
    case blocked(ExportQuotaBlockReason)
}

public enum ExportQuotaBlockReason: String, Equatable, Sendable {
    case dailyLimit = "daily_limit"
    case weeklyLimit = "weekly_limit"

    public var message: String {
        switch self {
        case .dailyLimit:
            return String(localized: "영상은 하루에 2번까지 만들 수 있어요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .weeklyLimit:
            return String(localized: "영상은 일주일에 5번까지 만들 수 있어요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        }
    }
}

public struct ExportQuotaLedger: Equatable, Codable, Sendable {
    public private(set) var exportedAt: [Date]
    public private(set) var unlockExpiresAt: Date?
    // 진행 중인 작업은 현재 프로세스의 한도에만 반영한다. 앱이 종료되면 예약도 사라진다.
    private var pending: [UUID: Date] = [:]
    private enum CodingKeys: String, CodingKey { case exportedAt, unlockExpiresAt }

    public init(exportedAt: [Date] = [], unlockExpiresAt: Date? = nil) {
        self.exportedAt = exportedAt
        self.unlockExpiresAt = unlockExpiresAt
    }

    public func isUnlocked(at now: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        guard let expiry = promotionExpiry(calendar: calendar) else { return false }
        // v1은 자정 직전 초의 시작(23:59:59)을 기록한다. 그 초의 나머지 구간도 포함한다.
        return Self.isPromotionEnd(expiry) ? now < expiry.addingTimeInterval(1) : now <= expiry
    }

    public func checkExport(now: Date, calendar: Calendar = .autoupdatingCurrent) -> ExportQuotaDecision {
        guard !isUnlocked(at: now, calendar: calendar) else { return .allowed }

        let dates = exportedAt + pending.values
        let exportsToday = dates.filter { calendar.isDate($0, inSameDayAs: now) }.count
        guard exportsToday < 2 else { return .blocked(.dailyLimit) }

        let thisWeek = dates.filter { calendar.isDate($0, equalTo: now, toGranularity: .weekOfYear) }
        return thisWeek.count < 5 ? .allowed : .blocked(.weeklyLimit)
    }

    @discardableResult
    public mutating func reserveExport(id: UUID, now: Date, calendar: Calendar = .autoupdatingCurrent) -> ExportQuotaDecision {
        guard pending[id] == nil, !isUnlocked(at: now, calendar: calendar) else { return .allowed }
        let decision = checkExport(now: now, calendar: calendar)
        guard decision == .allowed else { return decision }
        exportedAt.removeAll { !calendar.isDate($0, equalTo: now, toGranularity: .weekOfYear) }
        pending[id] = now
        return .allowed
    }

    /// 자정을 넘겨 완성해도 시작일의 횟수로 기록한다. 처음 받은 종료 신호만 유효하다.
    @discardableResult
    public mutating func finishExport(id: UUID, succeeded: Bool) -> Bool {
        guard let startedAt = pending.removeValue(forKey: id), succeeded else { return false }
        exportedAt.append(startedAt)
        return true
    }

    @discardableResult
    public mutating func redeem(code: String, now: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        redeem(code: code, now: now, calendar: calendar, digest: Self.invitationDigest)
    }

    mutating func redeem(code: String, now: Date, calendar: Calendar, digest: String) -> Bool {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .precomposedStringWithCanonicalMapping
        let received = SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined()
        guard received == digest else { return false }
        let expiry = Self.promotionEnd(timeZone: calendar.timeZone)
        guard now < expiry.addingTimeInterval(1) else { return false }
        unlockExpiresAt = expiry
        return true
    }

    // 기존 기간제 초대의 호환성만 유지한다. 영구 구입 권한은 StoreKit에서 검증한다.
    private static let invitationDigest = "1bb95cc4f667712232582841e88c4c57db5b1d2b501669f389547b65778751b3"

    private static let utcPromotionEnd = Date(timeIntervalSince1970: 1_798_761_599)

    private static func isPromotionEnd(_ date: Date) -> Bool {
        let difference = date.timeIntervalSince(utcPromotionEnd)
        return abs(difference) <= 14 * 3600 && difference.truncatingRemainder(dividingBy: 60) == 0
    }

    private static func promotionEnd(timeZone: TimeZone) -> Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        return gregorian.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59))
            ?? utcPromotionEnd
    }

    private func promotionExpiry(calendar: Calendar) -> Date? {
        guard let expiry = unlockExpiresAt, !Self.isPromotionEnd(expiry) else { return unlockExpiresAt }
        // 예전 앱이 사용자의 달력에서 직접 '2026년'을 만든 경우만 복구한다.
        // 정상 만료일은 시간대를 옮기더라도 다시 계산하지 않는다.
        let calendars: [Calendar.Identifier] = [
            .japanese, .buddhist, .republicOfChina, .hebrew, .islamic, .islamicCivil, .islamicTabular,
            .islamicUmmAlQura, .persian, .indian, .coptic, .ethiopicAmeteAlem, .ethiopicAmeteMihret, .chinese
        ]
        let components = DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59)
        for identifier in calendars {
            var legacy = Calendar(identifier: identifier)
            legacy.timeZone = calendar.timeZone
            if legacy.date(from: components) == expiry { return Self.promotionEnd(timeZone: calendar.timeZone) }
        }
        return expiry
    }

    mutating func repairPromotionExpiry(calendar: Calendar = .autoupdatingCurrent) -> Bool {
        let corrected = promotionExpiry(calendar: calendar)
        guard corrected != unlockExpiresAt else { return false }
        unlockExpiresAt = corrected
        return true
    }
}

@DependencyClient
public struct ExportQuotaClient: Sendable {
    public var isUnlocked: @Sendable () -> Bool = { false }
    public var isPromotionActive: @Sendable () -> Bool = { false }
    public var checkExport: @Sendable () -> ExportQuotaDecision = { .allowed }
    public var reserveExport: @Sendable (_ id: UUID) -> ExportQuotaDecision = { _ in .allowed }
    public var finishExport: @Sendable (_ id: UUID, _ succeeded: Bool) -> Void = { _, _ in }
    public var redeem: @Sendable (_ code: String) -> Bool = { _ in false }
}

extension ExportQuotaClient: DependencyKey {
    public static let liveValue = tracking(
        ExportQuotaUserDefaults.load(),
        isStudio: { StudioAccess.shared.isPurchased },
        save: { ExportQuotaUserDefaults.save($0) }
    )

    public static func tracking(
        _ initial: ExportQuotaLedger = ExportQuotaLedger(),
        isStudio: @escaping @Sendable () -> Bool = { false },
        save: @escaping @Sendable (ExportQuotaLedger) -> Void = { _ in }
    ) -> Self {
        var restored = initial
        if restored.repairPromotionExpiry() { save(restored) }
        let snapshot = restored
        let ledger = LockIsolated(snapshot)
        return Self(
            isUnlocked: { isStudio() || ledger.value.isUnlocked(at: Date()) },
            isPromotionActive: { ledger.value.isUnlocked(at: Date()) },
            checkExport: { isStudio() ? .allowed : ledger.value.checkExport(now: Date()) },
            reserveExport: { id in
                guard !isStudio() else { return .allowed }
                return ledger.withValue { $0.reserveExport(id: id, now: Date()) }
            },
            finishExport: { id, succeeded in
                // 작업 도중 구입하거나 환불해도 실제로 예약한 무료 작업만 정산한다.
                ledger.withValue {
                    if $0.finishExport(id: id, succeeded: succeeded) { save($0) }
                }
            },
            redeem: { code in
                ledger.withValue {
                    guard $0.redeem(code: code, now: Date()) else { return false }
                    save($0)
                    return true
                }
            }
        )
    }

    public static let testValue = ExportQuotaClient()
}

public extension DependencyValues {
    var exportQuotaClient: ExportQuotaClient {
        get { self[ExportQuotaClient.self] }
        set { self[ExportQuotaClient.self] = newValue }
    }
}

private enum ExportQuotaUserDefaults {
    private static let storageKey = "exportQuotaLedger.v1"

    static func load() -> ExportQuotaLedger {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let ledger = try? JSONDecoder().decode(ExportQuotaLedger.self, from: data) else {
            return ExportQuotaLedger()
        }
        return ledger
    }

    static func save(_ ledger: ExportQuotaLedger) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
