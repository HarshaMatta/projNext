import Foundation
import Combine
import NextDomain
import NextStorage

/// All visible state comes from the repository after durable writes. One command at a time;
/// refresh shares that gate, so an older suspended read cannot overwrite a newer command.
@MainActor final class RepositoryWorkspaceModel: ObservableObject {
    var didCommit: (() -> Void)?
    let accountWorkspace: Bool
    let repository: any TaskRepository
    let undoController = WorkspaceUndoController()
    private var isPerformingUndo = false
    @Published private(set) var snapshot: RepositorySnapshot?
    @Published var planningPreferences: WorkspacePlanningPreferences?
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var requiresReload = false
    @Published var previewBlocks: [MakeTimePreviewBlock] = []
    private(set) var isRetired = false
    @Published private(set) var importJournal: LegacyImportJournal?
    @Published private(set) var importReconciliation: String?
    @Published private(set) var importSourceWarning: String?
    var pendingSyncCount: Int {
        guard let snapshot else { return 0 }
        return snapshot.outbox.count + snapshot.pendingProposalDecisions.count
    }

    var proposals: [ProposalRecord] { snapshot?.proposals ?? [] }
    var reviewCount: Int {
        guard let snapshot else { return 0 }
        let now = Date()
        let zone = planningPreferences?.timeZone() ?? .current
        let pendingProposals = proposals.filter { $0.status == .pending }.count
        let openTasks = Dictionary(uniqueKeysWithValues: tasks.filter { $0.content.status == .open }.map { ($0.id, $0) })
        let overdueCount = snapshot.scheduleProjection.deadlines.filter { deadline in
            guard openTasks[deadline.taskId] != nil,
                  let cutoff = try? SchedulingConstraintSolverV2.deadline(deadline.due, in: zone) else { return false }
            return cutoff <= now
        }.count
        let endedSessions = snapshot.scheduleProjection.sessions.filter { session in
            guard openTasks[session.taskId] != nil,
                  case let .resolved(_, end, _) = session.timing else { return false }
            return end.date <= now
        }.count
        return pendingProposals + deadlineConflicts.count + overdueCount + endedSessions
    }
    var connectionSummaries: [ConnectionSummary] { accountWorkspace ? [] : snapshot?.connectionSummaries ?? [] }
    var loadConnections: (() async throws -> [OwnerConnection])?
    @Published private(set) var ownerConnections: [OwnerConnection]?
    @Published private(set) var connectionsUnavailable = false
    private var connectionRequest = UUID()

    func clearConnections() {
        connectionRequest = UUID()
        ownerConnections = nil
        connectionsUnavailable = true
    }

    func refreshConnections() async {
        guard accountWorkspace, !isRetired, let loadConnections else { return }
        let request = UUID()
        connectionRequest = request
        ownerConnections = nil
        connectionsUnavailable = false
        do {
            let rows = try await loadConnections()
            guard request == connectionRequest, !isRetired else { return }
            if Task.isCancelled { connectionsUnavailable = true }
            else { ownerConnections = rows }
        } catch {
            guard request == connectionRequest else { return }
            connectionsUnavailable = true
        }
    }
    var deadlineConflicts: [DeadlineConflict] {
        guard let snapshot else { return [] }
        let tasks = snapshot.visibleEntities.compactMap { entity -> TaskRecord? in
            guard case let .task(task) = entity.confirmed else { return nil }
            return task
        }
        return ReconciliationEngine.detectDeadlineConflicts(tasks: tasks, proposals: snapshot.proposals)
    }
    private var editorGuards: [UUID: TaskUIWriteGuard] = [:]
    private var editorOrigins: [UUID: TaskEditorValues] = [:]
    private var projectOrigins: [UUID: ProjectEditorDraft] = [:]
    private var actionPreviews: [UUID: TaskUIActionPreview] = [:]
    private var actionIDs: [UUID: LocalTaskOperationID] = [:]
    private var actionEditors: [UUID: UUID] = [:]
    private let importSourceRoot: ((LegacyImportJournal) throws -> URL)?
    private let calendarBusy: @MainActor (DateInterval) -> [DateInterval]?
    init(repository: any TaskRepository, accountWorkspace: Bool = false, importSourceRoot: ((LegacyImportJournal) throws -> URL)? = nil,
         calendarBusy: @escaping @MainActor (DateInterval) -> [DateInterval]? = { SystemCalendarService.shared.busyIntervals(in: $0) }) {
        self.accountWorkspace = accountWorkspace
        self.repository = repository; self.importSourceRoot = importSourceRoot
        self.calendarBusy = calendarBusy
    }

    func retire() {
        isRetired = true
        loadConnections = nil
        clearConnections()
        didCommit = nil
        snapshot = nil
        planningPreferences = nil
        importJournal = nil
        errorMessage = AccountBindingError.signInRequired.localizedDescription
    }

    var tasks: [TaskProjection] { snapshot?.taskProjections ?? [] }
    var projects: [CachedEntity] {
        (snapshot?.visibleEntities ?? []).filter { $0.kind == .project }.sorted { $0.id < $1.id }
    }
    func projectTitle(_ id: DomainID?) -> String {
        guard let id, let project = snapshot?.entity(id), case let .project(content) = project.visibleContent else { return "Inbox" }
        return content.title
    }
    func blockReason(_ task: TaskProjection) -> String? {
        if requiresReload { return "A committed change needs reload before further edits." }
        if let provenance = task.importProvenance { return provenance.stateDescription }
        if let pending = snapshot?.pendingState(for: task.id) {
            return Self.pendingExplanation(pending)
        }
        if task.confirmedRevision == nil { return "Awaiting a confirmed revision." }
        if let ownReason = recordBlockReason(task.id) { return ownReason }
        // Match the repository's direct project/parent context eligibility. A group
        // that only guards a container does not freeze disjoint tasks in it.
        if let project = task.content.projectId, let reason = recordBlockReason(project, reference: true) {
            return "Project reference is unavailable. Manage the project to inspect its state. " + reason
        }
        if let parent = task.content.parentId, let reason = recordBlockReason(parent, reference: true) {
            return "Parent task is unavailable for changes. Open its editor to inspect its state. " + reason
        }
        return nil
    }
    func refresh() async {
        guard !isBusy, !isRetired else { return }
        isBusy = true; defer { isBusy = false }
        do {
            let fresh = try await repository.snapshot()
            guard !isRetired else { return }
            if let importer = repository as? any LegacyImportRepository {
                let journal = try await importer.inspectImport(nil).first
                guard !isRetired else { return }
                importJournal = journal
                checkImportSource()
            }
            snapshot = fresh
            errorMessage = nil; requiresReload = false
        }
        catch { if !isRetired { errorMessage = Self.userMessage(error) } }
    }
    private var customSourceRoot: URL?

