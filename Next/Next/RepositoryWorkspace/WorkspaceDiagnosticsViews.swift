import NextDomain
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Secondary diagnostics views demoted out of primary navigation into Settings.
struct OutboxDiagnosticsView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let runID: String
    let isSynthetic: Bool
    @State private var discardRequest: (item: OutboxItem, revision: Int64)?

    var body: some View {
        List {
            Section("Workspace info") {
                Text("Run / mode: \(runID)").font(.organicMono(11))
            }
            Section("Local actions") {
                ForEach(model.snapshot?.actionGroups ?? [], id: \.group.operationId) { row in
                    DisclosureGroup {
                        Button("Cancel local action") { Task { await model.cancelGroup(row.group.operationId) } }
                            .disabled(model.isBusy || row.status == .cancelled || row.status == .submitted)
                            .accessibilityIdentifier("cancel-local-action-\(row.group.operationId.value.rawValue)")
                        Text("Operation: \(row.group.operationId.value.rawValue)").font(.caption)
                        Text("Local confirmation: \(row.group.localConfirmationHash)").font(.caption)
                        if let inspection = model.actionInspection(row) {
                            TaskActionInspectionDetails(value: inspection)
                        }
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
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.canvas)
        .navigationTitle("Sync Diagnostics")
        .confirmationDialog("Discard this saved change?", isPresented: Binding(
            get: { discardRequest != nil },
            set: { if !$0 { discardRequest = nil } }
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
        }
        .font(.caption)
        .textSelection(.enabled)
        .buttonStyle(.borderless)
    }

    private func discardButton(_ item: OutboxItem, revision: Int64) -> some View {
        Button("Discard draft…", role: .destructive) { discardRequest = (item, revision) }
            .disabled(model.isBusy || model.requiresReload)
    }

    @ViewBuilder
    private func conflictReview(_ item: OutboxItem, record: DomainRecord) -> some View {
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
            if !deleted, case let .task(task) = record {
                Text("Current server status: \(task.content.status.rawValue)")
            }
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
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? String(decoding: encoder.encode(value), as: UTF8.self)) ?? "Unreadable error"
    }
}

struct LegacyImportView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let isSynthetic: Bool
    @State private var approvedImportHash: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                if !isSynthetic {
                    Text("Legacy Markdown vault folder import is available on Mac.")
                        .font(.editorialSans(14))
                        .foregroundStyle(Color.inkSecondary)
                }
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
                        }
                        .disabled(approvedImportHash != journal.previewSha256 || journal.bundle.hasBlockingExceptions)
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
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.canvas)
        .buttonStyle(.bordered)
        .disabled(model.isBusy || model.requiresReload)
        .navigationTitle("Legacy Import")
    }
}
