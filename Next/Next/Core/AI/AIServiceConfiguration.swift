import Foundation

nonisolated enum AIServiceConfiguration: Sendable {
    case byok(provider: ExternalProvider, apiKey: String)
    case subscriptionProxy(sessionToken: String)
}

nonisolated enum ExternalProvider: Hashable, Sendable {
    case anthropic
    case openAI
    #if DEBUG
    case testOnly(account: String)
    #endif

    var endpoint: URL {
        switch self {
        case .anthropic:
            return URL(string: "https://api.anthropic.com/v1/messages")!
        case .openAI:
            return URL(string: "https://api.openai.com/v1/chat/completions")!
        #if DEBUG
        case .testOnly:
            return URL(string: "https://example.invalid/next/test-provider")!
        #endif
        }
    }

    var keychainAccount: String {
        switch self {
        case .anthropic:
            return "com.next.app.byok.anthropic"
        case .openAI:
            return "com.next.app.byok.openai"
        #if DEBUG
        case let .testOnly(account):
            return "com.next.app.byok.test.\(account)"
        #endif
        }
    }
}
