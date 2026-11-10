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
            let boundary: any TaskRepository = configuration.failNextWrite ? SyntheticFailureRepository(base: repository) : repository
            let ready = RepositoryWorkspaceModel(repository: boundary)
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
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Text("Synthetic workspace")
                    .font(.caption).accessibilityIdentifier("synthetic-workspace")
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
            Section("Synthetic workspace info") { Text("Run: \(runID)").font(.caption) }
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

#endif
