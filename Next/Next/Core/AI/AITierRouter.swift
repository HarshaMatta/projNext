import Foundation
import FoundationModels

nonisolated enum AppleComputeTier: Equatable, Sendable {
    case onDevice
}

/// Chooses the configured AI source and rejects requests when that source is unavailable.
nonisolated struct AITierRouter: AIProviding {
    enum ExecutionMode: Equatable, Sendable {
        case appleIntelligence(AppleComputeTier)
        case appleModels
        case cloud(AIProvider)
        case unavailable
    }

    enum RouterError: Error, Equatable, LocalizedError, Sendable {
        case unavailable

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "Add an API key or enable Apple Intelligence to use AI features."
            }
        }
    }

    private let executionModeResolver: () -> ExecutionMode
    private let cloudProviderFactory: (AIProvider) -> any AIProviding
    private let appleProviderFactory: () -> any AIProviding

    init(
        executionModeResolver: @escaping () -> ExecutionMode = AITierRouter.executionMode,
        cloudProviderFactory: @escaping (AIProvider) -> any AIProviding = {
            let provider: any NextModelProvider = switch $0 {
            case .anthropic: AnthropicModelProvider()
            case .openAI: OpenAIModelProvider()
            case .gemini: GeminiModelProvider()
            #if DEBUG
            case .testOnly: MockModelProvider()
            #endif
            }
            return NextModelLegacyAdapter(provider: provider, privacyBoundary: .byok($0))
        },
        appleProviderFactory: @escaping () -> any AIProviding = {
            if #available(iOS 26.0, macOS 26.0, *) {
                NextModelLegacyAdapter(
                    provider: AppleOnDeviceModelProvider(),
                    privacyBoundary: .localOnly
                )
            } else {
                UnavailableAppleIntelligenceProvider()
            }
        }
    ) {
        self.executionModeResolver = executionModeResolver
        self.cloudProviderFactory = cloudProviderFactory
        self.appleProviderFactory = appleProviderFactory
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        switch executionModeResolver() {
        case let .cloud(provider):
            return try await generateCloudResponse(
                provider: provider,
                messages: messages,
                context: context,
                kind: kind
            )
        case .appleIntelligence(.onDevice):
            return try await appleProviderFactory().generateResponse(
                for: messages,
                context: context,
                kind: kind
            )
        case .appleModels:
            let request = ModelRequestFactory.makeRequest(
                messages: messages,
                context: context,
                kind: kind,
                privacyBoundary: .appleModels
            )
            let selected = try await ModelProviderRegistry().provider(for: request)
            let response = try await selected.respond(to: request)
            return try NextModelLegacyAdapter.legacyResponse(
                from: response,
                kind: kind,
                messages: messages,
                requestHash: request.deduplicationHash
            )
        case .unavailable:
            throw RouterError.unavailable
        }
    }

    private func generateCloudResponse(
        provider: AIProvider,
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        let userPrompt = messages.last(where: { $0.sender == .user })?.text
            ?? messages.last?.text
            ?? ""
        let response = try await cloudProviderFactory(provider).generateResponse(
            for: messages,
            context: context,
            kind: kind
        )
        guard kind == .taskExtraction else { return response }
        switch response {
        case let .commentary(text):
            return try structuredProposal(from: text, originalPrompt: userPrompt)
        case .commentaryFallback:
            return response
        case .proposal:
            return response
        }
    }

    static func executionMode() -> ExecutionMode {
        executionMode(
            defaults: .standard,
            apiKeyLoader: { try? KeychainService.retrieve(for: $0) },
            appleIntelligenceEligibility: checkAppleIntelligenceEligibility
        )
    }

    static func executionMode(
        defaults: UserDefaults,
        apiKeyLoader: (AIProvider) -> String?,
        appleIntelligenceEligibility: () -> Bool
    ) -> ExecutionMode {
        guard let privacyMode = AIServiceFactory.privacyMode(defaults: defaults) else {
            return .unavailable
        }

        switch privacyMode {
        case .byok(let provider):
            guard
                let apiKey = apiKeyLoader(provider),
                !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return .unavailable
            }
            return .cloud(provider)
        case .localOnly:
            guard appleIntelligenceEligibility() else {
                return .unavailable
            }
            return .appleIntelligence(.onDevice)
        case .appleModels:
            if appleIntelligenceEligibility() { return .appleModels }
            if #available(iOS 27.0, macOS 27.0, *), PrivateCloudComputeLanguageModel().isAvailable {
                return .appleModels
            }
            return .unavailable
        case .mock:
            return .unavailable
        }
    }

    static func checkAppleIntelligenceEligibility() -> Bool {
        guard #available(iOS 26.0, macOS 26.0, *) else { return false }
        return AppleIntelligenceProvider.isEligible(
            availability: SystemLanguageModel.default.availability
        )
    }

    private func structuredProposal(from response: String, originalPrompt: String) throws -> AIProviderResponse {
        let decoded = try JSONDecoder().decode(
            StructuredTaskPayload.self,
            from: Data(jsonObject(from: response).utf8)
        )
        return StructuredTaskProposalBuilder.proposal(
            from: decoded,
            originalPrompt: originalPrompt
        )
    }

    private func jsonObject(from response: String) -> String {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed
            .replacingOccurrences(of: "```json", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

private nonisolated struct UnavailableAppleIntelligenceProvider: AIProviding {
    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        throw AITierRouter.RouterError.unavailable
    }
}
