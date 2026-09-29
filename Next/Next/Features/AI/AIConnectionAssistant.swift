import SwiftUI
import Combine

enum AIConnectionSource: Equatable, Sendable {
    case appleIntelligence
    case appleModels
    case provider(AIProvider)

    var title: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .appleModels: "Apple Intelligence + Private Cloud"
        case .provider(let provider): provider.title
        }
    }

    var symbolName: String {
        switch self {
        case .appleIntelligence, .appleModels:
            "apple.intelligence"
        case .provider(let provider):
            provider.symbolName
        }
    }

    var subtitle: String {
        switch self {
        case .appleIntelligence:
            "On-device Foundation Model"
        case .appleModels:
            "Private Cloud Compute"
        case .provider(let provider):
            switch provider {
            case .anthropic: CloudModelConfiguration.anthropicDefault.modelName
            case .openAI: CloudModelConfiguration.openAIDefault.modelName
            case .gemini: CloudModelConfiguration.geminiDefault.modelName
            #if DEBUG
            case .testOnly: "Mock Provider"
            #endif
            }
        }
    }
}

enum AIConnectionState: Equatable, Sendable {
    case notConfigured
    case checkingAppleIntelligence
    case enteringKey(AIProvider)
    case validating(AIProvider)
    case connected(AIConnectionSource)
    case failed(AIProvider, String)
}

@MainActor
final class AIConnectionCoordinator: ObservableObject {
    typealias Validator = @Sendable (AIProvider, String) async throws -> Void

    @Published private(set) var state: AIConnectionState = .notConfigured
    @Published private(set) var isAppleIntelligenceAvailable = false
    @Published var selectedProvider: AIProvider

    private let eligibility: () -> Bool
    private let executionMode: () -> AITierRouter.ExecutionMode
    private let validator: Validator
    private let storeKey: (String, AIProvider) throws -> Void
    private let deleteKey: (AIProvider) -> Void
    private let setPrivacyMode: (AIPrivacyMode?) -> Void

    init(
        selectedProvider: AIProvider = AIServiceFactory.selectedProvider(),
        eligibility: @escaping () -> Bool = AITierRouter.checkAppleIntelligenceEligibility,
        executionMode: @escaping () -> AITierRouter.ExecutionMode = AITierRouter.executionMode,
        validator: @escaping Validator = AIConnectionCoordinator.validate,
        storeKey: @escaping (String, AIProvider) throws -> Void = { key, provider in
            try KeychainService.store(apiKey: key, for: provider)
        },
        deleteKey: @escaping (AIProvider) -> Void = KeychainService.delete,
        setPrivacyMode: @escaping (AIPrivacyMode?) -> Void = { mode in
            AIServiceFactory.setPrivacyMode(mode)
        }
    ) {
        self.selectedProvider = selectedProvider
        self.eligibility = eligibility
        self.executionMode = executionMode
        self.validator = validator
        self.storeKey = storeKey
        self.deleteKey = deleteKey
        self.setPrivacyMode = setPrivacyMode
    }

    func prepare() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--qa-ai-unavailable") {
            isAppleIntelligenceAvailable = false
            state = .enteringKey(selectedProvider)
            return
        }
        #endif

        switch executionMode() {
        case .appleIntelligence:
            state = .connected(.appleIntelligence)
            isAppleIntelligenceAvailable = true
        case .appleModels:
            state = .connected(.appleModels)
            isAppleIntelligenceAvailable = true
        case .cloud(let provider):
            selectedProvider = provider
            state = .connected(.provider(provider))
            isAppleIntelligenceAvailable = eligibility()
        case .unavailable:
            state = .checkingAppleIntelligence
            isAppleIntelligenceAvailable = eligibility()
            state = isAppleIntelligenceAvailable ? .notConfigured : .enteringKey(selectedProvider)
        }
    }

    func useAppleIntelligence() {
        guard eligibility() else {
            isAppleIntelligenceAvailable = false
            state = .enteringKey(selectedProvider)
            return
        }
        isAppleIntelligenceAvailable = true
        setPrivacyMode(.localOnly)
        state = .connected(.appleIntelligence)
    }

    func selectProvider(_ provider: AIProvider) {
        selectedProvider = provider
        state = .enteringKey(provider)
    }

    func connect(apiKey: String) async {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            state = .failed(selectedProvider, "Enter an API key to continue.")
            return
        }

        let provider = selectedProvider
        state = .validating(provider)
        do {
            try await validator(provider, trimmedKey)
            try storeKey(trimmedKey, provider)
            setPrivacyMode(.byok(provider))
            state = .connected(.provider(provider))
        } catch {
            state = .failed(provider, error.localizedDescription)
        }
    }

    func changeSource() {
        isAppleIntelligenceAvailable = eligibility()
        state = isAppleIntelligenceAvailable ? .notConfigured : .enteringKey(selectedProvider)
    }

    func disconnect() {
        if case .connected(.provider(let provider)) = state {
            deleteKey(provider)
        }
        setPrivacyMode(nil)
        state = isAppleIntelligenceAvailable ? .notConfigured : .enteringKey(selectedProvider)
    }

    nonisolated private static func validate(provider: AIProvider, apiKey: String) async throws {
        let modelProvider: any NextModelProvider = switch provider {
        case .anthropic: AnthropicModelProvider(apiKeyLoader: { apiKey })
        case .openAI: OpenAIModelProvider(apiKeyLoader: { apiKey })
        case .gemini: GeminiModelProvider(apiKeyLoader: { apiKey })
        #if DEBUG
        case .testOnly: MockModelProvider()
        #endif
        }
        let request = ModelRequest(
            deduplicationHash: "next-ai-connection-test",
            context: [ModelContextBlock(role: .user, text: "Reply with OK.")],
            maximumOutputTokens: 16,
            privacyBoundary: .byok(provider)
        )
        _ = try await modelProvider.respond(to: request)
    }
}

