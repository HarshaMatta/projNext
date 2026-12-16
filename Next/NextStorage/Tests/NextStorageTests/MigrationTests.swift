import CryptoKit
import Foundation
import GRDB
import Testing
import NextDomain
@testable import NextStorage

private func oldDatabaseCopy() throws -> (URL, URL) {
    let root = try tempStorageDirectory(), url = root.appendingPathComponent("cache.sqlite")
    try FileManager.default.copyItem(at: storageFixture("next-storage-v1", extension: "sqlite"), to: url)
    return (root, url)
}
private func rawOutbox(_ db: Database) throws -> [String] {
    try String.fetchAll(db, sql: "SELECT entry_id || ':' || mutation_id || ':' || ordinal || ':' || state || ':' || attempts || ':' || hex(payload) FROM next_outbox ORDER BY ordinal")
}
private func associations(_ db: Database) throws -> [String] {
    try String.fetchAll(db, sql: "SELECT entry_id || ':' || entity_id FROM next_outbox_affected ORDER BY entry_id, entity_id")
}

@Test func frozenV1MigratesWithoutRewritingQueuedPayloadsAndReopens() async throws {
    let (root, url) = try oldDatabaseCopy(); defer { try? FileManager.default.removeItem(at: root) }
    let inspector = try DatabaseQueue(path: url.path)
    let before = try await inspector.read { db in
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations") == ["next_storage_v1"])
        #expect(try !db.tableExists("next_outbox_affected"))
        return try rawOutbox(db)
    }
    let migrated = try SQLiteRepository(databaseURL: url, binding: testBinding())
    let snapshot = try await migrated.snapshot()
    #expect(try snapshot.entities == JSONDecoder().decode([CachedEntity].self, from: Data(contentsOf: storageFixture("next-storage-v1-entities", extension: "json"))))
    #expect(try snapshot.outbox == JSONDecoder().decode([OutboxItem].self, from: Data(contentsOf: storageFixture("next-storage-v1-outbox", extension: "json"))))
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try rawOutbox(db) == before)
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == ["next_storage_v1", "next_storage_v2", "next_storage_v3", "next_storage_v4", "next_storage_v5", "next_storage_v6", "next_storage_v7", "next_storage_v8"])
        let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")
        #expect(tables.contains("next_sync_state"))
        #expect(try associations(db) == ["entry-legacy:task-legacy", "entry-project:project-local", "entry-session:session-demo", "entry-session:task-demo-1"])
        let plans = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN SELECT entry_id FROM next_outbox_affected WHERE entity_id = 'task-demo-1'")
        #expect(plans.contains { ($0["detail"] as String).contains("next_outbox_affected_entity") })
        #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
    }
    try await migrated.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: testBinding())
    #expect(try await reopened.snapshot() == snapshot)
    // Any normal write reconstitutes the same association set and preserves original request bytes.
    try await reopened.transition(DomainID("entry-project"), to: .inFlight, error: nil)
    let afterWrite = try await reopened.snapshot()
    #expect(afterWrite.outbox.map(\.requestBytes) == snapshot.outbox.map(\.requestBytes))
    #expect(afterWrite.outbox.map(\.clientEntryId) == snapshot.outbox.map(\.clientEntryId))
    try await inspector.read { (db: Database) throws -> Void in #expect(try associations(db).count == 4) }
    try await reopened.close(); try inspector.close()
}

private enum InjectedMigrationFailure: Error { case afterBackfill }

