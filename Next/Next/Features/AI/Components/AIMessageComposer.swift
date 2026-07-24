import SwiftUI

struct AIMessageComposer: View {
    let isResponding: Bool
    let isAvailable: Bool
    let placeholder: String
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let sendMessage: (String) -> Void

    @State private var localDraft = ""

    private var isSendDisabled: Bool {
        localDraft.normalizedWhitespace().isEmpty || isResponding || !isAvailable
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            TextField(isAvailable ? placeholder : "Choose an AI source in Settings", text: $localDraft, axis: .vertical)
                .font(.editorialSans(15))
                .foregroundStyle(Color.inkPrimary)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .frame(minHeight: 28, alignment: .leading)
                .focused(composerFocus)
                .onSubmit(sendCurrentDraft)
                .disabled(!isAvailable)

            Button(action: sendCurrentDraft) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isSendDisabled ? Color.inkMuted : Color.accentPill)
            }
            .buttonStyle(.plain)
            .disabled(isSendDisabled)
            .accessibilityLabel("Send message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 0.5)
        }
        .onChange(of: draftResetSeed) { _, _ in
            localDraft = ""
        }
    }

    private func sendCurrentDraft() {
        let trimmedDraft = localDraft.normalizedWhitespace()
        guard isAvailable, !trimmedDraft.isEmpty else { return }

        sendMessage(trimmedDraft)
        localDraft = ""
    }
}
