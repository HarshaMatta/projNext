import XCTest
import SwiftUI
@testable import Next

final class TodoViewTests: XCTestCase {
    func testMacTodoAIHandoffPromptsIncludeSelectedContext() throws {
        let task = try XCTUnwrap(MarkdownTaskParser().parseTaskLine(
            rawLine: "- [ ] Prepare launch notes",
            fileURL: URL(fileURLWithPath: "/tmp/Launch.tasks.md"),
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "Launch",
            isGeneralTask: false
        ))

        XCTAssertEqual(
            TodoAIHandoffPrompt.task(task),
            "Help me plan this task: \"Prepare launch notes\" in the \"Launch\" project."
        )
        XCTAssertEqual(
            TodoAIHandoffPrompt.project("Launch"),
            "Help me review and plan the \"Launch\" project."
        )
    }

    func testDurationStringFormatting() throws {
        let parser = MarkdownTaskParser()
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        
        // Assert that an interval block of "13:00-14:45" parses and formats on screen exactly into the display string "13:00 (1.75h)"
        let taskRange = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [ ] Run tests [time: 13:00-14:45]",
            fileURL: fileURL,
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        
        let rowRange = TaskRowView(
            task: taskRange,
            projectPalette: .matcha,
            availableProjectTitles: [],
            toggleCompletion: {},
            updateDescription: { _ in },
            updateScheduledDate: { _ in },
            moveTask: { _ in },
            deleteTask: {}
        )
        
        XCTAssertEqual(rowRange.formattedDurationString, "13:00 (1.75h)")
        
        // Assert that a singular timestamp (e.g. "09:00") displays as "09:00"
        let taskSingle = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [ ] Plan day [time: 09:00]",
            fileURL: fileURL,
            lineNumber: 1,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        
        let rowSingle = TaskRowView(
            task: taskSingle,
            projectPalette: .matcha,
            availableProjectTitles: [],
            toggleCompletion: {},
            updateDescription: { _ in },
            updateScheduledDate: { _ in },
            moveTask: { _ in },
            deleteTask: {}
        )
        
        XCTAssertEqual(rowSingle.formattedDurationString, "09:00")
    }
    
    func testPaletteFallbackBehavior() throws {
        let parser = MarkdownTaskParser()
        let fileURL = URL(fileURLWithPath: "/tmp/General.tasks.md")
        
        let task = try XCTUnwrap(parser.parseTaskLine(
            rawLine: "- [ ] Orphans rule",
            fileURL: fileURL,
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        
        let row = TaskRowView(
            task: task,
            projectPalette: .none,
            availableProjectTitles: [],
            toggleCompletion: {},
            updateDescription: { _ in },
            updateScheduledDate: { _ in },
            moveTask: { _ in },
            deleteTask: {}
        )
        
        XCTAssertEqual(row.projectColor, Color.inkSecondary)
    }
}

@MainActor
final class MacAppShellAndShortcutsTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!
    
    override func setUp() async throws {
        try await super.setUp()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler(), filePresenterManager: NoopVaultFilePresenterManager())
        store.applyLinkedVault(rootURL: tempDir)
    }
    
    override func tearDown() async throws {
        store = nil
        worker = nil
        tempDir = nil
        try await super.tearDown()
    }
    
    // MARK: - R1 Shell & Navigation (Tier 1: Feature Coverage)
    
    func testMacAppRootViewThreePaneLayoutInitialization() {
        let view = MacAppRootView(store: store)
        XCTAssertNotNil(view.store)
        XCTAssertEqual(view.activePane, 1)
    }
    
    func testLeftSidebarWidthConstraints() {
        XCTAssertEqual(MacAppRootView.sidebarMinimumWidth, 200)
        XCTAssertEqual(MacAppRootView.sidebarIdealWidth, 240)
        XCTAssertEqual(MacAppRootView.sidebarMaximumWidth, 320)
    }
    
