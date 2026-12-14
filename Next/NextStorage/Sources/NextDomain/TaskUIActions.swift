import Foundation

/// A local journal identity. It is never a server effect-plan or mutation identity.
public struct LocalTaskOperationID: Hashable, Codable, Sendable, Comparable {
    public let value: DomainID
    public init(_ value: DomainID) { self.value = value }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

/// Dirty fields only. Missing fields stay unchanged; explicit null clears nullable fields.
public struct TaskPatch: Equatable, Codable, Sendable {
    public let fields: JSONObject
    public init(_ fields: JSONObject) throws { try self.init(fields, structural: false) }
    package init(_ fields: JSONObject, structural: Bool) throws {
        let routine: Set<String> = ["title", "descriptionMarkdown", "due", "priority", "estimateSeconds", "tags", "links"]
        guard !fields.isEmpty, Set(fields.keys).isSubset(of: structural ? routine.union(["projectId", "parentId", "sortKey"]) : routine) else {
            throw RepositoryError.invalidValue("task patch fields")
        }
        self.fields = fields
    }
}

public struct TaskUIWriteGuard: Equatable, Codable, Sendable {
    public let entityId: DomainID
    public let confirmedRevision: Int64
    public let localVersion: Int64
    public init(entityId: DomainID, confirmedRevision: Int64, localVersion: Int64) {
        self.entityId = entityId; self.confirmedRevision = confirmedRevision; self.localVersion = localVersion
    }
}

public struct TaskUIOrderingScope: Hashable, Codable, Sendable {
    public let projectId: DomainID?, parentId: DomainID?
    public init(projectId: DomainID?, parentId: DomainID?) { self.projectId = projectId; self.parentId = parentId }
}
public enum TaskUIMembershipScope: Hashable, Codable, Sendable {
    case siblings(TaskUIOrderingScope), projectTasks(DomainID), taskChildren(DomainID), taskSessions(DomainID)
    public var storageKey: String { String(data: try! ImportEncoding.canonical(self), encoding: .utf8)! }
}
public struct TaskUIMembership: Equatable, Codable, Sendable {
    public let scope: TaskUIMembershipScope
    /// Sorted IDs, independent of dictionary/set iteration order and old rank ties.
    public let memberIds: [DomainID]
}
public enum ProjectLocalDeletionDisposition: String, Codable, Sendable { case moveToInbox = "move_to_inbox", trashTasks = "trash_tasks" }
public enum TaskUIAction: Equatable, Codable, Sendable {
    case moveSubtree(taskId: DomainID, projectId: DomainID?, parentId: DomainID?, orderedSiblingIds: [DomainID], patch: TaskPatch? = nil)
    case reorderSiblings(scope: TaskUIOrderingScope, orderedIds: [DomainID])
    case deleteTask(taskId: DomainID, includeSubtasks: Bool = false)
    case deleteProject(projectId: DomainID, disposition: ProjectLocalDeletionDisposition)
}

/// A retained session has nil patch and false deletion, making session impacts explicit.
public struct TaskUIActionEffect: Equatable, Codable, Sendable {
    public let entityId: DomainID
    public let kind: EntityKind
    public let patch: TaskPatch?
    public let pendingLocalDeletion: Bool
}
public struct TaskUIActionPreview: Equatable, Codable, Sendable {
    public let binding: WorkspaceBinding
    public let action: TaskUIAction
    public let guards: [TaskUIWriteGuard]
    public let memberships: [TaskUIMembership]
    public let effects: [TaskUIActionEffect]
    public let affectedIds: [DomainID]
    public var localConfirmationHash: String { ImportEncoding.sha256(try! ImportEncoding.canonical(self)) }
    public var taskCount: Int { effects.filter { $0.kind == .task }.count }
    public var sessionCount: Int { effects.filter { $0.kind == .workSession }.count }
    public var projectCount: Int { effects.filter { $0.kind == .project }.count }
}
public struct LocalTaskActionGroup: Equatable, Codable, Sendable {
    public let operationId: LocalTaskOperationID
    public let preview: TaskUIActionPreview
    /// Serialized exactly once at commit; retained across status transitions and reopen.
    public let payloadBytes: Data
    public let localConfirmationHash: String
    package init(operationId: LocalTaskOperationID, preview: TaskUIActionPreview, payloadBytes: Data, localConfirmationHash: String) {
        self.operationId = operationId; self.preview = preview; self.payloadBytes = payloadBytes; self.localConfirmationHash = localConfirmationHash
    }
}
public enum TaskUIActionStatus: String, Codable, Sendable {
    case pendingLocal = "pending_local", conflict, cancelled, submitted
}
public struct TaskUIActionJournal: Equatable, Codable, Sendable {
    public let group: LocalTaskActionGroup
    public package(set) var status: TaskUIActionStatus
    package init(group: LocalTaskActionGroup, status: TaskUIActionStatus) { self.group = group; self.status = status }
    public var holdsGuards: Bool { status != .cancelled }
}
public protocol TaskUIActionRepository: TaskRepository {
    @discardableResult func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, guarding guardValue: TaskUIWriteGuard) async throws -> OutboxItem
    func preview(_ action: TaskUIAction) async throws -> TaskUIActionPreview
    @discardableResult func commit(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID) async throws -> TaskUIActionJournal
    func inspect(_ operationId: LocalTaskOperationID?) async throws -> [TaskUIActionJournal]
    @discardableResult func cancel(_ operationId: LocalTaskOperationID) async throws -> TaskUIActionJournal
}

