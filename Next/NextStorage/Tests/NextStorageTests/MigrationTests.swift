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
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == ["next_storage_v1", "next_storage_v2", "next_storage_v3", "next_storage_v4", "next_storage_v5"])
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
