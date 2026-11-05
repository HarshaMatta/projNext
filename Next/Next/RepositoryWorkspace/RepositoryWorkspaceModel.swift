import Foundation
import Combine
import NextDomain

/// All visible state comes from the repository after durable writes. One command at a time;
/// refresh shares that gate, so an older suspended read cannot overwrite a newer command.
@MainActor final class RepositoryWorkspaceModel: ObservableObject {
    let repository: any TaskRepository
    @Published private(set) var snapshot: RepositorySnapshot?
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var requiresReload = false
    init(repository: any TaskRepository) { self.repository = repository }

    var tasks: [TaskProjection] { snapshot?.taskProjections ?? [] }
    var projects: [CachedEntity] {
        (snapshot?.entities ?? []).filter { !$0.isDeleted && $0.kind == .project }.sorted { $0.id < $1.id }
    }
    func projectTitle(_ id: DomainID?) -> String {
        guard let id, let project = snapshot?.entity(id), case let .project(content) = project.visibleContent else { return "Inbox" }
        return content.title
    }
    func blockReason(_ task: TaskProjection) -> String? {
        if requiresReload { return "A committed change needs reload before further edits." }
        if let pending = snapshot?.pendingState(for: task.id) {
            return "\(pending.rawValue): further edits require reconciliation. The local draft is preserved."
        }
        if task.confirmedRevision == nil { return "Awaiting a confirmed revision." }
        return nil
    }
    func refresh() async {
        guard !isBusy else { return }
        isBusy = true; defer { isBusy = false }
        do { snapshot = try await repository.snapshot(); errorMessage = nil; requiresReload = false }
        catch { errorMessage = String(describing: error) }
    }
    @discardableResult func add(title: String, description: String, projectID: DomainID?) async -> Bool {
        await perform {
            guard let snapshot = self.snapshot else { throw RepositoryError.missingReference }
            let request = try MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                entityId: self.freshID("task"), action: "create_task", expectedRevision: 0,
                data: ["title": .string(title), "descriptionMarkdown": .string(description),
                       "projectId": projectID.map { .string($0.rawValue) } ?? .null])
            try await self.stage(request)
        }
    }
    @discardableResult func edit(_ id: DomainID, title: String, description: String) async -> Bool {
        await mutate(id, action: "update_task", data: ["title": .string(title), "descriptionMarkdown": .string(description)])
    }
    @discardableResult func toggle(_ id: DomainID) async -> Bool {
        guard let task = tasks.first(where: { $0.id == id }), task.content.recurrence == nil else {
            errorMessage = "Recurring completion requires reviewed recurrence effects."; return false
        }
        return await mutate(id, action: task.content.status == .open ? "complete_task" : "reopen_task", data: nil)
    }
    private func mutate(_ id: DomainID, action: String, data: JSONObject?) async -> Bool {
        await perform {
            guard let snapshot = self.snapshot, let task = snapshot.taskProjections.first(where: { $0.id == id }),
                  let revision = task.confirmedRevision else { throw RepositoryError.missingReference }
            guard self.blockReason(task) == nil else { throw RepositoryError.pendingMutationRequiresReconciliation }
            try await self.stage(MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                entityId: id, action: action, expectedRevision: revision, data: data))
        }
    }
    private func stage(_ request: MutationRequest) async throws {
        let now = ISO8601DateFormatter().string(from: Date())
        try await repository.stage(request, entryId: freshID("entry"), createdAt: Instant(now))
    }
    private func freshID(_ prefix: String) throws -> DomainID { try DomainID("local:\(prefix):\(UUID().uuidString)") }
    @discardableResult private func perform(_ operation: () async throws -> Void) async -> Bool {
        guard !isBusy, !requiresReload else { return false }
        isBusy = true; defer { isBusy = false }
        do { try await operation() }
        catch { errorMessage = String(describing: error); return false }
        // The mutation committed. Never report this as a failed Save or permit a new identity retry.
        do { snapshot = try await repository.snapshot(); errorMessage = nil }
        catch {
            requiresReload = true
            errorMessage = "Saved durably. Reload is required before further edits: \(error)"
        }
        return true
    }

    #if DEBUG
    /// Explicit synthetic cache ingestion, never a receipt or network response.
    func ingestSyntheticConflict() async {
        await perform {
            guard let snapshot = self.snapshot, let entity = snapshot.entity(SyntheticWorkspaceSeed.conflictTaskID),
                  snapshot.pendingState(for: entity.id) == .pending, case let .task(record) = entity.confirmed else {
                throw RepositoryError.invalidValue("Stage an edit on the Synthetic plan task first")
            }
            var json = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(record))
            json["revision"] = .integer(record.metadata.revision + 1)
            json["title"] = .string("Synthetic confirmed revision")
            json["updatedAt"] = .string("2026-11-05T20:00:00Z")
            let higher = try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(json))
            try await self.repository.cacheConfirmed([.task(higher)])
        }
    }
    #endif
}
