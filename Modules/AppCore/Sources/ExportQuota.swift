import ComposableArchitecture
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
        guard let unlockExpiresAt else { return false }
        return now <= unlockExpiresAt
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
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized == Self.redeemCode else { return false }
        unlockExpiresAt = Self.unlockEndDate(calendar: calendar)
        return isUnlocked(at: now, calendar: calendar)
    }

    private static let redeemCode = "tobyisinho"

    private static func unlockEndDate(calendar: Calendar) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = 2026
        components.month = 12
        components.day = 31
        components.hour = 23
        components.minute = 59
        components.second = 59
        return components.date ?? Date(timeIntervalSince1970: 1_798_761_599)
    }
}

@DependencyClient
public struct ExportQuotaClient: Sendable {
    public var isUnlocked: @Sendable () -> Bool = { false }
    public var checkExport: @Sendable () -> ExportQuotaDecision = { .allowed }
    public var reserveExport: @Sendable (_ id: UUID) -> ExportQuotaDecision = { _ in .allowed }
    public var finishExport: @Sendable (_ id: UUID, _ succeeded: Bool) -> Void = { _, _ in }
    public var redeem: @Sendable (_ code: String) -> Bool = { _ in false }
}

extension ExportQuotaClient: DependencyKey {
    public static let liveValue = tracking(ExportQuotaUserDefaults.load(), save: { ExportQuotaUserDefaults.save($0) })

    public static func tracking(
        _ initial: ExportQuotaLedger = ExportQuotaLedger(),
        save: @escaping @Sendable (ExportQuotaLedger) -> Void = { _ in }
    ) -> Self {
        let ledger = LockIsolated(initial)
        return Self(
            isUnlocked: { ledger.value.isUnlocked(at: Date()) },
            checkExport: { ledger.value.checkExport(now: Date()) },
            reserveExport: { id in ledger.withValue { $0.reserveExport(id: id, now: Date()) } },
            finishExport: { id, succeeded in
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
