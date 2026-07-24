#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

struct MacTodoView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    let startChat: (String) -> Void
    let walkthroughController: WalkthroughController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var denseRowHeight: CGFloat = 30
    var expandedProjectGroups: Set<String> = []

    @State private var uiExpandedProjectGroups: Set<String> = []
    @State private var uiExpandedCompletedGroups: Set<String> = []
    @State private var quickAddDescription: String = ""
    @State private var quickAddProject: String = "General"
    @State private var hasDate: Bool = false
    @State private var quickAddDate: Date = Date()
    @State private var draggedTask: TaskItem? = nil
    @State private var editingTask: TaskItem? = nil
    @State private var colorEditingGroup: ProjectTaskGroup? = nil
    @FocusState private var isQuickAddFocused: Bool

    init(
        store: WorkspaceStore,
        startChat: @escaping (String) -> Void = { _ in },
        walkthroughController: WalkthroughController? = nil
    ) {
        self.workspaceStore = store
        self.startChat = startChat
        self.walkthroughController = walkthroughController
    }

    var availableProjects: [String] {
        ["General"] + workspaceStore.projectTitles.filter { $0 != "General" }
    }

    private var effectiveRowHeight: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? max(denseRowHeight, 40) : denseRowHeight
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("To-do")
                        .font(.literarySerif(30, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                    
                    // Quick-Add row
                    HStack(spacing: 12) {
                        TextField("Add a task...", text: $quickAddDescription)
                            .focused($isQuickAddFocused)
                            .onSubmit {
                                addQuickTask()
                            }
                            .font(.editorialSans(14))
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.emphasisLine)
                        
                        Picker("", selection: $quickAddProject) {
                            ForEach(availableProjects, id: \.self) { project in
                                Text(project).tag(project)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 120)
                        .labelsHidden()
                        
                        Toggle(isOn: $hasDate) {
                            Image(systemName: "calendar")
                        }
                        .toggleStyle(.button)
                        .help("Schedule date")
                        
                        if hasDate {
                            DatePicker("", selection: $quickAddDate, displayedComponents: .date)
                                .datePickerStyle(.compact)
                                .labelsHidden()
                                .frame(width: 100)
                        }
                        
                        Button(action: addQuickTask) {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color.inkPrimary)
                                .frame(width: 32, height: 32)
                                .paperSurface(fill: Color.surfaceSuccess, stroke: PaperTheme.emphasisLine, shadow: true)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal)
                    .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: true)
                }
                
                if workspaceStore.projectTaskGroups.isEmpty {
                    Text("No tasks found.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(workspaceStore.projectTaskGroups) { group in
                        let openTasks = group.tasks.filter { !$0.isCompletedCheckbox && $0.effectiveStatus != .completed }
                        let completedTasks = group.tasks.filter { $0.isCompletedCheckbox || $0.effectiveStatus == .completed }

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "chevron.right")
                                    .rotationEffect(uiExpandedProjectGroups.contains(group.title) ? .degrees(90) : .degrees(0))
                                    .foregroundColor(.secondary)
                                    .font(.system(size: 11, weight: .bold))
                                
                                Text(group.title)
                                    .font(.literarySerif(20, weight: .semibold))
                                    .foregroundStyle(Color.inkPrimary)
                                
                                Spacer()
                                
                                Text("\(openTasks.count) tasks")
                                    .font(.organicMono(10, weight: .medium))
                                    .foregroundStyle(Color.inkMuted)
                            }
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button("Edit Project Color…") {
                                    colorEditingGroup = group
                                }
                                Button("Ask AI about this Project") {
                                    startChat(TodoAIHandoffPrompt.project(group.title))
                                }
                            }
                            .onTapGesture {
                                PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                                    if uiExpandedProjectGroups.contains(group.title) {
                                        uiExpandedProjectGroups.remove(group.title)
                                    } else {
                                        uiExpandedProjectGroups.insert(group.title)
                                    }
                                }
                            }
                            .padding(.bottom, 4)

                            if uiExpandedProjectGroups.contains(group.title) {
                                LazyVStack(spacing: 0) {
                                    ForEach(openTasks) { task in
                                        taskRow(task, in: group)
                                    }

                                    if !completedTasks.isEmpty {
                                        Divider()
                                            .padding(.vertical, 8)

                                        HStack(spacing: 7) {
                                            Image(systemName: "chevron.right")
                                                .rotationEffect(uiExpandedCompletedGroups.contains(group.title) ? .degrees(90) : .degrees(0))
                                                .foregroundStyle(Color.inkMuted)
                                                .font(.system(size: 10, weight: .bold))

                                            Text("Completed")
                                                .font(.editorialSans(13, weight: .medium))
                                                .foregroundStyle(Color.inkSecondary)

                                            Spacer()

                                            Text("\(completedTasks.count)")
                                                .font(.organicMono(10, weight: .medium))
                                                .foregroundStyle(Color.inkMuted)
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                                                if uiExpandedCompletedGroups.contains(group.title) {
                                                    uiExpandedCompletedGroups.remove(group.title)
                                                } else {
                                                    uiExpandedCompletedGroups.insert(group.title)
                                                }
                                            }
                                        }

                                        if uiExpandedCompletedGroups.contains(group.title) {
                                            ForEach(completedTasks) { task in
                                                taskRow(task, in: group)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding()
                        .paperCardStyle()
                    }
                }
            }
            .padding()
        }
        .background(Color.canvas)
        .popover(item: $editingTask) { task in
            MacTaskEditorPopover(
                task: task,
                workspaceStore: workspaceStore,
                availableProjectTitles: availableProjects
            )
            .frame(width: 320)
        }
        .popover(item: $colorEditingGroup) { group in
            MacProjectColorPopover(group: group, workspaceStore: workspaceStore)
                .frame(minWidth: 320)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macFocusQuickAdd)) { _ in
            isQuickAddFocused = true
        }
        .onAppear {
            if expandedProjectGroups.isEmpty {
                uiExpandedProjectGroups = Set(workspaceStore.projectTaskGroups.map(\.title))
            } else {
                uiExpandedProjectGroups = expandedProjectGroups
            }
            if let firstProject = workspaceStore.projectTitles.first {
                quickAddProject = firstProject
            }
        }
        .onChange(of: workspaceStore.projectTaskGroups.map(\.title)) { oldTitles, newTitles in
            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                let newlyAdded = Set(newTitles).subtracting(Set(oldTitles))
                uiExpandedProjectGroups.formUnion(newlyAdded)
            }
        }
    }

    private func isoDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    @ViewBuilder
    private func taskRow(_ task: TaskItem, in group: ProjectTaskGroup) -> some View {
        MacTaskRow(
            task: task,
            projectPalette: ProjectAccentCatalog.shared.palette(for: task.projectTitle),
            availableProjectTitles: availableProjects,
            workspaceStore: workspaceStore
        )
        .frame(minHeight: effectiveRowHeight)
        .padding(.horizontal, 8)
        .background(Color.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            editingTask = task
        }
        .contextMenu {
            Button("Edit Task...") {
                editingTask = task
            }

            Divider()

            Button(task.isCompletedCheckbox ? "Mark Incomplete" : "Mark Complete") {
                workspaceStore.toggleTaskCompletion(task)
            }

            Menu("Move to Project") {
                let otherProjects = workspaceStore.projectTitles.filter { $0 != task.projectTitle }
                if otherProjects.isEmpty {
                    Text("No other projects")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(otherProjects, id: \.self) { projectTitle in
                        Button(projectTitle) {
                            workspaceStore.moveTask(task, toProject: projectTitle)
                        }
                    }
                }
            }

            Divider()

            Button("Ask AI about this Task") {
                startChat(TodoAIHandoffPrompt.task(task))
            }

            Divider()

            Button("Delete Task", role: .destructive) {
                workspaceStore.deleteTask(taskID: task.id)
            }
        }
        .onDrag {
            draggedTask = task
            return NSItemProvider(object: task.id as NSString)
        }
        .onDrop(of: [.text], delegate: TaskDropDelegate(
            item: task,
            group: group,
            draggedItem: $draggedTask,
            onMove: { fromOffsets, toOffset in
                reorderTasks(in: group, fromOffsets: fromOffsets, toOffset: toOffset)
            }
        ))
    }

    func addQuickTask() {
        let trimmedDesc = quickAddDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDesc.isEmpty else { return }
        
        let dateParam = hasDate ? isoDateString(for: quickAddDate) : nil
        let projectParam = quickAddProject == "General" ? nil : quickAddProject
        
        workspaceStore.createTask(description: trimmedDesc, projectTitle: projectParam, scheduledDate: dateParam)
        walkthroughController?.complete(.capture)
        quickAddDescription = ""
        hasDate = false
    }

    func addTask(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        workspaceStore.createTask(description: trimmed, projectTitle: "General", scheduledDate: nil)
        walkthroughController?.complete(.capture)
    }

    func reorderTasks(fromOffsets: IndexSet, toOffset: Int) {
        guard let firstGroup = workspaceStore.projectTaskGroups.first else { return }
        reorderTasks(in: firstGroup, fromOffsets: fromOffsets, toOffset: toOffset)
    }

    func reorderTasks(in group: ProjectTaskGroup, fromOffsets: IndexSet, toOffset: Int) {
        workspaceStore.reorderTasks(in: group, fromOffsets: fromOffsets, toOffset: toOffset)
    }
}

