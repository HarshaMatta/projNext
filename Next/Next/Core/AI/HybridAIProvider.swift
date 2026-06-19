import Foundation

nonisolated final class HybridAIProvider: AIProviding {
    enum ProviderError: Error, Equatable {
        case invalidResponse
        case unacceptableStatusCode(Int)
    }

    private let config: AIServiceConfiguration
    private let session: URLSession
    private let budgetTracker: TokenBudgetTracker
    private let subscriptionProxyEndpoint: URL

    init(
        config: AIServiceConfiguration,
        subscriptionProxyEndpoint: URL = URL(string: "https://example.invalid/next/ai/proxy")!,
        session: URLSession = .shared,
        budgetTracker: TokenBudgetTracker = .shared
    ) {
        self.config = config
        self.subscriptionProxyEndpoint = subscriptionProxyEndpoint
        self.session = session
        self.budgetTracker = budgetTracker
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        let estimate = budgetTracker.estimateTokens(messages: messages, context: context)
        try budgetTracker.assertWithinBudget(estimate, config: config)

        let request = try makeRequest(messages: messages, context: context)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ProviderError.unacceptableStatusCode(httpResponse.statusCode)
        }

        let decoded = try decodeProviderResponse(data)
        budgetTracker.reconcile(actual: decoded.usage, config: config)
        return decoded.response
    }

    private func makeRequest(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) throws -> URLRequest {
        let destination = promptDestination
        let body = try PromptBuilder.encode(destination: destination, messages: messages, context: context)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        switch config {
        case let .byok(provider, _):
            let apiKey = try KeychainService.retrieve(for: provider)
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            if provider == .anthropic {
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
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
            #if DEBUG
            case .testOnly:
                return .openAI
            #endif
            }
        case .subscriptionProxy:
            return .subscriptionProxy
        }
    }

    private func decodeProviderResponse(_ data: Data) throws -> DecodedProviderResponse {
        switch config {
        case let .byok(provider, _):
            switch provider {
            case .anthropic:
                let response = try JSONDecoder().decode(AnthropicProviderResponse.self, from: data)
                guard let text = response.content.first(where: { !$0.text.isEmpty })?.text else {
                    throw ProviderError.invalidResponse
                }
                return DecodedProviderResponse(
                    response: .commentary(text),
                    usage: TokenUsage(
                        inputTokens: response.usage.inputTokens,
                        outputTokens: response.usage.outputTokens
                    )
                )
            case .openAI:
                return try decodeOpenAIResponse(data)
            #if DEBUG
            case .testOnly:
                return try decodeOpenAIResponse(data)
            #endif
            }
        case .subscriptionProxy:
            let response = try JSONDecoder().decode(SubscriptionProviderResponse.self, from: data)
            return try response.decoded()
        }
    }

    private func decodeOpenAIResponse(_ data: Data) throws -> DecodedProviderResponse {
        let response = try JSONDecoder().decode(OpenAIProviderResponse.self, from: data)
        guard let text = response.choices.first?.message.content, !text.isEmpty else {
            throw ProviderError.invalidResponse
        }
        return DecodedProviderResponse(
            response: .commentary(text),
            usage: TokenUsage(
                inputTokens: response.usage.promptTokens,
                outputTokens: response.usage.completionTokens
            )
        )
    }
}

nonisolated private struct DecodedProviderResponse {
    let response: AIProviderResponse
    let usage: TokenUsage
}

nonisolated private struct AnthropicProviderResponse: Decodable {
    let content: [Content]
    let usage: Usage

    struct Content: Decodable {
        let text: String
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
    let usage: Usage

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String
    }

    struct Usage: Decodable {
        let promptTokens: Int
        let completionTokens: Int

        enum CodingKeys: String, CodingKey {
            case promptTokens = "prompt_tokens"
            case completionTokens = "completion_tokens"
        }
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
