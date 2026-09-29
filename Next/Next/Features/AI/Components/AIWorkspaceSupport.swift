import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum AIWorkspaceLayout {
    static let defaultBottomPadding: CGFloat = 10
    static let minimumSidebarWidth: CGFloat = 280
    static let maximumSidebarWidth: CGFloat = 420
    static let headerButtonSize: CGFloat = 44
    static let bottomAnchorID = "ai-conversation-bottom-anchor"
    /// Clears the safe-area composer so the final proposal card remains fully scrollable.
    static let composerClearance: CGFloat = 96
    /// Keeps the floating jump control visually separated from the composer container.
    static let jumpButtonBottomPadding: CGFloat = 16
    static let messageMaximumWidth: CGFloat = 440
    static let proposalWidthFraction: CGFloat = 0.76
    static let verificationCommand = "xcodebuild -project Next.xcodeproj -scheme Next -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/next-derived CODE_SIGNING_ALLOWED=NO build"
}

nonisolated enum AIProposalStatus: Equatable, Sendable {
    case ready
    case needsReview(Int)
    case applied
    case dismissed

    var label: String {
        switch self {
        case .ready: "Ready to approve"
        case let .needsReview(count): "\(count) need review"
        case .applied: "Applied"
        case .dismissed: "Dismissed"
        }
    }
}

/// A single live interpretation of a proposal shared by the thread card,
/// review sheet, and conversation sidebar.
nonisolated struct AIProposalPresentation: Sendable {
    let proposal: AITaskProposal
    let issues: [AIProposalValidationIssue]

    init(
        proposal: AITaskProposal,
        knownProjects: [String],
        currentTasks: [TaskItem]
    ) {
        self.proposal = proposal
        self.issues = AIProposalValidator.validate(
            items: proposal.items,
            knownProjects: knownProjects,
            currentTasks: currentTasks
        )
    }

    var eyebrow: String {
        guard let operation = proposal.items.first?.operation,
              proposal.items.allSatisfy({ $0.operation == operation }) else {
            return "PROPOSED TASKS"
        }
        return switch operation {
        case .create: "PROPOSED TASKS"
        case .scheduleExisting: "PROPOSED SCHEDULE"
        case .completeExisting: "PROPOSED COMPLETIONS"
        case .reopenExisting: "PROPOSED REOPENINGS"
        case .createProject: "CREATE PROJECT"
        case .renameProject: "RENAME PROJECT"
        case .deleteProject: "DELETE PROJECT"
        }
    }

    var title: String {
        guard let operation = proposal.items.first?.operation else { return "Proposal" }
        let count = proposal.items.count
        return switch operation {
        case .create: count == 1 ? "1 proposed task" : "\(count) proposed tasks"
        case .scheduleExisting: count == 1 ? "1 task to schedule" : "\(count) tasks to schedule"
        case .completeExisting: count == 1 ? "Complete 1 task" : "Complete \(count) tasks"
        case .reopenExisting: count == 1 ? "Reopen 1 task" : "Reopen \(count) tasks"
        case .createProject, .renameProject, .deleteProject:
            proposal.items.first?.displayText ?? "Project change"
        }
    }

    var subtitle: String {
        let projectCount = Set(proposal.items.map(\.targetProject)).count
        let taskLabel = proposal.items.count == 1 ? "1 task" : "\(proposal.items.count) tasks"
        let projectLabel = projectCount == 1 ? "1 project" : "\(projectCount) projects"
        return "\(taskLabel) across \(projectLabel)"
    }

    var preview: String {
        let titles = proposal.items.prefix(2).map(\.displayText)
        let remainder = proposal.items.count - titles.count
        let base = titles.joined(separator: " · ")
        return remainder > 0 ? "\(base) · +\(remainder) more" : base
    }

    var issuesByItemID: [UUID: [AIProposalValidationIssue]] {
        Dictionary(grouping: issues.compactMap { issue in
            issue.itemID.map { ($0, issue) }
        }, by: \.0).mapValues { $0.map(\.1) }
    }

    var proposalWideIssues: [AIProposalValidationIssue] {
        issues.filter { $0.itemID == nil }
    }

    var blockingItemIDs: Set<UUID> {
        Set(issues.filter { $0.severity == .blocking }.compactMap(\.itemID))
    }

    var hasProposalWideBlocker: Bool {
        proposalWideIssues.contains { $0.severity == .blocking }
    }

    var approvableItemIDs: Set<UUID> {
        Set(proposal.items.map(\.id)).subtracting(blockingItemIDs)
    }

    var issueCount: Int {
        let affectedRows = Set(issues.compactMap(\.itemID)).count
        return affectedRows + proposalWideIssues.count
    }

    var status: AIProposalStatus {
        switch proposal.disposition {
        case .approved: return .applied
        case .discarded: return .dismissed
        case .pending:
            return issues.isEmpty ? .ready : .needsReview(max(issueCount, 1))
        }
    }

    var sidebarPreview: String {
        "Proposal · \(status.label)"
    }
}

nonisolated struct ChatSession: Identifiable {
    let id: UUID
    let title: String
    let preview: String
    let relativeTimestamp: String
    let proposalStatus: AIProposalStatus?

    init(
        conversation: Conversation,
        knownProjects: [String] = [],
        currentTasks: [TaskItem] = []
    ) {
        id = conversation.id
        title = conversation.title
        if let proposal = conversation.messages.reversed().compactMap(\.proposal).first {
            let presentation = AIProposalPresentation(
                proposal: proposal,
                knownProjects: knownProjects,
                currentTasks: currentTasks
            )
            preview = presentation.sidebarPreview
            proposalStatus = presentation.status
        } else {
            preview = conversation.messages.last?.text ?? ""
            proposalStatus = nil
        }
        relativeTimestamp = conversation.updatedAt.relativeTimestampLabel
    }
}

enum AIWorkspacePasteboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif
    }
}

extension View {
    @ViewBuilder
    func nextInteractiveKeyboardDismissal() -> some View {
        #if os(visionOS)
        self
        #else
        scrollDismissesKeyboard(.interactively)
        #endif
    }
}

nonisolated private enum ChatFormatters {
    nonisolated(unsafe) static let relativeDateTimeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()
}

extension Date {
    nonisolated var relativeTimestampLabel: String {
        ChatFormatters.relativeDateTimeFormatter.localizedString(for: self, relativeTo: .now)
    }
}
