import XCTest
@testable import Next

@MainActor
final class TaskMutationServiceTests: XCTestCase {
    func testExplicitCompletionSetterReopensWithoutToggleInference() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let stableID = "d01f2cbc-251e-400d-b99c-296a70c7d590"
        let completedTask = try makeTask(
            rawLine: "- [x] Reopen me [status: completed] <!-- id: \(stableID) -->",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [completedTask], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: NoopVaultFilePresenterManager()
        )
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [completedTask], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.setTaskCompletion(completedTask, isCompleted: false)
        await waitUntil {
            await worker.mutations.count == 1
        }

        let mutations = await worker.mutations
        let persistedLine = try XCTUnwrap(mutations.first?.updatedLine)
        XCTAssertTrue(persistedLine.contains("- [ ] Reopen me"))
        XCTAssertTrue(persistedLine.contains("[status: active]"))
    }

    func testToggleResolvesLiveStoreTaskInsteadOfCapturedSnapshot() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let stableID = "e01f2cbc-251e-400d-b99c-296a70c7d590"
        let staleActiveTask = try makeTask(
            rawLine: "- [ ] Investor demo [status: active] <!-- id: \(stableID) -->",
            fileURL: generalTasksURL
        )
        let liveCompletedTask = try makeTask(
            rawLine: "- [x] Investor demo [status: completed] <!-- id: \(stableID) -->",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [liveCompletedTask], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: NoopVaultFilePresenterManager()
        )
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(
            tasks: [liveCompletedTask],
            routes: [],
            generalTasksURL: generalTasksURL
        )
        let service = TaskMutationService(state: store, worker: worker)

        service.toggleTaskCompletion(staleActiveTask)
        await waitUntil {
            await worker.mutations.count == 1
        }

        let mutations = await worker.mutations
        let persistedLine = try XCTUnwrap(mutations.first?.updatedLine)
        XCTAssertTrue(persistedLine.contains("- [ ] Investor demo"))
        XCTAssertTrue(persistedLine.contains("[status: active]"))
        XCTAssertFalse(store.task(for: stableID)?.isCompleted ?? true)
    }

    func testSchedulingCompletedTaskUnchecksCheckboxAndPersistsScheduledStatus() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [x] Investor demo [status: completed] <!-- id: e01f2cbc-251e-400d-b99c-296a70c7d590 -->",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: NoopVaultFilePresenterManager()
        )
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.scheduleTask(task, on: "2026-07-29", timeWindow: "11:30-12:30")
        await waitUntil {
            await worker.mutations.count == 1
        }

        let mutations = await worker.mutations
        let persistedLine = try XCTUnwrap(mutations.first?.updatedLine)
        XCTAssertTrue(persistedLine.contains("- [ ] Investor demo"))
        XCTAssertTrue(persistedLine.contains("[status: scheduled]"))
        XCTAssertFalse(store.task(for: task.id)?.isCompleted ?? true)
        XCTAssertEqual(store.task(for: task.id)?.effectiveStatus, .scheduled)
    }

    func testValidatedCompletionPersistsFlexibleCheckboxAndUncompletionToDisk() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let initialLine = "\t-  [ ] Flexible task [status: active]   "
        try (initialLine + "\n").write(to: generalTasksURL, atomically: true, encoding: .utf8)

        let modificationDate = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: generalTasksURL.path)[.modificationDate] as? Date
        )
        let parser = MarkdownTaskParser()
        let writer = VaultWriter()
        let completedLineToPersist = try parser.settingCompletion(true, in: initialLine)
        let completionResult = try writer.replaceLine(
            ConflictSafeLineMutation(
                fileURL: generalTasksURL,
                lineNumber: 0,
                expectedLineHash: initialLine.sha256Digest,
                expectedModificationDate: modificationDate,
                updatedLine: completedLineToPersist
            )
        )
        XCTAssertEqual(completionResult, .success)

        let completedLine = try String(contentsOf: generalTasksURL, encoding: .utf8)
            .components(separatedBy: .newlines)[0]
        XCTAssertTrue(completedLine.hasPrefix("\t-  [x]"), "Persisted: \(String(reflecting: completedLine))")
        XCTAssertTrue(completedLine.contains("[status: completed]"), "Persisted: \(String(reflecting: completedLine))")
        XCTAssertTrue(completedLine.hasSuffix("   "), "Persisted: \(String(reflecting: completedLine))")
        let completedTask = try XCTUnwrap(parser.parseTaskLine(
            rawLine: completedLine,
            fileURL: generalTasksURL,
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        XCTAssertEqual(completedTask.effectiveStatus, .completed)

        let completedModificationDate = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: generalTasksURL.path)[.modificationDate] as? Date
        )
        let activeLineToPersist = try parser.settingCompletion(false, in: completedLine)
        let uncompletionResult = try writer.replaceLine(
            ConflictSafeLineMutation(
                fileURL: generalTasksURL,
                lineNumber: 0,
                expectedLineHash: completedLine.sha256Digest,
                expectedModificationDate: completedModificationDate,
                updatedLine: activeLineToPersist
            )
        )
        XCTAssertEqual(uncompletionResult, .success)

        let activeLine = try String(contentsOf: generalTasksURL, encoding: .utf8)
            .components(separatedBy: .newlines)[0]
        XCTAssertTrue(activeLine.hasPrefix("\t-  [ ]"), "Persisted: \(String(reflecting: activeLine))")
        XCTAssertTrue(activeLine.contains("[status: active]"), "Persisted: \(String(reflecting: activeLine))")
        XCTAssertTrue(activeLine.hasSuffix("   "), "Persisted: \(String(reflecting: activeLine))")
        let activeTask = try XCTUnwrap(parser.parseTaskLine(
            rawLine: activeLine,
            fileURL: generalTasksURL,
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        XCTAssertEqual(activeTask.effectiveStatus, .active)
    }

    func testBatchCompletionAbortsBeforeMutationWhenCheckboxIsMalformed() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Valid task [status: active]",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: NoopVaultFilePresenterManager()
        )
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)
        let malformedRequest = BatchTaskMutationRequest(
            task: task,
            updatedLine: "Valid task [status: active]",
            isCompletedCheckbox: true,
            explicitStatus: .completed,
            effectiveStatus: .completed,
            scheduledDate: nil,
            scheduledTimeWindow: nil,
            scheduledTimeBlock: nil,
            rolledCount: nil,
            isRolled: false
        )

        do {
            _ = try await service.applyBatchAndWait([malformedRequest])
            XCTFail("Expected malformed checkbox completion to fail")
        } catch {
            XCTAssertEqual(error as? MarkdownCheckboxMutationError, .checkboxNotFound)
        }

        let persistedMutations = await worker.mutations
        XCTAssertEqual(persistedMutations.count, 0)
        XCTAssertEqual(store.task(for: task.id)?.effectiveStatus, .active)
        XCTAssertEqual(store.task(for: task.id)?.rawLine, task.rawLine)
    }

    func testBatchReschedulingCompletedTaskUnchecksWithoutLosingScheduledStatus() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "-  [x] Reschedule me [status: completed]",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            filePresenterManager: NoopVaultFilePresenterManager()
        )
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)
        let request = BatchTaskMutationRequest(
            task: task,
            updatedLine: "-  [x] Reschedule me [status: scheduled] [date: 2026-08-02]",
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: "2026-08-02",
            scheduledTimeWindow: nil,
            scheduledTimeBlock: nil,
            rolledCount: nil,
            isRolled: false
        )

        let result = try await service.applyBatchAndWait([request])
        XCTAssertEqual(result, .success)

        let mutations = await worker.mutations
        let persistedLine = try XCTUnwrap(mutations.first?.updatedLine)
        XCTAssertTrue(persistedLine.hasPrefix("-  [ ]"), "Persisted: \(persistedLine)")
        XCTAssertTrue(persistedLine.contains("[status: scheduled]"), "Persisted: \(persistedLine)")
        XCTAssertFalse(persistedLine.contains("[status: active]"), "Persisted: \(persistedLine)")
        XCTAssertEqual(store.task(for: task.id)?.effectiveStatus, .scheduled)
        XCTAssertFalse(store.task(for: task.id)?.isCompletedCheckbox ?? true)
    }

    func testPriorityAndEstimateMutationsPersistCanonicalTokens() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Prepare launch [status: active]",
            fileURL: generalTasksURL
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.setPriority(task, priority: .p2)
        await waitUntil { await worker.mutations.count == 1 }

        let priorityMutations = await worker.mutations
        XCTAssertEqual(priorityMutations.count, 1)
        let priorityMutation = try XCTUnwrap(priorityMutations.last)
        XCTAssertTrue(priorityMutation.updatedLine.contains("[priority: P2]"))
        XCTAssertEqual(store.task(for: task.id)?.priority, .p2)

        let priorityTask = try XCTUnwrap(store.task(for: task.id))
        service.setEstimate(priorityTask, estimate: 8_100)
        await waitUntil { await worker.mutations.count == 2 }

        let estimateMutations = await worker.mutations
        XCTAssertEqual(estimateMutations.count, 2)
        let estimateMutation = try XCTUnwrap(estimateMutations.last)
        XCTAssertTrue(estimateMutation.updatedLine.contains("[priority: P2]"))
        XCTAssertTrue(estimateMutation.updatedLine.contains("[estimate: 2h15m]"))
        XCTAssertEqual(store.task(for: task.id)?.estimate, 8_100)
    }

    func testMultiProjectBatchUsesOneWorkerTransaction() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let projectsURL = rootURL.appendingPathComponent("01_Projects", isDirectory: true)
        let launchTasksURL = projectsURL.appendingPathComponent("Launch.tasks.md")
        let gardenTasksURL = projectsURL.appendingPathComponent("Garden.tasks.md")
        let routes = [
            ProjectVaultRoute(title: "Launch", noteURL: nil, tasksURL: launchTasksURL),
            ProjectVaultRoute(title: "Garden", noteURL: nil, tasksURL: gardenTasksURL)
        ]
        let worker = FakeVaultWorker(tasks: [], routes: routes, generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [], routes: routes, generalTasksURL: generalTasksURL)

        try await store.injectApprovedTasks(
            [
                "Launch": [
                    "- [ ] Review design [status: active]",
                    "- [ ] Send update [status: active]"
                ],
                "Garden": [
                    "- [ ] Order soil [status: active]"
                ]
            ]
        )

        let callCount = await worker.batchAppendCallCount
        let appends = await worker.batchAppends
        XCTAssertEqual(callCount, 1)
        XCTAssertEqual(appends.count, 1)
        XCTAssertEqual(Set(appends[0].map(\.fileURL)), Set([launchTasksURL, gardenTasksURL]))
        XCTAssertTrue(try String(contentsOf: launchTasksURL, encoding: .utf8).contains("Review design"))
        XCTAssertTrue(try String(contentsOf: launchTasksURL, encoding: .utf8).contains("Send update"))
        XCTAssertTrue(try String(contentsOf: gardenTasksURL, encoding: .utf8).contains("Order soil"))
    }

    func testBatchFailurePropagatesWithoutReportingSuccess() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let projectsURL = rootURL.appendingPathComponent("01_Projects", isDirectory: true)
        let launchTasksURL = projectsURL.appendingPathComponent("Launch.tasks.md")
        let routes = [ProjectVaultRoute(title: "Launch", noteURL: nil, tasksURL: launchTasksURL)]
        let worker = FakeVaultWorker(
            tasks: [],
            routes: routes,
            generalTasksURL: generalTasksURL,
            mode: .throwError
        )
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [], routes: routes, generalTasksURL: generalTasksURL)

        do {
            try await store.injectApprovedTasks(
                ["Launch": ["- [ ] New task [status: active]"]]
            )
            XCTFail("Expected batch injection to fail")
        } catch {
            XCTAssertEqual(error as? CocoaError, CocoaError(.fileWriteOutOfSpace))
        }

        let batchAppendCallCount = await worker.batchAppendCallCount
        XCTAssertEqual(batchAppendCallCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: launchTasksURL.path))
    }

    func testApplyBatchUpdatesMultipleTasksAtomically() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalTasksURL = rootURL.appendingPathComponent("General.tasks.md")
        let task1 = try makeTask(rawLine: "- [ ] Task 1 [status: active]", fileURL: generalTasksURL, lineNumber: 1)
        let task2 = try makeTask(rawLine: "- [ ] Task 2 [status: active]", fileURL: generalTasksURL, lineNumber: 2)
        let worker = FakeVaultWorker(tasks: [task1, task2], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task1, task2], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        let req1 = BatchTaskMutationRequest(
            task: task1,
            updatedLine: "- [ ] Task 1 [status: scheduled] [date: 2026-08-01] [time: 09:00-10:00]",
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: "2026-08-01",
            scheduledTimeWindow: "09:00-10:00",
            scheduledTimeBlock: TimeIntervalBlock(rawValue: "09:00-10:00"),
            rolledCount: nil,
            isRolled: false
        )
        let req2 = BatchTaskMutationRequest(
            task: task2,
            updatedLine: "- [ ] Task 2 [status: scheduled] [date: 2026-08-01] [time: 10:00-11:00]",
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: "2026-08-01",
            scheduledTimeWindow: "10:00-11:00",
            scheduledTimeBlock: TimeIntervalBlock(rawValue: "10:00-11:00"),
            rolledCount: nil,
            isRolled: false
        )

        service.applyBatch([req1, req2])
        await waitUntil {
            await worker.mutations.count == 2
                && store.task(for: task1.id)?.scheduledDate == "2026-08-01"
                && store.task(for: task2.id)?.scheduledDate == "2026-08-01"
        }

        let mutations = await worker.mutations
        XCTAssertEqual(mutations.count, 2)
        XCTAssertEqual(store.task(for: task1.id)?.scheduledDate, "2026-08-01")
        XCTAssertEqual(store.task(for: task2.id)?.scheduledDate, "2026-08-01")
    }

    private func waitUntil(
        timeout: TimeInterval = 3,
        condition: @escaping @MainActor () async -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func testMoveTaskMovesEntireSubtreeThroughOneTransaction() async throws {
        let rootURL = try makeTemporaryDirectory()
        let generalURL = rootURL.appendingPathComponent("General.tasks.md")
        let projectsURL = rootURL.appendingPathComponent("01_Projects", isDirectory: true)
        let launchURL = projectsURL.appendingPathComponent("Launch.tasks.md")
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)

        let parentID = "11111111-1111-1111-1111-111111111111"
        let childID = "22222222-2222-2222-2222-222222222222"
        let stayID = "33333333-3333-3333-3333-333333333333"
        let parentLine = "- [ ] Parent [status: active] <!-- id: \(parentID) -->"
        let childLine = "  - [ ] Child [status: active] <!-- id: \(childID) -->"
        let stayLine = "- [ ] Stay [status: active] <!-- id: \(stayID) -->"
        try [parentLine, childLine, stayLine]
            .joined(separator: "\n")
            .appending("\n")
            .write(to: generalURL, atomically: true, encoding: .utf8)
        try "- [ ] Existing [status: active] <!-- id: 44444444-4444-4444-4444-444444444444 -->\n"
            .write(to: launchURL, atomically: true, encoding: .utf8)

        let parsedTasks = try TaskHierarchyBuilder.link([
            makeTask(rawLine: parentLine, fileURL: generalURL, lineNumber: 0),
            makeTask(rawLine: childLine, fileURL: generalURL, lineNumber: 1),
            makeTask(rawLine: stayLine, fileURL: generalURL, lineNumber: 2)
        ])
        let parent = try XCTUnwrap(parsedTasks.first { $0.stableID == parentID })
        XCTAssertEqual(parent.subtaskIDs, [childID])

        let route = ProjectVaultRoute(title: "Launch", noteURL: nil, tasksURL: launchURL)
        let worker = BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(rootURL)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: PassthroughFileCoordinator()
        )
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: parsedTasks, routes: [route], generalTasksURL: generalURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.moveTask(parent, toProject: "Launch")
        await waitForAsyncStoreWork()

        let sourceContents = try String(contentsOf: generalURL, encoding: .utf8)
        let destinationContents = try String(contentsOf: launchURL, encoding: .utf8)
        XCTAssertFalse(sourceContents.contains(parentID))
        XCTAssertFalse(sourceContents.contains(childID))
        XCTAssertTrue(sourceContents.contains(stayID))
        XCTAssertEqual(destinationContents.components(separatedBy: parentID).count - 1, 1)
        XCTAssertEqual(destinationContents.components(separatedBy: childID).count - 1, 1)
        XCTAssertTrue(destinationContents.contains("\n  - [ ] Child"))
    }

    func testCompletingDailyTaskSpawnsNextInstanceForTomorrow() async throws {
        let tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Daily workout [status: active] [date: 2026-08-01] [repeat: daily]",
            fileURL: generalTasksURL,
            lineNumber: 1
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: generalTasksURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: generalTasksURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.completeTask(task)
        await waitForAsyncStoreWork()

        let appends = await worker.batchAppends
        XCTAssertEqual(appends.count, 1)
        let firstAppend = try XCTUnwrap(appends.first)
        let newLines = firstAppend.map(\.lines).flatMap { $0 }
        XCTAssertTrue(newLines.contains { line in
            line.contains("Daily workout") && line.contains("[date: 2026-08-02]") && line.contains("[repeat: daily]")
        })
        let mutations = await worker.mutations
        XCTAssertEqual(mutations.count, 1)
        let firstMutation = try XCTUnwrap(mutations.first)
        XCTAssertTrue(firstMutation.updatedLine.contains("[completed-at:"))
        XCTAssertTrue(firstMutation.updatedLine.contains("- [x]"))
        XCTAssertTrue(try XCTUnwrap(newLines.first).contains("<!-- id:"))
    }

    func testReorderingParentMovesItsEntireSubtreeInOneTransaction() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let parser = MarkdownTaskParser()
        let lines = [
            "- [ ] Parent <!-- id: parent -->",
            "  - [ ] Child <!-- id: child -->",
            "    - [ ] Grandchild <!-- id: grandchild -->",
            "- [ ] Sibling <!-- id: sibling -->"
        ]
        let parsed = try lines.enumerated().map { index, line in
            try XCTUnwrap(parser.parseTaskLine(
                rawLine: line, fileURL: fileURL, lineNumber: index,
                fileModificationDate: Date(timeIntervalSince1970: 1),
                projectTitle: "General", isGeneralTask: true
            ))
        }
        let tasks = TaskHierarchyBuilder.link(parsed)
        let worker = FakeVaultWorker(tasks: tasks, generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: tasks, routes: [], generalTasksURL: fileURL)
        let service = TaskMutationService(state: store, worker: worker)
        let group = try XCTUnwrap(store.projectTaskGroups.first)

        service.reorderTasks(in: group, fromOffsets: IndexSet(integer: 0), toOffset: group.tasks.count)
        await waitForAsyncStoreWork()

        let mutations = await worker.mutations.sorted { $0.lineNumber < $1.lineNumber }
        XCTAssertEqual(mutations.count, 4)
        XCTAssertTrue(mutations[0].updatedLine.contains("Sibling"))
        XCTAssertTrue(mutations[1].updatedLine.hasPrefix("- [ ] Parent"))
        XCTAssertTrue(mutations[2].updatedLine.hasPrefix("  - [ ] Child"))
        XCTAssertTrue(mutations[3].updatedLine.hasPrefix("    - [ ] Grandchild"))
    }

    func testRecurringSpawnPreservesMetadataButCreatesNewIdentity() async throws {
        let rootURL = try makeTemporaryDirectory()
        let fileURL = rootURL.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Weekly review #work [status: scheduled] [date: 2026-08-03] [time: 09:00-10:00] [priority: P1] [estimate: 2h] [deadline: 2026-08-10] [timezone: America/New_York] [repeat: weekly] [repeat-anchor: scheduled] <!-- id: original --> ^review",
            fileURL: fileURL,
            lineNumber: 0
        )
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: rootURL)
        store.applyVaultSnapshot(tasks: [task], routes: [], generalTasksURL: fileURL)
        let service = TaskMutationService(state: store, worker: worker)

        service.completeTask(task)
        try await Task.sleep(nanoseconds: 750_000_000)

        let batchAppends = await worker.batchAppends
        let spawned = try XCTUnwrap(batchAppends.first?.first?.lines.first)
        XCTAssertTrue(spawned.contains("[date: 2026-08-10]"))
        XCTAssertTrue(spawned.contains("[priority: P1]"))
        XCTAssertTrue(spawned.contains("[estimate: 2h]"))
        XCTAssertTrue(spawned.contains("[deadline: 2026-08-10]"))
        XCTAssertTrue(spawned.contains("[timezone: America/New_York]"))
        XCTAssertTrue(spawned.contains("[repeat-anchor: scheduled]"))
        XCTAssertTrue(spawned.contains("#work"))
        XCTAssertFalse(spawned.contains("id: original"))
        XCTAssertFalse(spawned.contains("^review"))
        XCTAssertFalse(spawned.contains("completed-at"))
    }
}
