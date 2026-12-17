import SwiftUI
import NextDomain
import NextStorage

struct ProjectWorkspace: View {
    enum Layout: String, CaseIterable {
        case schedule = "Schedule"
        case tasks = "Tasks"
        case threeDay = "3-Day"
        case gantt = "Gantt"
    }

    enum Sort: String, CaseIterable {
        case manual = "Manual", deadline = "Deadline", priority = "Priority", effort = "Estimate", status = "Status"
    }

    enum PriorityFilter: String, CaseIterable {
        case all = "All Priorities", urgent = "Urgent", high = "High", medium = "Medium", low = "Low"
        var priority: Priority? {
            switch self { case .all: nil; case .urgent: .p1; case .high: .p2; case .medium: .p3; case .low: .p4 }
        }
    }

    enum Sheet: Identifiable {
        case editTask(TaskEditorDraft), editProject(ProjectEditorDraft), review(TaskActionConfirmation)
        case dates(ProjectProjection), planning(TaskProjection), session(WorkspaceSessionDraft)
        case planner(DomainID?, SessionMove?), complete(ProjectWorkProjection.Ticket)
        case chooseTicket(Date, Date)
        var id: String {
            switch self {
            case let .editTask(draft): "task-\(draft.id.uuidString)"
            case let .editProject(draft): "project-\(draft.id.uuidString)"
            case let .review(review): "review-\(review.id.uuidString)"
            case let .dates(project): "dates-\(project.id.rawValue)"
            case let .planning(task): "planning-\(task.id.rawValue)"
            case let .session(draft): "session-\(draft.id.uuidString)"
            case let .planner(id, move): "plan-\(id?.rawValue ?? move?.session.id.rawValue ?? "project")"
            case let .complete(ticket): "complete-\(ticket.id.rawValue)"
            case let .chooseTicket(start, _): "choose-ticket-\(Int(start.timeIntervalSince1970))"
            }
        }
    }

    @ObservedObject var model: RepositoryWorkspaceModel
    let projectID: DomainID

    @Environment(\.timeZone) private var timeZone
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var calendarService = SystemCalendarService.shared

    @StateObject private var ganttStore: ProjectGanttStore
    @AppStorage private var layout: Layout
    @State private var selected: DomainID?
    @State private var query = ""
    @State private var sort = Sort.manual
    @State private var stateFilter: WorkState?
    @State private var priorityFilter = PriorityFilter.all
    @State private var unscheduled = false
    @State private var creation = ""
    @State private var showCompleted = false
    @State private var showNotes = false
    @State private var sheet: Sheet?
    @State private var timelineStart = Date()
    @State private var scrollResetID = UUID()
    @State private var validation: String?
    @State private var statusBanner: String?

    @State private var renameDraft: TaskEditorDraft?
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool
    #if os(iOS)
    @State private var compactListSelection: DomainID?
    #endif

    init(model: RepositoryWorkspaceModel, projectID: DomainID, preferences: String = "production") {
        self.model = model
        self.projectID = projectID
        let binding = model.snapshot?.binding
        let account = binding?.subject.uuidString ?? "local"
        let workspace = binding?.workspaceId.rawValue ?? "workspace"
        _layout = AppStorage(wrappedValue: .schedule, "project-v2-view.\(preferences).\(account).\(workspace).\(projectID.rawValue)")
        _ganttStore = StateObject(wrappedValue: ProjectGanttStore(
            subject: binding?.subject,
            workspaceId: binding?.workspaceId ?? (try! DomainID("local:workspace"))
        ))
    }

    private var usesSplitShell: Bool {
        #if os(macOS)
        return true
        #else
        return horizontalSizeClass == .regular
        #endif
    }

    private var effectiveLayout: Layout {
        if usesSplitShell {
            return layout == .gantt ? .gantt : .schedule
        } else {
            return layout == .schedule ? .tasks : layout
        }
    }

