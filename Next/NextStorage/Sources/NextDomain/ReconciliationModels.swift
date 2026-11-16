import Foundation

public enum ProposalStatus: String, Codable, Sendable {
    case pending
    case accepted
    case rejected
    case stale
    case purged
}

public enum ReviewReason: String, Codable, Sendable {
    case deletion
    case multiTask = "multi_task"
    case protectedField = "protected_field"
    case projectChange = "project_change"
    case seriesChange = "series_change"
    case proposalOnlyGrant = "proposal_only_grant"
}

public enum ProposalDecisionType: String, Codable, Sendable {
    case accept
    case reject
}

public struct ProposalFieldDiff: Equatable, Codable, Sendable {
    public let field: FieldName
    public let currentValue: JSONValue?
    public let proposedValue: JSONValue?

    public init(field: FieldName, currentValue: JSONValue?, proposedValue: JSONValue?) {
        self.field = field
        self.currentValue = currentValue
        self.proposedValue = proposedValue
    }
}

public struct ProposalRecord: Equatable, Codable, Sendable, Identifiable {
    public let id: DomainID
    public let workspaceId: DomainID
    public let revision: Int64
    public let planId: DomainID
    public let payloadSha256: String
    public let reviewedEffects: [JSONObject]?
    public let targetEntityIds: [DomainID]
    public let sourceReferenceIds: [DomainID]
    public let sourceConnectionId: DomainID?
    public let sourceTitle: String
    public let status: ProposalStatus
    public let reviewReasons: [ReviewReason]
    public let diffs: [ProposalFieldDiff]
    public let createdAt: Instant
    public let decisionAt: Instant?
    public let approvedByUserId: String?

    public init(
        id: DomainID,
        workspaceId: DomainID,
        revision: Int64,
        planId: DomainID,
        payloadSha256: String,
        targetEntityIds: [DomainID],
        reviewedEffects: [JSONObject]? = nil,
        sourceReferenceIds: [DomainID] = [],
        sourceConnectionId: DomainID? = nil,
        sourceTitle: String = "Assistant",
        status: ProposalStatus = .pending,
        reviewReasons: [ReviewReason] = [],
        diffs: [ProposalFieldDiff] = [],
        createdAt: Instant,
        decisionAt: Instant? = nil,
        approvedByUserId: String? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.revision = revision
        self.planId = planId
        self.payloadSha256 = payloadSha256
        self.reviewedEffects = reviewedEffects
        self.targetEntityIds = targetEntityIds
        self.sourceReferenceIds = sourceReferenceIds
        self.sourceConnectionId = sourceConnectionId
        self.sourceTitle = sourceTitle
        self.status = status
        self.reviewReasons = reviewReasons
        self.diffs = diffs
        self.createdAt = createdAt
        self.decisionAt = decisionAt
        self.approvedByUserId = approvedByUserId
    }
}

public struct DeadlineConflict: Equatable, Codable, Sendable, Identifiable {
    public var id: DomainID { taskId }
    public let taskId: DomainID
    public let taskTitle: String
    public let currentDeadline: DueValue?
    public let proposedDeadline: DueValue
    public let sourceTitle: String
    public let proposalId: DomainID?

    public init(
        taskId: DomainID,
        taskTitle: String,
        currentDeadline: DueValue?,
        proposedDeadline: DueValue,
        sourceTitle: String,
        proposalId: DomainID? = nil
    ) {
        self.taskId = taskId
        self.taskTitle = taskTitle
        self.currentDeadline = currentDeadline
        self.proposedDeadline = proposedDeadline
        self.sourceTitle = sourceTitle
        self.proposalId = proposalId
    }
}

public struct ConnectionSummary: Equatable, Codable, Sendable, Identifiable {
    public var id: DomainID { connectionId }
    public let connectionId: DomainID
    public let title: String
    public let provider: String
    public let capabilities: [String]
    public let isHostManaged: Bool
    public let lastAttemptedAt: Instant?
    public let lastSuccessfulAt: Instant?
    public let healthStatus: String
    public let autoAddPreference: Bool

    public init(
        connectionId: DomainID,
        title: String,
        provider: String,
        capabilities: [String],
        isHostManaged: Bool,
        lastAttemptedAt: Instant? = nil,
        lastSuccessfulAt: Instant? = nil,
        healthStatus: String = "healthy",
        autoAddPreference: Bool = true
    ) {
        self.connectionId = connectionId
        self.title = title
        self.provider = provider
        self.capabilities = capabilities
        self.isHostManaged = isHostManaged
        self.lastAttemptedAt = lastAttemptedAt
        self.lastSuccessfulAt = lastSuccessfulAt
        self.healthStatus = healthStatus
        self.autoAddPreference = autoAddPreference
    }
}

public struct UndoFieldPlan: Equatable, Codable, Sendable {
    public let taskId: DomainID
    public let field: FieldName
    public let targetRevision: Int64
    public let revertToValue: JSONValue?

    public init(
        taskId: DomainID,
        field: FieldName,
        targetRevision: Int64,
        revertToValue: JSONValue?
    ) {
        self.taskId = taskId
        self.field = field
        self.targetRevision = targetRevision
        self.revertToValue = revertToValue
    }
}