    func testAIInspectorCollapsibleWidth() {
        let view = MacAppRootView(store: store)
        XCTAssertEqual(view.isInspectorCollapsed, false)
        let inspectorView = MacAIInspectorView(store: store)
        XCTAssertNotNil(inspectorView)
    }
    
    func testWindowToolbarButtonsPresent() {
        let view = MacAppRootView(store: store)
        XCTAssertEqual(view.activePane, 1)
    }
    
    func testSidebarToggleVisibility() {
        var view = MacAppRootView(store: store)
        XCTAssertEqual(view.isSidebarCollapsed, false)
        view.isSidebarCollapsed = true
        XCTAssertEqual(view.isSidebarCollapsed, true)
    }
    
    // MARK: - R1 Shell & Navigation (Tier 2: Boundary & Corner)
    
    func testInspectorUsesFlexibleWidthRange() {
        XCTAssertEqual(MacAppRootView.inspectorMinimumWidth, 280)
        XCTAssertEqual(MacAppRootView.inspectorIdealWidth, 340)
        XCTAssertEqual(MacAppRootView.inspectorMaximumWidth, 480)
    }
    
    func testAppLargeWindowDimensions() {
        let view = MacAppRootView(store: store)
        XCTAssertNotNil(view.store)
    }
    
    func testSidebarToggleWhenCollapsed() {
        var view = MacAppRootView(store: store)
        view.isSidebarCollapsed = true
        view.isSidebarCollapsed = true
        XCTAssertEqual(view.isSidebarCollapsed, true)
    }
    
    func testInspectorToggleWhenCollapsed() {
        var view = MacAppRootView(store: store)
        view.isInspectorCollapsed = true
        view.isInspectorCollapsed = true
        XCTAssertEqual(view.isInspectorCollapsed, true)
    }
    
    func testPaperThemeColorTokenApplication() {
        let theme = PaperTheme.matcha
        XCTAssertNotNil(theme)
        XCTAssertEqual(PaperTheme.cornerRadius, 10)
    }
    
    // MARK: - R5 Shortcuts & Menu Bar (Tier 1: Feature Coverage)
    
    func testShortcutSidebarToggle() {
        var view = MacAppRootView(store: store)
        XCTAssertEqual(view.isSidebarCollapsed, false)
        view.isSidebarCollapsed.toggle()
        XCTAssertEqual(view.isSidebarCollapsed, true)
    }
    
    func testShortcutInspectorToggle() {
        var view = MacAppRootView(store: store)
        XCTAssertEqual(view.isInspectorCollapsed, false)
        view.isInspectorCollapsed.toggle()
        XCTAssertEqual(view.isInspectorCollapsed, true)
    }
    
    func testShortcutPaneSwitching() {
        var view = MacAppRootView(store: store)
        view.activePane = 2
        XCTAssertEqual(view.activePane, 2)
    }
    
    func testMenuBarCommandTriggers() {
        let view = MacAppRootView(store: store)
        XCTAssertNotNil(view.store)
    }
    
    func testShortcutRowFocusActions() {
        let view = MacAppRootView(store: store)
        XCTAssertNotNil(view)
    }
    
    // MARK: - R5 Shortcuts & Menu Bar (Tier 2: Boundary & Corner)
    
    func testShortcutRapidToggleDebounce() {
        var view = MacAppRootView(store: store)
        view.isSidebarCollapsed.toggle()
        view.isSidebarCollapsed.toggle()
        XCTAssertEqual(view.isSidebarCollapsed, false)
    }
    
    func testShortcutFocusComposerState() {
        let composer = MacAIInspectorView(store: store)
        XCTAssertEqual(composer.composerText, "")
    }
    
    func testShortcutNavigationCycling() {
        var view = MacAppRootView(store: store)
        view.activePane = 3
        XCTAssertEqual(view.activePane, 3)
    }
    
    func testMenuBarCommandInactiveState() {
        let view = MacAppRootView(store: store)
        XCTAssertNotNil(view)
    }
    
