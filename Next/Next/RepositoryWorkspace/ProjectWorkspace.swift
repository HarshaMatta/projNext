import SwiftUI
import NextDomain

struct ProjectWorkspace: View {
    enum Layout: String, CaseIterable { case linear = "Linear", timeline = "Timeline" }
    enum Sort: String, CaseIterable { case manual = "Manual", deadline = "Deadline", priority = "Priority", effort = "Estimate", status = "Status" }
    enum PriorityFilter: String, CaseIterable {
        case all = "All priorities", urgent = "Urgent", high = "High", medium = "Medium", low = "Low", none = "None"

        func includes(_ priority: Priority?) -> Bool {
            switch self {
            case .all: true
            case .urgent: priority == .p1
            case .high: priority == .p2
            case .medium: priority == .p3
            case .low: priority == .p4
            case .none: priority == nil
            }
        }
    }
    enum Sheet: Identifiable {
        case editTask(TaskEditorDraft), editProject(ProjectEditorDraft), review(TaskActionConfirmation)
        case dates(ProjectProjection), planning(TaskProjection), session(WorkspaceSessionDraft), planner(DomainID?, SessionMove?)
        case complete(ProjectWorkProjection.Ticket)

        var id: String {
            switch self {
            case let .editTask(draft): draft.id.uuidString
            case let .editProject(draft): draft.id.uuidString
            case let .review(value): value.id.uuidString
            case let .dates(project): "dates-" + project.id.rawValue
            case let .planning(task): "planning-" + task.id.rawValue
            case let .session(draft): draft.id.uuidString
            case let .planner(taskID, _): "planner-" + (taskID?.rawValue ?? "project")
            case let .complete(ticket): "complete-" + ticket.id.rawValue
            }
        }
    }

    @ObservedObject var model: RepositoryWorkspaceModel
    let projectID: DomainID
    @Environment(\.timeZone) private var timeZone
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage private var layout: Layout
    @State private var selected: DomainID?
    @State private var query = ""
    @State private var sort = Sort.manual
    @State private var stateFilter: WorkState?
    @State private var priorityFilter = PriorityFilter.all
    @State private var unscheduled = false
    @State private var creation = ""
    @State private var showCompleted = false
    @State private var sheet: Sheet?
    @State private var timelineStart = Date()
    @State private var validation: String?
    #if os(macOS)
    @State private var renameDraft: TaskEditorDraft?
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool
    #endif

    init(model: RepositoryWorkspaceModel, projectID: DomainID, preferences: String = "production") {
        self.model = model
        self.projectID = projectID
        let binding = model.snapshot?.binding
        let account = binding?.subject.uuidString ?? "local"
        let workspace = binding?.workspaceId.rawValue ?? "workspace"
        _layout = AppStorage(wrappedValue: .linear, "project-view.\(preferences).\(account).\(workspace).\(projectID.rawValue)")
    }

    var body: some View {
        Group {
            if let snapshot = model.snapshot, let project = snapshot.projectProjections.first(where: { $0.id == projectID }) {
                TimelineView(.periodic(from: Date(), by: 60)) { context in
                    let tasks = snapshot.taskProjections
                    let schedule = snapshot.scheduleProjection(for: tasks)
                    let projection = ProjectWorkProjection(project: project, tasks: tasks,
                        sessions: schedule.sessions, now: context.date, zone: timeZone)
                    content(projection, overlappingSessions: schedule.overlappingSessionIDs)
                }
                .navigationTitle(project.content.title)
                .navigationBarTitleDisplayModeIfAvailable()
            } else {
                ContentUnavailableView("Project unavailable", systemImage: "folder", description: Text("It may have been removed or access may have changed."))
            }
        }
        .background(Color.canvas)
        .sheet(item: $sheet, content: sheetContent)
    }

