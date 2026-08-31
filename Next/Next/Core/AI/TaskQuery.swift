import Foundation

nonisolated enum ResolvedTaskScope: Codable, Hashable, Sendable {
    case allProjects
    case project(String)

    var projectTitle: String? {
        guard case let .project(title) = self else { return nil }
        return title
    }

    var displayName: String {
        switch self {
        case .allProjects: "all projects"
        case let .project(title): title
        }
    }
}

nonisolated struct TaskQuery: Sendable {
    let projectTitle: String?
    let status: TaskLifecycleStatus?
    let dateRange: DateInterval?
    let scheduled: Bool?
    let limit: Int?

    init(
        projectTitle: String? = nil,
        status: TaskLifecycleStatus? = nil,
        dateRange: DateInterval? = nil,
        scheduled: Bool? = nil,
        limit: Int? = nil
    ) {
        self.projectTitle = projectTitle?.normalizedWhitespace()
        self.status = status
        self.dateRange = dateRange
        self.scheduled = scheduled
        self.limit = limit.map { max(0, $0) }
    }
}

nonisolated enum TaskQueryExecutor {
    static func query(_ tasks: [TaskItem], matching query: TaskQuery) -> [TaskItem] {
        let filtered = tasks.filter { task in
            if let projectTitle = query.projectTitle,
               task.projectTitle.normalizedWhitespace().caseInsensitiveCompare(projectTitle) != .orderedSame {
                return false
            }

            if let status = query.status {
                if status == .completed {
                    guard task.isCompletedCheckbox, task.effectiveStatus == .completed else { return false }
                } else if task.isCompletedCheckbox || task.effectiveStatus != status {
                    return false
                }
            }

            if let scheduled = query.scheduled,
               (task.scheduledTimeWindow != nil) != scheduled {
                return false
            }

            if let dateRange = query.dateRange {
                guard let scheduledDate = task.scheduledDate,
                      let date = date(fromISODate: scheduledDate),
                      date >= dateRange.start,
                      date < dateRange.end else {
                    return false
                }
            }

            return true
        }

        guard let limit = query.limit else { return filtered }
        return Array(filtered.prefix(limit))
    }

    private static func date(fromISODate value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }
}

nonisolated enum BatchScopeResolution: Equatable, Sendable {
    case resolved(scope: ResolvedTaskScope, requestedCount: Int?)
    case unknownProject(String)
    case ambiguousProjects([String])
    case countMismatch(requested: Int, available: Int)
}

nonisolated struct BatchTaskScopeResolver: Sendable {
    func resolve(_ input: String, projectTitles: [String]) -> BatchScopeResolution {
        let normalizedInput = input.normalizedWhitespace()
        let inputTokens = Self.tokens(in: normalizedInput)
        let requestedCount = Self.requestedCount(in: normalizedInput)

        let matches = projectTitles.compactMap { title -> (title: String, tokenCount: Int, characterCount: Int)? in
            let canonicalTitle = title.normalizedWhitespace()
            let projectTokens = Self.tokens(in: canonicalTitle)
            guard !projectTokens.isEmpty,
                  Self.containsContiguous(projectTokens, in: inputTokens) else {
                return nil
            }
            let reservedScopeWords: Set<String> = [
                "all", "everything", "unscheduled", "backlog", "week", "batch", "auto"
            ]
            if projectTokens.count == 1,
               let projectWord = projectTokens.first,
               reservedScopeWords.contains(projectWord),
               !["in", "within", "from"].contains(where: {
                   Self.containsContiguous([$0] + projectTokens, in: inputTokens)
               }) {
                return nil
            }
            return (canonicalTitle, projectTokens.count, canonicalTitle.count)
        }
        let sortedMatches = matches.sorted {
            if $0.tokenCount != $1.tokenCount { return $0.tokenCount > $1.tokenCount }
            if $0.characterCount != $1.characterCount { return $0.characterCount > $1.characterCount }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }

        if let best = sortedMatches.first {
            let equallySpecific = sortedMatches.filter {
                $0.tokenCount == best.tokenCount && $0.characterCount == best.characterCount
            }
            guard equallySpecific.count == 1 else {
                return .ambiguousProjects(equallySpecific.map(\.title))
            }
            return .resolved(scope: .project(best.title), requestedCount: requestedCount)
        }

        if let unknownProject = Self.explicitUnknownProject(in: normalizedInput) {
            return .unknownProject(unknownProject)
        }
        return .resolved(scope: .allProjects, requestedCount: requestedCount)
    }

    func validateCount(_ requestedCount: Int?, available: Int, scope: ResolvedTaskScope) -> BatchScopeResolution {
        guard let requestedCount, available < requestedCount else {
            return .resolved(scope: scope, requestedCount: requestedCount)
        }
        return .countMismatch(requested: requestedCount, available: available)
    }

    private static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10
    ]

    private static func requestedCount(in input: String) -> Int? {
        let numberPattern = #"(\d+|one|two|three|four|five|six|seven|eight|nine|ten)"#
        let nounPattern = #"(?:tasks?|things?|activities?|items?)"#
        let pattern = #"\b"# + numberPattern + #"\s+(?:[A-Za-z-]+\s+){0,3}"# + nounPattern + #"\b"#
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let match = regex.firstMatch(in: input, range: range),
              let numberRange = Range(match.range(at: 1), in: input) else {
            return nil
        }
        let token = String(input[numberRange]).lowercased()
        let value = Int(token) ?? numberWords[token]
        guard let value, value > 0 else { return nil }
        return value
    }

    private static func explicitUnknownProject(in input: String) -> String? {
        let pattern = #"\b(?:in|within|from)\s+([A-Za-z0-9][A-Za-z0-9 &'-]{0,60})$"#
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let match = regex.firstMatch(in: input, range: range),
              let candidateRange = Range(match.range(at: 1), in: input) else {
            return nil
        }
        let candidate = String(input[candidateRange]).normalizedWhitespace()
        let genericTargets: Set<String> = [
            "workspace", "the workspace", "backlog", "the backlog", "week", "the week",
            "today", "tomorrow", "my tasks", "the tasks"
        ]
        guard !genericTargets.contains(candidate.lowercased()) else { return nil }
        return candidate
    }

    private static func tokens(in value: String) -> [String] {
        value.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func containsContiguous(_ needle: [String], in haystack: [String]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        if needle.isEmpty { return true }
        for start in 0...(haystack.count - needle.count) {
            if Array(haystack[start..<(start + needle.count)]) == needle {
                return true
            }
        }
        return false
    }
}
