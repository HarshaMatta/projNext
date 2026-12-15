import Foundation

/// UI-independent view of the visible task. Identity never depends on a title, position or deadline.
public struct TaskProjection: Equatable, Sendable, Identifiable {
    public let id: DomainID
    public let content: TaskContent
    public let confirmedRevision: Int64?
    public let localVersion: Int64
    public let pendingState: OutboxState?
    public let localActionStatus: TaskUIActionStatus?
    public let importProvenance: LocalImportProvenance?
}

/// Deadlines are task facts, not work intervals. Date-only values keep their calendar semantics.
public struct DeadlineProjection: Equatable, Sendable, Identifiable {
    public var id: DomainID { taskId }
    public let taskId: DomainID
    public let due: DueValue
    public let pendingState: OutboxState?
    public let localActionStatus: TaskUIActionStatus?
    public let importProvenance: LocalImportProvenance?
}

/// SessionTiming preserves resolved instants and explicitly unresolved legacy wall-clock values.
public struct SessionProjection: Equatable, Sendable, Identifiable {
    public let id: DomainID
    public let taskId: DomainID
    public let timing: SessionTiming
    public let pendingState: OutboxState?
    public let localActionStatus: TaskUIActionStatus?
    public let importProvenance: LocalImportProvenance?
}

public struct ScheduleProjection: Equatable, Sendable {
    /// In task sortKey/ID order; callers select calendar/range policy without inventing a time zone.
    public let deadlines: [DeadlineProjection]
    /// Stable session ID order; unresolved local times cannot be globally ordered as instants.
    public let sessions: [SessionProjection]
}

private struct ProjectionIndex {
    let visible: [CachedEntity]
    var pending: [DomainID: OutboxState] = [:]
    var creationOrder: [DomainID: Int] = [:]
    var queuedDeletion: Set<DomainID> = []
    var localAction: [DomainID: TaskUIActionStatus] = [:]

    init(_ snapshot: RepositorySnapshot) {
        visible = snapshot.visibleEntities
        let sessionParents = Dictionary(uniqueKeysWithValues: snapshot.entities.compactMap { entity -> (DomainID, DomainID)? in
            guard let content = entity.draft ?? entity.confirmed?.content, case let .session(session) = content else { return nil }
            return (entity.id, session.taskId)
        })
        // Preserve the earliest outbox item per entity. Session writes also
        // reserve their parent ticket, including updates and deletions.
        for (order, item) in snapshot.outbox.enumerated() {
            let id = item.request.entityId
            if pending[id] == nil { pending[id] = item.state }
            let parent: DomainID?
            switch item.request.action {
            case .createTask:
                if creationOrder[id] == nil { creationOrder[id] = order }
                parent = nil
            case .deleteTask:
                queuedDeletion.insert(id)
                parent = nil
            case .createSession:
                if case let .string(task)? = item.request.data?["taskId"] { parent = DomainID(rawValue: task) }
                else { parent = nil }
            case .deleteSession:
                queuedDeletion.insert(id)
                parent = sessionParents[id]
            case .updateSession:
                parent = sessionParents[id]
            default:
                parent = nil
            }
            if let parent, pending[parent] == nil { pending[parent] = item.state }
        }
        for record in snapshot.actionGroups where record.holdsGuards {
            for guardValue in record.group.preview.guards where localAction[guardValue.entityId] == nil {
                localAction[guardValue.entityId] = record.status
            }
        }
    }

    var tasks: [TaskProjection] {
        visible.compactMap { entity in
            guard !entity.isDeleted, !queuedDeletion.contains(entity.id), case let .task(content) = entity.visibleContent else { return nil }
            return TaskProjection(id: entity.id, content: content, confirmedRevision: entity.confirmedRevision,
                                  localVersion: entity.localVersion, pendingState: pending[entity.id],
                                  localActionStatus: localAction[entity.id], importProvenance: entity.importProvenance)
        }.sorted { lhs, rhs in
            let left = creationOrder[lhs.id], right = creationOrder[rhs.id]
            if let left, let right { return left < right }
            if left != nil { return true }
            if right != nil { return false }
            return lhs.content.sortKey == rhs.content.sortKey ? lhs.id < rhs.id : lhs.content.sortKey < rhs.content.sortKey
        }
    }

