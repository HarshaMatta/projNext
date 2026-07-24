import Foundation
import FoundationModels

nonisolated enum AppleComputeTier: Equatable, Sendable {
    case onDevice
}

/// Chooses the configured AI source and rejects requests when that source is unavailable.
nonisolated struct AITierRouter: AIProviding {
    enum ExecutionMode: Equatable, Sendable {
        case appleIntelligence(AppleComputeTier)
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

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    init(
        executionModeResolver: @escaping () -> ExecutionMode = AITierRouter.executionMode,
        cloudProviderFactory: @escaping (AIProvider) -> any AIProviding = {
            HybridAIProvider(provider: $0)
        },
        appleProviderFactory: @escaping () -> any AIProviding = {
            AppleIntelligenceProvider()
        }
    ) {
        self.executionModeResolver = executionModeResolver
        self.cloudProviderFactory = cloudProviderFactory
        self.appleProviderFactory = appleProviderFactory
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        switch executionModeResolver() {
        case let .cloud(provider):
            return try await generateCloudResponse(
                provider: provider,
                messages: messages,
                context: context
            )
        case .appleIntelligence(.onDevice):
            return try await appleProviderFactory().generateResponse(
                for: messages,
                context: context
            )
        case .unavailable:
            throw RouterError.unavailable
        }
    }

    private func generateCloudResponse(
        provider: AIProvider,
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        let userPrompt = messages.last(where: { $0.sender == .user })?.text
            ?? messages.last?.text
            ?? ""
        let response = try await cloudProviderFactory(provider).generateResponse(
            for: [
                ChatMessage(
                    sender: .user,
                    text: cloudPrompt(for: userPrompt, context: context)
                )
            ],
            context: context
        )
        switch response {
        case let .commentary(text):
            return try structuredProposal(from: text, originalPrompt: userPrompt)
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
        guard let preference = AIServiceFactory.sourcePreference(defaults: defaults) else {
            return .unavailable
        }

        switch preference {
        case .ownKey:
            let provider = AIServiceFactory.selectedProvider(defaults: defaults)
            guard
                let apiKey = apiKeyLoader(provider),
                !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return .unavailable
            }
            return .cloud(provider)
        case .appleIntelligence:
            guard appleIntelligenceEligibility() else {
                return .unavailable
            }
            return .appleIntelligence(.onDevice)
        }
    }

    static func checkAppleIntelligenceEligibility() -> Bool {
        AppleIntelligenceProvider.isEligible(
            availability: SystemLanguageModel.default.availability
        )
    }

    private func cloudPrompt(
        for userPrompt: String,
        context: MarkdownTaskParser.CompactedContext
    ) -> String {
        return """
        You are a task scheduling parser. Today is \(Self.dateFormatter.string(from: .now)).
        Return ONLY one JSON object with exactly these fields:
        {"title":"short clean action name","date":"YYYY-MM-DD or null","time":"HH:mm-HH:mm or null","project":"project name or General","status":"scheduled or active"}

        Rules:
        - title must be a short clean action name, never a copy of the user's sentence.
        - resolve relative dates against today's date.
        - use 24-hour time only when the user specifies a time.
        - status is "scheduled" only when both date and time are present; otherwise "active".
        - project defaults to "General".

        Workspace context:
        \(context.flaggedLines.joined(separator: "\n"))

        User request:
        \(userPrompt)
        """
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
