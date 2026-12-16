import SwiftUI

struct TaskProjectHeading: View {
    let title: String, count: Int
    let palette: String?
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title3) private var headingSize = 20.0
    var body: some View {
        let selectedPalette = ProjectPalette(rawValue: palette ?? "") ?? .none
        let color = PaperTheme.color(for: selectedPalette, isLight: colorScheme != .dark)
        HStack {
            Text(title).font(.literarySerif(headingSize, weight: .semibold)).foregroundStyle(selectedPalette == .none ? Color.inkPrimary : color)
            Spacer()
            Text("\(count)").font(.organicMono(11, weight: .medium)).foregroundStyle(selectedPalette == .none ? Color.inkMuted : color)
        }
    }
}

struct PresentedTaskRow: View {
    let value: TaskRowValue
    let depth: Int, childCount: Int
    let expanded: Bool, selected: Bool, busy: Bool
    var reorderingEnabled = true
    var showProjectTitle = false
    let palette: String?
    let select: () -> Void, edit: () -> Void, toggle: () -> Void
    let makeTime: (() -> Void)?
    let expand: () -> Void
    let reorder: (Int) -> Void, delete: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .body) private var titleSize = 16.0
    @ScaledMetric(relativeTo: .caption) private var detailSize = 12.0

    private var showsSeparatePencilButton: Bool {
        #if os(iOS)
        return horizontalSizeClass != .compact
        #else
        return true
        #endif
    }
    var body: some View {
        let color = PaperTheme.color(for: ProjectPalette(rawValue: palette ?? "") ?? .slate, isLight: colorScheme != .dark)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 2) {
                if childCount > 0 {
                    Button(action: expand) { Image(systemName: expanded ? "chevron.down" : "chevron.right").foregroundStyle(Color.inkSecondary).frame(width: 28, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel(expanded ? "Collapse subtasks" : "Expand subtasks")
                        .accessibilityValue("\(childCount) subtasks").accessibilityIdentifier("expand-\(value.id.rawValue)")
                }
                TactileTaskRow(isCompleted: value.completed, completionEnabled: !busy && value.blockedReason == nil && value.recurrence == nil,
                               completionIdentifier: "toggle-\(value.id.rawValue)", projectColor: color, checkmarkInk: Color.canvas) {
                    Button {
                        select()
                        #if os(iOS)
                        edit()
                        #endif
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(value.title).font(.editorialSans(titleSize, weight: .medium)).foregroundStyle(Color.inkPrimary)
                                .accessibilityIdentifier("task-title-\(value.id.rawValue)")
                            if !value.description.isEmpty { Text(value.description).font(.editorialSans(detailSize)).foregroundStyle(Color.inkSecondary).lineLimit(2).accessibilityIdentifier("task-description-\(value.id.rawValue)") }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                    }.buttonStyle(.plain)
                    .modifier(CompactEditIdentifierModifier(enabled: !showsSeparatePencilButton, identifier: "edit-\(value.id.rawValue)"))
                } trailing: {
                    if showsSeparatePencilButton {
                        Button(action: edit) { Image(systemName: "pencil").foregroundStyle(Color.inkSecondary).frame(width: 34, height: 34) }
                            .buttonStyle(.plain).accessibilityLabel("Edit \(value.title)").accessibilityIdentifier("edit-\(value.id.rawValue)")
                    }
                    overflowMenu
                } updateModelCompletion: { select(); toggle() }
            }
            let hasMeta = showProjectTitle || value.effort != nil || childCount > 0 || value.deadline != nil
            if hasMeta {
                HStack(spacing: 6) {
                    if showProjectTitle {
                        Text(value.projectTitle)
                            .foregroundStyle(Color.inkMuted)
                            .accessibilityIdentifier("task-project-\(value.id.rawValue)")
                    }
                    if let effort = value.effort {
                        if showProjectTitle { Text("·").foregroundStyle(Color.inkSubtle) }
                        Text(effort).foregroundStyle(Color.inkMuted)
                    }
                    if childCount > 0 {
                        if showProjectTitle || value.effort != nil { Text("·").foregroundStyle(Color.inkSubtle) }
                        Text("\(childCount) subtask\(childCount == 1 ? "" : "s")").foregroundStyle(Color.inkMuted)
                    }
                    if let deadline = value.deadline {
                        if showProjectTitle || value.effort != nil || childCount > 0 { Text("·").foregroundStyle(Color.inkSubtle) }
                        Text(deadline)
                            .foregroundStyle(value.isOverdue && !value.completed ? Color.warning : Color.inkMuted)
                    }
                }
                .font(.organicMono(11, weight: .medium))
            }
            if value.recurrence != nil { Label("Recurring · completion unavailable", systemImage: "repeat").font(.caption).foregroundStyle(Color.inkSecondary) }
            if let reason = value.blockedReason { Text(reason).font(.caption).foregroundStyle(Color.inkSecondary).accessibilityIdentifier("task-blocked-\(value.id.rawValue)") }
        }
        .padding(.leading, CGFloat(min(depth, 12)) * 18 + 8).padding(.trailing, 8).padding(.vertical, 8)
        .background(selected ? Color.surfaceMuted : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle()).onTapGesture { select() }
        .accessibilityElement(children: .contain)
        .accessibilityValue([value.completed ? "Completed" : "Open", value.blockedReason ?? "Editable", selected ? "Selected" : "Unselected", "Level \(depth + 1)"].joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Move up") { reorder(-1) }
        .accessibilityAction(named: "Move down") { reorder(1) }
        .accessibilityAction(named: "Delete task only") { delete(false) }
        .contextMenu {
            Button("Edit task", action: edit)
            if let makeTime { Button("Make time", action: makeTime).disabled(busy) }
            Button("Move up") { reorder(-1) }.disabled(!reorderingEnabled).disabled(busy || value.blockedReason != nil)
            Button("Move down") { reorder(1) }.disabled(!reorderingEnabled).disabled(busy || value.blockedReason != nil)
            Divider()
            Button("Delete task only…", role: .destructive) { delete(false) }.disabled(busy || value.blockedReason != nil)
            Button("Delete with subtasks…", role: .destructive) { delete(true) }.disabled(busy || value.blockedReason != nil)
        }
    }

    private var overflowMenu: some View {
        let menu = Menu {
            Button("Edit task", systemImage: "pencil", action: edit)
            if let makeTime { Button("Make time", systemImage: "calendar.badge.plus", action: makeTime) }
            Group {
                Button("Move up") { reorder(-1) }.disabled(!reorderingEnabled)
                Button("Move down") { reorder(1) }.disabled(!reorderingEnabled)
                Divider()
                Button("Delete task only…", role: .destructive) { delete(false) }
                Button("Delete with subtasks…", role: .destructive) { delete(true) }
            }.disabled(value.blockedReason != nil)
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(Color.inkSecondary)
                .frame(width: showsSeparatePencilButton ? 34 : 36, height: 36)
        }
        .disabled(busy || (value.blockedReason != nil && makeTime == nil))
        .accessibilityLabel("Actions for \(value.title)")
        .accessibilityIdentifier("task-actions-\(value.id.rawValue)")

        #if os(macOS)
        return menu
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        #else
        return menu
        #endif
    }
}

