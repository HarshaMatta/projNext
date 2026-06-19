import Foundation

nonisolated enum PromptBuilder {
    enum Destination {
        case anthropic
        case openAI
        case subscriptionProxy
    }

    static let staticSystemPrompt = """
    NEXT_AI_SYSTEM_PROMPT_V1

    You are Next's local-first task planning assistant. Reply with concise, actionable guidance. Preserve user intent, avoid inventing task details, and treat provided markdown context as the source of truth for task state.
    """

    static func encode(
        destination: Destination,
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) throws -> Data {
        let contextText = dynamicContextText(from: context)
        let tailMessages = messages.suffix(10).map(EncodedChatMessage.init(message:))

        switch destination {
        case .anthropic:
            return try JSONEncoder().encode(
                AnthropicRequest(
                    system: [
                        AnthropicSystemBlock(
                            text: staticSystemPrompt,
                            cacheControl: AnthropicCacheControl(type: "ephemeral")
                        )
                    ],
                    messages: [AnthropicMessage(role: "user", content: contextText)] + tailMessages.map {
                        AnthropicMessage(role: $0.anthropicRole, content: $0.content)
                    }
                )
            )
        case .openAI:
            return try JSONEncoder().encode(
                OpenAIRequest(
                    messages: [OpenAIMessage(role: "system", content: staticSystemPrompt)]
                        + [OpenAIMessage(role: "user", content: contextText)]
                        + tailMessages.map { OpenAIMessage(role: $0.openAIRole, content: $0.content) }
                )
            )
        case .subscriptionProxy:
            return try JSONEncoder().encode(
                SubscriptionProxyRequest(
                    sections: [
                        SubscriptionSection(
                            kind: "system",
                            content: staticSystemPrompt,
                            messages: nil
                        ),
                        SubscriptionSection(
                            kind: "context",
                            content: contextText,
                            messages: nil
                        ),
                        SubscriptionSection(
                            kind: "messages",
                            content: nil,
                            messages: tailMessages
                        )
                    ]
                )
            )
        }
    }

    private static func dynamicContextText(from context: MarkdownTaskParser.CompactedContext) -> String {
        """
        Project: \(context.projectTitle)
        Flagged tasks:
        \(context.flaggedLines.joined(separator: "\n"))
        Active tasks:
        \(context.activeLines.joined(separator: "\n"))
        Dropped archived tasks: \(context.droppedArchiveCount)
        """
    }
}

nonisolated private struct EncodedChatMessage: Encodable {
    let role: String
    let content: String

    nonisolated init(message: ChatMessage) {
        role = message.sender.rawValue
        content = message.text
    }

    nonisolated var anthropicRole: String {
        role == SenderType.assistant.rawValue ? "assistant" : "user"
    }

    nonisolated var openAIRole: String {
        role
    }
}

nonisolated private struct AnthropicRequest: Encodable {
    let model = "claude-3-5-sonnet-latest"
    let maxTokens = 1_024
    let system: [AnthropicSystemBlock]
    let messages: [AnthropicMessage]

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case system
        case messages
    }
}

nonisolated private struct AnthropicSystemBlock: Encodable {
    let type = "text"
    let text: String
    let cacheControl: AnthropicCacheControl

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case cacheControl = "cache_control"
    }
}

nonisolated private struct AnthropicCacheControl: Encodable {
    let type: String
}

nonisolated private struct AnthropicMessage: Encodable {
    let role: String
    let content: String
}

nonisolated private struct OpenAIRequest: Encodable {
    let model = "gpt-4o-mini"
    let messages: [OpenAIMessage]
}

nonisolated private struct OpenAIMessage: Encodable {
    let role: String
    let content: String
}

nonisolated private struct SubscriptionProxyRequest: Encodable {
    let sections: [SubscriptionSection]
}

nonisolated private struct SubscriptionSection: Encodable {
    let kind: String
    let content: String?
    let messages: [EncodedChatMessage]?
}
