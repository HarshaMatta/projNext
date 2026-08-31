import SwiftUI

/// A one-time welcome sheet presented to users on their first launch.
struct BetaWelcomeSheet: View {
    @AppStorage("hasSeenBetaWelcome_v1") private var hasSeenBetaWelcome = false
    @Environment(\.dismiss) private var dismiss

    private let feedbackURL = URL(string: "https://form.typeform.com/to/X2cU7AYA")!

    var body: some View {
        VStack(spacing: 28) {
            // Large Title Header
            Text("Welcome to Next")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)

            // Feature Rows ("What's New" style)
            VStack(alignment: .leading, spacing: 22) {
                featureRow(
                    icon: "sparkles",
                    title: "Try things out.",
                    subtitle: "Test capturing tasks, dragging them to the timeline, and using the AI."
                )

                featureRow(
                    icon: "ladybug",
                    title: "Found a bug?",
                    subtitle: "This is a beta, so things will break. Let me know what needs fixing."
                )
            }
            .padding(.horizontal, 8)

            Spacer(minLength: 16)

            // Action Buttons
            VStack(spacing: 12) {
                Link(destination: feedbackURL) {
                    Text("Give Feedback")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button("Continue") {
                    hasSeenBetaWelcome = true
                    dismiss()
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
        }
        .padding(32)
        .frame(width: 440, height: 420)
        .background(Color.canvas)
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, alignment: .center)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.primary)

                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

#Preview {
    BetaWelcomeSheet()
}