struct TaskActionReviewSheet: View {
    let value: TaskActionConfirmation
    let busy: Bool, error: String?
    let confirm: () async -> Bool, cancel: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Review local changes") {
                    Text("\(value.taskCount) task\(value.taskCount == 1 ? "" : "s") affected · \(value.projectCount) project\(value.projectCount == 1 ? "" : "s") affected · \(value.sessionCount) session\(value.sessionCount == 1 ? "" : "s") affected")
                        .accessibilityIdentifier("action-counts")
                    Text("This action stays pending. Cancel the saved group in Local actions to reveal current data.").font(.caption)
                }
                Section("All affected records") {
                    ForEach(Array(value.effects.enumerated()), id: \.offset) { _, effect in Text(effect).font(.callout) }
                }
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("action-error") }
            }
            .navigationTitle(value.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel(); dismiss() }.disabled(busy).keyboardShortcut(.cancelAction) }
                ToolbarItem(placement: .confirmationAction) { Button("Confirm local action") { Task { if await confirm() { dismiss() } } }
                    .disabled(busy).keyboardShortcut(.defaultAction).accessibilityIdentifier("confirm-local-action") }
            }
        }.frame(minWidth: 320, idealWidth: 540, minHeight: 380).interactiveDismissDisabled(busy)
    }
}

