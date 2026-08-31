import SwiftUI

struct AIMessageComposer: View {
    let isResponding: Bool
    let isAvailable: Bool
    let placeholder: String
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    var sourceLabel: String = "AI source"
    var attachText: () -> Void = {}
    var selectSource: (AIPrivacyMode) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var stopResponding: () -> Void = {}
    let sendMessage: (String) -> Void

    @State private var localDraft = ""

    private var isSendDisabled: Bool {
        localDraft.normalizedWhitespace().isEmpty || isResponding || !isAvailable
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField(isAvailable ? placeholder : "Choose an AI source to start chatting", text: $localDraft, axis: .vertical)
                .font(.editorialSans(15))
                .foregroundStyle(Color.inkPrimary)
                .textFieldStyle(.plain)
                .lineLimit(2...6)
                .frame(minHeight: 44, alignment: .topLeading)
                .focused(composerFocus)
                .onSubmit(sendCurrentDraft)
                .disabled(!isAvailable)
                .accessibilityLabel("Message AI")
                .accessibilityIdentifier("ai.composer.input")

            HStack(spacing: 8) {
                Button(action: attachText) {
                    Label("Attach", systemImage: "paperclip")
                        .font(.editorialSans(11, weight: .semibold))
                        .foregroundStyle(Color.inkSecondary)
                }
                .buttonStyle(.plain)
                .help("Attach text or Markdown")
                .accessibilityIdentifier("ai.composer.attach")

                Divider()
                    .frame(height: 16)

                Menu {
                    Button("Apple Intelligence") { selectSource(.localOnly) }
                    Button("Apple Intelligence + Private Cloud") { selectSource(.appleModels) }
                    Divider()
                    ForEach(AIProvider.allCases) { provider in
                        Button(provider.title) { selectSource(.byok(provider)) }
                    }
                    Divider()
                    Button("Configure AI sources…", action: openSettings)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                        Text(sourceLabel)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.editorialSans(11, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("AI source: \(sourceLabel)")
                .accessibilityIdentifier("ai.composer.source")

                Spacer(minLength: 8)

                if isResponding {
                    Button(action: stopResponding) {
                        Label("Stop", systemImage: "stop.fill")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                            .frame(width: 28, height: 28)
                            .background(Color.surfaceMuted, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop response")
                    .accessibilityIdentifier("ai.composer.stop")
                } else {
                    Button(action: sendCurrentDraft) {
                        Label("Send", systemImage: "arrow.up")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isSendDisabled ? Color.inkMuted : Color.white)
                            .frame(width: 30, height: 30)
                            .background(isSendDisabled ? Color.surfaceMuted : Color.accentPill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSendDisabled)
                    .accessibilityLabel("Send message")
                    .accessibilityIdentifier("ai.composer.send")
                }
            }
        }
        .padding(12)
        .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: PaperTheme.proposalCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperTheme.proposalCornerRadius, style: .continuous)
                .stroke(PaperTheme.emphasisLine, lineWidth: PaperTheme.borderWidth)
        }
        .shadow(color: PaperTheme.shadow, radius: 3, x: 0, y: 1)
        .onChange(of: draftResetSeed) { _, _ in
            localDraft = ""
        }
        .accessibilityIdentifier("ai.composer")
    }

    private func sendCurrentDraft() {
        let trimmedDraft = localDraft.normalizedWhitespace()
        guard isAvailable, !trimmedDraft.isEmpty else { return }

        sendMessage(trimmedDraft)
        localDraft = ""
    }
}
