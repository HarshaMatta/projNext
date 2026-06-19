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
    @Namespace private var bottomID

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

            // ── Scrollable Thread Area ──────────────────────────────────
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        // Context Engine Log (collapsible)
                        contextEngineLog

                        Divider()

                        // Message thread
                        if let conversation = aiWorkspaceStore.selectedConversation {
                            threadMessages(conversation: conversation, proxy: proxy)
                        } else {
                            emptyThreadState
                        }

                        // Scroll anchor
                        Color.clear
                            .frame(height: 1)
                            .id(bottomID)
                    }
                    .padding(.vertical, 12)
                }
                .onChange(of: aiWorkspaceStore.selectedConversation?.messages.count) { _, _ in
                    withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
                }
            }

            Divider()

            // ── Persistent Composer ─────────────────────────────────────
            composerSection
        }
        .background(Color.pressedCotton)
        .onAppear {
            uiStatusLogCollapsed = isStatusLogCollapsed
            uiComposerText = composerText
        }
    }

    // MARK: - Inspector Header

    private var inspectorHeader: some View {
        HStack {
            Text("AI Inspector")
                .font(.system(size: 12, weight: .semibold))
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
        .background(Color.linen)
    }

    // MARK: - Context Engine Log

    private var contextEngineLog: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { withAnimation { uiStatusLogCollapsed.toggle() } }) {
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
                .background(Color.linen)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 12)
    }

    private func contextLogRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .foregroundColor(.inkSecondary)
    }

    // MARK: - Thread Messages

    private func threadMessages(conversation: Conversation, proxy: ScrollViewProxy) -> some View {
        ForEach(conversation.messages) { message in
            VStack(alignment: message.sender == .user ? .trailing : .leading, spacing: 6) {
                // Message bubble
                messageBubble(message: message)

                // Proposal card (if present)
                if let proposal = message.proposal {
                    MacAIProposalCard(
                        proposal: proposal,
                        onApprove: {
                            aiWorkspaceStore.confirmProposal(proposal, in: conversation.id, using: workspaceStore)
                        },
                        onDismiss: {
                            // Dismiss: no-op stub; future: call dismiss on store
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: message.sender == .user ? .trailing : .leading)
            .padding(.horizontal, 12)
        }
    }

    private func messageBubble(message: ChatMessage) -> some View {
        Group {
            if message.sender == .user {
                Text(message.text)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.steelBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if message.sender == .system {
                Text(message.text)
                    .font(.system(size: 11))
                    .foregroundColor(.inkSecondary)
                    .italic()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            } else {
                Text(message.text)
                    .font(.system(size: 12))
                    .foregroundColor(.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.linen)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
                    )
            }
        }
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

// MARK: - Mac AI Proposal Card

struct MacAIProposalCard: View {
    let proposal: AITaskProposal
    let onApprove: () -> Void
    let onDismiss: () -> Void

    @State private var isApproved: Bool = false
    @State private var isDismissed: Bool = false

    var body: some View {
        if !isApproved && !isDismissed {
            VStack(alignment: .leading, spacing: 10) {
                // Monospace preview of the proposed task line
                Text(proposal.proposedTaskLine)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundColor(.inkPrimary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.pressedCotton)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                if let projectTitle = proposal.preferredProjectTitle {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                            .foregroundColor(.inkMuted)
                        Text(projectTitle)
                            .font(.system(size: 10))
                            .foregroundColor(.inkSecondary)
                    }
                }

                HStack(spacing: 8) {
                    Button("Approve & inject") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            isApproved = true
                        }
                        onApprove()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(red: 90/255, green: 122/255, blue: 90/255))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .buttonStyle(.plain)

                    Button("Dismiss") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            isDismissed = true
                        }
                        onDismiss()
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.inkSecondary)
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.linen)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.black.opacity(0.1), lineWidth: 0.5)
            )
        } else if isApproved {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(Color(red: 90/255, green: 122/255, blue: 90/255))
                    .font(.system(size: 12))
                Text("Task added to your vault")
                    .font(.system(size: 11))
                    .foregroundColor(.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .transition(.opacity.combined(with: .scale))
        }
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
            .background(Color.pressedCotton)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isFocused ? Color.steelBlue.opacity(0.5) : Color.black.opacity(0.1), lineWidth: 0.5)
            )

            // Responding indicator or send hint
            if isResponding {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 20, height: 20)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}
#endif