struct TaskEditorSheet: View {
    @State var draft: TaskEditorDraft
    let projects: [TaskChoiceValue]
    let parents: (TaskEditorDraft) -> [TaskChoiceValue]
    let busy: Bool, error: String?
    let save: (TaskEditorDraft) async -> TaskEditorSaveResult
    let confirm: (UUID) async -> Bool, discardReview: (UUID) -> Void, cancel: (UUID) -> Void
    @State private var review: TaskActionConfirmation?
    @State private var showDetails = false
    private var expanded: Bool { draft.taskID != nil || showDetails }
    private var deadlineKind: Binding<String> {
        Binding(get: { draft.values.deadlineKind }, set: { kind in
            guard kind != draft.values.deadlineKind else { return }
            let date = draft.values.deadlineDate(in: .current) ?? Date().addingTimeInterval(kind == "instant" ? 3600 : 0)
            draft.values.setDeadline(date, kind: kind, in: .current)
        })
    }
    private var deadlineDate: Binding<Date> {
        Binding(get: { draft.values.deadlineDate(in: .current) ?? Date() }, set: { date in
            draft.values.setDeadline(date, kind: draft.values.deadlineKind, in: .current)
        })
    }
    private enum Input: Hashable { case title, description, effort, tags, links }
    @FocusState private var focusedInput: Input?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Task") {
                    HStack(alignment: .top) {
                        TextField("Title", text: $draft.values.title).focused($focusedInput, equals: .title).accessibilityIdentifier("task-editor-title")
                        EditorFieldClearButton(label: "Clear title", identifier: "task-editor-clear-title", empty: draft.values.title.isEmpty) { draft.values.title = "" }
                    }.filledEditorCaption("Title", filled: !draft.values.title.isEmpty)
                    TaskChoiceMenu(title: "Project", selection: $draft.values.projectID, choices: projects, identifier: "task-editor-project")
                    if !expanded {
                        Button("Add deadline, effort or details") { showDetails = true }
                            .accessibilityIdentifier("task-editor-details")
                    } else {
                        HStack(alignment: .top) {
                            TextField("Markdown description", text: $draft.values.description, axis: .vertical).focused($focusedInput, equals: .description).lineLimit(3...8).accessibilityIdentifier("task-editor-description")
                            EditorFieldClearButton(label: "Clear Markdown description", identifier: "task-editor-clear-description", empty: draft.values.description.isEmpty) { draft.values.description = "" }
                        }.filledEditorCaption("Markdown description", filled: !draft.values.description.isEmpty)
                        TaskChoiceMenu(title: "Parent", selection: $draft.values.parentID, choices: parents(draft), identifier: "task-editor-parent")
                            .disabled(draft.taskID != nil && draft.values.projectID != draft.original.projectID)
                        if draft.taskID != nil && draft.values.projectID != draft.original.projectID { Text("Moving projects places the selected subtree at the project root.").font(.caption) }
                    }
                }.disabled(busy || draft.readOnlyReason != nil)
                if expanded {
                    Section("Deadline") {
                        Picker("Due", selection: deadlineKind) {
                            Text("No deadline").tag("none")
                            Text("Date only").tag("date")
                            Text("Date and time").tag("instant")
                        }.accessibilityIdentifier("task-editor-deadline-kind")
                        if draft.values.deadlineKind != "none" {
                            DatePicker("Deadline", selection: deadlineDate,
                                displayedComponents: draft.values.deadlineKind == "date" ? [.date] : [.date, .hourAndMinute])
                                .accessibilityIdentifier("task-editor-deadline")
                            if draft.values.deadlineKind == "instant" {
                                Text("Local time · \(TimeZone.current.identifier)").font(.caption)
                            }
                        }
                    }.disabled(busy || draft.readOnlyReason != nil)
                    Section("Details") {
                        Picker("Priority", selection: $draft.values.priority) {
                            Text("None").tag(""); ForEach(["P1", "P2", "P3", "P4"], id: \.self) { Text($0).tag($0) }
                        }.accessibilityIdentifier("task-editor-priority")
                        HStack(alignment: .top) {
                            TextField("Minutes or duration (45, 1h 30m)", text: $draft.values.estimate).focused($focusedInput, equals: .effort).accessibilityIdentifier("task-editor-effort")
                            EditorFieldClearButton(label: "Clear estimated effort", identifier: "task-editor-clear-effort", empty: draft.values.estimate.isEmpty) { draft.values.estimate = "" }
                        }.filledEditorCaption("Estimated effort", filled: !draft.values.estimate.isEmpty)
                        HStack(alignment: .top) {
                            TextField("Tags · one per line", text: $draft.values.tags, axis: .vertical).focused($focusedInput, equals: .tags).literalTaskInput().lineLimit(1...4).accessibilityIdentifier("task-editor-tags")
                            EditorFieldClearButton(label: "Clear tags", identifier: "task-editor-clear-tags", empty: draft.values.tags.isEmpty) { draft.values.tags = "" }
                        }.filledEditorCaption("Tags · one per line", filled: !draft.values.tags.isEmpty)
                        HStack(alignment: .top) {
                            TextField("Links · one URL per line", text: $draft.values.links, axis: .vertical).focused($focusedInput, equals: .links).literalTaskInput().lineLimit(1...4).accessibilityIdentifier("task-editor-links")
                            EditorFieldClearButton(label: "Clear links", identifier: "task-editor-clear-links", empty: draft.values.links.isEmpty) { draft.values.links = "" }
                        }.filledEditorCaption("Links · one URL per line", filled: !draft.values.links.isEmpty)
                    }.disabled(busy || draft.readOnlyReason != nil)
                }
                if draft.taskID != nil {
                    Section("Recorded effort · read only") { Text(draft.recordedEffort).accessibilityIdentifier("task-recorded-effort") }
                }
                if let recurrence = draft.recurrence { Section("Recurrence · read only") { Text(recurrence); Text("Recurring completion is unavailable. Recurrence and work sessions are read only.") } }
                if !draft.sessions.isEmpty { Section("Work sessions · read only") { ForEach(draft.sessions, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } } }
                if let reason = draft.readOnlyReason { Text(reason).accessibilityIdentifier("editor-read-only") }
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("editor-error") }
                if expanded { Text("Changes are saved locally until sync.").font(.caption) }
            }.formStyle(.grouped).scrollDismissesKeyboard(.interactively).accessibilityIdentifier("task-editor-form")
            .navigationTitle(draft.taskID == nil ? "Add task" : "Edit task")
            .toolbar {
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focusedInput = nil }.accessibilityIdentifier("task-editor-keyboard-done") }
                #endif
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel(draft.id); dismiss() }.keyboardShortcut(.cancelAction).disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { switch await save(draft) { case .saved: dismiss(); case let .review(value): review = value; case .failed: break } }
                    }.keyboardShortcut(.defaultAction).disabled(busy || draft.readOnlyReason != nil || draft.values.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("task-editor-save")
                }
            }
        }
        .onChange(of: draft.values.projectID) { _, _ in draft.values.parentID = "" }
        .onAppear { focusedInput = .title }
        .onDisappear { cancel(draft.id) }
        .frame(minWidth: 320, idealWidth: 560, minHeight: 480, idealHeight: 700).interactiveDismissDisabled(busy)
        .sheet(item: $review) { value in
            TaskActionReviewSheet(value: value, busy: busy, error: error, confirm: {
                let success = await confirm(value.id); if success { dismiss() }; return success
            }, cancel: { discardReview(value.id) })
        }
    }
}

