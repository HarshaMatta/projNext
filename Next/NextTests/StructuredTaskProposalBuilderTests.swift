import XCTest
@testable import Next

final class StructuredTaskProposalBuilderTests: XCTestCase {
    func testBuildsScheduledProposalUsingCloudNormalizationRules() {
        let response = StructuredTaskProposalBuilder.proposal(
            from: StructuredTaskPayload(
                tasks: [
                    StructuredTaskItem(
                        title: "Dentist appointment",
                        project: " Health ",
                        date: "2026-08-12",
                        timeWindow: "15:00-16:00"
                    )
                ]
            ),
            originalPrompt: "Schedule my dentist appointment"
        )

        guard case let .proposal(proposal) = response, let item = proposal.items.first else {
            return XCTFail("Expected a task proposal")
        }
        XCTAssertEqual(item.displayText, "Dentist appointment")
        XCTAssertEqual(
            item.proposedTaskLine,
            "- [ ] Dentist appointment [status: scheduled] [date: 2026-08-12] [time: 15:00-16:00]"
        )
        XCTAssertEqual(item.preferredProjectTitle, "Health")
        XCTAssertEqual(item.operation, .create)
    }

    func testRejectsInvalidDateAndNormalizesEqualTimeRange() {
        let response = StructuredTaskProposalBuilder.proposal(
            from: StructuredTaskPayload(
                tasks: [
                    StructuredTaskItem(
                        title: "Call Alex",
                        project: nil,
                        date: "2026-02-30",
                        timeWindow: "15:00-15:00"
                    )
                ]
            ),
            originalPrompt: "Call Alex at 3"
        )

        guard case let .proposal(proposal) = response, let item = proposal.items.first else {
            return XCTFail("Expected a task proposal")
        }
        XCTAssertEqual(
            item.proposedTaskLine,
            "- [ ] Call Alex [status: active] [time: 15:00-16:00]"
        )
        XCTAssertEqual(item.preferredProjectTitle, "General")
    }

    @available(iOS 26.0, macOS 26.0, *)
    func testAppleAndCloudBatchesProduceEquivalentProposalItems() {
        let cloudResponse = StructuredTaskProposalBuilder.proposal(
            from: StructuredTaskPayload(
                tasks: [
                    StructuredTaskItem(
                        title: "Review budget",
                        project: "Finance",
                        date: "2026-08-12",
                        timeWindow: "09:00-10:00"
                    ),
                    StructuredTaskItem(
                        title: "Draft summary",
                        project: nil,
                        date: "2026-08-13",
                        timeWindow: nil
                    )
                ]
            ),
            originalPrompt: "Review the budget tomorrow at 9"
        )
        let appleResponse = StructuredTaskProposalBuilder.proposal(
            from: AppleGeneratedTaskBatch(
                tasks: [
                    AppleGeneratedTask(
                        title: "Review budget",
                        project: "Finance",
                        date: "2026-08-12",
                        timeWindow: "09:00-10:00"
                    ),
                    AppleGeneratedTask(
                        title: "Draft summary",
                        project: nil,
                        date: "2026-08-13",
                        timeWindow: nil
                    )
                ]
            ),
            originalPrompt: "Review the budget tomorrow at 9"
        )

        guard
            case let .proposal(cloudProposal) = cloudResponse,
            case let .proposal(appleProposal) = appleResponse
        else {
            return XCTFail("Expected task proposals")
        }

        XCTAssertEqual(cloudProposal.items.map(\.displayText), appleProposal.items.map(\.displayText))
        XCTAssertEqual(cloudProposal.items.map(\.proposedTaskLine), appleProposal.items.map(\.proposedTaskLine))
        XCTAssertEqual(cloudProposal.items.map(\.preferredProjectTitle), appleProposal.items.map(\.preferredProjectTitle))
        XCTAssertEqual(cloudProposal.items.count, 2)
        XCTAssertTrue(cloudProposal.items[0].proposedTaskLine.contains("[status: scheduled]"))
        XCTAssertTrue(cloudProposal.items[1].proposedTaskLine.contains("[status: active]"))
        XCTAssertTrue(cloudProposal.items.allSatisfy { $0.operation == .create })
    }

    func testLegacyProposalWithoutOperationOrDispositionDecodesAsCreatePending() throws {
        let data = Data(
            """
            {
              "id":"11111111-1111-1111-1111-111111111111",
              "items":[{
                "id":"22222222-2222-2222-2222-222222222222",
                "displayText":"Legacy",
                "proposedTaskLine":"- [ ] Legacy [status: active]",
                "preferredProjectTitle":null,
                "isSelected":true,
                "sourceStableID":null
              }]
            }
            """.utf8
        )

        let proposal = try JSONDecoder().decode(AITaskProposal.self, from: data)

        XCTAssertEqual(proposal.disposition, .pending)
        XCTAssertEqual(proposal.items.first?.operation, .create)
        XCTAssertNil(proposal.scopeMetadata)
    }

    func testScopedProposalMetadataRoundTrips() throws {
        let proposal = AITaskProposal(
            items: [
                AITaskProposalItem(
                    displayText: "Scoped",
                    proposedTaskLine: "- [ ] Scoped [status: scheduled] <!-- id: scoped -->",
                    preferredProjectTitle: "Workspace",
                    operation: .scheduleExisting,
                    sourceStableID: "scoped"
                )
            ],
            scopeMetadata: AITaskProposalScopeMetadata(
                scope: .project("Workspace"),
                requestedCount: 1,
                resolvedCount: 1
            )
        )

        let decoded = try JSONDecoder().decode(
            AITaskProposal.self,
            from: JSONEncoder().encode(proposal)
        )

        XCTAssertEqual(decoded, proposal)
    }
}
