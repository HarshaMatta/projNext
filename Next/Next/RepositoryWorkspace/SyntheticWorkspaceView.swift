#if DEBUG
import SwiftUI
import Combine
import NextDomain

/// Shared by every synthetic window in this process. A reset is applied once before opening SQLite.
@MainActor final class SyntheticWorkspaceSession: ObservableObject {
    @Published private(set) var model: RepositoryWorkspaceModel?
    @Published private(set) var failure: String?
    private var started = false
    func open(_ configuration: SyntheticWorkspaceConfiguration) async {
        guard !started else { return }
        started = true
        do {
            let repository = try await SyntheticWorkspaceSeed.open(configuration)
            let ready = RepositoryWorkspaceModel(repository: repository)
            await ready.refresh(); model = ready
        } catch { failure = String(describing: error) }
    }
}

struct SyntheticWorkspaceRoot: View {
    let configuration: SyntheticWorkspaceConfiguration
    @ObservedObject var session: SyntheticWorkspaceSession
    var body: some View {
        Group {
            if let model = session.model { RepositoryWorkspaceView(model: model, runID: configuration.runID) }
            else if let failure = session.failure { Text("Synthetic workspace unavailable: \(failure)").accessibilityIdentifier("synthetic-open-error") }
            else { ProgressView("Opening synthetic repository") }
        }
        .task { await session.open(configuration) }
    }
}

struct RepositoryWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let runID: String
    @State private var tab = 0
    @State private var approvedImportHash: String?
    @State private var editor: TaskEditorSelection?
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Text("Synthetic workspace · \(runID)")
                    .font(.caption).accessibilityIdentifier("synthetic-workspace")
                Text("Local Debug data. No server connection.").font(.caption)
                Picker("Workspace section", selection: $tab) {
                    Text("Tasks").tag(0); Text("Schedule").tag(1); Text("Outbox").tag(2); Text("Import").tag(3)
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
                else { importSection }
            }.padding(.horizontal)
            .navigationTitle("Repository workspace")
            .toolbar {
                Button("Add task") { editor = TaskEditorSelection(task: nil) }
                    .disabled(model.isBusy || model.requiresReload || model.snapshot == nil).accessibilityIdentifier("add-task")
            }
            .sheet(item: $editor) { selection in
                RepositoryTaskEditor(model: model, task: selection.task)
            }
        }
    }
    private var tasks: some View {
        List {
            ForEach(model.tasks) { task in
                VStack(alignment: .leading, spacing: 6) {
                    Text(task.content.title).font(.headline).accessibilityIdentifier("task-title-\(task.id.rawValue)")
                    Text(model.projectTitle(task.content.projectId)).accessibilityIdentifier("task-project-\(task.id.rawValue)")
                    Text(task.content.descriptionMarkdown).accessibilityIdentifier("task-description-\(task.id.rawValue)")
                    Text(task.content.status.rawValue).accessibilityIdentifier("task-status-\(task.id.rawValue)")
                    Text("ID: \(task.id.rawValue) · confirmed revision: \(task.confirmedRevision.map(String.init) ?? "none") · local version: \(task.localVersion)")
                        .font(.caption).textSelection(.enabled)
                    if let reason = model.blockReason(task) {
                        Text(reason).font(.caption).accessibilityIdentifier("task-blocked-\(task.id.rawValue)")
                    }
                    HStack {
                        Button("Edit") { editor = TaskEditorSelection(task: task) }
                            .accessibilityIdentifier("edit-\(task.id.rawValue)")
                        Button(task.content.status == .open ? "Complete" : "Reopen") {
                            Task { await model.toggle(task.id) }
                        }.accessibilityIdentifier("toggle-\(task.id.rawValue)")
                            .disabled(task.content.recurrence != nil)
                    }.buttonStyle(.bordered)
                        .disabled(model.isBusy || model.blockReason(task) != nil)
                }.padding(.vertical, 4)
            }
        }.listStyle(.plain).accessibilityIdentifier("task-list")
    }
    private var schedule: some View {
        List {
            Section("Deadlines · task facts") {
                ForEach(model.snapshot?.scheduleProjection.deadlines ?? []) { deadline in
                    Text("\(deadline.taskId.rawValue) · \(dueText(deadline.due))")
                        .accessibilityIdentifier("deadline-\(deadline.taskId.rawValue)")
                }
            }
            Section("Work sessions · read only") {
                ForEach(model.snapshot?.scheduleProjection.sessions ?? []) { session in
                    Text("\(session.taskId.rawValue) · \(timingText(session.timing))")
                        .accessibilityIdentifier("session-\(session.id.rawValue)")
                }
            }
        }.listStyle(.plain)
    }
    private var importSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.importJournal == nil {
                Text("Bundled synthetic sources only").font(.caption)
                Button("Preview baseline fixture") { Task { await model.previewBundledImport() } }
                    .accessibilityIdentifier("import-preview-baseline")
                Button("Preview 205-task resume fixture") { Task { await model.previewBundledImport(resumeFixture: true) } }
                    .accessibilityIdentifier("import-preview-resume")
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
            Section("Local outbox · no dispatcher") {
                Text("States: pending, in_flight, conflict, permission_required")
                    .accessibilityIdentifier("outbox-states")
                ForEach(model.snapshot?.outbox ?? [], id: \.clientEntryId) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.state.rawValue).accessibilityIdentifier("outbox-state-\(item.request.entityId.rawValue)")
                        Text("Entry: \(item.clientEntryId.rawValue) · mutation: \(item.request.mutationId.rawValue) · entity: \(item.request.entityId.rawValue)")
                        Text("\(item.request.action.rawValue) · expected revision \(item.request.expectedRevision) · attempts \(item.attempts) · created \(item.clientCreatedAt.rawValue)")
                        Text(String(decoding: item.requestBytes, as: UTF8.self))
                            .accessibilityIdentifier("outbox-bytes-\(item.request.entityId.rawValue)")
                        Text(item.lastError.map(errorText) ?? "No error")
                            .accessibilityIdentifier("outbox-error-\(item.request.entityId.rawValue)")
                    }.font(.caption).textSelection(.enabled)
                }
            }
            Section("Synthetic cache ingestion") {
                Text("Stage an edit on Synthetic plan, then ingest a higher synthetic confirmed revision. This preserves the draft and produces a real repository conflict. No server receipt is simulated.")
                Button("Ingest synthetic higher revision") { Task { await model.ingestSyntheticConflict() } }
                    .accessibilityIdentifier("ingest-synthetic-conflict")
                    .disabled(model.isBusy || model.snapshot?.pendingState(for: SyntheticWorkspaceSeed.conflictTaskID) != .pending)
            }
        }.listStyle(.plain)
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

