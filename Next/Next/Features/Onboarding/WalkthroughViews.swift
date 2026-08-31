import SwiftUI

struct WalkthroughWelcomeSheet: View {
    let begin: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.selectionAccent)
                .frame(width: 56, height: 56)
                .background(Color.surfaceAccentSelected)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("Welcome to Next")
                    .font(.literarySerif(28, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Take an interactive desktop tour of Next's core workflow: Capture, Schedule, Automate with AI, and Review.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                phaseRow(number: "1", title: "Setup", subtitle: "Local Plain Markdown Vault & Data Sovereignty")
                phaseRow(number: "2", title: "Capture", subtitle: "Frictionless To-do, Project Accent Colors & Quick Look")
                phaseRow(number: "3", title: "Schedule", subtitle: "Tactile Time-Blocking Canvas & Backlog Ribbon")
                phaseRow(number: "4", title: "AI", subtitle: "Proposal-Based AI & Side-by-Side Inspector")
                phaseRow(number: "5", title: "Review", subtitle: "Daily Review Mode, Status Bar Extra & System Integrations")
            }

            HStack(spacing: 12) {
                Button("Not now", action: skip)
                    .font(.editorialSans(14, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .buttonStyle(.plain)

                Spacer()

                Button(action: begin) {
                    Label("Start Tour", systemImage: "arrow.right")
                        .font(.editorialSans(15, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .paperSurface(fill: Color.surfaceSuccess, stroke: PaperTheme.emphasisLine)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: 480, alignment: .leading)
        .background(Color.canvas)
    }

    private func phaseRow(number: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            Text(number)
                .font(.organicMono(11, weight: .bold))
                .foregroundStyle(Color.selectionAccent)
                .frame(width: 22, height: 22)
                .background(Color.surfaceAccentSelected)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.editorialSans(13, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                Text(subtitle)
                    .font(.editorialSans(11))
                    .foregroundStyle(Color.inkMuted)
            }
        }
    }
}

struct WalkthroughCoachmark: View {
    let step: WalkthroughController.Step
    let advance: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: step.symbolName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.selectionAccent)
                .frame(width: 34, height: 34)
                .background(Color.surfaceAccentSelected)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 7) {
                Text("\(step.rawValue + 1) of \(WalkthroughController.Step.allCases.count) · \(step.title)")
                    .font(.organicMono(11, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)

                Text(step.message)
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    Button("Skip tour", action: dismiss)
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .buttonStyle(.plain)

                    Spacer(minLength: 12)

                    Button(step.actionTitle, action: advance)
                        .font(.editorialSans(13, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 430, alignment: .leading)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.emphasisLine)
        .accessibilityElement(children: .combine)
    }
}
