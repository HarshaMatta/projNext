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
        VStack(spacing: 12) {
            TextField(placeholder, text: $localDraft, axis: .vertical)
                .font(.editorialSans(15))
                .foregroundStyle(Color.inkPrimary)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .frame(minHeight: 44, alignment: .topLeading)
                .focused(composerFocus)
                .onSubmit(sendCurrentDraft)

            HStack(spacing: 12) {
                PaperIconButton(
                    systemName: "plus",
                    fill: Color.surfaceEditor,
                    symbolColor: Color.inkMuted,
                    accessibilityLabel: "Attach"
                ) {}

                Spacer()

                Button(action: sendCurrentDraft) {
                    ZStack {
                        Circle()
                            .fill(isSendDisabled ? Color.surfaceEditor : Color.matcha)
                            .frame(width: AIWorkspaceLayout.headerButtonSize, height: AIWorkspaceLayout.headerButtonSize)

                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isSendDisabled ? Color.disabledForeground : Color.surface)
                    }
                    .overlay(
                        Circle()
                            .stroke(PaperTheme.softLine, lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSendDisabled)
            }
        }
        .padding(14)
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(PaperTheme.emphasisLine, lineWidth: 0.5)
        )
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
