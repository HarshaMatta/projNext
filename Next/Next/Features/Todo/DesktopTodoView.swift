import NextCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

enum DesktopInteractionMetrics {
    #if os(macOS)
    static let todoRowHeight: CGFloat = 30
    static let minimumControlTarget: CGFloat = 20
    #else
    static let todoRowHeight: CGFloat = 44
    static let minimumControlTarget: CGFloat = 44
    #endif
}

enum DesktopTaskSelection {
    static func updated(
        current: Set<TaskItem.ID>,
        selecting taskID: TaskItem.ID,
        extending: Bool
    ) -> Set<TaskItem.ID> {
        guard extending else { return [taskID] }
        var updated = current
        if updated.contains(taskID) {
            updated.remove(taskID)
        } else {
            updated.insert(taskID)
        }
        return updated
    }
}

enum DesktopTodoProjectSectionRow: Identifiable, Hashable, Sendable {
    case task(TaskItem)
    case completedHeader(count: Int)

    var id: String {
        switch self {
        case .task(let task):
            "task:\(task.id)"
        case .completedHeader:
            "completed-header"
        }
    }

    static func rows(for group: ProjectTaskGroup, showsCompletedTasks: Bool) -> [Self] {
        let openTasks = group.tasks.filter { !$0.isCompleted }
        let completedTasks = group.tasks.filter(\.isCompleted)
        var rows = openTasks.map(Self.task)
        guard !completedTasks.isEmpty else { return rows }
        rows.append(.completedHeader(count: completedTasks.count))
        if showsCompletedTasks {
            rows.append(contentsOf: completedTasks.map(Self.task))
        }
        return rows
    }
}

typealias MacTodoProjectSectionRow = DesktopTodoProjectSectionRow

struct DesktopTodoView: View {
    private static let widgetDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    @ObservedObject var workspaceStore: WorkspaceStore
    let startChat: (String) -> Void
    let walkthroughController: WalkthroughController?
    @Binding var focusedProjectTitle: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    var denseRowHeight: CGFloat = DesktopInteractionMetrics.todoRowHeight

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
    @State private var projectManagementMode: ProjectManagementMode?
    @State private var isExportingTasks = false
    @State private var exportDocument = TaskExportDocument(markdownContent: "")
    @State private var previewURL: URL?
    @State private var isWidgetTodayFilterActive = false
    @State private var widgetCategoryFilter: String?
    @FocusState private var isQuickAddFocused: Bool

    private var effectiveOnboardingManager: OnboardingManager? {
        walkthroughController?.onboardingManager
    }

    init(
        store: WorkspaceStore,
        startChat: @escaping (String) -> Void = { _ in },
        walkthroughController: WalkthroughController? = nil,
        focusedProjectTitle: Binding<String?> = .constant(nil)
    ) {
        self.workspaceStore = store
        self.startChat = startChat
        self.walkthroughController = walkthroughController
        self._focusedProjectTitle = focusedProjectTitle
    }

    var availableProjects: [String] {
        ["General"] + workspaceStore.projectTitles.filter { $0 != "General" }
    }

