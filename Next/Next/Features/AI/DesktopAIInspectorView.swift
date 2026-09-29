import SwiftUI

// MARK: - Desktop AI Inspector View
struct DesktopAIInspectorView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    let activeTab: WorkspaceTab

    var isStatusLogCollapsed: Bool = true
    var composerText: String = ""

    @State private var uiStatusLogCollapsed: Bool = true
    @State private var uiComposerText: String = ""
    @FocusState private var composerFocused: Bool
    @EnvironmentObject private var appearanceController: AppearanceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: WorkspaceStore) {
        self.workspaceStore = store
        self.aiWorkspaceStore = AIWorkspaceStore()
        self.activeTab = .todo
    }

    init(
        store: WorkspaceStore,
        aiWorkspaceStore: AIWorkspaceStore,
        activeTab: WorkspaceTab = .todo
    ) {
        self.workspaceStore = store
        self.aiWorkspaceStore = aiWorkspaceStore
        self.activeTab = activeTab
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
            // Defer execution-mode refresh to avoid a layout feedback loop:
            // refreshExecutionMode() → isAIAvailable changes → inspector
            // binding getter changes → NSSplitViewController removes/adds the
            // inspector column while still in its initial constraint pass →
            // re-entrant _postWindowNeedsUpdateConstraints on macOS 27.
            Task { @MainActor in
                aiWorkspaceStore.refreshExecutionMode()
            }
        }
        .onChange(of: appearanceController.isSettingsPresented) { _, isPresented in
            if !isPresented {
                aiWorkspaceStore.refreshExecutionMode()
            }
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
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 24, weight: .regular))
                .foregroundColor(.inkMuted)
            Text("Nothing to inspect yet")
                .font(.editorialSans(13, weight: .semibold))
                .foregroundColor(.inkPrimary)
            Text(emptyStateSuggestion)
                .font(.editorialSans(11))
                .foregroundColor(.inkMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
    }

    private var emptyStateSuggestion: String {
        switch activeTab {
        case .dashboard:
            "Ask for a summary of today’s priorities or help planning your next task."
        case .todo:
            "Ask which task to tackle next, or have Next draft a task for you."
        case .schedule:
            "Ask Next to find time for an open task or review today's schedule."
        case .ai:
            "Proposals, reasoning, and context engine details will appear here when generated."
        }
    }

    // MARK: - Inspector Activity & Details

    private func inspectorActivity(for conversation: Conversation) -> some View {
        let proposals = conversation.messages.compactMap(\.proposal)

        return ScrollView(showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                if proposals.isEmpty {
                    emptyThreadState
                } else {
                    ForEach(proposals) { proposal in
                        AIInspectorProposalDetailCard(proposal: proposal, workspaceStore: workspaceStore)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Composer

    private var composerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ASK THE INSPECTOR")
                .font(.organicMono(9, weight: .bold))
                .foregroundStyle(Color.inkMuted)
                .padding(.horizontal, 10)
                .padding(.top, 8)

            DesktopAIComposerView(
                text: $uiComposerText,
                onSend: sendMessage,
                isResponding: aiWorkspaceStore.respondingConversationID != nil,
                isAvailable: aiWorkspaceStore.isAIAvailable
            )
        }
        .background(Color.linen)
    }

    // MARK: - Actions

    func sendMessage() {
        let text = uiComposerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard aiWorkspaceStore.isAIAvailable, !text.isEmpty else { return }
        uiComposerText = ""
        Task {
            await aiWorkspaceStore.sendMessage(text, using: workspaceStore)
        }
    }
}

typealias MacAIInspectorView = DesktopAIInspectorView

private struct AIInspectorProposalDetailCard: View {
    let proposal: AITaskProposal
    @ObservedObject var workspaceStore: WorkspaceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AIInspectorProposalStatus(proposal: proposal)

            if let rationale = proposal.rationale, !rationale.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("REASONING")
                        .font(.organicMono(9, weight: .bold))
                        .foregroundStyle(Color.inkMuted)

                    Text(rationale)
                        .font(.editorialSans(11))
                        .foregroundStyle(Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("PROPOSED METADATA & DIFFS")
                    .font(.organicMono(9, weight: .bold))
                    .foregroundStyle(Color.inkMuted)

                ForEach(proposal.items) { item in
                    HStack(spacing: 6) {
                        Text(item.operation.rawValue.capitalized)
                            .font(.organicMono(9, weight: .bold))
                            .foregroundStyle(Color.inkSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.surfaceAccentSelected, in: Capsule())

                        Text(item.displayText)
                            .font(.editorialSans(11, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .lineLimit(1)

                        Spacer()

                        Text(item.targetProject)
                            .font(.editorialSans(10, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                    }
                }
            }
            .padding(8)
            .background(Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            if let provenance = proposal.provenance {
                HStack(spacing: 4) {
                    Image(systemName: "cpu")
                        .font(.system(size: 9))
                    Text("\(provenance.providerID) · \(provenance.modelName)")
                        .font(.organicMono(9, weight: .medium))
                }
                .foregroundStyle(Color.inkSubtle)
            }
        }
        .padding(10)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 0.5)
        }
    }
}

private struct AIInspectorProposalStatus: View {
    let proposal: AITaskProposal

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "eye")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.accentProposed)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text("Proposed task · approve in Chat")
                    .font(.editorialSans(10, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)

                Text(proposal.displayText)
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(2)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Proposed task \(proposal.displayText). Read-only; approve in Chat.")
    }
}

// MARK: - Desktop AI Composer View

struct DesktopAIComposerView: View {
    @Binding var text: String
    let onSend: () -> Void
    let isResponding: Bool
    let isAvailable: Bool

    @FocusState private var isFocused: Bool

    init(
        text: Binding<String>,
        onSend: @escaping () -> Void,
        isResponding: Bool,
        isAvailable: Bool
    ) {
        self._text = text
        self.onSend = onSend
        self.isResponding = isResponding
        self.isAvailable = isAvailable
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            // Multi-line TextEditor with placeholder
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(isAvailable ? "Ask the Inspector" : "Choose an AI source in Settings")
                        .font(.system(size: 10))
                        .foregroundColor(.inkMuted)
                        .padding(.top, 6)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $text)
                    .font(.system(size: 10))
                    .frame(minHeight: 28, maxHeight: 60)
                    .focused($isFocused)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .disabled(!isAvailable)
                    .onKeyPress(.return, phases: .down) { keyPress in
                        guard isAvailable else { return .handled }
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
                                || !isAvailable
                                ? .inkMuted
                                : .steelBlue
                        )
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !isAvailable)
                .accessibilityLabel("Send message")
                .frame(width: 26, height: 26)
            }
        }
        .padding(5)
        .paperSurface(
            fill: Color.surfaceMuted,
            stroke: isFocused ? PaperTheme.emphasisLine : PaperTheme.softLine
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .background(Color.linen)
    }
}

typealias MacAIComposerView = DesktopAIComposerView