private struct TaskEditorSelection: Identifiable {
    let id = UUID()
    let task: TaskProjection?
}

private struct RepositoryTaskEditor: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let task: TaskProjection?
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var description: String
    @State private var projectID = ""
    init(model: RepositoryWorkspaceModel, task: TaskProjection?) {
        self.model = model; self.task = task
        _title = State(initialValue: task?.content.title ?? "")
        _description = State(initialValue: task?.content.descriptionMarkdown ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title).accessibilityIdentifier("task-editor-title")
                TextField("Description", text: $description, axis: .vertical).accessibilityIdentifier("task-editor-description")
                if task == nil {
                    Picker("Project", selection: $projectID) {
                        Text("Inbox").tag("")
                        ForEach(model.projects, id: \.id) { project in
                            Text(model.projectTitle(project.id)).tag(project.id.rawValue)
                        }
                    }.accessibilityIdentifier("task-editor-project")
                }
                if let error = model.errorMessage { Text(error).accessibilityIdentifier("editor-error") }
                Text("Saved edits remain pending until later synchronization and reconciliation.").font(.caption)
            }
            .navigationTitle(task == nil ? "Add task" : "Edit task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            let success: Bool
                            if let task { success = await model.edit(task.id, title: title, description: description) }
                            else { success = await model.add(title: title, description: description,
                                                            projectID: projectID.isEmpty ? nil : try? DomainID(projectID)) }
                            if success { dismiss() }
                        }
                    }.disabled(model.isBusy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("task-editor-save")
                }
            }
        }
    }
}
#endif
