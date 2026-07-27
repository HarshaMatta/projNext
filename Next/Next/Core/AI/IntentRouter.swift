import Foundation

enum LocalIntent: Equatable, Sendable {
    case markComplete(taskTitle: String)
    case none
}

enum AIResponseIntent: Equatable, Sendable {
    case taskExtraction
    case batchSchedule
    case conversation
}

nonisolated struct IntentRouter: Sendable {
    func resolve(_ input: String, knownTaskTitles: [String]) -> LocalIntent {
        let trimmedInput = input.normalizedWhitespace()
        guard !trimmedInput.isEmpty else { return .none }
        guard !containsJudgmentLanguage(trimmedInput) else { return .none }

        guard let candidateTitle = completionCandidateTitle(from: trimmedInput) else {
            return .none
        }

        let matchingTitles = knownTaskTitles.filter { $0 == candidateTitle }
        guard matchingTitles.count == 1 else { return .none }

        return .markComplete(taskTitle: candidateTitle)
    }

    func responseIntent(for input: String) -> AIResponseIntent {
        let trimmedInput = input.normalizedWhitespace()
        guard !trimmedInput.isEmpty else { return .conversation }

        let lowercasedInput = trimmedInput.lowercased()
        if isBatchScheduleIntent(lowercasedInput) {
            return .batchSchedule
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

    private func completionCandidateTitle(from input: String) -> String? {
        let patterns = [
            #"^mark\s+(.+)\s+done$"#,
            #"^complete\s+(.+)$"#
        ]

        for pattern in patterns {
            let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            let range = NSRange(input.startIndex..<input.endIndex, in: input)
            guard let match = regex.firstMatch(in: input, range: range) else { continue }
            guard let titleRange = Range(match.range(at: 1), in: input) else { return nil }
            return String(input[titleRange]).normalizedWhitespace()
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
        let phrases = [
            "plan my week",
            "batch schedule",
            "auto schedule",
            "organize my week",
            "schedule my backlog",
            "schedule week"
        ]
        return phrases.contains { input.contains($0) }
    }
}
