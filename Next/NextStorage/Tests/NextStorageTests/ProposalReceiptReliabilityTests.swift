import Foundation
import GRDB
import Testing
import NextDomain
@testable import NextStorage

@Test func outOfRangeQueuedProposalReceiptLeavesOriginalDecisionIntact() async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("proposal.sqlite")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("workspace"))
    let repository = try SQLiteRepository(databaseURL: url, binding: binding)
    let proposalID = try DomainID("proposal"), planID = try DomainID("plan"), mutationID = try DomainID("decision")
    let timestamp = try Instant("2026-12-16T10:00:00Z")
    let hash = String(repeating: "a", count: 64)
    let reviewed = ProposalRecord(id: proposalID, workspaceId: binding.workspaceId, revision: 1, planId: planID,
        payloadSha256: hash, targetEntityIds: [], reviewedEffects: [[:]], createdAt: timestamp)
    try await repository.cacheOwnerReviews([reviewed])

    let stored = ProposalDecisionRequest(mutationId: mutationID, expectedRevision: Int64.max,
        planId: planID, payloadSha256: hash, decision: .reject)
    let bytes = try JSONEncoder().encode(stored)
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.write { db in
        try db.execute(sql: """
            INSERT INTO next_proposal_decision(proposal_id, mutation_id, decision, request_bytes)
            VALUES (?, ?, ?, ?)
            """, arguments: [proposalID.rawValue, mutationID.rawValue, "reject", bytes])
    }
    let result = ServerProposal(id: proposalID, workspaceId: binding.workspaceId, revision: 2, planId: planID,
        payloadSha256: hash, targetEntityIds: [], sourceReferenceIds: [], status: .rejected, reviewReasons: [],
        createdAt: timestamp, decisionAt: timestamp, approvedByUserId: nil, reviewedEffects: nil, sourceConnectionId: nil)
    let reply = ProposalDecisionReply(record: result, receipt: .init(entityId: proposalID, mutationId: mutationID,
        workspaceId: binding.workspaceId, beforeRevision: Int64.max, afterRevision: 2, action: "decide_proposal"), effects: [])
    let pending = try #require(try await repository.queuedDecisions().first)
    await #expect(throws: RepositoryError.payloadMismatch) {
        try await repository.confirmDecision(pending, reply: reply)
    }
    #expect(try await repository.queuedDecisions().first?.requestBytes == bytes)
    #expect(try await repository.fetchProposals(status: nil) == [reviewed])
}
