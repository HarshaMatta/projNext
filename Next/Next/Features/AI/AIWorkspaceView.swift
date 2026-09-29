import SwiftUI
import UniformTypeIdentifiers

struct AIWorkspaceView: View {
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @ObservedObject var workspaceStore: WorkspaceStore
    @Binding var isChatInputFocused: Bool
    @Binding var isInConversation: Bool
    @EnvironmentObject private var appearanceController: AppearanceController
    @EnvironmentObject private var walkthroughController: WalkthroughController
    @Environment(\.workspaceLayoutMode) private var layoutMode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isInputFocused: Bool
    @State private var draftResetSeed = UUID()
    @State private var isImportingText = false
    @State private var compactNavigationPath: [UUID] = []
    @State private var responseTask: Task<Void, Never>?
    @StateObject private var connectionCoordinator = AIConnectionCoordinator()

    init(
        aiWorkspaceStore: AIWorkspaceStore,
        workspaceStore: WorkspaceStore,
        isChatInputFocused: Binding<Bool> = .constant(false),
        isInConversation: Binding<Bool> = .constant(false)
    ) {
        self.aiWorkspaceStore = aiWorkspaceStore
        self.workspaceStore = workspaceStore
        self._isChatInputFocused = isChatInputFocused
        self._isInConversation = isInConversation
    }

    private var isCompact: Bool {
        layoutMode == .phone || layoutMode == .tabletNarrow || layoutMode == .tabletRegular
    }

    private var selectedConversation: Conversation? {
        aiWorkspaceStore.selectedConversation
    }

