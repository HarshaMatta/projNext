import XCTest
import SwiftUI
@testable import Next

final class MacShortcutSizingTests: XCTestCase {
    private var tempDir: URL!
    private var store: WorkspaceStore!
    private var worker: FakeVaultWorker!
    
    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        tempDir = try makeTemporaryDirectory()
        let generalTasksURL = tempDir.appendingPathComponent("General.tasks.md")
        try "".write(to: generalTasksURL, atomically: true, encoding: .utf8)
        worker = FakeVaultWorker(tasks: [], generalTasksURL: generalTasksURL)
        store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: tempDir)
        store.isInitialized = true
    }
    
    @MainActor
    override func tearDown() async throws {
        store = nil
        worker = nil
        tempDir = nil
        try await super.tearDown()
    }
    
    @MainActor
    func testAppDoesNotEnforceLegacyMinimumWindowDimensions() throws {
        let contentView = ContentView(workspaceStore: store, selectedTab: .constant(.todo))
            .environmentObject(AppearanceController())
            .environmentObject(WalkthroughController())
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        let hostingController = NSHostingController(rootView: contentView)
        window.contentViewController = hostingController
        window.layoutIfNeeded()
        
        XCTAssertLessThan(window.contentMinSize.width, 1000, "The legacy 1000pt minimum width should be removed")
        XCTAssertLessThan(window.contentMinSize.height, 650, "The legacy 650pt minimum height should be removed")
    }
    
    @MainActor
    func testKeyboardShortcutsRegistered() throws {
        let walkthrough = WalkthroughController()
        let view = MacAppRootView(store: store, walkthroughController: walkthrough)
            .environmentObject(AppearanceController())
            .environmentObject(walkthrough)
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        let hostingController = NSHostingController(rootView: view)
        window.contentViewController = hostingController
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        
        // Simulate Command-Option-I key down event (Toggle Inspector)
        let inspectorEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .option],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "i",
            charactersIgnoringModifiers: "i",
            isARepeat: false,
            keyCode: 34 // keyCode for 'i'
        )
        
        XCTAssertNotNil(inspectorEvent)
        let inspectorHandled = window.performKeyEquivalent(with: inspectorEvent!)
        XCTAssertTrue(inspectorHandled, "Command-Option-I shortcut should be registered and handled")
    }
}