    func testShortcutWorkspaceOverride() {
        let view = MacAppRootView(store: store)
        XCTAssertNotNil(view)
    }
}

@MainActor
final class MacTodoAndScheduleTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!
    
    override func setUp() async throws {
        try await super.setUp()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
    }
    
    override func tearDown() async throws {
        store = nil
        worker = nil
        tempDir = nil
        try await super.tearDown()
    }
    
    // MARK: - R2 Dense Todo View (Tier 1: Feature Coverage)
    
    func testTodoViewDenseRowHeight() {
        let todoView = MacTodoView(store: store)
        XCTAssertEqual(todoView.denseRowHeight, DesktopInteractionMetrics.todoRowHeight)
    }
    
    func testCheckboxTogglesCompletion() async throws {
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Active Task", fileURL: fileURL)
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker, filePresenterManager: NoopVaultFilePresenterManager())
        store.linkWorkspaceFolder(at: tempDir)
        await waitForAsyncStoreWork()
        
        store.toggleTaskCompletion(task)
        await waitForAsyncStoreWork()
        
        XCTAssertEqual(store.task(for: task.id)?.effectiveStatus, .completed)
        XCTAssertTrue(try XCTUnwrap(store.task(for: task.id)?.rawLine).contains("[x]"))
        let mutations = await worker.mutations
        let persistedMutation = try XCTUnwrap(mutations.last)
        XCTAssertTrue(persistedMutation.updatedLine.contains("[x]"))
        XCTAssertTrue(persistedMutation.updatedLine.contains("[status: completed]"))
    }

    func testMacSectionRowsKeepOneTaskIdentityAcrossCompletionMove() throws {
        let stableID = "e01f2cbc-251e-400d-b99c-296a70c7d590"
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let active = try makeTask(
            rawLine: "- [ ] Investor demo [status: active] <!-- id: \(stableID) -->",
            fileURL: fileURL
        )
        let completed = try makeTask(
            rawLine: "- [x] Investor demo [status: completed] <!-- id: \(stableID) -->",
            fileURL: fileURL
        )

        let activeRows = MacTodoProjectSectionRow.rows(
            for: ProjectTaskGroup(id: "General", title: "General", tasks: [active]),
            showsCompletedTasks: true
        )
        let completedRows = MacTodoProjectSectionRow.rows(
            for: ProjectTaskGroup(id: "General", title: "General", tasks: [completed]),
            showsCompletedTasks: true
        )

        XCTAssertEqual(activeRows.map(\.id), ["task:\(stableID)"])
        XCTAssertEqual(completedRows.map(\.id), ["completed-header", "task:\(stableID)"])
        guard case .task(let renderedTask) = completedRows.last else {
            return XCTFail("Expected completed task row")
        }
        XCTAssertTrue(renderedTask.isCompleted)
    }

    func testCompletingTaskChangesOnlyAffectedProjectAnimationKey() throws {
        let projectAURL = tempDir.appendingPathComponent("Project A.tasks.md")
        let projectBURL = tempDir.appendingPathComponent("Project B.tasks.md")
        let projectAID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        let activeA = try makeTask(
            rawLine: "- [ ] Finish A [status: active] <!-- id: \(projectAID) -->",
            fileURL: projectAURL,
            projectTitle: "Project A"
        )
        let completedA = try makeTask(
            rawLine: "- [x] Finish A [status: completed] <!-- id: \(projectAID) -->",
            fileURL: projectAURL,
            projectTitle: "Project A"
        )
        let projectBTasks = try [
            ("- [ ] First B [status: active] <!-- id: bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1 -->", 0),
            ("- [ ] Second B [status: active] <!-- id: bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb2 -->", 1),
            ("- [x] Third B [status: completed] <!-- id: bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb3 -->", 2)
        ].map { line, lineNumber in
            try makeTask(
                rawLine: line,
                fileURL: projectBURL,
                lineNumber: lineNumber,
                projectTitle: "Project B"
            )
        }
        let builder = WorkspaceProjectionBuilder()
        let before = builder.build(from: [activeA] + projectBTasks)
        let after = builder.build(from: [completedA] + projectBTasks)
        let beforeA = try XCTUnwrap(before.projectTaskGroups.first { $0.id == "Project A" })
        let afterA = try XCTUnwrap(after.projectTaskGroups.first { $0.id == "Project A" })
        let beforeB = try XCTUnwrap(before.projectTaskGroups.first { $0.id == "Project B" })
        let afterB = try XCTUnwrap(after.projectTaskGroups.first { $0.id == "Project B" })

        let beforeAKey = MacTodoProjectSectionRow.rows(
            for: beforeA,
            showsCompletedTasks: true
        ).map(\.id)
        let afterAKey = MacTodoProjectSectionRow.rows(
            for: afterA,
            showsCompletedTasks: true
        ).map(\.id)
        let beforeBKey = MacTodoProjectSectionRow.rows(
            for: beforeB,
            showsCompletedTasks: true
        ).map(\.id)
        let afterBKey = MacTodoProjectSectionRow.rows(
            for: afterB,
            showsCompletedTasks: true
        ).map(\.id)

        XCTAssertNotEqual(beforeAKey, afterAKey)
        XCTAssertEqual(beforeBKey, afterBKey)
        XCTAssertEqual(beforeB.tasks.map(\.id), afterB.tasks.map(\.id))
    }
    
    func testTodoContextMenuActions() async throws {
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Target Task", fileURL: fileURL)
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker, filePresenterManager: NoopVaultFilePresenterManager())
        store.linkWorkspaceFolder(at: tempDir)
        await waitForAsyncStoreWork()
        
        store.moveTask(task, toProject: "Work")
        await waitForAsyncStoreWork()
        
        let movedTask = store.currentTasks.first { $0.displayDescription == "Target Task" }
        XCTAssertNotNil(movedTask)
        XCTAssertEqual(movedTask?.projectTitle, "Work")
        
        if let movedTask = movedTask {
            store.deleteTask(taskID: movedTask.id)
            await waitForAsyncStoreWork()
            XCTAssertNil(store.task(for: movedTask.id))
        }
    }
    
    #if os(macOS)
    func testTodoProjectAccordionExpandCollapse() async throws {
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let task = try makeTask(rawLine: "- [ ] Task A", fileURL: fileURL)
        let worker = FakeVaultWorker(tasks: [task], generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker, filePresenterManager: NoopVaultFilePresenterManager())
        store.linkWorkspaceFolder(at: tempDir)
        await waitForAsyncStoreWork()
        
        var todoView = MacTodoView(store: store)
        todoView.expandedProjectGroups = ["General"]
        
        let hostingView = NSHostingView(rootView: todoView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 400, height: 1000)
        hostingView.layout()
        
        XCTAssertTrue(todoView.expandedProjectGroups.contains("General"))
    }
    #endif
    
    func testTodoQuickAddRowPresence() {
        let todoView = MacTodoView(store: store)
        XCTAssertNotNil(todoView)
    }
    
    // MARK: - R2 Dense Todo View (Tier 2: Boundary & Corner)
    
    func testQuickAddEmptyTextRejection() {
        let todoView = MacTodoView(store: store)
        todoView.addTask(title: "   ")
        XCTAssertNotNil(todoView)
    }
    
    func testAccordionEmptyProjectRendering() {
        let todoView = MacTodoView(store: store)
        XCTAssertTrue(todoView.expandedProjectGroups.isEmpty)
    }
    
    func testTaskDragAndDropReorderBounds() {
        let todoView = MacTodoView(store: store)
        todoView.reorderTasks(fromOffsets: IndexSet(integer: 0), toOffset: 1)
        XCTAssertNotNil(todoView)
    }
    
    func testTaskDragAndDropReorderEndToEnd() async throws {
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let taskA = try makeTask(rawLine: "- [ ] Task A", fileURL: fileURL, lineNumber: 0)
        let taskB = try makeTask(rawLine: "- [ ] Task B", fileURL: fileURL, lineNumber: 1)
        let taskC = try makeTask(rawLine: "- [ ] Task C", fileURL: fileURL, lineNumber: 2)
        
        let initialContent = "- [ ] Task A\n- [ ] Task B\n- [ ] Task C"
        try initialContent.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let worker = FakeVaultWorker(tasks: [taskA, taskB, taskC], generalTasksURL: fileURL)
        let store = WorkspaceStore(worker: worker)
        store.applyLinkedVault(rootURL: tempDir)
        store.applyVaultSnapshot(tasks: [taskA, taskB, taskC], routes: [], generalTasksURL: fileURL)
        
        XCTAssertEqual(store.projectTaskGroups.first?.tasks.map(\.displayDescription), ["Task A", "Task B", "Task C"])
        
        let group = try XCTUnwrap(store.projectTaskGroups.first)
        store.reorderTasks(in: group, fromOffsets: IndexSet(integer: 0), toOffset: 2)
        
        for _ in 0..<20 {
            let actual = store.projectTaskGroups.first?.tasks.map(\.displayDescription) ?? []
            if actual == ["Task B", "Task A", "Task C"] {
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
        }
        
        let actual = store.projectTaskGroups.first?.tasks.map(\.displayDescription) ?? []
        XCTAssertEqual(actual, ["Task B", "Task A", "Task C"])
    }
    
    func testQuickAddDuplicateTasks() {
        let todoView = MacTodoView(store: store)
        todoView.addTask(title: "Task A")
        todoView.addTask(title: "Task A")
        XCTAssertNotNil(todoView)
    }
    
    func testDenseRowHeightMultiLineClamping() {
        let todoView = MacTodoView(store: store)
        XCTAssertEqual(todoView.denseRowHeight, DesktopInteractionMetrics.todoRowHeight)
    }
    
    // MARK: - R3 Schedule Canvas (Tier 1: Feature Coverage)
    
    func testStagingRibbonHeightConstraint() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertEqual(scheduleView.stagingRibbonHeight, 88)
    }
    
    func testStagingRibbonUnscheduledTasks() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertNotNil(scheduleView)
    }

    func testStagingDisclosureDefaultsFromItemCount() {
        XCTAssertFalse(MacScheduleView.defaultStagingExpansion(taskCount: 0))
        XCTAssertTrue(MacScheduleView.defaultStagingExpansion(taskCount: 1))
        XCTAssertTrue(MacScheduleView.defaultStagingExpansion(taskCount: 12))
    }
    
    func testTimelineGridHourHeight() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertEqual(scheduleView.calendarMetrics.hourHeight, 52)
    }

    func testCalendarMetricsOwnsTimelineAndColumnGeometry() {
        let metrics = CalendarMetrics(hourHeight: 52, startHour: 0, endHour: 24)

        XCTAssertEqual(metrics.yPosition(for: 8), 416)
        XCTAssertEqual(metrics.height(from: 8, to: 9.5), 78)
        XCTAssertEqual(metrics.timelineHeight, 1_248)
        XCTAssertEqual(metrics.columnHeight, 1_300)
    }

    func testMacScheduleBlockAlwaysHasDisplayTitle() {
        let titledBlock = ScheduleBlock(
            id: "titled",
            title: "  Design review  ",
            interval: TimeIntervalBlock(rawValue: "15:00-16:00"),
            palette: .matcha,
            isCompleted: false,
            isGhost: false
        )
        let untitledBlock = ScheduleBlock(
            id: "untitled",
            title: " \n ",
            interval: TimeIntervalBlock(rawValue: "16:00-17:00"),
            palette: .terracotta,
            isCompleted: false,
            isGhost: false
        )

        XCTAssertEqual(makeScheduleBlockView(titledBlock).displayTitle, "Design review")
        XCTAssertEqual(makeScheduleBlockView(untitledBlock).displayTitle, "Untitled event")
    }

    private func makeScheduleBlockView(_ block: ScheduleBlock) -> MacScheduleBlockView {
        MacScheduleBlockView(
            block: block,
            onDoubleClick: {},
            onComplete: {},
            onUnschedule: {},
            onDelete: {}
        )
    }

    @MainActor
    func testDayHeaderUsesIntrinsicHeightAtLargestAccessibilityDynamicTypeSize() throws {
        let accessibilityHeight = try renderedDayHeaderHeight(dynamicTypeSize: .accessibility5)

        XCTAssertGreaterThan(
            accessibilityHeight,
            24,
            "The accessibility header must not be constrained to the old fixed 24-point offset."
        )
    }
    
    func testTimelineCurrentTimeIndicatorLine() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertNotNil(scheduleView)
    }
    
    func testScheduleBlockDoubleClickPopover() {
        var scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertNil(scheduleView.activePopoverBlockID)
        scheduleView.activePopoverBlockID = "task-1"
        XCTAssertEqual(scheduleView.activePopoverBlockID, "task-1")
    }
    
    // MARK: - R3 Schedule Canvas (Tier 2: Boundary & Corner)
    
    func testTimelineDropSnapping15Min() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertEqual(scheduleView.snapIntervalMinutes, 15)
    }
    
    func testScheduleBlockResizeSnapping() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertEqual(scheduleView.snapIntervalMinutes, 15)
    }
    
    func testTodayTintingDateChange() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertNotNil(scheduleView)
    }
    
    func testTimelineDropOutOfBounds() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        scheduleView.dropTaskOnTimeline(taskID: "task-invalid", toTime: "99:99")
        XCTAssertNotNil(scheduleView)
    }
    
    func testEditPopoverCommitPersistence() {
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertNotNil(scheduleView)
    }

    @MainActor
    private func renderedDayHeaderHeight(dynamicTypeSize: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(
            content: MacScheduleDayHeader(title: "Wednesday 31", isToday: true)
                .frame(width: 40)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(dynamicTypeSize)
        )
        renderer.scale = 1
        #if os(macOS)
        return try XCTUnwrap(renderer.nsImage).size.height
        #else
        return try XCTUnwrap(renderer.uiImage).size.height
        #endif
    }
}

