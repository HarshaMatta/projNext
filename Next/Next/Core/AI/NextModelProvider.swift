import Foundation

nonisolated struct ModelProviderID: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static let appleOnDevice = Self(rawValue: "apple.on-device")
    static let applePrivateCloud = Self(rawValue: "apple.private-cloud-compute")
    static let anthropic = Self(rawValue: "byok.anthropic")
    static let openAI = Self(rawValue: "byok.openai")
    static let gemini = Self(rawValue: "byok.gemini")
    static let mock = Self(rawValue: "development.mock")
}

nonisolated enum ModelPrivacyBoundary: Codable, Hashable, Sendable {
    case localOnly
    case appleModels
    case byok(AIProvider)
    case mock
}

nonisolated enum ModelProviderKind: String, Codable, Hashable, Sendable {
    case onDevice
    case appleManagedCloud
    case bringYourOwnKey
    case development
}

nonisolated struct ModelProviderIdentity: Codable, Hashable, Sendable {
    let id: ModelProviderID
    let displayName: String
    let modelName: String
    let kind: ModelProviderKind
}

nonisolated enum ModelStreamingMode: String, Codable, Hashable, Sendable {
    case native
    case buffered
}

nonisolated enum ModelCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case tools
    case structuredOutput
    case multiTurnToolLoop
    case promptCaching
    case extendedReasoning
    case vision
    case documentInput
}

nonisolated struct ModelCapabilities: Codable, Hashable, Sendable {
    let streaming: ModelStreamingMode
    let features: Set<ModelCapability>
    let contextWindowTokens: Int?
    let maximumOutputTokens: Int?

    func supports(_ requirements: Set<ModelCapability>) -> Bool {
        requirements.isSubset(of: features)
    }
}

nonisolated enum ModelProviderUnavailableReason: Codable, Hashable, Sendable {
    case deviceIneligible
    case appleIntelligenceDisabled
    case modelNotReady
    case operatingSystemUnsupported
    case missingCredential
    case privateCloudUnavailable
    case providerNotConfigured
    case other(String)
}

nonisolated enum ModelProviderAvailability: Codable, Hashable, Sendable {
    case available
    case unavailable(ModelProviderUnavailableReason)
}