package extension RepositoryState {
    func membership(_ scope: TaskUIMembershipScope) -> [DomainID] {
        entities.values.filter { entity in
            guard !entity.isDeleted else { return false }
            switch (scope, entity.visibleContent) {
            case let (.siblings(scope), .task(task)): return task.projectId == scope.projectId && task.parentId == scope.parentId
            case let (.projectTasks(id), .task(task)): return task.projectId == id
            case let (.taskChildren(id), .task(task)): return task.parentId == id
            case let (.taskSessions(id), .session(session)): return session.taskId == id
            default: return false
            }
        }.map(\.id).sorted()
    }
    func eligible(_ id: DomainID, kind: EntityKind? = nil, context: Bool = false) throws -> CachedEntity {
        guard let entity = entities[id.rawValue], kind == nil || entity.kind == kind else { throw RepositoryError.missingReference }
        guard !entity.isDeleted else { throw RepositoryError.entityDeleted }
        guard entity.confirmedRevision != nil, entity.draft == nil, entity.importProvenance == nil,
              !outbox.values.contains(where: { $0.affectedIds.contains(id.rawValue) }),
              !uiActions.values.contains(where: { row in row.holdsGuards && (context
                ? row.group.preview.affectedIds.contains(id)
                : row.group.preview.guards.contains { $0.entityId == id }) }) else {
            throw RepositoryError.pendingMutationRequiresReconciliation
        }
        return entity
    }
    func previewAction(_ action: TaskUIAction) throws -> TaskUIActionPreview {
        var patches: [DomainID: JSONObject] = [:], deleted: Set<DomainID> = [], retainedSessions: Set<DomainID> = []
        var scopes: Set<TaskUIMembershipScope> = [], contexts: Set<DomainID> = []
        func task(_ id: DomainID) throws -> TaskContent {
            guard case let .task(value) = try eligible(id, kind: .task).visibleContent else { throw RepositoryError.missingReference }
            if let parent = value.parentId {
                guard let entity = entities[parent.rawValue], !entity.isDeleted, case let .task(parentTask) = entity.visibleContent,
                      parentTask.projectId == value.projectId else { throw RepositoryError.invalidValue("parent project") }
            }
            return value
        }
        func reference(_ id: DomainID?, kind: EntityKind) throws {
            if let id { _ = try eligible(id, kind: kind, context: true); contexts.insert(id) }
        }
        func siblingScope(_ value: TaskContent) -> TaskUIOrderingScope { TaskUIOrderingScope(projectId: value.projectId, parentId: value.parentId) }
        func sortedSiblings(_ scope: TaskUIOrderingScope) -> [DomainID] {
            membership(.siblings(scope)).sorted { a, b in
                guard case let .task(x) = entities[a.rawValue]!.visibleContent, case let .task(y) = entities[b.rawValue]!.visibleContent else { return a < b }
                return x.sortKey == y.sortKey ? a < b : x.sortKey < y.sortKey
            }
        }
        func patch(_ id: DomainID, _ fields: JSONObject) { patches[id, default: [:]].merge(fields) { _, new in new } }
        func rank(_ ids: [DomainID], scope: TaskUIOrderingScope, expected: [DomainID]) throws {
            guard ids.count == Set(ids).count, Set(ids) == Set(expected) else { throw RepositoryError.invalidValue("complete sibling order") }
            scopes.insert(.siblings(scope))
            try reference(scope.projectId, kind: .project); try reference(scope.parentId, kind: .task)
            if let parent = scope.parentId {
                guard case let .task(parentTask) = entities[parent.rawValue]!.visibleContent, parentTask.projectId == scope.projectId else {
                    throw RepositoryError.invalidValue("parent project")
                }
                scopes.insert(.taskChildren(parent))
                for child in membership(.taskChildren(parent)) {
                    guard case let .task(childTask) = entities[child.rawValue]!.visibleContent, childTask.projectId == scope.projectId else {
                        throw RepositoryError.invalidValue("parent project")
                    }
                }
            }
            for (index, id) in ids.enumerated() { patch(id, ["sortKey": .string(String(format: "ui1:%016llx", Int64(index + 1)))]) }
        }
        func subtree(_ root: DomainID) throws -> [DomainID] {
            var result: [DomainID] = [], seen: Set<DomainID> = []
            func visit(_ id: DomainID) throws {
                guard seen.insert(id).inserted else { throw RepositoryError.invalidValue("parent cycle") }
                let value = try task(id); result.append(id); contexts.insert(id)
                let scope = TaskUIOrderingScope(projectId: value.projectId, parentId: id)
                scopes.insert(.siblings(scope))
                // Project-independent membership also detects later malformed external children.
                scopes.insert(.taskChildren(id))
                let sessionScope = TaskUIMembershipScope.taskSessions(id); scopes.insert(sessionScope)
                for session in membership(sessionScope) {
                    _ = try eligible(session, kind: .workSession); contexts.insert(session)
                }
                let children = membership(.taskChildren(id))
                for child in children {
                    guard try task(child).projectId == value.projectId else { throw RepositoryError.invalidValue("parent project") }
                    try visit(child)
                }
            }
            try visit(root); return result
        }
        func sessions(_ id: DomainID, deleting: Bool) {
            let scope = TaskUIMembershipScope.taskSessions(id); scopes.insert(scope)
            for session in membership(scope) { if deleting { deleted.insert(session) } else { retainedSessions.insert(session) } }
        }
        switch action {
        case let .reorderSiblings(scope, ids):
            // A sibling root moves its whole subtree as one unit. Guard descendants without
            // manufacturing rank/session effects for records whose content does not change.
            for id in ids { _ = try subtree(id) }
            try rank(ids, scope: scope, expected: membership(.siblings(scope)))
        case let .moveSubtree(id, projectId, requestedParent, ids, rootPatch):
            let root = try task(id), source = siblingScope(root), crossProject = root.projectId != projectId
            guard !crossProject || requestedParent == nil else { throw RepositoryError.invalidValue("cross-project root parent") }
            let target = TaskUIOrderingScope(projectId: projectId, parentId: requestedParent)
            try reference(projectId, kind: .project); try reference(requestedParent, kind: .task)
            let moving = try subtree(id)
            if let parent = requestedParent {
                guard !moving.contains(parent), case let .task(value) = entities[parent.rawValue]!.visibleContent, value.projectId == projectId else { throw RepositoryError.invalidValue("parent cycle or project") }
            }
            if let rootPatch { _ = try TaskPatch(rootPatch.fields); patch(id, rootPatch.fields) }
            patch(id, ["parentId": optionalJSON(requestedParent) { .string($0.rawValue) }])
            for member in moving {
                if crossProject { patch(member, ["projectId": optionalJSON(projectId) { .string($0.rawValue) }]) }
                sessions(member, deleting: false)
            }
            scopes.insert(.siblings(source)); try reference(source.projectId, kind: .project); try reference(source.parentId, kind: .task)
            if source != target { try rank(sortedSiblings(source).filter { $0 != id }, scope: source, expected: membership(.siblings(source)).filter { $0 != id }) }
            let expected = membership(.siblings(target)).filter { $0 != id } + [id]
            try rank(ids, scope: target, expected: expected)
        case let .deleteTask(id, includeSubtasks):
            let root = try task(id), source = siblingScope(root), descendants = try subtree(id)
            try reference(root.projectId, kind: .project); try reference(root.parentId, kind: .task)
            let removed = includeSubtasks ? descendants : [id]
            for member in removed { deleted.insert(member); sessions(member, deleting: true) }
            let children = sortedSiblings(TaskUIOrderingScope(projectId: root.projectId, parentId: id))
            if !includeSubtasks {
                for child in children { patch(child, ["parentId": optionalJSON(root.parentId) { .string($0.rawValue) }]) }
            }
            let order = sortedSiblings(source).flatMap { member in member == id ? (includeSubtasks ? [] : children) : [member] }
            try rank(order, scope: source, expected: membership(.siblings(source)).filter { $0 != id } + (includeSubtasks ? [] : children))
        case let .deleteProject(id, disposition):
            _ = try eligible(id, kind: .project); deleted.insert(id); scopes.insert(.projectTasks(id))
            let members = membership(.projectTasks(id))
            var roots: [DomainID] = []
            // Traverse from roots so a malformed cross-project child cannot survive with a hidden parent.
            for member in members where try task(member).parentId == nil { _ = try subtree(member) }
            for member in members {
                let value = try task(member)
                guard value.parentId == nil || members.contains(value.parentId!) else { throw RepositoryError.invalidValue("parent project") }
                scopes.insert(.siblings(siblingScope(value))); scopes.insert(.siblings(TaskUIOrderingScope(projectId: id, parentId: member)))
                if disposition == .trashTasks { deleted.insert(member) }
                else { patch(member, ["projectId": .null]); if value.parentId == nil { roots.append(member) } }
                sessions(member, deleting: disposition == .trashTasks)
            }
            if disposition == .moveToInbox {
                let inbox = TaskUIOrderingScope(projectId: nil, parentId: nil)
                let order = sortedSiblings(inbox) + roots.sorted { a, b in
                    let x = entities[a.rawValue]!.visibleContent, y = entities[b.rawValue]!.visibleContent
                    guard case let .task(x) = x, case let .task(y) = y else { return a < b }
                    return x.sortKey == y.sortKey ? a < b : x.sortKey < y.sortKey
                }
                try rank(order, scope: inbox, expected: membership(.siblings(inbox)) + roots)
            }
        }
        let ids = Set(patches.keys).union(deleted).union(retainedSessions)
        guard !ids.isEmpty, ids.count <= 100 else { throw RepositoryError.invalidValue("local action effect limit") }
        // Pending and conflicted groups reserve membership independently of their visible overlays.
        guard !uiActions.values.contains(where: { $0.holdsGuards && !$0.group.preview.memberships.allSatisfy { !scopes.contains($0.scope) } }) else {
            throw RepositoryError.pendingMutationRequiresReconciliation
        }
        var captures: [TaskUIWriteGuard] = []
        for id in ids.union(contexts).sorted() {
            let entity = try eligible(id, context: !ids.contains(id))
            captures.append(TaskUIWriteGuard(entityId: id, confirmedRevision: entity.confirmedRevision!, localVersion: entity.localVersion))
        }
        let effects = try ids.sorted().map { id -> TaskUIActionEffect in
            let entity = entities[id.rawValue]!
            let fields = patches[id]
            if let fields {
                guard case let .task(current) = entity.visibleContent else { throw RepositoryError.invalidValue("task effect") }
                _ = try TaskContent(json: current.json.merging(fields) { _, new in new })
            }
            return TaskUIActionEffect(entityId: id, kind: entity.kind, patch: try fields.map { try TaskPatch($0, structural: true) }, pendingLocalDeletion: deleted.contains(id))
        }
        return TaskUIActionPreview(binding: binding, action: action, guards: captures,
            memberships: scopes.sorted { $0.storageKey < $1.storageKey }.map { TaskUIMembership(scope: $0, memberIds: membership($0)) }, effects: effects, affectedIds: ids.sorted())
    }
    mutating func commitAction(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID) throws -> TaskUIActionJournal {
        // Replay precedes eligibility: even cancelled/conflicted operations retain their identity and payload.
        if let existing = uiActions[operationId.value.rawValue] {
            guard existing.group.preview == preview else { throw RepositoryError.payloadMismatch }; return existing
        }
        guard preview.binding == binding else { throw RepositoryError.bindingMismatch }
        guard preview.guards.allSatisfy({ capture in
            guard let entity = entities[capture.entityId.rawValue] else { return false }
            return !entity.isDeleted && entity.confirmedRevision == capture.confirmedRevision && entity.localVersion == capture.localVersion
        }), preview.memberships.allSatisfy({ membership($0.scope) == $0.memberIds }) else { throw RepositoryError.revisionConflict }
        guard try previewAction(preview.action) == preview else { throw RepositoryError.revisionConflict }
        let bytes = try ImportEncoding.canonical(preview)
        let group = LocalTaskActionGroup(operationId: operationId, preview: preview, payloadBytes: bytes, localConfirmationHash: ImportEncoding.sha256(bytes))
        let journal = TaskUIActionJournal(group: group, status: .pendingLocal)
        uiActions[operationId.value.rawValue] = journal; return journal
    }
    mutating func cancelAction(_ id: LocalTaskOperationID) throws -> TaskUIActionJournal {
        guard var row = uiActions[id.value.rawValue] else { throw RepositoryError.entryNotFound }
        guard row.status != .submitted else { throw RepositoryError.invalidTransition }
        row.status = .cancelled; uiActions[id.value.rawValue] = row; return row
    }
    mutating func invalidateUIActions() {
        for key in Array(uiActions.keys) where uiActions[key]!.status == .pendingLocal {
            let preview = uiActions[key]!.group.preview
            let stale = preview.guards.contains { capture in
                guard let entity = entities[capture.entityId.rawValue] else { return true }
                return entity.isDeleted || entity.confirmedRevision != capture.confirmedRevision || entity.localVersion != capture.localVersion
            } || preview.memberships.contains { membership($0.scope) != $0.memberIds }
            if stale { uiActions[key]!.status = .conflict }
        }
    }
    func guardStage(_ request: MutationRequest, content: EntityContent, existing: CachedEntity?, affected: Set<String>) throws {
        for key in affected {
            if let entity = entities[key] { _ = try eligible(entity.id) }
        }
        var scopes: Set<TaskUIMembershipScope> = []
        switch content {
        case let .task(task):
            if request.action == .updateTask, let fields = request.data, !Set(fields.keys).isDisjoint(with: ["projectId", "parentId", "sortKey"]) {
                throw RepositoryError.unsupportedOperation("structural edits require a local action group")
            }
            if let project = task.projectId {
                // Only new tickets may depend on a queued project create. Moves,
                // imports, rejected creates and edits retain the normal guards.
                let localCapture = request.action == .createTask && task.parentId == nil &&
                    entities[project.rawValue]?.confirmed == nil &&
                    outbox.values.contains { row in
                        row.item.request.entityId == project && row.item.isAwaitingProjectCreation
                    }
                if !localCapture { _ = try eligible(project, kind: .project, context: true) }
            }
            if let parent = task.parentId {
                let entity = try eligible(parent, kind: .task, context: true)
                guard case let .task(value) = entity.visibleContent, value.projectId == task.projectId else { throw RepositoryError.invalidValue("parent project") }
            }
            if request.action.creates {
                scopes.insert(.siblings(TaskUIOrderingScope(projectId: task.projectId, parentId: task.parentId)))
                if let parent = task.parentId { scopes.insert(.taskChildren(parent)) }
                if let project = task.projectId { scopes.insert(.projectTasks(project)) }
            }
        case let .session(session): scopes.insert(.taskSessions(session.taskId))
        case .project: break
        }
        guard !uiActions.values.contains(where: { row in row.holdsGuards && row.group.preview.memberships.contains { scopes.contains($0.scope) } }) else {
            throw RepositoryError.pendingMutationRequiresReconciliation
        }
    }
    func guardImportMembership(_ records: [ImportEntity]) throws {
        var scopes: Set<TaskUIMembershipScope> = []
        for record in records {
            switch try record.content() {
            case let .task(task):
                scopes.insert(.siblings(TaskUIOrderingScope(projectId: task.projectId, parentId: task.parentId)))
                if let parent = task.parentId { scopes.insert(.taskChildren(parent)) }
                if let project = task.projectId { scopes.insert(.projectTasks(project)) }
            case let .session(session): scopes.insert(.taskSessions(session.taskId))
            case .project: break
            }
        }
        guard !uiActions.values.contains(where: { row in row.holdsGuards && row.group.preview.memberships.contains { scopes.contains($0.scope) } }) else {
            throw RepositoryError.pendingMutationRequiresReconciliation
        }
    }
    mutating func stageGuarded(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, guarding guardValue: TaskUIWriteGuard) throws -> OutboxItem {
        // A persisted local command can replay even after its own staging incremented localVersion.
        if outbox.values.contains(where: { $0.item.request.mutationId == request.mutationId }) {
            return try stage(request, entryId: entryId, createdAt: createdAt)
        }
        try checkWriteGuard(guardValue, request: request)
        return try stage(request, entryId: entryId, createdAt: createdAt)
    }
    func checkWriteGuard(_ guardValue: TaskUIWriteGuard, request: MutationRequest) throws {
        guard guardValue.entityId == request.entityId, guardValue.confirmedRevision == request.expectedRevision,
              let entity = entities[request.entityId.rawValue], entity.confirmedRevision == guardValue.confirmedRevision,
              entity.localVersion == guardValue.localVersion else { throw RepositoryError.revisionConflict }
    }
}

extension InMemoryRepository: TaskUIActionRepository {
    public func preview(_ action: TaskUIAction) throws -> TaskUIActionPreview { try state.previewAction(action) }
    public func commit(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID) throws -> TaskUIActionJournal {
        var candidate = state; let result = try candidate.commitAction(preview, operationId: operationId); state = candidate; return result
    }
    public func inspect(_ operationId: LocalTaskOperationID?) -> [TaskUIActionJournal] {
        state.uiActions.values.filter { operationId == nil || $0.group.operationId == operationId }.sorted { $0.group.operationId < $1.group.operationId }
    }
    public func cancel(_ operationId: LocalTaskOperationID) throws -> TaskUIActionJournal {
        var candidate = state; let result = try candidate.cancelAction(operationId); state = candidate; return result
    }
    public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, guarding guardValue: TaskUIWriteGuard) throws -> OutboxItem {
        var candidate = state
        let item = try candidate.stageGuarded(request, entryId: entryId, createdAt: createdAt, guarding: guardValue); state = candidate; return item
    }
}