    static func bundledImportRoot(resumeFixture: Bool) throws -> URL {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("ImportFixtures", isDirectory: true) else {
            throw LegacyImportError.invalidBundle("missing bundled fixture")
        }
        return root.appendingPathComponent(resumeFixture ? "resume" : "baseline", isDirectory: true)
    }
    private func sourceRoot(_ journal: LegacyImportJournal) throws -> URL {
        if let custom = customSourceRoot { return custom }
        if let importSourceRoot { return try importSourceRoot(journal) }
        return try Self.bundledImportRoot(resumeFixture: journal.bundle.sourceKey == "bundled-resume-v1")
    }
    private func checkImportSource() {
        guard let journal = importJournal else { importSourceWarning = nil; return }
        do {
            let observed = try LegacyVaultImportAdapter.manifest(rootURL: sourceRoot(journal))
            importSourceWarning = observed == (try journal.bundle.manifestSha256) ? nil : "Source changed. Resume uses the approved archived bytes; current changes are excluded."
        } catch {
            importSourceWarning = "Source unavailable. Resume uses the approved archived bytes: \(error)"
        }
    }
    func previewVaultImport(folderURL: URL) async {
        await perform {
            guard let importer = self.repository as? any LegacyImportRepository, let snapshot = self.snapshot else { throw RepositoryError.missingReference }
            self.customSourceRoot = folderURL
            let bundle = try LegacyVaultImportAdapter.capture(rootURL: folderURL, sourceKey: "vault-\(folderURL.lastPathComponent)", workspaceId: snapshot.binding.workspaceId)
            self.importJournal = try await importer.prepareImport(bundle)
            self.importReconciliation = nil
            self.checkImportSource()
        }
    }
    func previewBundledImport(resumeFixture: Bool = false) async {
        await perform {
            guard let importer = self.repository as? any LegacyImportRepository, let snapshot = self.snapshot else { throw RepositoryError.missingReference }
            let root = try Self.bundledImportRoot(resumeFixture: resumeFixture)
            let bundle = try LegacyVaultImportAdapter.capture(rootURL: root, sourceKey: resumeFixture ? "bundled-resume-v1" : "bundled-baseline-v1", workspaceId: snapshot.binding.workspaceId)
            self.importJournal = try await importer.prepareImport(bundle)
            self.importReconciliation = nil
            self.checkImportSource()
        }
    }
    func applyImport(approvedHash: String) async {
        await perform {
            guard let importer = self.repository as? any LegacyImportRepository, let journal = self.importJournal else { throw RepositoryError.missingReference }
            if journal.nextBatch == 0 {
                let root = try self.sourceRoot(journal)
                let observed = try LegacyVaultImportAdapter.manifest(rootURL: root)
                self.importJournal = try await importer.applyNextImportBatch(journal.bundle.importSessionId,
                    approvedPreviewSha256: approvedHash, observedManifestSha256: observed)
            } else {
                self.checkImportSource()
                self.importJournal = try await importer.resumeImport(journal.bundle.importSessionId, approvedPreviewSha256: approvedHash)
            }
        }
    }
    func rollbackImport() async {
        await perform {
            guard let importer = self.repository as? any LegacyImportRepository, let journal = self.importJournal else { throw RepositoryError.missingReference }
            self.importJournal = try await importer.rollbackImport(journal.bundle.importSessionId)
        }
    }
    func reconcileImport() async {
        await perform {
            guard let journal = self.importJournal else { throw RepositoryError.missingReference }
            let root = try self.sourceRoot(journal)
            let observed = try LegacyVaultImportAdapter.manifest(rootURL: root)
            let saved = try await self.repository.snapshot()
            let reconciliation = try journal.reconcile(saved)
            self.importReconciliation = "Source \(observed == (try journal.bundle.manifestSha256) ? "unchanged" : "changed; archived source retained") · \(reconciliation)"
        }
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
    func performUndo() async {
        await undoController.performUndo()
    }

    func setPreviewBlocks(_ blocks: [MakeTimePreviewBlock]) {
        previewBlocks = blocks
    }

    func discardPreviewBlocks() {
        previewBlocks = []
    }

    enum DropScheduleOutcome {
        case scheduled
        case needsConfirmation(WorkspaceSessionDraft)
        case failed
    }

    enum PlacementOutcome {
        case placed
        case needsConfirmation(WorkspaceSessionDraft)
        case unavailable
    }

    @discardableResult
    func scheduleDroppedTask(rawTaskID: String, on day: PlanningDay, startMinute: Int, zone: TimeZone) async -> Bool {
        guard let start = day.instant(at: startMinute) else { return false }
        let outcome = await dropTaskOutcome(rawTaskID: rawTaskID, on: day, start: start, zone: zone)
        return if case .scheduled = outcome { true } else { false }
    }

    func dropTaskOutcome(rawTaskID: String, on day: PlanningDay, start: Date, zone: TimeZone) async -> DropScheduleOutcome {
        guard let snapshot,
              let taskID = DomainID(rawValue: rawTaskID),
              let task = sessionTaskChoices.first(where: { $0.id == taskID }) else {
            return .failed
        }
        let bookings = PlanningBookings(sessions: snapshot.scheduleProjection.sessions, now: Date())
        guard bookings.disputedSeconds(for: task.id) == 0 else {
            errorMessage = "This task has unconfirmed or overlapping imported sessions. Review before scheduling."
            return .failed
        }
        let clampedStart = min(max(start, day.interval.start), day.interval.end.addingTimeInterval(-900))
        let minutes = UnscheduledPlanningSupport.defaultDropDurationMinutes(for: task, in: snapshot, now: Date())
        let end = min(day.interval.end, clampedStart.addingTimeInterval(TimeInterval(minutes * 60)))
        guard end > clampedStart else { return .failed }

        if let cutoff = UnscheduledPlanningSupport.deadlineCutoff(for: task, in: snapshot, zone: zone), end > cutoff {
            var draft = WorkspaceSessionDraft(taskId: task.id, timeZone: zone, start: clampedStart)
            draft.end = end
            return .needsConfirmation(draft)
        }

        let ok = await saveWorkSession(
            id: nil,
            taskId: task.id,
            start: clampedStart,
            end: end,
            timeZoneId: zone.identifier,
            reviewedRevision: nil
        )
        return ok ? .scheduled : .failed
    }

    @discardableResult
    func placeUnscheduledTask(
        _ task: TaskProjection,
        days: [PlanningDay],
        zone: TimeZone,
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool = false
    ) async -> Bool {
        let outcome = await placeUnscheduledTaskOutcome(
            task,
            days: days,
            zone: zone,
            externalEvents: externalEvents,
            calendarChecked: calendarChecked
        )
        return if case .placed = outcome { true } else { false }
    }

    func placeUnscheduledTaskOutcome(
        _ task: TaskProjection,
        days: [PlanningDay],
        zone: TimeZone,
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool = false
    ) async -> PlacementOutcome {
        guard let snapshot,
              let choice = UnscheduledPlanningSupport.singlePlacementChoice(
                for: task,
                in: snapshot,
                days: days,
                zone: zone,
                preferences: planningPreferences,
                externalEvents: externalEvents,
                calendarChecked: calendarChecked,
                now: Date()
              ) else { return .unavailable }

        if choice.requiresDeadlineConfirmation {
            var draft = WorkspaceSessionDraft(taskId: choice.taskID, timeZone: zone, start: choice.start)
            draft.end = choice.end
            draft.review = choice.review
            return .needsConfirmation(draft)
        }

        let ok = await saveWorkSession(
            id: nil,
            taskId: choice.taskID,
            start: choice.start,
            end: choice.end,
            timeZoneId: zone.identifier,
            reviewedRevision: nil,
            review: choice.review
        )
        return ok ? .placed : .unavailable
    }

    @discardableResult
    func quickAddTask(title: String, projectID: DomainID? = nil, due: DueValue? = nil) async -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return await perform {
            guard let snapshot = self.snapshot else { throw RepositoryError.missingReference }
            var data: JSONObject = [
                "title": .string(trimmed),
                "descriptionMarkdown": .string(""),
                "projectId": projectID.map { .string($0.rawValue) } ?? .null
            ]
            if let due {
                let encoded = try JSONEncoder().encode(due)
                data["due"] = try JSONDecoder().decode(JSONValue.self, from: encoded)
            }
            let request = try MutationRequest(
                mutationId: self.freshID("mutation"),
                workspaceId: snapshot.binding.workspaceId,
                entityId: self.freshID("task"),
                action: "create_task",
                expectedRevision: 0,
                data: data
            )
            try await self.stage(request)
        }
    }

    func acceptPreviewBlocks() async -> Bool {
        let blocks = previewBlocks
        guard !blocks.isEmpty else { return false }
        let zoneId = (planningPreferences?.timeZone() ?? .current).identifier
        var createdEntries: [(id: DomainID, start: Date, end: Date)] = []
        var remainingBlocks: [MakeTimePreviewBlock] = []
        let previousUndo = isPerformingUndo
        isPerformingUndo = true
        for block in blocks {
            let deadlineReview: SessionDeadlineReview? = {
                guard block.endsAfterDeadline,
                      let task = tasks.first(where: { $0.id == block.taskID }) else { return nil }
                return SessionDeadlineReview(
                    taskID: task.id,
                    due: task.content.due,
                    projectID: task.content.projectId,
                    target: projectTarget(for: task.id)
                )
            }()
            let result = await saveWorkSessionResult(
                id: nil,
                taskId: block.taskID,
                start: block.start,
                end: block.end,
                timeZoneId: zoneId,
                reviewedRevision: nil,
                review: block.review,
                deadlineReview: deadlineReview
            )
            if result.succeeded, let createdID = result.entityID {
                let wireStart = Instant(date: block.start, fractionalSeconds: false).date
                let wireEnd = Instant(date: block.end, fractionalSeconds: false).date
                createdEntries.append((createdID, wireStart, wireEnd))
            } else {
                remainingBlocks.append(block)
            }
        }
        isPerformingUndo = previousUndo
        previewBlocks = remainingBlocks
        if !createdEntries.isEmpty && !isPerformingUndo {
            let count = createdEntries.count
            undoController.register(label: "Scheduled \(count) session\(count == 1 ? "" : "s")") { [weak self] in
                guard let self else { return false }
                let prev = self.isPerformingUndo
                self.isPerformingUndo = true
                defer { self.isPerformingUndo = prev }
                var allSucceeded = true
                for entry in createdEntries {
                    guard let entity = self.snapshot?.entity(entry.id),
                          case let .session(session) = entity.visibleContent,
                          case let .resolved(curStart, curEnd, _) = session.timing,
                          abs(curStart.date.timeIntervalSince(entry.start)) < 0.01,
                          abs(curEnd.date.timeIntervalSince(entry.end)) < 0.01,
                          let rev = entity.confirmedRevision,
                          self.recordBlockReason(entry.id) == nil else {
                        allSucceeded = false
                        continue
                    }
                    let ok = await self.deleteWorkSession(id: entry.id, reviewedRevision: rev)
                    allSucceeded = allSucceeded && ok
                }
                return allSucceeded
            }
        }
        return remainingBlocks.isEmpty
    }

