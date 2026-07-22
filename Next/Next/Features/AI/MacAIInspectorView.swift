#if os(macOS)
import SwiftUI

// MARK: - Mac AI Inspector View (M4)
struct MacAIInspectorView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore

    var isStatusLogCollapsed: Bool = true
    var composerText: String = ""

    @State private var uiStatusLogCollapsed: Bool = true
    @State private var uiComposerText: String = ""
    @FocusState private var composerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: WorkspaceStore) {
        self.workspaceStore = store
        self.aiWorkspaceStore = AIWorkspaceStore()
    }

    init(store: WorkspaceStore, aiWorkspaceStore: AIWorkspaceStore) {
        self.workspaceStore = store
        self.aiWorkspaceStore = aiWorkspaceStore
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Inspector Header ────────────────────────────────────────
            inspectorHeader

            Divider()

            contextEngineLog
                .padding(.vertical, 8)

            Divider()

            if let conversation = aiWorkspaceStore.selectedConversation {
                inspectorActivity(for: conversation)
            } else {
                emptyThreadState
            }

            Spacer(minLength: 16)

            Divider()

            // ── Persistent Composer ─────────────────────────────────────
            composerSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.canvas)
        .onAppear {
            uiStatusLogCollapsed = isStatusLogCollapsed
            uiComposerText = composerText
        }
    }

    // MARK: - Inspector Header

    private var inspectorHeader: some View {
        HStack {
            Text("AI Inspector")
                .font(.literarySerif(16, weight: .semibold))
                .foregroundColor(.inkPrimary)

            Spacer()

            // Conversation picker
            Menu {
                if aiWorkspaceStore.conversations.isEmpty {
                    Text("No conversations").foregroundColor(.secondary)
                } else {
                    ForEach(aiWorkspaceStore.conversations) { convo in
                        Button(convo.title) {
                            aiWorkspaceStore.selectConversation(id: convo.id)
                        }
                    }
                }
                Divider()
                Button("New Conversation") {
                    aiWorkspaceStore.prepareForNewConversation()
                }
            } label: {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 13))
                    .foregroundColor(.inkSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.surface)
    }

    // MARK: - Context Engine Log

    private var contextEngineLog: some View {
        DisclosureGroup(
            isExpanded: Binding(
                get: { !uiStatusLogCollapsed },
                set: { uiStatusLogCollapsed = !$0 }
            )
        ) {
                VStack(alignment: .leading, spacing: 4) {
                    contextLogRow("Vault files parsed: \(workspaceStore.projectRoutes.count)")
                    contextLogRow("Tasks loaded: \(workspaceStore.currentTasks.count)")
                    contextLogRow(aiWorkspaceStore.respondingConversationID != nil ? "Status: Responding…" : "Status: Idle")
                }
                .padding(.leading, 2)
                .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Text("CONTEXT ENGINE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.inkMuted)
                Circle()
                    .fill(aiWorkspaceStore.respondingConversationID != nil ? PaperTheme.matcha : PaperTheme.inkFaint)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 12)
    }

    private func contextLogRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .foregroundColor(.inkSecondary)
    }

    // MARK: - Empty State

    private var emptyThreadState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 28))
                .foregroundColor(.inkMuted)
            Text("Start a conversation")
                .font(.system(size: 12))
                .foregroundColor(.inkSecondary)
            Text("Ask about your tasks, get scheduling suggestions, or have Next draft new tasks for you.")
                .font(.system(size: 11))
                .foregroundColor(.inkMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
    }

    // MARK: - Compact Inspector Activity

    private func inspectorActivity(for conversation: Conversation) -> some View {
        ScrollView(showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(conversation.messages.suffix(6))) { message in
                    AIInspectorActivityRow(message: message) { proposal in
                        aiWorkspaceStore.confirmProposal(proposal, in: conversation.id, using: workspaceStore)
                    }

                    if message.id != conversation.messages.last?.id {
                        Divider()
                            .padding(.leading, 12)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Composer

    private var composerSection: some View {
        VStack(spacing: 0) {
            MacAIComposerView(
                text: $uiComposerText,
                onSend: sendMessage,
                isResponding: aiWorkspaceStore.respondingConversationID != nil
            )
        }
        .background(Color.linen)
    }

    // MARK: - Actions

    func sendMessage() {
        let text = uiComposerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        uiComposerText = ""
        Task {
            await aiWorkspaceStore.sendMessage(text, using: workspaceStore)
        }
    }

    func approveProposal(proposalID: String) {
        for conversation in aiWorkspaceStore.conversations {
            for message in conversation.messages {
                if let proposal = message.proposal, proposal.id.uuidString == proposalID {
                    aiWorkspaceStore.confirmProposal(proposal, in: conversation.id, using: workspaceStore)
                    return
                }
            }
        }
    }

    func dismissProposal(proposalID: String) {
        // No-op: dismissal is handled inline in the proposal card view
    }
}

private struct AIInspectorActivityRow: View {
    let message: ChatMessage
    let confirmProposal: (AITaskProposal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(message.sender == .user ? "You" : "Assistant")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.inkMuted)

                Spacer()

                Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Color.inkSecondary)
            }

            if !message.text.isEmpty {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(message.proposal == nil ? 2 : 1)
                    .textSelection(.enabled)
            }

            if let proposal = message.proposal {
                AIProposalCard(proposal: proposal) {
                    confirmProposal(proposal)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

// MARK: - Mac AI Composer View

struct MacAIComposerView: View {
    @Binding var text: String
    let onSend: () -> Void
    let isResponding: Bool

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            // Multi-line TextEditor with placeholder
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Do anything…")
                        .font(.system(size: 11))
                        .foregroundColor(.inkMuted)
                        .padding(.top, 6)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $text)
                    .font(.system(size: 11))
                    .frame(minHeight: 32, maxHeight: 80)
                    .focused($isFocused)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .onKeyPress(.return, phases: .down) { keyPress in
                        if keyPress.modifiers.contains(.shift) {
                            // Shift+Enter: insert newline (default behavior)
                            return .ignored
                        } else {
                            // Enter: send message
                            onSend()
                            return .handled
                        }
                    }
            }

            if isResponding {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 26, height: 26)
            } else {
                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(
                            text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? .inkMuted
                                : .steelBlue
                        )
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
                .frame(width: 26, height: 26)
            }
        }
        .padding(6)
        .paperSurface(
            fill: Color.surfaceEditor,
            stroke: isFocused ? PaperTheme.steelBlue : PaperTheme.softLine
        )
        .padding(10)
        .background(Color.surfaceOverlay)
    }
}
#endif
