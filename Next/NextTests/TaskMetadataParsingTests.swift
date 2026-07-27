import XCTest
@testable import Next

final class TaskMetadataParsingTests: XCTestCase {
    func testParsingRecurrenceTagAndLinkTokens() throws {
        let tempDir = try makeTemporaryDirectory()
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let parser = MarkdownTaskParser()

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
        XCTAssertEqual(task.tags, ["work", "project"])
        XCTAssertEqual(task.links.map(\.absoluteString), ["https://example.com"])
        XCTAssertFalse(task.displayDescription.contains("[repeat: weekly]"))
    }
}
