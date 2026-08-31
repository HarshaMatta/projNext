import SwiftUI

/// User-facing selection between Apple Intelligence and Keychain-backed provider credentials.
struct AISettingsSheet: View {
    /// Allows the unified Settings sheet to reuse this Keychain-backed section without nesting scroll views.
    var isEmbedded = false

    private enum ConnectionState: Equatable {
        case connected
        case keyRequired
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AIServiceFactory.selectedProviderDefaultsKey) private var selectedProviderRaw = AIProvider.anthropic.rawValue
    @AppStorage(AIServiceFactory.sourcePreferenceDefaultsKey) private var sourcePreferenceRaw =
        AISourcePreference.appleIntelligence.rawValue

    @State private var keyDrafts: [AIProvider: String] = [:]
    @State private var revealedProviders = Set<AIProvider>()
    @State private var connectionStates: [AIProvider: ConnectionState] = [:]
    @State private var testingProviders = Set<AIProvider>()
    @State private var failureMessage: String?
    @State private var feedbackToken = UUID()
    @State private var privacyMode: AIPrivacyMode = .localOnly

    private var selectedProvider: Binding<AIProvider> {
        Binding(
            get: { AIProvider(rawValue: selectedProviderRaw) ?? .anthropic },
            set: {
                selectedProviderRaw = $0.rawValue
                if case .byok = privacyMode {
                    selectPrivacyMode(.byok($0))
                }
            }
        )
    }

    private var sourcePreference: AISourcePreference {
        AISourcePreference(rawValue: sourcePreferenceRaw) ?? .appleIntelligence
    }

