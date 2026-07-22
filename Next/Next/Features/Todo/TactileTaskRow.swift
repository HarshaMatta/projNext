import SwiftUI

/// The interactive core of a task row. Completion feedback is rendered locally before the
/// model changes, so a checked row has time to acknowledge the action before it reorders.
struct TactileTaskRow<Title: View, Trailing: View>: View {
    private struct CompletionKeyframes {
        var scale = 1.0
        var opacity = 1.0
    }

    let task: TaskItem
    let projectColor: Color
    let checkmarkInk: Color
    private let title: () -> Title
    private let trailing: () -> Trailing
    private let updateModelCompletion: () -> Void

    @State private var displayedIsCompleted: Bool
    @State private var pendingModelUpdate: Task<Void, Never>?

    private var modelIsCompleted: Bool {
        task.isCompletedCheckbox || task.effectiveStatus == .completed
    }

    /// The local completion state drives immediate checkbox and strike-through feedback.
    private var isCompleted: Bool {
        displayedIsCompleted
    }

    init(
        task: TaskItem,
        projectColor: Color,
        checkmarkInk: Color,
        @ViewBuilder title: @escaping () -> Title,
        @ViewBuilder trailing: @escaping () -> Trailing,
        updateModelCompletion: @escaping () -> Void
    ) {
        self.task = task
        self.projectColor = projectColor
        self.checkmarkInk = checkmarkInk
        self.title = title
        self.trailing = trailing
        self.updateModelCompletion = updateModelCompletion
        _displayedIsCompleted = State(initialValue: task.isCompletedCheckbox || task.effectiveStatus == .completed)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: toggleCompletion) {
                KeyframeAnimator(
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
                }
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: isCompleted)
            .accessibilityLabel(isCompleted ? "Mark task incomplete" : "Mark task complete")

            ZStack(alignment: .leading) {
                title()

                GeometryReader { proxy in
                    Path { path in
                        let y = proxy.size.height / 2
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                    .trim(from: 0.0, to: isCompleted ? 1.0 : 0.0)
                    .stroke(projectColor.opacity(0.8), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
                    // Task text strike-through: draws immediately, then the model moves the row after 300ms.
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isCompleted)
                    .allowsHitTesting(false)
                }
            }
            .layoutPriority(1)

            trailing()
        }
        .onChange(of: modelIsCompleted) { _, newValue in
            pendingModelUpdate?.cancel()
            pendingModelUpdate = nil
            displayedIsCompleted = newValue
        }
        .onDisappear {
            pendingModelUpdate?.cancel()
        }
    }

    private func toggleCompletion() {
        let desiredCompletion = !isCompleted
        pendingModelUpdate?.cancel()

        // Local state changes first so the checkbox fill and vector strike-through are never delayed by I/O.
        displayedIsCompleted = desiredCompletion

        pendingModelUpdate = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, desiredCompletion == displayedIsCompleted else { return }
            guard desiredCompletion != modelIsCompleted else { return }

            // The projection sorts completed rows after active rows; animate that final model-driven move.
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                updateModelCompletion()
            }
        }
    }
}
