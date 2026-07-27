import XCTest
import UniformTypeIdentifiers
@testable import Next

final class FoundationsTests: XCTestCase {
    func testTimeRangeParsing() {
        let block = TimeIntervalBlock(rawValue: "09:00-10:30")

        XCTAssertEqual(block.startHour, 9)
        XCTAssertEqual(block.startMinute, 0)
        XCTAssertEqual(block.endHour, 10)
        XCTAssertEqual(block.endMinute, 30)
        XCTAssertEqual(block.durationInMinutes, 90)
    }

    func testMalformedTimeFallback() {
        let malformedBlock = TimeIntervalBlock(rawValue: "not a time")
        let singleTimestampBlock = TimeIntervalBlock(rawValue: "14:00")

        XCTAssertEqual(malformedBlock.startHour, 0)
        XCTAssertEqual(malformedBlock.startMinute, 0)
        XCTAssertEqual(malformedBlock.endHour, 1)
        XCTAssertEqual(malformedBlock.endMinute, 0)
        XCTAssertEqual(malformedBlock.durationInMinutes, 60)

        XCTAssertEqual(singleTimestampBlock.startHour, 14)
        XCTAssertEqual(singleTimestampBlock.endHour, 15)
        XCTAssertEqual(singleTimestampBlock.durationInMinutes, 60)
    }

    func testFrontmatterExtraction() {
        let contents = """
        ---
        title: Deal Review
        color: "terracotta"
        ---

        # Body
        color: slate
        """

        let parser = ProjectFrontmatterParser()

        XCTAssertEqual(parser.colorValue(from: contents), "terracotta")
        XCTAssertEqual(parser.palette(from: contents), .terracotta)
    }

    func testFrontmatterMutationPreservesUnknownKeysAndCRLF() {
        let original = "---\r\ntitle: Alpha\r\nowner: Ada\r\ncolor: slate\r\n---\r\n\r\nBody\r\n"
        let result = ProjectFrontmatterParser().mutating(
            contents: original,
            updates: ["color": "\"terracotta\"", "icon": "rocket"]
        )

        XCTAssertTrue(result.contains("owner: Ada\r\n"))
        XCTAssertTrue(result.contains("color: \"terracotta\"\r\n"))
        XCTAssertTrue(result.contains("icon: rocket\r\n"))
        XCTAssertTrue(result.hasSuffix("\r\n\r\nBody\r\n"))
        XCTAssertFalse(result.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    func testPaperAccessibilityPolicyUsesSolidBackingForReducedTransparency() {
        let policy = PaperAccessibilityPolicy(
            reduceTransparency: true,
            increasedContrast: false,
            showBorders: false
        )

        XCTAssertTrue(policy.usesSolidBacking)
        XCTAssertEqual(policy.borderWidth(base: 0.5), 0.9)
    }

    func testTaskExportBuilderProducesMarkdown() {
        let markdown = TaskExportBuilder.markdown(from: [], projectTitle: "Next")
        XCTAssertTrue(markdown.hasPrefix("# Next — Task Export"))
        XCTAssertTrue(TaskExportDocument.readableContentTypes.contains(.plainText))
    }

    func testPaperAccessibilityPolicyStrengthensBorders() {
        let contrastPolicy = PaperAccessibilityPolicy(
            reduceTransparency: false,
            increasedContrast: true,
            showBorders: false
        )
        let showBordersPolicy = PaperAccessibilityPolicy(
            reduceTransparency: false,
            increasedContrast: false,
            showBorders: true
        )

        XCTAssertTrue(contrastPolicy.strengthensSeparation)
        XCTAssertEqual(contrastPolicy.borderWidth(base: 0.5), 0.9)
        XCTAssertTrue(showBordersPolicy.strengthensSeparation)
        XCTAssertEqual(showBordersPolicy.borderWidth(base: 0.5), 1.25)
    }
}
