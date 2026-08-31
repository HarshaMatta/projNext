import CryptoKit
import Foundation

nonisolated enum MarkdownCheckboxMutationError: Error, Equatable, LocalizedError, Sendable {
    case checkboxNotFound
    case completionInvariantFailed

    var errorDescription: String? {
        switch self {
        case .checkboxNotFound:
            "The task line does not contain a supported Markdown checkbox."
        case .completionInvariantFailed:
            "The task checkbox and completion status could not be updated together."
        }
    }
}

nonisolated enum MarkdownCheckbox {
    static let regex = try! NSRegularExpression(
        pattern: #"^\s*-\s+\[( |/|x|X)\]\s*(.*)$"#
    )

    static func completionState(in rawLine: String) -> Bool? {
        guard
            let match = regex.firstMatch(in: rawLine, range: rawLine.nsRange),
            let stateRange = Range(match.range(at: 1), in: rawLine)
        else { return nil }
        return rawLine[stateRange].lowercased() == "x"
    }

    static func taskBody(in rawLine: String) -> String? {
        guard
            let match = regex.firstMatch(in: rawLine, range: rawLine.nsRange),
            let bodyRange = Range(match.range(at: 2), in: rawLine)
        else { return nil }
        return String(rawLine[bodyRange])
    }

    static func rewriting(_ rawLine: String, completed: Bool) throws -> String {
        guard
            let match = regex.firstMatch(in: rawLine, range: rawLine.nsRange),
            let stateRange = Range(match.range(at: 1), in: rawLine)
        else {
            throw MarkdownCheckboxMutationError.checkboxNotFound
        }

        var rewritten = rawLine
        rewritten.replaceSubrange(stateRange, with: completed ? "x" : " ")
        guard completionState(in: rewritten) == completed else {
            throw MarkdownCheckboxMutationError.completionInvariantFailed
        }
        return rewritten
    }
}

