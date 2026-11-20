import SwiftUI
import NextDomain

struct RepositoryWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let isSynthetic: Bool
    let runID: String
    @State private var tab = 0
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
                if runID == "production" || runID.isEmpty {
                    Text("Next Workspace")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("synthetic-workspace")
                } else {
                    Text("Synthetic workspace (\(runID))")
                        .font(.caption)
                        .accessibilityIdentifier("synthetic-workspace")
                }

                Picker("Workspace section", selection: $tab) {
                    Text("Tasks").tag(0); Text("Schedule").tag(1); Text("Outbox").tag(2); Text("Import").tag(3)
                    Text("Reconciliation\(model.deadlineConflicts.isEmpty && model.proposals.filter { $0.status == .pending }.isEmpty ? "" : " (\(model.deadlineConflicts.count + model.proposals.filter { $0.status == .pending }.count))")").tag(4)
                }.pickerStyle(.segmented).accessibilityIdentifier("workspace-section")

                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red).accessibilityIdentifier("repository-error")
                    if model.requiresReload {
                        Button("Reload saved changes") { Task { await model.refresh() } }
                            .disabled(model.isBusy).accessibilityIdentifier("repository-reload")
                    }
                }
                if tab == 0 { tasks }
                else if tab == 1 { schedule }
                else if tab == 2 { outbox }
                else if tab == 3 { importSection }
                else { reconciliation }
            }.padding(.horizontal)
            .navigationTitle(tab == 0 ? "To-do" : (tab == 4 ? "Reconciliation" : "Workspace diagnostics"))
        }
        .sheet(item: $sessionSheet) { sheet in
            switch sheet {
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
        RepositoryTodoWorkspace(model: model, showLocalActions: { tab = 2 })
    }

    private var schedule: some View {
        List {
            Section("Deadlines · task facts") {
                ForEach(model.snapshot?.scheduleProjection.deadlines ?? []) { deadline in
                    Text("\(deadline.taskId.rawValue) · \(dueText(deadline.due))")
                        .accessibilityIdentifier("deadline-\(deadline.taskId.rawValue)")
                }
            }
            Section("Work sessions") {
                Button("Add work session") { sessionSheet = .chooseTask }
                    .disabled(model.isBusy || model.requiresReload || model.sessionTaskChoices.isEmpty)
                    .accessibilityIdentifier("session-add")

                ForEach(model.snapshot?.scheduleProjection.sessions ?? []) { session in
                    Button { sessionSheet = .edit(WorkspaceSessionDraft(record: session, revision: model.snapshot?.entity(session.id)?.confirmedRevision)) } label: {
                        Text("\(session.taskId.rawValue) · \(timingText(session.timing))")
                            .accessibilityIdentifier("session-\(session.id.rawValue)")
                    }.accessibilityIdentifier("session-open-\(session.id.rawValue)")
                }
            }
        }.listStyle(.plain)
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

    private func dueText(_ due: DueValue) -> String {
        switch due {
        case let .date(date): "Deadline date: \(date.rawValue) (date only)"
        case let .instant(at): "Deadline instant: \(at.rawValue)"
        }
    }

    private func timingText(_ timing: SessionTiming) -> String {
        switch timing {
        case let .resolved(start, end, zone): "Resolved session: \(start.rawValue) – \(end.rawValue) · \(zone)"
        case let .legacyLocalUnresolved(date, start, end, zone):
            "Unresolved local session: \(date.rawValue) · minutes \(start)–\(end) · zone \(zone ?? "unknown"). No instant inferred."
        }
    }
}


private enum WorkspaceSessionSheet: Identifiable {
    case chooseTask
    case edit(WorkspaceSessionDraft)

    var id: String {
        switch self {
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
            DatePicker("Start", selection: $draft.start).accessibilityIdentifier("session-editor-start").environment(\.timeZone, TimeZone(identifier: draft.zone) ?? .gmt)
            DatePicker("End", selection: $draft.end).accessibilityIdentifier("session-editor-end").environment(\.timeZone, TimeZone(identifier: draft.zone) ?? .gmt)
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
                        end: draft.end, timeZoneId: draft.zone, reviewedRevision: draft.revision) { dismiss() } }
                }.disabled(model.isBusy || draft.end <= draft.start || TimeZone(identifier: draft.zone) == nil).accessibilityIdentifier("session-editor-save")
                if draft.sessionId != nil { Button("Delete", role: .destructive) { confirmDeletion = true }.accessibilityIdentifier("session-editor-delete") }
            }.buttonStyle(.borderless)
        }.padding().frame(minWidth: 360)
        .confirmationDialog("Delete this work session?", isPresented: $confirmDeletion) {
            Button("Delete work session", role: .destructive) {
                Task { if let id = draft.sessionId, let revision = draft.revision,
                    await model.deleteWorkSession(id: id, reviewedRevision: revision) { dismiss() } }
            }
        }
    }
}