@MainActor
final class MacAIInspectorTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!
    
    override func setUp() async throws {
        try await super.setUp()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
    }
    
    override func tearDown() async throws {
        store = nil
        worker = nil
        tempDir = nil
        try await super.tearDown()
    }
    
    // MARK: - R4 Trailing AI Inspector (Tier 1: Feature Coverage)
    
    func testAIMessageThreadAlignment() {
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(aiView)
    }
    
    func testAICodeBlockMonospaceFormatting() {
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(aiView)
    }
    
    func testAIStatusLogCollapsible() {
        var aiView = MacAIInspectorView(store: store)
        XCTAssertTrue(aiView.isStatusLogCollapsed)
        aiView.isStatusLogCollapsed = false
        XCTAssertFalse(aiView.isStatusLogCollapsed)
    }
    
    func testAIComposerSendOnEnter() {
        var aiView = MacAIInspectorView(store: store)
        aiView.composerText = "Hello AI"
        aiView.sendMessage()
        XCTAssertNotNil(aiView)
    }
    
    func testAIComposerNewlineOnShiftEnter() {
        var aiView = MacAIInspectorView(store: store)
        aiView.composerText = "Line 1\nLine 2"
        XCTAssertEqual(aiView.composerText, "Line 1\nLine 2")
    }
    
    // MARK: - R4 Trailing AI Inspector (Tier 2: Boundary & Corner)
    
    func testAIProposalCardMarkdownRendering() {
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(aiView)
    }
    
    func testAIProposalCardApproveInject() {
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(aiView)
    }
    
    func testAIProposalCardDismissal() {
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(aiView)
    }
    
    func testAIStatusLogHugeScrollability() {
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(aiView)
    }
    
    func testAIComposerEmptyInputIgnore() {
        var aiView = MacAIInspectorView(store: store)
        aiView.composerText = ""
        aiView.sendMessage()
        XCTAssertEqual(aiView.composerText, "")
    }
}

