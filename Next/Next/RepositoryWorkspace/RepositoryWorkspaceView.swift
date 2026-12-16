import SwiftUI
import NextDomain

struct RepositoryWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let isSynthetic: Bool
    let runID: String
    enum SectionName: String {
        case today = "Today", week = "Week", lists = "Lists", history = "All days"
        case outbox = "Outbox", imports = "Import", reconciliation = "Reconciliation"
    }
    @Environment(\.timeZone) private var planningZone
    @AppStorage("next.workspace.landing") private var landing = SectionName.today
    @State private var tab: SectionName
    @State private var capture: TaskEditorDraft?
    @State private var discardRequest: (item: OutboxItem, revision: Int64)?
    @State private var approvedImportHash: String?
    @State private var sessionSheet: WorkspaceSessionSheet?
    @State private var projectPath: [DomainID] = []
    @State private var exportPresented = false
    @Binding private var pendingAction: WorkspaceLaunchAction?
    @State private var selectedScheduleDay: DateOnly?
    @State private var filteredScheduleDay: DateOnly?
    @State private var scheduleIssue: String?
    @State private var showAssistantShortcut = false
    private let showWorkspaceSettings: (() -> Void)?

    init(model: RepositoryWorkspaceModel, runID: String = "production", isSynthetic: Bool = false, initialSection: SectionName? = nil,
         pendingAction: Binding<WorkspaceLaunchAction?> = .constant(nil), showWorkspaceSettings: (() -> Void)? = nil) {
        _pendingAction = pendingAction
        self.showWorkspaceSettings = showWorkspaceSettings
        self.model = model
        self.runID = runID
        self.isSynthetic = isSynthetic
        let saved = UserDefaults.standard.string(forKey: "next.workspace.landing").flatMap(SectionName.init(rawValue:))
        _tab = State(initialValue: initialSection ?? saved ?? .today)
    }

    var body: some View {
        NavigationStack(path: $projectPath) {
            VStack(spacing: 8) {
                if isSynthetic {
                    Text("Synthetic workspace (\(runID))").font(.caption).accessibilityIdentifier("synthetic-workspace")
                }
                HStack {
                    Picker("Workspace section", selection: $tab) {
                        Text("Today").tag(SectionName.today)
                        Text("Week").tag(SectionName.week)
                        Text("Lists").tag(SectionName.lists)
                        if ![SectionName.today, .week, .lists].contains(tab) {
                            Text(tab.rawValue).tag(tab)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("workspace-section")
                    Menu {
                        Button("All days") { tab = .history }
                        Button("Outbox") { tab = .outbox }
                        Button("Reconciliation") { tab = .reconciliation }
                        Button("Import") { tab = .imports }
                        Button("Export workspace") { exportPresented = true }
                        if let showWorkspaceSettings { Button("Settings", action: showWorkspaceSettings) }
                        Picker("Open Next to", selection: $landing) {
                            Text("Today").tag(SectionName.today)
                            Text("Week").tag(SectionName.week)
                            Text("Lists").tag(SectionName.lists)
                        }.pickerStyle(.menu)
                    } label: {
                        let count = (model.snapshot?.outbox.count ?? 0) + model.deadlineConflicts.count
                            + model.proposals.filter { $0.status == .pending }.count
                        Label(count == 0 ? "More" : "More (\(count))", systemImage: "ellipsis.circle")
                    }.accessibilityIdentifier("workspace-more")
                }

                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red).accessibilityIdentifier("repository-error")
                    if model.requiresReload {
                        Button("Reload saved changes") { Task { await model.refresh() } }
                            .disabled(model.isBusy).accessibilityIdentifier("repository-reload")
                    }
                }
                switch tab {
                case .lists: tasks
                case .today, .week, .history:
                    schedule
                    BottomQuickCaptureBar { capture = model.beginTaskEditor() }
                        .disabled(model.isBusy || model.requiresReload).accessibilityIdentifier("add-task")
                case .outbox: outbox
                case .imports: importSection
                case .reconciliation: reconciliation
                }
            }.padding(.horizontal)
            .navigationTitle(tab.rawValue)
            .navigationDestination(for: DomainID.self) {
                ProjectWorkspace(model: model, projectID: $0, preferences: runID)
            }
        }
        .onChange(of: pendingAction, initial: true) { _, value in
            if let value { open(value); pendingAction = nil }
        }
        .onOpenURL { url in
            if isSynthetic, let action = WorkspaceLaunchAction(url: url) { open(action) }
        }
        .alert("Assistant shortcut", isPresented: $showAssistantShortcut) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The native AI screen is unavailable from this shortcut. Approved assistant connections are unchanged.")
        }
        .sheet(isPresented: $exportPresented) { WorkspaceExportSheet(model: model) }
        .sheet(item: $capture) { value in
            TaskEditorSheet(draft: value, projects: model.projectChoices(forCapture: value.taskID == nil), parents: model.parentChoices,
                busy: model.isBusy, error: model.errorMessage, save: model.saveTaskEditor,
                confirm: model.confirmAction, discardReview: model.discardAction, cancel: model.discardEditor)
        }
        .sheet(item: $sessionSheet) { sheet in
            switch sheet {
            case .makeTime(let taskID):
                MakeTimeSheet(model: model, focus: taskID, weekly: tab == .week)
            case .move(let move):
                MakeTimeSheet(model: model, focus: move.session.taskId, move: move, weekly: tab == .week)
            case .chooseTask:
                NavigationStack {
                    List(model.sessionTaskChoices) { task in
                        Button(task.content.title) {
                            let start = filteredScheduleDay.flatMap { try? PlanningDay($0, timeZone: planningZone) }?
                                .instant(at: 9 * 60)
                            sessionSheet = .edit(WorkspaceSessionDraft(taskId: task.id, timeZone: planningZone,
                                start: tab == .week ? start ?? Date() : Date()))
                        }
                            .accessibilityIdentifier("session-task-\(task.id.rawValue)")
                    }
                    .navigationTitle("Choose a task")
                    .toolbar { Button("Cancel") { sessionSheet = nil } }
                }
            case let .edit(draft):
                WorkspaceSessionEditor(model: model, draft: draft,
                    projectTarget: model.projectTarget(for: draft.taskId), confirmDeadlineWarning: tab == .week)
            }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 600)
        #endif
    }

    private func open(_ action: WorkspaceLaunchAction) {
        projectPath = []
        switch action {
        case let .project(id): tab = .lists; projectPath = [id]
        case .today: tab = .today
        case let .schedule(day): selectedScheduleDay = day; filteredScheduleDay = day; tab = .week
        case .capture: tab = .today; capture = model.beginTaskEditor()
        case .weekPlanning: selectedScheduleDay = nil; filteredScheduleDay = nil; tab = .week; sessionSheet = .makeTime(nil)
        case .assistant: showAssistantShortcut = true
        }
    }

    private var reconciliation: some View {
        ReconciliationInboxView(model: model)
    }

    private var tasks: some View {
        RepositoryTodoWorkspace(model: model, showLocalActions: { tab = .outbox }) { id in
            guard let taskID = DomainID(rawValue: id.rawValue) else { return }
            sessionSheet = .makeTime(taskID)
        }
    }

    private var schedule: some View {
        TimelineView(.everyMinute) { context in
            agenda(at: context.date)
        }
    }

    private func agenda(at now: Date) -> some View {
        let projections = model.snapshot?.taskAndScheduleProjections()
        let tasks = projections?.tasks ?? []
        let titles = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.content.title) })
        let openTasks = tasks.filter { $0.content.status == .open }
        let open = Set(openTasks.map(\.id))
        let projection = projections?.schedule
        let eligible = Set(model.sessionTaskChoices.map(\.id))
        let bookings = PlanningBookings(sessions: projection?.sessions ?? [], now: now)
        let unbookedMinutes: [DomainID: Int] = Dictionary(uniqueKeysWithValues: openTasks.compactMap { task in
            guard let due = task.content.due,
                  let cutoff = try? SchedulingConstraintSolverV2.deadline(due, in: planningZone),
                  cutoff > now else { return nil }
            let needed = bookings.minutesToPlace(task, before: cutoff)
            return needed > 0 ? (task.id, needed) : nil
        })
        let estimatedTaskIDs = Set(openTasks.filter { $0.content.ticketPlanning.outstandingSeconds != nil }.map(\.id))
        let pageStart = (tab == .week ? selectedScheduleDay.flatMap { try? PlanningDay($0, timeZone: planningZone).interval.start } : nil) ?? now
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = planningZone
        let days = (0..<(tab == .week ? 7 : 1)).compactMap { offset -> PlanningDay? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: pageStart) else { return nil }
            return try? PlanningDay(containing: date, timeZone: planningZone)
        }
        let sessionOverlaps = projection?.overlappingSessionIDs ?? []
        let visibleDays = tab == .week && filteredScheduleDay != nil ? days.filter { $0.date == filteredScheduleDay } : days
        return List {
            if tab == .week {
                weekNavigator(days: days, calendar: calendar, now: now)
                if let scheduleIssue { Text(scheduleIssue).foregroundStyle(.orange) }
            }
            if !model.canScheduleSessions {
                Text("Preview only. Sync this workspace once to enable saved work sessions. Other bookings may be missing.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button { sessionSheet = .makeTime(nil) } label: {
                Label("Make time", systemImage: "calendar.badge.plus")
            }.disabled(model.isBusy || model.requiresReload)
                .accessibilityIdentifier("make-time")
            Button("Add work session") { sessionSheet = .chooseTask }
                .disabled(model.isBusy || model.requiresReload || !model.canScheduleSessions || eligible.isEmpty)
                .accessibilityIdentifier("session-add")
            if let projection {
                if tab == .history {
                    Section("All days") {
                        agendaRows(projection.agenda(openTaskIDs: open, timeZone: planningZone),
                                   titles: titles, open: open, eligible: eligible, now: now,
                                   unbookedMinutes: [:], estimatedTaskIDs: estimatedTaskIDs, interactive: false)
                    }
                } else {
                    let overdue = projection.deadlines.filter { deadline in
                        guard open.contains(deadline.taskId),
                              let cutoff = try? SchedulingConstraintSolverV2.deadline(deadline.due, in: planningZone)
                        else { return false }
                        return cutoff <= now
                    }
                    let overdueIDs = Set(overdue.map(\.taskId))
                    let overdueSection = Section("Overdue") {
                        ForEach(overdue) { item in
                            HStack(alignment: .center, spacing: 8) {
                                Text("\(titles[item.taskId] ?? "Task") · \(RepositoryWorkspaceModel.deadlineText(item.due))")
                                    .foregroundStyle(.orange)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if eligible.contains(item.taskId) {
                                    Button("Make time") { sessionSheet = .makeTime(item.taskId) }
                                        .font(.caption).buttonStyle(.borderless)
                                        .disabled(model.isBusy || model.requiresReload)
                                        .accessibilityIdentifier("make-time-overdue-\(item.taskId.rawValue)")
                                }
                                Button("Edit") { capture = model.beginTaskEditor(TaskPresentationID(rawValue: item.taskId.rawValue)) }
                                    .font(.caption).buttonStyle(.borderless)
                                    .disabled(model.isBusy || model.requiresReload)
                                    .accessibilityIdentifier("edit-overdue-\(item.taskId.rawValue)")
                            }
                        }
                    }
                    let showsFocusedCalendar = tab == .week && filteredScheduleDay != nil
                    if !showsFocusedCalendar && !overdue.isEmpty { overdueSection }
                    ForEach(visibleDays, id: \.date) { day in
                        let agenda = projection.agenda(on: day, openTaskIDs: open, timeZone: planningZone,
                            includeRetainedSessions: true)
                        let layout = filteredScheduleDay != nil && tab == .week
                            ? WorkspaceDayLayout(day: day, sessions: agenda.sessions) : nil
                        Section(day.interval.start.formatted(Date.FormatStyle(timeZone: planningZone).weekday(.wide).month().day())) {
                            if agenda.sessions.isEmpty && agenda.deadlines.allSatisfy({ overdueIDs.contains($0.taskId) }) {
                                Text("No deadlines or work sessions").foregroundStyle(.secondary)
                            }
                            if let layout {
                                WorkspaceDaySchedule(layout: layout, titles: titles, overlaps: sessionOverlaps,
                                    openTaskIDs: open, canAdjust: { canAdjustSchedule($0, eligible: eligible) },
                                    edit: editSchedule, replan: { session in
                                        guard let snapshot = model.snapshot, snapshot.scheduleProjection.sessions.contains(session),
                                              let move = SessionMove(session, in: snapshot),
                                              canAdjustSchedule(session, eligible: eligible) else { return }
                                        sessionSheet = .move(move)
                                    })
                            }
                            agendaRows(agenda, titles: titles, open: open, eligible: eligible, overdue: overdueIDs,
                                       now: now, unbookedMinutes: unbookedMinutes, estimatedTaskIDs: estimatedTaskIDs,
                                       interactive: true, workspaceOverlaps: sessionOverlaps,
                                       plottedSessions: Set(layout?.blocks.map(\.id) ?? []))
                        }
                    }
                    if showsFocusedCalendar && !overdue.isEmpty { overdueSection }
                }
            }
        }.listStyle(.plain)
    }

    private func weekNavigator(days: [PlanningDay], calendar: Calendar, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { stepSchedule(-1, days: days, calendar: calendar) } label: {
                    Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(filteredScheduleDay == nil ? "Previous seven days" : "Previous day")
                    .keyboardShortcut(.leftArrow, modifiers: [.option])
                Button("Today") {
                    selectedScheduleDay = nil
                    if filteredScheduleDay != nil { filteredScheduleDay = try? PlanningDay(containing: now, timeZone: planningZone).date }
                }.accessibilityIdentifier("reset-widget-schedule-date")
                Button { stepSchedule(1, days: days, calendar: calendar) } label: {
                    Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(filteredScheduleDay == nil ? "Next seven days" : "Next day")
                    .keyboardShortcut(.rightArrow, modifiers: [.option])
                Spacer()
                if filteredScheduleDay != nil {
                    Button("Show seven days") { filteredScheduleDay = nil }.accessibilityIdentifier("show-seven-days")
                }
            }.buttonStyle(.borderless)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.date) { day in
                        Button {
                            filteredScheduleDay = filteredScheduleDay == day.date ? nil : day.date
                        } label: {
                            VStack(spacing: 2) {
                                Text(day.interval.start, format: Date.FormatStyle(timeZone: planningZone).weekday(.abbreviated))
                                    .font(.caption)
                                Text(day.interval.start, format: Date.FormatStyle(timeZone: planningZone).day())
                                    .font(.body.weight(.medium))
                            }
                            .frame(minWidth: 42, minHeight: 44)
                            .background(filteredScheduleDay == day.date ? Color.surfaceAccentSelected : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                            .accessibilityLabel(day.interval.start.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: planningZone)))
                            .accessibilityAddTraits(filteredScheduleDay == day.date ? [.isSelected] : [])
                            .accessibilityIdentifier("schedule-day-\(day.date.rawValue)")
                    }
                }
            }
        }
    }

    private func stepSchedule(_ direction: Int, days: [PlanningDay], calendar: Calendar) {
        let focused = filteredScheduleDay.flatMap { date in days.first { $0.date == date } }
        guard let from = focused ?? days.first,
              let instant = calendar.date(byAdding: .day, value: direction * (focused == nil ? 7 : 1), to: from.interval.start),
              let day = try? PlanningDay(containing: instant, timeZone: planningZone) else { return }
        if focused != nil { filteredScheduleDay = day.date }
        if focused == nil || !days.contains(where: { $0.date == day.date }) { selectedScheduleDay = day.date }
        scheduleIssue = nil
    }

    private func canAdjustSchedule(_ session: SessionProjection, eligible: Set<DomainID>) -> Bool {
        model.canScheduleSessions && !model.isBusy && !model.requiresReload
            && eligible.contains(session.taskId) && session.pendingState == nil && session.localActionStatus == nil
            && model.snapshot?.entity(session.id)?.confirmedRevision != nil
    }

    private func editSchedule(_ session: SessionProjection, shift: TimeInterval, edge: WorkspaceScheduleEdge) {
        guard let snapshot = model.snapshot, let revision = snapshot.entity(session.id)?.confirmedRevision,
              snapshot.scheduleProjection.sessions.contains(session) else {
            scheduleIssue = "This booking changed. Open it again to review the latest times."
            return
        }
        let eligible = Set(model.sessionTaskChoices.map(\.id))
        guard shift == 0 || canAdjustSchedule(session, eligible: eligible) else {
            scheduleIssue = "Resolve this booking’s pending change before adjusting it."
            return
        }
        var draft = WorkspaceSessionDraft(record: session, revision: revision)
        guard let adjusted = WorkspaceDayLayout.adjusted(start: draft.start, end: draft.end, shift: shift, edge: edge) else {
            scheduleIssue = "A session must end after it starts."
            return
        }
        draft.start = adjusted.start
        draft.end = adjusted.end
        scheduleIssue = nil
        sessionSheet = .edit(draft)
    }

    @ViewBuilder private func agendaRows(_ schedule: ScheduleProjection, titles: [DomainID: String],
                                        open: Set<DomainID>, eligible: Set<DomainID>, overdue: Set<DomainID> = [],
                                        now: Date, unbookedMinutes: [DomainID: Int], estimatedTaskIDs: Set<DomainID>,
                                        interactive: Bool, workspaceOverlaps: Set<DomainID>? = nil,
                                        plottedSessions: Set<DomainID> = []) -> some View {
        let overlaps = workspaceOverlaps ?? schedule.overlappingSessionIDs
        ForEach(schedule.deadlines) { deadline in
            if !overdue.contains(deadline.taskId) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("\(titles[deadline.taskId] ?? "Task") · \(RepositoryWorkspaceModel.deadlineText(deadline.due))")
                            .accessibilityIdentifier("deadline-\(deadline.taskId.rawValue)")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if interactive && open.contains(deadline.taskId) {
                            if eligible.contains(deadline.taskId), unbookedMinutes[deadline.taskId] != nil {
                                Button("Make time") { sessionSheet = .makeTime(deadline.taskId) }
                                    .font(.caption).buttonStyle(.borderless)
                                    .disabled(model.isBusy || model.requiresReload)
                                    .accessibilityIdentifier("make-time-deadline-\(deadline.taskId.rawValue)")
                            }
                            Button("Edit") { capture = model.beginTaskEditor(TaskPresentationID(rawValue: deadline.taskId.rawValue)) }
                                .font(.caption).buttonStyle(.borderless)
                                .disabled(model.isBusy || model.requiresReload)
                                .accessibilityIdentifier("edit-deadline-\(deadline.taskId.rawValue)")
                        }
                    }
                    if interactive, let needed = unbookedMinutes[deadline.taskId] {
                        Text(estimatedTaskIDs.contains(deadline.taskId) ? "\(needed) min unbooked before deadline" : "No future work block booked yet")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        ForEach(schedule.sessions.filter { !plottedSessions.contains($0.id) }) { session in
            VStack(alignment: .leading, spacing: 6) {
                Button { sessionSheet = .edit(WorkspaceSessionDraft(record: session, revision: model.snapshot?.entity(session.id)?.confirmedRevision,
                        displayZone: planningZone)) } label: {
                    Text("\(titles[session.taskId] ?? "Task") · \(RepositoryWorkspaceModel.sessionText(session.timing, displayZone: planningZone))")
                        .accessibilityIdentifier("session-\(session.id.rawValue)")
                }.accessibilityIdentifier("session-open-\(session.id.rawValue)")
                if overlaps.contains(session.id) {
                    Label("Overlaps another work session. Edit to choose a different time.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                        .accessibilityIdentifier("session-overlap-\(session.id.rawValue)")
                }
                if interactive, open.contains(session.taskId),
                   case let .resolved(_, end, _) = session.timing, end.date <= now {
                    Text("Ended earlier · reschedule if unfinished")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let snapshot = model.snapshot, model.canScheduleSessions, open.contains(session.taskId),
                   let move = SessionMove(session, in: snapshot), model.recordBlockReason(session.id) == nil,
                   eligible.contains(session.taskId) {
                    Button("Find another time") { sessionSheet = .move(move) }
                        .font(.caption).accessibilityIdentifier("move-\(session.id.rawValue)")
                }
            }.buttonStyle(.borderless)
        }
    }

    private var importSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.importJournal == nil {

                #if os(macOS)
                Button("Choose Legacy Vault Folder...") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    panel.prompt = "Select Vault"
                    if panel.runModal() == .OK, let url = panel.url {
                        Task { await model.previewVaultImport(folderURL: url) }
                    }
                }
                .accessibilityIdentifier("import-choose-folder")
                #endif
                if isSynthetic {
                    Button("Preview baseline fixture") { Task { await model.previewBundledImport() } }
                        .accessibilityIdentifier("import-preview-baseline")
                    Button("Preview 205-task resume fixture") { Task { await model.previewBundledImport(resumeFixture: true) } }
                        .accessibilityIdentifier("import-preview-resume")
                }
                #if os(iOS)
                if !isSynthetic { Text("Folder import is available on Mac.") }
                #endif
                Spacer()
            }
            if let journal = model.importJournal {
                Text("\(journal.bundle.records.filter { $0.entityType == .task }.count) tasks · \(journal.bundle.records.filter { $0.entityType == .project }.count) projects · \(journal.bundle.records.filter { $0.entityType == .workSession }.count) unresolved sessions")
                    .font(.caption).accessibilityIdentifier("import-counts")
                Text("\(journal.status.rawValue) · \(journal.nextBatch)/\(journal.batches.count) batches · \(journal.appliedEntityCount) applied entities")
                    .font(.caption).accessibilityIdentifier("import-progress")
                if journal.status == .prepared || journal.status == .applying {
                    HStack {
                        Button("Confirm this exact preview") { approvedImportHash = journal.previewSha256 }
                            .accessibilityIdentifier("import-confirm")
                            .disabled(journal.bundle.hasBlockingExceptions)
                        Button(journal.nextBatch == 0 ? "Apply first batch" : "Resume next batch") {
                            Task { await model.applyImport(approvedHash: approvedImportHash ?? "") }
                        }.disabled(approvedImportHash != journal.previewSha256 || journal.bundle.hasBlockingExceptions)
                            .accessibilityIdentifier("import-apply")
                    }
                    Text(approvedImportHash == journal.previewSha256 ? "Exact preview confirmed" : "Review counts and evidence, then confirm this preview")
                        .font(.caption).accessibilityIdentifier("import-confirmation")
                }
                if journal.bundle.hasBlockingExceptions {
                    Text("Import blocked by unsafe source metadata. Original files and individual exception evidence are archived.")
                        .font(.caption).accessibilityIdentifier("import-blocking-exceptions")
                }
                HStack {
                    Button("Reconcile counts and source hashes") { Task { await model.reconcileImport() } }
                        .accessibilityIdentifier("import-reconcile")
                    if journal.status != .rolledBack {
                        Button("Roll back unchanged local import") { Task { await model.rollbackImport() } }
                            .accessibilityIdentifier("import-rollback")
                    }
                }
                if let warning = model.importSourceWarning {
                    Text(warning).font(.caption).accessibilityIdentifier("import-source-warning")
                }
                if let reconciliation = model.importReconciliation {
                    Text(reconciliation).font(.caption).accessibilityIdentifier("import-reconciliation")
                }
                List {
                    Text("Manifest SHA256: \((try? journal.bundle.manifestSha256) ?? "unreadable")").font(.caption)
                        .accessibilityIdentifier("import-source-hash")
                    Text("Preview SHA256: \(journal.previewSha256)").font(.caption).textSelection(.enabled)
                        .accessibilityIdentifier("import-preview-hash")
                    Text("Local import drafts await submission and confirmed revisions. No server import has run.").font(.caption)
                    Section("Warnings and preserved source evidence") {
                        Text("\(journal.bundle.exceptions.count) exceptions · \(journal.bundle.artifacts.count) original files retained")
                            .accessibilityIdentifier("import-exceptions")
                        ForEach(journal.bundle.sourceEvidence.filter { !$0.warnings.isEmpty }, id: \.sourceRecordId) { evidence in
                            Text("\(evidence.sourceRelativePath):\(evidence.sourceLineNumber) · \(evidence.warnings.joined(separator: "; "))").font(.caption)
                        }
                        ForEach(journal.bundle.excludedSources, id: \.sourceRecordId) { excluded in
                            Text("\(excluded.explanation) · \(excluded.sourceLineNumber.map { "line \($0)" } ?? "whole artifact"): \(excluded.rawLine ?? "opaque bytes retained")").font(.caption)
                        }
                    }
                }.listStyle(.plain)
            }
        }.buttonStyle(.bordered).disabled(model.isBusy || model.requiresReload)
    }

    private var outbox: some View {
        List {
            Section("Workspace info") { Text("Run / mode: \(runID)").font(.caption) }
            Section("Local actions") {
                ForEach(model.snapshot?.actionGroups ?? [], id: \.group.operationId) { row in
                    DisclosureGroup {
                        Button("Cancel local action") { Task { await model.cancelGroup(row.group.operationId) } }
                            .disabled(model.isBusy || row.status == .cancelled || row.status == .submitted)
                            .accessibilityIdentifier("cancel-local-action-\(row.group.operationId.value.rawValue)")
                        Text("Operation: \(row.group.operationId.value.rawValue)").font(.caption)
                        Text("Local confirmation: \(row.group.localConfirmationHash)").font(.caption)
                        if let inspection = model.actionInspection(row) { TaskActionInspectionDetails(value: inspection) }
                    } label: {
                        Text("\(row.status.rawValue) · \(row.group.preview.taskCount) tasks · \(row.group.preview.sessionCount) sessions")
                            .accessibilityIdentifier("local-action-\(row.group.operationId.value.rawValue)")
                    }
                }
            }
            Section("Local outbox") {
                Text("States: pending, in_flight, conflict, permission_required")
                    .accessibilityIdentifier("outbox-states")
                ForEach(model.snapshot?.outbox ?? [], id: \.clientEntryId) { item in
                    outboxRow(item)
                }
            }
            #if DEBUG
            if isSynthetic {
                Section("Synthetic cache ingestion") {
                    Text("Stage an edit on Synthetic plan, then ingest a higher synthetic confirmed revision. This preserves the draft and produces a real repository conflict. No server receipt is simulated.")
                    Button("Ingest synthetic higher revision") { Task { await model.ingestSyntheticConflict() } }
                        .accessibilityIdentifier("ingest-synthetic-conflict")
                        .disabled(model.isBusy || model.snapshot?.pendingState(for: SyntheticWorkspaceSeed.conflictTaskID) != .pending)
                }
            }
            #endif
        }.listStyle(.plain)
        .confirmationDialog("Discard this saved change?", isPresented: Binding(
            get: { discardRequest != nil }, set: { if !$0 { discardRequest = nil } }
        ), titleVisibility: .visible, presenting: discardRequest) { request in
            Button("Discard draft", role: .destructive) {
                Task { await model.resolveConflict(request.item, reviewedRevision: request.revision, reapply: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the local draft. Dependent changes stay in the Outbox for review.")
        }
    }

    private func outboxRow(_ item: OutboxItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.state.rawValue).accessibilityIdentifier("outbox-state-\(item.request.entityId.rawValue)")
            if item.state == .conflict, let record = model.snapshot?.entity(item.request.entityId)?.confirmed {
                conflictReview(item, record: record)
            } else if item.state == .permissionRequired, let entity = model.snapshot?.entity(item.request.entityId) {
                Text("Access is required. Your change is saved on this device. Retry after access returns.")
                Button("Retry sync") { Task { await model.retryAfterPermission(item) } }
                    .accessibilityIdentifier("retry-permission-\(item.request.entityId.rawValue)")
                    .disabled(model.isBusy || model.requiresReload || (entity.confirmedRevision ?? 0) != item.request.expectedRevision)
                discardButton(item, revision: entity.confirmedRevision ?? 0)
            } else if item.isRejectedProjectCreation, model.snapshot?.entity(item.request.entityId)?.confirmed == nil {
                Text("This project couldn’t sync. Its new tasks and work sessions are saved on this device.")
                Button("Retry project sync") { Task { await model.retryProjectCreation(item) } }
                    .disabled(model.isBusy || model.requiresReload)
                discardButton(item, revision: 0)
            } else if item.state == .conflict, [MutationAction.createTask, .createSession].contains(item.request.action), !item.hasUnavailableSessionTask {
                Text("This change couldn’t sync. Its draft is saved for review.")
                discardButton(item, revision: 0)
            } else if item.hasUnavailableSessionTask || item.wasRemovedFromSnapshot {
                Text(item.hasUnavailableSessionTask ? "This work session’s task is no longer available." : "This record is no longer available on the server.")
                discardButton(item, revision: 0)
            }
            Text("Entry: \(item.clientEntryId.rawValue) · mutation: \(item.request.mutationId.rawValue) · entity: \(item.request.entityId.rawValue)")
            Text("\(item.request.action.rawValue) · expected revision \(item.request.expectedRevision) · attempts \(item.attempts) · created \(item.clientCreatedAt.rawValue)")
            Text(String(decoding: item.requestBytes, as: UTF8.self))
                .accessibilityIdentifier("outbox-bytes-\(item.request.entityId.rawValue)")
            Text(isSynthetic ? (item.lastError.map(errorText) ?? "No error") : (item.lastError == nil ? "" : "Change needs review"))
                .accessibilityIdentifier("outbox-error-\(item.request.entityId.rawValue)")
        }.font(.caption).textSelection(.enabled).buttonStyle(.borderless)
    }

    private func discardButton(_ item: OutboxItem, revision: Int64) -> some View {
        Button("Discard draft…", role: .destructive) { discardRequest = (item, revision) }
            .disabled(model.isBusy || model.requiresReload)
    }

    @ViewBuilder private func conflictReview(_ item: OutboxItem, record: DomainRecord) -> some View {
        let revision = record.metadata.revision
        let deleted = record.metadata.deletedAt != nil
        Text(deleted ? "Deleted on server at revision \(revision)" : "Server revision \(revision)")
        if let fields = item.request.data {
            let serverValues = RepositoryWorkspaceModel.conflictServerValues(for: record, fields: Array(fields.keys))
            ForEach(fields.keys.sorted(), id: \.self) { field in
                Text("\(field) · Your draft: \(errorText(fields[field] ?? .null))")
                if !deleted {
                    switch serverValues[field] ?? .unavailable {
                    case .value(.null):
                        Text("Current server value: null (not set)")
                    case let .value(val):
                        Text("Current server value: \(errorText(val))")
                    case .unavailable:
                        Text("Current server value: unavailable")
                    }
                }
            }
        } else {
            Text("Your draft: \(item.request.action.rawValue)")
            if !deleted, case let .task(task) = record { Text("Current server status: \(task.content.status.rawValue)") }
        }
        if item.request.action == .createProject {
            Text("Discarding this draft keeps its new tasks and work sessions in the Outbox for review.")
        }
        discardButton(item, revision: revision)
        if !deleted, revision > item.request.expectedRevision,
           [.updateTask, .completeTask, .reopenTask, .updateProject, .updateSession].contains(item.request.action) {
            Button("Reapply against revision \(revision)") {
                Task { await model.resolveConflict(item, reviewedRevision: revision, reapply: true) }
            }
        }
    }

    private func errorText(_ value: JSONValue) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? String(decoding: encoder.encode(value), as: UTF8.self)) ?? "Unreadable error"
    }

}
