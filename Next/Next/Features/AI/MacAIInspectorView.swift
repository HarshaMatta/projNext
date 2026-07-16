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
        VStack(spacing: 0) {
            // ── Inspector Header ────────────────────────────────────────
            inspectorHeader

            Divider()

            contextEngineLog
                .padding(.vertical, 8)

            Divider()

            if let conversation = aiWorkspaceStore.selectedConversation {
                AIConversationThreadView(
                    conversation: conversation,
                    showsIndicators: true
                ) { proposal in
                    aiWorkspaceStore.confirmProposal(proposal, in: conversation.id, using: workspaceStore)
                }
                .padding(.horizontal, 12)
            } else {
                emptyThreadState
            }

            Divider()

            // ── Persistent Composer ─────────────────────────────────────
            composerSection
        }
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
        .paperSurface(fill: Color.surface, stroke: PaperTheme.emphasisLine, shadow: true)
        .padding(10)
    }

    // MARK: - Context Engine Log

    private var contextEngineLog: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: {
                PaperMotion.perform(.spring(response: 0.28, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                    uiStatusLogCollapsed.toggle()
                }
            }) {
                HStack(spacing: 4) {
                    Image(systemName: uiStatusLogCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.inkMuted)
                    Text("CONTEXT ENGINE")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.inkMuted)
                    Spacer()
                    Circle()
                        .fill(aiWorkspaceStore.respondingConversationID != nil ? Color.green : Color.inkMuted.opacity(0.4))
                        .frame(width: 6, height: 6)
                }
            }
            .buttonStyle(.plain)

            if !uiStatusLogCollapsed {
                VStack(alignment: .leading, spacing: 4) {
                    contextLogRow("Vault files parsed: \(workspaceStore.projectRoutes.count)")
                    contextLogRow("Tasks loaded: \(workspaceStore.currentTasks.count)")
                    contextLogRow(aiWorkspaceStore.respondingConversationID != nil ? "Status: Responding…" : "Status: Idle")
                }
                .padding(8)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine)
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

// MARK: - Mac AI Composer View

struct MacAIComposerView: View {
    @Binding var text: String
    let onSend: () -> Void
    let isResponding: Bool

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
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
            .padding(6)
            .paperSurface(
                fill: Color.surfaceEditor,
                stroke: isFocused ? Color.steelBlue.opacity(0.7) : PaperTheme.softLine
            )

            // Responding indicator or send hint
            if isResponding {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 20, height: 20)
            }
        }
        .padding(10)
        .background(Color.surfaceOverlay)
    }
}
#endif
