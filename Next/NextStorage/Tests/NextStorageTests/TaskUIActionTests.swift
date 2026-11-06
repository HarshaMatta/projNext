import Foundation
import GRDB
import Testing
@testable import NextDomain
@testable import NextStorage

private func uid(_ s: String) throws -> DomainID { try DomainID(s) }
private func op(_ s: String) throws -> LocalTaskOperationID { try LocalTaskOperationID(uid(s)) }
private func uTask(_ id: String, project: String? = "p", parent: String? = nil, rank: String = "old:tie", revision: Int64 = 1, title: String = "Synthetic") throws -> DomainRecord {
    .task(try canonical(TaskRecord.self, "task-field-mapping", changes: ["id": .string(id), "projectId": project.map(JSONValue.string) ?? .null,
        "parentId": parent.map(JSONValue.string) ?? .null, "sortKey": .string(rank), "revision": .integer(revision), "title": .string(title), "recurrence": .null]))
}
private func uProject(_ id: String) throws -> DomainRecord { .project(try canonical(ProjectRecord.self, "project-notes", changes: ["id": .string(id), "revision": .integer(1)])) }
private func uSession(_ id: String, task: String) throws -> DomainRecord {
    .session(try canonical(WorkSessionRecord.self, "session-separate-from-due", changes: ["id": .string(id), "taskId": .string(task)]))
}
private func uSeed() throws -> [DomainRecord] {
    try [uProject("p"), uProject("q"), uTask("a"), uTask("b", rank: "%%%arbitrary"), uTask("c", parent: "a"), uTask("d", parent: "c"), uTask("q-task", project: "q"), uTask("inbox", project: nil), uSession("sa", task: "a"), uSession("sc", task: "c")]
}
private func withUIStore(_ sqlite: Bool, _ action: (any TaskUIActionRepository, URL) async throws -> Void) async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let repository: any TaskUIActionRepository = sqlite ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: testBinding()) : InMemoryRepository(binding: try testBinding())
    do { try await repository.cacheConfirmed(uSeed()); try await action(repository, root) }
    catch { if let disk = repository as? SQLiteRepository { try? await disk.close() }; throw error }
    if let disk = repository as? SQLiteRepository { try await disk.close() }
}
private func uReject(_ expected: RepositoryError? = nil, _ body: () async throws -> Void) async {
    do { try await body(); Issue.record("Expected rejection") }
    catch let error as RepositoryError { if let expected { #expect(error == expected) } }
    catch { Issue.record("Unexpected error: \(error)") }
}
private func edit(_ id: String, mutation: String, revision: Int64 = 1, fields: JSONObject = ["title": .string("Edited")], creating: Bool = false) throws -> MutationRequest {
    try MutationRequest(mutationId: uid(mutation), workspaceId: testBinding().workspaceId, entityId: uid(id), action: creating ? "create_task" : "update_task", expectedRevision: creating ? 0 : revision, data: fields)
}
private func stage(_ repo: any TaskRepository, _ request: MutationRequest) async throws {
    _ = try await repo.stage(request, entryId: uid("entry-" + request.mutationId.rawValue), createdAt: Instant("2026-11-06T12:00:00Z"))
}
private func content(_ snapshot: RepositorySnapshot, _ id: String) throws -> TaskContent { try #require(snapshot.taskProjections.first { $0.id.rawValue == id }).content }
private func rootReorder() throws -> TaskUIAction { .reorderSiblings(scope: TaskUIOrderingScope(projectId: try uid("p"), parentId: nil), orderedIds: try [uid("a"), uid("b")]) }

@Test(arguments: [false, true]) func uiPreviewIsPureAndLocalGroupReplayIsImmutable(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, root in
        let before = try await repo.snapshot(), preview = try await repo.preview(rootReorder())
        #expect(try await repo.snapshot() == before)
        #expect(try await repo.inspect(nil).isEmpty)
        if sqlite {
            let db = try DatabaseQueue(path: root.appendingPathComponent("cache.sqlite").path)
            try await db.read { (db: Database) throws -> Void in
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_identity") == before.entities.count)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_ui_action") == 0)
            }; try db.close()
        }
        let committed = try await repo.commit(preview, operationId: op("local-1"))
        #expect(try committed.group.payloadBytes == ImportEncoding.canonical(preview))
        #expect(committed.group.localConfirmationHash == preview.localConfirmationHash)
        #expect(try await repo.commit(preview, operationId: op("local-1")) == committed)
        #expect(try await repo.snapshot().entities == before.entities)
        let other = try await repo.preview(.deleteTask(taskId: uid("q-task")))
        await uReject(.payloadMismatch) { _ = try await repo.commit(other, operationId: op("local-1")) }
        let cancelled = try await repo.cancel(op("local-1"))
        #expect(cancelled.status == .cancelled)
        #expect(try await repo.cancel(op("local-1")) == cancelled)
        #expect(try await repo.commit(preview, operationId: op("local-1")) == cancelled)
        #expect(try await repo.snapshot().taskProjections == before.taskProjections)
    }
}

