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
    func testAppMinimumWindowDimensionsEnforced() throws {
        let contentView = ContentView()
            .environmentObject(AppearanceController())
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        let hostingController = NSHostingController(rootView: contentView)
        window.contentViewController = hostingController
        window.layoutIfNeeded()
        
        // Assert that the native AppKit window minimum size matches the required 1000x650 limits
        XCTAssertEqual(window.contentMinSize.width, 1000, "Window minimum width should be 1000pt")
        XCTAssertEqual(window.contentMinSize.height, 650, "Window minimum height should be 650pt")
    }
    
    @MainActor
    func testKeyboardShortcutsRegistered() throws {
        let view = MacAppRootView(store: store)
            .environmentObject(AppearanceController())
        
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
        
        // Simulate Command-Option-S key down event
        let sidebarEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .option],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "s",
            charactersIgnoringModifiers: "s",
            isARepeat: false,
            keyCode: 1 // keyCode for 's'
        )
        
        XCTAssertNotNil(sidebarEvent)
        let sidebarHandled = window.performKeyEquivalent(with: sidebarEvent!)
        XCTAssertTrue(sidebarHandled, "Command-Option-S shortcut should be registered and handled")
        
        // Simulate Command-Option-I key down event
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