nonisolated indirect enum ModelJSONValue: Codable, Hashable, Sendable {
    case object([String: ModelJSONValue])
    case array([ModelJSONValue])
    case string(String)
    case integer(Int)
    case number(Double)
    case boolean(Bool)
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([ModelJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: ModelJSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

nonisolated enum ModelContextRole: String, Codable, Hashable, Sendable {
    case system
    case vaultContext
    case user
    case assistant
    case tool
}

nonisolated enum ModelCachePolicy: String, Codable, Hashable, Sendable {
    case none
    case ephemeralBreakpoint
}

nonisolated struct ModelContextBlock: Codable, Hashable, Sendable {
    let role: ModelContextRole
    let text: String
    let cachePolicy: ModelCachePolicy

    init(role: ModelContextRole, text: String, cachePolicy: ModelCachePolicy = .none) {
        self.role = role
        self.text = text
        self.cachePolicy = cachePolicy
    }
}

nonisolated enum ModelOutputContract: Codable, Hashable, Sendable {
    case text
    case structured(name: String, schema: ModelJSONValue)
}

nonisolated struct ModelToolDefinition: Codable, Hashable, Sendable {
    let name: String
    let description: String
    let inputSchema: ModelJSONValue
}

nonisolated enum ModelToolPolicy: Codable, Hashable, Sendable {
    case disabled
    case automatic
    case required
    case requiredTool(named: String)
}

nonisolated enum ModelReasoningPolicy: Codable, Hashable, Sendable {
    case disabled
    case light
    case moderate
    case deep
    case tokenBudget(Int)
}

nonisolated struct ModelRequest: Codable, Hashable, Sendable {
    let id: UUID
    let deduplicationHash: String
    let context: [ModelContextBlock]
    let output: ModelOutputContract
    let tools: [ModelToolDefinition]
    let toolPolicy: ModelToolPolicy
    let reasoning: ModelReasoningPolicy
    let maximumOutputTokens: Int?
    let requiredCapabilities: Set<ModelCapability>
    let privacyBoundary: ModelPrivacyBoundary

    init(
        id: UUID = UUID(),
        deduplicationHash: String,
        context: [ModelContextBlock],
        output: ModelOutputContract = .text,
        tools: [ModelToolDefinition] = [],
        toolPolicy: ModelToolPolicy = .disabled,
        reasoning: ModelReasoningPolicy = .disabled,
        maximumOutputTokens: Int? = nil,
        requiredCapabilities: Set<ModelCapability> = [],
        privacyBoundary: ModelPrivacyBoundary
    ) {
        self.id = id
        self.deduplicationHash = deduplicationHash
        self.context = context
        self.output = output
        self.tools = tools
        self.toolPolicy = toolPolicy
        self.reasoning = reasoning
        self.maximumOutputTokens = maximumOutputTokens
        self.requiredCapabilities = requiredCapabilities
        self.privacyBoundary = privacyBoundary
    }
}

nonisolated struct ModelToolCall: Codable, Hashable, Sendable {
    let id: String
    let name: String
    let arguments: ModelJSONValue
}

nonisolated enum ModelStopReason: String, Codable, Hashable, Sendable {
    case completed
    case toolUse
    case maximumTokens
    case refusal
    case cancelled
    case unknown
}

nonisolated struct ModelUsage: Codable, Hashable, Sendable {
    let inputTokens: Int
    let outputTokens: Int
    let cachedInputTokens: Int
    let cacheCreationInputTokens: Int
    let reasoningTokens: Int

    static let zero = Self(
        inputTokens: 0,
        outputTokens: 0,
        cachedInputTokens: 0,
        cacheCreationInputTokens: 0,
        reasoningTokens: 0
    )
}

nonisolated struct ModelResponse: Sendable {
    let text: String?
    let structuredOutput: ModelJSONValue?
    let toolCalls: [ModelToolCall]
    let stopReason: ModelStopReason
    let provider: ModelProviderIdentity
    let usage: ModelUsage
    let continuationMetadata: [String: String]
}

nonisolated enum ModelResponseChunk: Sendable {
    case textDelta(String)
    case structuredSnapshot(ModelJSONValue)
    case toolCall(ModelToolCall)
    case usage(ModelUsage)
    case completed(ModelResponse)
}

nonisolated enum NextModelError: Error, LocalizedError, Sendable {
    case contextTooLarge(observedTokens: Int?, limit: Int?)
    case rateLimited(retryAfter: TimeInterval?, resetAt: Date?)
    case refusal(reason: String?)
    case guardrailViolation(reason: String?)
    case timeout
    case authentication
    case networkUnavailable
    case schemaValidationFailed(diagnostics: String, responseHash: String?)
    case providerUnavailable(ModelProviderUnavailableReason)
    case unsupportedCapability(ModelCapability)
    case unsupportedInput(String)
    case concurrentRequest
    case providerFailure(statusCode: Int?, retryable: Bool, message: String?)
    case invalidRequest(String)

    var errorDescription: String? {
        switch self {
        case .contextTooLarge: "The request is too large for the selected model."
        case .rateLimited: "The selected model is temporarily rate limited."
        case .refusal(let reason): reason ?? "The model declined this request."
        case .guardrailViolation(let reason): reason ?? "The request was blocked by model safety controls."
        case .timeout: "The model request timed out."
        case .authentication: "The provider credential is missing or invalid."
        case .networkUnavailable: "The model provider cannot be reached."
        case .schemaValidationFailed: "The model response did not match the required structure."
        case .providerUnavailable: "The selected model is unavailable."
        case .unsupportedCapability: "The selected model does not support a required capability."
        case .unsupportedInput(let message): message
        case .concurrentRequest: "The model session is already processing another request."
        case .providerFailure(_, _, let message): message ?? "The model provider could not complete the request."
        case .invalidRequest(let message): message
        }
    }
}

nonisolated protocol NextModelProvider: Sendable {
    var identity: ModelProviderIdentity { get }
    var capabilities: ModelCapabilities { get }

    func availability() async -> ModelProviderAvailability
    func respond(to request: ModelRequest) async throws -> ModelResponse
    func streamResponse(to request: ModelRequest) -> AsyncThrowingStream<ModelResponseChunk, Error>
}

nonisolated extension NextModelProvider {
    func streamResponse(to request: ModelRequest) -> AsyncThrowingStream<ModelResponseChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let response = try await respond(to: request)
                    if let text = response.text, !text.isEmpty {
                        continuation.yield(.textDelta(text))
                    }
                    if let structuredOutput = response.structuredOutput {
                        continuation.yield(.structuredSnapshot(structuredOutput))
                    }
                    for toolCall in response.toolCalls {
                        continuation.yield(.toolCall(toolCall))
                    }
                    continuation.yield(.usage(response.usage))
                    continuation.yield(.completed(response))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
