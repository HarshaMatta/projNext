#if os(macOS)
import XCTest
import SwiftUI
import AppKit
import NextCore
@testable import Next

final class MenuBarControllerTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!

    @MainActor
    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
        store.isInitialized = true
    }

    @MainActor
    override func tearDown() {
        store = nil
        worker = nil
        tempDir = nil
        super.tearDown()
    }

    @MainActor
    func testMenuBarControllerInitializesSharedInstance() {
        let controller = MenuBarController(workspaceStore: store, showsStatusItem: false)
        XCTAssertNotNil(MenuBarController.shared)
        XCTAssertTrue(MenuBarController.shared === controller)
    }

    @MainActor
    func testFindMainWindowDistinguishesDocumentWindowFromPanelsAndSettings() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.identifier = NSUserInterfaceItemIdentifier("settings")

        let mainWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        mainWindow.identifier = NSUserInterfaceItemIdentifier("main")

        XCTAssertNil(MenuBarController.findMainWindow(in: [panel, settingsWindow]))

        let found = MenuBarController.findMainWindow(in: [panel, settingsWindow, mainWindow])
        XCTAssertEqual(found, mainWindow)
    }

    @MainActor
    func testFindMainWindowExcludesSwiftUISettingsIdentifierCaseInsensitively() {
        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")

        XCTAssertNil(MenuBarController.findMainWindow(in: [settingsWindow]))
    }

    @MainActor
    func testFindMainWindowPrefersRegisteredIdentifier() {
        let fallbackWindow = makeDocumentWindow(identifier: "other")
        let mainWindow = makeDocumentWindow(identifier: MenuBarController.mainWindowIdentifier.rawValue)

        XCTAssertEqual(MenuBarController.findMainWindow(in: [fallbackWindow, mainWindow]), mainWindow)
    }

    @MainActor
    func testFindMainWindowFindsMiniaturizedMainWindow() {
        let mainWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        mainWindow.identifier = NSUserInterfaceItemIdentifier("main")

        let windows = [mainWindow]
        let found = MenuBarController.findMainWindow(in: windows)
        XCTAssertEqual(found, mainWindow)
    }

    @MainActor
    func testMenuBarExtraContentViewCallsOnOpenNext() {
        var didCallOpenNext = false
        let view = MenuBarExtraContentView(
            workspaceStore: store,
            onOpenNext: {
                didCallOpenNext = true
            }
        )

        XCTAssertNotNil(view)
        view.onOpenNext?()
        XCTAssertTrue(didCallOpenNext)
    }

    @MainActor
    func testOpenNextFocusesExistingMainWindowAndPublishesTodayRoute() {
        let mainWindow = makeDocumentWindow(identifier: MenuBarController.mainWindowIdentifier.rawValue)
        var didActivate = false
        var openedURL: URL?
        let controller = MenuBarController(
            workspaceStore: store,
            windowsProvider: { [mainWindow] },
            activateApplication: { didActivate = true },
            showsStatusItem: false,
            openExternalURL: { openedURL = $0 }
        )
        let routeExpectation = expectation(forNotification: .widgetDeepLinkReceived, object: nil) { note in
            note.object as? WidgetDeepLink == .todoToday()
        }

        controller.openNext()

        wait(for: [routeExpectation], timeout: 1)
        XCTAssertTrue(didActivate)
        XCTAssertTrue(mainWindow.isVisible)
        XCTAssertNil(openedURL, "An existing window should route in-process instead of reopening the app URL")
    }

    @MainActor
    func testOpenNextUsesRegisteredSceneActionWhenAllWindowsAreClosed() {
        var windows: [NSWindow] = []
        var didRequestWindow = false
        var didActivate = false
        var openedURL: URL?
        let controller = MenuBarController(
            workspaceStore: store,
            windowsProvider: { windows },
            activateApplication: { didActivate = true },
            showsStatusItem: false,
            openExternalURL: { openedURL = $0 }
        )
        controller.registerMainWindow(nil) {
            didRequestWindow = true
            windows = [self.makeDocumentWindow(identifier: MenuBarController.mainWindowIdentifier.rawValue)]
        }
        let routeExpectation = expectation(forNotification: .widgetDeepLinkReceived, object: nil) { note in
            note.object as? WidgetDeepLink == .todoToday()
        }

        controller.openNext()

        wait(for: [routeExpectation], timeout: 1)
        XCTAssertTrue(didRequestWindow)
        XCTAssertTrue(didActivate)
        XCTAssertNil(openedURL, "The URL fallback should not run when SwiftUI can create the window")
    }

    @MainActor
    func testMenuBarExtraTaskToggling() throws {
        let fileURL = tempDir.appendingPathComponent("General.tasks.md")
        let task = try makeTask(
            rawLine: "- [ ] Sample Task",
            fileURL: fileURL
        )
        store.applyOptimisticTasks([task])

        XCTAssertFalse(task.isCompletedCheckbox)
        store.toggleTaskCompletion(taskID: task.id)
        let updatedTask = store.allTasks.first { $0.id == task.id }
        XCTAssertTrue(updatedTask?.isCompletedCheckbox == true)
    }

    @MainActor
    private func makeDocumentWindow(identifier: String) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.identifier = NSUserInterfaceItemIdentifier(identifier)
        return window
    }
}
#endif