/// Explicit clearing is useful for multiline/Unicode input and accessible without
/// text-selection gestures. The containing form applies busy/read-only eligibility.
private struct EditorFieldClearButton: View {
    let label: String, identifier: String
    let empty: Bool
    let clear: () -> Void
    var body: some View {
        Button(action: clear) { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).disabled(empty)
            .accessibilityLabel(label).accessibilityIdentifier(identifier)
    }
}

private struct TaskChoiceMenu: View {
    let title: String
    @Binding var selection: String
    let choices: [TaskChoiceValue]
    let identifier: String
    var body: some View {
        Menu {
            ForEach(choices) { choice in
                Button { selection = choice.id } label: {
                    if selection == choice.id { Label(choice.title, systemImage: "checkmark") }
                    else { Text(choice.title) }
                }.disabled(!choice.enabled)
            }
        } label: {
            HStack { Text(title).foregroundStyle(.primary); Spacer(); Text(choices.first { $0.id == selection }?.title ?? "Unavailable").foregroundStyle(.secondary); Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary) }
                .frame(minHeight: 44)
        }.accessibilityIdentifier(identifier).accessibilityLabel(title).accessibilityValue(choices.first { $0.id == selection }?.title ?? "Unavailable")
    }
}

struct ProjectEditorSheet: View {
    @State var draft: ProjectEditorDraft
    let busy: Bool, error: String?
    let save: (ProjectEditorDraft) async -> Bool
    let delete: (TaskPresentationID, Bool) async -> TaskActionConfirmation?
    let confirm: (UUID) async -> Bool, discardReview: (UUID) -> Void, cancel: (UUID) -> Void
    @State private var review: TaskActionConfirmation?
    private enum Input: Hashable { case title, notes }
    @FocusState private var focusedInput: Input?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Project") {
                    HStack(alignment: .top) {
                        TextField("Project title", text: $draft.title).focused($focusedInput, equals: .title).accessibilityIdentifier("project-editor-title")
                        EditorFieldClearButton(label: "Clear project title", identifier: "project-editor-clear-title", empty: draft.title.isEmpty) { draft.title = "" }
                    }.filledEditorCaption("Project title", filled: !draft.title.isEmpty)
                    HStack(alignment: .top) {
                        TextField("Project notes · Markdown", text: $draft.notes, axis: .vertical).focused($focusedInput, equals: .notes).lineLimit(3...8).accessibilityIdentifier("project-editor-notes")
                        EditorFieldClearButton(label: "Clear project notes", identifier: "project-editor-clear-notes", empty: draft.notes.isEmpty) { draft.notes = "" }
                    }.filledEditorCaption("Project notes · Markdown", filled: !draft.notes.isEmpty)
                    Picker("Palette", selection: $draft.palette) {
                        Text("None").tag("")
                        ForEach(ProjectPalette.allCases.filter { $0 != .none }, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                    }.accessibilityIdentifier("project-editor-palette")
                }.disabled(busy || draft.readOnlyReason != nil)
                if let id = draft.projectID {
                    Section("Delete project · explicit disposition") {
                        Button("Move tasks to Inbox…", role: .destructive) { Task { review = await delete(id, false) } }.accessibilityIdentifier("project-delete-inbox")
                        Button("Trash tasks and sessions…", role: .destructive) { Task { review = await delete(id, true) } }.accessibilityIdentifier("project-delete-trash")
                    }.disabled(busy || draft.readOnlyReason != nil)
                }
                if let reason = draft.readOnlyReason { Text(reason) }
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("project-editor-error") }
            }.formStyle(.grouped).scrollDismissesKeyboard(.interactively).accessibilityIdentifier("project-editor-form").navigationTitle(draft.projectID == nil ? "New project" : "Manage project")
            .toolbar {
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focusedInput = nil }.accessibilityIdentifier("project-editor-keyboard-done") }
                #endif
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel(draft.id); dismiss() }.keyboardShortcut(.cancelAction).disabled(busy) }
                ToolbarItem(placement: .confirmationAction) { Button("Save project") { Task { if await save(draft) { dismiss() } } }
                    .keyboardShortcut(.defaultAction).disabled(busy || draft.readOnlyReason != nil || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("project-editor-save") }
            }
        }.frame(minWidth: 320, idealWidth: 540, minHeight: 420).interactiveDismissDisabled(busy)
        .onDisappear { cancel(draft.id) }
        .sheet(item: $review) { value in
            TaskActionReviewSheet(value: value, busy: busy, error: error, confirm: { let success = await confirm(value.id); if success { dismiss() }; return success }, cancel: { discardReview(value.id) })
        }
    }
}

