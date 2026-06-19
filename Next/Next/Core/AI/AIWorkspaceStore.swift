import Combine
import Foundation

@MainActor
final class AIWorkspaceStore: ObservableObject {
    @Published private(set) var conversations: [Conversation]
    @Published var selectedConversationID: UUID?
    @Published private(set) var respondingConversationID: UUID?

    private let provider: AIProviding
    private let conversationStore: AIConversationStore

    var selectedConversation: Conversation? {
        guard let selectedConversationID else { return nil }
        return conversations.first { $0.id == selectedConversationID }
    }

    init(
        provider: AIProviding? = nil,
        conversationStore: AIConversationStore? = nil
    ) {
        self.provider = provider ?? MockAIProvider()
        self.conversationStore = conversationStore ?? AIConversationStore()
        self.conversations = self.conversationStore.loadConversations()
        self.selectedConversationID = nil
    }

    func createNewConversation(initialPrompt: String) -> UUID {
        let prompt = initialPrompt.normalizedWhitespace()
        let initialMessage = ChatMessage(sender: .user, text: prompt)
        let conversation = Conversation(
            title: synthesizedTitle(from: prompt),
            messages: [initialMessage],
            updatedAt: initialMessage.timestamp
        )

        conversations.insert(conversation, at: 0)
        selectedConversationID = conversation.id
        persistConversations()
        return conversation.id
    }

    func deleteConversation(id: UUID) {
        conversations.removeAll { $0.id == id }

        if selectedConversationID == id {
            selectedConversationID = conversations.first?.id
        }

        persistConversations()
    }

    func selectConversation(id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        selectedConversationID = id
    }

    func prepareForNewConversation() {
        selectedConversationID = nil
    }

    func startConversation(initialPrompt: String, using workspaceRouter: any AIWorkspaceRouting) async -> UUID? {
        let prompt = initialPrompt.normalizedWhitespace()
        guard !prompt.isEmpty else { return nil }

        let conversationID = createNewConversation(initialPrompt: prompt)
        await requestResponse(for: prompt, in: conversationID, using: workspaceRouter)
        return conversationID
    }

    func sendMessage(_ prompt: String, using workspaceRouter: any AIWorkspaceRouting) async {
        let normalizedPrompt = prompt.normalizedWhitespace()
        guard !normalizedPrompt.isEmpty else { return }

        guard let selectedConversationID else {
            _ = await startConversation(initialPrompt: normalizedPrompt, using: workspaceRouter)
            return
        }

        await sendMessage(normalizedPrompt, in: selectedConversationID, using: workspaceRouter)
    }

    func sendMessage(_ prompt: String, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        let normalizedPrompt = prompt.normalizedWhitespace()
        guard !normalizedPrompt.isEmpty else { return }

        appendMessage(ChatMessage(sender: .user, text: normalizedPrompt), to: conversationID)
        await requestResponse(for: normalizedPrompt, in: conversationID, using: workspaceRouter)
    }

    func confirmProposal(_ proposal: AITaskProposal, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) {
        workspaceRouter.injectApprovedTask(
            proposal.proposedTaskLine,
            matching: proposal.displayText,
            preferredProjectTitle: proposal.preferredProjectTitle
        )

        appendMessage(
            ChatMessage(
                sender: .system,
                text: "Confirm & Inject completed for: \(proposal.displayText)"
            ),
            to: conversationID
        )
    }

    func isResponding(in conversationID: UUID) -> Bool {
        respondingConversationID == conversationID
    }

    private func requestResponse(for prompt: String, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        respondingConversationID = conversationID

        let context = MarkdownTaskParser.CompactedContext(
            projectTitle: workspaceRouter.projectTitles.first ?? "Workspace",
            activeLines: [],
            flaggedLines: [],
            droppedArchiveCount: 0
        )
        let messages = conversations.first { $0.id == conversationID }?.messages ?? [
            ChatMessage(sender: .user, text: prompt)
        ]

        let response: AIProviderResponse
        do {
            response = try await provider.generateResponse(for: messages, context: context)
        } catch {
            response = .commentary("I couldn't complete that request. Please try again.")
        }

        switch response {
        case let .commentary(text):
            appendMessage(ChatMessage(sender: .assistant, text: text), to: conversationID)
            workspaceRouter.appendAIContext(text, matching: prompt)
        case let .proposal(proposal):
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "Task proposal ready for review.",
                    proposal: proposal
                ),
                to: conversationID
            )
        }

        if respondingConversationID == conversationID {
            respondingConversationID = nil
        }
    }

    private func appendMessage(_ message: ChatMessage, to conversationID: UUID) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }) else { return }

        conversations[conversationIndex].messages.append(message)
        conversations[conversationIndex].updatedAt = message.timestamp

        if conversations[conversationIndex].title == "New Chat" || conversations[conversationIndex].messages.count == 1 {
            let seedText = conversations[conversationIndex].messages.first(where: { $0.sender == .user })?.text ?? message.text
            conversations[conversationIndex].title = synthesizedTitle(from: seedText)
        }

        sortConversations()
        persistConversations()
    }

    private func sortConversations() {
        conversations.sort { $0.updatedAt > $1.updatedAt }
    }

    private func persistConversations() {
        conversationStore.saveConversations(conversations)
    }

    private func synthesizedTitle(from text: String) -> String {
        let normalized = text.normalizedWhitespace()
        guard !normalized.isEmpty else { return "New Chat" }
        return normalized.count > 40 ? "\(normalized.prefix(40))..." : normalized
    }
}

struct MockAIProvider: AIProviding {
    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        // Brief pause so the UI doesn't flash instantaneously — local heuristics are
        // intentionally fast; we are transparent about this via the disclosure banner.
        try? await Task.sleep(nanoseconds: 150_000_000) // 150ms
        let prompt = messages.last?.text ?? ""
        let normalizedPrompt = prompt.lowercased()
        let taskIntentTokens = ["task", "todo", "to-do", "add", "follow up", "remember", "schedule"]

        if taskIntentTokens.contains(where: normalizedPrompt.contains) {
            let preferredProject = normalizedPrompt.contains(context.projectTitle.lowercased()) ? context.projectTitle : nil
            let proposalLine = "- [ ] \(prompt.normalizedWhitespace()) [status: active]"
            return .proposal(
                AITaskProposal(
                    id: UUID(),
                    displayText: prompt.normalizedWhitespace(),
                    proposedTaskLine: proposalLine,
                    preferredProjectTitle: preferredProject
                )
            )
        }

        return .commentary("Strategic note: \(prompt.normalizedWhitespace())")
    }
}
