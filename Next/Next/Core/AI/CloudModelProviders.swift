import CryptoKit
import Foundation

nonisolated struct CloudModelConfiguration: Hashable, Sendable {
    let modelName: String
    let contextWindowTokens: Int?
    let maximumOutputTokens: Int?

    static let anthropicDefault = Self(
        modelName: "claude-sonnet-5",
        contextWindowTokens: 1_000_000,
        maximumOutputTokens: 64_000
    )
    static let openAIDefault = Self(
        modelName: "gpt-5.6-luna",
        contextWindowTokens: 1_050_000,
        maximumOutputTokens: 128_000
    )
    static let geminiDefault = Self(
        modelName: "gemini-3.6-flash",
        contextWindowTokens: 1_000_000,
        maximumOutputTokens: 65_536
    )
}

nonisolated final class AnthropicModelProvider: NextModelProvider, @unchecked Sendable {
    private let core: DirectCloudModelProvider

    var identity: ModelProviderIdentity { core.identity }
    var capabilities: ModelCapabilities { core.capabilities }

    init(
        configuration: CloudModelConfiguration = .anthropicDefault,
        session: URLSession = .shared,
        apiKeyLoader: @escaping @Sendable () throws -> String = {
            try KeychainService.retrieve(for: .anthropic)
        }
    ) {
        core = DirectCloudModelProvider(
            provider: .anthropic,
            configuration: configuration,
            session: session,
            apiKeyLoader: apiKeyLoader
        )
    }

    func availability() async -> ModelProviderAvailability { await core.availability() }
    func respond(to request: ModelRequest) async throws -> ModelResponse { try await core.respond(to: request) }
}

nonisolated final class OpenAIModelProvider: NextModelProvider, @unchecked Sendable {
    private let core: DirectCloudModelProvider

    var identity: ModelProviderIdentity { core.identity }
    var capabilities: ModelCapabilities { core.capabilities }

    init(
        configuration: CloudModelConfiguration = .openAIDefault,
        session: URLSession = .shared,
        apiKeyLoader: @escaping @Sendable () throws -> String = {
            try KeychainService.retrieve(for: .openAI)
        }
    ) {
        core = DirectCloudModelProvider(
            provider: .openAI,
            configuration: configuration,
            session: session,
            apiKeyLoader: apiKeyLoader
        )
    }

    func availability() async -> ModelProviderAvailability { await core.availability() }
    func respond(to request: ModelRequest) async throws -> ModelResponse { try await core.respond(to: request) }
}

nonisolated final class GeminiModelProvider: NextModelProvider, @unchecked Sendable {
    private let core: DirectCloudModelProvider

    var identity: ModelProviderIdentity { core.identity }
    var capabilities: ModelCapabilities { core.capabilities }

    init(
        configuration: CloudModelConfiguration = .geminiDefault,
        session: URLSession = .shared,
        apiKeyLoader: @escaping @Sendable () throws -> String = {
            try KeychainService.retrieve(for: .gemini)
        }
    ) {
        core = DirectCloudModelProvider(
            provider: .gemini,
            configuration: configuration,
            session: session,
            apiKeyLoader: apiKeyLoader
        )
    }

    func availability() async -> ModelProviderAvailability { await core.availability() }
    func respond(to request: ModelRequest) async throws -> ModelResponse { try await core.respond(to: request) }
}

