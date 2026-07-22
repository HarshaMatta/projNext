import Foundation

/// Chooses a Keychain-backed cloud client when one is configured, otherwise keeps all parsing local.
nonisolated struct AIRouter: AIProviding {
    enum ExecutionMode: Equatable, Sendable {
        case local
        case cloud(AIProvider)
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        guard let client = try? AIServiceFactory.activeClient() else {
            return try await MockAIProvider().generateResponse(for: messages, context: context)
        }

        let userPrompt = messages.last(where: { $0.sender == .user })?.text
            ?? messages.last?.text
            ?? ""
        do {
            let response = try await client.generateResponse(
                prompt: cloudPrompt(for: userPrompt, context: context)
            )
            return try structuredProposal(from: response, originalPrompt: userPrompt)
        } catch {
            // A configured provider should never leave the conversation stuck. Network,
            // authentication, and decoding failures all retain a useful local path.
            return try await MockAIProvider().generateResponse(for: messages, context: context)
        }
    }

    static func executionMode() -> ExecutionMode {
        let provider = AIServiceFactory.selectedProvider()
        switch KeychainManager.apiKey(for: provider.keychainKey) {
        case let .success(value) where value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false:
            return .cloud(provider)
        default:
            return .local
        }
    }

    private func cloudPrompt(
        for userPrompt: String,
        context: MarkdownTaskParser.CompactedContext
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        return """
        You are a task scheduling parser. Today is \(formatter.string(from: .now)).
        Return ONLY one JSON object with exactly these fields:
        {"title":"short clean action name","date":"YYYY-MM-DD or null","time":"HH:mm-HH:mm or null","project":"project name or General","status":"scheduled or active"}

        Rules:
        - title must be a short clean action name, never a copy of the user's sentence.
        - resolve relative dates against today's date.
        - use 24-hour time only when the user specifies a time.
        - status is "scheduled" only when both date and time are present; otherwise "active".
        - project defaults to "General".

        Workspace context:
        \(context.flaggedLines.joined(separator: "\n"))

        User request:
        \(userPrompt)
        """
    }

    private func structuredProposal(from response: String, originalPrompt: String) throws -> AIProviderResponse {
        let decoded = try JSONDecoder().decode(StructuredTask.self, from: Data(jsonObject(from: response).utf8))
        let title = TaskRequestTitleExtractor.title(from: originalPrompt, suggestedTitle: decoded.title)
        let date = validDate(decoded.date)
        let time = validTime(decoded.time)
        let status = date != nil && time != nil ? "scheduled" : "active"
        let project = decoded.project?.normalizedWhitespace().isEmpty == false
            ? decoded.project!.normalizedWhitespace()
            : "General"

        var taskLine = "- [ ] \(title) [status: \(status)]"
        if let date { taskLine += " [date: \(date)]" }
        if let time { taskLine += " [time: \(time)]" }

        return .proposal(
            AITaskProposal(
                id: UUID(),
                displayText: title,
                proposedTaskLine: taskLine,
                preferredProjectTitle: project
            )
        )
    }

    private func jsonObject(from response: String) -> String {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed
            .replacingOccurrences(of: "```json", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func validDate(_ value: String?) -> String? {
        guard let value, value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: value) == nil ? nil : value
    }

    private func validTime(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let components = value.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 2,
              let start = minutesSinceMidnight(String(components[0]), allowsDayBoundary: false),
              let parsedEnd = minutesSinceMidnight(String(components[1]), allowsDayBoundary: true)
        else {
            return nil
        }

        if parsedEnd > start {
            return "\(timeString(start))-\(timeString(parsedEnd))"
        }

        // Some providers echo a single time as an equal range. Normalize it to a real
        // one-hour block when it fits in the same day instead of persisting 15:00-15:00.
        guard parsedEnd == start, start + 60 <= 24 * 60 else { return nil }
        return "\(timeString(start))-\(timeString(start + 60))"
    }

    private func minutesSinceMidnight(_ value: String, allowsDayBoundary: Bool) -> Int? {
        let pieces = value.normalizedWhitespace().split(separator: ":", omittingEmptySubsequences: false)
        guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]) else {
            return nil
        }
        if allowsDayBoundary, hour == 24, minute == 0 {
            return 24 * 60
        }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour * 60) + minute
    }

    private func timeString(_ totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }
}

nonisolated private struct StructuredTask: Decodable {
    let title: String
    let date: String?
    let time: String?
    let project: String?
    let status: String?
}