@Test(arguments: [false, true]) func uiMovesCombineRootPatchAndPreserveDescendantIdentityAndTime(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let before = try await repo.snapshot()
        let preview = try await repo.preview(.moveSubtree(taskId: uid("a"), projectId: uid("q"), parentId: nil, orderedSiblingIds: [uid("a"), uid("q-task")], patch: TaskPatch(["title": .string("Moved root"), "priority": .null])))
        #expect(preview.effects.filter { $0.entityId == (try? uid("a")) }.count == 1)
        #expect(preview.sessionCount == 2)
        _ = try await repo.commit(preview, operationId: op("move"))
        let snapshot = try await repo.snapshot()
        #expect(try content(snapshot, "a").projectId == uid("q"))
        #expect(try content(snapshot, "a").parentId == nil)
        #expect(try content(snapshot, "a").title == "Moved root")
        #expect(try content(snapshot, "c").parentId == uid("a"))
        #expect(try content(snapshot, "d").parentId == uid("c"))
        for id in ["a", "c", "d"] { #expect(try content(snapshot, id).projectId == uid("q")); #expect(try content(snapshot, id).due == content(before, id).due) }
        #expect(snapshot.scheduleProjection.sessions.map(\.timing) == before.scheduleProjection.sessions.map(\.timing))
        #expect(snapshot.entities == before.entities && snapshot.outbox.isEmpty)
        _ = try await repo.cancel(op("move"))
        let within = try await repo.preview(.moveSubtree(taskId: uid("a"), projectId: uid("p"), parentId: uid("b"), orderedSiblingIds: [uid("a")]))
        _ = try await repo.commit(within, operationId: op("reparent"))
        #expect(try content(try await repo.snapshot(), "a").parentId == uid("b"))
        #expect(try content(try await repo.snapshot(), "c").parentId == uid("a"))
    }
}

