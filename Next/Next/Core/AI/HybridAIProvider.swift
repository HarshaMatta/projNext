import Foundation

nonisolated final class HybridAIProvider: AIProviding {
    enum ProviderError: Error, Equatable, LocalizedError {
        case invalidResponse
        case invalidToolResponse
        case unacceptableStatusCode(Int)

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                "The provider returned an unreadable response."
            case .invalidToolResponse:
                "The provider returned an invalid task-proposal tool response."
            case let .unacceptableStatusCode(statusCode):
                "The provider rejected the request (HTTP \(statusCode))."
            }
        }
    }

    private let config: AIServiceConfiguration
    private let session: URLSession
    private let budgetTracker: TokenBudgetTracker
    private let subscriptionProxyEndpoint: URL
    private let apiKeyLoader: @Sendable (AIProvider) throws -> String

    init(
        config: AIServiceConfiguration,
        subscriptionProxyEndpoint: URL = URL(string: "https://example.invalid/next/ai/proxy")!,
        session: URLSession = .shared,
        budgetTracker: TokenBudgetTracker = .shared,
        apiKeyLoader: @escaping @Sendable (AIProvider) throws -> String = {
            try KeychainService.retrieve(for: $0)
        }
    ) {
        self.config = config
        self.subscriptionProxyEndpoint = subscriptionProxyEndpoint
        self.session = session
        self.budgetTracker = budgetTracker
        self.apiKeyLoader = apiKeyLoader
    }

    convenience init(
        provider: AIProvider,
        session: URLSession = .shared,
        budgetTracker: TokenBudgetTracker = .shared
    ) {
        self.init(
            config: .byok(provider: provider, apiKey: ""),
            session: session,
            budgetTracker: budgetTracker
        )
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        let estimate = budgetTracker.estimateTokens(messages: messages, context: context)
        try budgetTracker.assertWithinBudget(estimate, config: config)

        let request = try makeRequest(messages: messages, context: context, kind: kind)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ProviderError.unacceptableStatusCode(httpResponse.statusCode)
        }

        let originalPrompt = messages.last(where: { $0.sender == .user })?.text ?? messages.last?.text ?? ""
        let decoded = try decodeProviderResponse(data, kind: kind, originalPrompt: originalPrompt)
        budgetTracker.reconcile(actual: decoded.usage, config: config)
        return decoded.response
    }

    private func makeRequest(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) throws -> URLRequest {
        let destination = promptDestination
        let body = try PromptBuilder.encode(
            destination: destination,
            messages: messages,
            context: context,
            kind: kind
        )
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        switch config {
        case let .byok(provider, _):
            let apiKey = try apiKeyLoader(provider)
            switch provider {
            case .anthropic:
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            case .openAI:
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            case .gemini:
                request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            #if DEBUG
            case .testOnly:
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            #endif
            }
        // DORMANT: subscription-proxy path — no backend exists yet, not reachable from the default flow as of 2026-07-24.
        case let .subscriptionProxy(sessionToken):
            request.setValue(sessionToken, forHTTPHeaderField: "X-Next-App-Token")
        }

        return request
    }

    private var endpoint: URL {
        switch config {
        case let .byok(provider, _):
            return provider.endpoint
        case .subscriptionProxy:
            return subscriptionProxyEndpoint
        }
    }

    private var promptDestination: PromptBuilder.Destination {
        switch config {
        case let .byok(provider, _):
            switch provider {
            case .anthropic:
                return .anthropic
            case .openAI:
                return .openAI
            case .gemini:
                return .gemini
            #if DEBUG
            case .testOnly:
                return .openAI
            #endif
            }
        case .subscriptionProxy:
            return .subscriptionProxy
        }
    }

    private func decodeProviderResponse(
        _ data: Data,
        kind: AIRequestKind,
        originalPrompt: String
    ) throws -> DecodedProviderResponse {
        switch config {
        case let .byok(provider, _):
            switch provider {
            case .anthropic:
                let response: AnthropicProviderResponse
                do {
                    response = try JSONDecoder().decode(AnthropicProviderResponse.self, from: data)
                } catch {
                    throw kind == .taskExtraction
                        ? ProviderError.invalidToolResponse
                        : ProviderError.invalidResponse
                }
                let providerResponse: AIProviderResponse
                switch kind {
                case .conversation:
                    let textBlocks = response.content.compactMap { block -> String? in
                        guard case let .text(text) = block else { return nil }
                        return text
                    }
                    guard textBlocks.count == response.content.count,
                          !textBlocks.isEmpty,
                          textBlocks.allSatisfy({ !$0.isEmpty }) else {
                        throw ProviderError.invalidResponse
                    }
                    providerResponse = .commentary(textBlocks.joined())
                case .taskExtraction:
                    guard response.content.count == 1,
                          let block = response.content.first,
                          case let .toolUse(name, payload) = block,
                          name == "propose_tasks",
                          !payload.tasks.isEmpty
                    else {
                        throw ProviderError.invalidToolResponse
                    }
                    providerResponse = StructuredTaskProposalBuilder.proposal(
                        from: payload,
                        originalPrompt: originalPrompt
                    )
                }
                return DecodedProviderResponse(
                    response: providerResponse,
                    usage: TokenUsage(
                        inputTokens: response.usage.inputTokens,
                        outputTokens: response.usage.outputTokens
                    )
                )
            case .openAI:
                return try decodeOpenAIResponse(data, kind: kind, originalPrompt: originalPrompt)
            case .gemini:
                return try decodeGeminiResponse(data, kind: kind, originalPrompt: originalPrompt)
            #if DEBUG
            case .testOnly:
                return try decodeOpenAIResponse(data, kind: kind, originalPrompt: originalPrompt)
            #endif
            }
        case .subscriptionProxy:
            let response = try JSONDecoder().decode(SubscriptionProviderResponse.self, from: data)
            return try response.decoded()
        }
    }

    private func decodeOpenAIResponse(
        _ data: Data,
        kind: AIRequestKind,
        originalPrompt: String
    ) throws -> DecodedProviderResponse {
        let response = try JSONDecoder().decode(OpenAIProviderResponse.self, from: data)
        guard let message = response.choices.first?.message else {
            throw kind == .taskExtraction ? ProviderError.invalidToolResponse : ProviderError.invalidResponse
        }
        let rawContent = message.content?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usage = TokenUsage(
            inputTokens: response.usage?.promptTokens ?? 0,
            outputTokens: response.usage?.completionTokens ?? 0
        )

        if kind == .taskExtraction {
            for toolCall in message.toolCalls ?? [] where toolCall.function.name == "propose_tasks" {
                if let arguments = toolCall.function.arguments,
                   let payload = Self.structuredTaskPayload(from: arguments) {
                    return DecodedProviderResponse(
                        response: StructuredTaskProposalBuilder.proposal(
                            from: payload,
                            originalPrompt: originalPrompt
                        ),
                        usage: usage
                    )
                }
            }
            if let rawContent,
               let payload = Self.structuredTaskPayload(from: rawContent) {
                return DecodedProviderResponse(
                    response: StructuredTaskProposalBuilder.proposal(
                        from: payload,
                        originalPrompt: originalPrompt
                    ),
                    usage: usage
                )
            }
            if let rawContent, !rawContent.isEmpty {
                return DecodedProviderResponse(
                    response: .commentaryFallback(text: rawContent, originalIntent: kind),
                    usage: usage
                )
            }
            throw ProviderError.invalidToolResponse
        }

        guard let rawContent, !rawContent.isEmpty else { throw ProviderError.invalidResponse }
        return DecodedProviderResponse(
            response: .commentary(rawContent),
            usage: usage
        )
    }

    private func decodeGeminiResponse(
        _ data: Data,
        kind: AIRequestKind,
        originalPrompt: String
    ) throws -> DecodedProviderResponse {
        let response = try JSONDecoder().decode(GeminiProviderResponse.self, from: data)
        guard
            let text = response.candidates
                .lazy
                .flatMap(\.content.parts)
                .compactMap(\.text)
                .first(where: { !$0.isEmpty })
        else {
            throw ProviderError.invalidResponse
        }
        let usage = TokenUsage(
            inputTokens: response.usageMetadata?.promptTokenCount ?? 0,
            outputTokens: response.usageMetadata?.candidatesTokenCount ?? 0
        )
        guard kind == .taskExtraction else {
            return DecodedProviderResponse(response: .commentary(text), usage: usage)
        }
        if let payload = Self.structuredTaskPayload(from: text) {
            return DecodedProviderResponse(
                response: StructuredTaskProposalBuilder.proposal(
                    from: payload,
                    originalPrompt: originalPrompt
                ),
                usage: usage
            )
        }
        return DecodedProviderResponse(
            response: .commentaryFallback(text: text, originalIntent: kind),
            usage: usage
        )
    }

    private static func structuredTaskPayload(from text: String) -> StructuredTaskPayload? {
        guard let extracted = JSONExtractor.extractJSON(from: text) else { return nil }
        return try? JSONDecoder().decode(StructuredTaskPayload.self, from: Data(extracted.utf8))
    }
}

