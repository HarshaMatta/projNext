import SwiftUI

struct ExecutionPulseWidget: View {
    let completionPercentage: Double

    private var progress: Double {
        min(max(completionPercentage, 0), 1)
    }

    private var percentageLabel: String {
        progress.formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle()
                    .stroke(Color.surfaceMuted, lineWidth: 12)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        Color.matcha,
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                Text(percentageLabel)
                    .font(.literarySerif(24, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
                    .monospacedDigit()
            }
            .frame(width: 112, height: 112)
            .animation(.easeInOut(duration: 0.25), value: progress)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Daily completion")
            .accessibilityValue(percentageLabel)

            VStack(alignment: .leading, spacing: 6) {
                Text("Execution Pulse")
                    .font(.editorialSans(16, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Today’s scheduled tasks completed")
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.softLine, shadow: true)
        .accessibilityElement(children: .combine)
    }
}
