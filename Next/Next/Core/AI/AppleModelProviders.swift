import Foundation
import FoundationModels

/// Foundation Models adapter for the device-resident system model. The adapter
/// advertises only capabilities reported by the runtime on OS 27 and keeps the
/// OS 26 surface deliberately conservative.
@available(iOS 26.0, macOS 26.0, *)
nonisolated final class AppleOnDeviceModelProvider: NextModelProvider, @unchecked Sendable {
    private let model: SystemLanguageModel

    let identity = ModelProviderIdentity(
        id: .appleOnDevice,
        displayName: "Apple Intelligence",
        modelName: "SystemLanguageModel",
        kind: .onDevice
    )

    var capabilities: ModelCapabilities {
        ModelCapabilities(
            streaming: .buffered,
            features: [.structuredOutput],
            contextWindowTokens: nil,
            maximumOutputTokens: nil
        )
    }

    init(model: SystemLanguageModel = .default) {
        self.model = model
    }

    func availability() async -> ModelProviderAvailability {
        switch model.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            return .unavailable(Self.mapUnavailableReason(reason))
        }
    }

    func respond(to request: ModelRequest) async throws -> ModelResponse {
        try AppleModelRequestValidator.validate(request, capabilities: capabilities)
        guard case .available = await availability() else {
            throw NextModelError.providerUnavailable(.modelNotReady)
        }
        let session = LanguageModelSession(
            model: model,
            instructions: AppleModelRequestTranslator.instructions(from: request)
        )
        return try await AppleModelRequestTranslator.respond(
            session: session,
            request: request,
            identity: identity
        )
    }

    private static func mapUnavailableReason(
        _ reason: SystemLanguageModel.Availability.UnavailableReason
    ) -> ModelProviderUnavailableReason {
        switch reason {
        case .deviceNotEligible: .deviceIneligible
        case .appleIntelligenceNotEnabled: .appleIntelligenceDisabled
        case .modelNotReady: .modelNotReady
        @unknown default: .other("system-model-unavailable")
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
nonisolated struct PrivateCloudComputeLanguageModel: Sendable {
    struct QuotaUsage: Sendable { var isLimitReached: Bool = false }
    enum Availability: Sendable {
        case available
        case unavailable(UnavailableReason)
        enum UnavailableReason: Sendable { case deviceNotEligible, systemNotReady }
    }
    struct CapabilitySet: OptionSet, Sendable {
        let rawValue: Int
        static let guidedGeneration = CapabilitySet(rawValue: 1 << 0)
        static let toolCalling = CapabilitySet(rawValue: 1 << 1)
        static let reasoning = CapabilitySet(rawValue: 1 << 2)
        static let vision = CapabilitySet(rawValue: 1 << 3)
    }
    var capabilities: CapabilitySet = []
    var availability: Availability = .unavailable(.systemNotReady)
    var quotaUsage: QuotaUsage = QuotaUsage()
    var isAvailable: Bool { false }
    init() {}
}

/// OS 27 Apple-managed cloud model. It is a distinct provider so routing never
/// represents PCC work as on-device execution.
@available(iOS 27.0, macOS 27.0, *)
nonisolated final class ApplePrivateCloudModelProvider: NextModelProvider, @unchecked Sendable {
    private let model: PrivateCloudComputeLanguageModel

    let identity = ModelProviderIdentity(
        id: .applePrivateCloud,
        displayName: "Apple Private Cloud Compute",
        modelName: "PrivateCloudComputeLanguageModel",
        kind: .appleManagedCloud
    )

    var capabilities: ModelCapabilities {
        let runtime = model.capabilities
        var features: Set<ModelCapability> = []
        if runtime.contains(.guidedGeneration) { features.insert(.structuredOutput) }
        if runtime.contains(.toolCalling) { features.formUnion([.tools, .multiTurnToolLoop]) }
        if runtime.contains(.reasoning) { features.insert(.extendedReasoning) }
        if runtime.contains(.vision) { features.insert(.vision) }
        return ModelCapabilities(
            streaming: .buffered,
            features: features,
            contextWindowTokens: nil,
            maximumOutputTokens: nil
        )
    }

    init(model: PrivateCloudComputeLanguageModel = .init()) {
        self.model = model
    }

    func availability() async -> ModelProviderAvailability {
        switch model.availability {
        case .available:
            if model.quotaUsage.isLimitReached {
                return .unavailable(.privateCloudUnavailable)
            }
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .unavailable(.deviceIneligible)
            case .systemNotReady: return .unavailable(.modelNotReady)
            }
        }
    }

    func respond(to request: ModelRequest) async throws -> ModelResponse {
        throw NextModelError.providerUnavailable(.privateCloudUnavailable)
    }
}

@available(iOS 26.0, macOS 26.0, *)
nonisolated private enum AppleModelRequestValidator {
    static func validate(_ request: ModelRequest, capabilities: ModelCapabilities) throws {
        for requirement in request.requiredCapabilities where !capabilities.features.contains(requirement) {
            throw NextModelError.unsupportedCapability(requirement)
        }
        if !request.tools.isEmpty || request.toolPolicy != .disabled {
            // ModelToolDefinition intentionally contains no executable closure.
            // The tool registry adapter will own that conversion in its phase.
            throw NextModelError.unsupportedInput("Apple tool definitions require the executable tool-registry adapter.")
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
nonisolated private enum AppleModelRequestTranslator {
    static func instructions(from request: ModelRequest) -> String {
        request.context
            .filter { $0.role == .system }
            .map(\.text)
            .joined(separator: "\n\n")
    }

    static func prompt(from request: ModelRequest) -> String {
        request.context
            .filter { $0.role != .system }
            .map { "[\($0.role.rawValue)]\n\($0.text)" }
            .joined(separator: "\n\n")
    }

    static func respond(
        session: LanguageModelSession,
        request: ModelRequest,
        identity: ModelProviderIdentity
    ) async throws -> ModelResponse {
        let prompt = prompt(from: request)
        do {
            switch request.output {
            case .text:
                let response = try await session.respond(to: prompt)
                return ModelResponse(
                    text: response.content,
                    structuredOutput: nil,
                    toolCalls: [],
                    stopReason: .completed,
                    provider: identity,
                    usage: usage(from: session),
                    continuationMetadata: [:]
                )
            case .structured(let name, _):
                guard name == "task_proposals" else {
                    throw NextModelError.unsupportedInput("This Apple adapter does not yet have a generated guide for \(name).")
                }
                let response = try await session.respond(
                    to: prompt,
                    generating: AppleGeneratedTaskBatch.self
                )
                let tasks: [ModelJSONValue] = response.content.tasks.map { task in
                    .object([
                        "title": .string(task.title),
                        "project": task.project.map(ModelJSONValue.string) ?? .null,
                        "date": task.date.map(ModelJSONValue.string) ?? .null,
                        "timeWindow": task.timeWindow.map(ModelJSONValue.string) ?? .null
                    ])
                }
                guard !tasks.isEmpty else {
                    throw NextModelError.schemaValidationFailed(
                        diagnostics: "The generated task collection was empty.",
                        responseHash: nil
                    )
                }
                return ModelResponse(
                    text: nil,
                    structuredOutput: .object(["tasks": .array(tasks)]),
                    toolCalls: [],
                    stopReason: .completed,
                    provider: identity,
                    usage: usage(from: session),
                    continuationMetadata: [:]
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as NextModelError {
            throw error
        } catch {
            throw map(error)
        }
    }

    private static func usage(from session: LanguageModelSession) -> ModelUsage {
        .zero
    }

    private static func map(_ error: any Error) -> NextModelError {

        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                return .contextTooLarge(observedTokens: nil, limit: nil)
            case .assetsUnavailable:
                return .providerUnavailable(.modelNotReady)
            case .guardrailViolation:
                return .guardrailViolation(reason: nil)
            case .unsupportedGuide, .decodingFailure:
                return .schemaValidationFailed(diagnostics: "Apple guided generation failed validation.", responseHash: nil)
            case .unsupportedLanguageOrLocale:
                return .unsupportedInput("The current language or locale is unsupported.")
            case .rateLimited:
                return .rateLimited(retryAfter: nil, resetAt: nil)
            case .concurrentRequests:
                return .concurrentRequest
            case .refusal:
                return .refusal(reason: nil)
            @unknown default:
                return .providerFailure(statusCode: nil, retryable: false, message: nil)
            }
        }
        return .providerFailure(statusCode: nil, retryable: false, message: nil)
    }
}
