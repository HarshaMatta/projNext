import SwiftUI
import NextCore

#if os(macOS)
struct MenuBarExtraContentView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    var onOpenNext: (() -> Void)? = nil
    @State private var quickAddTitle = ""
    @State private var hoveredTaskID: TaskItem.ID?
    @State private var isHoveringMore = false

    private var todayTasks: [TaskItem] {
        let today = Self.isoFormatter.string(from: Date())
        return workspaceStore.projectTaskGroups
            .flatMap { $0.tasks }
            .filter { $0.scheduledDate == today }
            .sorted {
                if $0.isCompletedCheckbox != $1.isCompletedCheckbox {
                    return !$0.isCompletedCheckbox && $1.isCompletedCheckbox
                }
                return ($0.priority ?? .p4) < ($1.priority ?? .p4)
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerView

            if !workspaceStore.isInitialized {
                uninitializedView
            } else if todayTasks.isEmpty {
                emptyTasksView
            } else {
                tasksListView
            }

            if workspaceStore.isInitialized {
                Divider()
                quickAddView
            }

            openNextButton
        }
        .padding(.vertical, 10)
        .frame(width: 280)
        .background(Color.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next menu")
    }

    // MARK: - Subviews

    @ViewBuilder
    private var headerView: some View {
        HStack {
            Text("Today's Tasks")
                .font(.headline)
            Spacer()
            if workspaceStore.isInitialized && !todayTasks.isEmpty {
                let completedCount = todayTasks.filter(\.isCompletedCheckbox).count
                Text("\(completedCount)/\(todayTasks.count)")
                    .font(.caption.monospacedDigit().bold())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder
    private var uninitializedView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No workspace linked yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Click Open Next below to connect a folder.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var emptyTasksView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("No tasks scheduled for today.")
                .foregroundStyle(.secondary)
                .font(.subheadline)
            Text("Quick add a task below or open Next to plan your day.")
                .foregroundStyle(.tertiary)
                .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var tasksListView: some View {
        VStack(spacing: 2) {
            ForEach(todayTasks.prefix(5)) { task in
                taskRow(for: task)
            }

            if todayTasks.count > 5 {
                Button(action: handleOpenNext) {
                    HStack {
                        Text("+\(todayTasks.count - 5) more in Next")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(isHoveringMore ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHoveringMore = $0 }
                .help("Open all of today's tasks in Next")
            }
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func taskRow(for task: TaskItem) -> some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.15)) {
                workspaceStore.toggleTaskCompletion(taskID: task.id)
            }
        }) {
            HStack(spacing: 8) {
                Image(systemName: task.isCompletedCheckbox ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(task.isCompletedCheckbox ? Color.accentColor : Color.secondary)

                Text(task.displayDescription)
                    .font(.subheadline)
                    .strikethrough(task.isCompletedCheckbox)
                    .foregroundStyle(task.isCompletedCheckbox ? .secondary : .primary)
                    .lineLimit(1)

                Spacer()

                if let priority = task.priority {
                    Text(priority.rawValue)
                        .font(.caption2.bold())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(hoveredTaskID == task.id ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered in
            hoveredTaskID = isHovered ? task.id : nil
        }
        .help("Click to toggle completion")
        .accessibilityLabel("\(task.displayDescription), \(task.isCompletedCheckbox ? "completed" : "not completed")")
        .accessibilityHint("Toggles task completion")
    }

    @ViewBuilder
    private var quickAddView: some View {
        HStack(spacing: 6) {
            TextField("Quick add task", text: $quickAddTitle)
                .textFieldStyle(.roundedBorder)
                .onSubmit(addTask)

            Button(action: addTask) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16))
            }
            .buttonStyle(.borderless)
            .disabled(quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Add task")
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder
    private var openNextButton: some View {
        Button(action: handleOpenNext) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 12, weight: .semibold))
                Text("Open Next")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .keyboardShortcut(.return, modifiers: [.command])
        .accessibilityHint("Closes this menu and opens Today's Tasks in Next")
    }

    // MARK: - Actions

    private func handleOpenNext() {
        if let onOpenNext {
            onOpenNext()
        } else if let controller = MenuBarController.shared {
            controller.openNext()
        } else {
            NSWorkspace.shared.open(WidgetDeepLink.todoToday().url)
        }
    }

    private func addTask() {
        let title = quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let today = Self.isoFormatter.string(from: Date())
        workspaceStore.createTask(description: title, projectTitle: nil, scheduledDate: today)
        quickAddTitle = ""
    }

    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
#endif
