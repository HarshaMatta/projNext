import Foundation
import NextDomain

public enum SyncCycleStatus: Equatable, Sendable {
    case completed(pushedCount: Int, pulledCount: Int)
    case conflictEncountered(entryId: DomainID, code: String, message: String)
    case permissionRequired(entryId: DomainID, code: String, message: String)
    case offline(String)
    case cursorExpiredRecovered(pushedCount: Int, snapshotCount: Int)
    case retryDeferred(until: Instant)
}

public actor SyncEngine {
    public let repository: any TaskRepository
    public let transport: any SyncTransport
    public let tokenProvider: @Sendable () async throws -> String
    public let workspaceId: DomainID
    private let syncOwnerReviews: Bool
    private let clock: @Sendable () -> Instant
    private let renewCredentials: (@Sendable () async throws -> Void)?
    private var invalidated = false
    private var snapshotRetryAfter: Date?
    private var activeCycle: Task<SyncCycleStatus, Error>?
    public var onSyncDidApplyChanges: (@Sendable () async -> Void)?

    public init(
        repository: any TaskRepository,
        transport: any SyncTransport,
        tokenProvider: @escaping @Sendable () async throws -> String,
        workspaceId: DomainID,
        syncOwnerReviews: Bool = false,
        clock: @escaping @Sendable () -> Instant = { .now() },
        renewCredentials: (@Sendable () async throws -> Void)? = nil,
        onSyncDidApplyChanges: (@Sendable () async -> Void)? = nil
    ) {
        self.repository = repository
        self.transport = transport
        self.tokenProvider = tokenProvider
        self.workspaceId = workspaceId
        self.syncOwnerReviews = syncOwnerReviews
        self.clock = clock
        self.renewCredentials = renewCredentials
        self.onSyncDidApplyChanges = onSyncDidApplyChanges
    }

    /// Pushes pending outbox items sequentially.
    /// A rejected entry stays available for resolution while independent entries proceed.
    public func drainOutbox() async throws -> (pushedCount: Int, blockedReason: SyncCycleStatus?) {
        guard !invalidated else { throw CancellationError() }
        let snapshot = try await repository.snapshot()
        let pendingItems = snapshot.outbox.filter { $0.state == .pending }
        var pushed = 0
        var firstBlocked: SyncCycleStatus?
        var retryAt: Instant?

        guard !pendingItems.isEmpty else { return (0, nil) }
        let token = try await tokenProvider()

        // Include blocked and in-flight creates, even on subsequent passes. Only
        // a durable acknowledgement can release dependent requests in this pass.
        var awaitingProjects = Set(snapshot.outbox.filter { $0.request.action == .createProject }.map(\.request.entityId.rawValue))
        var awaitingTasks = Set(snapshot.outbox.filter { $0.request.action == .createTask }.map(\.request.entityId.rawValue))
        for item in pendingItems {
            guard !invalidated else { throw CancellationError() }
            try Task.checkCancellation()
            let priorFailure = try? item.lastError?.object
            if case let .string(value)? = priorFailure?["retryAfter"],
               let date = try? Instant(value), date > clock() {
                retryAt = min(retryAt ?? date, date)
                continue
            }
            if item.request.action == .createTask,
               case let .string(project)? = item.request.data?["projectId"], awaitingProjects.contains(project) {
                continue
            }
            if item.request.action == .createTask,
               case let .string(parent)? = item.request.data?["parentId"], awaitingTasks.contains(parent) {
                continue
            }
            if item.request.action == .createSession,
               case let .string(parent)? = item.request.data?["taskId"], awaitingTasks.contains(parent) {
                continue
            }
            // Transition to inFlight before transmission
            try await repository.transition(item.clientEntryId, to: .inFlight, error: nil)

            let interrupted: JSONValue? = item.request.action.creates
                ? item.lastError ?? .object(["code": .string("interrupted_send")]) : item.lastError
            let result: Result<MutationReceipt, SyncError>
            do {
                guard !invalidated else { throw CancellationError() }
                try Task.checkCancellation()
                result = try await transport.pushMutation(item.requestBytes, bearerToken: token)
                try Task.checkCancellation()
            } catch {
                try await repository.transition(item.clientEntryId, to: .pending, error: interrupted)
                throw error
            }
            switch result {
            case let .success(receipt):
                do {
                    if let changes = receipt.canonicalChanges {
                        guard !changes.isEmpty, let atomic = repository as? any CanonicalSyncRepository else {
                            throw SyncError.invalidPayload("Canonical records require atomic repository support")
                        }
                        let events = try changes.map { try ChangeEvent(json: $0) }
                        guard events.allSatisfy({ $0.record.metadata.workspaceId == workspaceId }),
                              zip(events, events.dropFirst()).allSatisfy({ $0.sequence < $1.sequence }) else {
                            throw SyncError.invalidPayload("Rejected canonical acknowledgment")
                        }
                        try await atomic.acknowledgeCanonicalReceipt(entryId: item.clientEntryId, receipt: receipt, records: events.map(\.record))
                    } else {
                    let record = try receipt.confirmedRecord.map { try DomainRecord(json: $0) }
                    do {
                        guard let record, record.kind == item.request.action.entityKind,
                              (record.metadata.deletedAt != nil) == item.request.action.rawValue.hasPrefix("delete_"),
                              receipt.beforeRevision == item.request.expectedRevision,
                              receipt.beforeRevision < Int64.max, receipt.afterRevision == receipt.beforeRevision + 1 else {
                            throw SyncError.invalidPayload("Task write requires its committed record and revision")
                        }
                    }
                    try await repository.acknowledgeOutboxReceipt(entryId: item.clientEntryId, receipt: receipt, confirmedRecord: record)
                    }
                } catch {
                    try await repository.transition(item.clientEntryId, to: .pending, error: interrupted)
                    throw error
                }
                if item.request.action == .createProject { awaitingProjects.remove(item.request.entityId.rawValue) }
                if item.request.action == .createTask { awaitingTasks.remove(item.request.entityId.rawValue) }
                pushed += 1
            case let .failure(error):
                switch error {
                case let .conflict(code, message, _):
                    let errorJson: JSONValue = .object([
                        "code": .string(code),
                        "message": .string(message)
                    ])
                    try await repository.transition(item.clientEntryId, to: .conflict, error: errorJson)
                    firstBlocked = firstBlocked ?? .conflictEncountered(entryId: item.clientEntryId, code: code, message: message)

                case let .permissionRequired(code, message):
                    let errorJson: JSONValue = .object([
                        "code": .string(code),
                        "message": .string(message)
                    ])
                    try await repository.transition(item.clientEntryId, to: .permissionRequired, error: errorJson)
                    firstBlocked = firstBlocked ?? .permissionRequired(entryId: item.clientEntryId, code: code, message: message)

                case let .networkUnavailable(reason):
                    // The server may have accepted the write before the response was lost.
                    try await repository.transition(item.clientEntryId, to: .pending, error: interrupted)
                    return (pushed, .offline(reason))

                case let .serverError(status, _) where status == 400 || status == 422:
                    // Retrying unchanged validation failures every poll blocks
                    // unrelated changes. Keep the exact bytes for local review.
                    let code = "invalid_mutation"
                    let message = "This change was rejected. Review the saved draft."
                    try await repository.transition(item.clientEntryId, to: .conflict,
                        error: .object(["code": .string(code), "status": .integer(Int64(status))]))
                    firstBlocked = firstBlocked ?? .conflictEncountered(entryId: item.clientEntryId, code: code, message: message)
                case .serverError(statusCode: 410, message: _):
                    try await repository.transition(item.clientEntryId, to: .conflict,
                        error: .object(["code": .string("receipt_expired")]))
                    firstBlocked = firstBlocked ?? .conflictEncountered(entryId: item.clientEntryId, code: "receipt_expired",
                        message: "The server no longer has the original receipt. Review this saved change before retrying.")
                case let .serverError(status, _) where (500...599).contains(status):
                    // Stop on the first transient failure so an outage doesn't
                    // cause a burst of writes. If the same item fails again,
                    // defer only that item and keep independent writes moving.
                    let code = JSONValue.string("temporary_server_error")
                    var diagnostics: JSONObject = ["code": code]
                    let repeated = priorFailure?["code"] == code
                    if repeated {
                        let delay = Double(15 << min(Int(item.attempts), 5))
                        let next = Instant(date: clock().date.addingTimeInterval(delay))
                        diagnostics["retryAfter"] = .string(next.rawValue)
                        retryAt = min(retryAt ?? next, next)
                    }
                    try await repository.transition(item.clientEntryId, to: .pending, error: .object(diagnostics))
                    if !repeated { throw error }
                case .invalidPayload:
                    // A malformed acknowledgment does not establish that the write failed.
                    try await repository.transition(item.clientEntryId, to: .pending, error: interrupted)
                    throw error
                case .cursorExpired, .unauthorized, .rateLimited, .serverError:
                    try await repository.transition(item.clientEntryId, to: .pending, error: item.lastError)
                    throw error
                }
            }
        }
        return (pushed, firstBlocked ?? retryAt.map { .retryDeferred(until: $0) })
    }

    /// Pulls incremental changes starting from the stored cursor.
    /// If no cursor exists or if cursor is expired (410), falls back to snapshot recovery.
    public func pullChanges() async throws -> (pulledCount: Int, snapshotRecovered: Bool) {
        try await pullChanges(afterApplyingPage: {})
    }

    internal func pullChanges(afterApplyingPage: () throws -> Void) async throws -> (pulledCount: Int, snapshotRecovered: Bool) {
        try checkSnapshotCooldown()
        let syncState = try await repository.fetchSyncState()
        if let requested = transport.requestedCoverage, syncState.cursor != nil,
           try await repository.snapshot().syncCoverage != requested {
            // A task-only cursor is invalid on a project/session feed. Replace
            // the old cache and position together only after a complete snapshot.
            return (try await recoverFromSnapshot(), true)
        }
        guard let cursor = syncState.cursor, !cursor.isEmpty else {
            let recovered = try await recoverFromSnapshot()
            return (recovered, true)
        }

        let token = try await tokenProvider()
        var currentCursor = cursor
        var seenCursors: Set<String> = [cursor]
        var lastSequence: Int64 = 0
        var deferredRecords: [DomainRecord] = []
        var totalPulled = 0
        var hasMore = true

        while hasMore {
            let result = try await transport.fetchChanges(workspaceId: workspaceId, cursor: currentCursor, limit: 100, bearerToken: token)
            try Task.checkCancellation()
            switch result {
            case let .success(page):
                guard !page.nextCursor.isEmpty,
                      !page.hasMore || !page.changes.isEmpty,
                      (page.changes.isEmpty && page.nextCursor == currentCursor) || seenCursors.insert(page.nextCursor).inserted,
                      page.changes.first.map({ $0.sequence > lastSequence }) ?? true,
                      page.changes.allSatisfy({ $0.entityId == $0.record.metadata.id &&
                          $0.record.metadata.workspaceId == workspaceId &&
                          ($0.kind == .tombstone) == ($0.record.metadata.deletedAt != nil) }),
                      zip(page.changes, page.changes.dropFirst()).allSatisfy({ $0.sequence < $1.sequence })
                else { throw SyncError.invalidPayload("Rejected inconsistent task change page") }
                let now = Instant.now()
                try afterApplyingPage()
                if let atomic = repository as? any CanonicalSyncRepository {
                    deferredRecords.append(contentsOf: page.changes.map(\.record))
                    do {
                        try await atomic.applyChangesPage(records: deferredRecords, cursor: page.nextCursor, acquiredAt: now)
                        deferredRecords.removeAll(keepingCapacity: true)
                    } catch RepositoryError.missingReference where page.hasMore {
                        // A parent tombstone may precede its children's removals.
                        // The transaction rolled back. Keep the last valid cursor
                        // durable and retry the dependent records together.
                    }
                } else {
                    try await repository.cacheConfirmed(page.changes.map(\.record))
                    try await repository.saveSyncCursor(page.nextCursor, acquiredAt: now)
                }
                if let sequence = page.changes.last?.sequence { lastSequence = sequence }
                totalPulled += page.changes.count
                currentCursor = page.nextCursor
                hasMore = page.hasMore

            case .failure(.cursorExpired):
                // 410 Gone: cursor expired (90d retention or floor). Reset to fresh snapshot!
                let recovered = try await recoverFromSnapshot()
                return (recovered, true)

            case let .failure(error):
                throw error
            }
        }

        return (totalPulled, false)
    }

    private func checkSnapshotCooldown() throws {
        if let snapshotRetryAfter, clock().date < snapshotRetryAfter { throw SyncError.rateLimited }
        snapshotRetryAfter = nil
    }

    /// Paginates through /v2/snapshot, collects all confirmed records, and atomically resets the confirmed cache.
    public func recoverFromSnapshot() async throws -> Int {
        try checkSnapshotCooldown()
        let token = try await tokenProvider()
        var pageToken: String? = nil
        var accumulatedRecords: [DomainRecord] = []
        var finalResumeCursor: String? = nil
        var coverage: Set<EntityKind>?
        var snapshotIdentity: String?
        var seenTokens: Set<String> = []

        repeat {
            let result = try await transport.fetchSnapshot(workspaceId: workspaceId, pageToken: pageToken, limit: 100, bearerToken: token)
            try Task.checkCancellation()
            switch result {
            case let .success(page):
                guard transport.requestedCoverage == nil || transport.requestedCoverage == page.coverage,
                      coverage == nil || coverage == page.coverage,
                      coverage == nil || snapshotIdentity == page.snapshotId,
                      page.nextPageToken?.isEmpty != true, page.resumeCursor?.isEmpty != true,
                      page.records.allSatisfy({ page.coverage.contains($0.kind) && $0.metadata.workspaceId == workspaceId }),
                      (page.nextPageToken == nil) == (page.resumeCursor != nil) else {
                    throw SyncError.invalidPayload("Inconsistent snapshot pages")
                }
                coverage = page.coverage; snapshotIdentity = page.snapshotId
                if let next = page.nextPageToken, !seenTokens.insert(next).inserted { throw SyncError.invalidPayload("Repeated snapshot page") }
                accumulatedRecords.append(contentsOf: page.records)
                guard Set(accumulatedRecords.map { $0.metadata.id }).count == accumulatedRecords.count else { throw SyncError.invalidPayload("Duplicate snapshot identity") }
                pageToken = page.nextPageToken
                if let resume = page.resumeCursor {
                    finalResumeCursor = resume
                }
            case .failure(.rateLimited):
                // The foreground poll runs every 30 seconds. Pause pulls for
                // five minutes while independent writes remain eligible.
                snapshotRetryAfter = clock().date.addingTimeInterval(300)
                throw SyncError.rateLimited
            case let .failure(error):
                throw error
            }
        } while pageToken != nil

        guard let resumeCursor = finalResumeCursor else {
            throw SyncError.invalidPayload("Final snapshot page missing resumeCursor")
        }

        let now = Instant.now()
        if let atomic = repository as? any CanonicalSyncRepository {
            try await atomic.resetCoveredSnapshot(records: accumulatedRecords, coverage: coverage ?? [.task], resumeCursor: resumeCursor, acquiredAt: now)
        } else {
            guard coverage == [.task] else { throw SyncError.invalidPayload("Repository supports task snapshots only") }
            try await repository.resetToSnapshot(records: accumulatedRecords, resumeCursor: resumeCursor, acquiredAt: now)
        }
        return accumulatedRecords.count
    }

    /// Executes a complete synchronization pass: drain outbox, then pull changes (or snapshot).
    public func syncCycle() async throws -> SyncCycleStatus {
        guard !invalidated else { throw CancellationError() }
        if let activeCycle { return try await activeCycle.value }
        let cycle = Task { try await performCycleWithCredentialRetry() }
        activeCycle = cycle
        defer { activeCycle = nil }
        return try await cycle.value
    }

    /// Fence this engine before making another account visible, including A → B → A.
    public func invalidate() async {
        invalidated = true
        activeCycle?.cancel()
        _ = await activeCycle?.result
    }

    private func performCycleWithCredentialRetry() async throws -> SyncCycleStatus {
        do { return try await performCycle() }
        catch SyncError.unauthorized {
            guard let renewCredentials, !invalidated else { throw SyncError.unauthorized }
            try Task.checkCancellation()
            try await renewCredentials()
            guard !invalidated else { throw CancellationError() }
            try Task.checkCancellation()
            return try await performCycle()
        }
    }

    private func performCycle() async throws -> SyncCycleStatus {
        let attemptTime = Instant.now()
        try await repository.recordSyncAttempt(at: attemptTime, success: false)

        let (pushed, blocked) = try await drainOutbox()
        if let blocked, case .offline = blocked { return blocked }

        do {
            // Proposal receipts require a successful pull before confirmation.
            // Wait to submit them while recovery is paused. Ordinary writes
            // above can still be confirmed directly from their receipts.
            try checkSnapshotCooldown()
            let ownerRepository = syncOwnerReviews ? repository as? SQLiteRepository : nil
            let ownerTransport = transport as? URLSessionSyncTransport
            var replies: [(PendingProposalDecision, ProposalDecisionReply)] = []
            if let ownerRepository, let ownerTransport {
                for queued in try await ownerRepository.queuedDecisions() {
                    try Task.checkCancellation()
                    do {
                        let reply = try await ownerTransport.proposalDecisions(queued, bearerToken: try await tokenProvider())
                        replies.append((queued, reply))
                    } catch SyncError.conflict {
                        try await ownerRepository.refuseDecision(queued, reason: "The server rejected the reviewed revision.")
                    } catch SyncError.permissionRequired {
                        try await ownerRepository.refuseDecision(queued, reason: "Permission to apply this decision has changed.")
                    }
                }
            }
            let (pulled, snapshotRecovered) = try await pullChanges()
            if let ownerRepository, let ownerTransport {
                for (queued, reply) in replies {
                    try Task.checkCancellation()
                    try await ownerRepository.confirmDecision(queued, reply: reply)
                }
                let reviews = try await ownerTransport.ownerReviews(workspaceId: workspaceId, bearerToken: try await tokenProvider())
                try Task.checkCancellation()
                try await ownerRepository.cacheOwnerReviews(reviews)
            }
            try await repository.recordSyncAttempt(at: attemptTime, success: true)
            if blocked != nil || pushed > 0 || pulled > 0 || snapshotRecovered {
                await onSyncDidApplyChanges?()
            }
            if let blocked {
                switch blocked { case .retryDeferred: break; default: return blocked }
            }
            // Pull can itself create a conflict. A later successful poll does
            // not resolve a previously rejected write, even after a restart.
            if let unresolved = try await repository.snapshot().outbox.first(where: {
                $0.state == .permissionRequired || $0.state == .conflict
            }) {
                if unresolved.state == .permissionRequired {
                    return .permissionRequired(entryId: unresolved.clientEntryId, code: "permission_denied",
                                               message: "Check access before retrying.")
                }
                return .conflictEncountered(entryId: unresolved.clientEntryId, code: "conflict",
                                            message: "A saved change needs review.")
            }
            if let blocked { return blocked }
            if snapshotRecovered {
                return .cursorExpiredRecovered(pushedCount: pushed, snapshotCount: pulled)
            }
            return .completed(pushedCount: pushed, pulledCount: pulled)
        } catch let SyncError.networkUnavailable(reason) {
            if pushed > 0 {
                await onSyncDidApplyChanges?()
            }
            return .offline(reason)
        }
    }
}
