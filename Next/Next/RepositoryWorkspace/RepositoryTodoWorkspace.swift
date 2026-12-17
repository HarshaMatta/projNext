import NextDomain
import SwiftUI

/// Interaction state belongs to this window; repository data/refresh are shared by the App session.
struct RepositoryTodoWorkspace: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let showLocalActions: () -> Void
    var openQuickPlan: (() -> Void)? = nil
    let makeTime: (TaskPresentationID) -> Void
    @State private var expandedGroups: Set<String> = []
    @State private var knownGroups: Set<String> = []
    @State private var collapsedTasks: Set<TaskPresentationID> = []
    @State private var completedGroups: Set<String> = []
    @State private var draggedTask: TaskPresentationID?
    @State private var dropTarget: TaskPresentationID?
    @State private var projectDropTarget: String?
    @State private var selected: TaskPresentationID?
    @State private var editor: TaskEditorDraft?
    @State private var projectEditor: ProjectEditorDraft?
    @State private var confirmation: TaskActionConfirmation?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showSearch = false
    @State private var query = ""

    private var isCompactWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var usesInlineActionsStrip: Bool {
        #if os(macOS)
        true
        #else
        isCompactWidth
        #endif
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var displayedGroups: [TaskProjectGroupValue] {
        let groups = model.taskGroups
        guard searching else { return groups }
        let matches = Set(model.tasks.filter {
            $0.content.matchesSearch(query, projectTitle: model.projectTitle($0.content.projectId))
        }.map { $0.id.rawValue })
        return groups.compactMap { group in
            let rows = group.rows.filter { matches.contains($0.id.rawValue) }
            guard !rows.isEmpty else { return nil }
            return TaskProjectGroupValue(projectID: group.projectID, title: group.title, palette: group.palette,
                                         blockedReason: group.blockedReason, rows: rows)
        }
    }

    var body: some View {
        let plannable = Set(model.sessionTaskChoices.map(\.id.rawValue))
        let groups = displayedGroups
        VStack(spacing: 12) {
            if usesInlineActionsStrip && !showSearch {
                HStack(spacing: 8) {
                    Button {
                        showSearch = true
                        searchFocused = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .medium))
                            Text("Search tasks")
                                .font(.editorialSans(13))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color.inkMuted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.line)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workspace-search-button")

                    #if os(macOS)
                    Button {
                        editor = model.beginTaskEditor()
                    } label: {
                        Label("Add task", systemImage: "plus")
                            .font(.editorialSans(12, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(model.isBusy || model.requiresReload)
                    .accessibilityIdentifier("add-task")
                    #endif

                    Button {
                        projectEditor = model.beginProjectEditor()
                    } label: {
                        Label("New project", systemImage: "folder.badge.plus")
                            .font(.editorialSans(12, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isBusy || model.requiresReload)
                    .accessibilityIdentifier("add-project")
                }
            }
            if showSearch {
                HStack {
                    TextField("Search tickets and projects", text: $query).textFieldStyle(.roundedBorder)
                        .focused($searchFocused).accessibilityIdentifier("workspace-task-search")
                    Button("Clear") { query = ""; showSearch = false; listFocused = true }
                }
                if searching { Text("Clear search to reorder tasks.").font(.caption).foregroundStyle(Color.inkSecondary) }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(groups) { group in projectGroup(group, plannable: plannable) }
                        if searching && groups.isEmpty { Text("No matching tasks").foregroundStyle(Color.inkSecondary).padding(16) }
                    }.padding(.vertical, 8)
                }
                .accessibilityIdentifier("task-list")
                .scrollDismissesKeyboard(.interactively)
                .modifier(TaskWorkspaceKeyboard(focus: $listFocused, navigate: navigate, edit: editSelection, complete: completeSelection, delete: deleteSelection, reorder: reorderSelection, escape: { selected = nil }))
                .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
            }
            if !isCompactWidth {
                BottomQuickCaptureBar { editor = model.beginTaskEditor() }.disabled(model.isBusy || model.requiresReload).accessibilityIdentifier("add-task")
            }
            HStack {
                Text(searching ? "\(groups.reduce(0) { $0 + $1.rows.count }) results" : "\(model.tasks.count) tasks")
                    .font(.organicMono(11)).foregroundStyle(Color.inkMuted)
                Spacer()
                Text("Inbox default")
                    .font(.organicMono(11)).foregroundStyle(Color.inkMuted)
            }
            .padding(.bottom, isCompactWidth ? 82 : 0)
        }
        #if os(macOS)
        .focusedSceneValue(\.repositoryCommands, commandActions)
        #endif
        .background(Color.canvas)
        .toolbar {
            if !usesInlineActionsStrip {
                Button { showSearch = true; searchFocused = true } label: { Label("Search tasks", systemImage: "magnifyingglass") }
                    .accessibilityIdentifier("workspace-search-button")
                Button { editor = model.beginTaskEditor() } label: { Label("Capture task", systemImage: "plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(model.isBusy || model.requiresReload).accessibilityIdentifier("capture-shortcut")
                Button { projectEditor = model.beginProjectEditor() } label: { Label("New project", systemImage: "folder.badge.plus") }
                    .disabled(model.isBusy || model.requiresReload).accessibilityIdentifier("add-project")
            }
            #if os(macOS)
            Button("Move selected up") { reorderSelection(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option]).disabled(selected == nil || model.isBusy || searching)
            Button("Move selected down") { reorderSelection(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option]).disabled(selected == nil || model.isBusy || searching)
            #endif
        }
        .sheet(item: $editor, onDismiss: { listFocused = true }) { value in
            TaskEditorSheet(draft: value, projects: model.projectChoices(forCapture: value.taskID == nil), parents: model.parentChoices, busy: model.isBusy, error: model.errorMessage,
                            save: model.saveTaskEditor, confirm: model.confirmAction, discardReview: model.discardAction, cancel: model.discardEditor)
        }
        .sheet(item: $projectEditor, onDismiss: { listFocused = true }) { value in
            ProjectEditorSheet(draft: value, busy: model.isBusy, error: model.errorMessage, save: model.saveProjectEditor,
                               delete: model.prepareProjectDeletion, confirm: model.confirmAction, discardReview: model.discardAction, cancel: model.discardEditor)
        }
        .sheet(item: $confirmation, onDismiss: { listFocused = true }) { value in
            TaskActionReviewSheet(value: value, busy: model.isBusy, error: model.errorMessage, confirm: { await model.confirmAction(value.id) }, cancel: { model.discardAction(value.id) })
        }
        .onAppear { syncGroups(); listFocused = true }
        .onChange(of: query) { _, _ in selected = nil }
        .onChange(of: model.taskGroups.map(\.id)) { _, _ in syncGroups() }
    }
    #if os(macOS)
    private var commandActions: RepositoryCommandActions {
        let edit: (() -> Void)? = selected == nil ? nil : { editSelection() }
        let toggle: (() -> Void)? = selected == nil ? nil : { completeSelection() }
        return RepositoryCommandActions(
            capture: { editor = model.beginTaskEditor() },
            edit: edit,
            toggle: toggle,
            undo: model.undoController.canUndo ? { Task { await model.performUndo() } } : nil,
            quickPlan: openQuickPlan
        )
    }
    #endif
    private func syncGroups() {
        let current = Set(model.taskGroups.map(\.id)); expandedGroups.formUnion(current.subtracting(knownGroups)); knownGroups = current
    }
    private func outline(_ group: TaskProjectGroupValue) -> [TaskOutlineRow] {
        let ids = Set(group.rows.map(\.id)); var result: [TaskOutlineRow] = [], visited = Set<TaskPresentationID>()
        let childrenByParent = Dictionary(grouping: group.rows, by: \.parentID)
        func visit(_ row: TaskRowValue, depth: Int) {
            guard visited.insert(row.id).inserted else { return }
            let children = childrenByParent[row.id] ?? []
            result.append(TaskOutlineRow(row: row, depth: depth, childCount: children.count))
            if searching || !collapsedTasks.contains(row.id) { for child in children { visit(child, depth: depth + 1) } }
        }
        for row in group.rows where row.parentID == nil || !ids.contains(row.parentID!) { visit(row, depth: 0) }
        return result
    }
    @ViewBuilder private func projectGroup(_ group: TaskProjectGroupValue, plannable: Set<String>) -> some View {
        VStack(spacing: 8) {
            HStack {
                Button { if !expandedGroups.insert(group.id).inserted { expandedGroups.remove(group.id) } } label: {
                    HStack { Image(systemName: expandedGroups.contains(group.id) ? "chevron.down" : "chevron.right").foregroundStyle(Color.inkSecondary); TaskProjectHeading(title: group.title, count: group.rows.count, palette: group.palette) }
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(searching).accessibilityIdentifier("project-expand-\(group.id)")
                    .accessibilityValue(searching || expandedGroups.contains(group.id) ? "Expanded" : "Collapsed")
                if let id = group.projectID, let projectID = try? DomainID(id.rawValue) {
                    NavigationLink(value: projectID) {
                        Image(systemName: "arrow.up.right.square").foregroundStyle(Color.inkPrimary).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Open \(group.title)")
                    .accessibilityIdentifier("open-project-\(id.rawValue)")
                    Button { projectEditor = model.beginProjectEditor(id) } label: { Image(systemName: "ellipsis").foregroundStyle(Color.inkSecondary).frame(width: 44, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel("Manage \(group.title)").accessibilityIdentifier("manage-project-\(id.rawValue)")
                }
            }
            .background(projectDropTarget == group.id ? Color.surfaceAccentSelected : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .dropDestination(for: String.self) { items, _ in
                projectDropTarget = nil
                guard !searching, model.projectChoices.first(where: { $0.id == (group.projectID?.rawValue ?? "") })?.enabled == true, let id = items.first else { return false }
                Task { confirmation = await model.prepareMove(id, project: group.projectID) }; return true
            } isTargeted: { targeted in
                projectDropTarget = targeted && !searching && model.projectChoices.first(where: { $0.id == (group.projectID?.rawValue ?? "") })?.enabled == true ? group.id : nil
            }
            if let reason = group.blockedReason {
                Text(reason).font(.caption).foregroundStyle(Color.inkSecondary).accessibilityIdentifier("project-blocked-\(group.id)")
            }
            if searching {
                ForEach(outline(group)) { row in taskRow(row, group: group, plannable: plannable) }
            } else if expandedGroups.contains(group.id) {
                let rows = outline(group)
                if group.rows.isEmpty { Text("No tasks yet").font(.editorialSans(13)).foregroundStyle(Color.inkMuted).padding(12) }
                ForEach(rows.filter { !$0.row.completed }) { row in taskRow(row, group: group, plannable: plannable) }
                if group.rows.contains(where: \.completed) {
                    DisclosureGroup("Completed (\(group.rows.filter(\.completed).count))", isExpanded: Binding(get: { completedGroups.contains(group.id) }, set: { if $0 { completedGroups.insert(group.id) } else { completedGroups.remove(group.id) } })) {
                        ForEach(rows.filter { $0.row.completed }) { row in taskRow(row, group: group, plannable: plannable) }
                    }.font(.editorialSans(13)).accessibilityIdentifier("completed-\(group.id)")
                }
            }
        }.padding(10).paperCardStyle()
    }
    private func taskRow(_ item: TaskOutlineRow, group: TaskProjectGroupValue, plannable: Set<String>) -> some View {
        PresentedTaskRow(value: item.row, depth: item.depth, childCount: item.childCount, expanded: !collapsedTasks.contains(item.id), selected: selected == item.id,
                         busy: model.isBusy, reorderingEnabled: !searching, showProjectTitle: searching, palette: group.palette,
                         select: { selected = item.id; listFocused = true }, edit: { selected = item.id; editor = model.beginTaskEditor(item.id) },
                         toggle: { Task { await model.togglePresented(item.id) } },
                         makeTime: plannable.contains(item.id.rawValue) && !item.row.completed ? { makeTime(item.id) } : nil,
                         expand: { if !collapsedTasks.insert(item.id).inserted { collapsedTasks.remove(item.id) } },
                         reorder: { offset in guard !searching else { return }; selected = item.id; Task { confirmation = await model.prepareReorder(item.id, offset: offset) } },
                         delete: { subtree in selected = item.id; Task { confirmation = await model.prepareTaskDeletion(item.id, subtree: subtree) } })
            .id(item.id)
            .modifier(TaskDragSource(id: item.id.rawValue, title: item.row.title, enabled: !searching && model.canDragTask(item.id), start: { draggedTask = item.id }, end: { draggedTask = nil; dropTarget = nil; projectDropTarget = nil }))
            .overlay(alignment: .top) {
                if dropTarget == item.id && model.canDropSibling(draggedTask, before: item.id) { Rectangle().fill(Color.selectionAccent).frame(height: 3).accessibilityHidden(true) }
            }
            .dropDestination(for: String.self) { items, _ in
                dropTarget = nil
                guard !searching, let source = items.first else { return false }; Task { confirmation = await model.prepareDrop(source, before: item.id) }; return true
            } isTargeted: { targeted in dropTarget = targeted && !searching ? item.id : nil }
    }
    private var navigable: [TaskOutlineRow] {
        displayedGroups.filter { searching || expandedGroups.contains($0.id) }.flatMap { group in
            outline(group).filter { searching || !$0.row.completed || completedGroups.contains(group.id) }
        }
    }
    private func navigate(_ delta: Int) {
        let rows = navigable; guard !rows.isEmpty else { return }
        let index = selected.flatMap { id in rows.firstIndex { $0.id == id } } ?? (delta > 0 ? -1 : rows.count)
        selected = rows[min(max(index + delta, 0), rows.count - 1)].id
    }
    private func editSelection() { if let selected { editor = model.beginTaskEditor(selected) } }
    private func completeSelection() { if let selected { Task { await model.togglePresented(selected) } } }
    private func deleteSelection() { if let selected { Task { confirmation = await model.prepareTaskDeletion(selected, subtree: false) } } }
    private func reorderSelection(_ offset: Int) { if !searching, let selected { Task { confirmation = await model.prepareReorder(selected, offset: offset) } } }
}

private struct TaskDragSource: ViewModifier {
    let id: String, title: String
    let enabled: Bool
    let start: () -> Void, end: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            HStack(spacing: 0) {
                content
                Image(systemName: "line.3.horizontal").foregroundStyle(Color.inkMuted).frame(width: 44, height: 44)
                    .contentShape(Rectangle()).accessibilityLabel("Drag \(title) to reorder or move")
                    .accessibilityIdentifier("task-drag-\(id)")
                    .draggable(id) { Text(title).padding(12).paperCardStyle().onAppear(perform: start).onDisappear(perform: end) }
            }
        } else { content }
    }
}

private struct TaskWorkspaceKeyboard: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let navigate: (Int) -> Void, edit: () -> Void, complete: () -> Void, delete: () -> Void, reorder: (Int) -> Void, escape: () -> Void
    func body(content: Content) -> some View {
        #if os(macOS)
        content.focusable().focused(focus).onMoveCommand { direction in if direction == .down { navigate(1) }; if direction == .up { navigate(-1) } }
            .onKeyPress(.return) { edit(); return .handled }
            .onKeyPress(.space) { complete(); return .handled }
            .onDeleteCommand(perform: delete).onExitCommand(perform: escape)
        #else
        content
        #endif
    }
}