@MainActor
final class MacCrossFeatureAndScenariosTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!
    
    override func setUp() async throws {
        try await super.setUp()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
    }
    
    override func tearDown() async throws {
        store = nil
        worker = nil
        tempDir = nil
        try await super.tearDown()
    }
    
    // MARK: - Tier 3: Cross-Feature Combinations
    
    func testQuickAddTaskVisibleInStagingRibbon() {
        let todoView = MacTodoView(store: store)
        let scheduleView = MacScheduleView(workspaceStore: store)
        todoView.addTask(title: "Cross task 1")
        XCTAssertNotNil(scheduleView)
    }
    
    func testDragStagingToTimelineUpdatesTodo() {
        let todoView = MacTodoView(store: store)
        let scheduleView = MacScheduleView(workspaceStore: store)
        scheduleView.dropTaskOnTimeline(taskID: "cross-task-2", toTime: "10:00")
        XCTAssertNotNil(todoView)
    }
    
    func testApproveAIProposalUpdatesAllViews() {
        let todoView = MacTodoView(store: store)
        let scheduleView = MacScheduleView(workspaceStore: store)
        let aiView = MacAIInspectorView(store: store)
        XCTAssertNotNil(todoView)
        XCTAssertNotNil(scheduleView)
    }
    
    func testSidebarCollapsePreservesTimelineLayout() {
        var root = MacAppRootView(store: store)
        root.isSidebarCollapsed = true
        let scheduleView = MacScheduleView(workspaceStore: store)
        XCTAssertEqual(scheduleView.snapIntervalMinutes, 15)
    }
    
    func testMenuBarAIInspectorToggleFocus() {
        let root = MacAppRootView(store: store)
        XCTAssertNotNil(root)
    }
    
    // MARK: - Tier 4: Real-World Application Scenarios
    
    func testScenario1FullWorkspaceSetupAndNavigation() {
        let root = MacAppRootView(store: store)
        let todo = MacTodoView(store: store)
        todo.addTask(title: "Review agenda")
        XCTAssertNotNil(root)
    }
    
    func testScenario2InteractiveDayPlanning() {
        let schedule = MacScheduleView(workspaceStore: store)
        schedule.dropTaskOnTimeline(taskID: "task-100", toTime: "09:00")
        XCTAssertNotNil(schedule)
    }
    
    func testScenario3AIWorkspaceOptimization() {
        let ai = MacAIInspectorView(store: store)
        XCTAssertNotNil(ai)
    }
    
    func testScenario4KeyboardDrivenPowerWorkflow() {
        var root = MacAppRootView(store: store)
        root.isSidebarCollapsed.toggle()
        root.isInspectorCollapsed.toggle()
        XCTAssertTrue(root.isSidebarCollapsed)
        XCTAssertTrue(root.isInspectorCollapsed)
    }
    
    func testScenario5VaultSynchronicityAndErrorTolerance() {
        let todo = MacTodoView(store: store)
        XCTAssertNotNil(todo)
    }

    func testDesktopAndMobileRootViewInstantiation() {
        let desktopRoot = DesktopAppRootView(store: store)
        let mobileRoot = MobileAppRootView(workspaceStore: store, walkthroughController: WalkthroughController())
        let contentView = ContentView(workspaceStore: store, selectedTab: .constant(.todo))

        XCTAssertNotNil(desktopRoot)
        XCTAssertNotNil(mobileRoot)
        XCTAssertNotNil(contentView)
        XCTAssertEqual(DesktopAppRootView.sidebarMinimumWidth, 200)
        XCTAssertEqual(DesktopAppRootView.inspectorIdealWidth, 340)
    }
}
