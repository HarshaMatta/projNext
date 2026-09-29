import SwiftUI

struct AIConversationDetailView: View {
    let conversation: Conversation
    @ObservedObject var workspaceStore: WorkspaceStore
    let isResponding: Bool
    let isAvailable: Bool
    let backAction: (() -> Void)?
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    var sourceLabel: String = "AI source"
    var attachText: () -> Void = {}
    var selectSource: (AIPrivacyMode) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var stopResponding: () -> Void = {}
    let sendMessage: (String) -> Void
    let confirmProposal: (AITaskProposal) async -> Bool
    let discardProposal: (UUID) -> Void
    let regenerateProposal: (UUID) async -> Bool
    let retryMessage: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            threadHeader

            conversationContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

            composerSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surfaceMuted)
        .onAppear {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 200_000_000)
                composerFocus.wrappedValue = true
            }
        }
    }

    private var threadHeader: some View {
        HStack(spacing: 12) {
            Text(conversation.title.isEmpty ? "New Conversation" : conversation.title)
                .font(.editorialSans(14, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)
                .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Circle()
                    .fill(isAvailable ? Color.green : Color.inkFaint)
                    .frame(width: 6, height: 6)

                Text(sourceLabel)
                    .font(.organicMono(11))
                    .foregroundStyle(Color.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.surfaceMuted)
        .overlay(
            Rectangle()
                .fill(PaperTheme.softLine)
                .frame(height: PaperTheme.borderWidth),
            alignment: .bottom
        )
    }

    private var conversationContent: some View {
        AIConversationThreadView(
            conversation: conversation,
            workspaceStore: workspaceStore,
            isInputFocused: composerFocus.wrappedValue,
            confirmProposal: confirmProposal,
            discardProposal: discardProposal,
            regenerateProposal: regenerateProposal,
            retryMessage: retryMessage
        )
    }

    private var composerSection: some View {
        VStack(spacing: 8) {
            AIQuickPromptRow(sendMessage: sendMessage)

            AIMessageComposer(
                isResponding: isResponding,
                isAvailable: isAvailable,
                placeholder: "Ask for follow-up changes",
                composerFocus: composerFocus,
                draftResetSeed: draftResetSeed,
                sourceLabel: sourceLabel,
                attachText: attachText,
                selectSource: selectSource,
                openSettings: openSettings,
                stopResponding: stopResponding,
                sendMessage: sendMessage
            )
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(Color.surfaceMuted)
        .overlay(
            Rectangle()
                .fill(PaperTheme.softLine)
                .frame(height: PaperTheme.borderWidth),
            alignment: .top
        )
        .layoutPriority(2)
        .accessibilityIdentifier("ai.composerSection")
    }

}

struct AIQuickPrompt: Identifiable, Equatable {
    let title: String
    let detail: String
    let symbolName: String
    let prompt: String

    var id: String { title }

    static let all = [
        AIQuickPrompt(
            title: "Plan my day",
            detail: "Prioritize today and make a realistic plan.",
            symbolName: "sun.max",
            prompt: "Plan my day using my open tasks, deadlines, schedule, and available time."
        ),
        AIQuickPrompt(
            title: "Plan my week",
            detail: "Build a balanced week from open work.",
            symbolName: "calendar",
            prompt: "Plan my week and propose where my important unscheduled tasks should go."
        ),
        AIQuickPrompt(
            title: "Capture tasks from notes",
            detail: "Turn rough notes into reviewable tasks.",
            symbolName: "text.badge.plus",
            prompt: "Help me turn my notes into a clean task proposal. Ask me to paste or attach the notes."
        ),
        AIQuickPrompt(
            title: "Review overdue work",
            detail: "Find overdue items and recommend next steps.",
            symbolName: "exclamationmark.clock",
            prompt: "Review my overdue work, summarize what needs attention, and suggest the best next steps."
        ),
        AIQuickPrompt(
            title: "Reschedule unfinished tasks",
            detail: "Move unfinished work into open time.",
            symbolName: "arrow.triangle.2.circlepath",
            prompt: "Find my unfinished scheduled tasks and propose new times for them."
        )
    ]
}

struct AIQuickPromptRow: View {
    let sendMessage: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AIQuickPrompt.all) { prompt in
                    Button {
                        sendMessage(prompt.prompt)
                    } label: {
                        Label(prompt.title, systemImage: prompt.symbolName)
                            .font(.editorialSans(12, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.surfaceElevated, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.quickPrompt.\(prompt.id)")
                }
            }
        }
        .accessibilityLabel("Quick prompts")
    }
}
