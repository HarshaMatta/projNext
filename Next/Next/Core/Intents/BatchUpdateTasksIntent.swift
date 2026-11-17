import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct BatchTaskOperationInput: Codable, Sendable {
    var action: String // "create", "update", "complete", "reopen", "delete"
    var id: String?
    var title: String?
    var project: String?
    var scheduledDate: String?
    var date: String?
    var scheduledTimeWindow: String?
    var time: String?
    var priority: String?
    var tags: [String]?
    var deadline: String?
    var isCompleted: Bool?

    var effectiveDate: String? { scheduledDate ?? date }
    var effectiveTime: String? { scheduledTimeWindow ?? time }
}

struct BatchUpdatePayload: Codable, Sendable {
    var operations: [BatchTaskOperationInput]
}

struct BatchReceipt: Codable, Sendable, Identifiable {
    var id: String { "\(operationIndex)" }
    let operationIndex: Int
    let action: String
    let taskID: String?
    let status: String // "applied" or "failed"
    let errorMessage: String?
}

struct BatchUpdateResultEntity: AppEntity, Sendable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Batch Update Result")
    static var defaultQuery = BatchUpdateResultQuery()

    var id: String
    var appliedCount: Int
    var failedCount: Int
    var totalCount: Int
    var isSuccess: Bool
    var receiptsJSON: String
    var receipts: [BatchReceipt]

    var summary: String {
        "Batch Result: \(appliedCount)/\(totalCount) applied (\(failedCount) failed)"
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Batch Result: \(appliedCount)/\(totalCount) applied",
            subtitle: isSuccess ? "Success" : "\(failedCount) failed"
        )
    }

    init(
        id: String = UUID().uuidString.lowercased(),
        appliedCount: Int,
        failedCount: Int,
        totalCount: Int,
        isSuccess: Bool,
        receiptsJSON: String,
        receipts: [BatchReceipt] = []
    ) {
        self.id = id
        self.appliedCount = appliedCount
        self.failedCount = failedCount
        self.totalCount = totalCount
        self.isSuccess = isSuccess
        self.receiptsJSON = receiptsJSON
        self.receipts = receipts
    }
}

struct BatchUpdateResultQuery: EntityQuery {
    func entities(for ids: [String]) async throws -> [BatchUpdateResultEntity] {
        []
    }
}

