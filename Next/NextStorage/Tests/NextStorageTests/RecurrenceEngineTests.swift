import Foundation
import Testing
@testable import NextDomain

@Suite("Recurrence Rule Engine Tests")
struct RecurrenceEngineTests {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let ny = TimeZone(identifier: "America/New_York")!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    @Test("Daily, weekly, monthly, and yearly date-only recurrence advance correctly")
    func basicFrequenciesDateOnly() throws {
        let baseDue = DueValue.date(try DateOnly("2026-05-10"))
        let completedAt = try Instant("2026-05-10T15:00:00Z")

        // Daily
        let daily = try RecurrenceRuleEngine.calculateNext(
            currentDue: baseDue,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled),
            completedAt: completedAt,
            timeZone: utc
        )
        #expect(daily.nextDue == .date(try DateOnly("2026-05-11")))

        // Weekly
        let weekly = try RecurrenceRuleEngine.calculateNext(
            currentDue: baseDue,
            parameters: RecurrenceRuleParameters(frequency: .weekly, anchor: .scheduled),
            completedAt: completedAt,
            timeZone: utc
        )
        #expect(weekly.nextDue == .date(try DateOnly("2026-05-17")))

        // Monthly
        let monthly = try RecurrenceRuleEngine.calculateNext(
            currentDue: baseDue,
            parameters: RecurrenceRuleParameters(frequency: .monthly, anchor: .scheduled),
            completedAt: completedAt,
            timeZone: utc
        )
        #expect(monthly.nextDue == .date(try DateOnly("2026-06-10")))