nonisolated struct MarkdownTaskParser: MarkdownTaskParsing, Sendable {
    private let checkboxRegex = MarkdownCheckbox.regex
    private let statusRegex = Self.statusRegex
    private let dateRegex = Self.dateRegex
    private let timeRegex = Self.timeRegex
    private let rolledRegex = Self.rolledRegex
    private let priorityRegex = Self.priorityRegex
    private let estimateRegex = Self.estimateRegex

    static let checkboxRegex = MarkdownCheckbox.regex
    static let statusRegex = try! NSRegularExpression(pattern: #"\[status:\s*(active|scheduled|completed)\s*\]"#, options: [.caseInsensitive])
    static let dateRegex = try! NSRegularExpression(pattern: #"\[date:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let timeRegex = try! NSRegularExpression(pattern: #"\[time:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let rolledRegex = try! NSRegularExpression(pattern: #"\[rolled:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let priorityRegex = try! NSRegularExpression(pattern: #"\[priority:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let estimateRegex = try! NSRegularExpression(pattern: #"\[estimate:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let spentRegex = try! NSRegularExpression(pattern: #"\[spent:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let deadlineRegex = try! NSRegularExpression(pattern: #"\[deadline:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let timeZoneRegex = try! NSRegularExpression(pattern: #"\[timezone:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let recurrenceAnchorRegex = try! NSRegularExpression(pattern: #"\[repeat-anchor:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let completedAtRegex = try! NSRegularExpression(pattern: #"\[completed-at:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let recurrenceRegex = try! NSRegularExpression(pattern: #"\[repeat:\s*(daily|weekly|monthly|yearly)\s*\]"#, options: [.caseInsensitive])
    static let tagRegex = try! NSRegularExpression(pattern: #"(^|\s)#([A-Za-z0-9_-]+)"#)
    static let linkRegex = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^\s\)]+)\)"#)
    static let metadataRegex = try! NSRegularExpression(pattern: #"\s*\[[A-Za-z-]+:\s*[^\]]+\]"#)
    static let displayMetadataRegex = try! NSRegularExpression(
        pattern: #"\s*\[(status:\s*(active|scheduled|completed)|date:\s*\d{4}-\d{2}-\d{2}|time:\s*[^\]]*|rolled:\s*(\d+|true|false)|priority:\s*[^\]]*|estimate:\s*[^\]]*|spent:\s*[^\]]*|deadline:\s*[^\]]*|timezone:\s*[^\]]*|repeat:\s*[^\]]*|repeat-anchor:\s*[^\]]*|completed-at:\s*[^\]]*)\]"#,
        options: [.caseInsensitive]
    )

    struct CompactedContext: Equatable, Sendable {
        let projectTitle: String
        let activeLines: [String]
        let flaggedLines: [String]
        let droppedArchiveCount: Int
        let droppedCount: Int

        init(
            projectTitle: String,
            activeLines: [String],
            flaggedLines: [String],
            droppedArchiveCount: Int,
            droppedCount: Int = 0
        ) {
            self.projectTitle = projectTitle
            self.activeLines = activeLines
            self.flaggedLines = flaggedLines
            self.droppedArchiveCount = droppedArchiveCount
            self.droppedCount = droppedCount
        }
    }

    func parseTaskLine(
        rawLine: String,
        fileURL: URL,
        lineNumber: Int,
        fileModificationDate: Date?,
        projectTitle: String,
        isGeneralTask: Bool
    ) -> TaskItem? {
        guard match(in: rawLine, regex: checkboxRegex) != nil else { return nil }
        guard let isCompleted = MarkdownCheckbox.completionState(in: rawLine) else { return nil }
        let explicitStatus = parseStatus(from: rawLine)
        let parsedDate = parseDate(from: rawLine)
        let parsedTime = parseTime(from: rawLine)
        let parsedRolled = parseRolled(from: rawLine)
        let parsedPriority = parsePriority(from: rawLine)
        let parsedEstimate = parseEstimate(from: rawLine)
        let parsedSpent = parseSpent(from: rawLine)
        let parsedDeadline = parseDeadline(from: rawLine)
        let parsedTimeZone = parseTimeZone(from: rawLine)
        let parsedRecurrence = parseRecurrence(from: rawLine)
        let parsedAnchor = parseRecurrenceAnchor(from: rawLine)
        let parsedCompletedAt = parseCompletedAt(from: rawLine)
        let parsedTags = parseTags(from: rawLine)
        let parsedLinks = parseLinks(from: rawLine)

        var warnings: [TaskFormatWarning] = []
        if parsedDate.token != nil, parsedDate.value == nil {
            warnings.append(.invalidDate)
        }
        if parsedTime.token != nil, parsedTime.value == nil {
            warnings.append(.invalidTime)
        }
        if parsedRolled.token != nil, parsedRolled.count == nil, parsedRolled.isRolled == nil {
            warnings.append(.invalidRolled)
        }
        if parsedPriority.token != nil, parsedPriority.value == nil {
            warnings.append(.invalidPriority)
        }
        if parsedEstimate.token != nil, parsedEstimate.value == nil {
            warnings.append(.invalidEstimate)
        }
        if parsedSpent.token != nil, parsedSpent.value == nil {
            warnings.append(.invalidSpent)
        }
        if parsedDeadline.token != nil, parsedDeadline.value == nil { warnings.append(.invalidDeadline) }
        if parsedTimeZone.token != nil, parsedTimeZone.value == nil { warnings.append(.invalidTimeZone) }
        if parsedAnchor.token != nil, parsedAnchor.value == nil { warnings.append(.invalidRecurrenceAnchor) }
        if parsedCompletedAt.token != nil, parsedCompletedAt.value == nil { warnings.append(.invalidCompletedAt) }
        if let explicitStatus,
           (isCompleted && explicitStatus != .completed)
            || (!isCompleted && explicitStatus == .completed) {
            warnings.append(.completionMismatch)
        }
        let hasInvalidDSTStart = !isValidScheduledLocalStart(
            date: parsedDate.value,
            block: parsedTime.block,
            timeZoneIdentifier: parsedTimeZone.value
        )
        if hasInvalidDSTStart, !warnings.contains(.invalidTime) { warnings.append(.invalidTime) }

        let effectiveStatus: TaskLifecycleStatus
        if isCompleted {
            effectiveStatus = .completed
        } else if !warnings.isEmpty {
            effectiveStatus = .active
        } else {
            effectiveStatus = explicitStatus ?? .active
        }

        let scheduledDate = parsedDate.value
        let scheduledTimeWindow = hasInvalidDSTStart ? nil : parsedTime.value
        let scheduledTimeBlock = hasInvalidDSTStart ? nil : parsedTime.block
        let persistedStableID = stableID(from: rawLine)
        let taskID = persistedStableID ?? "\(fileURL.path)#\(lineNumber)"

        let task = TaskItem(
            id: taskID,
            stableID: persistedStableID,
            rawLine: rawLine,
            displayDescription: rawLine.displayLineWithoutMetadata,
            projectTitle: projectTitle,
            sourceFileURL: fileURL,
            sourceLineNumber: lineNumber,
            sourceLineHash: rawLine.sha256Digest,
            sourceFileModificationDate: fileModificationDate,
            isCompletedCheckbox: isCompleted,
            explicitStatus: explicitStatus,
            effectiveStatus: effectiveStatus,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: scheduledTimeWindow,
            scheduledTimeBlock: scheduledTimeBlock,
            rolledCount: parsedRolled.count,
            isRolled: parsedRolled.isRolled ?? (parsedRolled.count != nil),
            priority: parsedPriority.value,
            estimate: parsedEstimate.value,
            spent: parsedSpent.value,
            warnings: warnings,
            isGeneralTask: isGeneralTask,
            recurrence: parsedRecurrence,
            tags: parsedTags,
            links: parsedLinks,
            deadline: parsedDeadline.value,
            timeZoneIdentifier: parsedTimeZone.value,
            recurrenceAnchor: parsedAnchor.value ?? .scheduled,
            completedAt: parsedCompletedAt.value
        )
        return task
    }

    func sanitizedCheckboxLine(from rawLine: String) -> String? {
        sanitizedTaskLine(from: rawLine, stableID: stableID(from: rawLine) ?? UUID().uuidString)
    }

    func sanitizedTaskLine(from rawLine: String, stableID: String) -> String? {
        guard match(in: rawLine, regex: checkboxRegex) != nil else { return nil }
        let (lineWithoutBlockID, blockID) = removingTrailingBlockID(from: rawLine)
        var lineWithStatus = lineWithoutBlockID.normalizedTaskLine
        let checkboxCompleted = MarkdownCheckbox.completionState(in: lineWithStatus) == true
        let parsedStatus = parseStatus(from: lineWithStatus)
        let needsStatusRepair = parsedStatus == nil
            || (checkboxCompleted && parsedStatus != .completed)
            || (!checkboxCompleted && parsedStatus == .completed)
        if needsStatusRepair {
            let expectedStatus: TaskLifecycleStatus = checkboxCompleted ? .completed : .active
            lineWithStatus = upsertingToken(named: "status", value: expectedStatus.rawValue, in: lineWithStatus)
        }
        for token in invalidMetadataTokenNames(in: lineWithStatus) {
            lineWithStatus = removingToken(named: token, in: lineWithStatus)
        }
        let withoutIDs = Self.removingStableIDMarkers(in: lineWithStatus).normalizedTaskLine
        let sanitized = "\(withoutIDs) <!-- id: \(stableID) -->".normalizedTaskLine
        return appendingTrailingBlockID(blockID, to: sanitized)
    }

    private func invalidMetadataTokenNames(in line: String) -> [String] {
        var invalid: [String] = []
        let date = parseDate(from: line)
        if date.token != nil, date.value == nil { invalid.append("date") }
        let time = parseTime(from: line)
        if time.token != nil, time.value == nil { invalid.append("time") }
        let rolled = parseRolled(from: line)
        if rolled.token != nil, rolled.count == nil, rolled.isRolled == nil { invalid.append("rolled") }
        let priority = parsePriority(from: line)
        if priority.token != nil, priority.value == nil { invalid.append("priority") }
        let estimate = parseEstimate(from: line)
        if estimate.token != nil, estimate.value == nil { invalid.append("estimate") }
        let spent = parseSpent(from: line)
        if spent.token != nil, spent.value == nil { invalid.append("spent") }
        let deadline = parseDeadline(from: line)
        if deadline.token != nil, deadline.value == nil { invalid.append("deadline") }
        let timeZone = parseTimeZone(from: line)
        if timeZone.token != nil, timeZone.value == nil { invalid.append("timezone") }
        let anchor = parseRecurrenceAnchor(from: line)
        if anchor.token != nil, anchor.value == nil { invalid.append("repeat-anchor") }
        let completedAt = parseCompletedAt(from: line)
        if completedAt.token != nil, completedAt.value == nil { invalid.append("completed-at") }
        return invalid
    }

    func generalTransferLine(from rawLine: String) -> String? {
        guard match(in: rawLine, regex: checkboxRegex) != nil else { return nil }
        return sanitizedCheckboxLine(from: rawLine) ?? rawLine.normalizedTaskLine
    }

    func removingToken(named tokenName: String, in rawLine: String) -> String {
        let (lineWithoutBlockID, blockID) = removingTrailingBlockID(from: rawLine)
        let regex = try! NSRegularExpression(pattern: #"\s*\[\#(tokenName):\s*[^\]]+\]"#)
        return appendingTrailingBlockID(blockID, to: Self.replacing(regex: regex, in: lineWithoutBlockID, with: "").normalizedTaskLine)
    }

    func upsertingToken(named tokenName: String, value: String, in rawLine: String) -> String {
        let (lineWithoutBlockID, blockID) = removingTrailingBlockID(from: rawLine)
        let token = "[\(tokenName): \(value)]"
        let regex = try! NSRegularExpression(pattern: #"\[\#(tokenName):\s*[^\]]+\]"#)
        let lineWithoutExistingToken = Self.replacing(regex: regex, in: lineWithoutBlockID, with: "").normalizedTaskLine
        let updated = insertingTokenBeforeStableID(token, in: lineWithoutExistingToken)
        return appendingTrailingBlockID(blockID, to: updated)
    }

    func settingCompletion(
        _ isCompleted: Bool,
        status: TaskLifecycleStatus,
        in rawLine: String
    ) throws -> String {
        guard isCompleted == (status == .completed) else {
            throw MarkdownCheckboxMutationError.completionInvariantFailed
        }
        let checkboxUpdatedLine = try MarkdownCheckbox.rewriting(rawLine, completed: isCompleted)
        let statusUpdatedLine = upsertingTokenPreservingFormatting(
            named: "status",
            value: status.rawValue,
            in: checkboxUpdatedLine
        )

        guard
            MarkdownCheckbox.completionState(in: statusUpdatedLine) == isCompleted,
            parseStatus(from: statusUpdatedLine) == status
        else {
            throw MarkdownCheckboxMutationError.completionInvariantFailed
        }
        return statusUpdatedLine
    }

    func upsertingTokenPreservingFormatting(
        named tokenName: String,
        value: String,
        in rawLine: String
    ) -> String {
        let token = "[\(tokenName): \(value)]"
        let regex = try! NSRegularExpression(
            pattern: #"\[\#(tokenName):\s*[^\]]+\]"#,
            options: [.caseInsensitive]
        )
        if regex.firstMatch(in: rawLine, range: rawLine.nsRange) != nil {
            return Self.replacing(regex: regex, in: rawLine, with: token)
        }
        return insertingMetadataTokenPreservingFormatting(token, into: rawLine)
    }

    func compactedContext(
        for projectTitle: String,
        rawLines: [String],
        referencedDates: Set<String> = [],
        referencedKeywords: Set<String> = []
    ) -> CompactedContext {
        let now = Date()
        let fileURL = URL(fileURLWithPath: "/Next/\(projectTitle).tasks.md")
        var activeCandidates: [(line: String, isFlaggedEligible: Bool)] = []
        var flaggedLines: [String] = []
        var droppedArchiveCount = 0

        for (index, rawLine) in rawLines.enumerated() {
            guard let task = parseTaskLine(
                rawLine: rawLine,
                fileURL: fileURL,
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: projectTitle,
                isGeneralTask: false
            ) else {
                continue
            }

            let denseLine = densifiedContextLine(from: task)
            let explicitlyReferenced = isExplicitlyReferenced(
                task: task,
                denseLine: denseLine,
                referencedDates: referencedDates,
                referencedKeywords: referencedKeywords
            )

            if isArchivedCompletedTask(task, now: now), !explicitlyReferenced {
                droppedArchiveCount += 1
                continue
            }

            let isFlaggedEligible = explicitlyReferenced || isDueTodayOrEarlier(task, now: now)
            activeCandidates.append((denseLine, isFlaggedEligible))

            if isFlaggedEligible {
                flaggedLines.append(denseLine)
            }
        }

        let maximumActiveLineCount = 100
        let activeLines: [String]
        if activeCandidates.count > maximumActiveLineCount {
            let prioritizedIndices = activeCandidates.indices.filter {
                activeCandidates[$0].isFlaggedEligible
            }
            let ordinaryIndices = activeCandidates.indices.filter {
                !activeCandidates[$0].isFlaggedEligible
            }
            let retainedIndices = Set(
                (prioritizedIndices + ordinaryIndices).prefix(maximumActiveLineCount)
            )
            activeLines = activeCandidates.indices.compactMap { index in
                retainedIndices.contains(index) ? activeCandidates[index].line : nil
            }
        } else {
            activeLines = activeCandidates.map(\.line)
        }
        let droppedCount = activeCandidates.count - activeLines.count

        return CompactedContext(
            projectTitle: projectTitle,
            activeLines: activeLines,
            flaggedLines: flaggedLines,
            droppedArchiveCount: droppedArchiveCount,
            droppedCount: droppedCount
        )
    }

    private func parseStatus(from rawLine: String) -> TaskLifecycleStatus? {
        guard let match = match(in: rawLine, regex: statusRegex) else { return nil }
        return TaskLifecycleStatus(rawValue: value(for: match, in: rawLine, at: 1).lowercased())
    }

    func stableID(from rawLine: String) -> String? {
        guard let candidate = Self.stableIDCandidate(in: rawLine) else { return nil }
        return UUID(uuidString: candidate)?.uuidString.lowercased()
    }

    private func removingTrailingBlockID(from rawLine: String) -> (String, String?) {
        let normalizedLine = rawLine.normalizedTaskLine
        guard
            let separatorIndex = normalizedLine.lastIndex(of: " "),
            separatorIndex < normalizedLine.index(before: normalizedLine.endIndex)
        else {
            return (normalizedLine, nil)
        }

        let blockID = String(normalizedLine[normalizedLine.index(after: separatorIndex)...])
        let identifier = blockID.dropFirst()
        guard
            blockID.first == "^",
            !identifier.isEmpty,
            identifier.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
        else {
            return (normalizedLine, nil)
        }
        return (String(normalizedLine[..<separatorIndex]).normalizedTaskLine, blockID)
    }

    private func appendingTrailingBlockID(_ blockID: String?, to rawLine: String) -> String {
        guard let blockID else { return rawLine.normalizedTaskLine }
        return "\(rawLine.normalizedTaskLine) \(blockID)"
    }

    private func parseRecurrence(from rawLine: String) -> RecurrenceFrequency? {
        guard let match = match(in: rawLine, regex: Self.recurrenceRegex) else { return nil }
        let token = value(for: match, in: rawLine, at: 1)
        return RecurrenceFrequency(tokenValue: token)
    }

    private func parseDeadline(from rawLine: String) -> (token: String?, value: String?) {
        guard let match = match(in: rawLine, regex: Self.deadlineRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()
        guard token.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
              Self.isoDateFormatter.date(from: token) != nil else { return (token, nil) }
        return (token, token)
    }

    private func parseTimeZone(from rawLine: String) -> (token: String?, value: String?) {
        guard let match = match(in: rawLine, regex: Self.timeZoneRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()
        return (token, TimeZone(identifier: token) == nil ? nil : token)
    }

    private func parseRecurrenceAnchor(from rawLine: String) -> (token: String?, value: RecurrenceAnchor?) {
        guard let match = match(in: rawLine, regex: Self.recurrenceAnchorRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace().lowercased()
        return (token, RecurrenceAnchor(rawValue: token))
    }

    private func parseCompletedAt(from rawLine: String) -> (token: String?, value: Date?) {
        guard let match = match(in: rawLine, regex: Self.completedAtRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()
        return (token, ISO8601DateFormatter().date(from: token))
    }

    private func isValidScheduledLocalStart(
        date: String?,
        block: TimeIntervalBlock?,
        timeZoneIdentifier: String?
    ) -> Bool {
        guard let date, let block, let timeZoneIdentifier,
              let timeZone = TimeZone(identifier: timeZoneIdentifier) else { return true }
        let pieces = date.split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(
            calendar: calendar,
            timeZone: timeZone,
            year: pieces[0], month: pieces[1], day: pieces[2],
            hour: block.startHour, minute: block.startMinute
        )
        guard let resolved = calendar.date(from: components) else { return false }
        let roundTrip = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: resolved)
        return roundTrip.year == pieces[0] && roundTrip.month == pieces[1] && roundTrip.day == pieces[2]
            && roundTrip.hour == block.startHour && roundTrip.minute == block.startMinute
    }

    private func parseTags(from rawLine: String) -> [String] {
        let matches = Self.tagRegex.matches(in: rawLine, range: NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine))
        return matches.compactMap { match in
            guard let range = Range(match.range(at: 2), in: rawLine) else { return nil }
            return String(rawLine[range])
        }
    }

    private func parseLinks(from rawLine: String) -> [URL] {
        let matches = Self.linkRegex.matches(in: rawLine, range: NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine))
        return matches.compactMap { match in
            guard let range = Range(match.range(at: 2), in: rawLine) else { return nil }
            return URL(string: String(rawLine[range]))
        }
    }

    private func parseDate(from rawLine: String) -> (token: String?, value: String?) {
        guard let match = match(in: rawLine, regex: dateRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()

        guard token.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return (token, nil)
        }

        return Self.isoDateFormatter.date(from: token) == nil ? (token, nil) : (token, token)
    }

    private func parseTime(from rawLine: String) -> (token: String?, value: String?, block: TimeIntervalBlock?) {
        guard let match = match(in: rawLine, regex: timeRegex) else { return (nil, nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()

        if let start = minutesSinceMidnight(for: token) {
            let block = TimeIntervalBlock(rawValue: token)
            return (token, timeWindowString(start: start, end: start + block.durationInMinutes), block)
        }

        let components = token.components(separatedBy: "-")
        if
            components.count == 2,
            let start = minutesSinceMidnight(for: components[0].normalizedWhitespace()),
            let end = minutesSinceMidnight(
                for: components[1].normalizedWhitespace(),
                allowsDayBoundary: true
            ),
            start < end
        {
            let block = TimeIntervalBlock(rawValue: token)
            return (token, timeWindowString(start: start, end: end), block)
        }

        return (token, nil, nil)
    }

    private func parseRolled(from rawLine: String) -> (token: String?, count: Int?, isRolled: Bool?) {
        guard let match = match(in: rawLine, regex: rolledRegex) else { return (nil, nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()
        if let count = Int(token), count >= 0 {
            return (token, count, count > 0)
        }

        switch token.lowercased() {
        case "true":
            return (token, nil, true)
        case "false":
            return (token, nil, false)
        default:
            return (token, nil, nil)
        }
    }

    private func parsePriority(from rawLine: String) -> (token: String?, value: TaskPriority?) {
        guard let match = match(in: rawLine, regex: priorityRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()
        return (token, TaskPriority(tokenValue: token))
    }

    private func parseEstimate(from rawLine: String) -> (token: String?, value: TimeInterval?) {
        guard let match = match(in: rawLine, regex: estimateRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace().lowercased()
        guard let match = token.wholeMatch(of: /(?:(\d+)h)?(?:(\d+)m)?/) else { return (token, nil) }
        let hours = match.1.flatMap { Int($0) } ?? 0
        let minutes = match.2.flatMap { Int($0) } ?? 0
        guard (hours > 0 || minutes > 0), minutes < 60 else { return (token, nil) }
        return (token, TimeInterval((hours * 60 + minutes) * 60))
    }

    private func parseSpent(from rawLine: String) -> (token: String?, value: TimeInterval?) {
        guard let match = match(in: rawLine, regex: Self.spentRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace().lowercased()
        guard let match = token.wholeMatch(of: /(?:(\d+)h)?(?:(\d+)m)?/) else { return (token, nil) }
        let hours = match.1.flatMap { Int($0) } ?? 0
        let minutes = match.2.flatMap { Int($0) } ?? 0
        guard (hours > 0 || minutes > 0), minutes < 60 else { return (token, nil) }
        return (token, TimeInterval((hours * 60 + minutes) * 60))
    }

    private func insertingTokenBeforeStableID(_ token: String, in line: String) -> String {
        guard let marker = Self.stableIDMarker(in: line) else {
            return "\(line.normalizedTaskLine) \(token)".normalizedTaskLine
        }
        let prefix = String(line[..<marker.range.lowerBound]).normalizedTaskLine
        let stableID = String(line[marker.range]).normalizedWhitespace()
        let suffix = String(line[marker.range.upperBound...]).normalizedWhitespace()
        return [prefix, token, stableID, suffix]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .normalizedTaskLine
    }

    private func insertingMetadataTokenPreservingFormatting(_ token: String, into line: String) -> String {
        let insertionIndex: String.Index
        if let marker = Self.stableIDMarker(in: line) {
            insertionIndex = marker.range.lowerBound
        } else if let blockIDRange = line.range(
            of: #"\s+\^[A-Za-z0-9_-]+\s*$"#,
            options: .regularExpression
        ) {
            insertionIndex = blockIDRange.lowerBound
        } else {
            insertionIndex = line.lastIndex(where: { !$0.isWhitespace })
                .map { line.index(after: $0) } ?? line.startIndex
        }

        let prefix = String(line[..<insertionIndex])
        let suffix = String(line[insertionIndex...])
        let leadingSeparator = prefix.last.map { $0.isWhitespace ? "" : " " } ?? ""
        let trailingSeparator = suffix.first.map { $0.isWhitespace ? "" : " " } ?? ""
        return prefix + leadingSeparator + token + trailingSeparator + suffix
    }

    private func minutesSinceMidnight(for token: String, allowsDayBoundary: Bool = false) -> Int? {
        let pieces = token.normalizedWhitespace().components(separatedBy: ":")
        guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]) else { return nil }
        if allowsDayBoundary, hour == 24, minute == 0 {
            return 24 * 60
        }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour * 60) + minute
    }

    private func timeWindowString(start: Int, end: Int) -> String {
        "\(timeString(totalMinutes: start))-\(timeString(totalMinutes: min(end, 24 * 60)))"
    }

    private func timeString(totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }

    private func densifiedContextLine(from task: TaskItem) -> String {
        guard let match = match(in: task.rawLine, regex: checkboxRegex) else {
            return task.rawLine.normalizedWhitespace()
        }

        return value(for: match, in: task.rawLine, at: 2).normalizedWhitespace()
    }

    private func isArchivedCompletedTask(_ task: TaskItem, now: Date) -> Bool {
        guard task.isCompleted else { return false }
        guard let scheduledDate = task.scheduledDate, let date = contextDateFormatter.date(from: scheduledDate) else {
            return false
        }

        return now.timeIntervalSince(date) > Double(30 * 24 * 60 * 60)
    }

    private func isDueTodayOrEarlier(_ task: TaskItem, now: Date) -> Bool {
        guard let scheduledDate = task.scheduledDate, let date = contextDateFormatter.date(from: scheduledDate) else {
            return false
        }

        return contextCalendar.startOfDay(for: date) <= contextCalendar.startOfDay(for: now)
    }

    private func isExplicitlyReferenced(
        task: TaskItem,
        denseLine: String,
        referencedDates: Set<String>,
        referencedKeywords: Set<String>
    ) -> Bool {
        if let scheduledDate = task.scheduledDate, referencedDates.contains(scheduledDate) {
            return true
        }

        if referencedDates.contains(where: { !$0.isEmpty && task.rawLine.contains($0) }) {
            return true
        }

        return referencedKeywords.contains { keyword in
            let normalizedKeyword = keyword.normalizedWhitespace()
            guard !normalizedKeyword.isEmpty else { return false }
            return task.rawLine.localizedCaseInsensitiveContains(normalizedKeyword) ||
                denseLine.localizedCaseInsensitiveContains(normalizedKeyword)
        }
    }

    // Cached ISO-date formatter used by parseDate() and contextDateFormatter.
    // Allocated once — DateFormatter init costs ~170µs and parseDate is called
    // for every line in every vault file during snapshot loads.
    nonisolated static let isoDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        return f
    }()

    private var contextCalendar: Calendar {
        Calendar(identifier: .gregorian)
    }

    private var contextDateFormatter: DateFormatter {
        Self.isoDateFormatter
    }

    private func match(in source: String, regex: NSRegularExpression) -> NSTextCheckingResult? {
        regex.firstMatch(in: source, range: source.nsRange)
    }

    private func value(for match: NSTextCheckingResult, in source: String, at index: Int) -> String {
        guard
            let range = Range(match.range(at: index), in: source)
        else {
            return ""
        }

        return String(source[range])
    }

    static func replacing(regex: NSRegularExpression, in source: String, with replacement: String) -> String {
        regex.stringByReplacingMatches(in: source, range: source.nsRange, withTemplate: replacement)
    }

    static func stableIDCandidate(in source: String) -> String? {
        stableIDMarker(in: source)?.candidate
    }

    private static func stableIDMarker(
        in source: String
    ) -> (range: Range<String.Index>, candidate: String)? {
        var searchStart = source.startIndex
        while
            let openingRange = source.range(
                of: "<!--",
                options: [.caseInsensitive],
                range: searchStart..<source.endIndex
            ),
            let closingRange = source.range(
                of: "-->",
                range: openingRange.upperBound..<source.endIndex
            )
        {
            let content = source[openingRange.upperBound..<closingRange.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let separatorIndex = content.firstIndex(of: ":") {
                let key = content[..<separatorIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                if key.caseInsensitiveCompare("id") == .orderedSame {
                    let candidate = content[content.index(after: separatorIndex)...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return (
                        openingRange.lowerBound..<closingRange.upperBound,
                        candidate
                    )
                }
            }
            searchStart = closingRange.upperBound
        }
        return nil
    }

    static func removingStableIDMarkers(in source: String) -> String {
        var result = source
        while let marker = stableIDMarker(in: result) {
            result.removeSubrange(marker.range)
        }
        return result
    }
}

nonisolated extension String {
    var displayLineWithoutMetadata: String {
        let withoutMetadata = MarkdownTaskParser.replacing(
            regex: MarkdownTaskParser.displayMetadataRegex,
            in: MarkdownTaskParser.removingStableIDMarkers(in: self),
            with: ""
        )
        return (MarkdownCheckbox.taskBody(in: withoutMetadata) ?? withoutMetadata)
            .normalizedWhitespace()
    }

    var normalizedTaskLine: String {
        let indentation = prefix { $0 == " " || $0 == "\t" }
        let body = dropFirst(indentation.count)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(indentation) + body
    }

    var taskLineWithoutStableID: String {
        MarkdownTaskParser.removingStableIDMarkers(in: self).normalizedTaskLine
    }

    var sha256Digest: String {
        let digest = SHA256.hash(data: Data(utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    var nsRange: NSRange {
        NSRange(startIndex..<endIndex, in: self)
    }

    func normalizedWhitespace() -> String {
        replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Produces a task title suitable for persistence from a conversational request.
/// The original request remains available in the conversation transcript, but is
/// never used as the title of a task or schedule block.
nonisolated enum TaskRequestTitleExtractor {
    static func title(from request: String, suggestedTitle: String? = nil) -> String {
        let normalizedRequest = request.normalizedWhitespace()

        if let explicitTitle = explicitTitle(in: normalizedRequest) {
            return finalizedTitle(explicitTitle)
        }

        if let suggestedTitle {
            let cleanedSuggestion = suggestedTitle.displayLineWithoutMetadata
            if !cleanedSuggestion.isEmpty,
               cleanedSuggestion.caseInsensitiveCompare(normalizedRequest) != .orderedSame,
               !looksLikeRequest(cleanedSuggestion)
            {
                return finalizedTitle(cleanedSuggestion)
            }
        }

        let derivedTitle = removingSchedulingLanguage(from: normalizedRequest)
        if !derivedTitle.isEmpty, !looksLikeRequest(derivedTitle) {
            return finalizedTitle(derivedTitle)
        }

        return isSchedulingRequest(normalizedRequest) ? "Untitled event" : "Untitled task"
    }

    static func taskLine(title: String, preservingMetadataFrom sourceLine: String) -> String {
        let metadata = MarkdownTaskParser.metadataRegex.matches(
            in: sourceLine,
            options: [],
            range: sourceLine.nsRange
        ).compactMap { match -> String? in
            guard let range = Range(match.range, in: sourceLine) else { return nil }
            return String(sourceLine[range]).normalizedWhitespace()
        }

        var line = "- [ ] \(finalizedTitle(title))"
        if !metadata.isEmpty {
            line += " " + metadata.joined(separator: " ")
        }
        if !metadata.contains(where: { $0.localizedCaseInsensitiveContains("[status:") }) {
            line += " [status: active]"
        }
        return line.normalizedTaskLine
    }

    private static func explicitTitle(in request: String) -> String? {
        let pattern = #"(?i)\b(?:called|named|titled)\s+[\"']?(.+?)[\"']?(?=\s*(?:\b(?:today|tomorrow|tonight|from|between|at|on)\b|[,.!?]|$))"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: request, range: request.nsRange),
              let range = Range(match.range(at: 1), in: request)
        else {
            return nil
        }

        let title = String(request[range])
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"'.,!?"))
            .normalizedWhitespace()
        return title.isEmpty ? nil : title
    }

    private static func removingSchedulingLanguage(from request: String) -> String {
        var title = request
        title = title.replacingOccurrences(
            of: #"(?i)^\s*(?:(?:can|could|would)\s+you\s+|please\s+)*(?:schedule|add|create|plan|set\s+up|make)\s+"#,
            with: "",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)^(?:an?\s+)?(?:event|task|appointment|reminder)(?:\s+(?:to|for))?\s*"#,
            with: "",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\s+\b(?:today|tomorrow|tonight|this\s+(?:morning|afternoon|evening)|next\s+\w+|on\s+\d{4}-\d{2}-\d{2})\b.*$"#,
            with: "",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\s+\b(?:from|between|at)\s+\d{1,2}(?::\d{2})?\s*(?:am|pm)?(?:\s*(?:-|to|and)\s*\d{1,2}(?::\d{2})?\s*(?:am|pm)?)?.*$"#,
            with: "",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\s+\b\d{1,2}(?::\d{2})?\s*(?:am|pm)\b.*$"#,
            with: "",
            options: .regularExpression
        )
        return title.trimmingCharacters(in: CharacterSet(charactersIn: " \"'.,!?"))
            .normalizedWhitespace()
    }

    private static func looksLikeRequest(_ value: String) -> Bool {
        value.range(
            of: #"(?i)\b(?:can|could|would)\s+you\b|\b(?:schedule|add|create|plan|set\s+up)\b.*\b(?:tomorrow|today|from|at)\b"#,
            options: .regularExpression
        ) != nil
    }

    private static func isSchedulingRequest(_ value: String) -> Bool {
        value.range(of: #"(?i)\b(?:schedule|event|appointment|calendar)\b"#, options: .regularExpression) != nil
    }

    private static func finalizedTitle(_ value: String) -> String {
        let trimmed = value
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"'.,!?"))
            .normalizedWhitespace()
        guard let first = trimmed.first else { return "Untitled task" }
        return String(first).uppercased() + String(trimmed.dropFirst().prefix(79))
    }
}
