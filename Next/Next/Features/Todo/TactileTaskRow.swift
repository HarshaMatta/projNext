import SwiftUI

/// The interactive core of a task row. The store-owned task is the only completion state;
/// the row animates that state instead of maintaining a second, cancellable copy.
struct TactileTaskRow<Title: View, Trailing: View>: View {
    private struct CompletionKeyframes {
        var scale = 1.0
        var opacity = 1.0
    }

    let isCompleted: Bool
    let completionEnabled: Bool
    let completionIdentifier: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projectColor: Color
    let checkmarkInk: Color
    private let title: () -> Title
    private let trailing: () -> Trailing
    private let updateModelCompletion: () -> Void

    init(
        isCompleted: Bool,
        completionEnabled: Bool = true,
        completionIdentifier: String? = nil,
        projectColor: Color,
        checkmarkInk: Color,
        @ViewBuilder title: @escaping () -> Title,
        @ViewBuilder trailing: @escaping () -> Trailing,
        updateModelCompletion: @escaping () -> Void
    ) {
        self.isCompleted = isCompleted
        self.completionEnabled = completionEnabled
        self.completionIdentifier = completionIdentifier
        self.projectColor = projectColor
        self.checkmarkInk = checkmarkInk
        self.title = title
        self.trailing = trailing
        self.updateModelCompletion = updateModelCompletion
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: toggleCompletion) {
                if reduceMotion { completionGlyph }
                else { KeyframeAnimator(
                    initialValue: CompletionKeyframes(),
                    trigger: isCompleted
                ) { value in
                    ZStack {
                        if isCompleted {
                            Circle()
                                .fill(projectColor)

                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(checkmarkInk)
                        }

                        Circle()
                            .stroke(projectColor, lineWidth: 1)
                    }
                    .frame(width: 22, height: 22)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
                    .scaleEffect(value.scale)
                    .opacity(value.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        // Checkbox/reaction press: 1.0 → 0.85 in 0.08s with a snappy response.
                        SpringKeyframe(0.85, duration: 0.08, spring: .snappy)
                        // Checkbox/reaction rebound: 0.85 → 1.15 in 0.12s with a bouncy response.
                        SpringKeyframe(1.15, duration: 0.12, spring: .bouncy)
                        // Checkbox/reaction settle: 1.15 → 1.0 in 0.08s.
                        SpringKeyframe(1.0, duration: 0.08, spring: .smooth)
                    }

                    KeyframeTrack(\.opacity) {
                        // Keep the acknowledgement subtle: 1.0 → 0.9 → 1.0 over the same 0.28s timeline.
                        LinearKeyframe(0.9, duration: 0.08)
                        LinearKeyframe(1.0, duration: 0.20)
                    }
                } }
            }
            .buttonStyle(.plain)
            .minimumTouchTarget()
            .disabled(!completionEnabled)
            .accessibilityIdentifier(completionIdentifier ?? "task-completion")
            .accessibilityValue(isCompleted ? "Completed" : "Open")
            .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
            .accessibilityLabel(isCompleted ? "Mark task incomplete" : "Mark task complete")

            title()
                .strikethrough(isCompleted, color: projectColor.opacity(0.8))

            trailing()
        }
    }

    private var completionGlyph: some View {
        ZStack {
            Circle().stroke(projectColor, lineWidth: 1)
            if isCompleted {
                Circle().fill(projectColor)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(checkmarkInk)
            }
        }.frame(width: 26, height: 26)
    }

    private func toggleCompletion() {
        HapticFeedbackEngine.shared.checkboxToggle()
        updateModelCompletion()
    }
}
