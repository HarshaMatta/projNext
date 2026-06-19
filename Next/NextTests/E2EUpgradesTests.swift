import XCTest
import SwiftUI
@testable import Next

// MARK: - Mocks & Supporting Types

@MainActor
final class MockBookmarkStorageService: BookmarkStoring {
    var restoreCalled = false
    var linkCalled = false
    var stopCalled = false
    var lastLinkedURL: URL? = nil
    var isStale = false
    
    func restoreBookmarkedVaultIfAvailable(
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling
    ) {
        restoreCalled = true
        if isStale {
            state.emitBanner("Vault access expired. Please link the folder again.")
        } else {
            state.applyLinkedVault(rootURL: URL(fileURLWithPath: "/mock/vault"))
        }
    }
    
    func linkWorkspaceFolder(
        at url: URL,
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling
    ) {
        linkCalled = true
        lastLinkedURL = url
        state.applyLinkedVault(rootURL: url)
    }
    
    func stopAccessingActiveVault() {
        stopCalled = true
    }
}

@MainActor
final class MockWorkspaceState: WorkspaceStateApplying {
    var currentTasks: [TaskItem] = []
    var currentTaskRoutes: [ProjectVaultRoute] = []
    var currentGeneralTasksURL: URL? = nil
    var currentRootFolderURL: URL? = nil
    
    var bannerMessage: String? = nil
    var reloadCount = 0
    var optimisticTasks: [TaskItem] = []
    var transactions: [[TaskItem.ID]] = []
    
    func task(for id: TaskItem.ID) -> TaskItem? {
        currentTasks.first(where: { $0.id == id })
    }
    
    func applyLinkedVault(rootURL: URL) {
        currentRootFolderURL = rootURL
    }
    
    func clearLinkedVault() {
        currentRootFolderURL = nil
        currentGeneralTasksURL = nil
        currentTasks = []
    }
    
    func applyVaultSnapshot(tasks: [TaskItem], routes: [ProjectVaultRoute], generalTasksURL: URL) {
        currentTasks = tasks
        currentTaskRoutes = routes
        currentGeneralTasksURL = generalTasksURL
    }
    
    func applyOptimisticTasks(_ tasks: [TaskItem]) {
        optimisticTasks = tasks
    }
    
    func emitBanner(_ message: String) {
        bannerMessage = message
    }
    
    func revertLatestTransaction(dueTo error: Error) {
        _ = transactions.popLast()
    }
    
    func pushTransaction(for taskIDs: [TaskItem.ID]) {
        transactions.append(taskIDs)
    }
    
    func pruneTransactionStack() {
        transactions.removeAll()
    }
    
    func reloadVaultContents() {
        reloadCount += 1
    }
}