    private var effectiveRowHeight: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? max(denseRowHeight, 44) : denseRowHeight
    }

    private var visibleProjectGroups: [ProjectTaskGroup] {
        let groups: [ProjectTaskGroup]
        if let focusedProjectTitle {
            groups = workspaceStore.projectTaskGroups.filter { $0.title == focusedProjectTitle }
        } else {
            groups = workspaceStore.projectTaskGroups
        }

        guard isWidgetTodayFilterActive else { return groups }
        let today = Self.widgetDateFormatter.string(from: .now)
        return groups.compactMap { group in
            let categoryID = WidgetCategoryID.make(from: group.title)
            guard widgetCategoryFilter == nil || widgetCategoryFilter == categoryID else { return nil }
            let tasks = group.tasks.filter { $0.scheduledDate == today }
            guard !tasks.isEmpty else { return nil }
            return ProjectTaskGroup(id: group.id, title: group.title, tasks: tasks)
        }
    }

    @State private var selectedTaskIDs: Set<TaskItem.ID> = []

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    quickAddHeader
                        .spotlightTarget(.captureQuickAdd)

                    if isWidgetTodayFilterActive {
                        HStack {
                            Label("Showing today", systemImage: "calendar")
                            Spacer()
                            Button("Show all") {
                                isWidgetTodayFilterActive = false
                                widgetCategoryFilter = nil
                            }
                        }
                        .padding(10)
                        .paperCardStyle()
                    }

                    if let focusedProjectTitle {
                        HStack {
                            Label("Showing \(focusedProjectTitle)", systemImage: "line.3.horizontal.decrease.circle")
                            Spacer()
                            Button("Show all") {
                                self.focusedProjectTitle = nil
                            }
                        }
                        .padding(10)
                        .paperCardStyle()
                        .accessibilityIdentifier("todo.projectFilter")
                    }

                    if visibleProjectGroups.isEmpty {
                        Text("No tasks found.")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(visibleProjectGroups) { group in
                            projectGroupSection(group)
                        }
                    }
                }
                .padding()
            }

            if !selectedTaskIDs.isEmpty {
                let selectedTasks = workspaceStore.allTasks.filter { selectedTaskIDs.contains($0.id) }
                BulkActionBarView(
                    selectedTasks: selectedTasks,
                    onApplyBatch: { requests in
                        workspaceStore.applyBatch(requests)
                    },
                    onDeselectAll: {
                        selectedTaskIDs.removeAll()
                    }
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.canvas)
        .accessibilityIdentifier("todo.workspace")
        .fileExporter(
            isPresented: $isExportingTasks,
            document: exportDocument,
            contentType: .plainText,
            defaultFilename: "Next Tasks"
        ) { result in
            if case .failure = result {
                workspaceStore.emitBanner("Unable to export tasks")
            }
        }
        #if os(macOS)
        .sheet(item: $previewURL) { url in
            MacQuickLookPreview(url: url)
                .frame(minWidth: 640, minHeight: 480)
        }
        #else
        .modifier(QuickLookPreviewModifier(previewURL: $previewURL))
        #endif
        .sheet(item: $projectManagementMode) { mode in
            ProjectManagementSheet(mode: mode, workspaceStore: workspaceStore)
        }
        .popover(item: $editingTask) { task in
            DesktopTaskEditorPopover(
                task: task,
                workspaceStore: workspaceStore,
                availableProjectTitles: availableProjects
            )
            .frame(width: 320)
        }
        .popover(item: $colorEditingGroup) { group in
            DesktopProjectColorPopover(group: group, workspaceStore: workspaceStore)
                .frame(minWidth: 320)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macFocusQuickAdd)) { _ in
            isQuickAddFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetDeepLinkReceived)) { note in
            guard let route = note.object as? WidgetDeepLink,
                  case .todoToday(let categoryID) = route
            else { return }
            isWidgetTodayFilterActive = true
            widgetCategoryFilter = categoryID
            uiExpandedProjectGroups = Set(visibleProjectGroups.map(\.title))
        }
        .onAppear {
            if expandedProjectGroups.isEmpty {
                uiExpandedProjectGroups = Set(workspaceStore.projectTaskGroups.map(\.title))
            } else {
                uiExpandedProjectGroups = expandedProjectGroups
            }
            if !availableProjects.contains(quickAddProject) {
                quickAddProject = "General"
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
        DesktopTodoFormatters.isoDate.string(from: date)
    }

    @ViewBuilder
    private var quickAddHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            ContentHeader(title: "To-do") {
                Spacer()
                Menu {
                    Button("Export tasks") {
                        exportDocument = TaskExportDocument(
                            markdownContent: TaskExportBuilder.markdown(
                                from: workspaceStore.allTasks,
                                projectTitle: "Next"
                            )
                        )
                        isExportingTasks = true
                    }
                    Button("Quick Look export") {
                        do {
                            previewURL = try TaskExportBuilder.temporaryMarkdownFile(
                                from: workspaceStore.allTasks,
                                projectTitle: "Next"
                            )
                        } catch {
                            workspaceStore.emitBanner("Unable to preview task export")
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Export tasks")
            }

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

                Menu {
                    ForEach(availableProjects, id: \.self) { project in
                        Button(project) {
                            quickAddProject = project
                        }
                    }
                    Divider()
                    Button {
                        projectManagementMode = .create
                    } label: {
                        Label("New Project…", systemImage: "folder.badge.plus")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(quickAddProject)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuStyle(.borderlessButton)
                .frame(minWidth: 100, idealWidth: 130, maxWidth: 150)
                .accessibilityLabel("Task project: \(quickAddProject)")
                .help("Choose a project or create a new one")
                .contextMenu {
                    Button {
                        projectManagementMode = .create
                    } label: {
                        Label("New Project…", systemImage: "folder.badge.plus")
                    }
                }

                Button {
                    projectManagementMode = .create
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("New Project")
                .help("Create a new project")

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
    }

    @ViewBuilder
    private func projectGroupSection(_ group: ProjectTaskGroup) -> some View {
        let openTasks = group.tasks.filter { !$0.isCompleted }
        let sectionRows = DesktopTodoProjectSectionRow.rows(
            for: group,
            showsCompletedTasks: uiExpandedCompletedGroups.contains(group.title)
        )
        let palette = ProjectAccentCatalog.shared.palette(for: group.title)
        let titleColor = palette == .none
            ? Color.inkPrimary
            : PaperTheme.color(for: palette, isLight: colorScheme != .dark)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "chevron.right")
                    .rotationEffect(uiExpandedProjectGroups.contains(group.title) ? .degrees(90) : .degrees(0))
                    .foregroundColor(Color.inkMuted)
                    .font(.system(size: 11, weight: .bold))

                Text(group.title)
                    .font(.literarySerif(20, weight: .semibold))
                    .foregroundStyle(titleColor)

                Spacer()

                Text("\(openTasks.count) tasks")
                    .font(.organicMono(10, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
            }
            .spotlightTarget(.captureProjectColor)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Edit Project Color…") {
                    colorEditingGroup = group
                }
                Button("Manage Project…") {
                    projectManagementMode = .manage(group.title)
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
                if sectionRows.isEmpty {
                    Text("No tasks yet")
                        .font(.editorialSans(13))
                        .foregroundStyle(Color.inkMuted)
                        .padding(.vertical, 8)
                        .padding(.leading, 18)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(sectionRows) { row in
                            switch row {
                            case .task(let task):
                                taskRow(task, in: group)
                            case .completedHeader(let count):
                                completedSectionHeader(projectTitle: group.title, count: count)
                            }
                        }
                    }
                    .animation(
                        PaperMotion.animation(
                            .spring(response: 0.35, dampingFraction: 0.85),
                            reduceMotion: reduceMotion
                        ),
                        value: sectionRows.map(\.id)
                    )
                }
            }
        }
        .padding()
        .paperCardStyle()
    }

    @ViewBuilder
    private func completedSectionHeader(projectTitle: String, count: Int) -> some View {
        VStack(spacing: 0) {
            Divider()
                .padding(.vertical, 8)

            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .rotationEffect(uiExpandedCompletedGroups.contains(projectTitle) ? .degrees(90) : .degrees(0))
                    .foregroundStyle(Color.inkMuted)
                    .font(.system(size: 10, weight: .bold))

                Text("Completed")
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)

                Spacer()

                Text(String(count))
                    .font(.organicMono(10, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                    if uiExpandedCompletedGroups.contains(projectTitle) {
                        uiExpandedCompletedGroups.remove(projectTitle)
                    } else {
                        uiExpandedCompletedGroups.insert(projectTitle)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ taskSnapshot: TaskItem, in group: ProjectTaskGroup) -> some View {
        let task = workspaceStore.task(for: taskSnapshot.id) ?? taskSnapshot
        let isSelected = selectedTaskIDs.contains(task.id)
        DesktopTaskRow(
            task: task,
            projectPalette: ProjectAccentCatalog.shared.palette(for: task.projectTitle),
            availableProjectTitles: availableProjects,
            workspaceStore: workspaceStore,
            indentationLevel: hierarchyDepth(of: task, in: group.tasks),
            subtaskProgress: subtaskProgress(for: task, in: group.tasks)
        )
        .frame(minHeight: effectiveRowHeight)
        .padding(.horizontal, 8)
        .background(isSelected ? Color.surfaceAccentSelected : Color.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.selectionAccent : Color.clear, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            editingTask = task
        }
        .onTapGesture {
            #if os(macOS)
            updateSelection(for: task.id, extending: NSEvent.modifierFlags.contains(.command))
            #else
            updateSelection(for: task.id, extending: false)
            #endif
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Edit Task...") {
                editingTask = task
            }

            Divider()

            Button(task.isCompleted ? "Mark Incomplete" : "Mark Complete") {
                workspaceStore.toggleTaskCompletion(taskID: task.id)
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
            return NSItemProvider(object: NSString(string: task.id))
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

    func updateSelection(for taskID: TaskItem.ID, extending: Bool) {
        selectedTaskIDs = DesktopTaskSelection.updated(
            current: selectedTaskIDs,
            selecting: taskID,
            extending: extending
        )
    }

    private func hierarchyDepth(of task: TaskItem, in tasks: [TaskItem]) -> Int {
        let parents = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.parentID) })
        var depth = 0
        var parent = task.parentID
        while let id = parent, depth < 16 {
            depth += 1
            parent = parents[id] ?? nil
        }
        return depth
    }

    private func subtaskProgress(for task: TaskItem, in tasks: [TaskItem]) -> (completed: Int, total: Int)? {
        guard !task.subtaskIDs.isEmpty else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: workspaceStore.allTasks.map { ($0.id, $0) })
        func descendants(_ id: String) -> [TaskItem] {
            guard let item = byID[id] else { return [] }
            return [item] + item.subtaskIDs.flatMap(descendants)
        }
        let descendants = task.subtaskIDs.flatMap(descendants)
        guard !descendants.isEmpty else { return nil }
        let completed = descendants.filter(\.isCompleted).count
        let total = descendants.count
        guard total > 0 && completed <= total else { return nil }
        return (completed, total)
    }

    func addQuickTask() {
        let trimmedDesc = quickAddDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDesc.isEmpty else { return }
        
        let dateParam = hasDate ? isoDateString(for: quickAddDate) : nil
        let projectParam = quickAddProject == "General" ? nil : quickAddProject
        
        workspaceStore.createTask(description: trimmedDesc, projectTitle: projectParam, scheduledDate: dateParam)
        effectiveOnboardingManager?.notifyTaskCreated(description: trimmedDesc)
        walkthroughController?.complete(.capture)
        quickAddDescription = ""
        hasDate = false
    }

    func addTask(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        workspaceStore.createTask(description: trimmed, projectTitle: "General", scheduledDate: nil)
        effectiveOnboardingManager?.notifyTaskCreated(description: trimmed)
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

typealias MacTodoView = DesktopTodoView

enum TodoAIHandoffPrompt {
    static func task(_ task: TaskItem) -> String {
        "Help me plan this task: \"\(task.displayDescription)\" in the \"\(task.projectTitle)\" project."
    }

    static func project(_ projectTitle: String) -> String {
        "Help me review and plan the \"\(projectTitle)\" project."
    }
}

struct DesktopProjectColorPopover: View {
    let group: ProjectTaskGroup
    @ObservedObject var workspaceStore: WorkspaceStore
    var onboardingManager: OnboardingManager? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    init(
        group: ProjectTaskGroup,
        workspaceStore: WorkspaceStore,
        onboardingManager: OnboardingManager? = nil
    ) {
        self.group = group
        self.workspaceStore = workspaceStore
        self.onboardingManager = onboardingManager
    }

    var body: some View {
        let palette = ProjectAccentCatalog.shared.palette(for: group.title)
        let titleColor = palette == .none
            ? Color.inkPrimary
            : PaperTheme.color(for: palette, isLight: colorScheme != .dark)
        VStack(alignment: .leading, spacing: 16) {
            Text(group.title)
                .font(.literarySerif(20, weight: .semibold))
                .foregroundStyle(titleColor)

            ProjectPalettePicker(
                projectTitle: group.title,
                selectedPalette: ProjectAccentCatalog.shared.palette(for: group.title)
            ) { palette in
                workspaceStore.updateProjectColor(for: group.title, to: palette)
                onboardingManager?.notifyProjectColorChanged()
                dismiss()
            }
        }
        .padding(16)
        .background(Color.canvas)
    }
}

typealias MacProjectColorPopover = DesktopProjectColorPopover

struct TaskDropDelegate: DropDelegate {
    let item: TaskItem
    let group: ProjectTaskGroup
    @Binding var draggedItem: TaskItem?
    let onMove: (IndexSet, Int) -> Void

    init(
        item: TaskItem,
        group: ProjectTaskGroup,
        draggedItem: Binding<TaskItem?>,
        onMove: @escaping (IndexSet, Int) -> Void
    ) {
        self.item = item
        self.group = group
        self._draggedItem = draggedItem
        self.onMove = onMove
    }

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

// MARK: - Desktop Task Row
struct DesktopTaskRow: View {
    let task: TaskItem
    let projectPalette: ProjectPalette
    let availableProjectTitles: [String]
    @ObservedObject var workspaceStore: WorkspaceStore
    var indentationLevel: Int = 0
    var subtaskProgress: (completed: Int, total: Int)? = nil
    var onboardingManager: OnboardingManager? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        task: TaskItem,
        projectPalette: ProjectPalette,
        availableProjectTitles: [String],
        workspaceStore: WorkspaceStore,
        indentationLevel: Int = 0,
        subtaskProgress: (completed: Int, total: Int)? = nil,
        onboardingManager: OnboardingManager? = nil
    ) {
        self.task = task
        self.projectPalette = projectPalette
        self.availableProjectTitles = availableProjectTitles
        self.workspaceStore = workspaceStore
        self.indentationLevel = indentationLevel
        self.subtaskProgress = subtaskProgress
        self.onboardingManager = onboardingManager
    }
    
    var projectColor: Color {
        if projectPalette == .none {
            return Color.inkSecondary
        } else {
            return PaperTheme.color(for: projectPalette, isLight: colorScheme != .dark)
        }
    }
    
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Color.clear.frame(width: CGFloat(indentationLevel) * 18)
            // Circular checkbox with accessibility touch target
            Button(action: {
                workspaceStore.toggleTaskCompletion(taskID: task.id)
                onboardingManager?.notifyTaskCompleted()
            }) {
                ZStack {
                    if task.isCompleted {
                        Circle()
                            .fill(projectColor)
                            .frame(width: 14, height: 14)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.white)
                    } else {
                        Circle()
                            .stroke(projectColor, lineWidth: 1)
                            .frame(width: 14, height: 14)
                    }
                }
                .frame(
                    minWidth: DesktopInteractionMetrics.minimumControlTarget,
                    minHeight: DesktopInteractionMetrics.minimumControlTarget
                )
                .contentShape(Rectangle())
                .animation(
                    PaperMotion.animation(
                        .spring(response: 0.25, dampingFraction: 0.8),
                        reduceMotion: reduceMotion
                    ),
                    value: task.isCompleted
                )
            }
            .spotlightTarget(.captureTaskCompletion)
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted ? "Mark \(task.displayDescription) incomplete" : "Mark \(task.displayDescription) complete")
            .accessibilityIdentifier("todo.task.checkbox.\(task.stableID ?? task.id)")
            
            // Task description
            Text(task.displayDescription)
                .spotlightTarget(.captureTaskEditor)
                .accessibilityIdentifier("todo.task.\(task.stableID ?? task.id)")
                .font(.editorialSans(13, weight: .medium))
                .strikethrough(task.isCompleted, color: Color.inkMuted)
                .foregroundColor(task.isCompleted ? Color.inkMuted : Color.inkPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .animation(
                    PaperMotion.animation(
                        .spring(response: 0.25, dampingFraction: 0.8),
                        reduceMotion: reduceMotion
                    ),
                    value: task.isCompleted
                )

            if let subtaskProgress {
                Text("\(subtaskProgress.completed)/\(subtaskProgress.total)")
                    .font(.organicMono(9, weight: .semibold))
                    .foregroundColor(.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.surfaceMuted, in: Capsule())
                    .lineLimit(1)
                    .layoutPriority(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            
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

typealias MacTaskRow = DesktopTaskRow

// MARK: - Desktop Task Editor Popover
struct DesktopTaskEditorPopover: View {
    let task: TaskItem
    @ObservedObject var workspaceStore: WorkspaceStore
    let availableProjectTitles: [String]
    var onboardingManager: OnboardingManager? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var draftDescription: String = ""
    @State private var selectedProjectTitle: String = "General"
    @State private var includesScheduledDate: Bool = false
    @State private var draftScheduledDate: Date = Date()

    init(
        task: TaskItem,
        workspaceStore: WorkspaceStore,
        availableProjectTitles: [String],
        onboardingManager: OnboardingManager? = nil
    ) {
        self.task = task
        self.workspaceStore = workspaceStore
        self.availableProjectTitles = availableProjectTitles
        self.onboardingManager = onboardingManager
    }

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
                    onboardingManager?.notifyTaskEdited()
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
        DesktopTodoFormatters.isoDate.string(from: date)
    }

    private func dateFromString(_ string: String) -> Date? {
        DesktopTodoFormatters.isoDate.date(from: string)
    }
}

typealias MacTaskEditorPopover = DesktopTaskEditorPopover

/// Cached DateFormatter singletons for DesktopTodoView and DesktopTaskEditorPopover.
enum DesktopTodoFormatters {
    static let isoDate: DateFormatter = {
        let f = DateFormatter()
        f.calendar = .current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

typealias MacTodoFormatters = DesktopTodoFormatters

// MARK: - Multi-Select Bulk Action Bar & Review Mode

struct BulkActionBarView: View {
    let selectedTasks: [TaskItem]
    let onApplyBatch: ([BatchTaskMutationRequest]) -> Void
    let onDeselectAll: () -> Void

    init(
        selectedTasks: [TaskItem],
        onApplyBatch: @escaping ([BatchTaskMutationRequest]) -> Void,
        onDeselectAll: @escaping () -> Void
    ) {
        self.selectedTasks = selectedTasks
        self.onApplyBatch = onApplyBatch
        self.onDeselectAll = onDeselectAll
    }

    private var todayString: String {
        DesktopTodoFormatters.isoDate.string(from: .now)
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("\(selectedTasks.count) selected")
                .font(.organicMono(12, weight: .bold))
                .foregroundStyle(Color.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.surfaceAccentSelected, in: Capsule())

            Divider()
                .frame(height: 16)
                .overlay(PaperTheme.softLine)

            Button("Complete All") {
                completeSelected()
            }
            .font(.editorialSans(12, weight: .semibold))
            .foregroundStyle(Color.inkPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.surfaceSuccess, in: Capsule())
            .buttonStyle(.plain)

            Button("Today") {
                rescheduleSelected(to: todayString)
            }
            .font(.editorialSans(12, weight: .semibold))
            .foregroundStyle(Color.inkPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.surfaceMuted, in: Capsule())
            .buttonStyle(.plain)

            Button("P1 Priority") {
                setPrioritySelected(to: .p1)
            }
            .font(.editorialSans(12, weight: .semibold))
            .foregroundStyle(Color.inkPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.surfaceMuted, in: Capsule())
            .buttonStyle(.plain)

            Spacer()

            Button("Deselect") {
                onDeselectAll()
            }
            .font(.editorialSans(12, weight: .medium))
            .foregroundStyle(Color.inkSecondary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.surfaceEditor)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 4)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(PaperTheme.softLine, lineWidth: 1)
        )
    }

    private func completeSelected() {
        let requests = selectedTasks.map { task -> BatchTaskMutationRequest in
            return BatchTaskMutationRequest(
                task: task,
                updatedLine: task.rawLine,
                isCompletedCheckbox: true,
                explicitStatus: .completed,
                effectiveStatus: .completed,
                scheduledDate: task.scheduledDate,
                scheduledTimeWindow: task.scheduledTimeWindow,
                scheduledTimeBlock: task.scheduledTimeBlock,
                rolledCount: task.rolledCount,
                isRolled: task.isRolled
            )
        }
        onApplyBatch(requests)
        onDeselectAll()
    }

    private func rescheduleSelected(to dateStr: String) {
        let parser = MarkdownTaskParser()
        let requests = selectedTasks.map { task -> BatchTaskMutationRequest in
            var line = parser.upsertingToken(named: "date", value: dateStr, in: task.rawLine)
            line = parser.upsertingToken(named: "status", value: "scheduled", in: line)
            return BatchTaskMutationRequest(
                task: task,
                updatedLine: line,
                isCompletedCheckbox: false,
                explicitStatus: .scheduled,
                effectiveStatus: .scheduled,
                scheduledDate: dateStr,
                scheduledTimeWindow: task.scheduledTimeWindow,
                scheduledTimeBlock: task.scheduledTimeBlock,
                rolledCount: task.rolledCount,
                isRolled: task.isRolled
            )
        }
        onApplyBatch(requests)
        onDeselectAll()
    }

    private func setPrioritySelected(to priority: TaskPriority) {
        let parser = MarkdownTaskParser()
        let requests = selectedTasks.map { task -> BatchTaskMutationRequest in
            let line = parser.upsertingToken(named: "priority", value: priority.rawValue, in: task.rawLine)
            return BatchTaskMutationRequest(
                task: task,
                updatedLine: line,
                isCompletedCheckbox: task.isCompletedCheckbox,
                explicitStatus: task.explicitStatus,
                effectiveStatus: task.effectiveStatus,
                scheduledDate: task.scheduledDate,
                scheduledTimeWindow: task.scheduledTimeWindow,
                scheduledTimeBlock: task.scheduledTimeBlock,
                rolledCount: task.rolledCount,
                isRolled: task.isRolled,
                priority: priority
            )
        }
        onApplyBatch(requests)
        onDeselectAll()
    }
}

struct ReviewModeView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var currentStep: ReviewStep = .accomplishments
    @State private var pastDueReschedules: [TaskItem.ID: String] = [:]

    init(workspaceStore: WorkspaceStore) {
        self.workspaceStore = workspaceStore
    }

    enum ReviewStep: Int, CaseIterable, Identifiable {
        case accomplishments = 1
        case pastDue = 2
        case stagingSetup = 3

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .accomplishments: return "1. Accomplishments"
            case .pastDue: return "2. Past-Due Audit"
            case .stagingSetup: return "3. Staging Setup"
            }
        }
    }

    private var todayString: String {
        DesktopTodoFormatters.isoDate.string(from: .now)
    }

    private var completedTasks: [TaskItem] {
        workspaceStore.allTasks.filter(\.isCompleted)
    }

    private var pastDueTasks: [TaskItem] {
        workspaceStore.allTasks.filter { task in
            guard !task.isCompleted else { return false }
            guard let date = task.scheduledDate else { return false }
            return date < todayString
        }
    }

    private var stagingTasks: [TaskItem] {
        workspaceStore.stagingBacklogTasks
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Daily & Weekly Review")
                        .font(.editorialSans(18, weight: .bold))
                        .foregroundStyle(Color.inkPrimary)
                    Text("Audit past-due tasks, celebrate wins, and set up your upcoming week.")
                        .font(.editorialSans(12, weight: .regular))
                        .foregroundStyle(Color.inkSecondary)
                }

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .font(.editorialSans(13, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(Color.surfaceMuted)

            Divider().overlay(PaperTheme.softLine)

            // Step Selector Tabs
            HStack(spacing: 12) {
                ForEach(ReviewStep.allCases) { step in
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            currentStep = step
                        }
                    } label: {
                        Text(step.title)
                            .font(.editorialSans(13, weight: currentStep == step ? .bold : .medium))
                            .foregroundStyle(currentStep == step ? Color.inkPrimary : Color.inkMuted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(currentStep == step ? Color.surfaceAccentSelected : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.canvas)

            Divider().overlay(PaperTheme.softLine)

            // Content Body
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch currentStep {
                    case .accomplishments:
                        accomplishmentsStep
                    case .pastDue:
                        pastDueStep
                    case .stagingSetup:
                        stagingSetupStep
                    }
                }
                .padding(20)
            }

            Divider().overlay(PaperTheme.softLine)

            // Footer Actions
            HStack {
                if currentStep != .accomplishments {
                    Button("Previous") {
                        if let prev = ReviewStep(rawValue: currentStep.rawValue - 1) {
                            currentStep = prev
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.inkSecondary)
                }

                Spacer()

                if currentStep != .stagingSetup {
                    Button("Next Step") {
                        if let next = ReviewStep(rawValue: currentStep.rawValue + 1) {
                            currentStep = next
                        }
                    }
                    .font(.editorialSans(13, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.surfaceSuccess, in: Capsule())
                    .buttonStyle(.plain)
                } else {
                    Button("Complete Review") {
                        completeReview()
                    }
                    .font(.editorialSans(13, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.surfaceSuccess, in: Capsule())
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .background(Color.surfaceMuted)
        }
        .frame(minWidth: 540, minHeight: 460)
        .background(Color.canvas)
    }

    private var accomplishmentsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.surfaceSuccess)
                    .font(.title2)
                Text("You've completed \(completedTasks.count) task(s)!")
                    .font(.editorialSans(16, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
            }

            if completedTasks.isEmpty {
                Text("No tasks completed yet today. Keep making progress!")
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
            } else {
                ForEach(completedTasks.prefix(10)) { task in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.square.fill")
                            .foregroundStyle(Color.inkSecondary)
                        Text(task.displayDescription)
                            .font(.editorialSans(14, weight: .medium))
                            .strikethrough()
                            .foregroundStyle(Color.inkSecondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    private var pastDueStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Past-Due Tasks (\(pastDueTasks.count))")
                .font(.editorialSans(16, weight: .bold))
                .foregroundStyle(Color.inkPrimary)

            if pastDueTasks.isEmpty {
                Text("🎉 All caught up! No past-due tasks.")
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
            } else {
                ForEach(pastDueTasks) { task in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.displayDescription)
                                .font(.editorialSans(14, weight: .semibold))
                                .foregroundStyle(Color.inkPrimary)
                            if let date = task.scheduledDate {
                                Text("Scheduled: \(date)")
                                    .font(.organicMono(10, weight: .medium))
                                    .foregroundStyle(Color.inkSecondary)
                            }
                        }

                        Spacer()

                        Button("Move to Today") {
                            pastDueReschedules[task.id] = todayString
                        }
                        .font(.editorialSans(11, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.surfaceAccentSelected, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    private var stagingSetupStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Staging Backlog Setup (\(stagingTasks.count) unassigned)")
                .font(.editorialSans(16, weight: .bold))
                .foregroundStyle(Color.inkPrimary)

            Text("Auto-plan your week using priority rankings or assign tasks manually.")
                .font(.editorialSans(13, weight: .medium))
                .foregroundStyle(Color.inkSecondary)

            Button {
                workspaceStore.autoPlanWeek()
                dismiss()
            } label: {
                Label("Auto-Plan Week Now", systemImage: "sparkles")
                    .font(.editorialSans(13, weight: .bold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.surfaceSuccess, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func completeReview() {
        var batchRequests: [BatchTaskMutationRequest] = []
        let parser = MarkdownTaskParser()
        for (taskID, newDate) in pastDueReschedules {
            if let task = workspaceStore.task(for: taskID) {
                var line = task.rawLine
                line = parser.upsertingToken(named: "date", value: newDate, in: line)
                line = parser.upsertingToken(named: "status", value: "scheduled", in: line)
                batchRequests.append(
                    BatchTaskMutationRequest(
                        task: task,
                        updatedLine: line,
                        isCompletedCheckbox: false,
                        explicitStatus: .scheduled,
                        effectiveStatus: .scheduled,
                        scheduledDate: newDate,
                        scheduledTimeWindow: task.scheduledTimeWindow,
                        scheduledTimeBlock: task.scheduledTimeBlock,
                        rolledCount: task.rolledCount,
                        isRolled: task.isRolled
                    )
                )
            }
        }

        if !batchRequests.isEmpty {
            workspaceStore.applyBatch(batchRequests)
        }
        dismiss()
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