@Test(arguments: [false, true]) func uiDeleteModesHaveExplicitPromotionAndSessionEffects(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let base = try await repo.snapshot()
        for subtree in [false, true] {
            let preview = try await repo.preview(.deleteTask(taskId: uid("a"), includeSubtasks: subtree))
            #expect(preview.sessionCount == (subtree ? 2 : 1))
            _ = try await repo.commit(preview, operationId: op(subtree ? "tree" : "single"))
            let snapshot = try await repo.snapshot()
            #expect(try snapshot.pendingLocalDeletion(for: uid("a")))
            #expect(snapshot.entity(try uid("a")) != nil)
            #expect(!snapshot.taskProjections.contains { $0.id.rawValue == "a" })
            if subtree { #expect(!snapshot.taskProjections.contains { ["c", "d"].contains($0.id.rawValue) }); #expect(snapshot.scheduleProjection.sessions.isEmpty) }
            else { #expect(try content(snapshot, "c").parentId == nil); #expect(try content(snapshot, "d").parentId == uid("c")); #expect(snapshot.scheduleProjection.sessions.map(\.id.rawValue) == ["sc"]) }
            #expect(snapshot.entities == base.entities)
            _ = try await repo.cancel(op(subtree ? "tree" : "single"))
        }
        #expect(try await repo.snapshot().taskProjections == base.taskProjections)
    }
}

@Test(arguments: [false, true]) func uiProjectDeletionBothDispositionsComposeEveryProjection(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        for disposition in [ProjectLocalDeletionDisposition.moveToInbox, .trashTasks] {
            let preview = try await repo.preview(.deleteProject(projectId: uid("p"), disposition: disposition))
            #expect(preview.projectCount == 1 && preview.sessionCount == 2)
            _ = try await repo.commit(preview, operationId: op(disposition.rawValue))
            let snapshot = try await repo.snapshot()
            #expect(snapshot.projectProjections.map(\.id.rawValue) == ["q"])
            if disposition == .moveToInbox {
                #expect(try content(snapshot, "c").projectId == nil)
                #expect(try content(snapshot, "c").parentId == uid("a"))
                #expect(snapshot.scheduleProjection.sessions.count == 2)
            } else { #expect(snapshot.taskProjections.count == 2); #expect(snapshot.scheduleProjection.sessions.isEmpty) }
            await uReject(.pendingMutationRequiresReconciliation) { try await stage(repo, edit("new", mutation: "into-deleted", fields: ["title": .string("Blocked"), "projectId": .string("p")], creating: true)) }
            _ = try await repo.cancel(op(disposition.rawValue))
        }
        await uReject(.missingReference) { _ = try await repo.preview(.deleteProject(projectId: uid("Inbox"), disposition: .trashTasks)) }
    }
}

@Test(arguments: [false, true]) func uiPendingLocksReserveMembershipButAllowDisjointActions(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let preview = try await repo.preview(rootReorder())
        _ = try await repo.commit(preview, operationId: op("order"))
        await uReject(.pendingMutationRequiresReconciliation) { try await stage(repo, edit("a", mutation: "overlap")) }
        await uReject(.pendingMutationRequiresReconciliation) { try await stage(repo, edit("new", mutation: "same-scope", fields: ["title": .string("Blocked"), "projectId": .string("p")], creating: true)) }
        try await stage(repo, edit("q-task", mutation: "disjoint"))
        try await stage(repo, edit("new-inbox", mutation: "capture", creating: true))
        #expect(try await repo.snapshot().outbox.count == 2)
        await uReject(.pendingMutationRequiresReconciliation) { _ = try await repo.preview(.deleteTask(taskId: uid("q-task"))) }
        await uReject(.pendingMutationRequiresReconciliation) { _ = try await repo.preview(.reorderSiblings(scope: TaskUIOrderingScope(projectId: nil, parentId: nil), orderedIds: [uid("inbox"), uid("new-inbox")] )) }
        #expect(try await repo.snapshot().taskProjections.first?.id == uid("new-inbox"))
        _ = try await repo.cancel(op("order"))
        _ = try await repo.preview(rootReorder())
    }
}

@Test(arguments: [false, true]) func uiRemoteChangesDisableOverlayKeepGuardsAndCancelRevealsFreshBase(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let preview = try await repo.preview(.deleteTask(taskId: uid("a")))
        let original = try await repo.commit(preview, operationId: op("delete"))
        try await repo.cacheConfirmed([uTask("a", revision: 2, title: "Remote latest"), uTask("fresh")])
        let changed = try await repo.snapshot()
        #expect(try content(changed, "a").title == "Remote latest")
        #expect(try !changed.pendingLocalDeletion(for: uid("a")))
        #expect(changed.actionGroups.first?.status == .conflict)
        #expect(changed.actionGroups.first?.group == original.group)
        await uReject(.pendingMutationRequiresReconciliation) { try await stage(repo, edit("fresh-capture", mutation: "conflict-scope", fields: ["title": .string("blocked"), "projectId": .string("p")], creating: true)) }
        await uReject(.pendingMutationRequiresReconciliation) { _ = try await repo.preview(.deleteTask(taskId: uid("a"))) }
        #expect(try await repo.commit(preview, operationId: op("delete")).status == .conflict)
        _ = try await repo.cancel(op("delete"))
        #expect(try content(try await repo.snapshot(), "a").title == "Remote latest")
        #expect(try content(try await repo.snapshot(), "fresh").title == "Synthetic")
    }
}

