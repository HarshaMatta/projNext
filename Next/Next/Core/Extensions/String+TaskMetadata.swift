import CryptoKit
import Foundation

nonisolated struct MarkdownTaskParser: MarkdownTaskParsing, Sendable {
    private let checkboxRegex = Self.checkboxRegex
    private let statusRegex = Self.statusRegex
    private let dateRegex = Self.dateRegex
    private let timeRegex = Self.timeRegex
    private let rolledRegex = Self.rolledRegex

    static let checkboxRegex = try! NSRegularExpression(pattern: #"^\s*-\s\[( |/|x|X)\]\s*(.*)$"#)
    static let statusRegex = try! NSRegularExpression(pattern: #"\[status:\s*(active|scheduled|completed)\s*\]"#, options: [.caseInsensitive])
    static let dateRegex = try! NSRegularExpression(pattern: #"\[date:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let timeRegex = try! NSRegularExpression(pattern: #"\[time:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let rolledRegex = try! NSRegularExpression(pattern: #"\[rolled:\s*([^\]]*)\]"#, options: [.caseInsensitive])
    static let metadataRegex = try! NSRegularExpression(pattern: #"\s*\[[A-Za-z]+:\s*[^\]]+\]"#)
    static let displayMetadataRegex = try! NSRegularExpression(
        pattern: #"\s*\[(status:\s*(active|scheduled|completed)|date:\s*\d{4}-\d{2}-\d{2}|time:\s*[^\]]*|rolled:\s*(\d+|true|false))\]"#,
        options: [.caseInsensitive]
    )

    struct CompactedContext: Equatable, Sendable {
        let projectTitle: String
        let activeLines: [String]
        let flaggedLines: [String]
        let droppedArchiveCount: Int
    }

    func parseTaskLine(
        rawLine: String,
        fileURL: URL,
        lineNumber: Int,
        fileModificationDate: Date?,
        projectTitle: String,
        isGeneralTask: Bool
    ) -> TaskItem? {
        guard let checkboxMatch = match(in: rawLine, regex: checkboxRegex) else { return nil }

        let isCompleted = value(for: checkboxMatch, in: rawLine, at: 1).lowercased() == "x"
        let explicitStatus = parseStatus(from: rawLine)
        let parsedDate = parseDate(from: rawLine)
        let parsedTime = parseTime(from: rawLine)
        let parsedRolled = parseRolled(from: rawLine)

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

        let effectiveStatus: TaskLifecycleStatus
        if isCompleted {
            effectiveStatus = .completed
        } else if !warnings.isEmpty {
            effectiveStatus = .active
        } else {
            effectiveStatus = explicitStatus ?? .active
        }

        let scheduledDate = warnings.isEmpty ? parsedDate.value : nil
        let scheduledTimeWindow = warnings.isEmpty ? parsedTime.value : nil
        let scheduledTimeBlock = warnings.isEmpty ? parsedTime.block : nil
        let stableID = "\(fileURL.path)#\(lineNumber)"

        return TaskItem(
            id: stableID,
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
            warnings: warnings,
            isGeneralTask: isGeneralTask
        )
    }

    func sanitizedCheckboxLine(from rawLine: String) -> String? {
        guard match(in: rawLine, regex: checkboxRegex) != nil else { return nil }
        guard parseStatus(from: rawLine) == nil else { return nil }
        return upsertingToken(named: "status", value: "active", in: rawLine).normalizedWhitespace()
    }

    func generalTransferLine(from rawLine: String) -> String? {
        guard match(in: rawLine, regex: checkboxRegex) != nil else { return nil }
        return sanitizedCheckboxLine(from: rawLine) ?? rawLine.normalizedWhitespace()
    }

    func removingToken(named tokenName: String, in rawLine: String) -> String {
        let regex = try! NSRegularExpression(pattern: #"\s*\[\#(tokenName):\s*[^\]]+\]"#)
        return Self.replacing(regex: regex, in: rawLine, with: "").normalizedWhitespace()
    }

    func upsertingToken(named tokenName: String, value: String, in rawLine: String) -> String {
        let token = "[\(tokenName): \(value)]"
        let regex = try! NSRegularExpression(pattern: #"\[\#(tokenName):\s*[^\]]+\]"#)
        if regex.firstMatch(in: rawLine, range: rawLine.nsRange) != nil {
            return Self.replacing(regex: regex, in: rawLine, with: token).normalizedWhitespace()
        }

        return "\(rawLine.normalizedWhitespace()) \(token)".normalizedWhitespace()
    }

    func compactedContext(
        for projectTitle: String,
        rawLines: [String],
        referencedDates: Set<String> = [],
        referencedKeywords: Set<String> = []
    ) -> CompactedContext {
        let now = Date()
        let fileURL = URL(fileURLWithPath: "/Next/\(projectTitle).tasks.md")
        var activeLines: [String] = []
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

            activeLines.append(denseLine)

            if explicitlyReferenced || isDueTodayOrEarlier(task, now: now) {
                flaggedLines.append(denseLine)
            }
        }

        return CompactedContext(
            projectTitle: projectTitle,
            activeLines: activeLines,
            flaggedLines: flaggedLines,
            droppedArchiveCount: droppedArchiveCount
        )
    }

    private func parseStatus(from rawLine: String) -> TaskLifecycleStatus? {
        guard let match = match(in: rawLine, regex: statusRegex) else { return nil }
        return TaskLifecycleStatus(rawValue: value(for: match, in: rawLine, at: 1).lowercased())
    }

    private func parseDate(from rawLine: String) -> (token: String?, value: String?) {
        guard let match = match(in: rawLine, regex: dateRegex) else { return (nil, nil) }
        let token = value(for: match, in: rawLine, at: 1).normalizedWhitespace()
        
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        
        guard token.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return (token, nil)
        }

        return formatter.date(from: token) == nil ? (token, nil) : (token, token)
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
            let end = minutesSinceMidnight(for: components[1].normalizedWhitespace()),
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

    private func minutesSinceMidnight(for token: String) -> Int? {
        let pieces = token.normalizedWhitespace().components(separatedBy: ":")
        guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]) else { return nil }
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
        guard task.isCompletedCheckbox || task.effectiveStatus == .completed else { return false }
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

    private var contextCalendar: Calendar {
        Calendar(identifier: .gregorian)
    }

    private var contextDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = contextCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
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
}

nonisolated extension String {
    var displayLineWithoutMetadata: String {
        let withoutMetadata = MarkdownTaskParser.replacing(
            regex: MarkdownTaskParser.displayMetadataRegex,
            in: self,
            with: ""
        )
        return withoutMetadata
            .replacingOccurrences(of: "- [ ]", with: "")
            .replacingOccurrences(of: "- [/]", with: "")
            .replacingOccurrences(of: "- [x]", with: "", options: .caseInsensitive)
            .normalizedWhitespace()
    }

    var normalizedTaskLine: String {
        normalizedWhitespace()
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
