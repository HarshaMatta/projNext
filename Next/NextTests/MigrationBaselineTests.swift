import XCTest
@testable import Next

/// These assertions characterize V1 import inputs using production parsing without V1's mutating load path.
final class MigrationBaselineTests: XCTestCase {
    private struct Manifest: Decodable {
        let expected_ledger_task_count: Int
        let expected_duplicate_id_rows: Int
        let ledgers: [String: Int]
        let files: [String: String]
    }

    private var fixtureRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("dev-vault-fixtures/next-v2-baseline", isDirectory: true)
    }

    private func manifest() throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: fixtureRoot.appendingPathComponent("manifest.json")))
    }

    private func parsedLedgers() throws -> [String: [TaskItem]] {
        let parser = MarkdownTaskParser()
        var output: [String: [TaskItem]] = [:]
        for (relative, expectedCount) in try manifest().ledgers {
            let url = fixtureRoot.appendingPathComponent(relative)
            let project = url.lastPathComponent.replacingOccurrences(of: ".tasks.md", with: "")
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            let parsed = lines.enumerated().compactMap { index, line in
                parser.parseTaskLine(rawLine: line, fileURL: url, lineNumber: index,
                    fileModificationDate: nil, projectTitle: project, isGeneralTask: project == "General")
            }
            XCTAssertEqual(parsed.count, expectedCount, relative)
            for task in parsed {
                XCTAssertEqual(task.rawLine, lines[task.sourceLineNumber])
                XCTAssertEqual(task.sourceLineHash, task.rawLine.sha256Digest)
            }
            output[relative] = TaskHierarchyBuilder.link(parsed)
        }
        return output
    }

    func testReadOnlyParsingPreservesEverySourceAndRepeatedIdentity() throws {
        let spec = try manifest()
        for _ in 0..<2 {
            let ledgers = try parsedLedgers()
            let tasks = ledgers.values.flatMap { $0 }
            XCTAssertEqual(tasks.count, spec.expected_ledger_task_count)
            XCTAssertEqual(tasks.filter { $0.stableID == "11111111-1111-1111-1111-111111111111" }.count,
                           spec.expected_duplicate_id_rows)
            let legacy = try XCTUnwrap(tasks.first { $0.rawLine.contains("Café") })
            XCTAssertNil(legacy.stableID)
            XCTAssertEqual(legacy.id, "\(legacy.sourceFileURL.path)#\(legacy.sourceLineNumber)")
            for (relative, expectedHash) in spec.files {
                let raw = try String(contentsOf: fixtureRoot.appendingPathComponent(relative), encoding: .utf8)
                XCTAssertEqual(raw.sha256Digest, expectedHash, "Source changed: \(relative)")
            }
        }
    }

    func testFieldsKeepDeadlinesDistinctFromScheduledSessions() throws {
        let tasks = try parsedLedgers().values.flatMap { $0 }
        let scheduled = try XCTUnwrap(tasks.first { $0.rawLine.contains("Café") })
        XCTAssertTrue(scheduled.displayDescription.contains("Café 🧭"))
        XCTAssertEqual(scheduled.scheduledDate, "2026-11-04")
        XCTAssertEqual(scheduled.scheduledTimeWindow, "09:00-10:30")
        XCTAssertEqual(scheduled.deadline, "2026-11-06")
        XCTAssertEqual(scheduled.timeZoneIdentifier, "America/New_York")
        XCTAssertEqual(scheduled.priority?.rawValue, "P1")
        XCTAssertEqual(scheduled.estimate, 5400)
        XCTAssertEqual(scheduled.spent, 900)
        XCTAssertEqual(scheduled.rolledCount, 2)
        // E2EUpgradesTests declares a test-module `TaskItem.tags` extension using [tag:] tokens.
        // Call the production accessor so this baseline cannot accidentally test that stand-in.
        XCTAssertEqual(scheduled.resolvedTags(), ["focus"])
        XCTAssertEqual(scheduled.links.first?.absoluteString, "https://example.invalid/spec")
        let dueOnly = try XCTUnwrap(tasks.first { $0.rawLine.contains("Date-only deadline") })
        XCTAssertEqual(dueOnly.deadline, "2026-12-01")
        XCTAssertNil(dueOnly.scheduledDate)
        XCTAssertNil(dueOnly.scheduledTimeBlock)
        XCTAssertEqual(dueOnly.projectTitle, "Beta")
        XCTAssertFalse(dueOnly.isGeneralTask)
    }

    func testHierarchyAndRecurrenceOccurrenceEvidenceSurviveParsing() throws {
        let ledgers = try parsedLedgers()
        let alpha = try XCTUnwrap(ledgers["01_Projects/Alpha.tasks.md"])
        let parent = try XCTUnwrap(alpha.first { $0.rawLine.contains("Parent task") })
        let child = try XCTUnwrap(alpha.first { $0.rawLine.contains("Nested child") })
        XCTAssertEqual(child.parentID, parent.id)
        XCTAssertEqual(parent.subtaskIDs, [child.id])
        let series = try XCTUnwrap(alpha.first { $0.rawLine.contains("Weekly series") })
        XCTAssertEqual(series.recurrence, .weekly)
        XCTAssertEqual(series.recurrenceAnchor, .completion)
        let occurrence = try XCTUnwrap(alpha.first { $0.rawLine.contains("Completed occurrence") })
        XCTAssertTrue(occurrence.isCompleted)
        XCTAssertEqual(occurrence.recurrence, .daily)
        XCTAssertEqual(occurrence.recurrenceAnchor, .scheduled)
        XCTAssertNotNil(occurrence.completedAt)
        XCTAssertEqual(ledgers["01_Projects/Orphan.tasks.md"]?.first?.projectTitle, "Orphan")
    }

    func testMalformedAndPartialInputRemainsAvailableForAnExceptionReport() throws {
        let tasks = try parsedLedgers().values.flatMap { $0 }
        let malformed = try XCTUnwrap(tasks.first { $0.rawLine.contains("Malformed fields") })
        XCTAssertTrue(malformed.warnings.contains(.invalidDate))
        XCTAssertTrue(malformed.warnings.contains(.invalidTime))
        XCTAssertTrue(malformed.warnings.contains(.invalidEstimate))
        XCTAssertTrue(malformed.warnings.contains(.invalidPriority))
        XCTAssertTrue(malformed.rawLine.contains("[custom: preserve-me]"))
        let open = try XCTUnwrap(tasks.first { $0.rawLine.contains("Checkbox remains open") })
        XCTAssertFalse(open.isCompleted)
        XCTAssertEqual(open.explicitStatus, .completed)
        XCTAssertTrue(open.warnings.contains(.completionMismatch))
        let completed = try XCTUnwrap(tasks.first { $0.rawLine.contains("Completed item") })
        XCTAssertTrue(completed.isCompleted)
        XCTAssertEqual(completed.explicitStatus, .active)
        XCTAssertTrue(completed.warnings.contains(.completionMismatch))
        let note = try String(contentsOf: fixtureRoot.appendingPathComponent("01_Projects/Alpha.md"), encoding: .utf8)
        XCTAssertTrue(note.contains("checkbox embedded in notes"))
        let partial = try String(contentsOf: fixtureRoot.appendingPathComponent("01_Projects/Alpha.tasks.md.tmp"), encoding: .utf8)
        XCTAssertEqual(partial, "- [ ] Interrupted write candidate [date: 2026-11")
        XCTAssertFalse(tasks.contains { $0.rawLine.contains("Interrupted write") })
        XCTAssertNil(MarkdownTaskParser().parseTaskLine(rawLine: "- [", fileURL: fixtureRoot,
            lineNumber: 0, fileModificationDate: nil, projectTitle: "General", isGeneralTask: true))
    }
}