    func schedule(for tasks: [TaskProjection]) -> ScheduleProjection {
        let visibleTaskIds = Set(tasks.map(\.id))
        let deadlines = tasks.compactMap { task -> DeadlineProjection? in
            guard let due = task.content.due else { return nil }
            return DeadlineProjection(taskId: task.id, due: due, pendingState: task.pendingState,
                                      localActionStatus: task.localActionStatus, importProvenance: task.importProvenance)
        }
        let sessions = visible.compactMap { entity -> SessionProjection? in
            guard !entity.isDeleted, !queuedDeletion.contains(entity.id), case let .session(content) = entity.visibleContent,
                  visibleTaskIds.contains(content.taskId) else { return nil }
            return SessionProjection(id: entity.id, taskId: content.taskId, timing: content.timing,
                                     pendingState: pending[entity.id], localActionStatus: localAction[entity.id],
                                     importProvenance: entity.importProvenance)
        }.sorted { $0.id < $1.id }
        return ScheduleProjection(deadlines: deadlines, sessions: sessions)
    }
}

public extension RepositorySnapshot {
    var taskProjections: [TaskProjection] { ProjectionIndex(self).tasks }
    var scheduleProjection: ScheduleProjection { taskAndScheduleProjections().schedule }

    func taskAndScheduleProjections() -> (tasks: [TaskProjection], schedule: ScheduleProjection) {
        let index = ProjectionIndex(self)
        let tasks = index.tasks
        return (tasks, index.schedule(for: tasks))
    }

    func scheduleProjection(for tasks: [TaskProjection]) -> ScheduleProjection {
        ProjectionIndex(self).schedule(for: tasks)
    }
}

public struct ProjectProjection: Equatable, Sendable, Identifiable {
    public let id: DomainID
    public let content: ProjectContent
    public let confirmedRevision: Int64?
    public let localVersion: Int64
    public let pendingState: OutboxState?
    public let localActionStatus: TaskUIActionStatus?
    public let importProvenance: LocalImportProvenance?
}

public extension RepositorySnapshot {
    /// Raw entities remain the fresh base for diagnostics and stale-write guards.
    /// Copies here carry only a transient read overlay; the repository never persists it as a draft.
    var visibleEntities: [CachedEntity] {
        var visible = Dictionary(uniqueKeysWithValues: entities.map { ($0.id, $0) })
        for journal in actionGroups where journal.status == .pendingLocal {
            for effect in journal.group.preview.effects {
                if effect.pendingLocalDeletion { visible.removeValue(forKey: effect.entityId); continue }
                if let patch = effect.patch, var entity = visible[effect.entityId], case let .task(task) = entity.visibleContent {
                    // Commit/load validate patches before publishing a snapshot.
                    entity.draft = .task(try! TaskContent(json: task.json.merging(patch.fields) { _, new in new }))
                    visible[effect.entityId] = entity
                }
            }
        }
        return visible.values.filter { !$0.isDeleted }.sorted { $0.id < $1.id }
    }
    func pendingLocalDeletion(for id: DomainID) -> Bool {
        actionGroups.contains { $0.status == .pendingLocal && $0.group.preview.effects.contains { $0.entityId == id && $0.pendingLocalDeletion } }
    }
    func localActionStatus(for id: DomainID) -> TaskUIActionStatus? {
        actionGroups.first { $0.holdsGuards && $0.group.preview.guards.contains { $0.entityId == id } }?.status
    }
    var projectProjections: [ProjectProjection] {
        visibleEntities.compactMap { entity in
            guard case let .project(content) = entity.visibleContent else { return nil }
            return ProjectProjection(id: entity.id, content: content, confirmedRevision: entity.confirmedRevision, localVersion: entity.localVersion,
                pendingState: pendingState(for: entity.id), localActionStatus: localActionStatus(for: entity.id), importProvenance: entity.importProvenance)
        }.sorted { $0.content.title == $1.content.title ? $0.id < $1.id : $0.content.title < $1.content.title }
    }
}
