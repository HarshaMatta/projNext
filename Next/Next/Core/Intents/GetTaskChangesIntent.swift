import AppIntents
import Foundation
import NextCore
import NextDomain
import NextStorage

struct GetTaskChangesIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Get Task Changes"
    static var description = IntentDescription("Reads incremental task changes modified since a given date or cursor.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Since Date")
    var sinceDate: Date?

    @Parameter(title: "Cursor")
    var cursor: String?

    @Parameter(title: "Project Filter")
    var projectFilter: String?

    @Parameter(title: "Include Completed", default: true)
    var includeCompleted: Bool

    @Parameter(title: "Limit", default: 50)
    var limit: Int?

    private let repositoryProvider: any RepositoryProviding

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let fallbackISOFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init() {
        self.repositoryProvider = AppGroupRepositoryProvider.shared
        self.includeCompleted = true
        self.limit = 50
    }

    init(repositoryProvider: any RepositoryProviding) {
        self.repositoryProvider = repositoryProvider
        self.includeCompleted = true
        self.limit = 50
    }

    init(
        repository: any TaskRepository,
        sinceDate: Date? = nil,
        cursor: String? = nil,
        projectFilter: String? = nil,
        includeCompleted: Bool = true,
        limit: Int? = 50
    ) {
        self.repositoryProvider = StaticRepositoryProvider(repository: repository)
        self.sinceDate = sinceDate
        self.cursor = cursor
        self.projectFilter = projectFilter
        self.includeCompleted = includeCompleted
        self.limit = limit
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[TaskEntity]> {
        guard let repo = try? await repositoryProvider.repository(),
              let snapshot = try? await repo.snapshot()
        else {
            throw TaskIntentError.repositoryUnavailable
        }

        var thresholdDate: Date? = sinceDate
        if thresholdDate == nil, let cursor = cursor?.trimmingCharacters(in: .whitespacesAndNewlines), !cursor.isEmpty {
            thresholdDate = Self.isoFormatter.date(from: cursor) ?? Self.fallbackISOFormatter.date(from: cursor)
            if thresholdDate == nil {
                throw TaskIntentError.validationFailed("Invalid cursor. Expected ISO-8601 timestamp.")
            }
        }

        let maxLimit = min(max(limit ?? 50, 1), 200)

        var projectTitles: [DomainID: String] = [:]
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                projectTitles[entity.id] = content.title
            }
        }

        var results: [TaskEntity] = []
        for projection in snapshot.taskProjections {
            if !includeCompleted && projection.content.status == .completed {
                continue
            }
            let projectName = projection.content.projectId.flatMap { projectTitles[$0] } ?? "General"
            if let pFilter = projectFilter?.trimmingCharacters(in: .whitespacesAndNewlines), !pFilter.isEmpty {
                guard projectName.caseInsensitiveCompare(pFilter) == .orderedSame else {
                    continue
                }
            }

            if let threshold = thresholdDate {
                let entity = snapshot.entities.first(where: { $0.id == projection.id })
                let modDate = entity?.confirmed?.metadata.updatedAt.date ?? Date()
                guard modDate >= threshold else {
                    continue
                }
            }

            results.append(TaskEntity(from: projection, projectTitle: projectName))
            if results.count >= maxLimit {
                break
            }
        }

        return .result(value: results)
    }
}
