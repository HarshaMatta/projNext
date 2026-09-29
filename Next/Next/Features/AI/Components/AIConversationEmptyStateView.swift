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
            emptyStateHeader

            emptyStateContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

            composerSection
                #if !os(macOS)
                .padding(.bottom, composerFocus.wrappedValue ? 0 : 70)
                #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surfaceMuted)
    }

    private var emptyStateHeader: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Circle()
                    .fill(isAvailable ? Color.green : Color.inkFaint)
                    .frame(width: 6, height: 6)

                Text(sourceLabel)
                    .font(.organicMono(11))
                    .foregroundStyle(Color.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
            )
            .accessibilityIdentifier("ai.privacyBanner")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color.surfaceMuted)
        .overlay(
            Rectangle()
                .fill(PaperTheme.softLine)
                .frame(height: PaperTheme.borderWidth),
            alignment: .bottom
        )
    }

    private var emptyStateContent: some View {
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
                        .background(Color.surfaceElevated, in: Capsule())
                        .paperControlBorder(Capsule(), stroke: PaperTheme.softLine)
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
                        .background(Color.surfaceElevated, in: RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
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
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(Color.surfaceMuted)
        .contentShape(Rectangle())
        .onTapGesture { composerFocus.wrappedValue = false }
        .accessibilityIdentifier("ai.emptyState")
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
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(Color.surfaceMuted)
        .overlay(
            Rectangle()
                .fill(PaperTheme.softLine)
                .frame(height: PaperTheme.borderWidth),
            alignment: .top
        )
        .layoutPriority(2)
        .accessibilityIdentifier("ai.composerSection")
    }
}
