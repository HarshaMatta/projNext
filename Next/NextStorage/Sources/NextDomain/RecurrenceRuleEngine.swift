import Foundation

public struct RecurrenceRuleParameters: Equatable, Sendable, Codable {
    public let frequency: RecurrenceFrequency
    public let anchor: RecurrenceAnchor
    public let timeZoneIdentifier: String?

    public init(
        frequency: RecurrenceFrequency,
        anchor: RecurrenceAnchor,
        timeZoneIdentifier: String? = nil
    ) {
        self.frequency = frequency
        self.anchor = anchor
        self.timeZoneIdentifier = timeZoneIdentifier
    }
}

public struct RecurrenceNextResult: Equatable, Sendable {
    public let nextDue: DueValue
    public let nextMembership: RecurrenceMembership
    public let occurrenceKey: String
    public let occurrenceIndex: Int64

    public init(
        nextDue: DueValue,
        nextMembership: RecurrenceMembership,
        occurrenceKey: String,
        occurrenceIndex: Int64
    ) {
        self.nextDue = nextDue
        self.nextMembership = nextMembership
        self.occurrenceKey = occurrenceKey
        self.occurrenceIndex = occurrenceIndex
    }
}

public enum RecurrenceRuleEngine {
    /// Calculates the next occurrence due date and recurrence membership for a recurring task.
    public static func calculateNext(
        currentDue: DueValue?,
        recurrence: RecurrenceMembership,
        completedAt: Instant,
        ruleParameters: RecurrenceRuleParameters? = nil,
        timeZone: TimeZone? = nil
    ) throws -> RecurrenceNextResult {
        let params: RecurrenceRuleParameters
        switch recurrence {
        case let .legacyUnlinked(freq, anchor, tzId):
            params = ruleParameters ?? RecurrenceRuleParameters(
                frequency: freq,
                anchor: anchor,
                timeZoneIdentifier: tzId
            )
        case .linked:
            guard let explicit = ruleParameters else {
                throw RepositoryError.invalidValue("linked recurrence requires rule parameters")
            }
            params = explicit
        }

        return try calculateNext(
            currentDue: currentDue,
            parameters: params,
            completedAt: completedAt,
            currentMembership: recurrence,
            timeZone: timeZone
        )
    }

