import XCTest
import NextDomain
import NextStorage
@testable import Next

@MainActor final class TaskUIWorkflowTests: XCTestCase {
    private func id(_ raw: String) -> TaskPresentationID { .init(rawValue: raw) }
    private func withModel(_ sqlite: Bool, _ test: (RepositoryWorkspaceModel, any TaskUIActionRepository) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NX023-model-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo: any TaskUIActionRepository = sqlite ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: SyntheticWorkspaceSeed.binding) : InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        do {
            try await repo.cacheConfirmed(SyntheticWorkspaceSeed.taskUIRecords())
            let model = RepositoryWorkspaceModel(repository: repo); await model.refresh()
            try await test(model, repo)
        } catch { if let disk = repo as? SQLiteRepository { try? await disk.close() }; throw error }
        if let disk = repo as? SQLiteRepository { try await disk.close() }
    }
    private func higher(_ raw: String, title: String) throws -> DomainRecord {
        let records = try SyntheticWorkspaceSeed.taskUIRecords()
        let record = try XCTUnwrap(records.first { $0.metadata.id.rawValue == raw })
        guard case let .task(task) = record else { throw RepositoryError.missingReference }
        var json = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(task))
        json["title"] = .string(title); json["revision"] = .integer(2)
        return .task(try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(json)))
    }
    private func saved(_ result: TaskEditorSaveResult, file: StaticString = #filePath, line: UInt = #line) { if case .saved = result {} else { XCTFail("Expected saved", file: file, line: line) } }
    private func failed(_ result: TaskEditorSaveResult, file: StaticString = #filePath, line: UInt = #line) { if case .failed = result {} else { XCTFail("Expected failed", file: file, line: line) } }
    private func review(_ result: TaskEditorSaveResult) throws -> TaskActionConfirmation { if case let .review(value) = result { return value }; throw RepositoryError.missingReference }

    private func expectTrue(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(value, file: file, line: line) }
    private func expectFalse(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertFalse(value, file: file, line: line) }
    private func unwrap<T>(_ value: T?) throws -> T { try XCTUnwrap(value) }

    func testDirtyOnlySavePreservesUntouchedDeadlineEffortTagsLinksAndSessions() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit")))
            let before = try XCTUnwrap(model.snapshot), original = try XCTUnwrap(before.taskProjections.first { $0.id.rawValue == "ui:task:edit" })
            draft.values.title = "Dirty title only"
            self.saved(await model.saveTaskEditor(draft))
            let request = try XCTUnwrap(model.snapshot?.outbox.first?.request)
            XCTAssertEqual(request.data, ["title": .string("Dirty title only")])
            let after = try XCTUnwrap(model.tasks.first { $0.id == original.id })
            XCTAssertEqual(after.content.due, original.content.due); XCTAssertEqual(after.content.estimateSeconds, original.content.estimateSeconds)
            XCTAssertEqual(after.content.tags, original.content.tags); XCTAssertEqual(after.content.links, original.content.links)
            XCTAssertEqual(after.content.spentSeconds, original.content.spentSeconds); XCTAssertEqual(after.content.completedAt, original.content.completedAt)
            XCTAssertEqual(model.snapshot?.scheduleProjection.sessions.map(\.timing), before.scheduleProjection.sessions.map(\.timing))
            XCTAssertNotNil(model.blockReason(after)); self.failed(await model.saveTaskEditor(draft))
        } }
    }
    func testExplicitClearsAreNullOrEmptyArraysAndNeverSessionOrRecurrenceWrites() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit")))
            draft.values.deadlineKind = "none"; draft.values.priority = ""; draft.values.estimate = ""; draft.values.tags = ""; draft.values.links = ""; draft.values.description = ""
            self.saved(await model.saveTaskEditor(draft))
            let data = try XCTUnwrap(model.snapshot?.outbox.first?.request.data)
            XCTAssertEqual(data["due"], .null); XCTAssertEqual(data["priority"], .null); XCTAssertEqual(data["estimateSeconds"], .null)
            XCTAssertEqual(data["tags"], .array([])); XCTAssertEqual(data["links"], .array([])); XCTAssertNil(data["recurrence"]); XCTAssertNil(data["timing"])
        } }
    }
    func testRecurringContentRemainsReadOnlyAndUntouchedByRoutineTitleEdit() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:recurring")))
            XCTAssertNotNil(draft.recurrence)
            let old = model.tasks.first { $0.id.rawValue == "ui:task:recurring" }?.content.recurrence
            let toggled = await model.toggle(try DomainID("ui:task:recurring")); XCTAssertFalse(toggled)
            draft.values.title = "Historical recurring title"
            self.saved(await model.saveTaskEditor(draft))
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:recurring" }?.content.recurrence, old)
            XCTAssertEqual(model.snapshot?.outbox.first?.request.data?.keys.sorted(), ["title"])
        } }
    }
    func testEditorOpeningGuardSurvivesRefreshAndPreservesStaleDraft() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, repo in
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit")))
            draft.values.title = "My unsaved draft"
            try await repo.cacheConfirmed([self.higher("ui:task:edit", title: "Fresh remote base")]); await model.refresh()
            self.failed(await model.saveTaskEditor(draft))
            XCTAssertEqual(draft.values.title, "My unsaved draft"); XCTAssertTrue(model.errorMessage?.contains("changed while the editor was open") == true)
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:edit" }?.content.title, "Fresh remote base")
            XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        } }
    }
    func testCombinedEditorSaveIsOneRootEffectAndCancelPreservesUnrelatedOutbox() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-root")))
            draft.values.title = "Moved title"; draft.values.description = "Changed Markdown"; draft.values.projectID = "ui:project:target"
            let confirmation = try self.review(await model.saveTaskEditor(draft))
            XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true); XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
            self.expectTrue(await model.confirmAction(confirmation.id))
            let row = try XCTUnwrap(model.snapshot?.actionGroups.first), effect = try XCTUnwrap(row.group.preview.effects.first { $0.entityId.rawValue == "ui:task:move-root" })
            XCTAssertEqual(effect.patch?.fields["title"], .string("Moved title")); XCTAssertEqual(effect.patch?.fields["descriptionMarkdown"], .string("Changed Markdown")); XCTAssertEqual(effect.patch?.fields["projectId"], .string("ui:project:target"))
            XCTAssertEqual(row.group.preview.effects.filter { $0.entityId == effect.entityId }.count, 1)
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:move-grand" }?.content.projectId?.rawValue, "ui:project:target")
            self.expectTrue(await model.add(title: "Independent capture", description: "", projectID: nil))
            let outbox = model.snapshot?.outbox
            await model.cancelGroup(row.group.operationId)
            XCTAssertEqual(model.snapshot?.outbox, outbox)
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:move-root" }?.content.title, "Outline release")
            XCTAssertEqual(model.snapshot?.actionGroups.first?.status, .cancelled)
        } }
    }
    func testStructuralOpeningAndConfirmationGuardsPreserveDraftOnChanges() async throws {
        for sqlite in [false, true] {
            try await withModel(sqlite) { model, repo in
                var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-root"))); draft.values.projectID = "ui:project:target"; draft.values.title = "My move draft"
                try await repo.cacheConfirmed([self.higher("ui:task:move-root", title: "New root")]); await model.refresh()
                self.failed(await model.saveTaskEditor(draft)); XCTAssertEqual(draft.values.title, "My move draft"); XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
            }
            try await withModel(sqlite) { model, repo in
                var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-root"))); draft.values.projectID = "ui:project:target"; draft.values.title = "My confirmed draft"
                let confirmation = try self.review(await model.saveTaskEditor(draft))
                try await repo.cacheConfirmed([self.higher("ui:task:move-child", title: "New child")]); await model.refresh()
                self.expectFalse(await model.confirmAction(confirmation.id)); XCTAssertEqual(draft.values.title, "My confirmed draft")
                XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true); XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:move-child" }?.content.title, "New child")
                model.discardAction(confirmation.id)
            }
        }
    }
    func testNestedReorderChangesSiblingRanksOnly() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            let confirmation = try self.unwrap(await model.prepareReorder(self.id("ui:task:move-child"), offset: 1))
            self.expectTrue(await model.confirmAction(confirmation.id))
            let preview = try XCTUnwrap(model.snapshot?.actionGroups.first?.group.preview)
            XCTAssertEqual(Set(preview.effects.map(\.entityId.rawValue)), ["ui:task:move-child", "ui:task:move-child-peer"])
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:move-grand" }?.content.parentId?.rawValue, "ui:task:move-child")
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:move-child" }?.content.parentId?.rawValue, "ui:task:move-root")
        } }
    }
    func testTaskAndProjectDeletionModesAreReversibleAndSessionExplicit() async throws {
        for sqlite in [false, true] { for subtree in [false, true] { try await withModel(sqlite) { model, _ in
            let confirmation = try self.unwrap(await model.prepareTaskDeletion(self.id("ui:task:delete-root"), subtree: subtree))
            XCTAssertGreaterThan(confirmation.sessionCount, 0); self.expectTrue(await model.confirmAction(confirmation.id))
            let row = try XCTUnwrap(model.snapshot?.actionGroups.first)
            XCTAssertFalse(model.tasks.contains { $0.id.rawValue == "ui:task:delete-root" })
            if subtree { XCTAssertFalse(model.tasks.contains { $0.id.rawValue == "ui:task:delete-child" }) }
            else { XCTAssertNil(model.tasks.first { $0.id.rawValue == "ui:task:delete-child" }?.content.parentId) }
            await model.cancelGroup(row.group.operationId); XCTAssertTrue(model.tasks.contains { $0.id.rawValue == "ui:task:delete-root" })
        } } }
        for sqlite in [false, true] { for trash in [false, true] { try await withModel(sqlite) { model, _ in
            let confirmation = try self.unwrap(await model.prepareProjectDeletion(self.id("ui:project:trash"), trash: trash))
            XCTAssertGreaterThan(confirmation.sessionCount, 0); self.expectTrue(await model.confirmAction(confirmation.id))
            XCTAssertFalse(model.taskGroups.contains { $0.projectID?.rawValue == "ui:project:trash" })
            if trash { XCTAssertFalse(model.tasks.contains { $0.id.rawValue == "ui:task:trash" }) }
            else { XCTAssertNil(model.tasks.first { $0.id.rawValue == "ui:task:trash" }?.content.projectId) }
            await model.cancelGroup(try XCTUnwrap(model.snapshot?.actionGroups.first?.group.operationId))
            XCTAssertTrue(model.taskGroups.contains { $0.projectID?.rawValue == "ui:project:trash" })
        } } }
    }
    func testProjectManagementPersistsPaletteAndAllowsOnlyCaptureIntoNewProject() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            var draft = try XCTUnwrap(model.beginProjectEditor(self.id("ui:project:project")))
            draft.title = "Renamed palette"; draft.notes = "**Project notes**"; draft.palette = "indigoIris"
            self.expectTrue(await model.saveProjectEditor(draft))
            XCTAssertEqual(model.taskGroups.first { $0.projectID?.rawValue == "ui:project:project" }?.palette, "indigoIris")
            var new = try XCTUnwrap(model.beginProjectEditor()); new.title = "Pending project"; new.palette = "matcha"
            self.expectTrue(await model.saveProjectEditor(new))
            let pending = try XCTUnwrap(model.snapshot?.projectProjections.first { $0.content.title == "Pending project" })
            XCTAssertNil(pending.confirmedRevision); XCTAssertFalse(try XCTUnwrap(model.projectChoices.first { $0.id == pending.id.rawValue }).enabled)
            var capture = try XCTUnwrap(model.beginTaskEditor(projectID: self.id(pending.id.rawValue))); capture.values.title = "Dependent capture"
            XCTAssertTrue(try XCTUnwrap(model.projectChoices(forCapture: true).first { $0.id == pending.id.rawValue }).enabled)
            self.saved(await model.saveTaskEditor(capture))
            XCTAssertEqual(model.tasks.first { $0.content.title == "Dependent capture" }?.content.projectId, pending.id)
            XCTAssertEqual(model.snapshot?.outbox.count, 3)
        } }
    }
    func testFailedWritePreservesOwnDraftAndPublishesUnrelatedFreshBase() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { _, repo in
            let fault = UIFaultRepository(base: repo, mode: "write-failure", failureRecord: try self.higher("ui:task:completion", title: "Unrelated fresh value"))
            let model = RepositoryWorkspaceModel(repository: fault); await model.refresh()
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit"))); draft.values.title = "Retained editor draft"
            self.failed(await model.saveTaskEditor(draft))
            XCTAssertEqual(draft.values.title, "Retained editor draft")
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:completion" }?.content.title, "Unrelated fresh value")
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:edit" }?.content.title, "Edit candidate")
            XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        } }
    }
    func testCommittedWriteFailedRefreshNeverAllowsDuplicateIdentity() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { _, repo in
            let fault = UIFaultRepository(base: repo, mode: "refresh-failure")
            let model = RepositoryWorkspaceModel(repository: fault); await model.refresh()
            var draft = try XCTUnwrap(model.beginTaskEditor()); draft.values.title = "Durable capture"
            self.saved(await model.saveTaskEditor(draft)); XCTAssertTrue(model.requiresReload)
            self.failed(await model.saveTaskEditor(draft))
            let saved = try await repo.snapshot(); XCTAssertEqual(saved.outbox.count, 1)
            await model.refresh(); XCTAssertFalse(model.requiresReload)
            XCTAssertEqual(model.snapshot?.outbox, saved.outbox)
            XCTAssertTrue(model.tasks.contains { $0.content.title == "Durable capture" })
        } }
    }
    func testDuplicateSubmitAndRefreshShareOneGateAcrossWindowDrafts() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { _, repo in
            let gate = UIFaultRepository(base: repo, mode: "hold")
            let model = RepositoryWorkspaceModel(repository: gate); await model.refresh()
            var firstDraft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit"))); firstDraft.values.title = "First window"
            var secondDraft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit"))); secondDraft.values.title = "Other window draft"
            let first = Task { await model.saveTaskEditor(firstDraft) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !(await gate.started), ContinuousClock.now < deadline { await Task.yield() }
            let started = await gate.started; XCTAssertTrue(started)
            self.failed(await model.saveTaskEditor(firstDraft)); await model.refresh()
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:edit" }?.content.title, "Edit candidate")
            await gate.resume(); self.saved(await first.value)
            self.failed(await model.saveTaskEditor(secondDraft))
            XCTAssertEqual(secondDraft.values.title, "Other window draft"); XCTAssertEqual(model.snapshot?.outbox.count, 1)
        } }
    }
    func testDragEligibilityAndHoverPreparationArePureAndParentScoped() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, _ in
            let before = model.snapshot
            XCTAssertTrue(model.canDragTask(self.id("ui:task:move-root")))
            XCTAssertTrue(model.canDropSibling(self.id("ui:task:move-child"), before: self.id("ui:task:move-child-peer")))
            XCTAssertFalse(model.canDropSibling(self.id("ui:task:move-child"), before: self.id("ui:task:move-root")))
            XCTAssertEqual(model.snapshot, before)
            let invalid = await model.prepareDrop("ui:task:move-child", before: self.id("ui:task:move-root")); XCTAssertNil(invalid)
            let preview = try self.unwrap(await model.prepareDrop("ui:task:move-child-peer", before: self.id("ui:task:move-child")))
            XCTAssertEqual(model.snapshot, before); model.discardAction(preview.id)
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-child"))); draft.values.title = "Pending descendant"
            self.saved(await model.saveTaskEditor(draft))
            XCTAssertFalse(model.canDragTask(self.id("ui:task:move-root")))
        } }
    }
    func testPreviewDisplayRejectsChangedDescendantAndKeepsEditorDraft() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { _, repo in
            let fault = UIFaultRepository(base: repo, mode: "preview-change", failureRecord: try self.higher("ui:task:move-child", title: "Changed during preview"))
            let model = RepositoryWorkspaceModel(repository: fault); await model.refresh()
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-root")))
            draft.values.title = "Retained move draft"; draft.values.projectID = "ui:project:target"
            self.failed(await model.saveTaskEditor(draft))
            XCTAssertEqual(draft.values.title, "Retained move draft")
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:move-child" }?.content.title, "Changed during preview")
            XCTAssertNotNil(model.errorMessage); XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
            XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        } }
    }
    func testPreviewReadSharesCommandGateAndPublishesVerifiedFreshNames() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { _, repo in
            let gate = UIFaultRepository(base: repo, mode: "preview-hold")
            let model = RepositoryWorkspaceModel(repository: gate); await model.refresh()
            let preparing = Task { await model.prepareTaskDeletion(self.id("ui:task:delete-root"), subtree: false) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !(await gate.started), ContinuousClock.now < deadline { await Task.yield() }
            let started = await gate.started; XCTAssertTrue(started)
            self.expectFalse(await model.add(title: "Blocked concurrent command", description: "", projectID: nil))
            try await repo.cacheConfirmed([self.higher("ui:task:completion", title: "Unrelated newer base")])
            await model.refresh(); await gate.resume()
            let preview = try self.unwrap(await preparing.value)
            XCTAssertTrue(preview.effects.contains { $0.contains("Delete candidate") })
            XCTAssertEqual(model.tasks.first { $0.id.rawValue == "ui:task:completion" }?.content.title, "Unrelated newer base")
            XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
            self.expectTrue(await model.add(title: "Later command", description: "", projectID: nil))
            XCTAssertTrue(model.tasks.contains { $0.content.title == "Later command" })
            model.discardAction(preview.id)
        } }
    }
    func testOversizedOwnerPreviewExplainsBoundWithoutWriting() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, repo in
            let seed = try XCTUnwrap(SyntheticWorkspaceSeed.taskUIRecords().first { $0.metadata.id.rawValue == "ui:task:trash" })
            guard case let .task(task) = seed else { throw RepositoryError.missingReference }
            let template = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(task))
            let added = try (0..<100).map { index -> DomainRecord in
                var json = template
                json["id"] = .string("ui:task:bulk:\(index)"); json["title"] = .string("Bulk fixture \(index)")
                json["parentId"] = .null; json["sortKey"] = .string(String(format: "%04d", index))
                return .task(try JSONDecoder().decode(TaskRecord.self, from: JSONEncoder().encode(json)))
            }
            try await repo.cacheConfirmed(added); await model.refresh()
            let before = try await repo.snapshot()
            let preview = await model.prepareProjectDeletion(self.id("ui:project:trash"), trash: true)
            XCTAssertNil(preview); XCTAssertTrue(model.errorMessage?.contains("more than 100 records") == true)
            let after = try await repo.snapshot(); XCTAssertEqual(after, before)
        } }
    }
    func testActionInspectionRetainsImmutableProposalAndShowsFreshRawBaseAfterConflict() async throws {
        for sqlite in [false, true] { try await withModel(sqlite) { model, repo in
            var draft = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-root")))
            draft.values.title = "Preserved proposed title"; draft.values.description = "**Preserved Markdown**"; draft.values.projectID = "ui:project:target"
            let confirmation = try self.review(await model.saveTaskEditor(draft))
            self.expectTrue(await model.confirmAction(confirmation.id))
            let original = try XCTUnwrap(model.snapshot?.actionGroups.first)
            try await repo.cacheConfirmed([self.higher("ui:task:move-child", title: "Fresh current child")]); await model.refresh()
            let row = try XCTUnwrap(model.snapshot?.actionGroups.first); XCTAssertEqual(row.status, .conflict)
            let before = try await repo.snapshot()
            let inspection = try XCTUnwrap(model.actionInspection(row))
            XCTAssertEqual(inspection.immutablePayload, String(decoding: original.group.payloadBytes, as: UTF8.self))
            let root = try XCTUnwrap(inspection.records.first { $0.id.rawValue == "ui:task:move-root" })
            XCTAssertTrue(root.proposedPatch.contains("Preserved proposed title")); XCTAssertTrue(root.proposedPatch.contains("**Preserved Markdown**"))
            XCTAssertTrue(root.currentBase.contains("Outline release")); XCTAssertFalse(root.currentBase.contains("Preserved proposed title"))
            XCTAssertEqual(root.capturedConfirmedRevision, 1); XCTAssertEqual(root.capturedLocalVersion, 1)
            let child = try XCTUnwrap(inspection.records.first { $0.id.rawValue == "ui:task:move-child" })
            XCTAssertTrue(child.currentBase.contains("Fresh current child")); XCTAssertEqual(child.capturedConfirmedRevision, 1)
            let after = try await repo.snapshot(); XCTAssertEqual(after, before)
            await model.cancelGroup(row.group.operationId)
            XCTAssertEqual(model.actionInspection(try XCTUnwrap(model.snapshot?.actionGroups.first))?.immutablePayload, inspection.immutablePayload)
            let deletion = try self.unwrap(await model.prepareTaskDeletion(self.id("ui:task:delete-root"), subtree: false))
            self.expectTrue(await model.confirmAction(deletion.id))
            let hidden = try XCTUnwrap(model.snapshot?.actionGroups.first { $0.status == .pendingLocal })
            XCTAssertFalse(model.tasks.contains { $0.id.rawValue == "ui:task:delete-root" })
            let hiddenInspection = try XCTUnwrap(model.actionInspection(hidden)?.records.first { $0.id.rawValue == "ui:task:delete-root" })
            XCTAssertTrue(hiddenInspection.currentBase.contains("Delete candidate")); XCTAssertTrue(hiddenInspection.effect.contains("local hide"))
        } }
    }
    func testPendingProjectAndParentReferencesDisableRowsEditorsAndCompletionOnlyWhereRelevant() async throws {
        for sqlite in [false, true] { for projectReference in [false, true] { try await withModel(sqlite) { model, repo in
            let affected = projectReference ? "ui:task:move-root" : "ui:task:move-grand"
            if projectReference {
                var project = try XCTUnwrap(model.beginProjectEditor(self.id("ui:project:move")))
                project.title = "Pending project rename"; project.palette = "matcha"
                self.expectTrue(await model.saveProjectEditor(project))
            } else {
                var parent = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:move-child")))
                parent.values.title = "Pending parent title"; self.saved(await model.saveTaskEditor(parent))
            }
            let row = try XCTUnwrap(model.taskRows.first { $0.id.rawValue == affected })
            XCTAssertTrue(row.blockedReason?.contains(projectReference ? "Project reference" : "Parent task") == true)
            var blocked = try XCTUnwrap(model.beginTaskEditor(self.id(affected)))
            XCTAssertNotNil(blocked.readOnlyReason); blocked.values.title = "Must stay unsaved"
            let before = try await repo.snapshot()
            self.failed(await model.saveTaskEditor(blocked)); self.expectFalse(await model.toggle(try DomainID(affected)))
            let after = try await repo.snapshot(); XCTAssertEqual(after, before)
            if !projectReference { XCTAssertNil(model.beginTaskEditor(self.id("ui:task:move-root"))?.readOnlyReason) }
            var independent = try XCTUnwrap(model.beginTaskEditor(self.id("ui:task:edit")))
            XCTAssertNil(independent.readOnlyReason); independent.values.title = "Independent task remains editable"
            self.saved(await model.saveTaskEditor(independent)); XCTAssertEqual(model.snapshot?.outbox.count, 2)
        } } }
    }
    func testDefaultSeedAndDebugFixtureFlagRemainIsolatedAndFailClosed() throws {
        XCTAssertEqual(try SyntheticWorkspaceSeed.records().count, 6)
        let args = ["Next", "--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", "ui-test", "--next-v2-synthetic-ui-fixtures"]
        XCTAssertEqual(RepositoryLaunchRoute.select(arguments: args, environment: [:]), .synthetic(.init(runID: "ui-test", reset: false, uiFixtures: true)))
        for invalid in [args + ["--next-v2-synthetic-fail-next-write", "--next-v2-synthetic-fail-next-write"], ["Next", "--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", "fail", "--next-v2-synthetic-fail-next-write"], args + ["--next-v2-synthetic-ui-fixtures"], ["Next", "--next-v2-synthetic-ui-fixtures"], args.map { $0 == "ui-test" ? "../vault" : $0 }] {
            guard case .invalid = RepositoryLaunchRoute.select(arguments: invalid, environment: [:]) else { XCTFail("Expected closed route"); continue }
        }
        XCTAssertEqual(PaperTheme.isolatedLocationTheme(for: .synthetic(.init(runID: "theme", reset: false))), .cupertino)
        XCTAssertNil(PaperTheme.isolatedLocationTheme(for: .normal))
    }
}


