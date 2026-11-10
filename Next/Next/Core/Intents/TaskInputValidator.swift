import Foundation

struct TaskInputValidator: Sendable {
    private static let gregorianCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        cal.locale = Locale(identifier: "en_US_POSIX")
        return cal
    }()

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = gregorianCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    private static let dateRegex = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)
    private static let timeRegex = try! NSRegularExpression(
        pattern: #"^([01]\d|2[0-3]):[0-5]\d(-(([01]\d|2[0-3]):[0-5]\d|24:00))?$"#
    )
    private static let tagRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{1,50}$"#)
    private static let htmlCommentRegex = try! NSRegularExpression(pattern: #"<!--[\s\S]*?-->"#)
    private static let metadataTokenRegex = try! NSRegularExpression(pattern: #"\[[A-Za-z0-9_-]+:\s*[^\]]*\]"#)

    // MARK: - Title Sanitization

    @discardableResult
    nonisolated static func validateTitle(_ rawTitle: String) throws -> String {
        // 1. Flatten internal newlines (\r\n, \n, \r) into single spaces
        var cleaned = rawTitle
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")

        // 2. Strip ASCII control characters (0x00-0x1F, 0x7F) and null bytes
        cleaned = cleaned.unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) || $0 == " " }
            .map(String.init)
            .joined()

        // 3. Strip HTML comments to prevent stableID spoofing: <!-- id: fake -->
        let commentRange = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        cleaned = htmlCommentRegex.stringByReplacingMatches(
            in: cleaned,
            range: commentRange,
            withTemplate: ""
        )

        // 4. Strip injected metadata tokens to prevent ledger parse confusion
        let tokenRange = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        cleaned = metadataTokenRegex.stringByReplacingMatches(
            in: cleaned,
            range: tokenRange,
            withTemplate: ""
        )

        // 5. Normalize whitespace
        cleaned = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else {
            throw TaskIntentError.invalidTaskTitle
        }

        guard cleaned.count <= 250 else {
            throw TaskIntentError.titleExceedsLengthLimit(count: cleaned.count, maximum: 250)
        }

        return cleaned
    }

    // MARK: - Strict Gregorian Date Validation

    @discardableResult
    nonisolated static func validateDate(_ rawDate: String?) throws -> String? {
        guard let rawDate else { return nil }
        let trimmed = rawDate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard dateRegex.firstMatch(in: trimmed, range: nsRange) != nil else {
            throw TaskIntentError.invalidDate(trimmed)
        }

        let pieces = trimmed.split(separator: "-")
        guard pieces.count == 3,
              let year = Int(pieces[0]),
              let month = Int(pieces[1]),
              let day = Int(pieces[2]),
              (1970...2100).contains(year)
        else {
            throw TaskIntentError.invalidDate(trimmed)
        }

        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.timeZone = TimeZone(secondsFromGMT: 0)

        guard let parsedDate = gregorianCalendar.date(from: components) else {
            throw TaskIntentError.invalidDate(trimmed)
        }

        // Verify that day/month did not roll over (e.g. Feb 30 -> Mar 2, or April 31 -> May 1)
        let verified = gregorianCalendar.dateComponents([.year, .month, .day], from: parsedDate)
        guard verified.year == year, verified.month == month, verified.day == day else {
            throw TaskIntentError.invalidDate(trimmed)
        }

        return trimmed
    }

    // MARK: - Strict Time Window Validation

    @discardableResult
    nonisolated static func validateTimeWindow(_ rawTime: String?) throws -> String? {
        guard let rawTime else { return nil }
        let trimmed = rawTime.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard timeRegex.firstMatch(in: trimmed, range: nsRange) != nil else {
            throw TaskIntentError.invalidTime(trimmed)
        }

        if trimmed.contains("-") {
            let parts = trimmed.split(separator: "-")
            guard parts.count == 2 else {
                throw TaskIntentError.invalidTime(trimmed)
            }
            let startMinutes = try parseMinutesSinceMidnight(String(parts[0]), allowsDayBoundary: false)
            let endMinutes = try parseMinutesSinceMidnight(String(parts[1]), allowsDayBoundary: true)

            guard startMinutes <= endMinutes else {
                throw TaskIntentError.invalidTime(trimmed)
            }
        } else {
            _ = try parseMinutesSinceMidnight(trimmed, allowsDayBoundary: false)
        }

        return trimmed
    }

    private nonisolated static func parseMinutesSinceMidnight(_ token: String, allowsDayBoundary: Bool) throws -> Int {
        let parts = token.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1])
        else {
            throw TaskIntentError.invalidTime(token)
        }

        if allowsDayBoundary && hour == 24 && minute == 0 {
            return 24 * 60
        }

        guard (0..<24).contains(hour), (0..<60).contains(minute) else {
            throw TaskIntentError.invalidTime(token)
        }

        return (hour * 60) + minute
    }

    // MARK: - Priority Validation

    @discardableResult
    nonisolated static func validatePriority(_ rawPriority: String?) throws -> TaskPriority? {
        guard let rawPriority else { return nil }
        let trimmed = rawPriority.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return nil }

        guard let priority = TaskPriority(rawValue: trimmed) else {
            throw TaskIntentError.invalidPriority(rawPriority)
        }

        return priority
    }

    // MARK: - Tags Validation

    @discardableResult
    nonisolated static func validateTags(_ rawTags: [String]?) throws -> [String] {
        guard let rawTags, !rawTags.isEmpty else { return [] }

        var result: [String] = []
        var seen = Set<String>()

        for rawTag in rawTags {
            var tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag.hasPrefix("#") {
                tag.removeFirst()
            }
            guard !tag.isEmpty else { continue }
            guard tag.count <= 50 else {
                throw TaskIntentError.validationFailed("Tag '\(tag)' exceeds 50 characters.")
            }
            let range = NSRange(tag.startIndex..<tag.endIndex, in: tag)
            guard tagRegex.firstMatch(in: tag, range: range) != nil else {
                throw TaskIntentError.invalidTag(tag)
            }
            let lower = tag.lowercased()
            if !seen.contains(lower) {
                seen.insert(lower)
                result.append(tag)
            }
        }

        guard result.count <= 20 else {
            throw TaskIntentError.tooManyTags(count: result.count, maximum: 20)
        }

        return result
    }

    // MARK: - Project Name Validation

    @discardableResult
    nonisolated static func validateProjectName(_ projectName: String?) throws -> String {
        guard let projectName else { return "General" }
        let trimmed = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare("General") == .orderedSame {
            return "General"
        }
        let forbidden = ["/", "\\", "..", ":", "\0"]
        for bad in forbidden {
            guard !trimmed.contains(bad) else {
                throw TaskIntentError.validationFailed("Project name contains invalid characters: '\(trimmed)'")
            }
        }
        guard trimmed.count <= 100 else {
            throw TaskIntentError.validationFailed("Project name exceeds 100 characters.")
        }
        return trimmed
    }
}