enum TodoAIHandoffPrompt {
    static func task(_ task: TaskItem) -> String {
        "Help me plan this task: \"\(task.displayDescription)\" in the \"\(task.projectTitle)\" project."
    }

    static func project(_ projectTitle: String) -> String {
        "Help me review and plan the \"\(projectTitle)\" project."
    }
}

private struct MacProjectColorPopover: View {
    let group: ProjectTaskGroup
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(group.title)
                .font(.literarySerif(20, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            ProjectPalettePicker(
                projectTitle: group.title,
                selectedPalette: ProjectAccentCatalog.shared.palette(for: group.title)
            ) { palette in
                workspaceStore.updateProjectColor(for: group.title, to: palette)
                dismiss()
            }
        }
        .padding(16)
        .background(Color.canvas)
    }
}

struct TaskDropDelegate: DropDelegate {
    let item: TaskItem
    let group: ProjectTaskGroup
    @Binding var draggedItem: TaskItem?
    let onMove: (IndexSet, Int) -> Void

    func performDrop(info: DropInfo) -> Bool {
        draggedItem = nil
        return true
    }

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedItem else { return }
        guard dragged.id != item.id else { return }
        guard dragged.projectTitle == item.projectTitle else { return }

        guard let fromIndex = group.tasks.firstIndex(where: { $0.id == dragged.id }),
              let toIndex = group.tasks.firstIndex(where: { $0.id == item.id }) else { return }

