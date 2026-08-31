import Foundation

/// Compatibility-facing orchestration seam used while AIWorkspaceStore still
/// consumes AIProviderResponse. Provider selection itself is entirely based on
/// the normalized request and the selected privacy boundary.
nonisolated struct ModelProviderRouter: AIProviding {
    private let registry: ModelProviderRegistry
    private let boundaryResolver: () -> ModelPrivacyBoundary?

    init(
        registry: ModelProviderRegistry = ModelProviderRegistry(),
        boundaryResolver: @escaping () -> ModelPrivacyBoundary? = {
            AIServiceFactory.privacyMode()?.modelBoundary
        }
    ) {
        self.registry = registry
        self.boundaryResolver = boundaryResolver
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        guard let boundary = boundaryResolver() else {
            throw NextModelError.providerUnavailable(.providerNotConfigured)
        }
        let request = ModelRequestFactory.makeRequest(
            messages: messages,
            context: context,
            kind: kind,
            privacyBoundary: boundary
        )
        do {
            let provider = try await registry.provider(for: request)
            _ = try TokenBudgetTracker.shared.preflight(request, capabilities: provider.capabilities)
            let response = try await provider.respond(to: request)
            TokenBudgetTracker.shared.reconcile(actual: response.usage)
            let legacyResponse = try NextModelLegacyAdapter.legacyResponse(
                from: response,
                kind: kind,
                messages: messages,
                requestHash: request.deduplicationHash
            )
            let isStructuredFallback: Bool
            if case .commentaryFallback = legacyResponse {
                isStructuredFallback = true
            } else {
                isStructuredFallback = false
            }
            await AIAuditLedger.shared.append(AIAuditRecord(
                timestamp: .now,
                event: .response,
                requestID: request.id,
                requestHash: request.deduplicationHash,
                responseHash: isStructuredFallback ? nil : AIAuditLedger.hash(text: response.text),
                providerID: response.provider.id.rawValue,
                modelName: response.provider.modelName,
                validationState: nil,
                usage: response.usage,
                errorCategory: isStructuredFallback ? "structured_fallback" : nil
            ))
            return legacyResponse
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            await AIAuditLedger.shared.append(AIAuditRecord(
                timestamp: .now,
                event: .failure,
                requestID: request.id,
                requestHash: request.deduplicationHash,
                responseHash: nil,
                providerID: nil,
                modelName: nil,
                validationState: nil,
                usage: nil,
                errorCategory: AIAuditLedger.category(for: error)
            ))
            throw error
        }
    }
}
