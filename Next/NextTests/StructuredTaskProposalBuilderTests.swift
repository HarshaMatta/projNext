import XCTest
@testable import Next

final class StructuredTaskProposalBuilderTests: XCTestCase {
    func testBuildsScheduledProposalUsingCloudNormalizationRules() {
        let response = StructuredTaskProposalBuilder.proposal(
            from: StructuredTaskPayload(
                title: "Dentist appointment",
                date: "2026-08-12",
                time: "15:00-16:00",
                project: " Health ",
                status: "active"
            ),
            originalPrompt: "Schedule my dentist appointment"
        )

        guard case let .proposal(proposal) = response else {
            return XCTFail("Expected a task proposal")
        }
        XCTAssertEqual(proposal.displayText, "Dentist appointment")
        XCTAssertEqual(
            proposal.proposedTaskLine,
            "- [ ] Dentist appointment [status: scheduled] [date: 2026-08-12] [time: 15:00-16:00]"
        )
        XCTAssertEqual(proposal.preferredProjectTitle, "Health")
    }

    func testRejectsInvalidDateAndNormalizesEqualTimeRange() {
        let response = StructuredTaskProposalBuilder.proposal(
            from: StructuredTaskPayload(
                title: "Call Alex",
                date: "2026-02-30",
                time: "15:00-15:00",
                project: nil,
                status: "scheduled"
            ),
            originalPrompt: "Call Alex at 3"
        )

        guard case let .proposal(proposal) = response else {
            return XCTFail("Expected a task proposal")
        }
        XCTAssertEqual(
            proposal.proposedTaskLine,
            "- [ ] Call Alex [status: active] [time: 15:00-16:00]"
        )
        XCTAssertEqual(proposal.preferredProjectTitle, "General")
    }
}
