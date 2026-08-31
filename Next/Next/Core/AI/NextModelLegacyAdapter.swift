import Foundation

/// Temporary compatibility seam while AIWorkspaceStore migrates to ModelRequest directly.
nonisolated struct NextModelLegacyAdapter: AIProviding {
    private let provider: any NextModelProvider
    private let privacyBoundary: ModelPrivacyBoundary

    init(provider: any NextModelProvider, privacyBoundary: ModelPrivacyBoundary) {
        self.provider = provider
        self.privacyBoundary = privacyBoundary
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        let request = ModelRequestFactory.makeRequest(
            messages: messages,
            context: context,
            kind: kind,
            privacyBoundary: privacyBoundary
        )
        guard provider.capabilities.supports(request.requiredCapabilities) else {
            let missing = request.requiredCapabilities.subtracting(provider.capabilities.features)
            throw NextModelError.unsupportedCapability(missing.first ?? .structuredOutput)
        }
        guard case .available = await provider.availability() else {
            throw NextModelError.providerUnavailable(.providerNotConfigured)
        }

        let response = try await provider.respond(to: request)
        return try Self.legacyResponse(
            from: response,
            kind: kind,
            messages: messages,
            requestHash: request.deduplicationHash
        )
    }

    static func legacyResponse(
        from response: ModelResponse,
        kind: AIRequestKind,
        messages: [ChatMessage],
        requestHash: String? = nil
    ) throws -> AIProviderResponse {
        switch kind {
        case .conversation:
            guard let text = response.text?.normalizedWhitespace(), !text.isEmpty else {
                throw NextModelError.schemaValidationFailed(
                    diagnostics: "Expected a non-empty text response.",
                    responseHash: nil
                )
            }
            return .commentary(text)
        case .taskExtraction:
            let candidates = response.toolCalls
                .filter { $0.name == "propose_tasks" || $0.name == "task_proposals" }
                .map(\.arguments) + [response.structuredOutput].compactMap { $0 }
            for structured in candidates {
                guard let payload = try? structured.decoded(as: StructuredTaskPayload.self),
                      !payload.tasks.isEmpty else { continue }
                let originalPrompt = messages.last(where: { $0.sender == .user })?.text ?? ""
                guard case .proposal(let proposal) = StructuredTaskProposalBuilder.proposal(
                    from: payload,
                    originalPrompt: originalPrompt
                ) else {
                    throw NextModelError.schemaValidationFailed(
                        diagnostics: "Expected the proposal builder to return a proposal.",
                        responseHash: nil
                    )
                }
                return .proposal(AITaskProposal(
                    id: proposal.id,
                    items: proposal.items,
                    disposition: proposal.disposition,
                    scopeMetadata: proposal.scopeMetadata,
                    rationale: proposal.rationale,
                    provenance: AIProposalProvenance(
                        providerID: response.provider.id.rawValue,
                        modelName: response.provider.modelName,
                        requestHash: requestHash ?? ""
                    ),
                    validationIssues: proposal.validationIssues,
                    createdAt: proposal.createdAt,
                    updatedAt: proposal.updatedAt
                ))
            }
            if let text = response.text?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return .commentaryFallback(text: text, originalIntent: kind)
            }
            throw NextModelError.schemaValidationFailed(
                diagnostics: "Expected task proposal structured output.",
                responseHash: nil
            )
        }
    }
}