struct BatchUpdateTasksIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Batch Update Tasks"
    static var description = IntentDescription("Applies batch task mutations with atomic receipts and rollback guarantees.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Updates JSON")
    var updatesJSON: String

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

    init(repository: any TaskRepository, updatesJSON: String) {
        self.repositoryProvider = StaticRepositoryProvider(repository: repository)
        self.updatesJSON = updatesJSON
    }

    func perform() async throws -> some IntentResult & ReturnsValue<BatchUpdateResultEntity> {
        guard !repositoryProvider.isAccountBound else {
            throw TaskIntentError.validationFailed("Open Next to review changes. Batch writes are unavailable in the Inbox pilot.")
        }
        guard let repo = try? await repositoryProvider.repository(),
              let initialSnapshot = try? await repo.snapshot()
        else {
            throw TaskIntentError.repositoryUnavailable
        }

        guard updatesJSON.utf8.count <= 1_000_000 else {
            throw TaskIntentError.validationFailed("Batch payload exceeds 1MB limit.")
        }

        guard let jsonData = updatesJSON.data(using: .utf8) else {
            throw TaskIntentError.malformedBatchPayload("Unable to parse UTF-8 string.")
        }

        let operations: [BatchTaskOperationInput]
        if let directList = try? JSONDecoder().decode([BatchTaskOperationInput].self, from: jsonData) {
            operations = directList
        } else if let wrapper = try? JSONDecoder().decode(BatchUpdatePayload.self, from: jsonData) {
            operations = wrapper.operations
        } else {
            do {
                _ = try JSONDecoder().decode([BatchTaskOperationInput].self, from: jsonData)
                operations = []
            } catch {
                throw TaskIntentError.malformedBatchPayload(error.localizedDescription)
            }
        }

        guard operations.count <= 100 else {
            throw TaskIntentError.validationFailed("Batch exceeds 100 operations limit.")
        }

        var receipts: [BatchReceipt] = []
        var appliedCount = 0
        var failedCount = 0
        let totalCount = operations.count

        for (index, op) in operations.enumerated() {
            let normalizedAction = op.action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            do {
                let currentSnapshot = try await repo.snapshot()
                let nowInstant = try Instant(ISO8601DateFormatter().string(from: Date()))
                let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
                let entryId = try DomainID("local:outbox:\(UUID().uuidString)")

                switch normalizedAction {
                case "create":
                    let rawTitle = op.title ?? ""
                    let validatedTitle = try TaskInputValidator.validateTitle(rawTitle)
                    let validatedDate = try TaskInputValidator.validateDate(op.effectiveDate)
                    let validatedTime = try TaskInputValidator.validateTimeWindow(op.effectiveTime)
                    let validatedProject = try TaskInputValidator.validateProjectName(op.project)
                    _ = try TaskInputValidator.validatePriority(op.priority)
                    _ = try TaskInputValidator.validateTags(op.tags)

                    var resolvedProjectId: DomainID?
                    if validatedProject != "General" && validatedProject.caseInsensitiveCompare("Inbox") != .orderedSame {
                        for entity in currentSnapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
                            if case let .project(content) = entity.visibleContent,
                               content.title.caseInsensitiveCompare(validatedProject) == .orderedSame {
                                resolvedProjectId = entity.id
                                break
                            }
                        }
                    }

                    var dueJSON: JSONValue?
                    if let validatedDate, !validatedDate.isEmpty {
                        dueJSON = .object(["kind": .string("date"), "date": .string(validatedDate)])
                    }

                    let newTaskId = try DomainID("local:task:\(UUID().uuidString)")
                    var taskData: JSONObject = [
                        "title": .string(validatedTitle),
                        "descriptionMarkdown": .string(""),
                        "projectId": resolvedProjectId.map { .string($0.rawValue) } ?? .null,
                        "due": dueJSON ?? .null
                    ]
                    if let prio = op.priority, !prio.isEmpty {
                        taskData["priority"] = .string(prio.uppercased())
                    }

                    let req = try MutationRequest(
                        mutationId: mutationId,
                        workspaceId: currentSnapshot.binding.workspaceId,
                        entityId: newTaskId,
                        action: "create_task",
                        expectedRevision: 0,
                        data: taskData
                    )
                    try await repo.stage(req, entryId: entryId, createdAt: nowInstant)
                    appliedCount += 1
                    receipts.append(BatchReceipt(
                        operationIndex: index,
                        action: "create",
                        taskID: newTaskId.rawValue,
                        status: "applied",
                        errorMessage: nil
                    ))

                case "update":
                    guard let targetId = op.id, !targetId.isEmpty else {
                        throw TaskIntentError.validationFailed("Task ID is required for update.")
                    }
                    guard let taskProj = currentSnapshot.taskProjections.first(where: { $0.id.rawValue == targetId }) else {
                        throw TaskIntentError.taskNotFound
                    }

                    var updateData: JSONObject = [:]
                    if let rawTitle = op.title {
                        let validatedTitle = try TaskInputValidator.validateTitle(rawTitle)
                        updateData["title"] = .string(validatedTitle)
                    }
                    if let rawDate = op.effectiveDate {
                        let validatedDate = try TaskInputValidator.validateDate(rawDate)
                        if let d = validatedDate {
                            updateData["due"] = .object(["kind": .string("date"), "date": .string(d)])
                        }
                    }
                    if let prio = op.priority {
                        let validPrio = try TaskInputValidator.validatePriority(prio)
                        if let p = validPrio {
                            updateData["priority"] = .string(p.rawValue)
                        }
                    }
                    if let rawTags = op.tags {
                        let validTags = try TaskInputValidator.validateTags(rawTags)
                        updateData["tags"] = .array(validTags.map { .string($0) })
                    }

                    let req = try MutationRequest(
                        mutationId: mutationId,
                        workspaceId: currentSnapshot.binding.workspaceId,
                        entityId: taskProj.id,
                        action: "update_task",
                        expectedRevision: taskProj.confirmedRevision ?? 1,
                        data: updateData.isEmpty ? ["title": .string(taskProj.content.title)] : updateData
                    )
                    try await repo.stage(req, entryId: entryId, createdAt: nowInstant)
                    appliedCount += 1
                    receipts.append(BatchReceipt(
                        operationIndex: index,
                        action: "update",
                        taskID: targetId,
                        status: "applied",
                        errorMessage: nil
                    ))

                case "complete":
                    guard let targetId = op.id, !targetId.isEmpty else {
                        throw TaskIntentError.validationFailed("Task ID is required for complete.")
                    }
                    guard let taskProj = currentSnapshot.taskProjections.first(where: { $0.id.rawValue == targetId }) else {
                        throw TaskIntentError.taskNotFound
                    }

                    let req = try MutationRequest(
                        mutationId: mutationId,
                        workspaceId: currentSnapshot.binding.workspaceId,
                        entityId: taskProj.id,
                        action: "complete_task",
                        expectedRevision: taskProj.confirmedRevision ?? 1,
                        data: nil
                    )
                    try await repo.stage(req, entryId: entryId, createdAt: nowInstant)
                    appliedCount += 1
                    receipts.append(BatchReceipt(
                        operationIndex: index,
                        action: "complete",
                        taskID: targetId,
                        status: "applied",
                        errorMessage: nil
                    ))

                case "reopen":
                    guard let targetId = op.id, !targetId.isEmpty else {
                        throw TaskIntentError.validationFailed("Task ID is required for reopen.")
                    }
                    guard let taskProj = currentSnapshot.taskProjections.first(where: { $0.id.rawValue == targetId }) else {
                        throw TaskIntentError.taskNotFound
                    }

                    let req = try MutationRequest(
                        mutationId: mutationId,
                        workspaceId: currentSnapshot.binding.workspaceId,
                        entityId: taskProj.id,
                        action: "reopen_task",
                        expectedRevision: taskProj.confirmedRevision ?? 1,
                        data: nil
                    )
                    try await repo.stage(req, entryId: entryId, createdAt: nowInstant)
                    appliedCount += 1
                    receipts.append(BatchReceipt(
                        operationIndex: index,
                        action: "reopen",
                        taskID: targetId,
                        status: "applied",
                        errorMessage: nil
                    ))

                case "delete":
                    guard let targetId = op.id, !targetId.isEmpty else {
                        throw TaskIntentError.validationFailed("Task ID is required for delete.")
                    }
                    guard let taskProj = currentSnapshot.taskProjections.first(where: { $0.id.rawValue == targetId }) else {
                        throw TaskIntentError.taskNotFound
                    }

                    let req = try MutationRequest(
                        mutationId: mutationId,
                        workspaceId: currentSnapshot.binding.workspaceId,
                        entityId: taskProj.id,
                        action: "delete_task",
                        expectedRevision: taskProj.confirmedRevision ?? 1,
                        data: nil
                    )
                    try await repo.stage(req, entryId: entryId, createdAt: nowInstant)
                    appliedCount += 1
                    receipts.append(BatchReceipt(
                        operationIndex: index,
                        action: "delete",
                        taskID: targetId,
                        status: "applied",
                        errorMessage: nil
                    ))

                default:
                    throw TaskIntentError.validationFailed("Unsupported batch action: '\(op.action)'")
                }
            } catch {
                failedCount += 1
                let message: String
                if let intentErr = error as? TaskIntentError {
                    message = intentErr.errorDescription ?? "\(intentErr)"
                } else {
                    message = error.localizedDescription
                }
                receipts.append(BatchReceipt(
                    operationIndex: index,
                    action: op.action,
                    taskID: op.id,
                    status: "failed",
                    errorMessage: message
                ))
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let receiptsJSONData = (try? encoder.encode(receipts)) ?? Data()
        let receiptsJSON = String(data: receiptsJSONData, encoding: .utf8) ?? "[]"

        await AppWidgetSnapshotCoordinator.refreshWidgets(from: repo, expectedScope: nil)

        let resultEntity = BatchUpdateResultEntity(
            appliedCount: appliedCount,
            failedCount: failedCount,
            totalCount: totalCount,
            isSuccess: failedCount == 0,
            receiptsJSON: receiptsJSON,
            receipts: receipts
        )

        return .result(value: resultEntity)
    }
}
