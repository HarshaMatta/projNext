import Foundation

/// Local partition binding, not an authentication claim or server authorization grant.
public struct WorkspaceBinding: Hashable, Equatable, Codable, Sendable {
    public let subject: UUID
    public let workspaceId: DomainID
    public init(subject: UUID, workspaceId: DomainID) { self.subject = subject; self.workspaceId = workspaceId }
}

public enum MutationAction: String, Codable, Sendable {
    case createTask = "create_task", updateTask = "update_task", completeTask = "complete_task", reopenTask = "reopen_task", deleteTask = "delete_task"
    case createProject = "create_project", updateProject = "update_project", deleteProject = "delete_project"
    case createSession = "create_session", updateSession = "update_session", deleteSession = "delete_session"
    public var entityKind: EntityKind {
        switch self {
        case .createTask, .updateTask, .completeTask, .reopenTask, .deleteTask: .task
        case .createProject, .updateProject, .deleteProject: .project
        case .createSession, .updateSession, .deleteSession: .workSession
        }
    }
    package var creates: Bool { [.createTask, .createProject, .createSession].contains(self) }
}

public struct MutationRequest: Equatable, Codable, Sendable {
    public let mutationId: DomainID, workspaceId: DomainID, entityId: DomainID
    public let action: MutationAction
    public let expectedRevision: Int64
    public let data: JSONObject?
    public init(mutationId: DomainID, workspaceId: DomainID, entityId: DomainID, action: String,
                expectedRevision: Int64, data: JSONObject? = nil) throws {
        guard let action = MutationAction(rawValue: action) else { throw RepositoryError.unsupportedOperation(action) }
        guard expectedRevision >= 0, expectedRevision <= 9_007_199_254_740_991,
              (action.creates ? expectedRevision == 0 : expectedRevision > 0) else { throw RepositoryError.invalidValue("expected revision") }
        self.mutationId = mutationId; self.workspaceId = workspaceId; self.entityId = entityId
        self.action = action; self.expectedRevision = expectedRevision; self.data = data
        let noData = action == .completeTask || action == .reopenTask || action == .deleteTask || action == .deleteSession
        guard noData ? data == nil : data != nil else { throw RepositoryError.invalidValue("mutation data") }
        // Validate encodability/safe integers now, before a caller can stage any local change.
        _ = try JSONEncoder().encode(data)
    }
    private enum CodingKeys: String, CodingKey { case mutationId, workspaceId, entityId, action, expectedRevision, data }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(mutationId: c.decode(DomainID.self, forKey: .mutationId), workspaceId: c.decode(DomainID.self, forKey: .workspaceId),
                      entityId: c.decode(DomainID.self, forKey: .entityId), action: c.decode(String.self, forKey: .action),
                      expectedRevision: c.decode(Int64.self, forKey: .expectedRevision), data: c.decodeIfPresent(JSONObject.self, forKey: .data))
    }
}

public enum OutboxState: String, Codable, Sendable { case pending, inFlight = "in_flight", conflict, permissionRequired = "permission_required" }
public struct OutboxItem: Equatable, Codable, Sendable {
    public let clientEntryId: DomainID
    public let request: MutationRequest
    /// Encoded once at enqueue time and retained byte-for-byte across transitions/restarts.
    public let requestBytes: Data
    public let clientCreatedAt: Instant
    public package(set) var state: OutboxState
    public package(set) var attempts: Int64
    /// Opaque server error JSON, not a locally simulated authorization decision.
    public package(set) var lastError: JSONValue?

    public var isAwaitingProjectCreation: Bool {
        request.action == .createProject && (state == .pending || state == .inFlight)
    }

    public var isRejectedProjectCreation: Bool {
        request.action == .createProject && (state == .conflict || state == .permissionRequired)
    }

    public var hasUnavailableProject: Bool {
        request.action == .createTask && state == .conflict &&
            lastError == .object(["code": .string("task_project_unavailable")])
    }

    public var hasUnavailableParent: Bool {
        request.action == .createTask && state == .conflict &&
            lastError == .object(["code": .string("task_parent_unavailable")])
    }

    public var hasUnavailableSessionTask: Bool {
        request.action == .createSession && state == .conflict &&
            lastError == .object(["code": .string("session_task_unavailable")])
    }

    public var wasRemovedFromSnapshot: Bool {
        if request.action.entityKind == .task {
            return state == .permissionRequired && lastError == .object(["code": .string("task_outside_snapshot")])
        }
        return state == .conflict && lastError == .object(["code": .string("entity_outside_snapshot")])
    }
}

public enum TaskConflictDecision: Sendable {
    case retryProjectCreation
    case retryAfterPermission
    case discard
    case reapply(mutationId: DomainID, entryId: DomainID, createdAt: Instant)
}

public protocol TaskConflictResolving: Sendable {
    func resolveConflict(entryId: DomainID, reviewedRevision: Int64, decision: TaskConflictDecision) async throws
}

public struct CachedEntity: Equatable, Codable, Sendable {
    public let id: DomainID, workspaceId: DomainID
    public let kind: EntityKind
    public package(set) var confirmed: DomainRecord?
    public package(set) var draft: EntityContent?
    public package(set) var localVersion: Int64
    public package(set) var importProvenance: LocalImportProvenance? = nil
    public var visibleContent: EntityContent { draft ?? confirmed!.content }
    public var confirmedRevision: Int64? { confirmed?.metadata.revision }
    public var isDeleted: Bool { confirmed?.metadata.deletedAt != nil }
}