nonisolated private struct DecodedProviderResponse {
    let response: AIProviderResponse
    let usage: TokenUsage
}

nonisolated private struct AnthropicProviderResponse: Decodable {
    let content: [Content]
    let usage: Usage

    enum Content: Decodable {
        case text(String)
        case toolUse(name: String, input: StructuredTaskPayload)

        private enum CodingKeys: String, CodingKey {
            case type
            case text
            case name
            case input
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .type) {
            case "text":
                self = .text(try container.decode(String.self, forKey: .text))
            case "tool_use":
                self = .toolUse(
                    name: try container.decode(String.self, forKey: .name),
                    input: try container.decode(StructuredTaskPayload.self, forKey: .input)
                )
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .type,
                    in: container,
                    debugDescription: "Unsupported Anthropic content block type."
                )
            }
        }
    }

    struct Usage: Decodable {
        let inputTokens: Int
        let outputTokens: Int

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
        }
    }
}

nonisolated private struct OpenAIProviderResponse: Decodable {
    let choices: [Choice]
    let usage: Usage?

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String?
        let toolCalls: [ToolCall]?

        enum CodingKeys: String, CodingKey {
            case content
            case toolCalls = "tool_calls"
        }
    }

    struct ToolCall: Decodable {
        let function: Function

        struct Function: Decodable {
            let name: String
            let arguments: String?
        }
    }

    struct Usage: Decodable {
        let promptTokens: Int?
        let completionTokens: Int?

        enum CodingKeys: String, CodingKey {
            case promptTokens = "prompt_tokens"
            case completionTokens = "completion_tokens"
        }
    }
}