@Test func failedV2MigrationRollsBackSchemaBackfillAndVersionWithOriginalBytes() async throws {
    let (root, url) = try oldDatabaseCopy(); defer { try? FileManager.default.removeItem(at: root) }
    let inspector = try DatabaseQueue(path: url.path)
    let before = try await inspector.read { try rawOutbox($0) }
    do {
        _ = try SQLiteRepository(databaseURL: url, binding: testBinding(), afterV2Backfill: { db in
            #expect(try associations(db).count == 4)
            throw InjectedMigrationFailure.afterBackfill
        })
        Issue.record("Expected injected migration failure")
    } catch InjectedMigrationFailure.afterBackfill {}
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try !db.tableExists("next_outbox_affected"))
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations") == ["next_storage_v1"])
        #expect(try rawOutbox(db) == before)
    }
    let retry = try SQLiteRepository(databaseURL: url, binding: testBinding())
    #expect(try await retry.snapshot().outbox == JSONDecoder().decode([OutboxItem].self, from: Data(contentsOf: storageFixture("next-storage-v1-outbox", extension: "json"))))
    try await retry.close(); try inspector.close()
}

@Test func bindingMismatchDoesNotMigrateHistoricalDatabase() async throws {
    let (root, url) = try oldDatabaseCopy(); defer { try? FileManager.default.removeItem(at: root) }
    do {
        _ = try SQLiteRepository(databaseURL: url, binding: WorkspaceBinding(subject: UUID(), workspaceId: testBinding().workspaceId))
        Issue.record("Expected account mismatch")
    } catch let error as RepositoryError { #expect(error == .bindingMismatch) }
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try !db.tableExists("next_outbox_affected"))
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations") == ["next_storage_v1"])
    }
    try inspector.close()
}

@Test func associationCorruptionIsRejectedRatherThanDroppingAggregateGuard() async throws {
    let (root, url) = try oldDatabaseCopy(); defer { try? FileManager.default.removeItem(at: root) }
    let repository = try SQLiteRepository(databaseURL: url, binding: testBinding())
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.write { try $0.execute(sql: "DELETE FROM next_outbox_affected WHERE entity_id='task-demo-1'") }
    do { _ = try await repository.snapshot(); Issue.record("Expected association validation error") }
    catch let error as RepositoryError { #expect(error == .invalidValue("outbox associations")) }
    try await repository.close(); try inspector.close()
}

@Test(arguments: ["early", "late"])
func historicalV5UpgradeIsAtomicAndDurable(layout: String) async throws {
    let fixture = try storageFixture("next-storage-v5-" + layout, extension: "sqlite")
    let originalHash = SHA256.hash(data: try Data(contentsOf: fixture))
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite")
    try FileManager.default.copyItem(at: fixture, to: url)
    let db = try DatabaseQueue(path: url.path)
    let initialOutbox = try await db.read { try rawOutbox($0) }
    let initialIdentities = try await db.read { try String.fetchAll($0, sql: "SELECT id FROM next_identity ORDER BY id") }
    #expect(!initialOutbox.isEmpty)
    #expect(initialIdentities.contains("project-demo") && initialIdentities.contains("task-demo-1"))
    let binding = try testBinding()
    let wrongAccount = WorkspaceBinding(subject: UUID(), workspaceId: binding.workspaceId)
    #expect(throws: RepositoryError.bindingMismatch) {
        try SQLiteRepository(databaseURL: url, binding: wrongAccount)
    }
    func checkV5() async throws {
        try await db.read { (db: Database) throws -> Void in
            #expect(try String.fetchOne(db, sql: "SELECT MAX(identifier) FROM grdb_migrations") == "next_storage_v5")
            #expect(try db.tableExists("next_proposal") == (layout == "late"))
            #expect(try db.tableExists("next_connection_preference") == (layout == "late"))
            #expect(try rawOutbox(db) == initialOutbox)
            #expect(try String.fetchOne(db, sql: "SELECT cursor FROM next_sync_state") == "v5-fixture-cursor")
        }
    }
    try await checkV5()
    do {
        _ = try SQLiteRepository(databaseURL: url, binding: binding, afterV2Backfill: nil, afterV6Schema: { db in
            #expect(try db.tableExists("next_connection_preference"))
            throw InjectedMigrationFailure.afterBackfill
        })
        Issue.record("Expected v6 migration to roll back")
    } catch InjectedMigrationFailure.afterBackfill {}
    try await checkV5()

    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let snapshot = try await repo.snapshot()
    let connection = try DomainID("conn:chatgpt")
    let proposal = ProposalRecord(
        id: try DomainID("proposal-v5"), workspaceId: binding.workspaceId, revision: 1,
        planId: try DomainID("plan-v5"), payloadSha256: String(repeating: "a", count: 64),
        targetEntityIds: [try DomainID("task-demo-1")], sourceConnectionId: connection,
        sourceTitle: "Migration fixture", status: .pending, reviewReasons: [.protectedField],
        diffs: [], createdAt: try Instant("2026-11-12T12:00:00Z")
    )
    try await repo.recordProposal(proposal)
    try await repo.updateConnectionAutoAddPreference(connectionId: connection, autoAdd: false)
    try await repo.close()

    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    #expect(try await reopened.fetchProposals(status: .pending) == [proposal])
    #expect(try await reopened.fetchSyncState().cursor == "v5-fixture-cursor")
    #expect(try await reopened.snapshot().outbox == snapshot.outbox)
    try await db.read { (db: Database) throws -> Void in
        #expect(try Int.fetchOne(db, sql: "SELECT auto_add FROM next_connection_preference WHERE connection_id=?", arguments: [connection.rawValue]) == 0)
        #expect(try String.fetchAll(db, sql: "SELECT id FROM next_identity ORDER BY id") == initialIdentities)
        #expect(try rawOutbox(db) == initialOutbox)
    }
    try await reopened.close()
    try db.close()
    #expect(try SHA256.hash(data: Data(contentsOf: fixture)) == originalHash)
}

