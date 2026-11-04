import Foundation

final class AIConversationStore {
    private let defaults: UserDefaults
    private let storageKey = "Next.aiConversations"
    private let legacyStorageKey = "Next.aiConversationEntries"

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? (AppRuntimeEnvironment.isHostedUnitTest
            ? UserDefaults(suiteName: "Next.hosted-conversations.\(UUID().uuidString)")!
            : .standard)
    }

    func loadConversations() -> [Conversation] {
        guard
            let data = defaults.data(forKey: storageKey),
            let conversations = try? JSONDecoder().decode([Conversation].self, from: data)
        else {
            return migrateLegacyEntriesIfNeeded()
        }

        return conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    func saveConversations(_ conversations: [Conversation]) {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        defaults.set(data, forKey: storageKey)
        defaults.removeObject(forKey: legacyStorageKey)
    }

    private func migrateLegacyEntriesIfNeeded() -> [Conversation] {
        guard
            let data = defaults.data(forKey: legacyStorageKey),
            let entries = try? JSONDecoder().decode([AIConversationEntry].self, from: data),
            !entries.isEmpty
        else {
            return []
        }

        let messages = entries.map { entry in
            ChatMessage(
                id: entry.id,
                sender: SenderType(role: entry.role),
                text: entry.text,
                timestamp: entry.timestamp,
                proposal: entry.proposal
            )
        }
        let seedText = messages.first(where: { $0.sender == .user })?.text ?? messages.first?.text ?? "Conversation"
        let migratedConversation = Conversation(
            title: synthesizedTitle(from: seedText),
            messages: messages,
            updatedAt: messages.last?.timestamp ?? .now
        )

        saveConversations([migratedConversation])
        return [migratedConversation]
    }

    private func synthesizedTitle(from text: String) -> String {
        let normalized = text.normalizedWhitespace()
        guard !normalized.isEmpty else { return "New Chat" }
        return normalized.count > 40 ? "\(normalized.prefix(40))..." : normalized
    }
}

private extension SenderType {
    init(role: AIConversationRole) {
        switch role {
        case .user: self = .user
        case .assistant: self = .assistant
        case .system: self = .system
        }
    }
}
