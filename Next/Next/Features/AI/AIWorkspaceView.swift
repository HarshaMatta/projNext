import SwiftUI

struct AIWorkspaceView: View {
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @ObservedObject var workspaceStore: WorkspaceStore
    @Binding var isChatInputFocused: Bool
    @EnvironmentObject private var appearanceController: AppearanceController
    @EnvironmentObject private var walkthroughController: WalkthroughController
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isInputFocused: Bool
    @State private var draftResetSeed = UUID()

    private var isCompact: Bool {
        horizontalSizeClass == .compact
    }

    private var selectedConversation: Conversation? {
        aiWorkspaceStore.selectedConversation
    }

    var body: some View {
        VStack(spacing: 0) {
            privacyBanner

            Group {
                if isCompact {
                    compactBody
                } else {
                    regularBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.canvas)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: startNewConversation) {
                    Label("New Chat", systemImage: "square.and.pencil")
                }
                .disabled(!aiWorkspaceStore.isAIAvailable)

                AppearanceSettingsButton()
            }
        }
        .onChange(of: isInputFocused) { _, isFocused in
            isChatInputFocused = isFocused
        }
        .onChange(of: isChatInputFocused) { _, isFocused in
            guard isInputFocused != isFocused else { return }
            isInputFocused = isFocused
        }
        .onChange(of: appearanceController.isSettingsPresented) { _, isPresented in
            if !isPresented {
                aiWorkspaceStore.refreshExecutionMode()
            }
        }
        .onAppear {
            aiWorkspaceStore.refreshExecutionMode()
        }
    }

    @ViewBuilder
    private var privacyBanner: some View {
        if aiWorkspaceStore.executionMode == .unavailable {
            Button(action: appearanceController.presentSettings) {
                privacyBannerLabel
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Settings to choose an AI source.")
        } else {
            privacyBannerLabel
        }
    }

    private var privacyBannerLabel: some View {
        Text(privacyBannerText)
            .font(.editorialSans(11, weight: .medium))
            .foregroundStyle(privacyBannerColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surfaceMuted)
    }

    private var privacyBannerText: String {
        switch aiWorkspaceStore.executionMode {
        case .appleIntelligence(.onDevice):
            // App Store Guideline 2.3: AI features must clearly disclose their nature.
            "🔒 Responses use local heuristics & Apple Intelligence. No data leaves your device."
        case let .cloud(provider):
            "⚡ Powered by \(provider.title) via your API key. Requests are sent to \(provider.title)'s servers."
        case .unavailable:
            "Add an API key or enable Apple Intelligence to use AI features"
        }
    }

    private var privacyBannerColor: Color {
        switch aiWorkspaceStore.executionMode {
        case .appleIntelligence(.onDevice): Color.inkSecondary
        case .cloud: Color.inkPrimary
        case .unavailable: Color.selectionAccent
        }
    }

    private var regularBody: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                AIConversationListView(
                    conversations: aiWorkspaceStore.conversations,
                    selectedConversationID: $aiWorkspaceStore.selectedConversationID,
                    selectConversation: openConversation(id:),
                    deleteConversation: deleteConversation(id:),
                    isResponding: aiWorkspaceStore.respondingConversationID != nil,
                    isAvailable: aiWorkspaceStore.isAIAvailable,
                    composerFocus: $isInputFocused,
                    draftResetSeed: draftResetSeed,
                    isCompact: false,
                    sendMessage: sendMessage
                )
                .frame(width: sidebarWidth(for: geometry.size.width))
                .background(Color.canvas)
                .overlay(
                    Rectangle()
                        .fill(PaperTheme.softLine)
                        .frame(width: 0.5),
                    alignment: .trailing
                )

                detailPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var compactBody: some View {
        Group {
            if let conversation = selectedConversation {
                AIConversationDetailView(
                    conversation: conversation,
                    workspaceStore: workspaceStore,
                    isResponding: aiWorkspaceStore.isResponding(in: conversation.id),
                    isAvailable: aiWorkspaceStore.isAIAvailable,
                    backAction: closeActiveConversation,
                    composerFocus: $isInputFocused,
                    draftResetSeed: draftResetSeed,
                    sendMessage: { sendMessage($0, in: conversation.id) },
                    confirmProposal: { proposal in
                        confirmProposal(proposal, in: conversation.id)
                    }
                )
            } else {
                AIConversationListView(
                    conversations: aiWorkspaceStore.conversations,
                    selectedConversationID: $aiWorkspaceStore.selectedConversationID,
                    selectConversation: openConversation(id:),
                    deleteConversation: deleteConversation(id:),
                    isResponding: aiWorkspaceStore.respondingConversationID != nil,
                    isAvailable: aiWorkspaceStore.isAIAvailable,
                    composerFocus: $isInputFocused,
                    draftResetSeed: draftResetSeed,
                    isCompact: true,
                    sendMessage: sendMessage
                )
            }
        }
    }

    @ViewBuilder
    private var detailPanel: some View {
        if let conversation = selectedConversation {
            AIConversationDetailView(
                conversation: conversation,
                workspaceStore: workspaceStore,
                isResponding: aiWorkspaceStore.isResponding(in: conversation.id),
                isAvailable: aiWorkspaceStore.isAIAvailable,
                backAction: nil,
                composerFocus: $isInputFocused,
                draftResetSeed: draftResetSeed,
                sendMessage: { sendMessage($0, in: conversation.id) },
                confirmProposal: { proposal in
                    confirmProposal(proposal, in: conversation.id)
                }
            )
        } else {
            AIConversationEmptyStateView(
                isResponding: aiWorkspaceStore.respondingConversationID != nil,
                isAvailable: aiWorkspaceStore.isAIAvailable,
                composerFocus: $isInputFocused,
                draftResetSeed: draftResetSeed,
                sendMessage: sendMessage
            )
        }
    }

    private func sidebarWidth(for availableWidth: CGFloat) -> CGFloat {
        let proportion = dynamicTypeSize.isAccessibilitySize ? 0.42 : 0.34
        let idealWidth = availableWidth * proportion
        return min(max(idealWidth, AIWorkspaceLayout.minimumSidebarWidth), AIWorkspaceLayout.maximumSidebarWidth)
    }

    private func openConversation(id: UUID) {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.selectConversation(id: id)
        AIWorkspaceHaptics.selection()
    }

    private func deleteConversation(id: UUID) {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.deleteConversation(id: id)
    }

    private func startNewConversation() {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.prepareForNewConversation()
        AIWorkspaceHaptics.impact(.medium)

        Task { @MainActor in
            isInputFocused = true
        }
    }

    private func closeActiveConversation() {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.prepareForNewConversation()
    }

    private func sendMessage(_ prompt: String) {
        Task {
            await aiWorkspaceStore.sendMessage(prompt, using: workspaceStore)
        }
    }

    private func sendMessage(_ prompt: String, in conversationID: UUID) {
        Task {
            await aiWorkspaceStore.sendMessage(prompt, in: conversationID, using: workspaceStore)
        }
    }

    private func confirmProposal(_ proposal: AITaskProposal, in conversationID: UUID) {
        AIWorkspaceHaptics.impact(.medium)
        Task {
            await aiWorkspaceStore.confirmProposal(proposal, in: conversationID, using: workspaceStore)
        }
        AIWorkspaceHaptics.notification(.success)
        walkthroughController.complete(.ai)
    }
}

// MARK: - Pass 9: AI Context Engine Log Viewer

struct ContextEngineLogSheet: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    private var tasksCount: Int { workspaceStore.allTasks.count }
    private var projectsCount: Int { workspaceStore.projectTitles.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("AI Context Engine Inspector")
                    .font(.editorialSans(18, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.inkSecondary)
            }
            .padding(.bottom, 8)

            Divider().overlay(PaperTheme.softLine)

            VStack(alignment: .leading, spacing: 8) {
                Text("Local Vault Context Summary")
                    .font(.editorialSans(14, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)

                HStack(spacing: 12) {
                    badge("Tasks Indexed: \(tasksCount)")
                    badge("Projects: \(projectsCount)")
                    badge("Mode: Local Heuristics (On-Device)")
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("System Heuristic Directive")
                    .font(.editorialSans(14, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Responses use local heuristics & Apple Intelligence. No task or vault data leaves your device.")
                    .font(.organicMono(11, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 6))
            }

            Spacer()
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 360)
        .background(Color.canvas)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.organicMono(10, weight: .bold))
            .foregroundStyle(Color.inkPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.surfaceAccentSelected, in: Capsule())
    }
}
