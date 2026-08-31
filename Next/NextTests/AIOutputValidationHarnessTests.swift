import Foundation
import XCTest
#if canImport(FoundationModels)
import FoundationModels
#endif
@testable import Next

/// Release-gated integration harness for the production four-field AI task contract.
///
/// Set `NEXT_QA_LIVE=1` and `OPENAI_API_KEY` to exercise Path A. Set
/// `NEXT_QA_APPLE_LIVE=1` on eligible hardware to exercise Path B. Without either
/// switch the relevant test writes a skipped report and does not contact a model.
final class AIOutputValidationHarnessTests: XCTestCase {
    private let parser = MarkdownTaskParser()
    private let anchor = "Assume today's date is 2026-08-25 (Tuesday).\n\n"

    func testProductionSerializerRoundTripsFourFieldContract() throws {
        let payload = StructuredTaskPayload(tasks: [
            .init(title: "Review API routing", project: "Next", date: "2026-08-28", timeWindow: "14:00-15:30"),
            .init(title: "Send onboarding email", project: nil, date: nil, timeWindow: nil)
        ])
        let response = StructuredTaskProposalBuilder.proposal(
            from: payload,
            originalPrompt: "Schedule review API routing and send onboarding email"
        )
        guard case let .proposal(proposal) = response else {
            return XCTFail("Expected a structured task proposal")
        }

        XCTAssertEqual(proposal.items.count, 2)
        let tasks = try proposal.items.enumerated().map { index, item in
            try XCTUnwrap(parser.parseTaskLine(
                rawLine: item.proposedTaskLine,
                fileURL: URL(fileURLWithPath: "/AIOutputValidationHarness.tasks.md"),
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: item.targetProject,
                isGeneralTask: item.targetProject == "General"
            ))
        }
        XCTAssertEqual(tasks[0].displayDescription, "Review API routing")
        XCTAssertEqual(tasks[0].scheduledDate, "2026-08-28")
        XCTAssertEqual(tasks[0].scheduledTimeWindow, "14:00-15:30")
        XCTAssertEqual(tasks[0].effectiveStatus, .scheduled)
        XCTAssertEqual(tasks[1].displayDescription, "Send onboarding email")
        XCTAssertNil(tasks[1].scheduledDate)
        XCTAssertNil(tasks[1].scheduledTimeWindow)
        XCTAssertEqual(tasks[1].effectiveStatus, .active)
    }

    func testMacBYOKFiveRunHarness() async throws {
        guard ProcessInfo.processInfo.environment["NEXT_QA_LIVE"] == "1" else {
            try writeSkippedReports(variant: "Mac/OpenAI", reason: "Set NEXT_QA_LIVE=1 to enable live model calls.")
            throw XCTSkip("Live Mac harness is opt-in. Set NEXT_QA_LIVE=1.")
        }
        guard let apiKey = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !apiKey.isEmpty else {
            try writeSkippedReports(variant: "Mac/OpenAI", reason: "OPENAI_API_KEY is not set.")
            throw XCTSkip("OPENAI_API_KEY is required for Path A.")
        }

        let provider = OpenAIModelProvider(apiKeyLoader: { apiKey })
        let results = await runAllMacSpecs(provider: provider)
        try writeReports(results, variant: "Mac/OpenAI")
        let failures = results.flatMap(\.failures)
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n\n"))
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    func testAppleFoundationModelsFiveRunHarness() async throws {
        guard ProcessInfo.processInfo.environment["NEXT_QA_APPLE_LIVE"] == "1" else {
            try writeSkippedReports(variant: "iPhone/Apple FoundationModels", reason: "Set NEXT_QA_APPLE_LIVE=1 on eligible hardware to enable Path B.")
            throw XCTSkip("Apple harness is opt-in. Set NEXT_QA_APPLE_LIVE=1.")
        }
        guard case .available = SystemLanguageModel.default.availability else {
            try writeSkippedReports(variant: "iPhone/Apple FoundationModels", reason: "Apple Intelligence is unavailable on this host.")
            throw XCTSkip("Apple Intelligence is unavailable.")
        }

        let results = await runAllAppleSpecs()
        try writeReports(results, variant: "iPhone/Apple FoundationModels")
        let failures = results.flatMap(\.failures)
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n\n"))
    }
    #endif

    private func runAllMacSpecs(provider: OpenAIModelProvider) async -> [HarnessResult] {
        await withTaskGroup(of: HarnessResult.self) { group in
            for spec in Self.specs {
                group.addTask { [anchor, parser] in
                    await Self.run(spec: spec, variant: "Mac/OpenAI", parser: parser) {
                        let prompt = anchor + spec.prompt
                        let request = ModelRequestFactory.makeRequest(
                            messages: [ChatMessage(sender: .user, text: prompt)],
                            context: .init(projectTitle: "AI output validation", activeLines: [], flaggedLines: [], droppedArchiveCount: 0),
                            kind: .taskExtraction,
                            privacyBoundary: .byok(.openAI)
                        )
                        let response = try await provider.respond(to: request)
                        guard let output = response.structuredOutput else { throw HarnessError.missingStructuredOutput }
                        let payload = try output.decoded(as: StructuredTaskPayload.self)
                        return (payload, prompt)
                    }
                }
            }
            var results: [HarnessResult] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.spec.id < $1.spec.id }
        }
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private func runAllAppleSpecs() async -> [HarnessResult] {
        await withTaskGroup(of: HarnessResult.self) { group in
            for spec in Self.specs {
                group.addTask { [anchor, parser] in
                    await Self.run(spec: spec, variant: "iPhone/Apple FoundationModels", parser: parser) {
                        let prompt = anchor + spec.prompt
                        let session = LanguageModelSession(
                            model: .default,
                            instructions: PromptBuilder.systemPrompt(for: .taskExtraction)
                        )
                        let response = try await session.respond(
                            to: AppleIntelligenceProvider.taskExtractionPrompt(
                                basePrompt: "Vault context:\n\(PromptBuilder.contextText(from: .init(projectTitle: "AI output validation", activeLines: [], flaggedLines: [], droppedArchiveCount: 0)))\n\nRecent conversation:\nUser: \(prompt)"
                            ),
                            generating: AppleGeneratedTaskBatch.self
                        )
                        let payload = StructuredTaskPayload(tasks: response.content.tasks.map {
                            .init(title: $0.title, project: $0.project, date: $0.date, timeWindow: $0.timeWindow)
                        })
                        return (payload, prompt)
                    }
                }
            }
            var results: [HarnessResult] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.spec.id < $1.spec.id }
        }
    }
    #endif

