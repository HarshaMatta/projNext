import AppIntents
import Foundation
import NextCore
import NextDomain
import NextStorage

struct GetTasksForTodayIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Get Today's Tasks"
    static var description = IntentDescription("Returns today's scheduled tasks and active tasks from Next.")

    @Parameter(title: "Date")
    var targetDate: String?

    @Parameter(title: "Include unscheduled tasks", default: true)
    var includeUnscheduled: Bool

    private let repositoryProvider: any RepositoryProviding

    init() {
        self.repositoryProvider = AppGroupRepositoryProvider.shared
    }

    init(repositoryProvider: any RepositoryProviding) {
        self.repositoryProvider = repositoryProvider
    }

    init(repository: any TaskRepository) {
        self.repositoryProvider = StaticRepositoryProvider(repository: repository)
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[TaskEntity]> {
        let session = try await IntentRepositorySession.open(repositoryProvider)
        let snapshot = session.snapshot

        let day: PlanningDay
        if let input = targetDate?.trimmingCharacters(in: .whitespacesAndNewlines), !input.isEmpty {
            guard let date = try? DateOnly(input) else { throw TaskIntentError.invalidDate(input) }
            day = try PlanningDay(date, timeZone: .current)
        } else {
            day = try PlanningDay(containing: Date(), timeZone: .current)
        }

        var projectTitles: [DomainID: String] = [:]
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                projectTitles[entity.id] = content.title
            }
        }

        let sessions = Dictionary(grouping: snapshot.scheduleProjection.sessions, by: \.taskId)
        let matchingEntities: [TaskEntity] = snapshot.taskProjections.compactMap { task in
            let blocks = sessions[task.id] ?? []
            guard day.includes(task, sessions: blocks, includeUnscheduled: includeUnscheduled) else { return nil }
            let project = task.content.projectId.flatMap { projectTitles[$0] } ?? "General"
            var entity = TaskEntity(from: task, projectTitle: project)
            switch task.content.due {
            case .date(let date): entity.deadline = date.rawValue
            case .instant(let instant): entity.deadline = instant.rawValue
            case nil: break
            }
            if blocks.contains(where: { day.overlaps($0.timing) }) { entity.scheduledDate = day.date.rawValue }
            return entity
        }

        try session.validate()
        return .result(value: matchingEntities)
    }
}
