import SwiftUI

#if os(macOS)
struct MenuBarExtraContentView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @State private var quickAddTitle = ""

    private var todayTasks: [TaskItem] {
        let today = Self.isoFormatter.string(from: Date())
        return workspaceStore.projectTaskGroups
            .flatMap { $0.tasks }
            .filter { $0.scheduledDate == today && !$0.isCompletedCheckbox }
            .sorted { ($0.priority ?? .p4) < ($1.priority ?? .p4) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Today's Tasks")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.top, 8)

            if todayTasks.isEmpty {
                Text("No tasks scheduled for today.")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
            } else {
                ForEach(todayTasks.prefix(5)) { task in
                    HStack(spacing: 6) {
                        Image(systemName: "circle")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text(task.displayDescription)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        if let priority = task.priority {
                            Text(priority.rawValue)
                                .font(.caption2.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 12)
                }

                if todayTasks.count > 5 {
                    Text("+\(todayTasks.count - 5) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
            }

            Divider()

            HStack(spacing: 6) {
                TextField("Quick add task", text: $quickAddTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addTask)
                Button(action: addTask) {
                    Image(systemName: "plus.circle.fill")
                }
                .disabled(quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Add task")
            }
            .padding(.horizontal, 12)

            Button("Open Next") {
                NSApplication.shared.activate(ignoringOtherApps: true)
                if let window = NSApplication.shared.windows.first {
                    window.makeKeyAndOrderFront(nil)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .frame(width: 260)
    }

    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func addTask() {
        let title = quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task {
            var intent = AddTaskIntent()
            intent.taskTitle = title
            _ = try? await intent.perform()
        }
        quickAddTitle = ""
    }
}
#endif
