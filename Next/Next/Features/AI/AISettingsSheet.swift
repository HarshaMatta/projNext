import SwiftUI

/// User-facing configuration for on-device Keychain-backed provider credentials.
struct AISettingsSheet: View {
    /// Allows the unified Settings sheet to reuse this Keychain-backed section without nesting scroll views.
    var isEmbedded = false

    private enum ConnectionState: Equatable {
        case connected
        case keyRequired
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AIServiceFactory.selectedProviderDefaultsKey) private var selectedProviderRaw = AIProvider.anthropic.rawValue

    @State private var keyDrafts: [AIProvider: String] = [:]
    @State private var revealedProviders = Set<AIProvider>()
    @State private var connectionStates: [AIProvider: ConnectionState] = [:]
    @State private var testingProviders = Set<AIProvider>()
    @State private var failureMessage: String?
    @State private var feedbackToken = UUID()

    private var selectedProvider: Binding<AIProvider> {
        Binding(
            get: { AIProvider(rawValue: selectedProviderRaw) ?? .anthropic },
            set: { selectedProviderRaw = $0.rawValue }
        )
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
        .onAppear(perform: loadStoredKeys)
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
            activeProviderSection

            VStack(spacing: 10) {
                ForEach(AIProvider.allCases) { provider in
                    providerCard(provider)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("AI Providers")
                    .font(.literarySerif(30, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Keys are stored only in your system Keychain.")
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
            switch KeychainManager.apiKey(for: provider.keychainKey) {
            case let .success(value):
                keyDrafts[provider] = value ?? ""
                connectionStates[provider] = value?.isEmpty == false ? .connected : .keyRequired
            case .failure:
                keyDrafts[provider] = ""
                connectionStates[provider] = .keyRequired
            }
        }
    }

    @discardableResult
    private func saveKey(for provider: AIProvider) -> Bool {
        switch KeychainManager.setAPIKey(keyValue(for: provider), for: provider.keychainKey) {
        case .success:
            connectionStates[provider] = keyValue(for: provider).isEmpty ? .keyRequired : .connected
            feedbackToken = UUID()
            return true
        case let .failure(error):
            connectionStates[provider] = .keyRequired
            failureMessage = error.localizedDescription
            return false
        }
    }

    private func removeKey(for provider: AIProvider) {
        switch KeychainManager.deleteAPIKey(for: provider.keychainKey) {
        case .success:
            keyDrafts[provider] = ""
            connectionStates[provider] = .keyRequired
        case let .failure(error):
            failureMessage = error.localizedDescription
        }
    }

    private func saveAllKeys() {
        for provider in AIProvider.allCases {
            persistKey(for: provider)
        }
    }

    private func persistKey(for provider: AIProvider) {
        switch KeychainManager.setAPIKey(keyValue(for: provider), for: provider.keychainKey) {
        case .success:
            connectionStates[provider] = keyValue(for: provider).isEmpty ? .keyRequired : .connected
        case .failure:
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
                let client = try AIServiceFactory.client(for: provider)
                _ = try await client.generateResponse(prompt: "Reply with OK.")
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