    @discardableResult func toggle(_ id: DomainID) async -> Bool {
        guard let task = tasks.first(where: { $0.id == id }), task.content.recurrence == nil else {
            errorMessage = "Recurring completion requires reviewed recurrence effects."; return false
        }
        let wasOpen = task.content.status == .open
        let title = task.content.title
        let ok = await mutate(id, action: wasOpen ? "complete_task" : "reopen_task", data: nil)
        if ok && !isPerformingUndo {
            let label = wasOpen ? "Completed \"\(title)\"" : "Reopened \"\(title)\""
            undoController.register(label: label) { [weak self] in
                guard let self else { return false }
                let prev = self.isPerformingUndo
                self.isPerformingUndo = true
                defer { self.isPerformingUndo = prev }
                return await self.toggle(id)
            }
        }
        return ok
    }
    func retryAfterPermission(_ item: OutboxItem) async {
        await perform {
            guard let repository = self.repository as? any TaskConflictResolving else {
                throw RepositoryError.unsupportedOperation("Retry is unavailable.")
            }
            try await repository.resolveConflict(entryId: item.clientEntryId, reviewedRevision: item.request.expectedRevision,
                                                 decision: .retryAfterPermission)
        }
    }

    func retryProjectCreation(_ item: OutboxItem) async {
        await perform {
            guard let repository = self.repository as? any TaskConflictResolving else {
                throw RepositoryError.unsupportedOperation("Project retry is unavailable.")
            }
            try await repository.resolveConflict(entryId: item.clientEntryId, reviewedRevision: 0, decision: .retryProjectCreation)
        }
    }

    func resolveConflict(_ item: OutboxItem, reviewedRevision: Int64, reapply: Bool) async {
        await perform {
            guard let repository = self.repository as? any TaskConflictResolving else {
                throw RepositoryError.unsupportedOperation("Conflict resolution is unavailable.")
            }
            let decision: TaskConflictDecision = reapply
                ? .reapply(mutationId: try self.freshID("mutation"), entryId: try self.freshID("entry"), createdAt: try self.localInstant())
                : .discard
            try await repository.resolveConflict(entryId: item.clientEntryId, reviewedRevision: reviewedRevision, decision: decision)
        }
    }

    func decide(_ reviewed: ProposalRecord, decision: ProposalDecisionType) async -> Bool {
        await perform {
            let mutationId = try self.freshID("decision")
            if self.accountWorkspace {
                guard let store = self.repository as? SQLiteRepository else { throw RepositoryError.unrecognizedDatabase }
                try await store.queueProposalDecision(reviewed: reviewed, decision: decision, mutationId: mutationId)
            } else {
                _ = try await self.repository.decideProposal(id: reviewed.id, decision: decision, mutationId: mutationId)
            }
        }
    }

    func discardRefusedDecision(_ id: DomainID) async {
        await perform {
            guard let store = self.repository as? SQLiteRepository else { throw RepositoryError.unrecognizedDatabase }
            try await store.discardRefusedDecision(id)
        }
    }
    func resolveDeadlineConflict(_ conflict: DeadlineConflict, useProposed: Bool) async -> Bool {
        if accountWorkspace {
            guard let reviewed = proposals.first(where: { $0.id == conflict.proposalId }) else { return false }
            return await decide(reviewed, decision: useProposed ? .accept : .reject)
        }
        return await perform {
            guard let task = self.snapshot?.entity(conflict.taskId),
                  let revision = task.confirmedRevision else {
                throw RepositoryError.missingReference
            }
            let chosenDeadline = useProposed ? conflict.proposedDeadline : conflict.currentDeadline
            let mutId = try self.freshID("resolve-deadline")
            let entryId = try self.freshID("entry")
            let now = try self.localInstant()
            try await self.repository.resolveDeadlineConflict(
                taskId: conflict.taskId,
                chosenDeadline: chosenDeadline,
                expectedRevision: revision,
                mutationId: mutId,
                entryId: entryId,
                createdAt: now
            )
        }
    }
    func undoField(taskId: DomainID, field: FieldName, previousValue: JSONValue?, expectedRevision: Int64) async -> Bool {
        await perform {
            guard let snapshot = self.snapshot,
                  let entity = snapshot.entity(taskId),
                  case let .task(record) = entity.confirmed else {
                throw RepositoryError.missingReference
            }
            let mutId = try self.freshID("undo")
            let request = try ReconciliationEngine.generateSelectiveUndoPatch(
                task: record,
                workspaceId: snapshot.binding.workspaceId,
                field: field,
                previousValue: previousValue,
                expectedRevision: expectedRevision,
                mutationId: mutId
            )
            try await self.stage(request)
        }
    }
    func toggleConnectionAutoAdd(connectionId: DomainID, autoAdd: Bool) async {
        await perform {
            try await self.repository.updateConnectionAutoAddPreference(connectionId: connectionId, autoAdd: autoAdd)
        }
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
    func saveProjectDates(_ dates: ProjectDates, for project: ProjectProjection) async -> Bool {
        guard let revision = project.confirmedRevision else { return false }
        return await updatePlanning(id: project.id, revision: revision, version: project.localVersion,
                                    action: "update_project", data: dates.json)
    }

    func saveTicketPlanning(_ planning: TicketPlanning, for task: TaskProjection) async -> Bool {
        guard let revision = task.confirmedRevision else { return false }
        return await updatePlanning(id: task.id, revision: revision, version: task.localVersion,
                                    action: "update_task", data: planning.json)
    }

    private func updatePlanning(id: DomainID, revision: Int64, version: Int64, action: String, data: JSONObject) async -> Bool {
        await perform {
            guard let snapshot = self.snapshot,
                  let writer = self.repository as? any TaskUIActionRepository else { throw RepositoryError.missingReference }
            guard self.recordBlockReason(id) == nil else { throw RepositoryError.pendingMutationRequiresReconciliation }
            let guardValue = TaskUIWriteGuard(entityId: id, confirmedRevision: revision, localVersion: version)
            let request = try MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                entityId: id, action: action, expectedRevision: revision, data: ["planning": .object(data)])
            try await writer.stage(request, entryId: self.freshID("entry"), createdAt: self.localInstant(), guarding: guardValue)
        }
    }

