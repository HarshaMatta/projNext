import Foundation

nonisolated struct AvailabilityModel: Hashable, Codable, Sendable {
    struct ProtectedWindow: Hashable, Codable, Sendable {
        var startMinutes: Int
        var endMinutes: Int
    }
    var workStartHour: Int
    var workStartMinute: Int
    var workEndHour: Int
    var workEndMinute: Int
    var lunchStartHour: Int
    var lunchStartMinute: Int
    var lunchDurationMinutes: Int
    var activeWeekdayIndexes: Set<Int>
    var bufferMinutes: Int
    var protectedWindows: [ProtectedWindow]
    var defaultTimeZoneIdentifier: String

    static let `default` = AvailabilityModel(
        workStartHour: 9,
        workStartMinute: 0,
        workEndHour: 17,
        workEndMinute: 0,
        lunchStartHour: 12,
        lunchStartMinute: 0,
        lunchDurationMinutes: 60,
        activeWeekdayIndexes: [2, 3, 4, 5, 6], // Mon=2, Tue=3, Wed=4, Thu=5, Fri=6 in Gregorian calendar
        bufferMinutes: 0,
        protectedWindows: [],
        defaultTimeZoneIdentifier: TimeZone.current.identifier
    )

    init(
        workStartHour: Int = 9,
        workStartMinute: Int = 0,
        workEndHour: Int = 17,
        workEndMinute: Int = 0,
        lunchStartHour: Int = 12,
        lunchStartMinute: Int = 0,
        lunchDurationMinutes: Int = 60,
        activeWeekdayIndexes: Set<Int> = [2, 3, 4, 5, 6],
        bufferMinutes: Int = 0,
        protectedWindows: [ProtectedWindow] = [],
        defaultTimeZoneIdentifier: String = TimeZone.current.identifier
    ) {
        self.workStartHour = workStartHour
        self.workStartMinute = workStartMinute
        self.workEndHour = workEndHour
        self.workEndMinute = workEndMinute
        self.lunchStartHour = lunchStartHour
        self.lunchStartMinute = lunchStartMinute
        self.lunchDurationMinutes = lunchDurationMinutes
        self.activeWeekdayIndexes = activeWeekdayIndexes
        self.bufferMinutes = max(0, bufferMinutes)
        self.protectedWindows = protectedWindows
        self.defaultTimeZoneIdentifier = TimeZone(identifier: defaultTimeZoneIdentifier) == nil
            ? TimeZone.current.identifier
            : defaultTimeZoneIdentifier
    }

    var workStartMinutes: Int {
        (workStartHour * 60) + workStartMinute
    }

    var workEndMinutes: Int {
        (workEndHour * 60) + workEndMinute
    }

    var lunchStartMinutes: Int {
        (lunchStartHour * 60) + lunchStartMinute
    }

    var lunchEndMinutes: Int {
        lunchStartMinutes + lunchDurationMinutes
    }

    var maxWorkingHoursPerDay: Int {
        max(1, (workEndMinutes - workStartMinutes - lunchDurationMinutes) / 60)
    }

    /// Computes available unblocked time slots (in minutes since midnight) for a given day,
    /// subtracting working hour bounds, protected lunch break, and existing scheduled task blocks.
    func freeTimeWindows(existingBlocks: [ScheduleBlock]) -> [(start: Int, end: Int)] {
        let workStart = workStartMinutes
        let workEnd = workEndMinutes
        guard workEnd > workStart else { return [] }

        // Start with work hours as the initial available range
        var busyRanges: [(start: Int, end: Int)] = []

        // Add protected lunch block if it falls within work hours
        if lunchEndMinutes > workStart && lunchStartMinutes < workEnd {
            busyRanges.append((start: max(workStart, lunchStartMinutes), end: min(workEnd, lunchEndMinutes)))
        }

        for window in protectedWindows where window.endMinutes > window.startMinutes {
            if window.endMinutes > workStart && window.startMinutes < workEnd {
                busyRanges.append((
                    start: max(workStart, window.startMinutes - bufferMinutes),
                    end: min(workEnd, window.endMinutes + bufferMinutes)
                ))
            }
        }

        // Add existing task blocks
        for block in existingBlocks {
            let blockStart = (block.interval.startHour * 60) + block.interval.startMinute
            let blockEnd = (block.interval.endHour * 60) + block.interval.endMinute
            if blockEnd > workStart && blockStart < workEnd {
                busyRanges.append((
                    start: max(workStart, blockStart - bufferMinutes),
                    end: min(workEnd, blockEnd + bufferMinutes)
                ))
            }
        }

        // Merge overlapping busy ranges
        busyRanges.sort { $0.start < $1.start }
        var mergedBusy: [(start: Int, end: Int)] = []
        for range in busyRanges {
            if let last = mergedBusy.last, range.start <= last.end {
                mergedBusy[mergedBusy.count - 1] = (start: last.start, end: max(last.end, range.end))
            } else {
                mergedBusy.append(range)
            }
        }

        // Invert busy ranges to find free windows
        var freeWindows: [(start: Int, end: Int)] = []
        var currentPointer = workStart

        for busy in mergedBusy {
            if busy.start > currentPointer {
                freeWindows.append((start: currentPointer, end: busy.start))
            }
            currentPointer = max(currentPointer, busy.end)
        }

        if currentPointer < workEnd {
            freeWindows.append((start: currentPointer, end: workEnd))
        }

        return freeWindows
    }
}