@Test(arguments: [false, true]) func uiStalePreviewAndEditorGuardNeverOverwriteLatest(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let preview = try await repo.preview(rootReorder())
        try await repo.cacheConfirmed([uTask("a", revision: 2, title: "New base")])
        let before = try await repo.snapshot()
        await uReject(.revisionConflict) { _ = try await repo.commit(preview, operationId: op("stale")) }
        await uReject(.revisionConflict) { _ = try await repo.stage(edit("a", mutation: "stale-editor", revision: 2), entryId: uid("stale-entry"), createdAt: Instant("2026-11-06T12:00:00Z"), guarding: TaskUIWriteGuard(entityId: uid("a"), confirmedRevision: 2, localVersion: 1)) }
        #expect(try await repo.snapshot() == before)
        let fresh = try #require(before.entity(uid("a")))
        let request = try edit("a", mutation: "fresh-editor", revision: 2, fields: ["descriptionMarkdown": .string("Dirty only")])
        let captured = TaskUIWriteGuard(entityId: try uid("a"), confirmedRevision: 2, localVersion: fresh.localVersion)
        let staged = try await repo.stage(request, entryId: uid("fresh-entry"), createdAt: Instant("2026-11-06T12:00:00Z"), guarding: captured)
        #expect(try await repo.stage(request, entryId: uid("replay-entry"), createdAt: Instant("2026-11-06T12:00:00Z"), guarding: captured) == staged)
        #expect(try content(try await repo.snapshot(), "a").title == "New base")
        #expect(try content(try await repo.snapshot(), "a").descriptionMarkdown == "Dirty only")
    }
}

@Test(arguments: [false, true]) func uiCyclesPartialOrdersAndRoutineStructuralBypassAreRejected(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let base = try await repo.snapshot()
        await uReject { _ = try await repo.preview(.moveSubtree(taskId: uid("a"), projectId: uid("p"), parentId: uid("d"), orderedSiblingIds: [uid("a")])) }
        await uReject { _ = try await repo.preview(.moveSubtree(taskId: uid("a"), projectId: uid("q"), parentId: uid("q-task"), orderedSiblingIds: [uid("a")])) }
        await uReject { _ = try await repo.preview(.moveSubtree(taskId: uid("a"), projectId: uid("missing"), parentId: nil, orderedSiblingIds: [uid("a")])) }
        await uReject { _ = try await repo.preview(.reorderSiblings(scope: TaskUIOrderingScope(projectId: uid("p"), parentId: nil), orderedIds: [uid("a")])) }
        await uReject { _ = try await repo.preview(.reorderSiblings(scope: TaskUIOrderingScope(projectId: uid("p"), parentId: nil), orderedIds: [uid("a"), uid("a")])) }
        await uReject { try await stage(repo, edit("a", mutation: "bypass", fields: ["sortKey": .string("bypass")])) }
        await uReject { try await stage(repo, edit("bad-child", mutation: "wrong-parent-project", fields: ["title": .string("Wrong"), "projectId": .string("q"), "parentId": .string("a")], creating: true)) }
        #expect(try await repo.snapshot() == base)
    }
}

@Test func uiMemorySQLiteParityReopenAndDenseRanksHandleArbitraryTies() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite"), memory = InMemoryRepository(binding: try testBinding()), disk = try SQLiteRepository(databaseURL: url, binding: testBinding())
    for repo in [memory as any TaskUIActionRepository, disk as any TaskUIActionRepository] {
        try await repo.cacheConfirmed(uSeed())
        let preview = try await repo.preview(rootReorder())
        _ = try await repo.commit(preview, operationId: op("rank"))
        let snapshot = try await repo.snapshot()
        #expect(try content(snapshot, "a").sortKey == "ui1:0000000000000001")
        #expect(try content(snapshot, "b").sortKey == "ui1:0000000000000002")
        #expect(try content(snapshot, "c").parentId == uid("a"))
    }
    let snapshot = try await disk.snapshot()
    #expect(await memory.snapshot() == snapshot)
    try await disk.close()
    let reopened = try SQLiteRepository(databaseURL: url, binding: testBinding())
    #expect(try await reopened.snapshot() == snapshot)
    #expect(try await reopened.snapshot().taskProjections == snapshot.taskProjections)
    try await reopened.close()
}

