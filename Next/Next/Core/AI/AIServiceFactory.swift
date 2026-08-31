import Foundation

nonisolated enum AISourcePreference: String, Codable, Sendable {
    case appleIntelligence
    case ownKey
}

/// The persisted routing boundary. Legacy source preferences are migrated on
/// read so saved API keys and existing settings remain intact.
nonisolated enum AIPrivacyMode: Codable, Equatable, Sendable {
    case localOnly
    case appleModels
    case byok(AIProvider)
    case mock

    var modelBoundary: ModelPrivacyBoundary {
        switch self {
        case .localOnly: .localOnly
        case .appleModels: .appleModels
        case .byok(let provider): .byok(provider)
        case .mock: .mock
        }
    }
}

nonisolated enum AIProvider: CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case anthropic
    case openAI
    case gemini
    #if DEBUG
    case testOnly(account: String)
    #endif

    var id: String { rawValue }

    static var allCases: [AIProvider] {
        [.anthropic, .openAI, .gemini]
    }

    var rawValue: String {
        switch self {
        case .anthropic: "anthropic"
        case .openAI: "openAI"
        case .gemini: "gemini"
        #if DEBUG
        case let .testOnly(account): "testOnly:\(account)"
        #endif
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "anthropic": self = .anthropic
        case "openAI": self = .openAI
        case "gemini": self = .gemini
        #if DEBUG
        case let value where value.hasPrefix("testOnly:"):
            self = .testOnly(account: String(value.dropFirst("testOnly:".count)))
        #endif
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        case .gemini: "Google Gemini"
        #if DEBUG
        case .testOnly: "Test Provider"
        #endif
        }
    }

    var symbolName: String {
        switch self {
        case .anthropic: "sparkles"
        case .openAI: "circle.hexagongrid.fill"
        case .gemini: "diamond.fill"
        #if DEBUG
        case .testOnly: "testtube.2"
        #endif
        }
    }

    var endpoint: URL {
        switch self {
        case .anthropic:
            URL(string: "https://api.anthropic.com/v1/messages")!
        case .openAI:
            URL(string: "https://api.openai.com/v1/chat/completions")!
        case .gemini:
            URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent")!
        #if DEBUG
        case .testOnly:
            URL(string: "https://example.invalid/next/test-provider")!
        #endif
        }
    }

    var keychainAccount: String {
        switch self {
        case .anthropic: "com.next.app.byok.anthropic"
        case .openAI: "com.next.app.byok.openai"
        case .gemini: "com.next.app.byok.gemini"
        #if DEBUG
        case let .testOnly(account): "com.next.app.byok.test.\(account)"
        #endif
        }
    }

    var legacyKeychainKey: KeychainManager.Key? {
        switch self {
        case .anthropic: .anthropicAPIKey
        case .openAI: .openAIAPIKey
        case .gemini: .geminiAPIKey
        #if DEBUG
        case .testOnly: nil
        #endif
        }
    }
}

/// Owns the persisted provider preference. Cloud client construction lives in HybridAIProvider.
nonisolated enum AIServiceFactory {
    static let selectedProviderDefaultsKey = "Next.ai.activeProvider"
    static let sourcePreferenceDefaultsKey = "Next.ai.sourcePreference"
    static let privacyModeDefaultsKey = "Next.ai.privacyMode"

    private struct StoredPrivacyMode: Codable {
        let kind: String
        let provider: String?
    }

    static func selectedProvider(defaults: UserDefaults = .standard) -> AIProvider {
        guard
            let rawValue = defaults.string(forKey: selectedProviderDefaultsKey),
            let provider = AIProvider(rawValue: rawValue)
        else {
            return .anthropic
        }
        return provider
    }

    static func setSelectedProvider(_ provider: AIProvider, defaults: UserDefaults = .standard) {
        defaults.set(provider.rawValue, forKey: selectedProviderDefaultsKey)
    }

    static func sourcePreference(defaults: UserDefaults = .standard) -> AISourcePreference? {
        guard let rawValue = defaults.string(forKey: sourcePreferenceDefaultsKey) else {
            return nil
        }
        return AISourcePreference(rawValue: rawValue)
    }

    static func setSourcePreference(
        _ preference: AISourcePreference?,
        defaults: UserDefaults = .standard
    ) {
        guard let preference else {
            defaults.removeObject(forKey: sourcePreferenceDefaultsKey)
            return
        }
        defaults.set(preference.rawValue, forKey: sourcePreferenceDefaultsKey)
    }

    static func privacyMode(defaults: UserDefaults = .standard) -> AIPrivacyMode? {
        if let data = defaults.data(forKey: privacyModeDefaultsKey),
           let stored = try? JSONDecoder().decode(StoredPrivacyMode.self, from: data) {
            switch stored.kind {
            case "localOnly": return .localOnly
            case "appleModels": return .appleModels
            case "mock": return .mock
            case "byok":
                guard let raw = stored.provider, let provider = AIProvider(rawValue: raw) else { return nil }
                return .byok(provider)
            default: return nil
            }
        }

        switch sourcePreference(defaults: defaults) {
        case .appleIntelligence: return .localOnly
        case .ownKey: return .byok(selectedProvider(defaults: defaults))
        case nil: return nil
        }
    }

    static func setPrivacyMode(_ mode: AIPrivacyMode?, defaults: UserDefaults = .standard) {
        guard let mode else {
            defaults.removeObject(forKey: privacyModeDefaultsKey)
            setSourcePreference(nil, defaults: defaults)
            return
        }
        let stored: StoredPrivacyMode
        switch mode {
        case .localOnly:
            stored = StoredPrivacyMode(kind: "localOnly", provider: nil)
            setSourcePreference(.appleIntelligence, defaults: defaults)
        case .appleModels:
            stored = StoredPrivacyMode(kind: "appleModels", provider: nil)
            setSourcePreference(.appleIntelligence, defaults: defaults)
        case .byok(let provider):
            stored = StoredPrivacyMode(kind: "byok", provider: provider.rawValue)
            setSelectedProvider(provider, defaults: defaults)
            setSourcePreference(.ownKey, defaults: defaults)
        case .mock:
            stored = StoredPrivacyMode(kind: "mock", provider: nil)
        }
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: privacyModeDefaultsKey)
        }
    }
}