    var body: some View {
        workspaceContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvas)
        .onChange(of: isInputFocused) { _, isFocused in
            isChatInputFocused = isFocused
        }
        .onChange(of: isChatInputFocused) { _, isFocused in
            guard isInputFocused != isFocused else { return }
            isInputFocused = isFocused
        }
        .onChange(of: compactNavigationPath) { _, path in
            isInConversation = !path.isEmpty
        }
        .onChange(of: appearanceController.isSettingsPresented) { _, isPresented in
            if !isPresented {
                aiWorkspaceStore.refreshExecutionMode()
            }
        }
        .onChange(of: connectionCoordinator.state) { _, state in
            switch state {
            case .connected, .notConfigured, .enteringKey, .failed:
                aiWorkspaceStore.refreshExecutionMode()
            case .checkingAppleIntelligence, .validating:
                break
            }
        }
        .onAppear {
            aiWorkspaceStore.refreshExecutionMode()
            connectionCoordinator.prepare()
            if isCompact {
                compactNavigationPath = []
                isInConversation = false
                aiWorkspaceStore.prepareForNewConversation()
            }
        }
        .onDisappear {
            responseTask?.cancel()
            responseTask = nil
            guard isCompact else { return }
            compactNavigationPath = []
            isInConversation = false
            aiWorkspaceStore.prepareForNewConversation()
        }
        .fileImporter(
            isPresented: $isImportingText,
            allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            importTextFile(result)
        }
    }

    private var workspaceContent: some View {
        VStack(spacing: 0) {
            if isCompact || !aiWorkspaceStore.isAIAvailable {
                if !isCompact || compactNavigationPath.isEmpty {
                    WorkspaceHeader(
                        title: "AI Chat",
                        detail: nil
                    ) {
                        if aiWorkspaceStore.isAIAvailable {
                            HeaderActionButton(
                                systemName: "square.and.pencil",
                                accessibilityLabel: "New Chat",
                                action: startNewConversation
                            )
                            .keyboardShortcut("n", modifiers: [.command, .shift])
                            .help("New Chat (⇧⌘N)")

                            HeaderActionButton(
                                systemName: "doc.badge.plus",
                                accessibilityLabel: "Attach text or Markdown",
                                action: { isImportingText = true }
                            )
                            .help("Attach text or Markdown (.txt or .md)")
                        }

                        AppearanceSettingsButton()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, isCompact ? 14 : 16)
                    .padding(.bottom, isCompact ? 8 : 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(3)
                    .accessibilityIdentifier("ai.header")
                }

                if !aiWorkspaceStore.isAIAvailable {
                    privacyBanner
                        .padding(.bottom, 8)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(3)
                }
            }

            Group {
                if !aiWorkspaceStore.isAIAvailable {
                    ScrollView {
                        AIConnectionAssistantView(coordinator: connectionCoordinator)
                            .frame(maxWidth: .infinity, alignment: .top)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 20)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isCompact {
                    compactBody
                } else {
                    regularBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
    }

    @ViewBuilder
    private var privacyBanner: some View {
        Group {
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
        .spotlightTarget(.aiProviderSetup)
        .accessibilityIdentifier("ai.privacyBanner")
    }

    private var privacyBannerLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield")
                .font(.system(size: 11, weight: .medium))
            Text(privacyBannerText)
                .font(.editorialSans(11, weight: .medium))
                .lineLimit(isCompact ? 2 : 1)
        }
        .foregroundStyle(privacyBannerColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.surfaceEditor, in: Capsule())
        .paperControlBorder(Capsule(), stroke: PaperTheme.softLine)
        .padding(.horizontal, 20)
    }

    private var privacyBannerText: String {
        switch aiWorkspaceStore.executionMode {
        case .appleIntelligence(.onDevice):
            "Responses use local heuristics. No data leaves your device."
        case .appleModels:
            "Uses Apple Intelligence & Private Cloud Compute."
        case let .cloud(provider):
            "Powered by \(provider.title) via your API key."
        case .unavailable:
            "Tap to set up an AI source in Settings"
        }
    }

    private var privacyBannerColor: Color {
        Color.inkSecondary
    }

    private var sourceLabel: String {
        switch aiWorkspaceStore.executionMode {
        case .appleIntelligence: "Apple Intelligence"
        case .appleModels: "Apple Intelligence + Cloud"
        case .cloud(let provider): provider.title
        case .unavailable: "Choose AI source"
        }
    }

    private var regularBody: some View {
        HStack(spacing: 16) {
            AIConversationListView(
                conversations: aiWorkspaceStore.conversations,
                workspaceStore: workspaceStore,
                selectedConversationID: $aiWorkspaceStore.selectedConversationID,
                startNewConversation: startNewConversation,
                selectConversation: openConversation(id:),
                deleteConversation: deleteConversation(id:),
                isResponding: aiWorkspaceStore.respondingConversationID != nil,
                isAvailable: aiWorkspaceStore.isAIAvailable,
                composerFocus: $isInputFocused,
                draftResetSeed: draftResetSeed,
                isCompact: false,
                sendMessage: sendMessage
            )
            .frame(
                minWidth: AIWorkspaceLayout.minimumSidebarWidth,
                idealWidth: 290,
                maxWidth: 340
            )
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine, shadow: false)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            detailPanel
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine, shadow: false)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
    }

    private var compactBody: some View {
        NavigationStack(path: $compactNavigationPath) {
            AICompactChatListView(
                conversations: aiWorkspaceStore.conversations.filter { !$0.messages.isEmpty },
                workspaceStore: workspaceStore,
                isResponding: aiWorkspaceStore.respondingConversationID != nil,
                isAvailable: aiWorkspaceStore.isAIAvailable,
                composerFocus: $isInputFocused,
                draftResetSeed: draftResetSeed,
                selectConversation: openCompactConversation(id:),
                deleteConversation: deleteConversation(id:),
                sendFirstMessage: sendFirstMessage
            )
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .navigationDestination(for: UUID.self) { conversationID in
                if let conversation = aiWorkspaceStore.conversations.first(where: { $0.id == conversationID }) {
                    AIConversationDetailView(
                        conversation: conversation,
                        workspaceStore: workspaceStore,
                        isResponding: aiWorkspaceStore.isResponding(in: conversation.id),
                        isAvailable: aiWorkspaceStore.isAIAvailable,
                        backAction: nil,
                        composerFocus: $isInputFocused,
                        draftResetSeed: draftResetSeed,
                        sourceLabel: sourceLabel,
                        attachText: { isImportingText = true },
                        selectSource: selectSource,
                        openSettings: appearanceController.presentSettings,
                        stopResponding: stopResponse,
                        sendMessage: { sendMessage($0, in: conversation.id) },
                        confirmProposal: { proposal in
                            await confirmProposal(proposal, in: conversation.id)
                        },
                        discardProposal: { discardProposal($0, in: conversation.id) },
                        regenerateProposal: { await regenerateProposal($0, in: conversation.id) },
                        retryMessage: { retryMessage($0, in: conversation.id) }
                    )
                    .navigationTitle("AI Chat")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .onDisappear {
                        if !compactNavigationPath.contains(conversationID) {
                            aiWorkspaceStore.discardConversationIfEmpty(id: conversationID)
                        }
                    }
                }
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
                sourceLabel: sourceLabel,
                attachText: { isImportingText = true },
                selectSource: selectSource,
                openSettings: appearanceController.presentSettings,
                stopResponding: stopResponse,
                sendMessage: { sendMessage($0, in: conversation.id) },
                confirmProposal: { proposal in
                    await confirmProposal(proposal, in: conversation.id)
                },
                discardProposal: { discardProposal($0, in: conversation.id) },
                regenerateProposal: { await regenerateProposal($0, in: conversation.id) },
                retryMessage: { retryMessage($0, in: conversation.id) }
            )
        } else {
            AIConversationEmptyStateView(
                isResponding: aiWorkspaceStore.respondingConversationID != nil,
                isAvailable: aiWorkspaceStore.isAIAvailable,
                composerFocus: $isInputFocused,
                draftResetSeed: draftResetSeed,
                sourceLabel: sourceLabel,
                attachText: { isImportingText = true },
                selectSource: selectSource,
                openSettings: appearanceController.presentSettings,
                stopResponding: stopResponse,
                sendMessage: sendMessage
            )
        }
    }


    private func openConversation(id: UUID) {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.selectConversation(id: id)
        HapticFeedbackEngine.shared.selectionChanged()
    }

    private func openCompactConversation(id: UUID) {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.selectConversation(id: id)
        compactNavigationPath = [id]
        HapticFeedbackEngine.shared.selectionChanged()
    }

    private func deleteConversation(id: UUID) {
        isInputFocused = false
        draftResetSeed = UUID()
        aiWorkspaceStore.deleteConversation(id: id)
    }

    private func startNewConversation() {
        isInputFocused = false
        draftResetSeed = UUID()
        HapticFeedbackEngine.shared.composerExpansion()

        if isCompact {
            let conversationID = aiWorkspaceStore.createEmptyConversation()
            compactNavigationPath = [conversationID]
            return
        }

        aiWorkspaceStore.prepareForNewConversation()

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
        responseTask?.cancel()
        responseTask = Task {
            await aiWorkspaceStore.sendMessage(prompt, using: workspaceStore)
            if !Task.isCancelled {
                responseTask = nil
            }
        }
    }

    private func sendFirstMessage(_ prompt: String) {
        Task { @MainActor in
            guard let conversationID = await aiWorkspaceStore.startConversation(initialPrompt: prompt, using: workspaceStore) else { return }
            compactNavigationPath = [conversationID]
        }
    }

    private func sendMessage(_ prompt: String, in conversationID: UUID) {
        responseTask?.cancel()
        responseTask = Task {
            await aiWorkspaceStore.sendMessage(prompt, in: conversationID, using: workspaceStore)
            if !Task.isCancelled {
                responseTask = nil
            }
        }
    }

    private func stopResponse() {
        responseTask?.cancel()
        responseTask = nil
        aiWorkspaceStore.cancelResponse()
    }

    private func selectSource(_ mode: AIPrivacyMode) {
        AIServiceFactory.setPrivacyMode(mode)
        aiWorkspaceStore.refreshExecutionMode()
        if aiWorkspaceStore.executionMode == .unavailable {
            appearanceController.presentSettings()
        }
    }

    private func confirmProposal(_ proposal: AITaskProposal, in conversationID: UUID) async -> Bool {
        HapticFeedbackEngine.shared.composerExpansion()
        let didSucceed = await aiWorkspaceStore.confirmProposal(
            proposal,
            in: conversationID,
            using: workspaceStore
        )
        guard didSucceed else { return false }
        HapticFeedbackEngine.shared.proposalSuccess()
        walkthroughController.complete(.ai)
        return true
    }

    private func discardProposal(_ proposalID: UUID, in conversationID: UUID) {
        aiWorkspaceStore.discardProposal(id: proposalID, in: conversationID)
        HapticFeedbackEngine.shared.selectionChanged()
    }

    private func regenerateProposal(_ proposalID: UUID, in conversationID: UUID) async -> Bool {
        await aiWorkspaceStore.regenerateProposal(
            id: proposalID,
            in: conversationID,
            using: workspaceStore
        )
    }

    private func retryMessage(_ messageID: UUID, in conversationID: UUID) {
        Task {
            await aiWorkspaceStore.retryFailedMessage(
                id: messageID,
                in: conversationID,
                using: workspaceStore
            )
        }
    }

    private func importTextFile(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? 0) <= 512_000 else {
                workspaceStore.emitBanner("Import is limited to 512 KB for this release")
                return
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            let numbered = text.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
                .map { "L\($0.offset + 1): \($0.element)" }
                .joined(separator: "\n")
            sendMessage(
                "Extract every actionable task from \(url.lastPathComponent). Preserve the line references and do not invent missing dates or projects.\n\n\(numbered)"
            )
        } catch {
            workspaceStore.emitBanner("Next couldn't read that UTF-8 text file")
        }
    }
}

private struct AICompactChatListView: View {
    let conversations: [Conversation]
    @ObservedObject var workspaceStore: WorkspaceStore
    let isResponding: Bool
    let isAvailable: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let selectConversation: (UUID) -> Void
    let deleteConversation: (UUID) -> Void
    let sendFirstMessage: (String) -> Void

    var body: some View {
        Group {
            if conversations.isEmpty {
                AIConversationEmptyStateView(
                    isResponding: isResponding,
                    isAvailable: isAvailable,
                    composerFocus: composerFocus,
                    draftResetSeed: draftResetSeed,
                    sendMessage: sendFirstMessage
                )
            } else {
                VStack(spacing: 0) {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 10) {
                            ForEach(conversations) { conversation in
                                Button {
                                    selectConversation(conversation.id)
                                } label: {
                                    row(for: conversation)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open chat: \(conversation.title)")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .nextInteractiveKeyboardDismissal()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("QUICK PROMPTS")
                            .font(.organicMono(9, weight: .bold))
                            .foregroundStyle(Color.inkMuted)

                        Button {
                            sendFirstMessage("Summarize today's priorities and open tasks")
                        } label: {
                            Label("Summarize priorities", systemImage: "sparkles")
                                .font(.editorialSans(11, weight: .medium))
                                .foregroundStyle(Color.inkSecondary)
                        }
                        .buttonStyle(.plain)

                        Button {
                            sendFirstMessage("Find open slots in my schedule for unscheduled tasks")
                        } label: {
                            Label("Schedule open tasks", systemImage: "calendar.badge.clock")
                                .font(.editorialSans(11, weight: .medium))
                                .foregroundStyle(Color.inkSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .paperSurface(
                        fill: Color.surfaceElevated,
                        stroke: PaperTheme.emphasisLine,
                        shadow: true
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("ai.compact.quickPrompts")
                }
            }
        }
        .background(Color.canvas)
    }

    private func row(for conversation: Conversation) -> some View {
        HStack(alignment: .center, spacing: 6) {
            AIConversationListRow(
                chat: ChatSession(
                    conversation: conversation,
                    knownProjects: workspaceStore.projectTitles,
                    currentTasks: workspaceStore.aiRoutableTasks
                ),
                isSelected: false,
                deleteConversation: { deleteConversation(conversation.id) }
            )

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkMuted)
                .padding(.trailing, 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCardStyle()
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