    func toggleInProject(_ task: TaskProjection, reviewedSessions: [SessionProjection]) async -> Bool {
        await perform {
            guard let snapshot = self.snapshot, let revision = task.confirmedRevision,
                  let writer = self.repository as? any ValidatedWriteRepository else { throw RepositoryError.missingReference }
            guard task.content.recurrence == nil, self.blockReason(task) == nil else {
                throw RepositoryError.pendingMutationRequiresReconciliation
            }
            let request = try MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                entityId: task.id, action: task.content.status == .open ? "complete_task" : "reopen_task", expectedRevision: revision)
            try await writer.stage(request, entryId: self.freshID("entry"), createdAt: self.localInstant()) { fresh in
                guard fresh.taskProjections.first(where: { $0.id == task.id }) == task,
                      fresh.scheduleProjection.sessions.filter({ $0.taskId == task.id }) == reviewedSessions else {
                    throw RepositoryError.revisionConflict
                }
            }
        }
    }

    var canScheduleSessions: Bool {
        !accountWorkspace || snapshot?.syncCoverage.contains(.workSession) == true
    }
    var sessionTaskChoices: [TaskProjection] {
        guard let snapshot else { return [] }
        let writes = Dictionary(grouping: snapshot.outbox, by: \.request.entityId)
        return tasks.filter { task in
            guard task.importProvenance == nil, task.localActionStatus == nil else { return false }
            if task.confirmedRevision == nil {
                guard let items = writes[task.id], items.count == 1, let create = items.first else { return false }
                return create.request.action == .createTask && create.state == .pending && task.content.status == .open
            }
            return snapshot.entity(task.id)?.draft == nil && writes[task.id] == nil
        }
    }
    func projectTarget(for taskID: DomainID) -> DateOnly? {
        guard let task = snapshot?.entity(taskID), case let .task(content) = task.visibleContent,
              let projectID = content.projectId, let project = snapshot?.entity(projectID),
              case let .project(details) = project.visibleContent else { return nil }
        return details.planning?.target
    }

    struct SessionDeadlineReview: Equatable, Sendable {
        let taskID: DomainID
        let due: DueValue?
        let projectID: DomainID?
        let target: DateOnly?

        func validate(in snapshot: RepositorySnapshot) throws {
            guard let current = snapshot.taskProjections.first(where: { $0.id == taskID }),
                  current.content.due == due, current.content.projectId == projectID,
                  snapshot.projectProjections.first(where: { $0.id == projectID })?.content.planning?.target == target else {
                throw RepositoryError.revisionConflict
            }
        }
    }

    func saveWorkSession(id: DomainID?, taskId: DomainID, start: Date, end: Date, timeZoneId: String, reviewedRevision: Int64?,
                         review: MakeTimeReview? = nil, deadlineReview: SessionDeadlineReview? = nil) async -> Bool {
        let result = await saveWorkSessionResult(
            id: id,
            taskId: taskId,
            start: start,
            end: end,
            timeZoneId: timeZoneId,
            reviewedRevision: reviewedRevision,
            review: review,
            deadlineReview: deadlineReview
        )
        return result.succeeded
    }

    private func saveWorkSessionResult(
        id: DomainID?,
        taskId: DomainID,
        start: Date,
        end: Date,
        timeZoneId: String,
        reviewedRevision: Int64?,
        review: MakeTimeReview? = nil,
        deadlineReview: SessionDeadlineReview? = nil
    ) async -> (succeeded: Bool, entityID: DomainID?, postRevision: Int64?) {
        let taskTitle = tasks.first(where: { $0.id == taskId })?.content.title ?? "session"
        var previousTiming: (start: Date, end: Date, zone: String)?
        if let id, let entity = snapshot?.entity(id), case let .session(session) = entity.visibleContent,
           case let .resolved(prevStart, prevEnd, prevZone) = session.timing {
            previousTiming = (prevStart.date, prevEnd.date, prevZone)
        }
        var targetID = id
        let ok = await perform {
            guard let snapshot = self.snapshot, let task = self.sessionTaskChoices.first(where: { $0.id == taskId }),
                  snapshot.entity(task.id) != nil else { throw RepositoryError.pendingMutationRequiresReconciliation }
            guard end > start, TimeZone(identifier: timeZoneId) != nil else { throw RepositoryError.invalidValue("session time") }
            if let review {
                guard id == review.move?.session.id, reviewedRevision == review.move?.revision, review.task.id == taskId else { throw RepositoryError.revisionConflict }
            }
            let fractional = id != nil
            let encodedStart = Instant(date: start, fractionalSeconds: fractional)
            let encodedEnd = Instant(date: end, fractionalSeconds: fractional)
            let timing: JSONObject = ["kind": .string("resolved"), "startAt": .string(encodedStart.rawValue),
                "endAt": .string(encodedEnd.rawValue), "timeZoneId": .string(timeZoneId)]
            let data: JSONObject
            var changesInterval = true
            if let id {
                guard let entity = snapshot.entity(id), entity.confirmedRevision == reviewedRevision,
                      self.recordBlockReason(id) == nil, case let .session(session) = entity.visibleContent,
                      session.taskId == taskId else { throw RepositoryError.revisionConflict }
                if case let .resolved(previousStart, previousEnd, _) = session.timing {
                    changesInterval = previousStart.date != start || previousEnd.date != end
                }
                data = ["timing": .object(timing)]
            } else { data = ["taskId": .string(taskId.rawValue), "timing": .object(timing)] }
            if changesInterval {
                let reading = self.planningPreferences?.externalCalendar == true && encodedStart.date < encodedEnd.date
                    ? self.calendarBusy(DateInterval(start: encodedStart.date, end: encodedEnd.date)) : nil
                if review?.checkedCalendar == true && reading == nil { throw RepositoryError.invalidValue("calendar review unavailable") }
                if reading?.contains(where: { $0.start < encodedEnd.date && $0.end > encodedStart.date }) == true {
                    throw RepositoryError.invalidValue("calendar occupied")
                }
            }
            let resolvedEntityID = try id ?? self.freshID("session")
            targetID = resolvedEntityID
            try await self.stage(MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                entityId: resolvedEntityID, action: id == nil ? "create_session" : "update_session",
                expectedRevision: reviewedRevision ?? 0, data: data), review: review, start: encodedStart.date, end: encodedEnd.date,
                bookingTask: task, zone: TimeZone(identifier: timeZoneId), deadlineReview: deadlineReview)
        }
        let wireStart = Instant(date: start, fractionalSeconds: id != nil).date
        let wireEnd = Instant(date: end, fractionalSeconds: id != nil).date
        let postRevision = ok ? targetID.flatMap { snapshot?.entity($0)?.confirmedRevision } : nil
        if ok && !isPerformingUndo {
            if let createdID = targetID, id == nil {
                undoController.register(label: "Scheduled \"\(taskTitle)\"") { [weak self] in
                    guard let self,
                          let entity = self.snapshot?.entity(createdID),
                          case let .session(session) = entity.visibleContent,
                          session.taskId == taskId,
                          case let .resolved(curStart, curEnd, _) = session.timing,
                          abs(curStart.date.timeIntervalSince(wireStart)) < 0.01,
                          abs(curEnd.date.timeIntervalSince(wireEnd)) < 0.01,
                          let rev = entity.confirmedRevision,
                          self.recordBlockReason(createdID) == nil else {
                        self?.errorMessage = "This session changed or is still syncing before Undo."
                        return false
                    }
                    let prev = self.isPerformingUndo
                    self.isPerformingUndo = true
                    defer { self.isPerformingUndo = prev }
                    return await self.deleteWorkSession(id: createdID, reviewedRevision: rev)
                }
            } else if let id, let previousTiming {
                let expectedTaskID = taskId
                undoController.register(label: "Updated \"\(taskTitle)\"") { [weak self] in
                    guard let self,
                          let entity = self.snapshot?.entity(id),
                          case let .session(session) = entity.visibleContent,
                          session.taskId == expectedTaskID,
                          case let .resolved(curStart, curEnd, _) = session.timing,
                          abs(curStart.date.timeIntervalSince(wireStart)) < 0.01,
                          abs(curEnd.date.timeIntervalSince(wireEnd)) < 0.01,
                          let rev = entity.confirmedRevision,
                          self.recordBlockReason(id) == nil else {
                        self?.errorMessage = "This session changed before Undo. Review before reverting."
                        return false
                    }
                    let prev = self.isPerformingUndo
                    self.isPerformingUndo = true
                    defer { self.isPerformingUndo = prev }
                    return await self.saveWorkSession(id: id, taskId: expectedTaskID, start: previousTiming.start, end: previousTiming.end, timeZoneId: previousTiming.zone, reviewedRevision: rev)
                }
            }
        }
        return (ok, targetID, postRevision)
    }
    func deleteWorkSession(id: DomainID, reviewedRevision: Int64) async -> Bool {
        var restoredSession: (taskId: DomainID, start: Date, end: Date, zone: String, title: String)?
        if let entity = snapshot?.entity(id), case let .session(session) = entity.visibleContent,
           case let .resolved(s, e, z) = session.timing {
            let title = tasks.first(where: { $0.id == session.taskId })?.content.title ?? "session"
            restoredSession = (session.taskId, s.date, e.date, z, title)
        }
        let ok = await perform {
            guard let snapshot = self.snapshot, let entity = snapshot.entity(id), entity.confirmedRevision == reviewedRevision,
                  self.recordBlockReason(id) == nil, case let .session(session) = entity.visibleContent,
                  self.sessionTaskChoices.contains(where: { $0.id == session.taskId })
            else { throw RepositoryError.revisionConflict }
            try await self.stage(MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                entityId: id, action: "delete_session", expectedRevision: reviewedRevision))
        }
        if ok && !isPerformingUndo, let restoredSession {
            undoController.register(label: "Unscheduled \"\(restoredSession.title)\"") { [weak self] in
                guard let self else { return false }
                let prev = self.isPerformingUndo
                self.isPerformingUndo = true
                defer { self.isPerformingUndo = prev }
                return await self.saveWorkSession(id: nil, taskId: restoredSession.taskId, start: restoredSession.start, end: restoredSession.end, timeZoneId: restoredSession.zone, reviewedRevision: nil)
            }
        }
        return ok
    }
    private func stage(_ request: MutationRequest, review: MakeTimeReview? = nil,
                       start: Date? = nil, end: Date? = nil, bookingTask: TaskProjection? = nil, zone: TimeZone? = nil,
                       deadlineReview: SessionDeadlineReview? = nil) async throws {
        guard !isRetired else { throw AccountBindingError.signInRequired }
        if accountWorkspace, request.action.entityKind != .task, snapshot?.syncCoverage.contains(request.action.entityKind) != true {
            throw RepositoryError.unsupportedOperation("Synchronization for this record type is unavailable")
        }
        let now = Instant.now()
        if request.action == .createSession || request.action == .updateSession {
            guard let start, let end, let zone, let bookingTask, let writer = repository as? any ValidatedWriteRepository else {
                throw RepositoryError.unsupportedOperation("This workspace cannot validate the booking")
            }
            try await writer.stage(request, entryId: freshID("entry"), createdAt: now) { fresh in
                try deadlineReview?.validate(in: fresh)
                if let review {
                    try review.validate(in: fresh, start: start, end: end, now: Date())
                } else {
                    guard fresh.taskProjections.first(where: { $0.id == bookingTask.id }) == bookingTask else {
                        throw RepositoryError.revisionConflict
                    }
                    try fresh.scheduleProjection.validateManualBooking(id: request.action == .updateSession ? request.entityId : nil,
                                                                        start: start, end: end, zone: zone)
                }
            }
        } else {
            try await repository.stage(request, entryId: freshID("entry"), createdAt: now)
        }
    }
    private func freshID(_ prefix: String) throws -> DomainID { try DomainID("local:\(prefix):\(UUID().uuidString)") }
    @discardableResult private func perform(_ operation: () async throws -> Void) async -> Bool {
        guard !isBusy, !requiresReload, !isRetired else { return false }
        isBusy = true; defer { isBusy = false }
        do { try await operation() }
        catch {
            guard !isRetired else { return false }
            let failure = Self.userMessage(error)
            // A failed operation never restores an old workspace snapshot. Preserve drafts in
            // each window, and read any unrelated concurrent repository updates instead.
            if let fresh = try? await repository.snapshot(), !isRetired { snapshot = fresh }
            guard !isRetired else { return false }
            errorMessage = failure; return false
        }
        guard !isRetired else { return false }
        didCommit?()
        // The mutation committed. Never report this as a failed Save or permit a new identity retry.
        do {
            let fresh = try await repository.snapshot()
            guard !isRetired else { return false }
            snapshot = fresh; errorMessage = nil
        }
        catch {
            guard !isRetired else { return false }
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


// Repository-specific mapping ends here. Shared views receive only neutral values and callbacks.
extension RepositoryWorkspaceModel {
    func recordBlockReason(_ id: DomainID, reference: Bool = false) -> String? {
        if requiresReload { return "Saved changes need reload before further edits." }
        guard let snapshot, let entity = snapshot.entity(id) else { return "Record unavailable." }
        if let provenance = entity.importProvenance { return provenance.stateDescription }
        if let pending = snapshot.pendingState(for: id) { return Self.pendingExplanation(pending) }
        if entity.confirmedRevision == nil { return "Awaiting confirmation. Further edits are blocked." }
        if entity.isDeleted { return "Record is deleted." }
        if let group = snapshot.actionGroups.first(where: { row in
            row.holdsGuards && (reference ? row.group.preview.affectedIds.contains(id) : row.group.preview.guards.contains { $0.entityId == id })
        }) {
            return group.status == .conflict ? "A local action conflicts with current data. Inspect or cancel its preserved proposal in Local actions." : "A local action is pending. Inspect or cancel it in Local actions before editing."
        }
        return nil
    }
    func actionInspection(_ row: TaskUIActionJournal) -> TaskActionInspectionValue? {
        guard let snapshot else { return nil }
        func json<T: Encodable>(_ value: T) -> String {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let bytes = try? encoder.encode(value) else { return "Content unavailable for display." }
            return String(decoding: bytes, as: UTF8.self)
        }
        let preview = row.group.preview
        let ids = Set(preview.guards.map(\.entityId) + preview.effects.map(\.entityId)).sorted()
        let records = ids.map { id -> TaskActionRecordInspectionValue in
            let capture = preview.guards.first { $0.entityId == id }
            let effect = preview.effects.first { $0.entityId == id }
            // Read the raw cache, including hidden/deleted records; never the group's overlay.
            let base = snapshot.entity(id)
            let title: String
            switch base?.visibleContent {
            case let .task(task): title = "Task · " + task.title
            case let .project(project): title = "Project · " + project.title
            case let .session(session): title = "Work session · " + Self.sessionText(session.timing)
            case nil: title = "Current base unavailable"
            }
            let disposition = effect.map { $0.pendingLocalDeletion ? "Proposed local hide; content retained" : ($0.patch == nil ? "Retained unchanged" : "Proposed field changes") } ?? "Captured context; no proposed changes"
            return TaskActionRecordInspectionValue(id: .init(rawValue: id.rawValue), title: title, effect: disposition,
                proposedPatch: (effect?.patch).map { json($0.fields) } ?? "No field changes proposed.",
                capturedConfirmedRevision: capture?.confirmedRevision, capturedLocalVersion: capture?.localVersion,
                currentBase: base.map { json($0) } ?? "Current base record is unavailable.")
        }
        return TaskActionInspectionValue(immutablePayload: String(decoding: row.group.payloadBytes, as: UTF8.self), records: records)
    }
    var taskRows: [TaskRowValue] {
        let sessions = Dictionary(grouping: snapshot?.scheduleProjection.sessions ?? [], by: \.taskId)
        let zone = planningPreferences?.timeZone() ?? .current
        let now = Date()
        return tasks.map { task in
            let c = task.content
            return TaskRowValue(id: .init(rawValue: task.id.rawValue), projectID: c.projectId.map { .init(rawValue: $0.rawValue) }, parentID: c.parentId.map { .init(rawValue: $0.rawValue) },
                title: c.title, description: c.descriptionMarkdown, projectTitle: projectTitle(c.projectId), completed: c.status == .completed,
                deadline: c.due.map { Self.shortDeadlineText($0, zone: zone) }, priority: c.priority?.rawValue, effort: c.estimateSeconds.map(TaskEffort.label),
                recurrence: c.recurrence.map(Self.recurrenceText),
                isOverdue: c.status == .open && Self.isDueOverdue(c.due, now: now, zone: zone),
                sessions: (sessions[task.id] ?? []).map { Self.sessionText($0.timing) }, blockedReason: blockReason(task))
        }
    }
    var taskGroups: [TaskProjectGroupValue] {
        let rows = taskRows
        var groups = [TaskProjectGroupValue(projectID: nil, title: "Inbox", palette: "slate", blockedReason: nil, rows: rows.filter { $0.projectID == nil })]
        groups += (snapshot?.projectProjections ?? []).map { project in
            TaskProjectGroupValue(projectID: .init(rawValue: project.id.rawValue), title: project.content.title, palette: project.content.palette,
                                  blockedReason: recordBlockReason(project.id), rows: rows.filter { $0.projectID?.rawValue == project.id.rawValue })
        }
        return groups
    }
    var projectChoices: [TaskChoiceValue] { projectChoices(forCapture: false) }

    func projectChoices(forCapture: Bool) -> [TaskChoiceValue] {
        let queued = Set((snapshot?.outbox ?? []).filter(\.isAwaitingProjectCreation).map(\.request.entityId))
        return [TaskChoiceValue(id: "", title: "Inbox", enabled: !requiresReload)] + (snapshot?.projectProjections ?? []).map {
            let localCapture = forCapture && !requiresReload && $0.confirmedRevision == nil && queued.contains($0.id)
            let enabled = localCapture || recordBlockReason($0.id, reference: true) == nil
            return TaskChoiceValue(id: $0.id.rawValue, title: $0.content.title + (enabled ? "" : " · unavailable"), enabled: enabled)
        }
    }
    func parentChoices(_ draft: TaskEditorDraft) -> [TaskChoiceValue] {
        var excluded = Set<String>()
        if let id = draft.taskID {
            excluded.insert(id.rawValue)
            var changed = true
            while changed {
                let before = excluded.count
                for task in tasks where task.content.parentId.map({ excluded.contains($0.rawValue) }) == true { excluded.insert(task.id.rawValue) }
                changed = before != excluded.count
            }
        }
        return [TaskChoiceValue(id: "", title: "No parent", enabled: true)] + tasks.filter {
            ($0.content.projectId?.rawValue ?? "") == draft.values.projectID && !excluded.contains($0.id.rawValue)
        }.map { TaskChoiceValue(id: $0.id.rawValue, title: $0.content.title, enabled: recordBlockReason($0.id, reference: true) == nil) }
    }
    func beginTaskEditor(_ id: TaskPresentationID? = nil, projectID: TaskPresentationID? = nil) -> TaskEditorDraft? {
        let token = UUID()
        if let id {
            guard let task = tasks.first(where: { $0.id.rawValue == id.rawValue }), let entity = snapshot?.entity(task.id) else { return nil }
            var value = TaskEditorValues()
            let c = task.content
            value.title = c.title; value.description = c.descriptionMarkdown; value.projectID = c.projectId?.rawValue ?? ""; value.parentID = c.parentId?.rawValue ?? ""
            switch c.due { case let .date(d): value.deadlineKind = "date"; value.deadline = d.rawValue
            case let .instant(d): value.deadlineKind = "instant"; value.deadline = d.rawValue
            case nil: break }
            value.priority = c.priority?.rawValue ?? ""; value.estimate = c.estimateSeconds.map(TaskEffort.label) ?? ""
            value.tags = c.tags.joined(separator: "\n"); value.links = c.links.joined(separator: "\n")
            if let revision = entity.confirmedRevision { editorGuards[token] = TaskUIWriteGuard(entityId: task.id, confirmedRevision: revision, localVersion: entity.localVersion) }
            editorOrigins[token] = value
            let row = taskRows.first { $0.id == id }
            return TaskEditorDraft(id: token, taskID: id, original: value, values: value, readOnlyReason: blockReason(task), recurrence: row?.recurrence, sessions: row?.sessions ?? [], recordedEffort: c.spentSeconds.map { "\(TaskEffort.label($0)) recorded" } ?? "Unknown · original value retained")
        }
        var value = TaskEditorValues(); value.projectID = projectID?.rawValue ?? ""
        editorOrigins[token] = value
        return TaskEditorDraft(id: token, taskID: nil, original: value, values: value, readOnlyReason: nil, recurrence: nil, sessions: [], recordedEffort: "No recorded effort")
    }
    func discardEditor(_ token: UUID) { editorGuards.removeValue(forKey: token); editorOrigins.removeValue(forKey: token); projectOrigins.removeValue(forKey: token) }
    private func routinePatch(_ value: TaskEditorValues, original: TaskEditorValues) throws -> JSONObject {
        var fields: JSONObject = [:]
        if value.title != original.title { fields["title"] = .string(value.title) }
        if value.description != original.description { fields["descriptionMarkdown"] = .string(value.description) }
        if value.priority != original.priority {
            guard value.priority.isEmpty || Priority(rawValue: value.priority) != nil else { throw RepositoryError.invalidValue("priority") }
            fields["priority"] = value.priority.isEmpty ? .null : .string(value.priority)
        }
        if value.estimate != original.estimate {
            if value.estimate.isEmpty { fields["estimateSeconds"] = .null }
            else { guard let seconds = TaskEffort.seconds(value.estimate) else { throw RepositoryError.invalidValue("estimated effort") }; fields["estimateSeconds"] = .integer(seconds) }
        }
        if value.tags != original.tags { fields["tags"] = .array(value.tags.components(separatedBy: .newlines).filter { !$0.isEmpty }.map(JSONValue.string)) }
        if value.links != original.links { fields["links"] = .array(value.links.components(separatedBy: .newlines).filter { !$0.isEmpty }.map(JSONValue.string)) }
        if value.deadlineKind != original.deadlineKind || value.deadline != original.deadline {
            switch value.deadlineKind {
            case "none": fields["due"] = .null
            case "date": fields["due"] = .object(["kind": .string("date"), "date": .string(try DateOnly(value.deadline).rawValue)])
            case "instant": fields["due"] = .object(["kind": .string("instant"), "at": .string(try Instant(value.deadline).rawValue)])
            default: throw RepositoryError.invalidValue("deadline kind")
            }
        }
        return fields
    }
    func saveTaskEditor(_ draft: TaskEditorDraft) async -> TaskEditorSaveResult {
        guard !isBusy, !requiresReload, draft.readOnlyReason == nil, let original = editorOrigins[draft.id] else { return .failed }
        do {
            var fields = try routinePatch(draft.values, original: original)
            if let id = draft.taskID {
                guard let capture = editorGuards[draft.id] else { throw RepositoryError.revisionConflict }
                let structural = draft.values.projectID != original.projectID || draft.values.parentID != original.parentID
                if structural {
                    let project = try draft.values.projectID.isEmpty ? nil : DomainID(draft.values.projectID)
                    let parent = try draft.values.parentID.isEmpty ? nil : DomainID(draft.values.parentID)
                    let ordered = tasks.filter { $0.content.projectId == project && $0.content.parentId == parent && $0.id.rawValue != id.rawValue }.map(\.id) + [capture.entityId]
                    guard let confirmation = await prepareAction(.moveSubtree(taskId: capture.entityId, projectId: project, parentId: parent, orderedSiblingIds: ordered, patch: try fields.isEmpty ? nil : TaskPatch(fields)), opening: capture, editor: draft.id) else { return .failed }
                    return .review(confirmation)
                }
                if fields.isEmpty { discardEditor(draft.id); return .saved }
                let success = await perform {
                    guard let repo = self.repository as? any TaskUIActionRepository else { throw RepositoryError.unsupportedOperation("guarded editor unavailable") }
                    let request = try MutationRequest(mutationId: self.freshID("mutation"), workspaceId: self.snapshot!.binding.workspaceId, entityId: capture.entityId,
                        action: "update_task", expectedRevision: capture.confirmedRevision, data: fields)
                    try await repo.stage(request, entryId: self.freshID("entry"), createdAt: self.localInstant(), guarding: capture)
                }
                if success { discardEditor(draft.id); return .saved }; return .failed
            }
            fields["title"] = .string(draft.values.title); fields["descriptionMarkdown"] = .string(draft.values.description)
            fields["projectId"] = draft.values.projectID.isEmpty ? .null : .string(try DomainID(draft.values.projectID).rawValue)
            fields["parentId"] = draft.values.parentID.isEmpty ? .null : .string(try DomainID(draft.values.parentID).rawValue)
            let success = await perform {
                guard let snapshot = self.snapshot else { throw RepositoryError.missingReference }
                try await self.stage(MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId,
                    entityId: self.freshID("task"), action: "create_task", expectedRevision: 0, data: fields))
            }
            if success { discardEditor(draft.id); return .saved }; return .failed
        } catch { errorMessage = Self.userMessage(error); return .failed }
    }
    func beginProjectEditor(_ id: TaskPresentationID? = nil) -> ProjectEditorDraft? {
        let token = UUID()
        if let id {
            guard let project = snapshot?.projectProjections.first(where: { $0.id.rawValue == id.rawValue }) else { return nil }
            if let revision = project.confirmedRevision { editorGuards[token] = TaskUIWriteGuard(entityId: project.id, confirmedRevision: revision, localVersion: project.localVersion) }
            let draft = ProjectEditorDraft(id: token, projectID: id, originalTitle: project.content.title, originalNotes: project.content.notesMarkdown, originalPalette: project.content.palette ?? "",
                title: project.content.title, notes: project.content.notesMarkdown, palette: project.content.palette ?? "", readOnlyReason: recordBlockReason(project.id))
            projectOrigins[token] = draft; return draft
        }
        let draft = ProjectEditorDraft(id: token, projectID: nil, originalTitle: "", originalNotes: "", originalPalette: "", title: "", notes: "", palette: "matcha", readOnlyReason: nil)
        projectOrigins[token] = draft; return draft
    }
    func saveProjectEditor(_ draft: ProjectEditorDraft) async -> Bool {
        guard let original = projectOrigins[draft.id], draft.readOnlyReason == nil, !isBusy else { return false }
        var fields: JSONObject = [:]
        if draft.title != original.title { fields["title"] = .string(draft.title) }
        if draft.notes != original.notes { fields["notesMarkdown"] = .string(draft.notes) }
        if draft.palette != original.palette { fields["palette"] = draft.palette.isEmpty ? .null : .string(draft.palette) }
        if draft.projectID == nil { fields["title"] = .string(draft.title); fields["notesMarkdown"] = .string(draft.notes); fields["palette"] = draft.palette.isEmpty ? .null : .string(draft.palette) }
        if fields.isEmpty { discardEditor(draft.id); return true }
        let success = await perform {
            guard let snapshot = self.snapshot else { throw RepositoryError.missingReference }
            if let id = draft.projectID {
                guard let capture = self.editorGuards[draft.id], let repo = self.repository as? any TaskUIActionRepository else { throw RepositoryError.revisionConflict }
                let request = try MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId, entityId: DomainID(id.rawValue), action: "update_project", expectedRevision: capture.confirmedRevision, data: fields)
                try await repo.stage(request, entryId: self.freshID("entry"), createdAt: self.localInstant(), guarding: capture)
            } else {
                try await self.stage(MutationRequest(mutationId: self.freshID("mutation"), workspaceId: snapshot.binding.workspaceId, entityId: self.freshID("project"), action: "create_project", expectedRevision: 0, data: fields))
            }
        }
        if success { discardEditor(draft.id) }; return success
    }
    private func localInstant() -> Instant { Instant.now() }
    func prepareAction(_ action: TaskUIAction, opening: TaskUIWriteGuard? = nil, editor: UUID? = nil) async -> TaskActionConfirmation? {
        guard !isBusy, !requiresReload, !isRetired else { return nil }
        isBusy = true; defer { isBusy = false }
        do {
            guard let repo = repository as? any TaskUIActionRepository else { throw RepositoryError.unsupportedOperation("local actions unavailable") }
            let preview = try await repo.preview(action)
            if let opening { guard preview.guards.contains(opening) else { throw RepositoryError.revisionConflict } }
            // Format the proposal from a fresh base whose affected membership and versions
            // still match the immutable preview. The shared command gate spans both reads;
            // no later model write can be replaced by this suspended preparation.
            let fresh = try await repo.snapshot()
            let verified = try await repo.preview(action)
            guard !isRetired else { return nil }
            guard verified == preview else { throw RepositoryError.revisionConflict }
            snapshot = fresh
            let token = UUID(); actionPreviews[token] = preview; actionIDs[token] = LocalTaskOperationID(try freshID("action")); actionEditors[token] = editor
            errorMessage = nil
            let title: String
            switch action { case .moveSubtree: title = "Move task subtree"; case .reorderSiblings: title = "Reorder sibling subtrees"
            case .deleteTask: title = accountWorkspace ? "Delete Inbox task" : "Delete tasks locally"; case .deleteProject: title = accountWorkspace ? "Delete empty project" : "Delete project locally" }
            let effects = preview.effects.map { effect -> String in
                let entity = snapshot?.entity(effect.entityId)
                let name: String
                switch entity?.visibleContent { case let .task(task): name = task.title; case let .project(project): name = project.title; case let .session(session):
                    let owner: String
                    if case let .task(task) = snapshot?.entity(session.taskId)?.visibleContent { owner = task.title } else { owner = "Task" }
                    name = owner + " · " + Self.sessionText(session.timing); case nil: name = effect.entityId.rawValue }
                let detail: String
                if effect.pendingLocalDeletion { detail = accountWorkspace ? "delete after server confirmation" : "hide locally; content retained" }
                else if let fields = effect.patch?.fields {
                    detail = fields.keys.sorted().map { key -> String in
                        switch key {
                        case "projectId":
                            let target: DomainID?; if case let .string(raw) = fields[key] { target = try? DomainID(raw) } else { target = nil }
                            return "Project → " + self.projectTitle(target)
                        case "parentId":
                            if case let .string(raw) = fields[key], let parent = self.tasks.first(where: { $0.id.rawValue == raw }) { return "Parent → " + parent.content.title }
                            return "Parent → project root"
                        case "sortKey": return "Sibling order updated"
                        default: return (["title": "Title", "descriptionMarkdown": "Description", "due": "Deadline", "priority": "Priority", "estimateSeconds": "Estimated effort", "tags": "Tags", "links": "Links"][key] ?? key) + " updated"
                        }
                    }.joined(separator: ", ")
                }
                else { detail = "retained unchanged" }
                let kind = effect.kind == .workSession ? "Work session" : (effect.kind == .project ? "Project" : "Task")
                return effect.kind == .workSession ? "\(name) · \(detail)" : "\(name) · \(kind) · \(detail)"
            }
            return TaskActionConfirmation(id: token, title: title, taskCount: preview.taskCount, projectCount: preview.projectCount, sessionCount: preview.sessionCount, effects: effects)
        } catch {
            guard !isRetired else { return nil }
            let failure = Self.userMessage(error)
            if let fresh = try? await repository.snapshot(), !isRetired { snapshot = fresh }
            guard !isRetired else { return nil }
            errorMessage = failure; return nil
        }
    }
    func confirmAction(_ token: UUID) async -> Bool {
        guard let preview = actionPreviews[token], let operationID = actionIDs[token] else { return false }
        let success = await perform {
            guard let repo = self.repository as? any TaskUIActionRepository else { throw RepositoryError.unsupportedOperation("local actions unavailable") }
            if self.accountWorkspace {
                guard preview.effects.count == 1, preview.sessionCount == 0,
                      try await repo.preview(preview.action) == preview else {
                    throw RepositoryError.unsupportedOperation("This change requires structural review.")
                }
                let target: DomainID, action: String, data: JSONObject?
                switch preview.action {
                case let .deleteTask(taskId, _):
                    target = taskId; action = "delete_task"; data = nil
                case let .deleteProject(projectId, disposition):
                    guard preview.taskCount == 0, self.snapshot?.syncCoverage.contains(.project) == true,
                          let revision = preview.guards.first(where: { $0.entityId == projectId })?.confirmedRevision else {
                        throw RepositoryError.unsupportedOperation("Only an empty project can be removed here.")
                    }
                    let impact: JSONObject = ["projectId": .string(projectId.rawValue), "projectRevision": .integer(revision),
                        "taskIds": .array([]), "taskRevisions": .object([:]), "sessionIds": .array([])]
                    target = projectId; action = "delete_project"
                    data = ["impactHash": .string(ImportEncoding.sha256(try ImportEncoding.canonical(impact))),
                            "taskDisposition": .string(disposition.rawValue)]
                default: throw RepositoryError.unsupportedOperation("This change requires structural review.")
                }
                guard let guardValue = preview.guards.first(where: { $0.entityId == target }) else { throw RepositoryError.revisionConflict }
                let request = try MutationRequest(mutationId: operationID.value, workspaceId: preview.binding.workspaceId,
                    entityId: target, action: action, expectedRevision: guardValue.confirmedRevision, data: data)
                try await repo.stage(request, entryId: self.freshID("entry"), createdAt: self.localInstant(), guarding: guardValue)
            } else {
                _ = try await repo.commit(preview, operationId: operationID)
            }
        }
        if success { if let editor = actionEditors[token] { discardEditor(editor) }; discardAction(token) }; return success
    }
    func discardAction(_ token: UUID) { actionPreviews.removeValue(forKey: token); actionIDs.removeValue(forKey: token); actionEditors.removeValue(forKey: token) }
    func cancelGroup(_ id: LocalTaskOperationID) async {
        await perform {
            guard let repo = self.repository as? any TaskUIActionRepository else { throw RepositoryError.unsupportedOperation("local actions unavailable") }
            _ = try await repo.cancel(id)
        }
    }
    func prepareTaskDeletion(_ id: TaskPresentationID, subtree: Bool) async -> TaskActionConfirmation? {
        do { return await prepareAction(.deleteTask(taskId: try DomainID(id.rawValue), includeSubtasks: subtree)) }
        catch { errorMessage = Self.userMessage(error); return nil }
    }
    func prepareProjectDeletion(_ id: TaskPresentationID, trash: Bool) async -> TaskActionConfirmation? {
        do { return await prepareAction(.deleteProject(projectId: try DomainID(id.rawValue), disposition: trash ? .trashTasks : .moveToInbox)) }
        catch { errorMessage = Self.userMessage(error); return nil }
    }
    func prepareReorder(_ id: TaskPresentationID, offset: Int) async -> TaskActionConfirmation? {
        guard let task = tasks.first(where: { $0.id.rawValue == id.rawValue }) else { return nil }
        var siblings = tasks.filter { $0.content.projectId == task.content.projectId && $0.content.parentId == task.content.parentId }.map(\.id)
        guard let index = siblings.firstIndex(of: task.id), siblings.indices.contains(index + offset) else { return nil }
        siblings.swapAt(index, index + offset)
        return await prepareAction(.reorderSiblings(scope: .init(projectId: task.content.projectId, parentId: task.content.parentId), orderedIds: siblings))
    }
    /// Pure local drag affordance. Repository preconditions are still checked on drop/commit.
    func canDragTask(_ id: TaskPresentationID) -> Bool {
        guard !isBusy, !requiresReload, let root = tasks.first(where: { $0.id.rawValue == id.rawValue }) else { return false }
        if let project = root.content.projectId, recordBlockReason(project, reference: true) != nil { return false }
        if let parent = root.content.parentId, recordBlockReason(parent, reference: true) != nil { return false }
        var seen = Set<DomainID>()
        func eligible(_ task: TaskProjection) -> Bool {
            guard seen.insert(task.id).inserted, blockReason(task) == nil else { return false }
            let sessions = snapshot?.scheduleProjection.sessions.filter { $0.taskId == task.id } ?? []
            guard sessions.allSatisfy({ recordBlockReason($0.id) == nil }) else { return false }
            return tasks.filter { $0.content.parentId == task.id }.allSatisfy { $0.content.projectId == task.content.projectId && eligible($0) }
        }
        return eligible(root)
    }
    func canDropSibling(_ source: TaskPresentationID?, before target: TaskPresentationID) -> Bool {
        guard let source, source != target, let a = tasks.first(where: { $0.id.rawValue == source.rawValue }), let b = tasks.first(where: { $0.id.rawValue == target.rawValue }),
              a.content.projectId == b.content.projectId, a.content.parentId == b.content.parentId else { return false }
        return tasks.filter { $0.content.projectId == a.content.projectId && $0.content.parentId == a.content.parentId }.allSatisfy { canDragTask(.init(rawValue: $0.id.rawValue)) }
    }
    func prepareDrop(_ source: String, before target: TaskPresentationID) async -> TaskActionConfirmation? {
        guard let a = tasks.first(where: { $0.id.rawValue == source }), let b = tasks.first(where: { $0.id.rawValue == target.rawValue }),
              a.id != b.id, a.content.projectId == b.content.projectId, a.content.parentId == b.content.parentId else { return nil }
        var siblings = tasks.filter { $0.content.projectId == a.content.projectId && $0.content.parentId == a.content.parentId }.map(\.id)
        siblings.removeAll { $0 == a.id }; guard let index = siblings.firstIndex(of: b.id) else { return nil }; siblings.insert(a.id, at: index)
        return await prepareAction(.reorderSiblings(scope: .init(projectId: a.content.projectId, parentId: a.content.parentId), orderedIds: siblings))
    }
    func prepareMove(_ source: String, project: TaskPresentationID?) async -> TaskActionConfirmation? {
        guard let task = tasks.first(where: { $0.id.rawValue == source }) else { return nil }
        let projectID = project.flatMap { try? DomainID($0.rawValue) }
        let siblings = tasks.filter { $0.content.projectId == projectID && $0.content.parentId == nil && $0.id != task.id }.map(\.id) + [task.id]
        return await prepareAction(.moveSubtree(taskId: task.id, projectId: projectID, parentId: nil, orderedSiblingIds: siblings))
    }
    func togglePresented(_ id: TaskPresentationID) async {
        do { _ = await toggle(try DomainID(id.rawValue)) } catch { errorMessage = Self.userMessage(error) }
    }
    enum ConflictServerFieldValue: Equatable {
        case value(JSONValue)
        case unavailable
    }

    /// Decode fields from the unwrapped domain record rather than the DomainRecord enum wrapper.
    static func conflictServerValues(for record: DomainRecord, fields: [String]) -> [String: ConflictServerFieldValue] {
        let encoded: Data?
        switch record {
        case let .task(task): encoded = try? JSONEncoder().encode(task)
        case let .project(project): encoded = try? JSONEncoder().encode(project)
        case let .session(session): encoded = try? JSONEncoder().encode(session)
        }
        guard let encoded, let object = try? JSONDecoder().decode(JSONObject.self, from: encoded) else {
            return Dictionary(uniqueKeysWithValues: fields.map { ($0, .unavailable) })
        }
        return Dictionary(uniqueKeysWithValues: fields.map { field in
            if let value = object[field] { return (field, .value(value)) }
            return (field, .unavailable)
        })
    }

    static func userMessage(_ error: Error) -> String {
        switch error as? RepositoryError {
        case .revisionConflict: return "This record changed while the editor was open. Your draft is preserved; review current data before reopening to save."
        case .pendingMutationRequiresReconciliation: return "Editing is unavailable while related changes await reconciliation. Your draft is preserved; inspect the editor and Local actions."
        case .entityDeleted: return "This record is no longer available for editing. Your draft is preserved."
        case .invalidValue("estimated effort"):
            return "Enter a positive number of minutes or a duration like 1h 30m."
        case .invalidValue("planning window"):
            return "Choose a future block inside the selected hours and before the deadline."
        case .invalidValue("calendar occupied"):
            return "Apple Calendar is busy during this time. Choose another opening. Your draft is preserved."
        case .invalidValue("calendar review unavailable"):
            return "Calendar availability changed. Review the current plan before saving."
        case .invalidValue("occupied"):
            return "Another session occupies this time. Choose a different opening."
        case .invalidValue("local action effect limit"):
            return "This action affects more than 100 records. Choose a smaller set; no changes were saved."
        case .invalidValue("date"), .invalidValue("instant"), .invalidValue("deadline kind"):
            return "Enter a valid deadline date or an instant with Z or an explicit offset. Your draft is preserved."
        case .invalidValue("parent project"), .invalidValue("parent cycle"), .invalidValue("parent cycle or project"), .invalidValue("cross-project root parent"):
            return "This hierarchy cannot be changed safely. Review the current project and parent; your draft is preserved."
        case .invalidValue("complete sibling order"):
            return "The sibling list changed. Refresh and review its current order; no changes were saved."
        case .invalidValue:
            return "Some values are invalid. Check the title, deadline, effort and links. Your draft is preserved."
        case .missingReference:
            return "A related task or project is no longer available. Your draft is preserved."
        case .bindingMismatch, .unrecognizedDatabase:
            return "This workspace cache could not be opened. Review workspace diagnostics before editing."
        case .identityCollision, .payloadMismatch:
            return "This change does not match its saved identity. Your draft is preserved; inspect diagnostics before retrying."
        case .inconsistentRevision:
            return "Current data could not be reconciled. Your draft is preserved; review current data before retrying."
        case .entryNotFound:
            return "This saved change is no longer available."
        case .invalidTransition:
            return "This saved change cannot be changed in its current state."
        case .unsupportedOperation:
            return "That action is unavailable in this workspace. Your draft is preserved."
        default: return (error as NSError).localizedDescription
        }
    }
    static func pendingExplanation(_ state: OutboxState) -> String {
        switch state {
        case .pending: "Saved locally; synchronization pending. Open the editor to view your preserved draft."
        case .inFlight: "Sending changes. Editing is paused; your draft remains viewable in the editor."
        case .conflict: "Open Outbox to compare your draft with the server and resolve the conflict."
        case .permissionRequired: "Editing needs permission. Your preserved draft remains viewable in the editor."
        }
    }
    static func recurrenceText(_ value: RecurrenceMembership) -> String {
        switch value {
        case let .legacyUnlinked(frequency, anchor, zone): return "\(frequency.rawValue.capitalized) · \(anchor.rawValue) anchor · \(zone ?? "time zone unknown") · historical recurrence"
        case let .linked(_, _, index): return "Recurring occurrence \(index + 1) · rule managed separately"
        }
    }
    static func shortDeadlineText(_ due: DueValue, zone: TimeZone = .current) -> String {
        switch due {
        case .date(let date):
            if let day = try? PlanningDay(date, timeZone: zone) {
                return day.interval.start.formatted(Date.FormatStyle(timeZone: zone).month(.abbreviated).day())
            }
            return date.rawValue
        case .instant(let at):
            return at.date.formatted(Date.FormatStyle(timeZone: zone).month(.abbreviated).day())
        }
    }

    static func isDueOverdue(_ due: DueValue?, now: Date = Date(), zone: TimeZone = .current) -> Bool {
        guard let due, let cutoff = try? SchedulingConstraintSolverV2.deadline(due, in: zone) else { return false }
        return cutoff <= now
    }

    static func deadlineText(_ due: DueValue) -> String {
        switch due {
        case .date(let date): return "Due \(date.rawValue)"
        case .instant(let at): return "Due \(at.date.formatted(date: .abbreviated, time: .shortened))"
        }
    }

    static func sessionText(_ timing: SessionTiming, displayZone: TimeZone? = nil) -> String {
        switch timing {
        case let .resolved(a, b, zone):
            guard let timeZone = displayZone ?? TimeZone(identifier: zone) else { return "\(a.rawValue) – \(b.rawValue) · \(zone)" }
            var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
            style.timeZone = timeZone
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            var endStyle = Date.FormatStyle(date: .omitted, time: .shortened)
            endStyle.timeZone = timeZone
            let start = a.date, end = b.date
            let finish = end.formatted(calendar.isDate(start, inSameDayAs: end) ? endStyle : style)
            let label = timeZone.identifier == zone ? zone : "\(timeZone.identifier) · Saved in \(zone)"
            return "\(start.formatted(style)) – \(finish) · \(label)"
        case let .legacyLocalUnresolved(date, start, end, zone):
            func clock(_ minute: Int64) -> String { String(format: "%02d:%02d", Int(minute / 60), Int(minute % 60)) }
            return "\(date.rawValue) · \(clock(start))–\(clock(end)) · \(zone ?? "Unknown time zone"). No instant inferred."
        }
    }
}

extension TaskEditorValues {
    /// Read existing instants without rewriting their offset or precision on display.
    func deadlineDate(in zone: TimeZone) -> Date? {
        switch deadlineKind {
        case "date":
            guard let day = try? PlanningDay(DateOnly(deadline), timeZone: zone) else { return nil }
            return day.instant(at: 12 * 60) ?? day.interval.start
        case "instant": return try? Instant(deadline).date
        default: return nil
        }
    }

    mutating func setDeadline(_ date: Date, kind: String, in zone: TimeZone) {
        deadlineKind = kind
        switch kind {
        case "date": deadline = (try? PlanningDay(containing: date, timeZone: zone).date.rawValue) ?? ""
        case "instant":
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let minute = calendar.dateInterval(of: .minute, for: date)?.start ?? date
            deadline = Instant(date: minute).rawValue
        default: deadline = ""
        }
    }
}
