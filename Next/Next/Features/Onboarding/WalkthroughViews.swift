import SwiftUI

struct WalkthroughWelcomeSheet: View {
    let begin: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "checklist.checked")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.selectionAccent)
                .frame(width: 58, height: 58)
                .background(Color.surfaceAccentSelected)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("Your workspace is ready")
                    .font(.literarySerif(28, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Take a one-minute tour of the loop that makes Next useful: capture, schedule, and decide what AI changes.")
                    .font(.editorialSans(15))
                    .foregroundStyle(Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                ForEach(WalkthroughController.Step.allCases, id: \.rawValue) { step in
                    Label(step.title.components(separatedBy: " ").first ?? step.title, systemImage: step.symbolName)
                        .font(.organicMono(10, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
                }
            }

            HStack(spacing: 12) {
                Button("Not now", action: skip)
                    .font(.editorialSans(14, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .buttonStyle(.plain)

                Spacer()

                Button(action: begin) {
                    Label("Take the tour", systemImage: "arrow.right")
                        .font(.editorialSans(15, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .paperSurface(fill: Color.surfaceSuccess, stroke: PaperTheme.emphasisLine)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: 460, alignment: .leading)
        .background(Color.canvas)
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
