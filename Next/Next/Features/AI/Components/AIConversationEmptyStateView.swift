import SwiftUI

struct AIConversationEmptyStateView: View {
    let isResponding: Bool
    let isAvailable: Bool
    let composerFocus: FocusState<Bool>.Binding
    let draftResetSeed: UUID
    var sourceLabel: String = "AI source"
    var attachText: () -> Void = {}
    var selectSource: (AIPrivacyMode) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var stopResponding: () -> Void = {}
    let sendMessage: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            emptyStateContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

            composerSection
                #if !os(macOS)
                .padding(.bottom, composerFocus.wrappedValue ? 0 : 70)
                #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateContent: some View {
        WorkspaceScreenShell(
            spacing: 0,
            horizontalPadding: 16,
            topPadding: 0,
            bottomPadding: 0
        ) {
            VStack(spacing: 12) {
                Spacer(minLength: 0)

                Image(systemName: "sparkles")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.accentProposed)

                Text("How can I help today?")
                    .font(.literarySerif(22, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                if !isAvailable {
                    Button(action: openSettings) {
                        Label("Set up AI source", systemImage: "gearshape")
                            .font(.editorialSans(12, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.surfaceEditor, in: Capsule())
                            .paperControlBorder(Capsule(), stroke: PaperTheme.emphasisLine)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.landing.configureSource")
                }

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(AIQuickPrompt.all) { prompt in
                        Button {
                            sendMessage(prompt.prompt)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: prompt.symbolName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.accentProposed)
                                    .frame(width: 20, height: 20)

                                Text(prompt.title)
                                    .font(.editorialSans(12, weight: .medium))
                                    .foregroundStyle(Color.inkPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous)
                                    .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!isAvailable)
                        .opacity(isAvailable ? 1 : 0.6)
                        .accessibilityIdentifier("ai.landing.\(prompt.id)")
                    }
                }
                .frame(maxWidth: 560)
                .padding(.top, 4)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture { composerFocus.wrappedValue = false }
            .accessibilityIdentifier("ai.emptyState")
        }
    }

    private var composerSection: some View {
        AIMessageComposer(
            isResponding: isResponding,
            isAvailable: isAvailable,
            placeholder: "Ask Next about your workspace…",
            composerFocus: composerFocus,
            draftResetSeed: draftResetSeed,
            sourceLabel: sourceLabel,
            attachText: attachText,
            selectSource: selectSource,
            openSettings: openSettings,
            stopResponding: stopResponding,
            sendMessage: sendMessage
        )
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color.surfaceOverlay)
        .layoutPriority(2)
        .accessibilityIdentifier("ai.composerSection")
    }
}
