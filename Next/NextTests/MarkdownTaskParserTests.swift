import XCTest
@testable import Next

final class MarkdownTaskParserTests: XCTestCase {
    private let parser = MarkdownTaskParser()

    func testParsesValidTaskFormats() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let cases: [(line: String, completed: Bool, status: TaskLifecycleStatus?, date: String?, time: String?, duration: Int?, rolledCount: Int?, isRolled: Bool)] = [
            ("- [ ] Plan day [status: active] [date: 2026-06-14] [time: 14:15] [rolled: true]", false, .active, "2026-06-14", "14:15-15:15", 60, nil, true),
            ("- [/] Draft notes [status: scheduled] [date: 2026-06-15] [time: 14:00-15:00] [rolled: 2]", false, .scheduled, "2026-06-15", "14:00-15:00", 60, 2, true),
            ("- [ ] Close the day [status: scheduled] [date: 2026-06-15] [time: 23:45-24:00]", false, .scheduled, "2026-06-15", "23:45-24:00", 15, nil, false),
            ("- [x] Ship build [status: completed] [date: 2026-06-16] [time: 09:00] [rolled: false]", true, .completed, "2026-06-16", "09:00-10:00", 60, nil, false)
        ]

        for (index, testCase) in cases.enumerated() {
            let task = try XCTUnwrap(parser.parseTaskLine(
                rawLine: testCase.line,
                fileURL: fileURL,
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: "General",
                isGeneralTask: true
            ), "Expected parser to accept valid task line: \(testCase.line)")

            XCTAssertEqual(task.isCompletedCheckbox, testCase.completed, "Completed checkbox mismatch for \(testCase.line)")
            XCTAssertEqual(task.explicitStatus, testCase.status, "Status mismatch for \(testCase.line)")
            XCTAssertEqual(task.scheduledDate, testCase.date, "Date mismatch for \(testCase.line)")
            XCTAssertEqual(task.scheduledTimeWindow, testCase.time, "Time mismatch for \(testCase.line)")
            XCTAssertEqual(task.scheduledTimeBlock?.durationInMinutes, testCase.duration, "Duration mismatch for \(testCase.line)")
            XCTAssertEqual(task.rolledCount, testCase.rolledCount, "Rolled count mismatch for \(testCase.line)")
            XCTAssertEqual(task.isRolled, testCase.isRolled, "Rolled boolean mismatch for \(testCase.line)")
            XCTAssertFalse(task.hasFormatAlert, "Valid task should not raise format alert: \(testCase.line)")
        }
    }

    func testParsesReportedInvestorLinesAsCheckedAndCompleted() throws {
        let lines = [
            "- [x] Investor demo [status: completed] <!-- id: e01f2cbc-251e-400d-b99c-296a70c7d590 -->",
            "- [x] Investor Outreach Call [status: completed] [date: 2026-07-28] [time: 13:00-14:30] <!-- id: 31294226-d81e-41db-9a20-06cb41088135 -->",
            "- [x] Daily Investor Pipeline Review [date: 2026-07-28] [time: 09:30-10:00] [recurring: daily] [status: completed] <!-- id: 1ac8341b-bdfd-4b33-8111-f176b6c65371 -->",
            "- [x] Term Sheet Strategy Meeting [status: completed] [date: 2026-07-29] [time: 11:30-12:30] <!-- id: 903f27ec-f48a-4108-90fb-3bf6eb680ed7 -->",
            "- [x] Angel Investor Follow-ups [status: completed] <!-- id: 5d6ebec8-8e7f-4eb2-bc77-cbc8ebfe44cb -->"
        ]
        let fileURL = URL(fileURLWithPath: "/tmp/Investor.tasks.md")

        for (index, line) in lines.enumerated() {
            let task = try XCTUnwrap(parser.parseTaskLine(
                rawLine: line,
                fileURL: fileURL,
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: "Investor",
                isGeneralTask: false
            ))
            XCTAssertTrue(task.isCompleted, "Expected checked completion for: \(line)")
            XCTAssertEqual(task.effectiveStatus, .completed)
        }
    }

    func testSettingCompletionPreservesFlexibleCheckboxFormatting() throws {
        let variants = [
            "- [ ] Task   ",
            "-  [ ] Task [status: active]   ",
            "-   [/] Task ^task-id\t",
            "\t-\t[ ] Task <!-- id: 11111111-1111-1111-1111-111111111111 -->  "
        ]

        for line in variants {
            let originalPrefix = try XCTUnwrap(checkboxPrefix(in: line))
            let originalTrailingWhitespace = trailingWhitespace(in: line)

            let completed = try parser.settingCompletion(true, in: line)
            XCTAssertEqual(checkboxPrefix(in: completed), originalPrefix)
            XCTAssertEqual(trailingWhitespace(in: completed), originalTrailingWhitespace)
            XCTAssertTrue(completed.contains("[x]"))
            XCTAssertTrue(completed.contains("[status: completed]"))
            XCTAssertEqual(
                completed.displayLineWithoutMetadata,
                line.contains("^task-id") ? "Task ^task-id" : "Task"
            )

            let uncompleted = try parser.settingCompletion(false, in: completed)
            XCTAssertEqual(checkboxPrefix(in: uncompleted), originalPrefix)
            XCTAssertEqual(trailingWhitespace(in: uncompleted), originalTrailingWhitespace)
            XCTAssertTrue(uncompleted.contains("[ ]"))
            XCTAssertTrue(uncompleted.contains("[status: active]"))
        }
    }

    func testSettingCompletionRejectsMalformedLineWithoutAddingStatus() {
        let malformed = "Task without a Markdown checkbox"

        XCTAssertThrowsError(try parser.settingCompletion(true, in: malformed)) { error in
            XCTAssertEqual(error as? MarkdownCheckboxMutationError, .checkboxNotFound)
        }
        XCTAssertFalse(malformed.contains("[status: completed]"))
    }

    func testCheckboxIsAuthoritativeWhenExternalStatusDisagrees() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let unchecked = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "-  [ ] Externally mismatched [status: completed]",
            fileURL: fileURL,
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        let checked = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "-   [x] Externally mismatched [status: active]",
            fileURL: fileURL,
            lineNumber: 1,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))

        XCTAssertEqual(unchecked.effectiveStatus, .active)
        XCTAssertFalse(unchecked.isCompletedCheckbox)
        XCTAssertTrue(unchecked.warnings.contains(.completionMismatch))
        XCTAssertEqual(checked.effectiveStatus, .completed)
        XCTAssertTrue(checked.isCompletedCheckbox)
        XCTAssertTrue(checked.warnings.contains(.completionMismatch))
    }

    func testParsesYearlyRecurrence() throws {
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [ ] Renew subscription [repeat: yearly] [date: 2026-02-28]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"),
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        XCTAssertEqual(task.recurrence, .yearly)
    }

    func testMalformedMetadataFlagsWarningsAndStripsTimeTokensFromDisplayText() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let cases: [(line: String, warning: TaskFormatWarning)] = [
            ("- [ ] Bad hour [time: 25:00] [status: active]", .invalidTime),
            ("- [ ] Empty time [time: ] [status: active]", .invalidTime),
            ("- [ ] Bad date [date: 14/06/26] [status: active]", .invalidDate),
            ("- [ ] Bad rolled [rolled: maybe] [status: active]", .invalidRolled)
        ]

        for (index, testCase) in cases.enumerated() {
            let task = try XCTUnwrap(parser.parseTaskLine(
                rawLine: testCase.line,
                fileURL: fileURL,
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: "General",
                isGeneralTask: true
            ))

            XCTAssertTrue(task.hasFormatAlert, "Malformed metadata should raise an alert for \(testCase.line)")
            XCTAssertTrue(task.warnings.contains(testCase.warning), "Expected \(testCase.warning) for \(testCase.line)")
            XCTAssertEqual(task.rawLine, testCase.line, "Parser must preserve raw user text exactly")
            if testCase.warning == .invalidTime {
                XCTAssertFalse(task.displayDescription.contains("[time:"), "Time metadata should not leak into display text: \(task.displayDescription)")
            } else {
                XCTAssertTrue(task.displayDescription.contains("["), "Non-time malformed metadata should remain visible: \(task.displayDescription)")
            }
        }
    }

    func testParsesPriorityAndEstimateMetadata() throws {
        let line = "- [ ] Prepare launch [priority: P1] [estimate: 2h15m] [status: active]"
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: line,
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"),
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))

        XCTAssertEqual(task.priority, .p1)
        XCTAssertEqual(task.estimate, 8_100)
        XCTAssertEqual(task.displayDescription, "Prepare launch")
        XCTAssertFalse(task.hasFormatAlert)
    }

    func testInvalidPriorityAndEstimateWarnWithoutPreventingTaskParsing() throws {
        let line = "- [ ] Keep the rest [priority: urgent] [estimate: 2h75m] [status: active]"
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: line,
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"),
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))

        XCTAssertNil(task.priority)
        XCTAssertNil(task.estimate)
        XCTAssertTrue(task.warnings.contains(.invalidPriority))
        XCTAssertTrue(task.warnings.contains(.invalidEstimate))
        XCTAssertEqual(task.rawLine, line)
        XCTAssertEqual(task.displayDescription, "Keep the rest")
    }

    func testPriorityAndEstimateTokensPreserveStableIDThenTrailingBlockID() {
        let stableID = "B1F59D13-1728-488D-B3E2-EA64CF3ACCA9"
        let line = "- [ ] Review plan [status: active] <!-- id: \(stableID) --> ^obsidian-block"
        let withPriority = parser.upsertingToken(named: "priority", value: "P2", in: line)
        let withEstimate = parser.upsertingToken(named: "estimate", value: "30m", in: withPriority)
        let clearedPriority = parser.removingToken(named: "priority", in: withEstimate)

        XCTAssertEqual(
            withEstimate,
            "- [ ] Review plan [status: active] [priority: P2] [estimate: 30m] <!-- id: \(stableID) --> ^obsidian-block"
        )
        XCTAssertEqual(
            clearedPriority,
            "- [ ] Review plan [status: active] [estimate: 30m] <!-- id: \(stableID) --> ^obsidian-block"
        )
    }

    func testMetadataLikeTimeTextIsStrippedFromDisplayText() throws {
        let line = "- [ ] Review notes on [time: morning schedules] layout errors [status: active]"
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: line,
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"),
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))

        XCTAssertTrue(task.hasFormatAlert)
        XCTAssertEqual(task.rawLine, line)
        XCTAssertFalse(task.displayDescription.contains("[time:"), "Time metadata-like text must not leak into display text")
        XCTAssertEqual(task.displayDescription, "Review notes on layout errors")
    }

    func testEmptyWhitespaceAndCorruptedLinesDoNotParse() {
        let cases = ["", "   ", "not a task", "- [] missing marker", "- [ ] broken [date: 2026-06-14"]
        for (index, line) in cases.enumerated() {
            let task = parser.parseTaskLine(
                rawLine: line,
                fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"),
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: "General",
                isGeneralTask: true
            )

            if line.hasPrefix("- [ ]") {
                XCTAssertNotNil(task, "Checkbox text with corrupted metadata should still parse as a task")
            } else {
                XCTAssertNil(task, "Non-task input should not parse: \(line)")
            }
        }
    }

    func testUnicodeDescriptionAndMetadataRangesRemainStable() throws {
        let line = "- [ ] Fix café notes 👩🏽‍💻 日本語 [status: active] [date: 2026-06-14] [time: 10:30]"
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: line,
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"),
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))

        XCTAssertEqual(task.rawLine, line)
        XCTAssertEqual(task.scheduledHour, 10)
        XCTAssertTrue(task.displayDescription.contains("café"))
        XCTAssertTrue(task.displayDescription.contains("👩🏽‍💻"))
        XCTAssertTrue(task.displayDescription.contains("日本語"))
    }

    func testParsingFiveThousandLineLedgerPerformance() {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let lines = (0..<5_000).map { index in
            "- [ ] Task \(index) [status: active] [date: 2026-06-14] [time: 09:00-10:00]"
        }

        measure {
            var parsedCount = 0
            for (index, line) in lines.enumerated() {
                if parser.parseTaskLine(
                    rawLine: line,
                    fileURL: fileURL,
                    lineNumber: index,
                    fileModificationDate: nil,
                    projectTitle: "General",
                    isGeneralTask: true
                ) != nil {
                    parsedCount += 1
                }
            }
            XCTAssertEqual(parsedCount, lines.count)
        }
    }

    func testSanitizationAddsStableIDAndPreservesTrailingObsidianBlockID() throws {
        let line = "- [ ] Review vault migration ^obsidian-block"
        let sanitized = try XCTUnwrap(parser.sanitizedCheckboxLine(from: line))

        XCTAssertTrue(sanitized.contains("[status: active] <!-- id: "))
        XCTAssertNotNil(parser.stableID(from: sanitized))
        XCTAssertTrue(sanitized.hasSuffix("^obsidian-block"))
        XCTAssertFalse(sanitized.displayLineWithoutMetadata.contains("<!-- id:"))
    }

    func testSanitizationPreservesExistingStableIDAndBlockID() throws {
        let stableID = "B1F59D13-1728-488D-B3E2-EA64CF3ACCA9"
        let line = "- [ ] Edit title [status: active] <!-- id: \(stableID) --> ^block-1"
        let sanitized = try XCTUnwrap(parser.sanitizedCheckboxLine(from: line))

        XCTAssertEqual(parser.stableID(from: sanitized), stableID.lowercased())
        XCTAssertTrue(sanitized.hasSuffix("^block-1"))
        XCTAssertEqual(sanitized.displayLineWithoutMetadata, "Edit title ^block-1")
    }

    func testStableIDSurvivesReorderOnlyParsing() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let first = "- [ ] First [status: active] <!-- id: 7F81989C-29D9-4E0C-BBBA-40BB7E33D922 -->"
        let second = "- [ ] Second [status: active] <!-- id: 9A832407-D3D5-4AA0-8675-6FC695288EA9 -->"

        let originalFirst = try XCTUnwrap(parser.parseTaskLine(rawLine: first, fileURL: fileURL, lineNumber: 0, fileModificationDate: nil, projectTitle: "General", isGeneralTask: true))
        let reorderedFirst = try XCTUnwrap(parser.parseTaskLine(rawLine: first, fileURL: fileURL, lineNumber: 1, fileModificationDate: nil, projectTitle: "General", isGeneralTask: true))
        let reorderedSecond = try XCTUnwrap(parser.parseTaskLine(rawLine: second, fileURL: fileURL, lineNumber: 0, fileModificationDate: nil, projectTitle: "General", isGeneralTask: true))

        XCTAssertEqual(originalFirst.id, reorderedFirst.id)
        XCTAssertEqual(reorderedFirst.id, reorderedFirst.stableID)
        XCTAssertNotEqual(reorderedFirst.id, reorderedSecond.id)
    }

    func testCompactedContextRetainsExplicitlyReferencedArchivedTask() {
        let oldDate = dateString(daysFromToday: -31)
        let lines = [
            "# Project Notes",
            "- [x] Renew archive permit [status: completed] [date: \(oldDate)]",
            "- [x] Drop quiet completed task [status: completed] [date: \(oldDate)]"
        ]

        let context = parser.compactedContext(
            for: "Licensing",
            rawLines: lines,
            referencedDates: [],
            referencedKeywords: ["archive permit"]
        )

        XCTAssertEqual(context.projectTitle, "Licensing")
        XCTAssertEqual(context.droppedArchiveCount, 1)
        XCTAssertTrue(context.activeLines.contains("Renew archive permit [status: completed] [date: \(oldDate)]"))
        XCTAssertTrue(context.flaggedLines.contains("Renew archive permit [status: completed] [date: \(oldDate)]"))
        XCTAssertFalse(context.activeLines.contains { $0.contains("Drop quiet completed task") })
    }

    func testCompactedContextDroppedArchiveCountOnlyCountsDroppedCompletedTasks() {
        let oldDate = dateString(daysFromToday: -45)
        let recentDate = dateString(daysFromToday: -2)
        let today = dateString(daysFromToday: 0)
        let lines = [
            "- [x] Old completed one [status: completed] [date: \(oldDate)]",
            "- [x] Old completed two [status: completed] [date: \(oldDate)]",
            "- [x] Recent completed [status: completed] [date: \(recentDate)]",
            "- [ ] Active task [status: active] [date: \(today)]",
            "- [x] Referenced old completed [status: completed] [date: \(oldDate)]"
        ]

        let context = parser.compactedContext(
            for: "General",
            rawLines: lines,
            referencedDates: [],
            referencedKeywords: ["Referenced old completed"]
        )

        XCTAssertEqual(context.droppedArchiveCount, 2)
        XCTAssertTrue(context.activeLines.contains("Recent completed [status: completed] [date: \(recentDate)]"))
        XCTAssertTrue(context.activeLines.contains("Active task [status: active] [date: \(today)]"))
        XCTAssertTrue(context.activeLines.contains("Referenced old completed [status: completed] [date: \(oldDate)]"))
        XCTAssertFalse(context.activeLines.contains { $0.contains("Old completed one") })
        XCTAssertFalse(context.activeLines.contains { $0.contains("Old completed two") })
    }

    private func dateString(daysFromToday offset: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(byAdding: .day, value: offset, to: Date())!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func testParsingRecurrenceTagAndLinkTokens() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let rawLine = "- [ ] Weekly team sync #work #project [repeat: weekly] [link](https://example.com) [status: active]"
        let task = try XCTUnwrap(
            parser.parseTaskLine(
                rawLine: rawLine,
                fileURL: fileURL,
                lineNumber: 1,
                fileModificationDate: nil,
                projectTitle: "General",
                isGeneralTask: true
            )
        )

        XCTAssertEqual(task.recurrence, .weekly)
        XCTAssertEqual(task.resolvedTags(), ["work", "project"])
        XCTAssertEqual(task.links.map(\.absoluteString), ["https://example.com"])
        XCTAssertFalse(task.displayDescription.contains("[repeat: weekly]"))
    }

    func testParsesDeadlineTimezoneAnchorAndCompletionTimestamp() throws {
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [x] Review [status: completed] [date: 2026-11-02] [time: 09:00-10:00] [deadline: 2026-11-03] [timezone: America/New_York] [repeat: weekly] [repeat-anchor: completion] [completed-at: 2026-11-02T15:00:00Z]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"), lineNumber: 0,
            fileModificationDate: nil, projectTitle: "General", isGeneralTask: true
        ))
        XCTAssertEqual(task.deadline, "2026-11-03")
        XCTAssertEqual(task.timeZoneIdentifier, "America/New_York")
        XCTAssertEqual(task.recurrenceAnchor, .completion)
        XCTAssertNotNil(task.completedAt)
        XCTAssertTrue(task.warnings.isEmpty)
    }

    func testInvalidTimezoneAndDSTGapProduceWarningsWithoutDroppingDate() throws {
        let invalidZone = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [ ] Call [date: 2026-03-08] [time: 02:30-03:30] [timezone: Mars/Olympus]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"), lineNumber: 0,
            fileModificationDate: nil, projectTitle: "General", isGeneralTask: true
        ))
        XCTAssertTrue(invalidZone.warnings.contains(.invalidTimeZone))
        XCTAssertEqual(invalidZone.scheduledDate, "2026-03-08")

        let dstGap = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [ ] Call [date: 2026-03-08] [time: 02:30-03:30] [timezone: America/New_York]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md"), lineNumber: 0,
            fileModificationDate: nil, projectTitle: "General", isGeneralTask: true
        ))
        XCTAssertTrue(dstGap.warnings.contains(.invalidTime))
        XCTAssertNil(dstGap.scheduledTimeBlock)
        XCTAssertEqual(dstGap.scheduledDate, "2026-03-08")
    }

    func testIndentedTasksPreserveIndentationAndReceiveHierarchy() throws {
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        let parentID = "11111111-1111-1111-1111-111111111111"
        let childID = "22222222-2222-2222-2222-222222222222"
        let grandchildID = "33333333-3333-3333-3333-333333333333"
        let siblingID = "44444444-4444-4444-4444-444444444444"
        let lines = [
            "- [ ] Parent <!-- id: \(parentID) -->",
            "  - [ ] Child <!-- id: \(childID) -->",
            "    - [ ] Grandchild <!-- id: \(grandchildID) -->",
            "- [ ] Sibling <!-- id: \(siblingID) -->"
        ]
        let parsed = try lines.enumerated().map { index, line in
            try XCTUnwrap(parser.parseTaskLine(
                rawLine: line, fileURL: fileURL, lineNumber: index,
                fileModificationDate: nil, projectTitle: "General", isGeneralTask: true
            ))
        }
        let linked = TaskHierarchyBuilder.link(parsed)

        XCTAssertNil(linked[0].parentID)
        XCTAssertEqual(linked[0].subtaskIDs, [childID])
        XCTAssertEqual(linked[1].parentID, parentID)
        XCTAssertEqual(linked[1].subtaskIDs, [grandchildID])
        XCTAssertEqual(linked[2].parentID, childID)
        XCTAssertNil(linked[3].parentID)

        let updated = parser.upsertingToken(named: "priority", value: "P1", in: lines[1])
        XCTAssertTrue(updated.hasPrefix("  - [ ] Child"))
        XCTAssertTrue(updated.contains("[priority: P1] <!-- id: \(childID) -->"))
    }

    private func checkboxPrefix(in line: String) -> String? {
        line.range(of: #"^\s*-\s*\["#, options: .regularExpression)
            .map { String(line[$0]) }
    }

    private func trailingWhitespace(in line: String) -> String {
        String(line.reversed().prefix { $0.isWhitespace }.reversed())
    }
}