        if fromIndex != toIndex {
            onMove(IndexSet(integer: fromIndex), toIndex > fromIndex ? toIndex + 1 : toIndex)
        }
    }
}

// MARK: - Mac Task Row
struct MacTaskRow: View {
    let task: TaskItem
    let projectPalette: ProjectPalette
    let availableProjectTitles: [String]
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    var projectColor: Color {
        if projectPalette == .none {
            return Color.inkSecondary
        } else {
            return PaperTheme.color(for: projectPalette, isLight: colorScheme != .dark)
        }
    }
    
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            // Circular checkbox
            Button(action: {
                PaperMotion.perform(.spring(response: 0.25, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                    workspaceStore.toggleTaskCompletion(task)
                }
            }) {
                ZStack {
                    if task.isCompletedCheckbox || task.effectiveStatus == .completed {
                        Circle()
                            .fill(projectColor)
                            .frame(width: 14, height: 14)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(Color.surface)
                    } else {
                        Circle()
                            .stroke(projectColor, lineWidth: 1)
                            .frame(width: 14, height: 14)
                    }
                }
                .frame(width: 20, height: 20)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            
            // Task description
            Text(task.displayDescription)
                .font(.editorialSans(13, weight: .medium))
                .strikethrough(task.isCompletedCheckbox || task.effectiveStatus == .completed, color: Color.inkMuted)
                .foregroundColor((task.isCompletedCheckbox || task.effectiveStatus == .completed) ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
            
            // Warnings
            if task.showsFormatWarning {
                HStack(spacing: 3) {
                    ForEach(task.warnings) { warning in
                        Text(warning.label)
                            .font(.organicMono(8, weight: .bold))
                            .foregroundColor(.inkPrimary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.surfaceAccentSelected)
                            .clipShape(Capsule())
                    }
                }
            }
            
            Spacer()
            
            // Date pill
            if task.scheduledDate != nil {
                Text(task.dateString)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.surfaceAccentSelected)
                    .foregroundColor(projectColor)
                    .clipShape(Capsule())
            }
            
            // Time / Duration
            if let durationStr = formattedDurationString(for: task) {
                Text(durationStr)
                    .font(.organicMono(10, weight: .medium))
                    .foregroundColor(.inkSecondary)
            }
        }
    }
    
