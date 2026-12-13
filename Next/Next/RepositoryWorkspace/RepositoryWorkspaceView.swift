import SwiftUI
import NextDomain

struct RepositoryWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let isSynthetic: Bool
    let runID: String
    private enum SectionName: String {
        case today = "Today", week = "Week", lists = "Lists", history = "All days"
        case outbox = "Outbox", imports = "Import", reconciliation = "Reconciliation"
    }
    @State private var tab = SectionName.lists
    @State private var capture: TaskEditorDraft?
    @State private var approvedImportHash: String?
    @State private var sessionSheet: WorkspaceSessionSheet?

    init(model: RepositoryWorkspaceModel, runID: String = "production", isSynthetic: Bool = false) {
        self.model = model
        self.runID = runID
        self.isSynthetic = isSynthetic
    }

    var body: some View {
        NavigationStack {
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
        }
        .sheet(item: $capture) { value in
            TaskEditorSheet(draft: value, projects: model.projectChoices, parents: model.parentChoices,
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
                        Button(task.content.title) { sessionSheet = .edit(WorkspaceSessionDraft(taskId: task.id)) }
                            .accessibilityIdentifier("session-task-\(task.id.rawValue)")
                    }
                    .navigationTitle("Choose a task")
                    .toolbar { Button("Cancel") { sessionSheet = nil } }
                }
            case let .edit(draft):
                WorkspaceSessionEditor(model: model, draft: draft)
            }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 600)
        #endif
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
        let tasks = model.tasks
        let titles = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.content.title) })
        let open = Set(tasks.filter { $0.content.status == .open }.map(\.id))
        let projection = model.snapshot?.scheduleProjection
        let eligible = Set(model.sessionTaskChoices.map(\.id))
        let days = (0..<(tab == .week ? 7 : 1)).compactMap { offset -> PlanningDay? in
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: now) else { return nil }
            return try? PlanningDay(containing: date, timeZone: .current)
        }
        return List {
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
                        agendaRows(projection.agenda(openTaskIDs: open, timeZone: .current),
                                   titles: titles, open: open, eligible: eligible)
                    }
                } else {
                    let overdue = projection.deadlines.filter { deadline in
                        guard open.contains(deadline.taskId),
                              let cutoff = try? SchedulingConstraintSolverV2.deadline(deadline.due, in: .current)
                        else { return false }
                        return cutoff <= now
                    }
                    let overdueIDs = Set(overdue.map(\.taskId))
                    if !overdue.isEmpty {
                        Section("Overdue") {
                            ForEach(overdue) { item in
                                Text("\(titles[item.taskId] ?? "Task") · \(RepositoryWorkspaceModel.deadlineText(item.due))")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    ForEach(days, id: \.date) { day in
                        let agenda = projection.agenda(on: day, openTaskIDs: open, timeZone: .current)
                        Section(day.interval.start.formatted(.dateTime.weekday(.wide).month().day())) {
                            if agenda.sessions.isEmpty && agenda.deadlines.allSatisfy({ overdueIDs.contains($0.taskId) }) {
                                Text("No deadlines or work sessions").foregroundStyle(.secondary)
                            }
                            agendaRows(agenda, titles: titles, open: open, eligible: eligible, overdue: overdueIDs)
                        }
                    }
                }
            }
        }.listStyle(.plain)
    }

    @ViewBuilder private func agendaRows(_ schedule: ScheduleProjection, titles: [DomainID: String],
                                        open: Set<DomainID>, eligible: Set<DomainID>, overdue: Set<DomainID> = []) -> some View {
        ForEach(schedule.deadlines) { deadline in
            if !overdue.contains(deadline.taskId) {
                Text("\(titles[deadline.taskId] ?? "Task") · \(RepositoryWorkspaceModel.deadlineText(deadline.due))")
                    .accessibilityIdentifier("deadline-\(deadline.taskId.rawValue)")
            }
        }
        ForEach(schedule.sessions) { session in
            VStack(alignment: .leading, spacing: 6) {
                Button { sessionSheet = .edit(WorkspaceSessionDraft(record: session, revision: model.snapshot?.entity(session.id)?.confirmedRevision)) } label: {
                    Text("\(titles[session.taskId] ?? "Task") · \(RepositoryWorkspaceModel.sessionText(session.timing, displayZone: .current))")
                        .accessibilityIdentifier("session-\(session.id.rawValue)")
                }.accessibilityIdentifier("session-open-\(session.id.rawValue)")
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.state.rawValue).accessibilityIdentifier("outbox-state-\(item.request.entityId.rawValue)")
                        if item.state == .conflict, let record = model.snapshot?.entity(item.request.entityId)?.confirmed {
                            conflictReview(item, record: record)
                        } else if item.state == .conflict, item.request.action == .createTask {
                            Text("This task could not sync. Discarding the draft leaves its work blocks in the Outbox for review.")
                            Button("Discard task draft", role: .destructive) {
                                Task { await model.resolveConflict(item, reviewedRevision: 0, reapply: false) }
                            }
                        } else if item.hasUnavailableSessionTask || item.wasRemovedFromSnapshot {
                            Text(item.hasUnavailableSessionTask ? "This work session’s task is no longer available." : "This record is no longer available on the server.")
                            Button("Discard draft") { Task { await model.resolveConflict(item, reviewedRevision: 0, reapply: false) } }
                        }
                        Text("Entry: \(item.clientEntryId.rawValue) · mutation: \(item.request.mutationId.rawValue) · entity: \(item.request.entityId.rawValue)")
                        Text("\(item.request.action.rawValue) · expected revision \(item.request.expectedRevision) · attempts \(item.attempts) · created \(item.clientCreatedAt.rawValue)")
                        Text(String(decoding: item.requestBytes, as: UTF8.self))
                            .accessibilityIdentifier("outbox-bytes-\(item.request.entityId.rawValue)")
                        Text(item.lastError.map(errorText) ?? "No error")
                            .accessibilityIdentifier("outbox-error-\(item.request.entityId.rawValue)")
                    }.font(.caption).textSelection(.enabled)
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
    }

    @ViewBuilder private func conflictReview(_ item: OutboxItem, record: DomainRecord) -> some View {
        let revision = record.metadata.revision
        let deleted = record.metadata.deletedAt != nil
        Text(deleted ? "Deleted on server at revision \(revision)" : "Server revision \(revision)")
        if let fields = item.request.data {
            let canonical = (try? JSONEncoder().encode(record)).flatMap { try? JSONDecoder().decode(JSONObject.self, from: $0) } ?? [:]
            ForEach(fields.keys.sorted(), id: \.self) { field in
                Text("\(field) · Your draft: \(errorText(fields[field] ?? .null))")
                if !deleted { Text("Current server value: \(errorText(canonical[field] ?? .null))") }
            }
        } else {
            Text("Your draft: \(item.request.action.rawValue)")
            if !deleted, case let .task(task) = record { Text("Current server status: \(task.content.status.rawValue)") }
        }
        Button("Discard draft") { Task { await model.resolveConflict(item, reviewedRevision: revision, reapply: false) } }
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

private enum WorkspaceSessionSheet: Identifiable {
    case makeTime(DomainID?), chooseTask
    case edit(WorkspaceSessionDraft)
    case move(SessionMove)

    var id: String {
        switch self {
        case .makeTime(let taskID): "make-time-" + (taskID?.rawValue ?? "")
        case .move(let move): "move-" + move.session.id.rawValue
        case .chooseTask: "choose-task"
        case let .edit(draft): draft.id.uuidString
        }
    }
}

private struct WorkspaceSessionDraft {
    let id = UUID()
    let sessionId: DomainID?
    let taskId: DomainID
    let revision: Int64?
    var start: Date
    var end: Date
    var zone: String
    var review: MakeTimeReview?
    init(choice: MakeTimePlan.Choice) {
        taskId = choice.taskID
        sessionId = choice.review.move?.session.id
        revision = choice.review.move?.revision
        zone = choice.review.day.calendar.timeZone.identifier
        start = choice.start
        end = choice.end
        review = choice.review
    }
    init(taskId: DomainID) {
        self.taskId = taskId; sessionId = nil; revision = nil
        start = Date(); end = start.addingTimeInterval(3600); zone = TimeZone.current.identifier
    }
    init(record: SessionProjection, revision: Int64?) {
        sessionId = record.id; taskId = record.taskId; self.revision = revision
        if case let .resolved(start, end, zone) = record.timing {
            self.start = start.date; self.end = end.date; self.zone = zone
        } else {
            start = Date(); end = start.addingTimeInterval(3600); zone = TimeZone.current.identifier
        }
    }
}
private struct WorkspaceSessionEditor: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: WorkspaceSessionDraft
    @State private var confirmDeletion = false
    var body: some View {
        Form {
            Text(draft.sessionId == nil ? "Add work session" : "Edit work session").font(.headline).accessibilityIdentifier("session-editor-heading")
            if let task = model.tasks.first(where: { $0.id == draft.taskId }) {
                Text(task.content.title).font(.title3)
            }
            if let id = draft.sessionId, let session = model.snapshot?.scheduleProjection.sessions.first(where: { $0.id == id }) {
                if case let .resolved(start, end, _) = session.timing {
                    DisclosureGroup("Saved times in UTC") {
                        Text("\(start.date.ISO8601Format()) – \(end.date.ISO8601Format())")
                            .font(.caption).accessibilityIdentifier("session-saved-instants")
                    }
                } else {
                    Text("This imported time has no confirmed instant. Choose both times before saving.")
                        .foregroundStyle(.orange)
                }
            }
            DatePicker("Start", selection: $draft.start).accessibilityIdentifier("session-editor-start").environment(\.timeZone, TimeZone(identifier: draft.zone) ?? .gmt)
            if let move = draft.review?.move {
                Text("Ends \(draft.end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: draft.zone) ?? .gmt))) · Original duration preserved")
                    .onChange(of: draft.start) { _, start in
                        let adjusted = SessionMove.adjustedInterval(from: start, duration: move.original.duration)
                        if draft.start != adjusted.start { draft.start = adjusted.start }
                        draft.end = adjusted.end
                    }
            } else {
                DatePicker("End", selection: $draft.end).accessibilityIdentifier("session-editor-end").environment(\.timeZone, TimeZone(identifier: draft.zone) ?? .gmt)
            }
            HStack {
                TextField("IANA time zone", text: $draft.zone).submitLabel(.done).accessibilityIdentifier("session-editor-zone")
                if !draft.zone.isEmpty {
                    Button { draft.zone = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.borderless).accessibilityLabel("Clear time zone").accessibilityIdentifier("session-editor-clear-zone")
                }
            }
            Text("Changing the display zone preserves these instants. Task deadlines are independent.").font(.caption)
            if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }
                Button("Save") {
                    Task { if await model.saveWorkSession(id: draft.sessionId, taskId: draft.taskId, start: draft.start,
                        end: draft.end, timeZoneId: draft.zone, reviewedRevision: draft.revision, review: draft.review) { dismiss() } }
                }.disabled(model.isBusy || draft.end <= draft.start || TimeZone(identifier: draft.zone) == nil).accessibilityIdentifier("session-editor-save")
                if draft.sessionId != nil && draft.review == nil { Button("Delete", role: .destructive) { confirmDeletion = true }.accessibilityIdentifier("session-editor-delete") }
            }.buttonStyle(.borderless)
        }.formStyle(.grouped)
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 400)
        #endif
        .confirmationDialog("Delete this work session?", isPresented: $confirmDeletion) {
            Button("Delete work session", role: .destructive) {
                Task { if let id = draft.sessionId, let revision = draft.revision,
                    await model.deleteWorkSession(id: id, reviewedRevision: revision) { dismiss() } }
            }
        }
    }
}