    private static func run(
        spec: HarnessSpec,
        variant: String,
        parser: MarkdownTaskParser,
        generate: @escaping @Sendable () async throws -> (StructuredTaskPayload, String)
    ) async -> HarnessResult {
        var failures: [String] = []
        for run in 1...5 {
            do {
                let (payload, prompt) = try await generate()
                let proposalResponse = StructuredTaskProposalBuilder.proposal(from: payload, originalPrompt: prompt)
                guard case let .proposal(proposal) = proposalResponse else {
                    throw HarnessError.missingProposal
                }
                let actual = try roundTrip(proposal: proposal, parser: parser)
                let issues = spec.validate(payload, actual)
                if !issues.isEmpty {
                    failures.append("Run \(run)\nExpected: \(spec.expectation)\nActual: \(actual.description)\nDiff:\n\(issues.joined(separator: "\n"))")
                }
            } catch {
                failures.append("Run \(run)\nExpected: \(spec.expectation)\nActual: request/conversion error: \(error.localizedDescription)\nDiff:\n- request did not produce a valid structured proposal")
            }
        }
        return HarnessResult(spec: spec, variant: variant, failures: failures)
    }

    private static func roundTrip(proposal: AITaskProposal, parser: MarkdownTaskParser) throws -> [RoundTrippedTask] {
        try proposal.items.enumerated().map { index, item in
            guard let task = parser.parseTaskLine(
                rawLine: item.proposedTaskLine,
                fileURL: URL(fileURLWithPath: "/AIOutputValidationHarness.tasks.md"),
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: item.targetProject,
                isGeneralTask: item.targetProject == "General"
            ) else { throw HarnessError.parserRejected(item.proposedTaskLine) }
            return .init(title: task.displayDescription, project: item.targetProject, date: task.scheduledDate, timeWindow: task.scheduledTimeWindow, status: task.effectiveStatus)
        }
    }

    private func writeSkippedReports(variant: String, reason: String) throws {
        try writeReports(Self.specs.map { HarnessResult(spec: $0, variant: variant, skippedReason: reason) }, variant: variant)
    }