@Test(arguments: [100, 101]) func uiKnownEffectLimitRejectsWholeGroupWithoutSplitting(count: Int) async throws {
    let repo = InMemoryRepository(binding: try testBinding())
    try await repo.cacheConfirmed([uProject("p")] + (0..<count).map { try uTask("task-\($0)") })
    let action = TaskUIAction.reorderSiblings(scope: TaskUIOrderingScope(projectId: try uid("p"), parentId: nil), orderedIds: try (0..<count).map { try uid("task-\($0)") })
    if count == 100 { #expect(try await repo.preview(action).effects.count == 100) }
    else { await uReject(.invalidValue("local action effect limit")) { _ = try await repo.preview(action) } }
    #expect(await repo.inspect(nil).isEmpty)
}

private enum UIInjectedFailure: Error { case interrupted }
@Test func uiSQLiteActionFailureAndConcurrentWritersAreAtomic() async throws {
    let root = try tempStorageDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite"), a = try SQLiteRepository(databaseURL: url, binding: testBinding()), b = try SQLiteRepository(databaseURL: url, binding: testBinding())
    try await a.cacheConfirmed(uSeed())
    let preview = try await a.preview(rootReorder()), before = try await a.snapshot()
    do {
        _ = try await a.commitAction(preview, operationId: op("atomic"), afterSave: { db in
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_ui_action") == 1)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_ui_action_affected") == preview.guards.count)
            throw UIInjectedFailure.interrupted
        }); Issue.record("Expected injected failure")
    } catch UIInjectedFailure.interrupted {}
    #expect(try await a.snapshot() == before)
    async let first = a.commit(preview, operationId: op("atomic"))
    async let second = b.commit(preview, operationId: op("atomic"))
    let values = try await [first, second]
    #expect(values[0] == values[1])
    #expect(try await a.inspect(nil).count == 1)
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN SELECT operation_id FROM next_ui_action_scope WHERE scope_key='x'")
        #expect(plan.contains { ($0["detail"] as String).contains("next_ui_action_scope_key") })
    }
    try inspector.close(); try await a.close(); try await b.close()
}

@Test func uiBaseVersionMembershipBindingAndSubmittedGuardsAreIndependentOfOverlay() throws {
    var state = RepositoryState(binding: try testBinding()); try state.cache(uSeed())
    let preview = try state.previewAction(rootReorder())
    state.entities["a"]!.localVersion += 1
    do { _ = try state.commitAction(preview, operationId: op("stale-local")); Issue.record("Expected local version failure") } catch RepositoryError.revisionConflict {}
    let fresh = try state.previewAction(rootReorder())
    _ = try state.commitAction(fresh, operationId: op("fresh"))
    state.invalidateUIActions(); #expect(state.uiActions["fresh"]?.status == .pendingLocal)
    // A new member invalidates membership even when every captured record is unchanged.
    try state.cache([uTask("new-member")]); #expect(state.uiActions["fresh"]?.status == .conflict)
    _ = try state.cancelAction(op("fresh"))
    let next = try state.previewAction(.deleteTask(taskId: uid("q-task")))
    _ = try state.commitAction(next, operationId: op("submitted")); state.uiActions["submitted"]!.status = .submitted
    do { _ = try state.cancelAction(op("submitted")); Issue.record("Submitted group cannot cancel") } catch RepositoryError.invalidTransition {}
    var wrong = RepositoryState(binding: WorkspaceBinding(subject: UUID(), workspaceId: try uid("workspace-demo")))
    do { _ = try wrong.commitAction(next, operationId: op("wrong")); Issue.record("Expected binding mismatch") } catch RepositoryError.bindingMismatch {}
}

