import Foundation

nonisolated struct StructuredTaskPayload: Decodable, Sendable {
    let tasks: [StructuredTaskItem]
}

nonisolated struct StructuredTaskItem: Decodable, Sendable {
    let title: String
    let project: String?
    let date: String?
    let timeWindow: String?
}

nonisolated enum StructuredTaskProposalBuilder {
    static func proposal(
        from payload: StructuredTaskPayload,
        originalPrompt: String
    ) -> AIProviderResponse {
        proposal(from: payload.tasks, originalPrompt: originalPrompt)
    }

    @available(iOS 26.0, macOS 26.0, *)
    static func proposal(
        from batch: AppleGeneratedTaskBatch,
        originalPrompt: String
    ) -> AIProviderResponse {
        proposal(
            from: batch.tasks.map {
                StructuredTaskItem(
                    title: $0.title,
                    project: $0.project,
                    date: $0.date,
                    timeWindow: $0.timeWindow
                )
            },
            originalPrompt: originalPrompt
        )
    }

    private static func proposal(
        from taskItems: [StructuredTaskItem],
        originalPrompt: String
    ) -> AIProviderResponse {
        .proposal(
            AITaskProposal(
                items: taskItems.map {
                    proposalItem(from: $0, originalPrompt: originalPrompt)
                }
            )
        )
    }

    private static func proposalItem(
        from payload: StructuredTaskItem,
        originalPrompt: String
    ) -> AITaskProposalItem {
        let title = TaskRequestTitleExtractor.title(
            from: originalPrompt,
            suggestedTitle: payload.title
        )
        let date = validDate(payload.date)
        let time = validTime(payload.timeWindow)
        let status = date != nil && time != nil ? "scheduled" : "active"
        let normalizedProject = payload.project?.normalizedWhitespace()
        let project = normalizedProject?.isEmpty == false ? normalizedProject : "General"

        var taskLine = "- [ ] \(title) [status: \(status)]"
        if let date { taskLine += " [date: \(date)]" }
        if let time { taskLine += " [time: \(time)]" }

        return AITaskProposalItem(
            id: UUID(),
            displayText: title,
            proposedTaskLine: taskLine,
            preferredProjectTitle: project,
            operation: .create
        )
    }

    private static func validDate(_ value: String?) -> String? {
        guard
            let value,
            value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
        else {
            return nil
        }

        let pieces = value.split(separator: "-", omittingEmptySubsequences: false)
        guard
            pieces.count == 3,
            let year = Int(pieces[0]),
            let month = Int(pieces[1]),
            let day = Int(pieces[2])
        else {
            return nil
        }

        // Use the user's local calendar — vault time strings are naive local strings,
        // not UTC-anchored. Forcing GMT here caused off-by-one day errors for users
        // outside UTC, especially across DST boundaries.
        let calendar = Calendar.current
        let components = DateComponents(
            calendar: calendar,
            year: year,
            month: month,
            day: day
        )
        guard let date = calendar.date(from: components) else { return nil }
        let verified = calendar.dateComponents([.year, .month, .day], from: date)
        guard verified.year == year, verified.month == month, verified.day == day else {
            return nil
        }
        return value
    }

    private static func validTime(_ value: String?) -> String? {
        guard let value else { return nil }
        let components = value.split(separator: "-", omittingEmptySubsequences: false)
        guard
            components.count == 2,
            let start = minutesSinceMidnight(String(components[0]), allowsDayBoundary: false),
            let parsedEnd = minutesSinceMidnight(String(components[1]), allowsDayBoundary: true)
        else {
            return nil
        }

        if parsedEnd > start {
            return "\(timeString(start))-\(timeString(parsedEnd))"
        }

        guard parsedEnd == start, start + 60 <= 24 * 60 else { return nil }
        return "\(timeString(start))-\(timeString(start + 60))"
    }

    private static func minutesSinceMidnight(
        _ value: String,
        allowsDayBoundary: Bool
    ) -> Int? {
        let pieces = value.normalizedWhitespace()
            .split(separator: ":", omittingEmptySubsequences: false)
        guard
            pieces.count == 2,
            let hour = Int(pieces[0]),
            let minute = Int(pieces[1])
        else {
            return nil
        }
        if allowsDayBoundary, hour == 24, minute == 0 {
            return 24 * 60
        }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour * 60) + minute
    }

    private static func timeString(_ totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }
}
