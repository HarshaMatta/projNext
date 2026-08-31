import Foundation

nonisolated enum LocalIntent: Equatable, Sendable {
    case setCompletion(taskTitle: String, isCompleted: Bool)
    case none
}

nonisolated enum AIResponseIntent: Equatable, Sendable {
    case taskExtraction
    case batchSchedule
    case batchComplete
    case batchReopen
    case queryVault
    case conversation
}

nonisolated struct AIWorkflowRoute: Equatable, Sendable {
    let intent: AIResponseIntent
    let requiredCapabilities: Set<ModelCapability>
    let output: ModelOutputContract
}

nonisolated struct IntentRouter: Sendable {
    func resolve(_ input: String, knownTaskTitles: [String]) -> LocalIntent {
        let trimmedInput = input.normalizedWhitespace()
        guard !trimmedInput.isEmpty else { return .none }
        guard !containsJudgmentLanguage(trimmedInput) else { return .none }

        guard let completion = completionCandidate(from: trimmedInput) else {
            return .none
        }

        let matchingTitles = knownTaskTitles.filter {
            $0.normalizedWhitespace().caseInsensitiveCompare(completion.title) == .orderedSame
        }
        guard matchingTitles.count == 1 else { return .none }

        return .setCompletion(taskTitle: matchingTitles[0], isCompleted: completion.isCompleted)
    }

    func responseIntent(for input: String) -> AIResponseIntent {
        let trimmedInput = input.normalizedWhitespace()
        guard !trimmedInput.isEmpty else { return .conversation }

        let lowercasedInput = trimmedInput.lowercased()
        if isVaultQueryIntent(lowercasedInput) {
            return .queryVault
        }
        if isBatchScheduleIntent(lowercasedInput) {
            return .batchSchedule
        }
        if let batchCompletion = batchCompletionIntent(lowercasedInput) {
            return batchCompletion
        }
        if containsCompoundActionCommand(lowercasedInput) {
            return .taskExtraction
        }
        if containsDefinitiveConversationalLanguage(lowercasedInput) {
            return .conversation
        }
        if containsTaskLanguage(lowercasedInput) {
            return .taskExtraction
        }
        if trimmedInput.hasSuffix("?")
            || containsJudgmentLanguage(trimmedInput)
            || containsConversationalLanguage(lowercasedInput)
        {
            return .conversation
        }

        // Default to task extraction so terse inbox-style requests such as
        // "Buy milk" continue to produce proposals.
        return .taskExtraction
    }

    func workflowRoute(for input: String) -> AIWorkflowRoute {
        let intent = responseIntent(for: input)
        switch intent {
        case .taskExtraction:
            return AIWorkflowRoute(
                intent: intent,
                requiredCapabilities: [.structuredOutput],
                output: .structured(name: "task_proposals", schema: ModelRequestFactory.taskProposalSchema)
            )
        case .conversation, .batchSchedule, .batchComplete, .batchReopen, .queryVault:
            return AIWorkflowRoute(intent: intent, requiredCapabilities: [], output: .text)
        }
    }

    private func completionCandidate(from input: String) -> (title: String, isCompleted: Bool)? {
        let patterns: [(String, Bool)] = [
            (#"^mark\s+(.+)\s+done$"#, true),
            (#"^complete\s+(.+)$"#, true),
            (#"^reopen\s+(.+)$"#, false),
            (#"^uncomplete\s+(.+)$"#, false),
            (#"^mark\s+(.+)\s+(?:not done|incomplete)$"#, false)
        ]

        for (pattern, isCompleted) in patterns {
            let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            let range = NSRange(input.startIndex..<input.endIndex, in: input)
            guard let match = regex.firstMatch(in: input, range: range) else { continue }
            guard let titleRange = Range(match.range(at: 1), in: input) else { return nil }
            return (String(input[titleRange]).normalizedWhitespace(), isCompleted)
        }

        return nil
    }

    private func containsJudgmentLanguage(_ input: String) -> Bool {
        let lowercasedInput = input.lowercased()
        let blockedTerms = [
            "should",
            "help",
            "why",
            "priority",
            "prioritize",
            "more important",
            "less important",
            "before",
            "after"
        ]

        return blockedTerms.contains { lowercasedInput.contains($0) }
    }

    private func containsTaskLanguage(_ input: String) -> Bool {
        let taskTerms = [
            "add",
            "create",
            "plan",
            "remind",
            "reschedule",
            "schedule"
        ]
        return containsWholeWord(from: taskTerms, in: input)
    }

    private func containsDefinitiveConversationalLanguage(_ input: String) -> Bool {
        let conversationalPrefixes = [
            "hello",
            "hey",
            "hi",
            "thanks",
            "thank you",
            "explain ",
            "tell me ",
            "what ",
            "when ",
            "where ",
            "which ",
            "who ",
            "whose ",
            "why ",
            "how "
        ]
        return matchesAnyPrefix(conversationalPrefixes, in: input)
    }

    private func containsConversationalLanguage(_ input: String) -> Bool {
        let conversationalPrefixes = [
            "can ",
            "could ",
            "would ",
            "should ",
            "is ",
            "are ",
            "do ",
            "does "
        ]
        return matchesAnyPrefix(conversationalPrefixes, in: input)
    }

    private func matchesAnyPrefix(_ prefixes: [String], in input: String) -> Bool {
        prefixes.contains {
            input == $0.trimmingCharacters(in: .whitespaces) || input.hasPrefix($0)
        }
    }

    private func containsWholeWord(from terms: [String], in input: String) -> Bool {
        let words = Set(
            input.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )
        return terms.contains(where: words.contains)
    }

    private func isBatchScheduleIntent(_ input: String) -> Bool {
        let words = Set(
            input.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )
        let schedulingVerbs: Set<String> = ["schedule", "reschedule", "plan", "organize"]
        guard !words.isDisjoint(with: schedulingVerbs) else { return false }

        let unambiguousScopeCues: Set<String> = [
            "everything", "unscheduled", "backlog", "week", "batch", "auto"
        ]
        if !words.isDisjoint(with: unambiguousScopeCues) {
            return true
        }

        // “all” is a collection scope cue, except when it is part of the
        // single-item adjective “all-day”.
        return words.contains("all") && !input.contains("all-day")
    }

    private func batchCompletionIntent(_ input: String) -> AIResponseIntent? {
        let words = Set(
            input.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
        )
        let isReopen = words.contains("reopen") || words.contains("uncomplete")
            || (words.contains("mark") && (words.contains("incomplete") || input.contains("not done")))
        let isComplete = words.contains("complete") || words.contains("finish")
            || (words.contains("mark") && words.contains("done"))
        guard isReopen || isComplete else { return nil }

        let collectionWords: Set<String> = [
            "all", "everything", "backlog", "batch", "tasks", "things", "activities", "items"
        ]
        guard !words.isDisjoint(with: collectionWords) || containsExplicitTaskCount(input) else {
            return nil
        }
        return isReopen ? .batchReopen : .batchComplete
    }

    private func containsExplicitTaskCount(_ input: String) -> Bool {
        let pattern = #"\b(?:\d+|one|two|three|four|five|six|seven|eight|nine|ten)\s+(?:[a-z-]+\s+){0,3}(?:tasks?|things?|activities?|items?)\b"#
        return input.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func containsCompoundActionCommand(_ input: String) -> Bool {
        let connectors = [" and ", ", also ", " also ", "; "]
        guard connectors.contains(where: input.contains) else { return false }
        let actionTerms = ["add", "create", "remind", "reschedule", "schedule"]
        return containsWholeWord(from: actionTerms, in: input)
    }

    private func isVaultQueryIntent(_ input: String) -> Bool {
        if input.hasPrefix("why ") || input.hasPrefix("how ") || input.hasPrefix("should ") {
            return false
        }
        if input.contains("what would")
            || input.contains(" if ")
            || input.contains("didn't")
            || input.contains("did not")
            || containsCompoundActionCommand(input)
        {
            return false
        }
        if input.contains("overdue") || input.contains("daily standup") || input.contains("standup") {
            return true
        }
        let prefixes = [
            "show tasks", "show me tasks", "show my tasks", "list tasks", "list my tasks",
            "find tasks", "find my tasks", "what did i accomplish"
        ]
        if prefixes.contains(where: { input == $0 || input.hasPrefix($0 + " ") }) {
            return true
        }
        let patterns = [
            #"^what['’]?s on (?:my|the) schedule(?: today)?\??$"#,
            #"^what is on (?:my|the) schedule(?: today)?\??$"#,
            #"^what do i have (?:to do )?(?:today|on (?:my|the) schedule)\??$"#,
            #"^what tasks? (?:do i have|are due)(?: today)?\??$"#,
            #"^what(?:['’]?s| is) due today\??$"#,
            #"^do i have any tasks?(?: due)? today\??$"#
        ]
        return patterns.contains {
            input.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}
