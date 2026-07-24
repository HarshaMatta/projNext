import Foundation

nonisolated enum AIServiceConfiguration: Sendable {
    case byok(provider: AIProvider, apiKey: String)
    case subscriptionProxy(sessionToken: String)
}

#if DEBUG
@available(*, deprecated, renamed: "AIProvider")
typealias ExternalProvider = AIProvider
#endif