    private func writeReports(_ results: [HarnessResult], variant: String) throws {
        for batch in ["A", "B"] {
            let matching = results.filter { $0.spec.id.hasPrefix(batch) }
            try HarnessReport.upsert(
                HarnessReport.batchSection(batch: batch, variant: variant, results: matching),
                header: "# Batch \(batch) report\n",
                to: HarnessReport.reportURL(named: "Batch\(batch)_report.md")
            )
        }
        try HarnessReport.upsert(
            HarnessReport.summarySection(results: results, variant: variant),
            header: "# Next AI output validation summary\n\nBatch C and Batch D remain intentionally out of scope: they do not use the shipping four-field task-proposal contract.\n",
            to: HarnessReport.reportURL(named: "summary.md")
        )
    }

    private static let specs: [HarnessSpec] = [
        .init(
            id: "A1",
            prompt: "Take these raw meeting notes and convert them into structured tasks with tags, estimated durations, and priority levels: Discussed launching the beta next Tuesday. Harsha needs to finalize the App Store privacy policy and screenshot assets by Sunday evening (takes ~2h). John has to review the API routing layer before Friday noon (~1.5h). We also need to send out the onboarding email blast immediately after release.",
            expectation: "Exactly four non-empty tasks; privacy/screenshot task dated 2026-08-30; API-routing task dated 2026-08-28; no time windows.",
            validate: { payload, tasks in
                var issues = HarnessAssertions.fourKeysAndNonEmptyTitles(payload)
                issues += HarnessAssertions.count(tasks, equals: 4)
                issues += HarnessAssertions.date(forTitleContaining: ["privacy", "screenshot"], equals: "2026-08-30", in: tasks)
                issues += HarnessAssertions.date(forTitleContaining: ["api", "routing"], equals: "2026-08-28", in: tasks)
                issues += tasks.filter { $0.timeWindow != nil }.map { "- \($0.title) has timeWindow \($0.timeWindow!), but durations are not clock times" }
                return issues
            }
        ),
        .init(
            id: "A2",
            prompt: "Extract tasks from this text into Next task syntax with status, priority, estimate, and tag tokens: Need to profile the AST parser memory leaks before Friday (~2h, urgent). Also write unit tests for the regex tokenizer (~45m) and ping Alex regarding the schema migration.",
            expectation: "Exactly three non-empty tasks; memory-leak task dated 2026-08-28; other fields only within the four-field contract.",
            validate: { payload, tasks in
                HarnessAssertions.fourKeysAndNonEmptyTitles(payload)
                    + HarnessAssertions.count(tasks, equals: 3)
                    + HarnessAssertions.date(forTitleContaining: ["memory", "leak"], equals: "2026-08-28", in: tasks)
            }
        ),
        .init(
            id: "B1",
            prompt: "Evaluate today's schedule ([date: 2026-08-25]) within planning hours 09:00-20:00. Fixed constraints: Class 10:00-11:15, Task Force sync 13:30-14:00, Dinner 18:30-19:30. Unscheduled tasks from OptionsVisualizer.tasks.md: 1. 'Debug S&P 500 implied volatility surface interpolation' [estimate: 2h30m] [priority: P1] 2. 'Fix Streamlit slider rerender bug' [estimate: 30m] [priority: P3] 3. 'Review Greek risk exposure equations' [estimate: 45m] [priority: P2]. Schedule these into optimal focus windows using [status: scheduled] and [time: HH:MM-HH:MM] tokens without overlapping fixed events.",
            expectation: "Three scheduled proposals on 2026-08-25; no overlaps with fixed events or each other; volatility task in 14:00-18:30 (the largest 09:00-20:00 open focus window).",
            validate: { payload, tasks in
                var issues = HarnessAssertions.fourKeysAndNonEmptyTitles(payload)
                issues += HarnessAssertions.count(tasks, equals: 3)
                issues += HarnessAssertions.allScheduled(on: "2026-08-25", tasks: tasks)
                issues += HarnessAssertions.nonOverlapping(tasks: tasks, fixed: ["10:00-11:15", "13:30-14:00", "18:30-19:30"])
                issues += HarnessAssertions.window(forTitleContaining: ["volatility", "interpolation"], within: "14:00-18:30", tasks: tasks)
                return issues
            }
        ),
        .init(
            id: "B2",
            prompt: "I have an urgent P1 task 'Hotfix crash in background vault worker file watcher' ([estimate: 1h30m]) that must be done before 15:00. My current timeline has: 11:30-12:30: 'Refactor Paatam card store' (P3), 13:00-14:30: 'Write film call sheets' (P2). Rebalance and reschedule the timeline for [date: 2026-08-25], moving lower priority tasks or rolling them forward.",
            expectation: "Hotfix proposal has a time window ending no later than 15:00. Priority/rolled mutations are intentionally not asserted because they are outside the shipping AI schema.",
            validate: { payload, tasks in
                HarnessAssertions.fourKeysAndNonEmptyTitles(payload)
                    + HarnessAssertions.endsBy(forTitleContaining: ["hotfix", "vault"], deadline: "15:00", tasks: tasks)
            }
        )
    ]
}