private func inboxImportBundle() throws -> LegacyImportBundle {
    let job = try uid("inbox-import"), artifact = try ImportArtifact(id: uid("inbox-artifact"), relativePath: "General.tasks.md", bytes: Data("- [ ] Imported Inbox\n".utf8), observedModifiedAt: nil)
    let data: JSONObject = ["title": .string("Imported Inbox"), "descriptionMarkdown": .string(""), "projectId": .null, "parentId": .null, "sortKey": .string("legacy"), "status": .string("open"), "completedAt": .null, "due": .null, "priority": .null, "estimateSeconds": .null, "spentSeconds": .null, "tags": .array([]), "links": .array([]), "recurrence": .null]
    let record = try ImportEntity(entityType: .task, entityId: uid("inbox-imported-task"), data: data)
    let evidence = try ImportRecordEvidence(importSessionId: job, sourceContainerId: uid("inbox-container"), sourceRecordId: uid("inbox-source"), entityId: record.entityId,
        artifact: artifact, sourceLineNumber: 0, rawLine: "- [ ] Imported Inbox", originalStableId: nil, warnings: [])
    return LegacyImportBundle(importSessionId: job, sourceContainerId: try uid("inbox-container"), workspaceId: try testBinding().workspaceId, sourceKey: "inbox-source-key", parserVersion: "test-1", artifacts: [artifact], records: [record], sourceEvidence: [evidence], exceptions: [])
}
@Test(arguments: [false, true]) func uiImportApplyRespectsStructuralScopesWithoutChangingJournal(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, root in
        let importer = try #require(repo as? any LegacyImportRepository), bundle = try inboxImportBundle()
        let imported = try await importer.prepareImport(bundle)
        let preview = try await repo.preview(.reorderSiblings(scope: TaskUIOrderingScope(projectId: nil, parentId: nil), orderedIds: [uid("inbox")]))
        _ = try await repo.commit(preview, operationId: op("inbox-order"))
        let before = try await repo.snapshot()
        await uReject(.pendingMutationRequiresReconciliation) {
            _ = try await importer.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: imported.previewSha256, observedManifestSha256: bundle.manifestSha256)
        }
        #expect(try await repo.snapshot() == before)
        #expect(try await importer.inspectImport(bundle.importSessionId).first == imported)
        if sqlite {
            let db = try DatabaseQueue(path: root.appendingPathComponent("cache.sqlite").path)
            try await db.read { (db: Database) throws -> Void in
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_identity WHERE id='inbox-imported-task'") == 0)
                #expect(try Data.fetchOne(db, sql: "SELECT request_bytes FROM next_import_batch WHERE session_id='inbox-import'") == imported.batches[0].requestBytes)
            }; try db.close()
        }
        _ = try await repo.cancel(op("inbox-order"))
        _ = try await importer.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: imported.previewSha256, observedManifestSha256: bundle.manifestSha256)
        for action in [TaskUIAction.deleteTask(taskId: try uid("inbox-imported-task")), .moveSubtree(taskId: try uid("inbox"), projectId: nil, parentId: try uid("inbox-imported-task"), orderedSiblingIds: [try uid("inbox")])] {
            await uReject(.pendingMutationRequiresReconciliation) { _ = try await repo.preview(action) }
        }
        await uReject(.pendingMutationRequiresReconciliation) { try await stage(repo, edit("child-import", mutation: "import-parent", fields: ["title": .string("Blocked"), "parentId": .string("inbox-imported-task")], creating: true)) }
    }
}

@Test(arguments: [false, true], [OutboxState.pending, .inFlight, .conflict, .permissionRequired]) func uiNormalOutboxStatesBlockStructuralPreview(sqlite: Bool, state: OutboxState) async throws {
    try await withUIStore(sqlite) { repo, _ in
        let request = try edit("a", mutation: "normal")
        try await stage(repo, request)
        if state != .pending { try await repo.transition(uid("entry-normal"), to: state, error: .object(["code": .string(state.rawValue)])) }
        let before = try await repo.snapshot()
        await uReject(.pendingMutationRequiresReconciliation) { _ = try await repo.preview(rootReorder()) }
        #expect(try await repo.snapshot() == before)
    }
}

@Test(arguments: [false, true]) func uiMalformedCrossProjectParentageCannotHideOrReorderExternalChildren(sqlite: Bool) async throws {
    try await withUIStore(sqlite) { repo, _ in
        // Cache ingestion verifies same-workspace references; action preview must additionally
        // reject malformed cross-project parentage rather than silently hiding its parent.
        try await repo.cacheConfirmed([uTask("malformed", project: "q", parent: "a")])
        let before = try await repo.snapshot()
        await uReject(.invalidValue("parent project")) { _ = try await repo.preview(.deleteProject(projectId: uid("p"), disposition: .trashTasks)) }
        await uReject(.invalidValue("parent project")) { _ = try await repo.preview(.deleteTask(taskId: uid("malformed"))) }
        await uReject(.invalidValue("parent project")) { _ = try await repo.preview(.reorderSiblings(scope: TaskUIOrderingScope(projectId: uid("q"), parentId: uid("a")), orderedIds: [uid("malformed")])) }
        #expect(try await repo.snapshot() == before)
    }
}
