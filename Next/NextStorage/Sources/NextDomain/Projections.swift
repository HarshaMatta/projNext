import Foundation

/// UI-independent view of the visible task. Identity never depends on a title, position or deadline.
public struct TaskProjection: Equatable, Sendable, Identifiable {
    public let id: DomainID
    public let content: TaskContent
    public let confirmedRevision: Int64?
    public let localVersion: Int64
    public let pendingState: OutboxState?
    public let importProvenance: LocalImportProvenance?
}

/// Deadlines are task facts, not work intervals. Date-only values keep their calendar semantics.
public struct DeadlineProjection: Equatable, Sendable, Identifiable {
    public var id: DomainID { taskId }
    public let taskId: DomainID
    public let due: DueValue
    public let pendingState: OutboxState?
    public let importProvenance: LocalImportProvenance?
}

/// SessionTiming preserves resolved instants and explicitly unresolved legacy wall-clock values.
public struct SessionProjection: Equatable, Sendable, Identifiable {
    public let id: DomainID
    public let taskId: DomainID
    public let timing: SessionTiming
    public let pendingState: OutboxState?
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
        entities.compactMap { entity in
            guard !entity.isDeleted, case let .task(content) = entity.visibleContent else { return nil }
            return TaskProjection(id: entity.id, content: content, confirmedRevision: entity.confirmedRevision,
                                  localVersion: entity.localVersion, pendingState: pendingState(for: entity.id), importProvenance: entity.importProvenance)
        }.sorted { lhs, rhs in
            lhs.content.sortKey == rhs.content.sortKey ? lhs.id < rhs.id : lhs.content.sortKey < rhs.content.sortKey
        }
    }

    public var scheduleProjection: ScheduleProjection {
        let tasks = taskProjections
        let visibleTaskIds = Set(tasks.map(\.id))
        let deadlines = tasks.compactMap { task -> DeadlineProjection? in
            guard let due = task.content.due else { return nil }
            return DeadlineProjection(taskId: task.id, due: due, pendingState: task.pendingState, importProvenance: task.importProvenance)
        }
        let sessions = entities.compactMap { entity -> SessionProjection? in
            guard !entity.isDeleted, case let .session(content) = entity.visibleContent,
                  visibleTaskIds.contains(content.taskId) else { return nil }
            return SessionProjection(id: entity.id, taskId: content.taskId, timing: content.timing,
                                     pendingState: pendingState(for: entity.id), importProvenance: entity.importProvenance)
        }.sorted { $0.id < $1.id }
        return ScheduleProjection(deadlines: deadlines, sessions: sessions)
    }
}