    // Duration formatting helper (same as TaskRowView)
    private func formattedDurationString(for task: TaskItem) -> String? {
        guard let block = task.scheduledTimeBlock else { return nil }
        let timeRegex = try! NSRegularExpression(pattern: #"\[time:\s*([^\]]*)\]"#, options: [.caseInsensitive])
        let range = NSRange(task.rawLine.startIndex..<task.rawLine.endIndex, in: task.rawLine)
        if let match = timeRegex.firstMatch(in: task.rawLine, range: range) {
            if let tokenRange = Range(match.range(at: 1), in: task.rawLine) {
                let token = String(task.rawLine[tokenRange]).normalizedWhitespace()
                if !token.contains("-") {
                    return String(format: "%02d:%02d", block.startHour, block.startMinute)
                }
            }
        }
        
        let startStr = String(format: "%02d:%02d", block.startHour, block.startMinute)
        let minutes = block.durationInMinutes
        if minutes < 60 {
            return "\(startStr) (\(minutes)m)"
        } else {
            let hoursDecimal = Double(minutes) / 60.0
            let formattedHours: String
            if hoursDecimal.truncatingRemainder(dividingBy: 1) == 0 {
                formattedHours = String(format: "%.0f", hoursDecimal)
            } else {
                let str = String(format: "%.2f", hoursDecimal)
                if str.hasSuffix(".00") {
                    formattedHours = String(str.dropLast(3))
                } else if str.hasSuffix("0") {
                    formattedHours = String(str.dropLast())
                } else {
                    formattedHours = str
                }
            }
            return "\(startStr) (\(formattedHours)h)"
        }
    }
}

// MARK: - Mac Task Editor Popover
struct MacTaskEditorPopover: View {
    let task: TaskItem
    @ObservedObject var workspaceStore: WorkspaceStore
    let availableProjectTitles: [String]
    @Environment(\.dismiss) private var dismiss

    @State private var draftDescription: String = ""
    @State private var selectedProjectTitle: String = "General"
    @State private var includesScheduledDate: Bool = false
    @State private var draftScheduledDate: Date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Task")
                .font(.headline)

            TextField("Task name", text: $draftDescription)
                .textFieldStyle(.roundedBorder)

            Picker("Project", selection: $selectedProjectTitle) {
                ForEach(availableProjectTitles, id: \.self) { title in
                    Text(title).tag(title)
                }
            }
            .pickerStyle(.menu)

            Toggle("Schedule Date", isOn: $includesScheduledDate)

            if includesScheduledDate {
                DatePicker("Date", selection: $draftScheduledDate, displayedComponents: .date)
                    .datePickerStyle(.compact)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
                Spacer()
                Button("Save") {
                    let cleanDesc = draftDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanDesc.isEmpty && cleanDesc != task.displayDescription {
                        workspaceStore.updateTaskDescription(task, newDescription: cleanDesc)
                    }
                    let newDate = includesScheduledDate ? isoDateString(for: draftScheduledDate) : nil
                    if newDate != task.scheduledDate {
                        workspaceStore.updateTaskScheduledDate(task, newScheduledDate: newDate)
                    }
                    if selectedProjectTitle != task.projectTitle {
                        workspaceStore.moveTask(task, toProject: selectedProjectTitle)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .onAppear {
            draftDescription = task.displayDescription
            selectedProjectTitle = task.projectTitle
            includesScheduledDate = task.scheduledDate != nil
            if let dateStr = task.scheduledDate, let date = dateFromString(dateStr) {
                draftScheduledDate = date
            } else {
                draftScheduledDate = Date()
            }
        }
    }

    private func isoDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func dateFromString(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: string)
    }
}
#endif
