import SwiftUI

struct AIMessageComposer: View {
    let isResponding: Bool
    let placeholder: String
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    let sendMessage: (String) -> Void

    @State private var localDraft = ""

    private var isSendDisabled: Bool {
        localDraft.normalizedWhitespace().isEmpty || isResponding
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {} label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Attach")

            TextField(placeholder, text: $localDraft, axis: .vertical)
                .font(.editorialSans(15))
                .foregroundStyle(Color.inkPrimary)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .frame(minHeight: 28, alignment: .leading)
                .focused(composerFocus)
                .onSubmit(sendCurrentDraft)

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
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()

                Button("Done") {
                    composerFocus.wrappedValue = false
                }
            }
        }
        .onChange(of: draftResetSeed) { _, _ in
            localDraft = ""
        }
    }

    private func sendCurrentDraft() {
        let trimmedDraft = localDraft.normalizedWhitespace()
        guard !trimmedDraft.isEmpty else { return }

        sendMessage(trimmedDraft)
        localDraft = ""
    }
}