        // Yearly
        let yearly = try RecurrenceRuleEngine.calculateNext(
            currentDue: baseDue,
            parameters: RecurrenceRuleParameters(frequency: .yearly, anchor: .scheduled),
            completedAt: completedAt,
            timeZone: utc
        )
        #expect(yearly.nextDue == .date(try DateOnly("2027-05-10")))
    }

    @Test("Overdue task: scheduled anchor preserves cadence, completion anchor advances from completion date")
    func overdueCadenceVsCompletion() throws {
        // Due on Oct 10, but completed late on Oct 25 (overdue by 15 days)
        let originalDue = DueValue.date(try DateOnly("2026-10-10"))
        let completedLate = try Instant("2026-10-25T18:00:00Z")

        // Daily scheduled -> advances from Oct 10 -> Oct 11
        let dailySched = try RecurrenceRuleEngine.calculateNext(
            currentDue: originalDue,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled),
            completedAt: completedLate,
            timeZone: utc
        )
        #expect(dailySched.nextDue == .date(try DateOnly("2026-10-11")))

        // Daily completion -> advances from Oct 25 -> Oct 26
        let dailyComp = try RecurrenceRuleEngine.calculateNext(
            currentDue: originalDue,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .completion),
            completedAt: completedLate,
            timeZone: utc
        )
        #expect(dailyComp.nextDue == .date(try DateOnly("2026-10-26")))

        // Weekly scheduled -> Oct 10 + 7 days -> Oct 17
        let weeklySched = try RecurrenceRuleEngine.calculateNext(
            currentDue: originalDue,
            parameters: RecurrenceRuleParameters(frequency: .weekly, anchor: .scheduled),
            completedAt: completedLate,
            timeZone: utc
        )
        #expect(weeklySched.nextDue == .date(try DateOnly("2026-10-17")))

        // Weekly completion -> Oct 25 + 7 days -> Nov 1
        let weeklyComp = try RecurrenceRuleEngine.calculateNext(
            currentDue: originalDue,
            parameters: RecurrenceRuleParameters(frequency: .weekly, anchor: .completion),
            completedAt: completedLate,
            timeZone: utc
        )
        #expect(weeklyComp.nextDue == .date(try DateOnly("2026-11-01")))

        // Monthly scheduled -> Oct 10 + 1 mo -> Nov 10
        let monthlySched = try RecurrenceRuleEngine.calculateNext(
            currentDue: originalDue,
            parameters: RecurrenceRuleParameters(frequency: .monthly, anchor: .scheduled),
            completedAt: completedLate,
            timeZone: utc
        )
        #expect(monthlySched.nextDue == .date(try DateOnly("2026-11-10")))

        // Monthly completion -> Oct 25 + 1 mo -> Nov 25
        let monthlyComp = try RecurrenceRuleEngine.calculateNext(
            currentDue: originalDue,
            parameters: RecurrenceRuleParameters(frequency: .monthly, anchor: .completion),
            completedAt: completedLate,
            timeZone: utc
        )
        #expect(monthlyComp.nextDue == .date(try DateOnly("2026-11-25")))
    }

    @Test("Month-end clamping handles short months and leap years deterministically")
    func monthEndClamping() throws {
        // Jan 31 + 1 month -> Feb 28 in non-leap year (2025)
        let jan31_2025 = DueValue.date(try DateOnly("2025-01-31"))
        let completed = try Instant("2025-01-31T20:00:00Z")

        let feb2025 = try RecurrenceRuleEngine.calculateNext(
            currentDue: jan31_2025,
            parameters: RecurrenceRuleParameters(frequency: .monthly, anchor: .scheduled),
            completedAt: completed,
            timeZone: utc
        )
        #expect(feb2025.nextDue == .date(try DateOnly("2025-02-28")))

        // Jan 31 + 1 month -> Feb 29 in leap year (2024)
        let jan31_2024 = DueValue.date(try DateOnly("2024-01-31"))
        let feb2024 = try RecurrenceRuleEngine.calculateNext(
            currentDue: jan31_2024,
            parameters: RecurrenceRuleParameters(frequency: .monthly, anchor: .scheduled),
            completedAt: try Instant("2024-01-31T20:00:00Z"),
            timeZone: utc
        )
        #expect(feb2024.nextDue == .date(try DateOnly("2024-02-29")))

        // Aug 31 + 1 month -> Sep 30 (30-day month)
        let aug31 = DueValue.date(try DateOnly("2026-08-31"))
        let sep30 = try RecurrenceRuleEngine.calculateNext(
            currentDue: aug31,
            parameters: RecurrenceRuleParameters(frequency: .monthly, anchor: .scheduled),
            completedAt: try Instant("2026-08-31T20:00:00Z"),
            timeZone: utc
        )
        #expect(sep30.nextDue == .date(try DateOnly("2026-09-30")))

        // Leap day + 1 year: Feb 29, 2024 + 1 year -> Feb 28, 2025
        let leapDay = DueValue.date(try DateOnly("2024-02-29"))
        let nextYear = try RecurrenceRuleEngine.calculateNext(
            currentDue: leapDay,
            parameters: RecurrenceRuleParameters(frequency: .yearly, anchor: .scheduled),
            completedAt: try Instant("2024-02-29T20:00:00Z"),
            timeZone: utc
        )
        #expect(nextYear.nextDue == .date(try DateOnly("2025-02-28")))
    }

    @Test("DST spring-forward gap resolves cleanly without skipping days or crashing")
    func dstSpringForwardGap() throws {
        // America/New_York spring-forward 2026: Sunday, March 8, 2026.
        // At 02:00:00, clocks jump to 03:00:00. 02:30:00 does not exist.
        // Task due on March 7 at 02:30:00 local time (-05:00)
        let satDue = DueValue.instant(try Instant("2026-03-07T02:30:00-05:00"))
        let completed = try Instant("2026-03-07T12:00:00Z")

        let result = try RecurrenceRuleEngine.calculateNext(
            currentDue: satDue,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled, timeZoneIdentifier: "America/New_York"),
            completedAt: completed,
            timeZone: ny
        )

        // Must produce a valid Instant on March 8 in America/New_York (-04:00)
        guard case let .instant(nextInst) = result.nextDue else {
            Issue.record("Expected instant due")
            return
        }
        #expect(nextInst.rawValue.contains("2026-03-08"))
        #expect(nextInst.rawValue.hasSuffix("-04:00") || nextInst.rawValue.hasSuffix("Z"))
    }

    @Test("DST fall-back fold resolves deterministically")
    func dstFallBackFold() throws {
        // America/New_York fall-back 2026: Sunday, November 1, 2026.
        // At 02:00:00, clocks fall back to 01:00:00. 01:30:00 repeats.
        let satDue = DueValue.instant(try Instant("2026-10-31T01:30:00-04:00"))
        let completed = try Instant("2026-10-31T12:00:00Z")

        let result = try RecurrenceRuleEngine.calculateNext(
            currentDue: satDue,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled, timeZoneIdentifier: "America/New_York"),
            completedAt: completed,
            timeZone: ny
        )

        guard case let .instant(nextInst) = result.nextDue else {
            Issue.record("Expected instant due")
            return
        }
        #expect(nextInst.rawValue.contains("2026-11-01"))
        #expect(nextInst.rawValue.hasSuffix("-04:00") || nextInst.rawValue.hasSuffix("-05:00"))
    }

    @Test("Midnight instant scenarios preserve 00:00:00 across day boundaries")
    func midnightInstantPreservation() throws {
        let midnight = DueValue.instant(try Instant("2026-11-10T00:00:00-05:00"))
        let completed = try Instant("2026-11-10T00:05:00-05:00")

        let result = try RecurrenceRuleEngine.calculateNext(
            currentDue: midnight,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled, timeZoneIdentifier: "America/New_York"),
            completedAt: completed,
            timeZone: ny
        )

        guard case let .instant(nextInst) = result.nextDue else {
            Issue.record("Expected instant due")
            return
        }
        #expect(nextInst.rawValue == "2026-11-11T00:00:00-05:00")
    }

    @Test("Timezone crossing preserves local wall-clock in target timezone")
    func timezoneCrossing() throws {
        // Task in Tokyo (+09:00) due at 10:00:00 local
        let tokyoDue = DueValue.instant(try Instant("2026-08-15T10:00:00+09:00"))
        let completed = try Instant("2026-08-15T02:00:00Z")

        let result = try RecurrenceRuleEngine.calculateNext(
            currentDue: tokyoDue,
            parameters: RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled, timeZoneIdentifier: "Asia/Tokyo"),
            completedAt: completed,
            timeZone: tokyo
        )

        guard case let .instant(nextInst) = result.nextDue else {
            Issue.record("Expected instant due")
            return
        }
        #expect(nextInst.rawValue == "2026-08-16T10:00:00+09:00")
    }

    @Test("Linked recurrence increments occurrenceIndex and updates occurrenceKey")
    func linkedRecurrenceProgression() throws {
        let ruleId = try DomainID("rule-series-1")
        let currentMembership = RecurrenceMembership.linked(
            ruleId: ruleId,
            occurrenceKey: "2026-06-01",
            occurrenceIndex: 3
        )
        let due = DueValue.date(try DateOnly("2026-06-01"))
        let completed = try Instant("2026-06-01T14:00:00Z")

        let result = try RecurrenceRuleEngine.calculateNext(
            currentDue: due,
            recurrence: currentMembership,
            completedAt: completed,
            ruleParameters: RecurrenceRuleParameters(frequency: .weekly, anchor: .scheduled),
            timeZone: utc
        )

        #expect(result.nextDue == .date(try DateOnly("2026-06-08")))
        #expect(result.occurrenceIndex == 4)
        #expect(result.occurrenceKey == "2026-06-08")
        #expect(result.nextMembership == .linked(ruleId: ruleId, occurrenceKey: "2026-06-08", occurrenceIndex: 4))
    }
}
