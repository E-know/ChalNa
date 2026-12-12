import ComposableArchitecture
import Foundation
import Testing
@testable import AppCore

struct ExportQuotaTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }()

    @Test func reserveAllowsTwoExportsPerDay() {
        var ledger = ExportQuotaLedger()
        let first = date(year: 2026, month: 6, day: 1, hour: 9)
        let second = date(year: 2026, month: 6, day: 1, hour: 17)
        let third = date(year: 2026, month: 6, day: 1, hour: 22)

        let firstID = UUID(), secondID = UUID()
        #expect(ledger.reserveExport(id: firstID, now: first, calendar: calendar) == .allowed)
        let firstCommitted = ledger.finishExport(id: firstID, succeeded: true)
        #expect(firstCommitted)
        #expect(ledger.checkExport(now: second, calendar: calendar) == .allowed)
        #expect(ledger.exportedAt == [first])
        #expect(ledger.reserveExport(id: secondID, now: second, calendar: calendar) == .allowed)
        let secondCommitted = ledger.finishExport(id: secondID, succeeded: true)
        #expect(secondCommitted)
        #expect(ledger.checkExport(now: third, calendar: calendar) == .blocked(.dailyLimit))
        #expect(ledger.reserveExport(id: UUID(), now: third, calendar: calendar) == .blocked(.dailyLimit))
        #expect(ledger.exportedAt == [first, second])
    }

    @Test func reserveAllowsFiveExportsPerWeek() {
        var ledger = ExportQuotaLedger()
        let firstFive = (1...5).map { date(year: 2026, month: 6, day: $0, hour: 9) }
        let sixth = date(year: 2026, month: 6, day: 6, hour: 9)

        for time in firstFive {
            let id = UUID()
            #expect(ledger.reserveExport(id: id, now: time, calendar: calendar) == .allowed)
            let committed = ledger.finishExport(id: id, succeeded: true)
            #expect(committed)
        }
        #expect(ledger.checkExport(now: sixth, calendar: calendar) == .blocked(.weeklyLimit))
        #expect(ledger.reserveExport(id: UUID(), now: sixth, calendar: calendar) == .blocked(.weeklyLimit))
        #expect(ledger.exportedAt == firstFive)
    }

    @Test func checkUsesTheNewWeekWithoutPruningPersistedExports() throws {
        let previousWeek = (3...7).map { date(year: 2026, month: 6, day: $0, hour: 9) }
        let persisted = try JSONSerialization.data(withJSONObject: [
            "exportedAt": previousWeek.map(\.timeIntervalSinceReferenceDate),
        ])
        let storedLedger = try JSONDecoder().decode(ExportQuotaLedger.self, from: persisted)
        let sunday = date(year: 2026, month: 6, day: 7, hour: 23, minute: 59)
        let monday = date(year: 2026, month: 6, day: 8, hour: 0)

        #expect(storedLedger.checkExport(now: sunday, calendar: calendar) == .blocked(.weeklyLimit))
        #expect(storedLedger.checkExport(now: monday, calendar: calendar) == .allowed)
        #expect(storedLedger.exportedAt == previousWeek)

        var ledger = storedLedger
        let id = UUID()
        #expect(ledger.reserveExport(id: id, now: monday, calendar: calendar) == .allowed)
        let committed = ledger.finishExport(id: id, succeeded: true)
        #expect(committed)
        #expect(ledger.exportedAt == [monday])
    }

    @Test func reservationsCountUntilSettledAndOnlySuccessfulOnesSurviveRestart() throws {
        let now = date(year: 2026, month: 6, day: 1, hour: 9)
        let first = UUID(), second = UUID()
        var ledger = ExportQuotaLedger(unlockExpiresAt: .distantPast)
        #expect(ledger.reserveExport(id: first, now: now, calendar: calendar) == .allowed)
        #expect(ledger.reserveExport(id: second, now: now, calendar: calendar) == .allowed)
        #expect(ledger.checkExport(now: now, calendar: calendar) == .blocked(.dailyLimit))
        #expect(ledger.exportedAt.isEmpty)
        let committed = ledger.finishExport(id: second, succeeded: true)
        #expect(committed)
        let duplicate = ledger.finishExport(id: second, succeeded: true)
        #expect(!duplicate)
        let lateFailure = ledger.finishExport(id: second, succeeded: false)
        #expect(!lateFailure)
        #expect(ledger.checkExport(now: now, calendar: calendar) == .blocked(.dailyLimit))

        let restored = try JSONDecoder().decode(ExportQuotaLedger.self, from: JSONEncoder().encode(ledger))
        #expect(restored == ExportQuotaLedger(exportedAt: [now], unlockExpiresAt: .distantPast))
        #expect(restored.checkExport(now: now, calendar: calendar) == .allowed)

        let failureCharged = ledger.finishExport(id: first, succeeded: false)
        #expect(!failureCharged)
        let lateSuccess = ledger.finishExport(id: first, succeeded: true)
        #expect(!lateSuccess)
        #expect(ledger == restored)
    }

    @Test func concurrentReservationsCannotOversubscribeTheLastSlot() async {
        let client = ExportQuotaClient.tracking(ExportQuotaLedger(exportedAt: [Date()]))
        let accepted = await withTaskGroup(of: UUID?.self, returning: [UUID].self) { group in
            for _ in 0..<12 {
                group.addTask {
                    let id = UUID()
                    return client.reserveExport(id) == .allowed ? id : nil
                }
            }
            var ids: [UUID] = []
            for await id in group {
                if let id { ids.append(id) }
            }
            return ids
        }
        #expect(accepted.count == 1)
        #expect(client.checkExport() == .blocked(.dailyLimit))
        for id in accepted { client.finishExport(id, false) }
        #expect(client.checkExport() == .allowed)
    }

    @Test func pendingExportUsesStartWeekWhenFinishingAfterMidnight() {
        let sunday = date(year: 2026, month: 6, day: 7, hour: 23, minute: 59)
        let monday = date(year: 2026, month: 6, day: 8, hour: 0)
        let previous = UUID(), current = UUID()
        var ledger = ExportQuotaLedger(exportedAt: (1...4).map { date(year: 2026, month: 6, day: $0, hour: 9) })
        #expect(ledger.reserveExport(id: previous, now: sunday, calendar: calendar) == .allowed)
        #expect(ledger.checkExport(now: sunday, calendar: calendar) == .blocked(.weeklyLimit))
        #expect(ledger.reserveExport(id: current, now: monday, calendar: calendar) == .allowed)
        let currentCommitted = ledger.finishExport(id: current, succeeded: true)
        #expect(currentCommitted)
        let previousCommitted = ledger.finishExport(id: previous, succeeded: true)
        #expect(previousCommitted)
        #expect(ledger.exportedAt == [monday, sunday])
        #expect(ledger.checkExport(now: monday, calendar: calendar) == .allowed)
    }

    @Test func redeemUnlocksThroughEndOf2026() {
        var ledger = ExportQuotaLedger()
        let now = date(year: 2026, month: 6, day: 1, hour: 9)

        let didRedeem = redeemPromotion(in: &ledger, now: now, calendar: calendar)
        #expect(didRedeem)
        let id = UUID()
        #expect(ledger.reserveExport(id: id, now: now, calendar: calendar) == .allowed)
        let charged = ledger.finishExport(id: id, succeeded: true)
        #expect(!charged)
        #expect(ledger.exportedAt.isEmpty)
        #expect(ledger.isUnlocked(at: date(year: 2026, month: 12, day: 31, hour: 23, minute: 59), calendar: calendar))
        #expect(!ledger.isUnlocked(at: date(year: 2027, month: 1, day: 1, hour: 0), calendar: calendar))
    }

    @Test func redeemRejectsWrongCode() {
        var ledger = ExportQuotaLedger()
        let now = date(year: 2026, month: 6, day: 1, hour: 9)

        let didRedeem = ledger.redeem(code: "wrong", now: now, calendar: calendar)
        #expect(!didRedeem)
        #expect(!ledger.isUnlocked(at: now, calendar: calendar))
    }

    @Test func injectedStudioAccessIsLiveAndDoesNotResetTheFreeLimit() {
        let now = Date()
        let full = ExportQuotaLedger(exportedAt: [now, now])
        let purchased = LockIsolated(false)
        let saves = LockIsolated<[ExportQuotaLedger]>([])
        let quota = withDependencies {
            $0.exportQuotaClient = .tracking(full, isStudio: { purchased.value }, save: { snapshot in
                saves.withValue { $0.append(snapshot) }
            })
        } operation: {
            @Dependency(\.exportQuotaClient) var client
            return client
        }
        #expect(!quota.isUnlocked() && !quota.isPromotionActive())
        #expect(quota.checkExport() == .blocked(.dailyLimit))
        #expect(quota.reserveExport(UUID()) == .blocked(.dailyLimit))
        purchased.setValue(true)
        #expect(quota.isUnlocked() && !quota.isPromotionActive())
        #expect(quota.checkExport() == .allowed)
        let id = UUID()
        #expect(quota.reserveExport(id) == .allowed)
        purchased.setValue(false)
        quota.finishExport(id, true)
        quota.finishExport(id, true)
        #expect(!quota.isUnlocked() && !quota.isPromotionActive())
        #expect(quota.checkExport() == .blocked(.dailyLimit))
        #expect(saves.value.isEmpty)
    }

    @Test(arguments: [false, true])
    func onlyFreeReservationsAreSettledWhenStudioChangesDuringRendering(succeeded: Bool) {
        let purchased = LockIsolated(false)
        let saved = LockIsolated<[ExportQuotaLedger]>([])
        let initial = ExportQuotaLedger(exportedAt: [Date()])
        let quota = ExportQuotaClient.tracking(initial, isStudio: { purchased.value }, save: { snapshot in
            saved.withValue { $0.append(snapshot) }
        })
        let freeID = UUID(), studioID = UUID()
        #expect(quota.reserveExport(freeID) == .allowed)
        #expect(quota.checkExport() == .blocked(.dailyLimit))
        purchased.setValue(true)
        #expect(quota.reserveExport(studioID) == .allowed)
        quota.finishExport(freeID, succeeded)
        quota.finishExport(freeID, true)
        #expect(quota.checkExport() == .allowed)
        purchased.setValue(false)
        quota.finishExport(studioID, true)
        #expect(quota.checkExport() == (succeeded ? .blocked(.dailyLimit) : .allowed))
        #expect(saved.value.count == (succeeded ? 1 : 0))
        if succeeded {
            #expect(saved.value.first?.exportedAt.count == 2)
            #expect(saved.value.first?.unlockExpiresAt == nil)
        }
    }

    @Test func losingStudioFallsBackToActivePromotionWithoutRewritingIt() {
        let today = Date()
        let promo = ExportQuotaLedger(exportedAt: [today, today], unlockExpiresAt: today.addingTimeInterval(3600))
        let purchased = LockIsolated(true)
        let quota = ExportQuotaClient.tracking(promo, isStudio: { purchased.value }, save: { _ in
            Issue.record("The active promotion must not be rewritten")
        })
        #expect(quota.isUnlocked() && quota.isPromotionActive())
        purchased.setValue(false)
        #expect(quota.isUnlocked() && quota.isPromotionActive())
        #expect(quota.checkExport() == .allowed)
        let id = UUID()
        #expect(quota.reserveExport(id) == .allowed)
        quota.finishExport(id, true)
    }

    @Test(arguments: [Calendar.Identifier.gregorian, .japanese, .buddhist, .republicOfChina])
    func promotionUsesTheGregorianYearAndIncludesItsFinalFractionOfASecond(_ identifier: Calendar.Identifier) throws {
        var local = Calendar(identifier: identifier)
        local.timeZone = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        let midnight = date(year: 2026, month: 12, day: 31, hour: 15)
        let lastInstant = midnight.addingTimeInterval(-0.001)
        var ledger = ExportQuotaLedger()
        let activated = redeemPromotion(in: &ledger, now: lastInstant, calendar: local)
        #expect(activated)
        #expect(ledger.unlockExpiresAt == midnight.addingTimeInterval(-1))
        #expect(ledger.isUnlocked(at: lastInstant, calendar: local))
        #expect(!ledger.isUnlocked(at: midnight, calendar: local))
        // 다른 시간대로 이동해도 이미 부여한 기한은 그대로다.
        let restored = try JSONDecoder().decode(ExportQuotaLedger.self, from: JSONEncoder().encode(ledger))
        #expect(restored.isUnlocked(at: lastInstant, calendar: calendar))
        #expect(!restored.isUnlocked(at: midnight, calendar: calendar))
        var expired = ExportQuotaLedger()
        let accepted = redeemPromotion(in: &expired, now: midnight, calendar: local)
        #expect(!accepted && expired.unlockExpiresAt == nil)
    }

    @Test(arguments: [Calendar.Identifier.japanese, .buddhist, .republicOfChina])
    func repairsOnlyKnownLegacyCalendarDatesOnceAndPreservesExports(_ identifier: Calendar.Identifier) throws {
        var old = Calendar(identifier: identifier)
        old.timeZone = .autoupdatingCurrent
        let end = DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59)
        let wrong = try #require(old.date(from: end))
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = old.timeZone
        let corrected = try #require(gregorian.date(from: end))
        try #require(corrected != wrong)
        let exports = [date(year: 2026, month: 12, day: 24, hour: 12)]
        let original = ExportQuotaLedger(exportedAt: exports, unlockExpiresAt: wrong)
        let persisted = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(ExportQuotaLedger.self, from: persisted)
        let writes = LockIsolated<[ExportQuotaLedger]>([])
        let save: @Sendable (ExportQuotaLedger) -> Void = { value in writes.withValue { $0.append(value) } }
        _ = ExportQuotaClient.tracking(restored, save: save)
        let repaired = try #require(writes.value.first)
        #expect(repaired == ExportQuotaLedger(exportedAt: exports, unlockExpiresAt: corrected))
        #expect(repaired.isUnlocked(at: corrected.addingTimeInterval(0.99), calendar: old))
        #expect(!repaired.isUnlocked(at: corrected.addingTimeInterval(1), calendar: old))
        _ = ExportQuotaClient.tracking(repaired, save: save)
        _ = ExportQuotaClient.tracking(ExportQuotaLedger(unlockExpiresAt: .distantPast), save: save)
        _ = ExportQuotaClient.tracking(ExportQuotaLedger(unlockExpiresAt: wrong.addingTimeInterval(3600)), save: save)
        #expect(writes.value.count == 1)
    }

    private func redeemPromotion(in ledger: inout ExportQuotaLedger, now: Date, calendar: Calendar) -> Bool {
        ledger.redeem(code: "  TEST-Fixture-only  ", now: now, calendar: calendar,
                      digest: "144683cbcb0161d1a3ce57eaed505ea35c4e56a163694fbd5d7507d484d45688")
    }

    private func date(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }
}