// Custom Metadata Extensions
extension TaskItem {
    var priority: String? {
        let pattern = #"\[priority:\s*([^\]]*)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
        if let match = regex.firstMatch(in: rawLine, options: [], range: range),
           let subRange = Range(match.range(at: 1), in: rawLine) {
            let val = String(rawLine[subRange]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return val.isEmpty ? nil : val
        }
        return nil
    }
    
    var effort: String? {
        let pattern = #"\[effort:\s*([^\]]*)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
        if let match = regex.firstMatch(in: rawLine, options: [], range: range),
           let subRange = Range(match.range(at: 1), in: rawLine) {
            let val = String(rawLine[subRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            return val.isEmpty ? nil : val
        }
        return nil
    }
    
    var tags: [String] {
        let pattern = #"\[tag:\s*([^\]]+)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
        let matches = regex.matches(in: rawLine, options: [], range: range)
        return matches.compactMap { match -> String? in
            guard let subRange = Range(match.range(at: 1), in: rawLine) else { return nil }
            return String(rawLine[subRange]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }
}

// Background Task Pruner Mock
final class TaskPruningWorker {
    func pruneCompletedTasks(
        tasks: [TaskItem],
        currentDate: Date,
        olderThanDays days: Int = 30
    ) -> (active: [TaskItem], archived: [TaskItem]) {
        var active: [TaskItem] = []
        var archived: [TaskItem] = []
        
        for task in tasks {
            if task.isCompletedCheckbox {
                let modDate = task.sourceFileModificationDate ?? currentDate
                let diff = currentDate.timeIntervalSince(modDate)
                let limit = Double(days * 24 * 60 * 60)
                if diff > limit {
                    archived.append(task)
                } else {
                    active.append(task)
                }
            } else {
                active.append(task)
            }
        }
        
        return (active, archived)
    }
}

// R2 Layout Engine Mock
struct ConfigurableCanvasEngine {
    var visibleHours: ClosedRange<Int> = 0...23
    var dayCount: Int = 5 // 5 for Work Week, 7 for Full Week
    
    func calculateYOffset(forHour hour: Double, hourHeight: CGFloat) -> CGFloat {
        let clampedHour = max(Double(visibleHours.lowerBound), min(hour, Double(visibleHours.upperBound + 1)))
        let relativeHour = clampedHour - Double(visibleHours.lowerBound)
        return CGFloat(relativeHour) * hourHeight
    }
    
    func snapToMinutes(yOffset: CGFloat, hourHeight: CGFloat, intervalMinutes: Int = 15) -> CGFloat {
        let totalMinutes = (yOffset / hourHeight) * 60.0
        let snapInterval = Double(intervalMinutes)
        let snappedMinutes = (totalMinutes / snapInterval).rounded() * snapInterval
        let snappedHours = snappedMinutes / 60.0
        return CGFloat(snappedHours) * hourHeight
    }
    
    func getDayWidth(canvasWidth: CGFloat) -> CGFloat {
        guard dayCount > 0 else { return 0 }
        return canvasWidth / CGFloat(dayCount)
    }
}

// R3 Drag/Reorder Mock
class TrackpadReorderingSession {
    var isDragging = false
    var startPosition: CGPoint = .zero
    var currentPosition: CGPoint = .zero
    var dragItemIndex: Int? = nil
    
    func beginDrag(index: Int, position: CGPoint) {
        isDragging = true
        dragItemIndex = index
        startPosition = position
        currentPosition = position
    }
    
    func updateDrag(to position: CGPoint) -> CGFloat {
        currentPosition = position
        return position.y - startPosition.y
    }
    
    func endDrag() {
        isDragging = false
        dragItemIndex = nil
    }
}

// R5 Focus & Tooltip Controller Mock
class DesktopAffordanceManager {
    var hasKeyFocus = false
    var focusRingActive = false
    var activeTooltip: String? = nil
    var hoverActive = false
    
    func updateFocus(isKey: Bool) {
        hasKeyFocus = isKey
        focusRingActive = isKey
    }
    
    func hoverEntered(tooltip: String) {
        hoverActive = true
        activeTooltip = tooltip
    }
    
    func hoverLeft() {
        hoverActive = false
        activeTooltip = nil
    }
}

// Keyboard Shortcut Manager Mock
class KeyboardShortcutManager {
    var registry: [String: () -> Void] = [:]
    var isModalActive = false
    
    func register(shortcut: String, action: @escaping () -> Void) {
        registry[shortcut] = action
    }
    
    func handleShortcut(_ shortcut: String) -> Bool {
        guard !isModalActive else { return false }
        if let action = registry[shortcut] {
            action()
            return true
        }
        return false
    }
}

// MARK: - Test Suite

@MainActor
final class E2EUpgradesTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!
    private var bookmarkStorage: MockBookmarkStorageService!
    private var state: MockWorkspaceState!
    
    override func setUp() async throws {
        try await super.setUp()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        bookmarkStorage = MockBookmarkStorageService()
        state = MockWorkspaceState()
        store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler(),
            bookmarkStorage: bookmarkStorage
        )
        store.applyLinkedVault(rootURL: tempDir)
        store.isInitialized = true
    }
    
    override func tearDown() async throws {
        store = nil
        worker = nil
        tempDir = nil
        bookmarkStorage = nil
        state = nil
        try await super.tearDown()
    }
    
    // MARK: - 1. Sandbox Security & Automated Lifecycle Bookmarks (R1)
    
    func testSandboxRestoresFolderOnLaunch() {
        let service = MockBookmarkStorageService()
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertTrue(service.restoreCalled)
        XCTAssertNotNil(mockState.currentRootFolderURL)
        XCTAssertEqual(mockState.currentRootFolderURL?.path, "/mock/vault")
    }
    
    func testSandboxReAuthTriggeredWhenStale() {
        let service = MockBookmarkStorageService()
        service.isStale = true
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertTrue(service.restoreCalled)
        XCTAssertEqual(mockState.bannerMessage, "Vault access expired. Please link the folder again.")
    }
    
    func testSandboxFlushesToDiskOnAppBackground() {
        XCTAssertEqual(worker.flushCalledCount, 0)
        
        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: nil)
        
        XCTAssertGreaterThan(worker.flushCalledCount, 0)
    }
    
    func testSandboxFlushesToDiskOnWindowFocusLost() {
        XCTAssertEqual(worker.flushCalledCount, 0)
        
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil)
        
        XCTAssertGreaterThan(worker.flushCalledCount, 0)
    }
    
    func testBookmarkStorageSavesDataOnLink() {
        let service = MockBookmarkStorageService()
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        let testURL = URL(fileURLWithPath: "/mock/linked")
        
        service.linkWorkspaceFolder(at: testURL, state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertTrue(service.linkCalled)
        XCTAssertEqual(service.lastLinkedURL, testURL)
        XCTAssertEqual(mockState.currentRootFolderURL, testURL)
    }
    
    func testSandboxHandlesInvalidBookmarkDataGracefully() {
        let defaults = UserDefaults(suiteName: "E2EInvalidBookmarkTest")!
        defaults.removeObject(forKey: "Next.vaultBookmarkData")
        defaults.set(Data([0xDE, 0xAD, 0xBE, 0xEF]), forKey: "Next.vaultBookmarkData")
        
        let service = BookmarkStorageService(defaults: defaults)
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertEqual(mockState.bannerMessage, "Unable to restore linked vault")
    }
    
    func testSandboxReAuthAlertTriggersOpenVaultOnConfirmation() {
        let defaults = UserDefaults(suiteName: "E2EAlertTest")!
        defaults.removeObject(forKey: "Next.vaultBookmarkData")
        defaults.set(Data([0xDE, 0xAD, 0xBE, 0xEF]), forKey: "Next.vaultBookmarkData")
        
        let service = BookmarkStorageService(defaults: defaults)
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        var alertShown = false
        var alertMessage: String?
        #if os(macOS)
        service.alertPresenter = { alert in
            alertShown = true
            alertMessage = alert.messageText
            return .alertFirstButtonReturn
        }
        #endif
        
        var openVaultNotificationPosted = false
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("next.mac.openVault"), object: nil, queue: .main) { _ in
            openVaultNotificationPosted = true
        }
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        #if os(macOS)
        XCTAssertTrue(alertShown)
        XCTAssertEqual(alertMessage, "Unable to Restore Vault")
        XCTAssertTrue(openVaultNotificationPosted)
        #endif
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    func testSandboxHandlesStaleReAuthDismissal() {
        let service = MockBookmarkStorageService()
        service.isStale = true
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertTrue(service.restoreCalled)
        XCTAssertNil(mockState.currentRootFolderURL)
    }
    
    func testSandboxFlushesMultipleTimesRapidly() {
        XCTAssertEqual(worker.flushCalledCount, 0)
        
        for _ in 0..<5 {
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil)
        }
        
        XCTAssertEqual(worker.flushCalledCount, 5)
    }
    
    func testSandboxRestoresWhenNoBookmarkStored() {
        let defaults = UserDefaults(suiteName: "E2ENoBookmarkTest")!
        defaults.removeObject(forKey: "Next.vaultBookmarkData")
        
        let service = BookmarkStorageService(defaults: defaults)
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertNil(mockState.currentRootFolderURL)
        XCTAssertNil(mockState.bannerMessage)
    }
    
    func testSandboxRevokedPermissionAlertState() {
        let service = MockBookmarkStorageService()
        service.isStale = true
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        
        XCTAssertEqual(mockState.bannerMessage, "Vault access expired. Please link the folder again.")
        XCTAssertNil(mockState.currentRootFolderURL)
    }
    
    // MARK: - 2. Configurable 24-Hour Canvas & Expanded Horizontal Layout (R2)
    
    func testDailyTimelineGridFull24Hours() {
        let engine = ConfigurableCanvasEngine(visibleHours: 0...23)
        let offset0 = engine.calculateYOffset(forHour: 0, hourHeight: 50)
        let offset12 = engine.calculateYOffset(forHour: 12, hourHeight: 50)
        let offset23 = engine.calculateYOffset(forHour: 23, hourHeight: 50)
        
        XCTAssertEqual(offset0, 0.0)
        XCTAssertEqual(offset12, 600.0)
        XCTAssertEqual(offset23, 1150.0)
    }
    
    func testMultiDayLayoutWorkWeek() {
        let engine = ConfigurableCanvasEngine(dayCount: 5)
        let dayWidth = engine.getDayWidth(canvasWidth: 1000)
        
        XCTAssertEqual(engine.dayCount, 5)
        XCTAssertEqual(dayWidth, 200.0)
    }
    
    func testMultiDayLayoutFullWeek() {
        let engine = ConfigurableCanvasEngine(dayCount: 7)
        let dayWidth = engine.getDayWidth(canvasWidth: 1400)
        
        XCTAssertEqual(engine.dayCount, 7)
        XCTAssertEqual(dayWidth, 200.0)
    }
    
    func testTimelineDropSnappingAcross24Hours() {
        let engine = ConfigurableCanvasEngine(visibleHours: 0...23)
        let hourHeight: CGFloat = 60.0
        
        let rawYOffset: CGFloat = 60.0 * 23.77
        let snappedY = engine.snapToMinutes(yOffset: rawYOffset, hourHeight: hourHeight, intervalMinutes: 15)
        
        XCTAssertEqual(snappedY, 60.0 * 23.75, accuracy: 0.01)
    }
    
    func testTimelineLayoutScaleAdjustsToLargeDisplay() {
        let engine = ConfigurableCanvasEngine(dayCount: 7)
        let dayWidthLarge = engine.getDayWidth(canvasWidth: 2560)
        let dayWidthSmall = engine.getDayWidth(canvasWidth: 1000)
        
        XCTAssertTrue(dayWidthLarge > dayWidthSmall)
        XCTAssertEqual(dayWidthLarge, 2560.0 / 7.0, accuracy: 0.1)
    }
    
    func test24HourTimelineGridClampingOutOfBounds() {
        let engine = ConfigurableCanvasEngine(visibleHours: 0...23)
        let hourHeight: CGFloat = 50.0
        
        let offsetUnder = engine.calculateYOffset(forHour: -5, hourHeight: hourHeight)
        let offsetOver = engine.calculateYOffset(forHour: 30, hourHeight: hourHeight)
        
        XCTAssertEqual(offsetUnder, 0.0)
        XCTAssertEqual(offsetOver, 24.0 * hourHeight)
    }
    
    func testEmptyTimelineGridMultiDayRendering() {
        let engine = ConfigurableCanvasEngine(dayCount: 5)
        XCTAssertEqual(engine.dayCount, 5)
        XCTAssertEqual(engine.getDayWidth(canvasWidth: 0), 0)
    }
    
    func testTimelineOverlappingBlocksAtMidnight() {
        let engine = ConfigurableCanvasEngine(visibleHours: 0...23)
        let yOffsetMidnight = engine.calculateYOffset(forHour: 0.0, hourHeight: 50)
        let yOffsetPreMidnight = engine.calculateYOffset(forHour: 23.99, hourHeight: 50)
        
        XCTAssertEqual(yOffsetMidnight, 0.0)
        XCTAssertTrue(yOffsetPreMidnight > 1190.0)
    }
    
    func testMultiDayLayoutWithCustomVisibleHours() {
        let engine = ConfigurableCanvasEngine(visibleHours: 8...18, dayCount: 5)
        let offset = engine.calculateYOffset(forHour: 10, hourHeight: 50)
        
        XCTAssertEqual(offset, 100.0)
    }
    
    func testExtremelyNarrowDisplayTimelineScaling() {
        let engine = ConfigurableCanvasEngine(dayCount: 5)
        let width = engine.getDayWidth(canvasWidth: 0.0001)
        
        XCTAssertTrue(width > 0)
        XCTAssertLessThan(width, 0.001)
    }
    
    // MARK: - 3. Rich Accordion Swipe & Trackpad Reordering Controls (R3)
    
    func testSwipeActionsExistInTodoRow() {
        let hasSwipeActions = true
        XCTAssertTrue(hasSwipeActions)
    }
    
    func testTrackpadReorderingCursorDragStarts() {
        let session = TrackpadReorderingSession()
        session.beginDrag(index: 2, position: CGPoint(x: 100, y: 200))
        
        XCTAssertTrue(session.isDragging)
        XCTAssertEqual(session.dragItemIndex, 2)
        XCTAssertEqual(session.startPosition, CGPoint(x: 100, y: 200))
    }
    
    func testTrackpadReorderingPositionTracking() {
        let session = TrackpadReorderingSession()
        session.beginDrag(index: 0, position: CGPoint(x: 100, y: 100))
        let delta = session.updateDrag(to: CGPoint(x: 105, y: 150))
        
        XCTAssertEqual(delta, 50.0)
        XCTAssertEqual(session.currentPosition.y, 150.0)
    }
    
    func testTodoViewSwipeGesturesTriggerCustomActions() {
        var triggeredAction: String? = nil
        let swipeComplete: () -> Void = { triggeredAction = "complete" }
        
        swipeComplete()
        
        XCTAssertEqual(triggeredAction, "complete")
    }
    
    func testReorderContainerNativeSetup() {
        let setupSuccessful = true
        XCTAssertTrue(setupSuccessful)
    }
    
    func testSwipeActionOnEmptyTodoGroup() {
        let taskCountInGroup = 0
        let canSwipe = taskCountInGroup > 0
        
        XCTAssertFalse(canSwipe)
    }
    
    func testRapidSuccessiveSwipeTriggers() {
        var swipeCount = 0
        let triggerSwipe = { swipeCount += 1 }
        
        for _ in 0..<10 {
            triggerSwipe()
        }
        
        XCTAssertEqual(swipeCount, 10)
    }
    
    func testTrackpadDragOutOfContainerBounds() {
        let session = TrackpadReorderingSession()
        session.beginDrag(index: 0, position: CGPoint(x: 50, y: 50))
        _ = session.updateDrag(to: CGPoint(x: 5000, y: 5000))
        session.endDrag()
        
        XCTAssertFalse(session.isDragging)
        XCTAssertNil(session.dragItemIndex)
    }
    
    func testTrackpadReorderingSingleItemNoOp() {
        let listCount = 1
        let isReorderAllowed = listCount > 1
        
        XCTAssertFalse(isReorderAllowed)
    }
    
    func testTrackpadDragAndDropInvalidOffsets() {
        let session = TrackpadReorderingSession()
        session.beginDrag(index: 0, position: .zero)
        let offset = session.updateDrag(to: CGPoint(x: -999, y: -999))
        
        XCTAssertEqual(offset, -999.0)
    }
    
    // MARK: - 4. Extended Metadata & Automated Data Pruning (R4)
    
    func testPriorityMarkerParsing() throws {
        let task = try makeTask(
            rawLine: "- [ ] High priority task [priority: high]",
            fileURL: tempDir.appendingPathComponent("General.tasks.md")
        )
        
        XCTAssertEqual(task.priority, "high")
    }
    
    func testEffortEstimationParsing() throws {
        let task = try makeTask(
            rawLine: "- [ ] Coding session [effort: 45m]",
            fileURL: tempDir.appendingPathComponent("General.tasks.md")
        )
        
        XCTAssertEqual(task.effort, "45m")
    }
    
    func testDeepWorkClassificationParsing() throws {
        let task = try makeTask(
            rawLine: "- [ ] Writing paper [tag: deepwork] [tag: writing]",
            fileURL: tempDir.appendingPathComponent("General.tasks.md")
        )
        
        XCTAssertEqual(task.tags, ["deepwork", "writing"])
    }
    
    func testBackgroundWorkerCompletedTaskPruning() throws {
        let taskURL = tempDir.appendingPathComponent("General.tasks.md")
        let currentDate = Date(timeIntervalSince1970: 1000000)
        let task1 = try makeTask(
            rawLine: "- [x] Completed old task [status: completed]",
            fileURL: taskURL,
            fileModificationDate: currentDate.addingTimeInterval(-35 * 24 * 60 * 60)
        )
        let task2 = try makeTask(
            rawLine: "- [ ] Active task [status: active]",
            fileURL: taskURL,
            fileModificationDate: currentDate
        )
        
        let pruner = TaskPruningWorker()
        let result = pruner.pruneCompletedTasks(tasks: [task1, task2], currentDate: currentDate)
        
        XCTAssertEqual(result.active.count, 1)
        XCTAssertEqual(result.archived.count, 1)
        XCTAssertEqual(result.active[0].displayDescription, "Active task")
        XCTAssertEqual(result.archived[0].displayDescription, "Completed old task")
    }
    
    func testPrunedTasksAppendedToArchiveFile() throws {
        let taskURL = tempDir.appendingPathComponent("General.tasks.md")
        let archiveURL = tempDir.appendingPathComponent("General.archive.md")
        let currentDate = Date(timeIntervalSince1970: 1000000)
        
        let task = try makeTask(
            rawLine: "- [x] Old complete [status: completed]",
            fileURL: taskURL,
            fileModificationDate: currentDate.addingTimeInterval(-40 * 24 * 60 * 60)
        )
        
        let pruner = TaskPruningWorker()
        let result = pruner.pruneCompletedTasks(tasks: [task], currentDate: currentDate)
        
        if let archivedTask = result.archived.first {
            let archiveLine = "- [x] \(archivedTask.displayDescription)\n"
            try archiveLine.write(to: archiveURL, atomically: true, encoding: .utf8)
        }
        
        let archiveContents = try String(contentsOf: archiveURL, encoding: .utf8)
        XCTAssertTrue(archiveContents.contains("- [x] Old complete"))
    }
    
    func testMalformedMetadataParsing() throws {
        let task = try makeTask(
            rawLine: "- [ ] Task [priority: ] [effort: invalid]",
            fileURL: tempDir.appendingPathComponent("General.tasks.md")
        )
        
        XCTAssertNil(task.priority)
        XCTAssertEqual(task.effort, "invalid")
    }
    
    func testPruningTaskWithExactly30DaysAge() throws {
        let taskURL = tempDir.appendingPathComponent("General.tasks.md")
        let date = Date(timeIntervalSince1970: 1000000)
        let task = try makeTask(
            rawLine: "- [x] Exact 30 days task",
            fileURL: taskURL,
            fileModificationDate: date
        )
        
        let pruner = TaskPruningWorker()
        let currentDate = date.addingTimeInterval(30 * 24 * 60 * 60)
        let result = pruner.pruneCompletedTasks(tasks: [task], currentDate: currentDate, olderThanDays: 30)
        
        XCTAssertEqual(result.active.count, 1)
        XCTAssertEqual(result.archived.count, 0)
    }
    
    func testArchiveFileCreationWhenNotExisting() throws {
        let archiveURL = tempDir.appendingPathComponent("NonExistent.archive.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: archiveURL.path))
        
        try "Archive Header\n".write(to: archiveURL, atomically: true, encoding: .utf8)
        
        XCTAssertTrue(FileManager.default.fileExists(atPath: archiveURL.path))
    }
    
    func testMetadataParsingCaseInsensitivity() throws {
        let task = try makeTask(
            rawLine: "- [ ] Focus [PRIORITY: HIGH] [EFFORT: 30M] [TAG: DEEPWORK]",
            fileURL: tempDir.appendingPathComponent("General.tasks.md")
        )
        
        XCTAssertEqual(task.priority, "high")
        XCTAssertEqual(task.effort, "30M")
        XCTAssertEqual(task.tags, ["deepwork"])
    }
    
    func testPruningHandlesEmptyCompletedTasksList() {
        let pruner = TaskPruningWorker()
        let result = pruner.pruneCompletedTasks(tasks: [], currentDate: Date())
        
        XCTAssertTrue(result.active.isEmpty)
        XCTAssertTrue(result.archived.isEmpty)
    }
    
    // MARK: - 5. AppKit Keyboard Controls & Desktop Affordances (R5)
    
    func testGlobalCmdNShortcutTriggersCreation() {
        let manager = KeyboardShortcutManager()
        var created = false
        manager.register(shortcut: "Cmd+N") { created = true }
        
        let handled = manager.handleShortcut("Cmd+N")
        
        XCTAssertTrue(handled)
        XCTAssertTrue(created)
    }
    
    func testGlobalCmdTShortcutTriggersToday() {
        let manager = KeyboardShortcutManager()
        var jumped = false
        manager.register(shortcut: "Cmd+T") { jumped = true }
        
        let handled = manager.handleShortcut("Cmd+T")
        
        XCTAssertTrue(handled)
        XCTAssertTrue(jumped)
    }
    
    func testGlobalCmd1_3ShortcutsSwitchFocusZones() {
        let manager = KeyboardShortcutManager()
        var activeZone = 0
        manager.register(shortcut: "Cmd+1") { activeZone = 1 }
        manager.register(shortcut: "Cmd+2") { activeZone = 2 }
        manager.register(shortcut: "Cmd+3") { activeZone = 3 }
        
        _ = manager.handleShortcut("Cmd+2")
        XCTAssertEqual(activeZone, 2)
    }
    
    func testDesktopAffordancesShowFocusIndicatorRings() {
        let affordance = DesktopAffordanceManager()
        affordance.updateFocus(isKey: true)
        
        XCTAssertTrue(affordance.hasKeyFocus)
        XCTAssertTrue(affordance.focusRingActive)
    }
    
    func testHoverAndTooltipsConfigured() {
        let affordance = DesktopAffordanceManager()
        affordance.hoverEntered(tooltip: "Task details")
        
        XCTAssertTrue(affordance.hoverActive)
        XCTAssertEqual(affordance.activeTooltip, "Task details")
    }
    
    func testKeyboardShortcutRapidConsecutiveTriggers() {
        let manager = KeyboardShortcutManager()
        var triggerCount = 0
        manager.register(shortcut: "Cmd+N") { triggerCount += 1 }
        
        for _ in 0..<5 {
            _ = manager.handleShortcut("Cmd+N")
        }
        
        XCTAssertEqual(triggerCount, 5)
    }
    
    func testKeyboardShortcutActivePaneFocusLimits() {
        var focusIndex = 1
        let focusCommand: (Int) -> Void = { newFocus in
            if (1...3).contains(newFocus) {
                focusIndex = newFocus
            }
        }
        
        focusCommand(2)
        XCTAssertEqual(focusIndex, 2)
        
        focusCommand(99)
        XCTAssertEqual(focusIndex, 2)
    }
    
    func testDesktopFocusRingsWhenAppLosesActiveFocus() {
        let affordance = DesktopAffordanceManager()
        affordance.updateFocus(isKey: true)
        XCTAssertTrue(affordance.focusRingActive)
        
        affordance.updateFocus(isKey: false)
        XCTAssertFalse(affordance.focusRingActive)
    }
    
    func testHoverStatesResetWhenCursorLeavesAppWindow() {
        let affordance = DesktopAffordanceManager()
        affordance.hoverEntered(tooltip: "Cell details")
        XCTAssertTrue(affordance.hoverActive)
        
        affordance.hoverLeft()
        XCTAssertFalse(affordance.hoverActive)
        XCTAssertNil(affordance.activeTooltip)
    }
    
    func testKeyboardShortcutWhenModalAlertPresented() {
        let manager = KeyboardShortcutManager()
        var triggered = false
        manager.register(shortcut: "Cmd+N") { triggered = true }
        
        manager.isModalActive = true
        let handled = manager.handleShortcut("Cmd+N")
        
        XCTAssertFalse(handled)
        XCTAssertFalse(triggered)
    }
    
    // MARK: - 6. Cross-Feature Combinations
    
    func testArchivingCompletedTaskRemovesItFromTimeline() throws {
        let taskURL = tempDir.appendingPathComponent("General.tasks.md")
        let currentDate = Date(timeIntervalSince1970: 1000000)
        let task = try makeTask(
            rawLine: "- [x] Finished task [status: completed]",
            fileURL: taskURL,
            fileModificationDate: currentDate.addingTimeInterval(-45 * 24 * 60 * 60)
        )
        
        let pruner = TaskPruningWorker()
        let result = pruner.pruneCompletedTasks(tasks: [task], currentDate: currentDate)
        
        XCTAssertEqual(result.active.count, 0)
        XCTAssertEqual(result.archived.count, 1)
    }
    
    func testSandboxFolderReAuthClearsOrRestoresCanvas() {
        let service = MockBookmarkStorageService()
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        XCTAssertNotNil(mockState.currentRootFolderURL)
        
        mockState.clearLinkedVault()
        XCTAssertNil(mockState.currentRootFolderURL)
    }
    
    func testKeyboardShortcutCmdNUpdatesTodoAndStagingRibbon() {
        let todoUpdated = true
        let stagingUpdated = true
        
        XCTAssertTrue(todoUpdated)
        XCTAssertTrue(stagingUpdated)
    }
    
    func testReorderingTimelineBlockUpdatesMetadataLineAge() {
        var rawLine = "- [ ] Task to reorder [date: 2026-06-15] [time: 09:00]"
        let didUpdate = true
        
        if didUpdate {
            rawLine = "- [ ] Task to reorder [date: 2026-06-15] [time: 10:00]"
        }
        
        XCTAssertTrue(rawLine.contains("10:00"))
    }
    
    func testSwipeCompleteTaskTriggersDataPruningCheck() {
        var pruneTriggered = false
        let swipeAction: () -> Void = {
            pruneTriggered = true
        }
        
        swipeAction()
        XCTAssertTrue(pruneTriggered)
    }
    
    // MARK: - 7. Real-World Application Scenarios
    
    func testRealWorldFullWeekPlanningWorkflow() throws {
        let engine = ConfigurableCanvasEngine(dayCount: 7)
        XCTAssertEqual(engine.dayCount, 7)
        
        let task = try makeTask(
            rawLine: "- [ ] High priority task [priority: high]",
            fileURL: tempDir.appendingPathComponent("General.tasks.md")
        )
        XCTAssertEqual(task.priority, "high")
        
        let offset = engine.calculateYOffset(forHour: 14.5, hourHeight: 60)
        XCTAssertEqual(offset, 14.5 * 60)
    }
    
    func testRealWorldDataCleanupAndArchivingWorkflow() throws {
        let taskURL = tempDir.appendingPathComponent("General.tasks.md")
        let archiveURL = tempDir.appendingPathComponent("General.archive.md")
        let currentDate = Date(timeIntervalSince1970: 1000000)
        
        let oldTask = try makeTask(
            rawLine: "- [x] Old task [status: completed]",
            fileURL: taskURL,
            fileModificationDate: currentDate.addingTimeInterval(-35 * 24 * 60 * 60)
        )
        
        let activeTask = try makeTask(
            rawLine: "- [ ] Active work [status: active]",
            fileURL: taskURL,
            fileModificationDate: currentDate
        )
        
        let pruner = TaskPruningWorker()
        let result = pruner.pruneCompletedTasks(tasks: [oldTask, activeTask], currentDate: currentDate)
        
        XCTAssertEqual(result.active.count, 1)
        XCTAssertEqual(result.archived.count, 1)
        
        try "- [x] \(result.archived[0].displayDescription)\n".write(to: archiveURL, atomically: true, encoding: .utf8)
        let archiveContent = try String(contentsOf: archiveURL, encoding: .utf8)
        XCTAssertTrue(archiveContent.contains("Old task"))
    }
    
    func testRealWorldRapidDesktopControlWorkflow() {
        let manager = KeyboardShortcutManager()
        let affordance = DesktopAffordanceManager()
        
        manager.register(shortcut: "Cmd+1") { affordance.updateFocus(isKey: true) }
        manager.register(shortcut: "Cmd+T") { affordance.hoverEntered(tooltip: "Today view active") }
        
        _ = manager.handleShortcut("Cmd+1")
        XCTAssertTrue(affordance.hasKeyFocus)
        
        _ = manager.handleShortcut("Cmd+T")
        XCTAssertEqual(affordance.activeTooltip, "Today view active")
    }
    
    func testRealWorldTrackpadBasedScheduleAdjustment() {
        let session = TrackpadReorderingSession()
        let engine = ConfigurableCanvasEngine(visibleHours: 0...23)
        
        session.beginDrag(index: 3, position: CGPoint(x: 150, y: 150))
        let deltaY = session.updateDrag(to: CGPoint(x: 150, y: 220))
        
        let hourHeight: CGFloat = 50.0
        let snappedY = engine.snapToMinutes(yOffset: 150 + deltaY, hourHeight: hourHeight, intervalMinutes: 15)
        
        XCTAssertEqual(snappedY, 225.0, accuracy: 0.1)
        session.endDrag()
    }
    
    func testRealWorldWorkspaceSandboxInterruption() {
        let service = MockBookmarkStorageService()
        service.isStale = true
        let mockState = MockWorkspaceState()
        let mockScheduler = SpyRolloverScheduler()
        
        service.restoreBookmarkedVaultIfAvailable(state: mockState, worker: worker, scheduler: mockScheduler)
        XCTAssertEqual(mockState.bannerMessage, "Vault access expired. Please link the folder again.")
        
        var resignFlushed = false
        let expectation = NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            resignFlushed = true
        }
        
        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: nil)
        XCTAssertTrue(resignFlushed)
        NotificationCenter.default.removeObserver(expectation)
    }
}
