import Foundation

enum LocalIntent: Equatable, Sendable {
    case markComplete(taskTitle: String)
    case none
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
}