@Test func missingPreferenceTableAfterCompletedUpgradeFailsOpenAndWrite() async throws {
    let (root, url) = try oldDatabaseCopy()
    defer { try? FileManager.default.removeItem(at: root) }
    let binding = try testBinding()
    let repo = try SQLiteRepository(databaseURL: url, binding: binding)
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.write { try $0.execute(sql: "DROP TABLE next_connection_preference") }
    let connection = try DomainID("conn:chatgpt")
    await #expect(throws: DatabaseError.self) {
        try await repo.updateConnectionAutoAddPreference(connectionId: connection, autoAdd: false)
    }
    try await repo.close()
    #expect(throws: DatabaseError.self) {
        try SQLiteRepository(databaseURL: url, binding: binding)
    }
    try inspector.close()
}

@Test func retryCounterAtPersistedMaximumCanResumeWithoutWrapping() async throws {
    let root = try tempStorageDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("counter.sqlite")
    let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("workspace-counter"))
    let entryID = try DomainID("entry-counter")
    let request = try MutationRequest(mutationId: DomainID("mutation-counter"), workspaceId: binding.workspaceId,
        entityId: DomainID("ticket-counter"), action: "create_task", expectedRevision: 0,
        data: ["title": .string("Original draft")])
    let initial = try SQLiteRepository(databaseURL: url, binding: binding)
    let staged = try await initial.stage(request, entryId: entryID, createdAt: Instant("2026-12-16T10:00:00Z"))
    try await initial.close()
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.write { db in
        let bytes = try #require(try Data.fetchOne(db, sql: "SELECT payload FROM next_outbox"))
        var payload = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var item = try #require(payload["item"] as? [String: Any])
        item["attempts"] = NSNumber(value: Int64.max)
        payload["item"] = item
        try db.execute(sql: "UPDATE next_outbox SET attempts=?, payload=?",
            arguments: [Int64.max, try JSONSerialization.data(withJSONObject: payload)])
    }
    let reopened = try SQLiteRepository(databaseURL: url, binding: binding)
    try await reopened.transition(entryID, to: .inFlight, error: nil)
    let after = try #require(try await reopened.snapshot().outbox.first)
    #expect(after.attempts == Int64.max)
    #expect(after.state == .inFlight)
    #expect(after.requestBytes == staged.requestBytes)
}