nonisolated private final class DirectCloudModelProvider: NextModelProvider, @unchecked Sendable {
    let identity: ModelProviderIdentity
    let capabilities: ModelCapabilities

    private let provider: AIProvider
    private let configuration: CloudModelConfiguration
    private let session: URLSession
    private let apiKeyLoader: @Sendable () throws -> String

    init(
        provider: AIProvider,
        configuration: CloudModelConfiguration,
        session: URLSession,
        apiKeyLoader: @escaping @Sendable () throws -> String
    ) {
        self.provider = provider
        self.configuration = configuration
        self.session = session
        self.apiKeyLoader = apiKeyLoader
        switch provider {
        case .anthropic:
            identity = ModelProviderIdentity(
                id: .anthropic,
                displayName: "Anthropic",
                modelName: configuration.modelName,
                kind: .bringYourOwnKey
            )
            capabilities = ModelCapabilities(
                streaming: .buffered,
                features: [.tools, .structuredOutput, .multiTurnToolLoop, .promptCaching, .extendedReasoning],
                contextWindowTokens: configuration.contextWindowTokens,
                maximumOutputTokens: configuration.maximumOutputTokens
            )
        case .openAI:
            identity = ModelProviderIdentity(
                id: .openAI,
                displayName: "OpenAI",
                modelName: configuration.modelName,
                kind: .bringYourOwnKey
            )
            capabilities = ModelCapabilities(
                streaming: .buffered,
                features: [.tools, .structuredOutput, .multiTurnToolLoop, .promptCaching, .extendedReasoning, .vision],
                contextWindowTokens: configuration.contextWindowTokens,
                maximumOutputTokens: configuration.maximumOutputTokens
            )
        case .gemini:
            identity = ModelProviderIdentity(
                id: .gemini,
                displayName: "Google Gemini",
                modelName: configuration.modelName,
                kind: .bringYourOwnKey
            )
            capabilities = ModelCapabilities(
                streaming: .buffered,
                features: [.tools, .structuredOutput, .multiTurnToolLoop, .extendedReasoning, .vision, .documentInput],
                contextWindowTokens: configuration.contextWindowTokens,
                maximumOutputTokens: configuration.maximumOutputTokens
            )
        #if DEBUG
        case .testOnly:
            identity = ModelProviderIdentity(
                id: ModelProviderID(rawValue: provider.rawValue),
                displayName: provider.title,
                modelName: configuration.modelName,
                kind: .development
            )
            capabilities = ModelCapabilities(
                streaming: .buffered,
                features: [.structuredOutput],
                contextWindowTokens: configuration.contextWindowTokens,
                maximumOutputTokens: configuration.maximumOutputTokens
            )
        #endif
        }
    }

    func availability() async -> ModelProviderAvailability {
        do {
            let key = try apiKeyLoader().trimmingCharacters(in: .whitespacesAndNewlines)
            return key.isEmpty ? .unavailable(.missingCredential) : .available
        } catch {
            return .unavailable(.missingCredential)
        }
    }

    func respond(to request: ModelRequest) async throws -> ModelResponse {
        for requirement in request.requiredCapabilities where !capabilities.features.contains(requirement) {
            throw NextModelError.unsupportedCapability(requirement)
        }
        let key: String
        do {
            key = try apiKeyLoader().trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw NextModelError.authentication
        }
        guard !key.isEmpty else { throw NextModelError.authentication }

        var urlRequest = try makeURLRequest(for: request, apiKey: key)
        urlRequest.timeoutInterval = 60
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw NextModelError.providerFailure(statusCode: nil, retryable: true, message: nil)
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                throw Self.httpError(status: httpResponse.statusCode, headers: httpResponse.allHeaderFields, data: data)
            }
            switch provider {
            case .anthropic: return try decodeAnthropic(data)
            case .openAI: return try decodeOpenAI(data)
            case .gemini: return try decodeGemini(data)
            #if DEBUG
            case .testOnly: return try decodeOpenAI(data)
            #endif
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as NextModelError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw NextModelError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost:
                throw NextModelError.networkUnavailable
            default:
                throw NextModelError.providerFailure(statusCode: nil, retryable: true, message: nil)
            }
        } catch {
            throw NextModelError.schemaValidationFailed(
                diagnostics: "The provider response could not be decoded.",
                responseHash: nil
            )
        }
    }

    private func makeURLRequest(for request: ModelRequest, apiKey: String) throws -> URLRequest {
        let endpoint: URL
        let body: [String: Any]
        switch provider {
        case .anthropic:
            endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
            body = anthropicBody(for: request)
        case .openAI:
            endpoint = URL(string: "https://api.openai.com/v1/responses")!
            body = openAIBody(for: request)
        case .gemini:
            endpoint = URL(
                string: "https://generativelanguage.googleapis.com/v1beta/models/\(configuration.modelName):generateContent"
            )!
            body = geminiBody(for: request)
        #if DEBUG
        case .testOnly:
            endpoint = provider.endpoint
            body = openAIBody(for: request)
        #endif
        }

        var result = URLRequest(url: endpoint)
        result.httpMethod = "POST"
        result.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        result.setValue("application/json", forHTTPHeaderField: "Content-Type")
        switch provider {
        case .anthropic:
            result.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            result.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openAI:
            result.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .gemini:
            result.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        #if DEBUG
        case .testOnly:
            result.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        #endif
        }
        return result
    }

    private func anthropicBody(for request: ModelRequest) -> [String: Any] {
        var result: [String: Any] = [
            "model": configuration.modelName,
            "max_tokens": effectiveMaxTokens(request),
            "messages": anthropicMessages(request.context)
        ]
        let system = request.context.filter { $0.role == .system }.map { block -> [String: Any] in
            var value: [String: Any] = ["type": "text", "text": block.text]
            if block.cachePolicy == .ephemeralBreakpoint {
                value["cache_control"] = ["type": "ephemeral"]
            }
            return value
        }
        if !system.isEmpty { result["system"] = system }
        if !request.tools.isEmpty {
            result["tools"] = request.tools.map {
                [
                    "name": $0.name,
                    "description": $0.description,
                    "input_schema": $0.inputSchema.foundationObject,
                    "strict": true
                ] as [String: Any]
            }
            result["tool_choice"] = anthropicToolChoice(request.toolPolicy)
        }
        if case let .structured(_, schema) = request.output {
            result["output_config"] = [
                "format": ["type": "json_schema", "schema": schema.foundationObject]
            ]
        }
        if let thinking = anthropicThinking(request.reasoning) {
            result["thinking"] = thinking
        }
        return result
    }

    private func openAIBody(for request: ModelRequest) -> [String: Any] {
        let systemText = request.context.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        var result: [String: Any] = [
            "model": configuration.modelName,
            "store": false,
            "input": request.context.filter { $0.role != .system }.map { block in
                let content: [String: Any] = ["type": "input_text", "text": block.text]
                return [
                    "role": block.role == .assistant ? "assistant" : "user",
                    "content": [content]
                ] as [String: Any]
            },
            "max_output_tokens": effectiveMaxTokens(request),
            "truncation": "disabled"
        ]
        if !systemText.isEmpty { result["instructions"] = systemText }
        if request.context.contains(where: { $0.cachePolicy == .ephemeralBreakpoint }) {
            result["prompt_cache_key"] = request.deduplicationHash
        }
        if case let .structured(name, schema) = request.output {
            result["text"] = [
                "format": [
                    "type": "json_schema",
                    "name": name,
                    "schema": schema.foundationObject,
                    "strict": true
                ]
            ]
        }
        if !request.tools.isEmpty {
            result["tools"] = request.tools.map {
                [
                    "type": "function",
                    "name": $0.name,
                    "description": $0.description,
                    "parameters": $0.inputSchema.foundationObject,
                    "strict": true
                ] as [String: Any]
            }
            result["tool_choice"] = openAIToolChoice(request.toolPolicy)
        }
        if let effort = reasoningEffort(request.reasoning) {
            result["reasoning"] = ["effort": effort, "summary": "none"]
        }
        return result
    }

    private func geminiBody(for request: ModelRequest) -> [String: Any] {
        let systemText = request.context.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        var generation: [String: Any] = ["maxOutputTokens": effectiveMaxTokens(request)]
        if case let .structured(_, schema) = request.output {
            generation["responseMimeType"] = "application/json"
            generation["responseJsonSchema"] = schema.foundationObject
        }
        if let budget = geminiThinkingBudget(request.reasoning) {
            generation["thinkingConfig"] = ["thinkingBudget": budget, "includeThoughts": false]
        }
        var result: [String: Any] = [
            "contents": request.context.filter { $0.role != .system }.map {
                [
                    "role": $0.role == .assistant ? "model" : "user",
                    "parts": [["text": $0.text]]
                ] as [String: Any]
            },
            "generationConfig": generation
        ]
        if !systemText.isEmpty {
            result["systemInstruction"] = ["parts": [["text": systemText]]]
        }
        if !request.tools.isEmpty {
            result["tools"] = [[
                "functionDeclarations": request.tools.map {
                    [
                        "name": $0.name,
                        "description": $0.description,
                        "parametersJsonSchema": $0.inputSchema.foundationObject
                    ] as [String: Any]
                }
            ]]
            result["toolConfig"] = ["functionCallingConfig": geminiToolChoice(request.toolPolicy)]
        }
        return result
    }

    private func decodeAnthropic(_ data: Data) throws -> ModelResponse {
        let root = try Self.object(from: data)
        let content = root["content"] as? [[String: Any]] ?? []
        var textParts: [String] = []
        var calls: [ModelToolCall] = []
        for block in content {
            switch block["type"] as? String {
            case "text":
                if let text = block["text"] as? String { textParts.append(text) }
            case "tool_use":
                guard let name = block["name"] as? String,
                      let input = block["input"] else { continue }
                calls.append(
                    ModelToolCall(
                        id: block["id"] as? String ?? UUID().uuidString,
                        name: name,
                        arguments: try ModelJSONValue(foundationObject: input)
                    )
                )
            default:
                continue // Thinking and signatures are intentionally not exposed or persisted.
            }
        }
        let usage = root["usage"] as? [String: Any] ?? [:]
        let text = textParts.joined()
        return ModelResponse(
            text: text.isEmpty ? nil : text,
            structuredOutput: try structuredOutput(from: text),
            toolCalls: calls,
            stopReason: Self.stopReason(root["stop_reason"] as? String, hasTools: !calls.isEmpty),
            provider: identity,
            usage: ModelUsage(
                inputTokens: Self.int(usage["input_tokens"]),
                outputTokens: Self.int(usage["output_tokens"]),
                cachedInputTokens: Self.int(usage["cache_read_input_tokens"]),
                cacheCreationInputTokens: Self.int(usage["cache_creation_input_tokens"]),
                reasoningTokens: Self.int(usage["thinking_tokens"])
            ),
            continuationMetadata: [:]
        )
    }

    private func decodeOpenAI(_ data: Data) throws -> ModelResponse {
        let root = try Self.object(from: data)
        let output = root["output"] as? [[String: Any]] ?? []
        var textParts: [String] = []
        var calls: [ModelToolCall] = []
        for item in output {
            switch item["type"] as? String {
            case "message":
                for content in item["content"] as? [[String: Any]] ?? [] {
                    if content["type"] as? String == "refusal" {
                        throw NextModelError.refusal(reason: content["refusal"] as? String)
                    }
                    if let text = content["text"] as? String { textParts.append(text) }
                }
            case "function_call":
                guard let name = item["name"] as? String else { continue }
                guard let argumentsText = item["arguments"] as? String,
                      let extracted = JSONExtractor.extractJSON(from: argumentsText),
                      let argumentsData = extracted.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: argumentsData),
                      let arguments = try? ModelJSONValue(foundationObject: object) else {
                    continue
                }
                calls.append(
                    ModelToolCall(
                        id: item["call_id"] as? String ?? item["id"] as? String ?? UUID().uuidString,
                        name: name,
                        arguments: arguments
                    )
                )
            default:
                continue
            }
        }
        let usage = root["usage"] as? [String: Any] ?? [:]
        let inputDetails = usage["input_tokens_details"] as? [String: Any] ?? [:]
        let outputDetails = usage["output_tokens_details"] as? [String: Any] ?? [:]
        let text = textParts.joined()
        return ModelResponse(
            text: text.isEmpty ? nil : text,
            structuredOutput: try structuredOutput(from: text),
            toolCalls: calls,
            stopReason: Self.openAIStopReason(root: root, hasTools: !calls.isEmpty),
            provider: identity,
            usage: ModelUsage(
                inputTokens: Self.int(usage["input_tokens"]),
                outputTokens: Self.int(usage["output_tokens"]),
                cachedInputTokens: Self.int(inputDetails["cached_tokens"]),
                cacheCreationInputTokens: Self.int(inputDetails["cache_write_tokens"]),
                reasoningTokens: Self.int(outputDetails["reasoning_tokens"])
            ),
            continuationMetadata: (root["id"] as? String).map { ["responseID": $0] } ?? [:]
        )
    }

    private func decodeGemini(_ data: Data) throws -> ModelResponse {
        let root = try Self.object(from: data)
        let candidate = (root["candidates"] as? [[String: Any]])?.first ?? [:]
        let content = candidate["content"] as? [String: Any] ?? [:]
        let parts = content["parts"] as? [[String: Any]] ?? []
        var textParts: [String] = []
        var calls: [ModelToolCall] = []
        var continuation: [String: String] = [:]
        for part in parts {
            if part["thought"] as? Bool != true, let text = part["text"] as? String {
                textParts.append(text)
            }
            if let signature = part["thoughtSignature"] as? String {
                continuation["thoughtSignature"] = signature
            }
            if let call = part["functionCall"] as? [String: Any],
               let name = call["name"] as? String {
                calls.append(
                    ModelToolCall(
                        id: call["id"] as? String ?? UUID().uuidString,
                        name: name,
                        arguments: try ModelJSONValue(foundationObject: call["args"] ?? [:])
                    )
                )
            }
        }
        let usage = root["usageMetadata"] as? [String: Any] ?? [:]
        let text = textParts.joined()
        return ModelResponse(
            text: text.isEmpty ? nil : text,
            structuredOutput: try structuredOutput(from: text),
            toolCalls: calls,
            stopReason: Self.stopReason(candidate["finishReason"] as? String, hasTools: !calls.isEmpty),
            provider: identity,
            usage: ModelUsage(
                inputTokens: Self.int(usage["promptTokenCount"]),
                outputTokens: Self.int(usage["candidatesTokenCount"]),
                cachedInputTokens: Self.int(usage["cachedContentTokenCount"]),
                cacheCreationInputTokens: 0,
                reasoningTokens: Self.int(usage["thoughtsTokenCount"])
            ),
            continuationMetadata: continuation
        )
    }

    private func structuredOutput(from text: String) throws -> ModelJSONValue? {
        guard let extracted = JSONExtractor.extractJSON(from: text),
              let data = extracted.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return try ModelJSONValue(foundationObject: object)
    }

    private func effectiveMaxTokens(_ request: ModelRequest) -> Int {
        let requested = request.maximumOutputTokens ?? 4_096
        let capped = min(requested, configuration.maximumOutputTokens ?? requested)
        if case .tokenBudget(let budget) = request.reasoning {
            return max(capped, max(1_024, budget) + 1_024)
        }
        return capped
    }

    private func anthropicMessages(_ blocks: [ModelContextBlock]) -> [[String: Any]] {
        var messages: [[String: Any]] = []
        for block in blocks where block.role != .system {
            let role = block.role == .assistant ? "assistant" : "user"
            var content: [String: Any] = ["type": "text", "text": block.text]
            if block.cachePolicy == .ephemeralBreakpoint {
                content["cache_control"] = ["type": "ephemeral"]
            }
            if messages.last?["role"] as? String == role,
               var existing = messages.last?["content"] as? [[String: Any]] {
                existing.append(content)
                messages[messages.count - 1]["content"] = existing
            } else {
                messages.append(["role": role, "content": [content]])
            }
        }
        return messages
    }

    private func anthropicToolChoice(_ policy: ModelToolPolicy) -> [String: Any] {
        switch policy {
        case .disabled: ["type": "none"]
        case .automatic: ["type": "auto"]
        case .required: ["type": "any"]
        case .requiredTool(let name): ["type": "tool", "name": name]
        }
    }

    private func openAIToolChoice(_ policy: ModelToolPolicy) -> Any {
        switch policy {
        case .disabled: "none"
        case .automatic: "auto"
        case .required: "required"
        case .requiredTool(let name): ["type": "function", "name": name]
        }
    }

    private func geminiToolChoice(_ policy: ModelToolPolicy) -> [String: Any] {
        switch policy {
        case .disabled: ["mode": "NONE"]
        case .automatic: ["mode": "AUTO"]
        case .required: ["mode": "ANY"]
        case .requiredTool(let name): ["mode": "ANY", "allowedFunctionNames": [name]]
        }
    }

    private func anthropicThinking(_ policy: ModelReasoningPolicy) -> [String: Any]? {
        switch policy {
        case .disabled: nil
        case .tokenBudget(let budget):
            ["type": "enabled", "budget_tokens": max(1_024, budget), "display": "omitted"]
        case .light, .moderate, .deep:
            ["type": "adaptive", "display": "omitted"]
        }
    }

    private func reasoningEffort(_ policy: ModelReasoningPolicy) -> String? {
        switch policy {
        case .disabled: nil
        case .light: "low"
        case .moderate: "medium"
        case .deep: "high"
        case .tokenBudget(let budget): budget >= 8_192 ? "high" : budget >= 2_048 ? "medium" : "low"
        }
    }

    private func geminiThinkingBudget(_ policy: ModelReasoningPolicy) -> Int? {
        switch policy {
        case .disabled: nil
        case .light: 1_024
        case .moderate: 2_048
        case .deep: 8_192
        case .tokenBudget(let budget): max(0, budget)
        }
    }

    private static func object(from data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NextModelError.schemaValidationFailed(
                diagnostics: "The provider response was not a JSON object.",
                responseHash: responseHash(data)
            )
        }
        return object
    }

    private static func int(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? 0
    }

    private static func stopReason(_ raw: String?, hasTools: Bool) -> ModelStopReason {
        if hasTools { return .toolUse }
        switch raw?.lowercased() {
        case "end_turn", "stop", "stop_sequence", "finished": return .completed
        case "max_tokens", "max_tokens_exceeded", "length": return .maximumTokens
        case "safety", "blocked": return .refusal
        default: return .unknown
        }
    }

    private static func openAIStopReason(root: [String: Any], hasTools: Bool) -> ModelStopReason {
        if hasTools { return .toolUse }
        if root["status"] as? String == "completed" { return .completed }
        if let details = root["incomplete_details"] as? [String: Any],
           details["reason"] as? String == "max_output_tokens" {
            return .maximumTokens
        }
        return .unknown
    }

    private static func httpError(status: Int, headers: [AnyHashable: Any], data: Data) -> NextModelError {
        let retryAfter = (headers["Retry-After"] as? String).flatMap(TimeInterval.init)
        switch status {
        case 401, 403:
            return .authentication
        case 408:
            return .timeout
        case 429:
            return .rateLimited(retryAfter: retryAfter, resetAt: nil)
        case 400:
            let message = providerMessage(data)
            if message.localizedCaseInsensitiveContains("context") {
                return .contextTooLarge(observedTokens: nil, limit: nil)
            }
            return .invalidRequest(message.isEmpty ? "The provider rejected the request." : message)
        case 500...599:
            return .providerFailure(statusCode: status, retryable: true, message: providerMessage(data))
        default:
            return .providerFailure(statusCode: status, retryable: false, message: providerMessage(data))
        }
    }

    private static func providerMessage(_ data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        if let error = root["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        return root["message"] as? String ?? ""
    }

    private static func responseHash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