private extension View {
    @ViewBuilder func filledEditorCaption(_ label: String, filled: Bool) -> some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 4) {
            if filled { Text(label).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true).allowsHitTesting(false) }
            self
        }
        #else
        self
        #endif
    }
    @ViewBuilder func literalTaskInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}

/// The proposal is immutable. Current cache content is labelled separately, including
/// records hidden by a pending local deletion or exposed again after a conflict.
struct TaskActionInspectionDetails: View {
    let value: TaskActionInspectionValue
    var body: some View {
        Text("Captured versions identify the reviewed base. Original content was not archived by this action; the content below is the current base cache.")
            .font(.caption).fixedSize(horizontal: false, vertical: true)
        ForEach(value.records) { record in
            DisclosureGroup(record.title) {
                Text(record.id.rawValue).font(.caption)
                Text(record.effect).font(.caption)
                Text("Captured confirmed revision: \(record.capturedConfirmedRevision.map(String.init) ?? "not captured") · captured local version: \(record.capturedLocalVersion.map(String.init) ?? "not captured")").font(.caption)
                Text("Immutable proposed patch").font(.caption.bold())
                Text(verbatim: record.proposedPatch).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("action-proposal-\(record.id.rawValue)")
                Text("Current base cache · confirmed content and local draft; no action overlay").font(.caption.bold())
                Text(verbatim: record.currentBase).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("action-current-base-\(record.id.rawValue)")
            }
        }
        DisclosureGroup("Immutable stored action payload") {
            Text(verbatim: value.immutablePayload).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }
}

private struct CompactEditIdentifierModifier: ViewModifier {
    let enabled: Bool
    let identifier: String
    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}
