import SwiftUI
import Combine

@MainActor
final class LiveFocusTimerState: ObservableObject {
    @Published var activeTask: TaskItem?
    @Published var elapsedSeconds: Int = 0
    @Published var isRunning: Bool = false
    
    private var timer: Timer?

    deinit {
        timer?.invalidate()
    }

    func start(task: TaskItem) {
        guard activeTask == nil else { return }
        activeTask = task
        elapsedSeconds = 0
        isRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.elapsedSeconds += 1
            }
        }
    }

    func pause() {
        isRunning = false
        timer?.invalidate()
    }

    func resume() {
        guard activeTask != nil else { return }
        isRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.elapsedSeconds += 1
            }
        }
    }

    func finish(store: WorkspaceStore) {
        guard let task = activeTask else { return }
        isRunning = false
        timer?.invalidate()
        
        let sessionMinutes = max(1, (elapsedSeconds + 59) / 60)
        let totalMinutes = Int(task.spent ?? 0) / 60 + sessionMinutes
        let parser = MarkdownTaskParser()
        let lineWithSpent = parser.upsertingToken(named: "spent", value: Self.durationToken(minutes: totalMinutes), in: task.rawLine)
        
        Task { @MainActor in
            do {
                let result = try await store.applyBatchAndWait([
                BatchTaskMutationRequest(
                    task: task,
                    updatedLine: lineWithSpent,
                    isCompletedCheckbox: true,
                    explicitStatus: .completed,
                    effectiveStatus: .completed,
                    scheduledDate: task.scheduledDate,
                    scheduledTimeWindow: task.scheduledTimeWindow,
                    scheduledTimeBlock: task.scheduledTimeBlock,
                    rolledCount: task.rolledCount,
                    isRolled: task.isRolled,
                    priority: task.priority,
                    estimate: task.estimate,
                    spent: TimeInterval(totalMinutes * 60)
                )
            ])
                guard result == .success else {
                    store.emitBanner("Focus session could not be saved because the task changed")
                    return
                }
                self.activeTask = nil
                self.elapsedSeconds = 0
            } catch {
                store.emitBanner("Unable to save focus session")
            }
        }
    }

    func cancel() {
        isRunning = false
        timer?.invalidate()
        activeTask = nil
        elapsedSeconds = 0
    }

    private static func durationToken(minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0, remainder > 0 { return "\(hours)h \(remainder)m" }
        if hours > 0 { return "\(hours)h" }
        return "\(remainder)m"
    }
}

struct LiveFocusTimerWidget: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var timerState: LiveFocusTimerState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Live Focus Timer", systemImage: "timer")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                
                Spacer()

                if timerState.isRunning {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                }
            }

            if let task = timerState.activeTask {
                VStack(spacing: 12) {
                    Text(task.displayDescription)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    Text(timeString(from: timerState.elapsedSeconds))
                        .font(.system(size: 34, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)

                    HStack(spacing: 16) {
                        Button(action: {
                            if timerState.isRunning {
                                timerState.pause()
                            } else {
                                timerState.resume()
                            }
                        }) {
                            Label(
                                timerState.isRunning ? "Pause" : "Resume",
                                systemImage: timerState.isRunning ? "pause.fill" : "play.fill"
                            )
                            .font(.caption)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)

                        Button(action: {
                            timerState.finish(store: store)
                        }) {
                            Label("Complete Task", systemImage: "checkmark")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.green, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button(action: {
                            timerState.cancel()
                        }) {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .background(Color.surfaceMuted, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(Color.surfaceMuted.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title2)
                        .foregroundStyle(.tertiary)

                    Text("No active focus session")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if let nextTask = store.currentTasks.first(where: { !$0.isCompleted }) {
                        Button(action: {
                            timerState.start(task: nextTask)
                        }) {
                            Label("Start Focus on Top Task", systemImage: "play.fill")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(16)
        .background(Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.line.opacity(0.6), lineWidth: 1)
        )
    }

    private func timeString(from seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
