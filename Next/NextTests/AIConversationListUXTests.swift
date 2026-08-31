import XCTest
import SwiftUI
@testable import Next

final class AIConversationListUXTests: XCTestCase {
    func testLandingPageOffersEveryRequiredQuickAction() {
        XCTAssertEqual(
            AIQuickPrompt.all.map(\.title),
            [
                "Plan my day",
                "Plan my week",
                "Capture tasks from notes",
                "Review overdue work",
                "Reschedule unfinished tasks"
            ]
        )
        XCTAssertTrue(AIQuickPrompt.all.allSatisfy { !$0.prompt.isEmpty && !$0.detail.isEmpty })
    }

    func testChatSessionProjection() {
        let now = Date()
        let conversation = Conversation(
            id: UUID(),
            title: "Test Conversation",
            messages: [
                ChatMessage(
                    id: UUID(),
                    sender: .user,
                    text: "Hello world",
                    timestamp: now
                )
            ],
            updatedAt: now
        )

        let chat = ChatSession(conversation: conversation)

        XCTAssertEqual(chat.id, conversation.id)
        XCTAssertEqual(chat.title, "Test Conversation")
        XCTAssertEqual(chat.preview, "Hello world")
        XCTAssertFalse(chat.relativeTimestamp.isEmpty)
    }

    func testRelativeTimestampLabelCaching() {
        let pastDate = Date().addingTimeInterval(-3600)
        let label = pastDate.relativeTimestampLabel

        XCTAssertFalse(label.isEmpty)
    }

    func testAIConversationListRowInitialization() {
        let conversation = Conversation(
            id: UUID(),
            title: "Row Test",
            messages: [
                ChatMessage(id: UUID(), sender: .assistant, text: "Sample preview", timestamp: Date())
            ],
            updatedAt: Date()
        )
        let chat = ChatSession(conversation: conversation)
        var deleted = false

        let rowUnselected = AIConversationListRow(chat: chat, isSelected: false) {
            deleted = true
        }
        let rowSelected = AIConversationListRow(chat: chat, isSelected: true) {
            deleted = true
        }

        XCTAssertFalse(rowUnselected.isSelected)
        XCTAssertTrue(rowSelected.isSelected)
        XCTAssertFalse(deleted)
    }

    func testProposalPresentationDistinguishesCleanWarningAndAppliedStates() {
        let item = AITaskProposalItem(
            displayText: "Draft launch brief",
            proposedTaskLine: "- [ ] Draft launch brief [status: active]",
            preferredProjectTitle: "General",
            operation: .create
        )
        let clean = AIProposalPresentation(
            proposal: AITaskProposal(items: [item]),
            knownProjects: ["General"],
            currentTasks: []
        )
        XCTAssertEqual(clean.status, .ready)
        XCTAssertEqual(clean.approvableItemIDs, Set([item.id]))
        XCTAssertEqual(clean.sidebarPreview, "Proposal · Ready to approve")

        let warningItem = AITaskProposalItem(
            displayText: "Prepare launch",
            proposedTaskLine: "- [ ] Prepare launch [status: active]",
            preferredProjectTitle: "New Project",
            operation: .create
        )
        let warning = AIProposalPresentation(
            proposal: AITaskProposal(items: [warningItem]),
            knownProjects: ["General"],
            currentTasks: []
        )
        XCTAssertEqual(warning.status, .needsReview(1))
        XCTAssertTrue(warning.approvableItemIDs.contains(warningItem.id))

        let applied = AIProposalPresentation(
            proposal: AITaskProposal(items: [item], disposition: .approved),
            knownProjects: ["General"],
            currentTasks: []
        )
        XCTAssertEqual(applied.status, .applied)
    }

    func testBlockingItemIssueIsAttachedAndExcludedFromApproval() {
        let staleItem = AITaskProposalItem(
            displayText: "Schedule missing task",
            proposedTaskLine: "- [ ] Schedule missing task [status: scheduled] [date: 2026-08-26] [time: 09:00-10:00]",
            preferredProjectTitle: "General",
            operation: .scheduleExisting,
            sourceStableID: "missing-id"
        )
        let presentation = AIProposalPresentation(
            proposal: AITaskProposal(items: [staleItem]),
            knownProjects: ["General"],
            currentTasks: []
        )

        XCTAssertEqual(presentation.status, .needsReview(1))
        XCTAssertEqual(presentation.blockingItemIDs, Set([staleItem.id]))
        XCTAssertTrue(presentation.approvableItemIDs.isEmpty)
        XCTAssertEqual(presentation.issuesByItemID[staleItem.id]?.first?.code, "stale_task_identity")
    }

    func testChatSessionUsesLatestProposalStatusAsSidebarPreview() {
        let proposal = AITaskProposal(
            displayText: "Draft launch brief",
            proposedTaskLine: "- [ ] Draft launch brief [status: active]",
            preferredProjectTitle: "General"
        )
        let conversation = Conversation(
            title: "Launch",
            messages: [
                ChatMessage(sender: .user, text: "Create a launch brief"),
                ChatMessage(sender: .assistant, text: "Ready", proposal: proposal)
            ]
        )
        let chat = ChatSession(
            conversation: conversation,
            knownProjects: ["General"],
            currentTasks: []
        )

        XCTAssertEqual(chat.proposalStatus, .ready)
        XCTAssertEqual(chat.preview, "Proposal · Ready to approve")
    }
}