    /// Calculates the next occurrence due date and membership given explicit parameters.
    public static func calculateNext(
        currentDue: DueValue?,
        parameters: RecurrenceRuleParameters,
        completedAt: Instant,
        currentMembership: RecurrenceMembership? = nil,
        timeZone: TimeZone? = nil
    ) throws -> RecurrenceNextResult {
        let effectiveTimeZone: TimeZone
        if let timeZone {
            effectiveTimeZone = timeZone
        } else if let tzId = parameters.timeZoneIdentifier, let tz = TimeZone(identifier: tzId) {
            effectiveTimeZone = tz
        } else {
            effectiveTimeZone = TimeZone(identifier: "UTC") ?? .current
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = effectiveTimeZone

        let isDateOnly: Bool
        switch currentDue {
        case .date:
            isDateOnly = true
        case .instant:
            isDateOnly = false
        case nil:
            isDateOnly = true
        }

        let nextDue: DueValue
        let occurrenceKey: String

        if isDateOnly {
            let (nextDateOnly, key) = try advanceDateOnly(
                currentDue: currentDue,
                parameters: parameters,
                completedAt: completedAt,
                calendar: calendar
            )
            nextDue = .date(nextDateOnly)
            occurrenceKey = key
        } else {
            let (nextInstant, key) = try advanceInstant(
                currentDue: currentDue,
                parameters: parameters,
                completedAt: completedAt,
                calendar: calendar,
                timeZone: effectiveTimeZone
            )
            nextDue = .instant(nextInstant)
            occurrenceKey = key
        }

        let nextMembership: RecurrenceMembership
        let nextIndex: Int64

        switch currentMembership {
        case let .linked(ruleId, _, index):
            nextIndex = index + 1
            nextMembership = .linked(ruleId: ruleId, occurrenceKey: occurrenceKey, occurrenceIndex: nextIndex)
        case let .legacyUnlinked(freq, anchor, tzId):
            nextIndex = 1
            nextMembership = .legacyUnlinked(frequency: freq, anchor: anchor, timeZoneId: tzId)
        case nil:
            nextIndex = 1
            nextMembership = .legacyUnlinked(
                frequency: parameters.frequency,
                anchor: parameters.anchor,
                timeZoneId: parameters.timeZoneIdentifier
            )
        }

        return RecurrenceNextResult(
            nextDue: nextDue,
            nextMembership: nextMembership,
            occurrenceKey: occurrenceKey,
            occurrenceIndex: nextIndex
        )
    }

    // MARK: - DateOnly Math

    private static func advanceDateOnly(
        currentDue: DueValue?,
        parameters: RecurrenceRuleParameters,
        completedAt: Instant,
        calendar: Calendar
    ) throws -> (DateOnly, String) {
        let baseComponents: DateComponents

        switch parameters.anchor {
        case .scheduled:
            if case let .date(d) = currentDue {
                let parts = d.rawValue.split(separator: "-").compactMap { Int($0) }
                baseComponents = DateComponents(year: parts[0], month: parts[1], day: parts[2])
            } else if case let .instant(inst) = currentDue {
                baseComponents = calendar.dateComponents([.year, .month, .day], from: inst.date)
            } else {
                baseComponents = calendar.dateComponents([.year, .month, .day], from: completedAt.date)
            }
        case .completion:
            baseComponents = calendar.dateComponents([.year, .month, .day], from: completedAt.date)
        }

        guard let baseDate = calendar.date(from: baseComponents) else {
            throw RepositoryError.invalidValue("base date components")
        }

        let advancedDate: Date
        switch parameters.frequency {
        case .daily:
            guard let next = calendar.date(byAdding: .day, value: 1, to: baseDate) else {
                throw RepositoryError.invalidValue("date calculation")
            }
            advancedDate = next

        case .weekly:
            guard let next = calendar.date(byAdding: .day, value: 7, to: baseDate) else {
                throw RepositoryError.invalidValue("date calculation")
            }
            advancedDate = next

        case .monthly:
            // Month-end clamp: if base date is 31st, Jan 31 + 1 month -> Feb 28/29
            guard let next = calendar.date(byAdding: .month, value: 1, to: baseDate) else {
                throw RepositoryError.invalidValue("date calculation")
            }
            advancedDate = next

        case .yearly:
            // Leap year clamp: Feb 29 + 1 year -> Feb 28
            guard let next = calendar.date(byAdding: .year, value: 1, to: baseDate) else {
                throw RepositoryError.invalidValue("date calculation")
            }
            advancedDate = next
        }

        let resultComponents = calendar.dateComponents([.year, .month, .day], from: advancedDate)
        guard let year = resultComponents.year, let month = resultComponents.month, let day = resultComponents.day else {
            throw RepositoryError.invalidValue("computed date components")
        }

        let formatted = String(format: "%04d-%02d-%02d", year, month, day)
        return (try DateOnly(formatted), formatted)
    }

    // MARK: - Instant Math

    private static func advanceInstant(
        currentDue: DueValue?,
        parameters: RecurrenceRuleParameters,
        completedAt: Instant,
        calendar: Calendar,
        timeZone: TimeZone
    ) throws -> (Instant, String) {
        let baseDate: Date

        switch parameters.anchor {
        case .scheduled:
            if case let .instant(inst) = currentDue {
                baseDate = inst.date
            } else if case let .date(d) = currentDue {
                let parts = d.rawValue.split(separator: "-").compactMap { Int($0) }
                var comps = DateComponents()
                comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
                comps.hour = 0; comps.minute = 0; comps.second = 0
                comps.timeZone = timeZone
                baseDate = calendar.date(from: comps) ?? completedAt.date
            } else {
                baseDate = completedAt.date
            }
        case .completion:
            baseDate = completedAt.date
        }

        let candidateDate: Date
        switch parameters.frequency {
        case .daily:
            guard let next = calendar.date(byAdding: .day, value: 1, to: baseDate) else {
                throw RepositoryError.invalidValue("instant calculation")
            }
            candidateDate = next

        case .weekly:
            guard let next = calendar.date(byAdding: .day, value: 7, to: baseDate) else {
                throw RepositoryError.invalidValue("instant calculation")
            }
            candidateDate = next

        case .monthly:
            guard let next = calendar.date(byAdding: .month, value: 1, to: baseDate) else {
                throw RepositoryError.invalidValue("instant calculation")
            }
            candidateDate = next

        case .yearly:
            guard let next = calendar.date(byAdding: .year, value: 1, to: baseDate) else {
                throw RepositoryError.invalidValue("instant calculation")
            }
            candidateDate = next
        }

        // Check if candidateDate preserved wall-clock hour/minute or encountered a DST gap.
        // If hour was 02:30 and clock jumped to 03:00, calendar.date(byAdding:) will adjust cleanly.
        // We verify that candidateDate can be formatted and parsed as a valid RFC3339 Instant.
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        let formatted = formatter.string(from: candidateDate)

        // For occurrenceKey, we produce a stable ISO8601 key in UTC.
        let utcFormatter = ISO8601DateFormatter()
        utcFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        utcFormatter.formatOptions = [.withInternetDateTime]
        let occurrenceKey = utcFormatter.string(from: candidateDate)

        return (try Instant(formatted), occurrenceKey)
    }
}