struct AIConnectionAssistantView: View {
    @ObservedObject var coordinator: AIConnectionCoordinator
    @State private var apiKey = ""

    private var isValidating: Bool {
        if case .validating = coordinator.state { return true }
        return false
    }

    var body: some View {
        Group {
            switch coordinator.state {
            case .checkingAppleIntelligence:
                ProgressView("Checking available AI sources…")
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(20)
                    .paperCardStyle()
            case .connected(let source):
                connectedView(source)
            default:
                setupView
                    .padding(20)
                    .paperCardStyle()
            }
        }
        .frame(maxWidth: 620)
        .task {
            if coordinator.state == .notConfigured {
                coordinator.prepare()
            }
        }
    }

    private var setupView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect AI")
                    .font(.literarySerif(25, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                Text("AI is optional. Use Apple Intelligence when available, or connect directly to a provider with your own key.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
            }

            if coordinator.isAppleIntelligenceAvailable {
                Button {
                    coordinator.useAppleIntelligence()
                } label: {
                    Label("Use Apple Intelligence", systemImage: "apple.intelligence")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("ai.setup.useAppleIntelligence")

                HStack {
                    Rectangle().fill(PaperTheme.softLine).frame(height: 1)
                    Text("or use your API key")
                        .font(.editorialSans(11, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                    Rectangle().fill(PaperTheme.softLine).frame(height: 1)
                }
            } else {
                Label("Apple Intelligence isn’t available on this device. You can still connect a provider below.", systemImage: "info.circle")
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
            }

            Picker("Provider", selection: Binding(
                get: { coordinator.selectedProvider },
                set: { provider in
                    apiKey = ""
                    coordinator.selectProvider(provider)
                }
            )) {
                ForEach(AIProvider.allCases) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("ai.setup.provider")

            SecureField("Paste \(coordinator.selectedProvider.title) API key", text: $apiKey)
                .textFieldStyle(.roundedBorder)
                .font(.organicMono(13))
                .disabled(isValidating)
                .accessibilityIdentifier("ai.setup.apiKey")

            if case .failed(_, let message) = coordinator.state {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.red)
                    .accessibilityIdentifier("ai.setup.error")
            }

            Button {
                Task { await coordinator.connect(apiKey: apiKey) }
            } label: {
                HStack {
                    if isValidating { ProgressView().controlSize(.small) }
                    Text(isValidating ? "Validating…" : "Connect \(coordinator.selectedProvider.title)")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isValidating)
            .accessibilityIdentifier("ai.setup.connect")

            Text("Keys are validated directly with the selected provider and stored in your system Keychain only after validation succeeds.")
                .font(.editorialSans(11))
                .foregroundStyle(Color.inkMuted)
        }
    }

    private func connectedView(_ source: AIConnectionSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.inkPrimary.opacity(0.06))
                        .frame(width: 32, height: 32)
                    Image(systemName: source.symbolName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.inkPrimary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(source.title)
                        .font(.editorialSans(15, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                    Text(source.subtitle)
                        .font(.organicMono(12))
                        .foregroundStyle(Color.inkSecondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                        Text("Connected")
                            .font(.editorialSans(12, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                    }

                    Menu {
                        Button {
                            apiKey = ""
                            coordinator.changeSource()
                        } label: {
                            Label("Change Provider…", systemImage: "arrow.triangle.2.circlepath")
                        }

                        Divider()

                        Button(role: .destructive) {
                            apiKey = ""
                            coordinator.disconnect()
                        } label: {
                            Label("Disconnect", systemImage: "xmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 17))
                            .foregroundStyle(Color.inkSecondary)
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #endif
                    .frame(width: 24, height: 24)
                    .accessibilityLabel("Provider options")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)

            Text("Next requests your review before any proposed changes are written to workspace tasks.")
                .font(.editorialSans(11))
                .foregroundStyle(Color.inkMuted)
                .padding(.horizontal, 4)
        }
        .accessibilityIdentifier("ai.setup.connected")
    }
}
