import Foundation
import GRDB
import Testing
import NextDomain
@testable import NextStorage

private func rawV3(_ db: Database) throws -> [String: [String]] {
    var result: [String: [String]] = [:]
    let queries = ["outbox": "SELECT entry_id || ':' || hex(payload) FROM next_outbox ORDER BY entry_id",
        "imports": "SELECT session_id || ':' || status || ':' || next_batch || ':' || hex(archive) FROM next_import_session ORDER BY session_id",
        "artifacts": "SELECT artifact_id || ':' || hex(payload) FROM next_import_artifact ORDER BY artifact_id",
        "records": "SELECT source_record_id || ':' || hex(evidence) FROM next_import_record ORDER BY source_record_id",
        "batches": "SELECT session_id || ':' || ordinal || ':' || hex(request_bytes) FROM next_import_batch ORDER BY session_id, ordinal",
        "provenance": "SELECT entity_id || ':' || hex(payload) FROM next_import_provenance ORDER BY entity_id",
        "identities": "SELECT id || ':' || kind FROM next_identity ORDER BY id"]
    for (key, query) in queries { result[key] = try String.fetchAll(db, sql: query) }; return result
}
private enum V4Failure: Error { case interrupted }
@Test func uiFrozenRealV3MigrationRollbackBindingAndReopenPreserveHistoricalBytes() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("v3.sqlite")
    try FileManager.default.copyItem(at: storageFixture("next-storage-v3", extension: "sqlite"), to: url)
    let db = try DatabaseQueue(path: url.path), before = try await db.read { try rawV3($0) }
    do { _ = try SQLiteRepository(databaseURL: url, binding: WorkspaceBinding(subject: UUID(), workspaceId: testBinding().workspaceId)); Issue.record("Expected binding rejection") }
    catch RepositoryError.bindingMismatch {}
    try await db.read { (db: Database) throws -> Void in
        #expect(try !db.tableExists("next_ui_action")); #expect(try rawV3(db) == before)
    }
    do {
        _ = try SQLiteRepository(databaseURL: url, binding: testBinding(), afterV2Backfill: nil, afterV4Schema: { db in
            #expect(try db.tableExists("next_ui_action_scope")); throw V4Failure.interrupted
        }); Issue.record("Expected v4 rollback")
    } catch V4Failure.interrupted {}
    try await db.read { (db: Database) throws -> Void in
        #expect(try !db.tableExists("next_ui_action"))
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == ["next_storage_v1", "next_storage_v2", "next_storage_v3"])
        #expect(try rawV3(db) == before)
    }
    let repository = try SQLiteRepository(databaseURL: url, binding: testBinding()), original = try await repository.snapshot(), journals = try await repository.inspectImport(nil)
    #expect(journals.map(\.status).contains(.prepared) && journals.map(\.status).contains(.applied) && journals.map(\.status).contains(.rolledBack))
    #expect(original.outbox.count == 3)
    try await repository.cacheConfirmed([.project(try canonical(ProjectRecord.self, "project-notes", changes: ["id": .string("v4-project")])), .task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["id": .string("v4-task"), "projectId": .string("v4-project"), "parentId": .null, "recurrence": .null]))])
    let preview = try await repository.preview(.deleteTask(taskId: DomainID("v4-task")))
    let group = try await repository.commit(preview, operationId: LocalTaskOperationID(DomainID("v4-action")))
    try await db.read { (db: Database) throws -> Void in
        var expected = before
        expected["identities"] = before["identities"]! + ["v4-project:project", "v4-task:task"]
        expected["identities"]!.sort()
        #expect(try rawV3(db) == expected)
        #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
    }
    let snapshot = try await repository.snapshot()
    try await repository.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: testBinding())
    #expect(try await reopened.snapshot() == snapshot)
    #expect(try await reopened.inspect(nil).first == group)
    #expect(try await reopened.inspectImport(nil) == journals)
    _ = try await reopened.cancel(group.group.operationId)
    #expect(try await reopened.snapshot().entity(DomainID("v4-task")) != nil)
    #expect(try await reopened.snapshot().outbox.map(\.requestBytes) == original.outbox.map(\.requestBytes))
    try await reopened.close(); try db.close()
}
