import Foundation

/// Constructs providers without loading credentials and resolves requests only
/// inside the privacy boundary selected by the user.
nonisolated final class ModelProviderRegistry: @unchecked Sendable {
    typealias Factory = @Sendable () -> any NextModelProvider

    private let cloudFactories: [AIProvider: Factory]
    private let mockFactory: Factory

    init(
        cloudFactories: [AIProvider: Factory] = [
            .anthropic: { AnthropicModelProvider() },
            .openAI: { OpenAIModelProvider() },
            .gemini: { GeminiModelProvider() }
        ],
        mockFactory: @escaping Factory = { MockModelProvider() }
    ) {
        self.cloudFactories = cloudFactories
        self.mockFactory = mockFactory
    }

    func provider(for request: ModelRequest) async throws -> any NextModelProvider {
        let candidates = providers(inside: request.privacyBoundary)
        guard !candidates.isEmpty else {
            throw NextModelError.providerUnavailable(.providerNotConfigured)
        }

        var unavailableReason: ModelProviderUnavailableReason = .providerNotConfigured
        for provider in candidates {
            guard provider.capabilities.supports(request.requiredCapabilities) else { continue }
            switch await provider.availability() {
            case .available:
                return provider
            case .unavailable(let reason):
                unavailableReason = reason
            }
        }

        let supported = candidates.filter {
            $0.capabilities.supports(request.requiredCapabilities)
        }
        if supported.isEmpty, let missing = request.requiredCapabilities.first(where: { requirement in
            !candidates.contains(where: { $0.capabilities.features.contains(requirement) })
        }) {
            throw NextModelError.unsupportedCapability(missing)
        }
        throw NextModelError.providerUnavailable(unavailableReason)
    }

    func providers(inside boundary: ModelPrivacyBoundary) -> [any NextModelProvider] {
        switch boundary {
        case .localOnly:
            return onDeviceProviders()
        case .appleModels:
            return onDeviceProviders() + privateCloudProviders()
        case .byok(let provider):
            return cloudFactories[provider].map { [$0()] } ?? []
        case .mock:
            return [mockFactory()]
        }
    }

    private func onDeviceProviders() -> [any NextModelProvider] {
        guard #available(iOS 26.0, macOS 26.0, *) else { return [] }
        return [AppleOnDeviceModelProvider()]
    }

    private func privateCloudProviders() -> [any NextModelProvider] {
        guard #available(iOS 27.0, macOS 27.0, *) else { return [] }
        return [ApplePrivateCloudModelProvider()]
    }
}