public struct RepositorySnapshot: Equatable, Sendable {
    public let binding: WorkspaceBinding
    public let syncCoverage: Set<EntityKind>
    public let entities: [CachedEntity]
    public let outbox: [OutboxItem]
    public let actionGroups: [TaskUIActionJournal]
    public let refusedProposalDecisions: [DomainID: String]
    public let pendingProposalDecisions: [DomainID: ProposalDecisionType]
    public let proposals: [ProposalRecord]
    public let connectionSummaries: [ConnectionSummary]

    public init(
        binding: WorkspaceBinding,
        entities: [CachedEntity],
        outbox: [OutboxItem],
        actionGroups: [TaskUIActionJournal],
        proposals: [ProposalRecord] = [],
        syncCoverage: Set<EntityKind> = [.task],
        refusedProposalDecisions: [DomainID: String] = [:],
        pendingProposalDecisions: [DomainID: ProposalDecisionType] = [:],
        connectionSummaries: [ConnectionSummary] = []
    ) {
        self.syncCoverage = syncCoverage
        self.binding = binding
        self.entities = entities
        self.outbox = outbox
        self.actionGroups = actionGroups
        self.refusedProposalDecisions = refusedProposalDecisions
        self.pendingProposalDecisions = pendingProposalDecisions
        self.proposals = proposals
        self.connectionSummaries = connectionSummaries
    }

    public func entity(_ id: DomainID) -> CachedEntity? { entities.first { $0.id == id } }
    public func pendingState(for id: DomainID) -> OutboxState? {
        outbox.first { item in
            if item.request.entityId == id { return true }
            if item.request.action == .createSession, item.request.data?["taskId"] == .string(id.rawValue) { return true }
            if [.updateSession, .deleteSession].contains(item.request.action), let session = entity(item.request.entityId), case let .session(content) = session.visibleContent { return content.taskId == id }
            return false
        }?.state
    }
}

/// No vault URLs, line positions, hashes, UI types, credentials, or network operations.
public protocol ValidatedWriteRepository: TaskRepository {
    /// Run the local review check and stage the command in one write transaction.
    @discardableResult func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant,
        validating check: @escaping @Sendable (RepositorySnapshot) throws -> Void) async throws -> OutboxItem
}

public protocol TaskRepository: Sendable {
    func snapshot() async throws -> RepositorySnapshot
    /// Batch cache ingestion, not a snapshot/feed cursor or remote receipt state machine.
    func cacheConfirmed(_ records: [DomainRecord]) async throws
    @discardableResult func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws

    // Sync extensions (NX-022)
    func fetchSyncState() async throws -> SyncCursorState
    func saveSyncCursor(_ cursor: String, acquiredAt: Instant) async throws
    func recordSyncAttempt(at: Instant, success: Bool) async throws
    func acknowledgeOutboxReceipt(entryId: DomainID, receipt: MutationReceipt, confirmedRecord: DomainRecord?) async throws
    func resetToSnapshot(records: [DomainRecord], resumeCursor: String, acquiredAt: Instant) async throws

    // Scheduling and recurrence extensions (NX-024)
    @discardableResult
    func createSession(taskId: DomainID, timing: SessionTiming, sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem
    @discardableResult
    func updateSession(sessionId: DomainID, timing: SessionTiming, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem
    @discardableResult
    func deleteSession(sessionId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem
    @discardableResult
    func completeRecurringTask(
        taskId: DomainID,
        completedAt: Instant,
        nextTaskId: DomainID,
        ruleParameters: RecurrenceRuleParameters?,
        completeEntryId: DomainID,
        createEntryId: DomainID,
        createdAt: Instant
    ) async throws -> RecurrenceNextResult

    // Reconciliation extensions (NX-043)
    func fetchProposals(status: ProposalStatus?) async throws -> [ProposalRecord]
    func recordProposal(_ proposal: ProposalRecord) async throws
    func decideProposal(id: DomainID, decision: ProposalDecisionType, mutationId: DomainID) async throws -> MutationReceipt
    func fetchConnectionSummaries() async throws -> [ConnectionSummary]
    func updateConnectionAutoAddPreference(connectionId: DomainID, autoAdd: Bool) async throws
    @discardableResult
    func resolveDeadlineConflict(taskId: DomainID, chosenDeadline: DueValue?, expectedRevision: Int64, mutationId: DomainID, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem
}

/// Atomic canonical application; production sync never substitutes local drafts for server records.
public protocol CanonicalSyncRepository: TaskRepository {
    func acknowledgeCanonicalReceipt(entryId: DomainID, receipt: MutationReceipt, records: [DomainRecord]) async throws
    func applyChangesPage(records: [DomainRecord], cursor: String, acquiredAt: Instant) async throws
    func resetCoveredSnapshot(records: [DomainRecord], coverage: Set<EntityKind>, resumeCursor: String, acquiredAt: Instant) async throws
}

/// Local atomic capture only; each server mutation retains its own durable identity.
public protocol TaskSessionCaptureRepository: TaskRepository {
    func captureTask(_ task: MutationRequest, taskEntryId: DomainID, session: MutationRequest,
                     sessionEntryId: DomainID, createdAt: Instant) async throws
}
