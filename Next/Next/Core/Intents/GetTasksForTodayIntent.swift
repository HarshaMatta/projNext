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

    private let repositoryProvider: any RepositoryProviding

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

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
        guard let repo = try? await repositoryProvider.repository(),
              let snapshot = try? await repo.snapshot()
        else {
            throw TaskIntentError.repositoryUnavailable
        }

        let effectiveDate: String
        if let trimmed = targetDate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            effectiveDate = trimmed
        } else {
            effectiveDate = Self.dateFormatter.string(from: Date())
        }

        var projectTitles: [DomainID: String] = [:]
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                projectTitles[entity.id] = content.title
            }
        }

        var sessionsByTask: [DomainID: [SessionProjection]] = [:]
        for session in snapshot.scheduleProjection.sessions {
            sessionsByTask[session.taskId, default: []].append(session)
        }

        let matchingEntities: [TaskEntity] = snapshot.taskProjections.compactMap { projection in
            var taskDate: String?
            if let due = projection.content.due {
                switch due {
                case let .date(d):
                    taskDate = d.rawValue
                case let .instant(inst):
                    taskDate = Self.dateFormatter.string(from: inst.date)
                }
            }

            if let sessions = sessionsByTask[projection.id], let firstSession = sessions.first {
                switch firstSession.timing {
                case let .legacyLocalUnresolved(localDate, _, _, _):
                    taskDate = localDate.rawValue
                case let .resolved(startAt, _, _):
                    taskDate = Self.dateFormatter.string(from: startAt.date)
                }
            }

            let isScheduledToday = taskDate == effectiveDate
            let isUnscheduledOpen = taskDate == nil && projection.content.status == .open

            if isScheduledToday || isUnscheduledOpen {
                let project = projection.content.projectId.flatMap { projectTitles[$0] } ?? "General"
                return TaskEntity(from: projection, projectTitle: project)
            }
            return nil
        }

        return .result(value: matchingEntities)
    }
}
