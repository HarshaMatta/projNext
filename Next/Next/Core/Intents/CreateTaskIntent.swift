import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct CreateTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Create Task"
    static var description = IntentDescription("Creates a new task in Next.")

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Project")
    var projectTitle: String?

    @Parameter(title: "Scheduled Date")
    var scheduledDate: String?

    @Parameter(title: "Scheduled Time")
    var scheduledTimeWindow: String?

    @Parameter(title: "Time Zone", description: "IANA time zone for a scheduled date and time range, for example America/New_York.")
    var scheduledTimeZone: String?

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

    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> & ProvidesDialog {
        let trimmedTitle = try TaskInputValidator.validateTitle(title)
        let validatedDate = try TaskInputValidator.validateDate(scheduledDate)
        let validatedTime = try TaskInputValidator.validateTimeWindow(scheduledTimeWindow)
        let validatedProjectName = try TaskInputValidator.validateProjectName(projectTitle)

        let session = try await IntentRepositorySession.open(repositoryProvider)
        let repo = session.repository, snapshot = session.snapshot

        var resolvedProjectId: DomainID?
        var resolvedProjectName = "General"

        if validatedProjectName != "General",
           validatedProjectName.caseInsensitiveCompare("Inbox") != .orderedSame {
            let matches = snapshot.visibleEntities.filter { entity in
                guard !entity.isDeleted, case let .project(project) = entity.visibleContent else { return false }
                return project.title.caseInsensitiveCompare(validatedProjectName) == .orderedSame
            }
            guard matches.count <= 1 else { throw TaskIntentError.validationFailed("More than one project has this name. Rename one in Next before capturing there.") }
            for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
                if case let .project(content) = entity.visibleContent,
                   content.title.caseInsensitiveCompare(validatedProjectName) == .orderedSame {
                    resolvedProjectId = entity.id
                    resolvedProjectName = content.title
                    break
                }
            }
            guard resolvedProjectId != nil else {
                throw TaskIntentError.validationFailed("Choose an existing project in Next before capturing a task there.")
            }
            if session.isAccountBound && !snapshot.syncCoverage.contains(.project) {
                throw TaskIntentError.validationFailed("Open Next to synchronize projects before using this input.")
            }
        }

        let timing = try Self.resolvedTiming(date: validatedDate, window: validatedTime, zone: scheduledTimeZone)
        if session.isAccountBound, timing != nil, !snapshot.syncCoverage.contains(.workSession) {
            throw TaskIntentError.validationFailed("Open Next to synchronize work sessions before using scheduled inputs.")
        }
        var dueJSON: JSONValue?
        if timing == nil, let validatedDate, !validatedDate.isEmpty {
            dueJSON = .object(["kind": .string("date"), "date": .string(validatedDate)])
        }

        let newTaskId = try DomainID("local:task:\(UUID().uuidString)")
        let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
        let entryId = try DomainID("local:outbox:\(UUID().uuidString)")
        let nowInstant = try Instant(ISO8601DateFormatter().string(from: Date()))

        let taskData: JSONObject = [
            "title": .string(trimmedTitle),
            "descriptionMarkdown": .string(""),
            "projectId": resolvedProjectId.map { .string($0.rawValue) } ?? .null,
            "due": dueJSON ?? .null
        ]

        let request = try MutationRequest(
            mutationId: mutationId,
            workspaceId: snapshot.binding.workspaceId,
            entityId: newTaskId,
            action: "create_task",
            expectedRevision: 0,
            data: taskData
        )

        if let timing {
            guard let capture = repo as? any TaskSessionCaptureRepository else {
                throw TaskIntentError.validationFailed("This workspace cannot save a task and work session together.")
            }
            let sessionRequest = try MutationRequest(mutationId: DomainID("local:mutation:\(UUID().uuidString)"),
                workspaceId: snapshot.binding.workspaceId, entityId: DomainID("local:session:\(UUID().uuidString)"),
                action: "create_session", expectedRevision: 0,
                data: ["taskId": .string(newTaskId.rawValue), "timing": .object(timing)])
            try session.validate()
            try await capture.captureTask(request, taskEntryId: entryId, session: sessionRequest,
                sessionEntryId: DomainID("local:outbox:\(UUID().uuidString)"), createdAt: nowInstant)
            try session.validate()
        } else {
            try await session.stage(request, entryId: entryId, createdAt: nowInstant)
        }

        let effectiveStatusString = (validatedDate != nil && !validatedDate!.isEmpty) ? "scheduled" : "active"
        let entity = TaskEntity(
            id: newTaskId.rawValue,
            title: trimmedTitle,
            project: resolvedProjectName,
            status: effectiveStatusString,
            isCompleted: false,
            scheduledDate: validatedDate,
            scheduledTimeWindow: validatedTime,
            synchronizationStatus: "pending"
        )

        try session.validate()
        await AppWidgetSnapshotCoordinator.refreshWidgets(from: repo, expectedScope: session.widgetScope)
        try session.validate()
        return .result(value: entity, dialog: "Saved locally; synchronization pending. Open Next to sync.")
    }
    static func resolvedTiming(date: String?, window: String?, zone: String?) throws -> JSONObject? {
        guard let window else { return nil }
        guard let date, window.split(separator: "-").count == 2,
              let timeZone = TimeZone(identifier: zone ?? TimeZone.current.identifier) else {
            throw TaskIntentError.validationFailed("A work session requires a date, a start–end time range and an IANA time zone.")
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let dateParts = date.split(separator: "-").compactMap { Int($0) }
        guard dateParts.count == 3,
              let day = calendar.date(from: DateComponents(year: dateParts[0], month: dateParts[1], day: dateParts[2])) else {
            throw TaskIntentError.invalidDate(date)
        }
        func instant(_ time: Substring) throws -> Date {
            let parts = time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { throw TaskIntentError.invalidTime(window) }
            if parts == [24, 0] { return calendar.date(byAdding: .day, value: 1, to: day)! }
            guard let value = calendar.nextDate(after: day.addingTimeInterval(-1), matching: DateComponents(hour: parts[0], minute: parts[1]),
                matchingPolicy: .strict, repeatedTimePolicy: .first), calendar.isDate(value, inSameDayAs: day) else {
                throw TaskIntentError.validationFailed("The selected local time does not exist in this time zone.")
            }
            return value
        }
        let range = window.split(separator: "-")
        let start = try instant(range[0]), end = try instant(range[1])
        guard end > start else { throw TaskIntentError.invalidTime(window) }
        let formatter = ISO8601DateFormatter()
        return ["kind": .string("resolved"), "startAt": .string(formatter.string(from: start)),
                "endAt": .string(formatter.string(from: end)), "timeZoneId": .string(timeZone.identifier)]
    }

}
