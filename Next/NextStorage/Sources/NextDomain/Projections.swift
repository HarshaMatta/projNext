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

extension RepositorySnapshot {
    public var taskProjections: [TaskProjection] {
        visibleEntities.compactMap { entity in
            guard !entity.isDeleted, case let .task(content) = entity.visibleContent else { return nil }
            if outbox.contains(where: { $0.request.entityId == entity.id && $0.request.action == .deleteTask }) { return nil }
            return TaskProjection(id: entity.id, content: content, confirmedRevision: entity.confirmedRevision,
                                  localVersion: entity.localVersion, pendingState: pendingState(for: entity.id), localActionStatus: localActionStatus(for: entity.id), importProvenance: entity.importProvenance)
        }.sorted { lhs, rhs in
            let leftCapture = outbox.firstIndex { $0.request.action == .createTask && $0.request.entityId == lhs.id }
            let rightCapture = outbox.firstIndex { $0.request.action == .createTask && $0.request.entityId == rhs.id }
            if let leftCapture, let rightCapture { return leftCapture < rightCapture }
            if leftCapture != nil { return true }
            if rightCapture != nil { return false }
            return lhs.content.sortKey == rhs.content.sortKey ? lhs.id < rhs.id : lhs.content.sortKey < rhs.content.sortKey
        }
    }

    public var scheduleProjection: ScheduleProjection {
        scheduleProjection(for: taskProjections)
    }

    public func scheduleProjection(for tasks: [TaskProjection]) -> ScheduleProjection {
        let visibleTaskIds = Set(tasks.map(\.id))
        let deadlines = tasks.compactMap { task -> DeadlineProjection? in
            guard let due = task.content.due else { return nil }
            return DeadlineProjection(taskId: task.id, due: due, pendingState: task.pendingState, localActionStatus: task.localActionStatus, importProvenance: task.importProvenance)
        }
        let sessions = visibleEntities.compactMap { entity -> SessionProjection? in
            guard !entity.isDeleted, case let .session(content) = entity.visibleContent,
                  visibleTaskIds.contains(content.taskId) else { return nil }
            if outbox.contains(where: { $0.request.entityId == entity.id && $0.request.action == .deleteSession }) { return nil }
            return SessionProjection(id: entity.id, taskId: content.taskId, timing: content.timing,
                                     pendingState: pendingState(for: entity.id), localActionStatus: localActionStatus(for: entity.id), importProvenance: entity.importProvenance)
        }.sorted { $0.id < $1.id }
        return ScheduleProjection(deadlines: deadlines, sessions: sessions)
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