/// Extracts the first syntactically valid JSON object or array from provider text.
/// Provider responses are intentionally treated as untrusted text until the extracted
/// candidate is validated by Foundation and decoded into the expected local schema.
nonisolated enum JSONExtractor {
    static func extractJSON(from source: String) -> String? {
        let characters = Array(source)
        guard !characters.isEmpty else { return nil }
        var cursor = characters.startIndex

        while cursor < characters.endIndex {
            guard let start = characters[cursor...].firstIndex(where: { $0 == "{" || $0 == "[" }) else {
                return nil
            }
            var stack: [Character] = []
            var isInString = false
            var isEscaped = false
            var candidateEnd: Int?

            for index in start..<characters.endIndex {
                let character = characters[index]
                if isInString {
                    if isEscaped {
                        isEscaped = false
                    } else if character == "\\" {
                        isEscaped = true
                    } else if character == "\"" {
                        isInString = false
                    }
                    continue
                }

                if character == "\"" {
                    isInString = true
                    continue
                }
                if character == "{" || character == "[" {
                    stack.append(character)
                    continue
                }
                if character == "}" || character == "]" {
                    guard let opener = stack.last,
                          (opener == "{" && character == "}") || (opener == "[" && character == "]") else {
                        return nil
                    }
                    stack.removeLast()
                    if stack.isEmpty {
                        candidateEnd = index
                        break
                    }
                }
            }

            guard let candidateEnd else { return nil }
            let candidate = String(characters[start...candidateEnd])
            if let data = candidate.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return candidate
            }
            cursor = characters.index(after: candidateEnd)
        }
        return nil
    }
}

nonisolated private struct GeminiProviderResponse: Decodable {
    let candidates: [Candidate]
    let usageMetadata: UsageMetadata?

    struct Candidate: Decodable {
        let content: Content
    }

    struct Content: Decodable {
        let parts: [Part]
    }

    struct Part: Decodable {
        let text: String?
    }

    struct UsageMetadata: Decodable {
        let promptTokenCount: Int?
        let candidatesTokenCount: Int?
    }
}

nonisolated private struct SubscriptionProviderResponse: Decodable {
    let type: ResponseType
    let text: String?
    let proposal: ProposalPayload?
    let usage: Usage

    enum ResponseType: String, Decodable {
        case commentary
        case proposal
    }

    struct ProposalPayload: Decodable {
        let displayText: String
        let proposedTaskLine: String
        let preferredProjectTitle: String?
    }

    struct Usage: Decodable {
        let inputTokens: Int
        let outputTokens: Int
    }

    nonisolated func decoded() throws -> DecodedProviderResponse {
        let providerResponse: AIProviderResponse
        switch type {
        case .commentary:
            guard let text, !text.isEmpty else {
                throw HybridAIProvider.ProviderError.invalidResponse
            }
            providerResponse = .commentary(text)
        case .proposal:
            guard let proposal else {
                throw HybridAIProvider.ProviderError.invalidResponse
            }
            providerResponse = .proposal(
                AITaskProposal(
                    id: UUID(),
                    displayText: proposal.displayText,
                    proposedTaskLine: proposal.proposedTaskLine,
                    preferredProjectTitle: proposal.preferredProjectTitle
                )
            )
        }

        return DecodedProviderResponse(
            response: providerResponse,
            usage: TokenUsage(inputTokens: usage.inputTokens, outputTokens: usage.outputTokens)
        )
    }
}