    var body: some View {
        Group {
            if let snapshot = model.snapshot,
               let project = snapshot.projectProjections.first(where: { $0.id == projectID }) {
                TimelineView(.periodic(from: Date(), by: 60)) { context in
                    let (tasks, schedule) = snapshot.taskAndScheduleProjections()
                    let projection = ProjectWorkProjection(
                        project: project,
                        tasks: tasks,
                        sessions: schedule.sessions,
                        now: context.date,
                        zone: timeZone
                    )
                    content(projection, snapshot: snapshot, overlappingSessions: schedule.overlappingSessionIDs, now: context.date)
                }
                #if os(iOS)
                .navigationTitle("")
                .navigationBarTitleDisplayModeIfAvailable()
                #else
                .navigationTitle(project.content.title)
                #endif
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

    private func content(
        _ projection: ProjectWorkProjection,
        snapshot: RepositorySnapshot,
        overlappingSessions: Set<DomainID>,
        now: Date
    ) -> some View {
        let palette = ProjectPalette(rawValue: projection.project.content.palette ?? "") ?? .slate
        let accent = PaperTheme.color(for: palette, isLight: colorScheme != .dark)
        let rows = visible(projection.tickets)
        let days = threeDays(starting: timelineStart)
        let spanInterval = days.first.flatMap { first in
            days.last.map { DateInterval(start: first.interval.start, end: $0.interval.end) }
        }
        let externalEvents = (model.planningPreferences?.externalCalendar ?? false)
            ? (spanInterval.flatMap { calendarService.visibleEvents(in: $0) } ?? [])
            : []

        return VStack(alignment: .leading, spacing: 12) {
            headerSection(projection, accent: accent, days: days, externalEvents: externalEvents, snapshot: snapshot, now: now)

            if let error = validation ?? model.errorMessage {
                Text(error)
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.destructive)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .paperSurface(fill: Color.warningSurface, stroke: Color.destructiveStroke)
            }

            if let statusBanner {
                Text(statusBanner)
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .paperSurface(fill: Color.warningSurface, stroke: Color.warning.opacity(0.35))
            }

            if usesSplitShell {
                if effectiveLayout == .gantt {
                    ProjectGanttView(
                        model: model,
                        ganttStore: ganttStore,
                        project: projection.project,
                        tickets: projection.tickets,
                        accent: accent,
                        onEditProjectDates: { sheet = .dates(projection.project) }
                    )
                    .environment(\.timeZone, timeZone)
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        tasksRail(rows: rows, total: projection.tickets.count, accent: accent, days: days, externalEvents: externalEvents)
                            .frame(width: 340)

                        schedulePane(
                            projection: projection,
                            snapshot: snapshot,
                            days: days,
                            externalEvents: externalEvents,
                            overlappingSessions: overlappingSessions
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                switch effectiveLayout {
                case .tasks, .schedule:
                    tasksRail(rows: rows, total: projection.tickets.count, accent: accent, days: days, externalEvents: externalEvents)
                case .threeDay:
                    schedulePane(
                        projection: projection,
                        snapshot: snapshot,
                        days: days,
                        externalEvents: externalEvents,
                        overlappingSessions: overlappingSessions
                    )
                case .gantt:
                    ProjectGanttView(
                        model: model,
                        ganttStore: ganttStore,
                        project: projection.project,
                        tickets: projection.tickets,
                        accent: accent,
                        onEditProjectDates: { sheet = .dates(projection.project) }
                    )
                    .environment(\.timeZone, timeZone)
                }
            }
        }
        .padding(.horizontal, usesSplitShell ? 20 : 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .toolbar {
            ToolbarItemGroup {
                Menu {
                    Button("Plan week slots...") { sheet = .planner(nil, nil) }
                    Button("Set project dates...") { sheet = .dates(projection.project) }
                    Button("Edit project") {
                        if let draft = model.beginProjectEditor(TaskPresentationID(rawValue: projectID.rawValue)) {
                            sheet = .editProject(draft)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(changing)
                .accessibilityIdentifier("project-options-menu")
            }
        }
    }

    // MARK: - Header & Notes

    private func headerSection(
        _ work: ProjectWorkProjection,
        accent: Color,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent],
        snapshot: RepositorySnapshot,
        now: Date
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(accent).frame(width: 10, height: 10)
                    Text(work.project.content.title)
                        .font(.literarySerif(26, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                }

                Spacer(minLength: 8)

                Button {
                    triggerProjectAutoPlan(work, snapshot: snapshot, days: days, externalEvents: externalEvents, now: now)
                } label: {
                    Label("Auto-plan", systemImage: "sparkles")
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
                }
                .buttonStyle(.plain)
                .disabled(changing || work.tickets.count == work.completedCount)
                .accessibilityIdentifier("project-auto-plan")
            }

            HStack(spacing: 10) {
                let openCount = max(0, work.tickets.count - work.completedCount)
                Text("\(openCount) open · \(Self.effort(work.remainingSeconds)) remaining")
                    .font(.organicMono(11, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .accessibilityIdentifier("project-completed-effort")

                if let target = work.project.content.planning?.target {
                    Text("· Target \(target.rawValue)")
                        .font(.organicMono(11))
                        .foregroundStyle(Color.inkMuted)
                }

                Spacer(minLength: 4)

                modeSwitcher
            }

            let notes = work.project.content.notesMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        showNotes.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Text("Project notes")
                                .font(.editorialSans(12, weight: .medium))
                                .foregroundStyle(Color.inkSecondary)
                            Spacer()
                            Image(systemName: showNotes ? "chevron.down" : "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.inkMuted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("project-notes-toggle")

                    if showNotes {
                        Text(notes)
                            .font(.editorialSans(13))
                            .foregroundStyle(Color.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
            }
        }
    }

    private var modeSwitcher: some View {
        let options: [Layout] = usesSplitShell ? [.schedule, .gantt] : [.tasks, .threeDay, .gantt]
        return HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let active = effectiveLayout == option
                Button(option.rawValue) { layout = option }
                    .buttonStyle(.plain)
                    .font(.editorialSans(12, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Color.inkPrimary : Color.inkMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(active ? Color.surfaceElevated : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityIdentifier("project-mode-\(option.rawValue.lowercased())")
            }
        }
        .padding(2)
        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
    }

    // MARK: - Tasks Rail

    private func tasksRail(
        rows: [ProjectWorkProjection.Ticket],
        total: Int,
        accent: Color,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            captureBar
            searchAndSortControls(total: total, visible: rows.count)

            if total == 0 {
                Text("Add a task above to start planning.")
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(24)
                    .paperCardStyle()
            } else if rows.isEmpty {
                HStack {
                    Text("No tasks match the current search")
                        .font(.editorialSans(13))
                        .foregroundStyle(Color.inkSecondary)
                    Spacer()
                    Button("Clear") { clearFilters() }
                        .buttonStyle(.plain)
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                }
                .padding(12)
                .paperCardStyle()
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 6) {
                        ForEach(rows) { ticket in
                            taskRow(ticket, accent: accent, days: days, externalEvents: externalEvents)
                        }
                    }
                    .padding(8)
                }
                .paperCardStyle()
            }
        }
    }

    private var captureBar: some View {
        HStack(spacing: 8) {
            TextField("New task in project...", text: $creation)
                .textFieldStyle(.plain)
                .font(.editorialSans(13))
                .submitLabel(.done)
                .onSubmit(addTask)
                .disabled(changing)
                .accessibilityIdentifier("project-quick-add-field")

            Button {
                addTask()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .frame(width: 26, height: 26)
                    .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
            }
            .buttonStyle(.plain)
            .disabled(changing || creation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("project-quick-add-button")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.line)
    }

    private func searchAndSortControls(total: Int, visible: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkMuted)
                TextField("Filter", text: $query)
                    .textFieldStyle(.plain)
                    .font(.editorialSans(12))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .paperSurface(fill: Color.surface, stroke: PaperTheme.line)

            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Unscheduled only", isOn: $unscheduled)
                Toggle("Show completed", isOn: $showCompleted)
                if activeFilters { Button("Reset filters") { clearFilters() } }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text(sort.rawValue)
                }
                .font(.editorialSans(11, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
            }
            .menuStyle(.borderlessButton)
        }
    }

    private func taskRow(
        _ ticket: ProjectWorkProjection.Ticket,
        accent: Color,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent]
    ) -> some View {
        let tid = TaskPresentationID(rawValue: ticket.id.rawValue)
        let done = ticket.task.content.status == .completed
        let overdue = !done && RepositoryWorkspaceModel.isDueOverdue(ticket.task.content.due, now: Date(), zone: timeZone)
        let subtitle = cleanMetadata(for: ticket)
        let isScheduled = UnscheduledPlanningSupport.isTaskScheduled(
            ticket.task,
            sessions: model.snapshot?.scheduleProjection.sessions ?? [],
            now: Date()
        )

        return HStack(spacing: 8) {
            Button { toggle(ticket) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(done ? Color.inkSubtle : accent)
            }
            .buttonStyle(.plain)
            .disabled(changing)
            .accessibilityLabel("\(done ? "Reopen" : "Complete") \(ticket.task.content.title)")

            VStack(alignment: .leading, spacing: 2) {
                titleControl(ticket, id: tid)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.organicMono(11))
                        .foregroundStyle(overdue ? Color.warning : Color.inkMuted)
                }
            }

            Spacer(minLength: 4)

            if !done {
                if isScheduled {
                    Label("Scheduled", systemImage: "checkmark")
                        .font(.editorialSans(11, weight: .semibold))
                        .foregroundStyle(Color.selectionAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.surfaceAccentSelected, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityIdentifier("project-scheduled-\(ticket.task.id.rawValue)")
                } else {
                    Button("Place") {
                        statusBanner = nil
                        let calendarChecked = (model.planningPreferences?.externalCalendar ?? false) && calendarService.isAccessGranted
                        Task {
                            switch await model.placeUnscheduledTaskOutcome(
                                ticket.task,
                                days: days,
                                zone: timeZone,
                                externalEvents: externalEvents,
                                calendarChecked: calendarChecked
                            ) {
                            case .placed:
                                break
                            case let .needsConfirmation(draft):
                                sheet = .session(draft)
                            case .unavailable:
                                statusBanner = "No open gap in these 3 days for \"\(ticket.task.content.title)\"."
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.editorialSans(11, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .paperSurface(fill: Color.surfaceElevated, stroke: PaperTheme.emphasisLine)
                    .disabled(changing || !model.canScheduleSessions)
                }
            }

            Menu { ticketMenu(ticket) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(changing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .paperSurface(
            fill: selected == ticket.id ? Color.surfaceAccentSelected : Color.surface,
            stroke: selected == ticket.id ? Color.selectionAccent : PaperTheme.line
        )
        .contentShape(Rectangle())
        .onTapGesture { selected = ticket.id }
        .draggable(ticket.task.id.rawValue)
    }

    // MARK: - 3-Day Schedule Pane (Dimmed cross-project sessions)

    private func schedulePane(
        projection: ProjectWorkProjection,
        snapshot: RepositorySnapshot,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent],
        overlappingSessions: Set<DomainID>
    ) -> some View {
        let allProjections = snapshot.taskAndScheduleProjections()
        let tasksByID = Dictionary(uniqueKeysWithValues: allProjections.tasks.map { ($0.id, $0) })
        let projectsByID = Dictionary(uniqueKeysWithValues: snapshot.projectProjections.map { ($0.id, $0) })
        let eligibleTaskIDs = Set(model.sessionTaskChoices.map(\.id))
        let sessionRevisions: [DomainID: Int64] = Dictionary(
            uniqueKeysWithValues: allProjections.schedule.sessions.compactMap { session in
                snapshot.entity(session.id)?.confirmedRevision.map { (session.id, $0) }
            }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    Button { stepTimeline(-3) } label: {
                        Image(systemName: "chevron.left").frame(width: 26, height: 26)
                    }
                    .accessibilityIdentifier("project-timeline-prev")
                    Button("Today") {
                        timelineStart = Date()
                        scrollResetID = UUID()
                    }
                        .font(.editorialSans(12, weight: .medium))
                        .padding(.horizontal, 6)
                        .accessibilityIdentifier("project-timeline-today")
                    Button { stepTimeline(3) } label: {
                        Image(systemName: "chevron.right").frame(width: 26, height: 26)
                    }
                    .accessibilityIdentifier("project-timeline-next")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.inkSecondary)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)

                if let first = days.first, let last = days.last {
                    let style = Date.FormatStyle(timeZone: timeZone).month(.abbreviated).day()
                    Text("\(first.interval.start.formatted(style)) – \(last.interval.start.formatted(style))")
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)
                }

                Spacer(minLength: 0)
            }

            MultiDayTimelineCanvas(
                days: days,
                tasksByID: tasksByID,
                projectsByID: projectsByID,
                sessions: allProjections.schedule.sessions,
                sessionRevisions: sessionRevisions,
                overlappingSessionIDs: overlappingSessions,
                externalEvents: externalEvents,
                previewBlocks: model.previewBlocks,
                dimmedProjectFilter: projectID,
                workingHoursStartMinute: model.planningPreferences?.hours.start ?? 9 * 60,
                scrollResetID: scrollResetID,
                canEditSession: { session in
                    guard let owner = tasksByID[session.taskId] else { return false }
                    return owner.content.projectId == projectID && model.snapshot?.entity(session.id)?.confirmedRevision != nil
                },
                metrics: ScheduleLayoutMetrics(),
                onTapEmptySlot: { day, slotStart in
                    switch Self.emptySlotTapOutcome(
                        selectedTaskID: selected,
                        day: day,
                        slotStart: slotStart,
                        tickets: projection.tickets,
                        eligibleTaskIDs: eligibleTaskIDs,
                        canScheduleSessions: model.canScheduleSessions,
                        in: snapshot,
                        now: Date()
                    ) {
                    case let .edit(taskID, start, end):
                        var draft = WorkspaceSessionDraft(taskId: taskID, timeZone: timeZone, start: start)
                        draft.end = end
                        sheet = .session(draft)
                    case let .chooseTicket(start, dayEnd):
                        sheet = .chooseTicket(start, dayEnd)
                    case .none:
                        break
                    }
                },
                onDropTask: { rawID, day, start in
                    guard model.canScheduleSessions,
                          let taskID = DomainID(rawValue: rawID),
                          eligibleTaskIDs.contains(taskID) else { return false }
                    Task {
                        switch await model.dropTaskOutcome(rawTaskID: rawID, on: day, start: start, zone: timeZone) {
                        case .scheduled, .failed:
                            break
                        case let .needsConfirmation(draft):
                            sheet = .session(draft)
                        }
                    }
                    return true
                },
                onMoveSession: { session, rev, newStart, newEnd in
                    guard let rev,
                          let task = tasksByID[session.taskId] else { return }
                    let needsReview: Bool = {
                        if case .legacyLocalUnresolved = session.timing { return true }
                        if let cutoff = UnscheduledPlanningSupport.deadlineCutoff(for: task, in: snapshot, zone: timeZone) {
                            return newEnd > cutoff
                        }
                        return false
                    }()
                    if needsReview {
                        var draft = WorkspaceSessionDraft(record: session, revision: rev, displayZone: timeZone)
                        draft.start = newStart
                        draft.end = newEnd
                        sheet = .session(draft)
                    } else {
                        Task {
                            _ = await model.saveWorkSession(
                                id: session.id,
                                taskId: session.taskId,
                                start: newStart,
                                end: newEnd,
                                timeZoneId: timeZone.identifier,
                                reviewedRevision: rev
                            )
                        }
                    }
                },
                onResizeSession: { session, rev, newEnd in
                    guard let rev,
                          let task = tasksByID[session.taskId],
                          case let .resolved(start, _, _) = session.timing else { return }
                    let needsReview: Bool = {
                        if let cutoff = UnscheduledPlanningSupport.deadlineCutoff(for: task, in: snapshot, zone: timeZone) {
                            return newEnd > cutoff
                        }
                        return false
                    }()
                    if needsReview {
                        var draft = WorkspaceSessionDraft(record: session, revision: rev, displayZone: timeZone)
                        draft.end = newEnd
                        sheet = .session(draft)
                    } else {
                        Task {
                            _ = await model.saveWorkSession(
                                id: session.id,
                                taskId: session.taskId,
                                start: start.date,
                                end: newEnd,
                                timeZoneId: timeZone.identifier,
                                reviewedRevision: rev
                            )
                        }
                    }
                },
                onToggleTaskCompletion: { task in
                    Task { _ = await model.toggle(task.id) }
                },
                onEditSessionDetails: { session in
                    sheet = .session(WorkspaceSessionDraft(
                        record: session,
                        revision: model.snapshot?.entity(session.id)?.confirmedRevision,
                        displayZone: timeZone
                    ))
                },
                onReplanSession: { session in
                    guard let move = SessionMove(session, in: snapshot) else { return }
                    sheet = .planner(nil, move)
                },
                onDeleteSession: { session in
                    guard let rev = model.snapshot?.entity(session.id)?.confirmedRevision else { return }
                    Task { _ = await model.deleteWorkSession(id: session.id, reviewedRevision: rev) }
                },
                onAcceptPreviews: {
                    Task { _ = await model.acceptPreviewBlocks() }
                },
                onDiscardPreviews: {
                    model.discardPreviewBlocks()
                }
            )
            .environment(\.timeZone, timeZone)
        }
    }

    // MARK: - Actions & Formatting

    private func triggerProjectAutoPlan(
        _ work: ProjectWorkProjection,
        snapshot: RepositorySnapshot,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent],
        now: Date
    ) {
        statusBanner = nil
        let openTasks = work.tickets.filter { $0.task.content.status == .open }.map(\.task)
        let calendarChecked = (model.planningPreferences?.externalCalendar ?? false) && calendarService.isAccessGranted
        let previews = UnscheduledPlanningSupport.autoPlanPreviews(
            in: snapshot,
            tasks: openTasks,
            days: days,
            zone: timeZone,
            preferences: model.planningPreferences,
            externalEvents: externalEvents,
            calendarChecked: calendarChecked,
            now: now
        )
        if previews.isEmpty {
            statusBanner = "No conflict-free time slots available across these 3 days."
        } else {
            model.setPreviewBlocks(previews)
        }
    }

    private func threeDays(starting anchor: Date) -> [PlanningDay] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return (0..<3).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: anchor) else { return nil }
            return try? PlanningDay(containing: date, timeZone: timeZone)
        }
    }

    private func stepTimeline(_ delta: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        timelineStart = cal.date(byAdding: .day, value: delta, to: timelineStart) ?? timelineStart
    }

    private func addTask() {
        let title = creation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        validation = nil
        Task {
            if await model.add(title: title, description: "", projectID: projectID) {
                creation = ""
            } else {
                validation = model.errorMessage
            }
        }
    }

    private func clearFilters() {
        query = ""
        stateFilter = nil
        priorityFilter = .all
        unscheduled = false
    }

    private func visible(_ rows: [ProjectWorkProjection.Ticket]) -> [ProjectWorkProjection.Ticket] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = rows.filter { ticket in
            guard showCompleted || ticket.task.content.status != .completed else { return false }
            guard needle.isEmpty || ticket.task.content.title.lowercased().contains(needle)
                    || ticket.task.content.descriptionMarkdown.lowercased().contains(needle) else { return false }
            guard stateFilter == nil || ticket.task.content.ticketPlanning.state == stateFilter else { return false }
            guard priorityFilter.priority == nil || ticket.task.content.priority == priorityFilter.priority else { return false }
            return !unscheduled || ticket.sessions.isEmpty
        }
        return filtered.sorted { (a: ProjectWorkProjection.Ticket, b: ProjectWorkProjection.Ticket) -> Bool in
            switch sort {
            case .manual:
                return (a.task.content.sortKey, a.id.rawValue) < (b.task.content.sortKey, b.id.rawValue)
            case .deadline:
                return (a.cutoff, a.id.rawValue) < (b.cutoff, b.id.rawValue)
            case .priority:
                return (priorityRank(a.task.content.priority), a.id.rawValue) < (priorityRank(b.task.content.priority), b.id.rawValue)
            case .effort:
                return (a.task.content.estimateSeconds ?? Int64.max, a.id.rawValue) < (b.task.content.estimateSeconds ?? Int64.max, b.id.rawValue)
            case .status:
                return (workStateRank(a.task.content.ticketPlanning.state), a.id.rawValue) < (workStateRank(b.task.content.ticketPlanning.state), b.id.rawValue)
            }
        }
    }

    private func priorityRank(_ p: Priority?) -> Int {
        switch p { case .p1: 0; case .p2: 1; case .p3: 2; case .p4: 3; case nil: 99 }
    }

    private func workStateRank(_ state: WorkState) -> Int {
        switch state { case .inProgress: 0; case .todo: 1; case .backlog: 2; case .completed: 3 }
    }

    @ViewBuilder
    private func titleControl(_ ticket: ProjectWorkProjection.Ticket, id: TaskPresentationID) -> some View {
        if renameDraft?.taskID == id {
            TextField("Task title", text: $renameText)
                .textFieldStyle(.roundedBorder)
                .focused($renameFocused)
                .onSubmit { saveRename() }
                #if os(macOS)
                .onExitCommand { cancelRename() }
                #endif
                .onAppear { renameFocused = true }
        } else {
            Text(ticket.task.content.title)
                .font(.editorialSans(14, weight: .medium))
                .foregroundStyle(ticket.task.content.status == .completed ? Color.inkMuted : Color.inkPrimary)
                .strikethrough(ticket.task.content.status == .completed)
                .lineLimit(2)
                .onTapGesture(count: 2) {
                    if let draft = model.beginTaskEditor(id) {
                        renameDraft = draft
                        renameText = draft.values.title
                        selected = ticket.id
                    }
                }
        }
    }

    private func saveRename() {
        guard var draft = renameDraft else { return }
        let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { cancelRename(); return }
        draft.values.title = title
        renameDraft = nil
        Task { _ = await model.saveTaskEditor(draft) }
    }

    private func cancelRename() {
        if let draft = renameDraft { model.discardEditor(draft.id) }
        renameDraft = nil
        renameText = ""
    }

    private func cleanMetadata(for ticket: ProjectWorkProjection.Ticket) -> String {
        var parts: [String] = []
        if let estimate = ticket.task.content.estimateSeconds, estimate > 0 {
            let mins = max(1, Int((Double(estimate) / 60.0).rounded()))
            parts.append(UnscheduledPlanningSupport.formatShortDuration(mins))
        }
        if let due = ticket.task.content.due {
            parts.append(RepositoryWorkspaceModel.shortDeadlineText(due, zone: timeZone))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func ticketMenu(_ ticket: ProjectWorkProjection.Ticket) -> some View {
        let id = TaskPresentationID(rawValue: ticket.id.rawValue)
        Button("Edit task") { if let draft = model.beginTaskEditor(id) { sheet = .editTask(draft) } }
        Button("Estimate & priority") { sheet = .planning(ticket.task) }
        Button("Schedule work session") {
            sheet = .session(WorkspaceSessionDraft(taskId: ticket.id, timeZone: timeZone))
        }
        Button("Move up") { reorder(id, by: -1) }.disabled(!canReorder)
        Button("Move down") { reorder(id, by: 1) }.disabled(!canReorder)
        Divider()
        Button(ticket.task.content.status == .completed ? "Reopen" : "Complete") { toggle(ticket) }
        Button("Delete task", role: .destructive) {
            Task {
                if let confirmation = await model.prepareTaskDeletion(id, subtree: false) {
                    sheet = .review(confirmation)
                }
            }
        }
    }

    private func reorder(_ id: TaskPresentationID, by offset: Int) {
        Task {
            if let confirmation = await model.prepareReorder(id, offset: offset) {
                sheet = .review(confirmation)
            }
        }
    }

    private func toggle(_ ticket: ProjectWorkProjection.Ticket) {
        if ticket.task.content.status == .open,
           ticket.sessions.contains(where: { if case let .resolved(_, end, _) = $0.timing { end.date > Date() } else { false } }) {
            sheet = .complete(ticket)
        } else {
            Task { _ = await model.toggleInProject(ticket.task, reviewedSessions: ticket.sessions) }
        }
    }

    private func sessionLabel(_ session: SessionProjection) -> String {
        if case let .resolved(a, _, _) = session.timing { return a.date.formatted(date: .abbreviated, time: .shortened) }
        return "Imported session"
    }

    @ViewBuilder
    private func sheetContent(_ value: Sheet) -> some View {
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
                    Button("Review " + sessionLabel(session)) {
                        sheet = .session(WorkspaceSessionDraft(
                            record: session,
                            revision: model.snapshot?.entity(session.id)?.confirmedRevision,
                            displayZone: timeZone
                        ))
                    }
                }
                if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                HStack {
                    Button("Cancel") { sheet = nil }.keyboardShortcut(.cancelAction)
                    Button("Complete and keep sessions") {
                        Task { if await model.toggleInProject(ticket.task, reviewedSessions: ticket.sessions) { sheet = nil } }
                    }.disabled(changing)
                }
            }.padding(24)
        case let .chooseTicket(slotStart, dayEnd):
            NavigationStack {
                let choices = model.sessionTaskChoices.filter { $0.content.projectId == projectID && $0.content.status == .open }
                List(choices) { task in
                    Button(task.content.title) {
                        var draft = WorkspaceSessionDraft(taskId: task.id, timeZone: timeZone, start: slotStart)
                        if let snapshot = model.snapshot {
                            let dur = TimeInterval(UnscheduledPlanningSupport.defaultDropDurationMinutes(for: task, in: snapshot, now: Date()) * 60)
                            draft.end = min(dayEnd, slotStart.addingTimeInterval(dur))
                        }
                        selected = task.id
                        sheet = .session(draft)
                    }
                    .accessibilityIdentifier("project-choose-ticket-\(task.id.rawValue)")
                }
                .navigationTitle("Schedule a task")
                .toolbar { Button("Cancel") { sheet = nil } }
            }
        }
    }

    enum EmptySlotTapOutcome: Equatable {
        case edit(taskID: DomainID, start: Date, end: Date)
        case chooseTicket(start: Date, dayEnd: Date)
        case none
    }

    static func emptySlotTapOutcome(
        selectedTaskID: DomainID?,
        day: PlanningDay,
        slotStart: Date,
        tickets: [ProjectWorkProjection.Ticket],
        eligibleTaskIDs: Set<DomainID>,
        canScheduleSessions: Bool,
        in snapshot: RepositorySnapshot,
        now: Date = Date()
    ) -> EmptySlotTapOutcome {
        guard canScheduleSessions else { return .none }
        if let selectedTaskID,
           let targetTask = tickets.first(where: { $0.id == selectedTaskID })?.task,
           eligibleTaskIDs.contains(targetTask.id) {
            let dur = TimeInterval(UnscheduledPlanningSupport.defaultDropDurationMinutes(for: targetTask, in: snapshot, now: now) * 60)
            let end = min(day.interval.end, slotStart.addingTimeInterval(dur))
            return .edit(taskID: targetTask.id, start: slotStart, end: end)
        }
        if tickets.contains(where: { $0.task.content.status == .open && eligibleTaskIDs.contains($0.task.id) }) {
            return .chooseTicket(start: slotStart, dayEnd: day.interval.end)
        }
        return .none
    }

    static func effort(_ value: TimeInterval) -> String {
        TaskEffort.label(Int64(max(0, min(value, Double(Int64.max / 2))).rounded(.down)))
    }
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
