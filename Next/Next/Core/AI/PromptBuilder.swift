import Foundation

nonisolated enum PromptBuilder {
    enum Destination {
        case anthropic
        case openAI
        case gemini
        case subscriptionProxy
    }

    static let staticSystemPrompt = """
    NEXT_AI_SYSTEM_PROMPT_V1

    You are Next's local-first task planning assistant. Reply with concise, actionable guidance. Preserve user intent, avoid inventing task details, and treat provided markdown context as the source of truth for task state.
    """

    static func systemPrompt(for kind: AIRequestKind) -> String {
        guard kind == .taskExtraction else { return staticSystemPrompt }
        return """
        \(staticSystemPrompt)

        Today is \(todayString).
        For task extraction, return only this JSON shape unless a task-proposal tool is supplied:
        {"tasks":[{"title":"short clean action name","project":"project name or null","date":"YYYY-MM-DD or null","timeWindow":"HH:mm-HH:mm or null"}]}
        Include exactly one item for each requested task and emit only the four documented fields. Never put tags, priorities, estimates, statuses, or other metadata into the title.

        Date rules:
        - Treat an explicit date or "assume today is" statement in the user's request as authoritative over the runtime date above.
        - Resolve relative dates with the Gregorian calendar and verify that the resulting YYYY-MM-DD is the requested weekday before responding.
        - Treat "by Friday", "before Friday", and "Friday noon" as a Friday due date unless the user explicitly asks for an earlier calendar day.

        Scheduling rules:
        - Use a timeWindow only when the user asks for scheduling or provides an exact clock time; a duration or estimate alone is not a clock time.
        - Fixed events and stated planning-hour boundaries are hard constraints. Proposed windows must stay within those boundaries and must not overlap fixed events or one another.
        - Preserve each task's requested duration. Place the longest high-focus task into the largest contiguous open window that can contain it, then fit shorter tasks around it.
        - Recheck every proposed interval for duration, boundaries, and collisions before responding.

        Leave unknown fields null. Do not invent dates, times, projects, or task details.
        """
    }

    static func contextText(from context: MarkdownTaskParser.CompactedContext) -> String {
        """
        Project: \(context.projectTitle)
        Flagged tasks:
        \(context.flaggedLines.joined(separator: "\n"))
        Active tasks:
        \(context.activeLines.joined(separator: "\n"))
        Dropped active tasks: \(context.droppedCount)
        Dropped archived tasks: \(context.droppedArchiveCount)
        """
    }

    static func recentConversationText(
        from messages: [ChatMessage],
        limit: Int = 10
    ) -> String {
        messages.suffix(limit).map { message in
            let role = message.sender == .assistant ? "Assistant" : "User"
            return "\(role): \(message.text)"
        }
        .joined(separator: "\n")
    }

    static func encode(
        destination: Destination,
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) throws -> Data {
        let contextText = contextText(from: context)
        let tailMessages = messages.suffix(10).map(EncodedChatMessage.init(message:))
        let systemPrompt = systemPrompt(for: kind)

        switch destination {
        case .anthropic:
            return try JSONEncoder().encode(
                AnthropicRequest(
                    system: [
                        AnthropicSystemBlock(
                            text: systemPrompt,
                            cacheControl: AnthropicCacheControl(type: "ephemeral")
                        )
                    ],
                    messages: [AnthropicMessage(role: "user", content: contextText)] + tailMessages.map {
                        AnthropicMessage(role: $0.anthropicRole, content: $0.content)
                    },
                    tools: kind == .taskExtraction ? [AnthropicTool.taskProposal] : nil,
                    toolChoice: kind == .taskExtraction ? AnthropicToolChoice(type: "tool", name: "propose_tasks") : nil
                )
            )
        case .openAI:
            return try JSONEncoder().encode(
                OpenAIRequest(
                    messages: [OpenAIMessage(role: "system", content: systemPrompt)]
                        + [OpenAIMessage(role: "user", content: contextText)]
                        + tailMessages.map { OpenAIMessage(role: $0.openAIRole, content: $0.content) }
                )
            )
        case .gemini:
            return try JSONEncoder().encode(
                GeminiRequest(
                    systemInstruction: GeminiContent(parts: [GeminiPart(text: systemPrompt)]),
                    contents: [
                        GeminiContent(role: "user", parts: [GeminiPart(text: contextText)])
                    ] + tailMessages.map {
                        GeminiContent(
                            role: $0.geminiRole,
                            parts: [GeminiPart(text: $0.content)]
                        )
                    }
                )
            )
        case .subscriptionProxy:
            return try JSONEncoder().encode(
                SubscriptionProxyRequest(
                    sections: [
                        SubscriptionSection(
                            kind: "system",
                            content: systemPrompt,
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

    private static var todayString: String {
        Date.now.formatted(
            .iso8601.year().month().day().dateSeparator(.dash)
        )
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

    nonisolated var geminiRole: String {
        role == SenderType.assistant.rawValue ? "model" : "user"
    }
}

nonisolated private struct AnthropicRequest: Encodable {
    let model = "claude-sonnet-5"
    let maxTokens = 1_024
    let system: [AnthropicSystemBlock]
    let messages: [AnthropicMessage]
    let tools: [AnthropicTool]?
    let toolChoice: AnthropicToolChoice?

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case system
        case messages
        case tools
        case toolChoice = "tool_choice"
    }
}

nonisolated private struct AnthropicToolChoice: Encodable {
    let type: String
    let name: String
}

nonisolated private struct AnthropicTool: Encodable {
    let name: String
    let description: String
    let inputSchema: AnthropicTaskInputSchema

    enum CodingKeys: String, CodingKey {
        case name
        case description
        case inputSchema = "input_schema"
    }

    static let taskProposal = AnthropicTool(
        name: "propose_tasks",
        description: "Create normalized task proposals from the user's request.",
        inputSchema: AnthropicTaskInputSchema()
    )
}

nonisolated private struct AnthropicTaskInputSchema: Encodable {
    let type = "object"
    let properties = RootProperties()
    let required = ["tasks"]
    let additionalProperties = false

    struct RootProperties: Encodable {
        let tasks = TaskArraySchema()
    }

    struct TaskArraySchema: Encodable {
        let type = "array"
        let items = TaskObjectSchema()
    }

    struct TaskObjectSchema: Encodable {
        let type = "object"
        let properties = TaskProperties()
        let required = ["title", "project", "date", "timeWindow"]
        let additionalProperties = false
    }

    struct TaskProperties: Encodable {
        let title = StringSchema()
        let project = NullableStringSchema()
        let date = NullableStringSchema()
        let timeWindow = NullableStringSchema()
    }

    struct StringSchema: Encodable {
        let type = "string"
    }

    struct NullableStringSchema: Encodable {
        let type = ["string", "null"]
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

nonisolated private struct GeminiRequest: Encodable {
    let systemInstruction: GeminiContent
    let contents: [GeminiContent]
}

nonisolated private struct GeminiContent: Encodable {
    var role: String?
    let parts: [GeminiPart]

    init(role: String? = nil, parts: [GeminiPart]) {
        self.role = role
        self.parts = parts
    }
}

nonisolated private struct GeminiPart: Encodable {
    let text: String
}

nonisolated private struct SubscriptionProxyRequest: Encodable {
    let sections: [SubscriptionSection]
}

nonisolated private struct SubscriptionSection: Encodable {
    let kind: String
    let content: String?
    let messages: [EncodedChatMessage]?
}