private actor UIFaultRepository: TaskUIActionRepository, RepositoryTestForwarding {
    var underlying: any TaskRepository { base }
    let base: any TaskUIActionRepository
    let mode: String
    let failureRecord: DomainRecord?
    var started = false
    private var failNextRead = false
    private var continuation: CheckedContinuation<Void, Never>?
    init(base: any TaskUIActionRepository, mode: String, failureRecord: DomainRecord? = nil) { self.base = base; self.mode = mode; self.failureRecord = failureRecord }
    func snapshot() async throws -> RepositorySnapshot {
        if failNextRead { failNextRead = false; throw CocoaError(.fileReadUnknown) }
        return try await base.snapshot()
    }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    private func beforeWrite() async throws {
        if mode == "write-failure" { if let failureRecord { try await base.cacheConfirmed([failureRecord]) }; throw CocoaError(.fileWriteOutOfSpace) }
        if mode == "hold" && !started { await withCheckedContinuation { continuation = $0; started = true } }
    }
    func resume() { continuation?.resume(); continuation = nil }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem {
        try await beforeWrite(); let item = try await base.stage(request, entryId: entryId, createdAt: createdAt)
        if mode == "refresh-failure" { failNextRead = true }; return item
    }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant, guarding guardValue: TaskUIWriteGuard) async throws -> OutboxItem {
        try await beforeWrite(); let item = try await base.stage(request, entryId: entryId, createdAt: createdAt, guarding: guardValue)
        if mode == "refresh-failure" { failNextRead = true }; return item
    }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
    func preview(_ action: TaskUIAction) async throws -> TaskUIActionPreview {
        let result = try await base.preview(action)
        if mode == "preview-change" && !started {
            started = true
            if let failureRecord { try await base.cacheConfirmed([failureRecord]) }
        }
        if mode == "preview-hold" && !started { await withCheckedContinuation { continuation = $0; started = true } }
        return result
    }
    func commit(_ preview: TaskUIActionPreview, operationId: LocalTaskOperationID) async throws -> TaskUIActionJournal {
        try await beforeWrite(); let item = try await base.commit(preview, operationId: operationId)
        if mode == "refresh-failure" { failNextRead = true }; return item
    }
    func inspect(_ operationId: LocalTaskOperationID?) async throws -> [TaskUIActionJournal] { try await base.inspect(operationId) }
    func cancel(_ operationId: LocalTaskOperationID) async throws -> TaskUIActionJournal { try await base.cancel(operationId) }
}