private struct HarnessSpec: Sendable {
    let id: String
    let prompt: String
    let expectation: String
    let validate: @Sendable (StructuredTaskPayload, [RoundTrippedTask]) -> [String]
}

private nonisolated struct HarnessResult: Sendable {
    let spec: HarnessSpec
    let variant: String
    var failures: [String] = []
    var skippedReason: String?

    init(spec: HarnessSpec, variant: String, failures: [String] = [], skippedReason: String? = nil) {
        self.spec = spec
        self.variant = variant
        self.failures = failures
        self.skippedReason = skippedReason
    }

    var passRate: String {
        guard skippedReason == nil else { return "skipped" }
        return "\(5 - failures.count)/5 (\(Int(((Double(5 - failures.count) / 5) * 100).rounded()))%)"
    }
}

private struct RoundTrippedTask: Sendable {
    let title: String
    let project: String
    let date: String?
    let timeWindow: String?
    let status: TaskLifecycleStatus

    var description: String {
        "title=\(title.debugDescription), project=\(project.debugDescription), date=\(date?.debugDescription ?? "nil"), timeWindow=\(timeWindow?.debugDescription ?? "nil"), status=\(status.rawValue)"
    }
}

private enum HarnessError: LocalizedError {
    case missingStructuredOutput
    case missingProposal
    case parserRejected(String)

    var errorDescription: String? {
        switch self {
        case .missingStructuredOutput: "The provider did not return structured JSON."
        case .missingProposal: "The serializer did not create a proposal."
        case .parserRejected(let line): "The production parser rejected: \(line)"
        }
    }
}

private nonisolated enum HarnessAssertions {
    static func fourKeysAndNonEmptyTitles(_ payload: StructuredTaskPayload) -> [String] {
        payload.tasks.enumerated().compactMap { index, task in
            task.title.normalizedWhitespace().isEmpty ? "- task \(index + 1) has an empty title" : nil
        }
    }

    static func count(_ tasks: [RoundTrippedTask], equals expected: Int) -> [String] {
        tasks.count == expected ? [] : ["- expected \(expected) tasks, received \(tasks.count)"]
    }

    static func date(forTitleContaining words: [String], equals expected: String, in tasks: [RoundTrippedTask]) -> [String] {
        guard let task = find(words, in: tasks) else { return ["- no task title matched \(words.joined(separator: ", "))"] }
        return task.date == expected ? [] : ["- \(task.title): expected date \(expected), got \(task.date ?? "nil")"]
    }

    static func allScheduled(on date: String, tasks: [RoundTrippedTask]) -> [String] {
        tasks.flatMap { task -> [String] in
            var result: [String] = []
            if task.date != date { result.append("- \(task.title): expected date \(date), got \(task.date ?? "nil")") }
            if task.timeWindow == nil { result.append("- \(task.title): expected a timeWindow") }
            if task.status != .scheduled { result.append("- \(task.title): expected derived scheduled status, got \(task.status.rawValue)") }
            return result
        }
    }

    static func nonOverlapping(tasks: [RoundTrippedTask], fixed: [String]) -> [String] {
        let fixedIntervals = fixed.compactMap(interval)
        let scheduled = tasks.compactMap { task in task.timeWindow.flatMap(interval).map { (task, $0) } }
        var issues: [String] = []
        for (task, window) in scheduled where fixedIntervals.contains(where: { overlaps(window, $0) }) {
            issues.append("- \(task.title): \(task.timeWindow!) overlaps a fixed constraint")
        }
        for first in scheduled.indices {
            for second in scheduled.indices where second > first && overlaps(scheduled[first].1, scheduled[second].1) {
                issues.append("- \(scheduled[first].0.title) overlaps \(scheduled[second].0.title)")
            }
        }
        return issues
    }

    static func window(forTitleContaining words: [String], within container: String, tasks: [RoundTrippedTask]) -> [String] {
        guard let task = find(words, in: tasks) else { return ["- no task title matched \(words.joined(separator: ", "))"] }
        guard let value = task.timeWindow.flatMap(interval), let allowed = interval(container) else { return ["- \(task.title): expected a valid timeWindow"] }
        return value.lowerBound >= allowed.lowerBound && value.upperBound <= allowed.upperBound ? [] : ["- \(task.title): \(task.timeWindow!) is outside \(container)"]
    }

    static func endsBy(forTitleContaining words: [String], deadline: String, tasks: [RoundTrippedTask]) -> [String] {
        guard let task = find(words, in: tasks) else { return ["- no task title matched \(words.joined(separator: ", "))"] }
        guard let value = task.timeWindow.flatMap(interval), let cutoff = minute(deadline) else { return ["- \(task.title): expected a valid timeWindow"] }
        return value.upperBound <= cutoff ? [] : ["- \(task.title): \(task.timeWindow!) ends after \(deadline)"]
    }

    private static func find(_ words: [String], in tasks: [RoundTrippedTask]) -> RoundTrippedTask? {
        tasks.first { task in words.allSatisfy { task.title.localizedCaseInsensitiveContains($0) } }
    }

    private static func interval(_ value: String) -> Range<Int>? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = minute(String(parts[0])), let end = minute(String(parts[1])), end > start else { return nil }
        return start..<end
    }

    private static func minute(_ value: String) -> Int? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0...24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    private static func overlaps(_ lhs: Range<Int>, _ rhs: Range<Int>) -> Bool {
        lhs.lowerBound < rhs.upperBound && rhs.lowerBound < lhs.upperBound
    }
}