    var body: some View {
        Group {
            if isEmbedded {
                providerSettingsContent
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        providerSettingsContent
                    }
                    .padding(20)
                }
            }
        }
        .background(Color.canvas)
        .onAppear(perform: prepareSettings)
        .onDisappear(perform: saveAllKeys)
        .alert("Couldn’t validate key", isPresented: Binding(
            get: { failureMessage != nil },
            set: { if !$0 { failureMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                failureMessage = nil
            }
        } message: {
            Text(failureMessage ?? "Please verify the key and try again.")
        }
        .sensoryFeedback(.success, trigger: feedbackToken)
    }

    private var providerSettingsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            sourcePreferenceSection

            if case .byok = privacyMode {
                activeProviderSection

                VStack(spacing: 10) {
                    ForEach(AIProvider.allCases) { provider in
                        providerCard(provider)
                    }
                }
            } else {
                appleIntelligenceSection
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("AI Source")
                    .font(.literarySerif(30, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("AI may make mistakes. Review every proposal before applying it. Choose Apple Intelligence or securely connect your own provider key.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
            }

            Spacer(minLength: 12)

            PaperIconButton(
                systemName: "xmark",
                fill: .surfaceEditor,
                symbolColor: .inkMuted,
                accessibilityLabel: "Close AI provider settings"
            ) {
                dismiss()
            }
        }
    }

    private var sourcePreferenceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How should Next run AI?")
                .font(.editorialSans(14, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            privacyModeOption(
                .localOnly,
                title: "Local Only",
                description: "Never send vault context off this device.",
                symbolName: "apple.intelligence"
            )
            privacyModeOption(
                .appleModels,
                title: "Apple Models",
                description: "Allow on-device Apple Intelligence and Private Cloud Compute.",
                symbolName: "cloud.fill"
            )
            privacyModeOption(
                .byok(selectedProvider.wrappedValue),
                title: "My API Key",
                description: "Send requests directly to Anthropic, OpenAI, or Google Gemini.",
                symbolName: "key.fill"
            )
        }
    }

    private func privacyModeOption(
        _ mode: AIPrivacyMode,
        title: String,
        description: String,
        symbolName: String
    ) -> some View {
        let isSelected: Bool
        switch (privacyMode, mode) {
        case (.localOnly, .localOnly), (.appleModels, .appleModels), (.byok, .byok): isSelected = true
        default: isSelected = false
        }
        return Button {
            selectPrivacyMode(mode)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.selectionAccent)
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.editorialSans(16, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)

                    Text(description)
                        .font(.editorialSans(13))
                        .foregroundStyle(Color.inkSecondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.selectionAccent : Color.inkFaint)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperSurface(
                fill: isSelected ? Color.surfaceAccentSelected : Color.surfaceMuted,
                stroke: isSelected ? Color.selectionAccent : PaperTheme.emphasisLine,
                shadow: false
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var appleIntelligenceSection: some View {
        let isEligible = AITierRouter.checkAppleIntelligenceEligibility()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "apple.intelligence")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.selectionAccent)
                    .frame(width: 28, height: 28)
                    .background(Color.surfaceAccentSelected, in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple Intelligence")
                        .font(.editorialSans(16, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)

                    Text(isEligible ? "Ready for on-device requests." : "Not available on this device yet.")
                        .font(.editorialSans(13))
                        .foregroundStyle(Color.inkSecondary)
                }

                Spacer(minLength: 0)

                Text(isEligible ? "Available" : "Unavailable")
                    .font(.organicMono(10, weight: .bold))
                    .foregroundStyle(isEligible ? Color.inkPrimary : Color.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        isEligible ? Color.surfaceSuccess : Color.surfaceMuted,
                        in: Capsule(style: .continuous)
                    )
            }
        }
        .padding(14)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.emphasisLine, shadow: false)
    }

    private var activeProviderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Active provider")
                .font(.editorialSans(14, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            Picker("Active provider", selection: selectedProvider) {
                ForEach(AIProvider.allCases) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .pickerStyle(.menu)
            .tint(Color.selectionAccent)
            .accessibilityHint("Selects the provider used by the active AI service client.")
        }
        .padding(14)
        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
    }

    private func providerCard(_ provider: AIProvider) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.selectionAccent)
                    .frame(width: 28, height: 28)
                    .background(Color.surfaceAccentSelected, in: Circle())

                Text(provider.title)
                    .font(.editorialSans(16, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Spacer(minLength: 0)
                statusPill(for: provider)
            }

            HStack(spacing: 8) {
                keyField(for: provider)

                Button {
                    toggleVisibility(for: provider)
                } label: {
                    Image(systemName: revealedProviders.contains(provider) ? "eye.slash" : "eye")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.inkMuted)
                        .frame(width: 36, height: 36)
                        .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealedProviders.contains(provider) ? "Hide \(provider.title) API key" : "Show \(provider.title) API key")
            }

            HStack(spacing: 10) {
                Button("Save Key") {
                    saveKey(for: provider)
                }
                .buttonStyle(.bordered)
                .tint(Color.selectionAccent)

                Button {
                    testConnection(for: provider)
                } label: {
                    if testingProviders.contains(provider) {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Test Connection")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(testingProviders.contains(provider))

                Spacer(minLength: 0)

                if !keyValue(for: provider).isEmpty {
                    Button("Remove", role: .destructive) {
                        removeKey(for: provider)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .font(.editorialSans(13, weight: .semibold))
        }
        .padding(14)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.emphasisLine, shadow: false)
    }

    @ViewBuilder
    private func keyField(for provider: AIProvider) -> some View {
        let keyBinding = Binding(
            get: { keyValue(for: provider) },
            set: { newValue in
                keyDrafts[provider] = newValue
                persistKey(for: provider)
            }
        )

        if revealedProviders.contains(provider) {
            TextField("API key", text: keyBinding)
                .textFieldStyle(.plain)
                .font(.organicMono(13))
                .foregroundStyle(Color.inkPrimary)
                .autocorrectionDisabled()
                .modifier(AIKeyFieldStyle())
        } else {
            SecureField("API key", text: keyBinding)
                .textFieldStyle(.plain)
                .font(.organicMono(13))
                .foregroundStyle(Color.inkPrimary)
                .autocorrectionDisabled()
                .modifier(AIKeyFieldStyle())
        }
    }

    private func statusPill(for provider: AIProvider) -> some View {
        let isConnected = connectionStates[provider] == .connected
        return Text(isConnected ? "Connected" : "Key Required")
            .font(.organicMono(10, weight: .bold))
            .foregroundStyle(isConnected ? Color.inkPrimary : Color.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isConnected ? Color.surfaceSuccess : Color.surfaceMuted, in: Capsule(style: .continuous))
    }

    private func keyValue(for provider: AIProvider) -> String {
        keyDrafts[provider] ?? ""
    }

    private func toggleVisibility(for provider: AIProvider) {
        if revealedProviders.contains(provider) {
            revealedProviders.remove(provider)
        } else {
            revealedProviders.insert(provider)
        }
    }

    private func loadStoredKeys() {
        for provider in AIProvider.allCases {
            do {
                let value = try KeychainService.retrieve(for: provider)
                keyDrafts[provider] = value
                connectionStates[provider] = value.isEmpty ? .keyRequired : .connected
            } catch {
                keyDrafts[provider] = ""
                connectionStates[provider] = .keyRequired
            }
        }
    }

    private func prepareSettings() {
        privacyMode = AIServiceFactory.privacyMode() ?? .localOnly
        selectPrivacyMode(privacyMode)
        loadStoredKeys()
    }

    private func selectPrivacyMode(_ mode: AIPrivacyMode) {
        privacyMode = mode
        AIServiceFactory.setPrivacyMode(mode)
        sourcePreferenceRaw = switch mode {
        case .byok: AISourcePreference.ownKey.rawValue
        case .localOnly, .appleModels, .mock: AISourcePreference.appleIntelligence.rawValue
        }
    }

    @discardableResult
    private func saveKey(for provider: AIProvider) -> Bool {
        do {
            let value = keyValue(for: provider)
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KeychainService.delete(for: provider)
            } else {
                try KeychainService.store(apiKey: value, for: provider)
            }
            connectionStates[provider] = keyValue(for: provider).isEmpty ? .keyRequired : .connected
            feedbackToken = UUID()
            return true
        } catch {
            connectionStates[provider] = .keyRequired
            failureMessage = error.localizedDescription
            return false
        }
    }

    private func removeKey(for provider: AIProvider) {
        KeychainService.delete(for: provider)
        keyDrafts[provider] = ""
        connectionStates[provider] = .keyRequired
    }

    private func saveAllKeys() {
        for provider in AIProvider.allCases {
            persistKey(for: provider)
        }
    }

    private func persistKey(for provider: AIProvider) {
        do {
            let value = keyValue(for: provider)
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KeychainService.delete(for: provider)
            } else {
                try KeychainService.store(apiKey: value, for: provider)
            }
            connectionStates[provider] = keyValue(for: provider).isEmpty ? .keyRequired : .connected
        } catch {
            connectionStates[provider] = .keyRequired
        }
    }

    private func testConnection(for provider: AIProvider) {
        guard saveKey(for: provider) else { return }
        guard !keyValue(for: provider).isEmpty else {
            connectionStates[provider] = .keyRequired
            return
        }

        testingProviders.insert(provider)
        Task {
            defer { testingProviders.remove(provider) }

            do {
                let client: any NextModelProvider = switch provider {
                case .anthropic: AnthropicModelProvider()
                case .openAI: OpenAIModelProvider()
                case .gemini: GeminiModelProvider()
                #if DEBUG
                case .testOnly: MockModelProvider()
                #endif
                }
                let request = ModelRequest(
                    deduplicationHash: "connection-test",
                    context: [ModelContextBlock(role: .user, text: "Reply with OK.")],
                    maximumOutputTokens: 16,
                    privacyBoundary: .byok(provider)
                )
                _ = try await client.respond(to: request)
                connectionStates[provider] = .connected
                feedbackToken = UUID()
            } catch {
                connectionStates[provider] = .keyRequired
                failureMessage = error.localizedDescription
            }
        }
    }
}

private struct AIKeyFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
            }
    }
}
