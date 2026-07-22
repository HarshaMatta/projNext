import Foundation

nonisolated enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case anthropic
    case openAI
    case gemini

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        case .gemini: "Google Gemini"
        }
    }

    var symbolName: String {
        switch self {
        case .anthropic: "sparkles"
        case .openAI: "circle.hexagongrid.fill"
        case .gemini: "diamond.fill"
        }
    }

    var keychainKey: KeychainManager.Key {
        switch self {
        case .anthropic: .anthropicAPIKey
        case .openAI: .openAIAPIKey
        case .gemini: .geminiAPIKey
        }
    }
}

nonisolated protocol LLMProviderProtocol: Sendable {
    func generateResponse(prompt: String) async throws -> String
}

nonisolated enum AIServiceFactoryError: Error, LocalizedError, Sendable {
    case missingAPIKey(AIProvider)
    case keychain(KeychainManager.KeychainError)

    var errorDescription: String? {
        switch self {
        case let .missingAPIKey(provider):
            return "Add an API key for \(provider.title) before connecting."
        case .keychain:
            return "The API key could not be read from Keychain."
        }
    }
}

/// Creates a provider client only after loading its matching key from Keychain.
nonisolated enum AIServiceFactory {
    static let selectedProviderDefaultsKey = "Next.ai.activeProvider"

    static func selectedProvider(defaults: UserDefaults = .standard) -> AIProvider {
        guard
            let rawValue = defaults.string(forKey: selectedProviderDefaultsKey),
            let provider = AIProvider(rawValue: rawValue)
        else {
            return .anthropic
        }
        return provider
    }

    static func setSelectedProvider(_ provider: AIProvider, defaults: UserDefaults = .standard) {
        defaults.set(provider.rawValue, forKey: selectedProviderDefaultsKey)
    }

    static func activeClient(defaults: UserDefaults = .standard) throws -> any LLMProviderProtocol {
        try client(for: selectedProvider(defaults: defaults))
    }

    static func client(for provider: AIProvider) throws -> any LLMProviderProtocol {
        let apiKey: String
        switch KeychainManager.apiKey(for: provider.keychainKey) {
        case let .success(value):
            guard let value else {
                throw AIServiceFactoryError.missingAPIKey(provider)
            }
            let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedValue.isEmpty else {
                throw AIServiceFactoryError.missingAPIKey(provider)
            }
            apiKey = trimmedValue
        case let .failure(error):
            throw AIServiceFactoryError.keychain(error)
        }

        switch provider {
        case .anthropic: return AnthropicClient(apiKey: apiKey)
        case .openAI: return OpenAIClient(apiKey: apiKey)
        case .gemini: return GeminiClient(apiKey: apiKey)
        }
    }
}

nonisolated enum LLMClientError: Error, LocalizedError, Sendable {
    case invalidResponse
    case requestFailed(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "The provider returned an unreadable response."
        case let .requestFailed(statusCode): "The provider rejected the request (HTTP \(statusCode))."
        }
    }
}

nonisolated struct AnthropicClient: LLMProviderProtocol {
    let apiKey: String

    func generateResponse(prompt: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONEncoder().encode(
            AnthropicRequest(model: "claude-3-5-sonnet-latest", maxTokens: 64, prompt: prompt)
        )

        let data = try await ProviderTransport.perform(request)
        let response = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        guard let text = response.content.first?.text, !text.isEmpty else {
            throw LLMClientError.invalidResponse
        }
        return text
    }
}

nonisolated struct OpenAIClient: LLMProviderProtocol {
    let apiKey: String

    func generateResponse(prompt: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            OpenAIRequest(model: "gpt-4o-mini", prompt: prompt)
        )

        let data = try await ProviderTransport.perform(request)
        let response = try JSONDecoder().decode(OpenAIResponse.self, from: data)
        guard let text = response.choices.first?.message.content, !text.isEmpty else {
            throw LLMClientError.invalidResponse
        }
        return text
    }
}

nonisolated struct GeminiClient: LLMProviderProtocol {
    let apiKey: String

    func generateResponse(prompt: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent")!)
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONEncoder().encode(GeminiRequest(prompt: prompt))

        let data = try await ProviderTransport.perform(request)
        let response = try JSONDecoder().decode(GeminiResponse.self, from: data)
        guard let text = response.candidates.first?.content.parts.first?.text, !text.isEmpty else {
            throw LLMClientError.invalidResponse
        }
        return text
    }
}

nonisolated private enum ProviderTransport {
    static func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LLMClientError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMClientError.requestFailed(statusCode: httpResponse.statusCode)
        }
        return data
    }
}

nonisolated private struct AnthropicRequest: Encodable {
    let model: String
    let maxTokens: Int
    let messages: [Message]

    init(model: String, maxTokens: Int, prompt: String) {
        self.model = model
        self.maxTokens = maxTokens
        messages = [Message(role: "user", content: prompt)]
    }

    struct Message: Encodable {
        let role: String
        let content: String
    }

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case messages
    }
}

nonisolated private struct AnthropicResponse: Decodable {
    let content: [Content]

    struct Content: Decodable {
        let text: String
    }
}

nonisolated private struct OpenAIRequest: Encodable {
    let model: String
    let messages: [Message]

    init(model: String, prompt: String) {
        self.model = model
        messages = [Message(role: "user", content: prompt)]
    }

    struct Message: Encodable {
        let role: String
        let content: String
    }
}

nonisolated private struct OpenAIResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String
    }
}

nonisolated private struct GeminiRequest: Encodable {
    let contents: [Content]

    init(prompt: String) {
        contents = [Content(parts: [Part(text: prompt)])]
    }

    struct Content: Encodable {
        let parts: [Part]
    }

    struct Part: Encodable {
        let text: String
    }
}

nonisolated private struct GeminiResponse: Decodable {
    let candidates: [Candidate]

    struct Candidate: Decodable {
        let content: Content
    }

    struct Content: Decodable {
        let parts: [Part]
    }

    struct Part: Decodable {
        let text: String
    }
}