struct MakeTimeSheet: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    private struct Opening: Identifiable {
        let id = UUID()
        var start: Date
        var end: Date
    }
    @State private var openings: [Opening]
    @State private var splitWork = true
    let move: SessionMove?
    @State private var selection: PlanningSelection
    @State private var choice: MakeTimePlan.Choice?
    @State private var blockLimit: Int?

    init(model: RepositoryWorkspaceModel, focus: DomainID? = nil, move: SessionMove? = nil, weekly: Bool = false) {
        self.move = move
        self.model = model
        _selection = State(initialValue: PlanningSelection(focus: focus))
        let next = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 300).rounded(.down) * 300 + 300)
        let hour = Calendar.current.component(.hour, from: next)
        let first = (9..<22).contains(hour) ? next
            : Calendar.current.nextDate(after: next, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime) ?? next
        let initial = weekly ? Self.preset(days: 7, starting: Date()) : [Opening(start: first, end: first.addingTimeInterval(7200))]
        _openings = State(initialValue: initial)
    }

    private static func preset(days: Int, starting date: Date) -> [Opening] {
        let calendar = Calendar.current
        var anchor = date
        if days == 1, calendar.isDateInToday(anchor), calendar.component(.hour, from: Date()) >= 17 {
            anchor = calendar.date(byAdding: .day, value: 1, to: anchor) ?? anchor
        }
        return (0..<days).flatMap { offset -> [Opening] in
            guard let date = calendar.date(byAdding: .day, value: offset, to: anchor) else { return [] }
            return [(9, 12), (13, 17)].compactMap { lower, upper in
                guard let a = calendar.date(bySettingHour: lower, minute: 0, second: 0, of: date),
                      let b = calendar.date(bySettingHour: upper, minute: 0, second: 0, of: date) else { return nil }
                return Opening(start: a, end: b)
            }
        }
    }

    private var availabilityFields: some View {
        Group {
            HStack {
                Button("Full day") { openings = Self.preset(days: 1, starting: openings.first?.start ?? Date()) }
                Spacer()
                Button("Seven days") { openings = Self.preset(days: 7, starting: openings.first?.start ?? Date()) }
            }.buttonStyle(.borderless)
            Text("Presets replace these hours with 9–12 and 1–5, starting on the first date. Remove any time you want to keep free.")
                .font(.caption).foregroundStyle(.secondary)
            if let first = openings.first {
                Text(first.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                     (openings.last?.end ?? first.end).formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
            }
            DisclosureGroup("Edit hours · \(openings.count) openings") {
                ForEach($openings) { $opening in
                    DisclosureGroup {
                        DatePicker("From", selection: $opening.start)
                            .onChange(of: opening.start) { old, new in
                                opening.end = new.addingTimeInterval(max(900, opening.end.timeIntervalSince(old)))
                            }
                        DatePicker("Until", selection: $opening.end)
                        if openings.count > 1 {
                            Button("Remove opening") {
                                let id = opening.id
                                openings.removeAll { $0.id == id }
                            }.buttonStyle(.borderless)
                        }
                    } label: {
                        Text(opening.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                             opening.end.formatted(date: .omitted, time: .shortened))
                            .monospacedDigit()
                    }
                }
            }
            Button("Add opening") {
                guard let last = openings.last else { return }
                let next = last.end.addingTimeInterval(1800)
                openings.append(Opening(start: next, end: next.addingTimeInterval(3600)))
            }.buttonStyle(.borderless)
            if move == nil { Toggle("Split estimated work across openings", isOn: $splitWork) }
        }
    }

    private func preview(_ snapshot: RepositorySnapshot, _ candidates: [TaskProjection]) -> MakeTimePlan? {
        guard openings.allSatisfy({ $0.start < $0.end }) else { return nil }
        return try? MakeTimePlan(snapshot: snapshot, tasks: candidates,
            windows: openings.map { DateInterval(start: $0.start, end: $0.end) }, zone: .current, now: Date(),
            blockLimit: selection.focus == nil ? nil : blockLimit, splitWork: splitWork, move: move)
    }

    var body: some View {
        let tasks = model.sessionTaskChoices.filter { $0.content.status == .open }
        VStack(spacing: 0) {
            HStack {
                Text(move == nil ? "Make time" : "Find another time").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityIdentifier("make-time-close")
            }.padding(.horizontal, 20).padding(.vertical, 12).background(.background)
            Divider()
            Form {
                Section("When are you free?") {
                    availabilityFields
                    if let move {
                        Text("Replace \(RepositoryWorkspaceModel.sessionText(move.session.timing, displayZone: .current))")
                        Text("Choose one alternative. Save moves only this block and keeps its duration.")
                            .font(.caption)
                    } else {
                        Picker("Focus", selection: $selection.focus) {
                            Text("All open tasks").tag(DomainID?.none)
                            ForEach(tasks) { task in Text(task.content.title).tag(Optional(task.id)) }
                        }
                        .accessibilityIdentifier("make-time-focus")
                        .onChange(of: selection.focus) { _, _ in blockLimit = nil }
                        if selection.focus != nil {
                            Picker("Block length", selection: $blockLimit) {
                                Text("All remaining work").tag(Int?.none)
                                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                                    Text("Up to \(minutes) min").tag(Optional(minutes))
                                }
                            }
                        }
                        if selection.focus == nil, !tasks.isEmpty {
                            let included = selection.candidates(in: tasks).count
                            DisclosureGroup("\(included) of \(tasks.count) tasks included") {
                                Text("Changes apply only to this preview. Existing bookings stay in place.")
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(tasks) { task in
                                    Toggle(task.content.title, isOn: Binding(
                                        get: { !selection.excluded.contains(task.id) },
                                        set: { include in
                                            if include { selection.excluded.remove(task.id) }
                                            else { selection.excluded.insert(task.id) }
                                        }
                                    )).accessibilityIdentifier("include-\(task.id.rawValue)")
                                }
                                if included < tasks.count {
                                    Button("Include all tasks") { selection.excluded.removeAll() }
                                }
                            }
                        }
                    }
                    if !model.canScheduleSessions {
                        Text("Preview only · Sync required to verify existing bookings and save.").foregroundStyle(.orange)
                    } else if tasks.contains(where: { $0.confirmedRevision == nil }) {
                        Text("New tasks and their blocks are saved locally. Tasks sync first.").font(.caption)
                    }
                    Text("Next bookings only · \(TimeZone.current.identifier)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let snapshot = model.snapshot {
                    let candidates = selection.candidates(in: tasks)
                    let plan = preview(snapshot, candidates)
                    if candidates.isEmpty && selection.focus == nil && !tasks.isEmpty {
                        Text("Include a task to see suggestions.")
                    } else if candidates.isEmpty {
                        Text("No eligible open tasks. Check More → Outbox for pending changes.")
                    } else if let plan {
                        Section(move == nil ? "Suggested plan" : "Alternatives") {
                            if move == nil {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("\(plan.proposedMinutes) min suggested · \(plan.freeMinutes) min available")
                                        .font(.subheadline).monospacedDigit()
                                    if plan.shortfall > 0 {
                                        Text("At least \(plan.shortfall) min short across these openings and deadlines")
                                            .foregroundStyle(.orange).font(.callout.weight(.medium))
                                    }
                                    if !plan.tradeoffs.isEmpty {
                                        Text("Other deadlines if you accept this plan").font(.caption.bold())
                                        ForEach(plan.tradeoffs.indices, id: \.self) { index in
                                            Text(plan.tradeoffs[index]).font(.callout).foregroundStyle(.orange)
                                        }
                                    }
                                    if plan.freeMinutes > 0 {
                                        ProgressView(value: Double(plan.proposedMinutes), total: Double(plan.freeMinutes))
                                            .accessibilityLabel("Suggested time")
                                    }
                                }
                                if plan.choices.isEmpty {
                                    Text(plan.unplaced.isEmpty ? "Estimated work already has time booked." : "No block fits. Try different hours or focus on one task to book a shorter block.")
                                }
                            }
                            ForEach(plan.choices) { item in
                                Button { choice = item } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.review.task.content.title).font(.headline)
                                            Text(item.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                                                 item.end.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                                            Text(item.reason).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .disabled(!model.canScheduleSessions || model.isBusy || model.requiresReload)
                                .accessibilityHint("Review or adjust this block before saving.")
                                .accessibilityIdentifier("make-time-\(item.taskID.rawValue)-\(Int(item.start.timeIntervalSince1970))")
                            }
                        }
                        if !plan.unplaced.isEmpty {
                            Section("Needs a decision") {
                                if selection.focus == nil {
                                    Text("Choose a focus to try a shorter block.").font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(plan.unplaced.indices, id: \.self) { Text(plan.unplaced[$0]) }
                            }
                        }
                    } else {
                        Text("Keep each opening within one day and include at least one future minute.")
                    }
                }
            }
            .formStyle(.grouped)
            .onChange(of: model.snapshot?.scheduleProjection.sessions) { _, sessions in
                if let move, let sessions, !sessions.contains(move.session) { dismiss() }
            }
            .sheet(item: $choice) { item in
                WorkspaceSessionEditor(model: model, draft: WorkspaceSessionDraft(choice: item))
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 500, idealHeight: 640)
        #endif
    }
}