    private var changing: Bool { model.isBusy || model.requiresReload }
    private var activeFilters: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stateFilter != nil || priorityFilter != .all || unscheduled }
    private var canReorder: Bool { sort == .manual && !activeFilters }

    private func content(_ projection: ProjectWorkProjection, overlappingSessions: Set<DomainID>) -> some View {
        let rows = visible(projection.tickets)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary(projection)
                if let validation { Text(validation).foregroundStyle(Color.red).accessibilityIdentifier("project-validation") }
                if let error = model.errorMessage { Text(error).foregroundStyle(Color.red).accessibilityIdentifier("project-save-error") }
                if model.requiresReload {
                    Button("Reload saved changes") { Task { await model.refresh() } }.disabled(model.isBusy)
                }
                if projection.tickets.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No tasks yet").font(.headline)
                        capture
                    }
                } else {
                    Picker("Project view", selection: $layout) {
                        ForEach(Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("project-view-selector")
                    controls(total: projection.tickets.count, visible: rows.count)
                    if layout == .linear {
                        capture
                        linear(rows)
                    } else {
                        ProjectTimeline(rows: rows, target: projection.project.content.planning?.target,
                            overlappingSessions: overlappingSessions, includeCalendar: model.planningPreferences?.externalCalendar == true, firstDay: $timelineStart, selection: $selected, zone: timeZone,
                            rowActions: { ticket in ticketMenu(ticket) },
                            edit: { session, shift, edge in editSession(session, shift: shift, edge: edge) })
                    }
                    if rows.isEmpty { Text("No matching tasks").foregroundStyle(Color.inkSecondary) }
                }
            }
            .padding(16)
        }
        .toolbar {
            Menu {
                Button("Edit project") { sheet = model.beginProjectEditor(.init(rawValue: projectID.rawValue)).map(Sheet.editProject) }
                Button("Project dates") { sheet = .dates(projection.project) }
                if let link = WorkspaceProjectLink.url(for: projectID) { ShareLink(item: link) { Label("Share project link", systemImage: "link") } }
            } label: { Label("Project options", systemImage: "ellipsis.circle") }
            Button { sheet = .planner(selected, nil) } label: { Label("Make Time", systemImage: "clock") }
                .disabled(changing || !model.canScheduleSessions || !projection.tickets.contains { !$0.completed })
                .accessibilityIdentifier("project-make-time")
        }
    }

    private func summary(_ work: ProjectWorkProjection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TaskProjectHeading(title: work.project.content.title, count: work.tickets.count, palette: work.project.content.palette)
            Text("\(Self.effort(work.completedSeconds)) completed").font(.title2.bold())
                .accessibilityIdentifier("project-completed-effort")
            Text("\(work.completedCount) of \(work.tickets.count) tasks done").foregroundStyle(Color.inkSecondary)
            if !work.tickets.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { effortDetails(work) }
                    if textSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) { effortDetails(work) }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 4) {
                            effortDetails(work)
                        }
                    }
                }.font(.subheadline)
            }
            if work.tickets.contains(where: { $0.disputed > 0 }) {
                Label("Bookings overlap. Disputed time is excluded from coverage.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if work.unknownCompletionCount > 0 {
                Text("\(work.unknownCompletionCount) completed without an estimate").font(.caption).foregroundStyle(Color.inkSecondary)
            }
            Button { sheet = .dates(work.project) } label: {
                let dates = work.project.content.planning
                Label([dates?.start.map { "Starts \($0.rawValue)" }, dates?.target.map { "Target \($0.rawValue)" }]
                    .compactMap { $0 }.joined(separator: " · ").nonempty ?? "Set project dates", systemImage: "calendar")
            }.buttonStyle(.borderless).accessibilityIdentifier("project-dates")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func effortDetails(_ work: ProjectWorkProjection) -> some View {
        Text("\(Self.effort(work.remainingSeconds)) remaining").accessibilityIdentifier("project-remaining")
        Text("\(Self.effort(work.coveredSeconds)) covered").accessibilityIdentifier("project-covered")
        Text("\(Self.effort(work.unallocatedSeconds)) unallocated").accessibilityIdentifier("project-unallocated")
        if work.unknownRemainingCount > 0 { Text("\(work.unknownRemainingCount) unestimated") }
    }

    private var capture: some View {
        HStack {
            TextField("New task title", text: $creation).onSubmit(addTask).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("project-quick-title")
            Button(action: addTask) { Label("Add task", systemImage: "plus") }
                .disabled(changing || creation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("project-add-task")
        }
    }

    private func addTask() {
        let title = creation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !changing, !title.isEmpty else { return }
        Task {
            if await model.add(title: title, description: "", projectID: projectID), title == creation.trimmingCharacters(in: .whitespacesAndNewlines) {
                creation = ""
            }
        }
    }

    private func controls(total: Int, visible: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search tickets", text: $query).textFieldStyle(.roundedBorder).accessibilityIdentifier("project-filter-title")
            HStack {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: { Label(sort.rawValue, systemImage: "arrow.up.arrow.down") }
                Menu {
                    Picker("Status", selection: $stateFilter) {
                        Text("All statuses").tag(nil as WorkState?)
                        ForEach(WorkState.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                    }
                    Picker("Priority", selection: $priorityFilter) {
                        ForEach(PriorityFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Unscheduled only", isOn: $unscheduled)
                    Button("Clear filters", action: clearFilters)
                } label: { Label("Filters", systemImage: "line.3.horizontal.decrease.circle") }
                Spacer()
                if activeFilters { Text("\(visible) of \(total) shown").font(.caption).foregroundStyle(Color.inkSecondary) }
            }
            if !canReorder && layout == .linear {
                Button("Restore manual order and clear filters") { clearFilters(); sort = .manual }.font(.caption)
            }
        }
    }

    private func clearFilters() { query = ""; stateFilter = nil; priorityFilter = .all; unscheduled = false }

    private func visible(_ rows: [ProjectWorkProjection.Ticket]) -> [ProjectWorkProjection.Ticket] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.enumerated().filter { _, row in
            row.task.content.matchesSearch(term, projectTitle: model.projectTitle(row.task.content.projectId))
                && (stateFilter == nil || row.task.content.ticketPlanning.state == stateFilter)
                && priorityFilter.includes(row.task.content.priority)
                && (!unscheduled || row.booked == 0)
        }.sorted { lhs, rhs in
            let a = lhs.element.task.content, b = rhs.element.task.content
            func key(_ c: TaskContent) -> Double {
                switch sort {
                case .manual: 0
                case .deadline: c.due.map { ((try? SchedulingConstraintSolverV2.deadline($0, in: timeZone)) ?? .distantFuture).timeIntervalSinceReferenceDate } ?? .infinity
                case .priority: c.priority.map { Double($0.rawValue.dropFirst()) ?? .infinity } ?? .infinity
                case .effort: c.estimateSeconds.map(Double.init) ?? .infinity
                case .status: Double(WorkState.allCases.firstIndex(of: c.ticketPlanning.state) ?? .max)
                }
            }
            let left = key(a), right = key(b)
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    private func linear(_ rows: [ProjectWorkProjection.Ticket]) -> some View {
        let done = rows.filter(\.completed)
        return LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(rows.filter { !$0.completed }, content: row)
            if !done.isEmpty {
                if stateFilter == .completed {
                    ForEach(done, content: row)
                } else {
                    DisclosureGroup("Completed (\(done.count))", isExpanded: $showCompleted) {
                        ForEach(done, content: row)
                    }
                }
            }
        }
    }

    private func row(_ ticket: ProjectWorkProjection.Ticket) -> some View {
        let task = ticket.task
        let presentation = TaskPresentationID(rawValue: ticket.id.rawValue)
        return HStack(alignment: .center, spacing: 10) {
            Button { toggle(ticket) } label: {
                Image(systemName: ticket.completed ? "checkmark.circle.fill" : "circle").font(.title3)
                    .frame(minWidth: 38, minHeight: 44)
            }.buttonStyle(.plain).disabled(changing || model.blockReason(task) != nil || task.content.recurrence != nil)
                .accessibilityLabel(ticket.completed ? "Reopen \(task.content.title)" : "Complete \(task.content.title)")
            titleControl(ticket, id: presentation)
            ticketMenu(ticket)
        }
        .padding(.horizontal, 4)
        .background(selected == ticket.id ? Color.surfaceAccentSelected : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("project-ticket-\(ticket.id.rawValue)")
        .onDrag { canReorder && model.canDragTask(presentation) ? NSItemProvider(object: ticket.id.rawValue as NSString) : NSItemProvider() }
        .dropDestination(for: String.self) { ids, _ in
            guard canReorder, let id = ids.first, model.canDropSibling(.init(rawValue: id), before: presentation) else { return false }
            Task { if let value = await model.prepareDrop(id, before: presentation) { sheet = .review(value) } }
            return true
        }
    }

    @ViewBuilder private func titleControl(_ ticket: ProjectWorkProjection.Ticket, id: TaskPresentationID) -> some View {
        #if os(macOS)
        if renameDraft?.taskID == id {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Ticket title", text: $renameText)
                    .focused($renameFocused).onSubmit(saveRename)
                    .onExitCommand(perform: cancelRename)
                    .accessibilityIdentifier("project-inline-title")
                Text(rowSubtitle(ticket)).font(.caption).foregroundStyle(Color.inkSecondary)
            }
        } else {
            titleButton(ticket, id: id)
        }
        #else
        titleButton(ticket, id: id)
        #endif
    }

    private func titleButton(_ ticket: ProjectWorkProjection.Ticket, id: TaskPresentationID) -> some View {
        Button {
            selected = ticket.id
            #if os(macOS)
            if model.blockReason(ticket.task) == nil && renameDraft == nil, let draft = model.beginTaskEditor(id) {
                renameText = draft.values.title
                renameDraft = draft
                renameFocused = true
            } else {
                sheet = model.beginTaskEditor(id).map(Sheet.editTask)
            }
            #else
            sheet = model.beginTaskEditor(id).map(Sheet.editTask)
            #endif
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(ticket.task.content.title).font(.body.weight(.medium))
                Text(rowSubtitle(ticket)).font(.caption).foregroundStyle(Color.inkSecondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain)
    }

    #if os(macOS)
    private func saveRename() {
        guard var draft = renameDraft, !changing else { return }
        let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { validation = "Enter a ticket title."; return }
        draft.values.title = title
        Task {
            if case .saved = await model.saveTaskEditor(draft) { renameDraft = nil; validation = nil }
        }
    }

    private func cancelRename() {
        if let draft = renameDraft { model.discardEditor(draft.id) }
        renameDraft = nil
        validation = nil
    }
    #endif

    private func rowSubtitle(_ ticket: ProjectWorkProjection.Ticket) -> String {
        let content = ticket.task.content
        return [content.ticketPlanning.state.label, content.priority?.label ?? "None", content.estimateSeconds.map(TaskEffort.label),
                content.due.map(RepositoryWorkspaceModel.deadlineText),
                ticket.disputed > 0 ? "Overlap" : nil, ticket.late > 0 ? (ticket.limitedByProjectTarget ? "After project target" : "After deadline") : nil,
                ticket.excess > 0 ? "\(Self.effort(ticket.excess)) excess" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func ticketMenu(_ ticket: ProjectWorkProjection.Ticket) -> some View {
        let task = ticket.task
        let id = TaskPresentationID(rawValue: ticket.id.rawValue)
        return Menu {
            Button("Edit ticket") { selected = ticket.id; sheet = model.beginTaskEditor(id).map(Sheet.editTask) }
            #if os(macOS)
            if let draft = renameDraft, draft.taskID == id {
                Button("Review latest title and keep draft") {
                    guard let fresh = model.beginTaskEditor(id), fresh.readOnlyReason == nil else { return }
                    model.discardEditor(draft.id)
                    renameDraft = fresh
                    renameFocused = true
                }
            }
            #endif
            Button(ticket.completed ? "Correct completed effort" : "Status and remaining effort") { selected = ticket.id; sheet = .planning(task) }
            Button("Add session") { selected = ticket.id; sheet = .session(WorkspaceSessionDraft(taskId: ticket.id, timeZone: timeZone)) }
                .disabled(!model.canScheduleSessions || !model.sessionTaskChoices.contains { $0.id == ticket.id })
            if !ticket.completed {
                Button("Make Time") { selected = ticket.id; sheet = .planner(ticket.id, nil) }
                    .disabled(!model.canScheduleSessions)
            }
            ForEach(ticket.sessions) { session in
                Button(sessionLabel(session)) { editSession(session, shift: 0, edge: .body) }
                if let snapshot = model.snapshot, let move = SessionMove(session, in: snapshot), !ticket.completed {
                    Button("Find another time · " + sessionLabel(session)) { sheet = .planner(ticket.id, move) }
                }
            }
            Divider()
            Button("Move up") { reorder(id, by: -1) }.disabled(!canReorder || changing)
            Button("Move down") { reorder(id, by: 1) }.disabled(!canReorder || changing)
            Button("Move to Trash", role: .destructive) {
                Task {
                    if let preview = await model.prepareTaskDeletion(id, subtree: true) { sheet = .review(preview) }
                }
            }.disabled(changing)
        } label: { Label("Actions for \(task.content.title)", systemImage: "ellipsis") .labelStyle(.iconOnly).frame(minWidth: 40, minHeight: 44) }
        .accessibilityLabel("Actions for \(task.content.title)")
    }

    private func reorder(_ id: TaskPresentationID, by offset: Int) {
        guard canReorder else { return }
        Task { if let preview = await model.prepareReorder(id, offset: offset) { sheet = .review(preview) } }
    }

    private func toggle(_ ticket: ProjectWorkProjection.Ticket) {
        if !ticket.completed && ticket.booked > 0 { sheet = .complete(ticket) }
        else { Task { _ = await model.toggleInProject(ticket.task, reviewedSessions: ticket.sessions) } }
    }

    private func editSession(_ session: SessionProjection, shift: TimeInterval, edge: ProjectTimelineEdge) {
        guard let snapshot = model.snapshot, let revision = snapshot.entity(session.id)?.confirmedRevision,
              session.pendingState == nil, session.localActionStatus == nil else {
            validation = "Resolve this session’s pending change before editing it."
            return
        }
        var draft = WorkspaceSessionDraft(record: session, revision: revision)
        if edge != .end { draft.start = draft.start.addingTimeInterval(shift) }
        if edge != .start { draft.end = draft.end.addingTimeInterval(shift) }
        guard draft.start < draft.end else { validation = "A session must end after it starts."; return }
        validation = nil
        sheet = .session(draft)
    }

    private func sessionLabel(_ session: SessionProjection) -> String {
        if case let .resolved(a, _, _) = session.timing { return a.date.formatted(date: .abbreviated, time: .shortened) }
        return "Imported session"
    }

    @ViewBuilder private func sheetContent(_ value: Sheet) -> some View {
        switch value {
        case let .editTask(draft):
            TaskEditorSheet(draft: draft, projects: model.projectChoices(forCapture: false), parents: model.parentChoices,
                busy: model.isBusy, error: model.errorMessage, save: model.saveTaskEditor,
                confirm: model.confirmAction, discardReview: model.discardAction, cancel: model.discardEditor)
        case let .editProject(draft):
            ProjectEditorSheet(draft: draft, busy: model.isBusy, error: model.errorMessage, save: model.saveProjectEditor,
                delete: model.prepareProjectDeletion, confirm: model.confirmAction, discardReview: model.discardAction, cancel: model.discardEditor)
        case let .review(review):
            TaskActionReviewSheet(value: review, busy: model.isBusy, error: model.errorMessage,
                confirm: { await model.confirmAction(review.id) }, cancel: { model.discardAction(review.id) })
        case let .dates(project):
            ProjectDatesEditor(model: model, project: project)
        case let .planning(task):
            TicketPlanningEditor(model: model, task: task)
        case let .session(draft):
            WorkspaceSessionEditor(model: model, draft: draft,
                projectTarget: model.snapshot?.projectProjections.first(where: { $0.id == projectID })?.content.planning?.target,
                confirmDeadlineWarning: true)
        case let .planner(id, move):
            MakeTimeSheet(model: model, focus: id, move: move, projectScope: projectID)
        case let .complete(ticket):
            VStack(alignment: .leading, spacing: 12) {
                Text("Complete \(ticket.task.content.title)?").font(.headline)
                Text("\(Self.effort(ticket.booked)) of future sessions will stay booked.")
                ForEach(ticket.sessions.filter { session in
                    if case let .resolved(_, end, _) = session.timing { return end.date > Date() }
                    return false
                }) { session in
                    Button("Review " + sessionLabel(session)) { editSession(session, shift: 0, edge: .body) }
                }
                if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                HStack {
                    Button("Cancel") { sheet = nil }.keyboardShortcut(.cancelAction)
                    Button("Complete and keep sessions") {
                        Task { if await model.toggleInProject(ticket.task, reviewedSessions: ticket.sessions) { sheet = nil } }
                    }.disabled(changing)
                }
            }.padding(24)
        }
    }

    static func effort(_ value: TimeInterval) -> String { TaskEffort.label(Int64(max(0, min(value, Double(Int64.max / 2))).rounded(.down))) }
}

private extension String {
    var nonempty: String? { isEmpty ? nil : self }
}

extension WorkState {
    var label: String {
        switch self { case .backlog: "Backlog"; case .todo: "To Do"; case .inProgress: "In Progress"; case .completed: "Completed" }
    }
}

private extension Priority {
    var label: String {
        switch self { case .p1: "Urgent"; case .p2: "High"; case .p3: "Medium"; case .p4: "Low" }
    }
}

private extension View {
    @ViewBuilder func navigationBarTitleDisplayModeIfAvailable() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