private nonisolated enum HarnessReport {
    static func reportURL(named name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("NextQAHarness/reports", isDirectory: true)
            .appendingPathComponent(name)
    }

    static func batchSection(batch: String, variant: String, results: [HarnessResult]) -> String {
        var output = "<!-- variant: \(variant) -->\n\n## \(variant)\n\n| Test | Variant | Pass rate |\n| --- | --- | --- |\n"
        output += results.map { "| \($0.spec.id) | \(variant) | \($0.passRate) |" }.joined(separator: "\n")
        for result in results {
            if let skipped = result.skippedReason {
                output += "\n\n## \(result.spec.id) — skipped\n\n\(skipped)"
            } else if !result.failures.isEmpty {
                output += "\n\n## \(result.spec.id) — failures\n\n\(result.failures.joined(separator: "\n\n"))"
            }
        }
        return output + "\n\n<!-- end variant -->\n"
    }

    static func summarySection(results: [HarnessResult], variant: String) -> String {
        "<!-- variant: \(variant) -->\n\n## \(variant)\n\n| Test | Variant | Pass rate |\n| --- | --- | --- |\n\(results.map { "| \($0.spec.id) | \(variant) | \($0.passRate) |" }.joined(separator: "\n"))\n\n<!-- end variant -->\n"
    }

    static func upsert(_ section: String, header: String, to url: URL) throws {
        let marker = section.components(separatedBy: "\n").first ?? ""
        let endMarker = "<!-- end variant -->"
        var document = FileManager.default.fileExists(atPath: url.path)
            ? try String(contentsOf: url, encoding: .utf8)
            : header
        if let start = document.range(of: marker),
           let end = document.range(of: endMarker, range: start.upperBound..<document.endIndex) {
            document.replaceSubrange(start.lowerBound..<end.upperBound, with: section.trimmingCharacters(in: .newlines))
        } else {
            document += "\n\n\(section)"
        }
        try write(document.trimmingCharacters(in: .newlines) + "\n", to: url)
    }

    /// Atomic, verified report writer. Reports are restricted to this harness directory.
    static func write(_ contents: String, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        guard directory.path.hasSuffix("/NextQAHarness/reports") else { throw HarnessError.parserRejected("Unsafe report destination") }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let backup = directory.appendingPathComponent(".\(url.lastPathComponent).backup")
        let existed = manager.fileExists(atPath: url.path)
        if existed { try? manager.removeItem(at: backup); try manager.copyItem(at: url, to: backup) }
        do {
            try Data(contents.utf8).write(to: temporary, options: .atomic)
            guard try String(contentsOf: temporary, encoding: .utf8) == contents else { throw HarnessError.parserRejected("Report verification failed") }
            if existed {
                _ = try manager.replaceItemAt(url, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: url)
            }
            guard try String(contentsOf: url, encoding: .utf8) == contents else { throw HarnessError.parserRejected("Report verification failed") }
            try? manager.removeItem(at: backup)
            print("Next AI validation report: \(url.path)")
        } catch {
            try? manager.removeItem(at: temporary)
            if existed, manager.fileExists(atPath: backup.path) {
                try? manager.removeItem(at: url)
                try? manager.moveItem(at: backup, to: url)
            }
            throw error
        }
    }
}
