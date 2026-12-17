import XCTest
import SwiftUI
@testable import Next

final class MacShortcutSizingTests: XCTestCase {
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
        // ARC owns this window; close must not release it a second time.
        window.isReleasedWhenClosed = false
        let hostingController = NSHostingController(rootView: contentView)
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 1200, height: 800))
        hostingController.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        
        XCTAssertLessThan(window.contentMinSize.width, 1000, "The legacy 1000pt minimum width should be removed")
        XCTAssertLessThan(window.contentMinSize.height, 650, "The legacy 650pt minimum height should be removed")
        window.close()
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

    @MainActor
    func testAIWorkspaceRendersHeaderPrivacyEmptyStateAndComposer() throws {
        let defaultsName = "MacAIWorkspaceSmokeTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defaults.removePersistentDomain(forName: defaultsName)
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }

        let appearance = AppearanceController(defaults: defaults)
        let walkthrough = WalkthroughController()
        let aiStore = AIWorkspaceStore(
            provider: MockAIProvider(),
            conversationStore: AIConversationStore(defaults: defaults)
        )
        let view = AIWorkspaceView(
            aiWorkspaceStore: aiStore,
            workspaceStore: store,
            isChatInputFocused: .constant(false)
        )
        .environmentObject(appearance)
        .environmentObject(walkthrough)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        // ARC owns this window; close must not release it a second time.
        window.isReleasedWhenClosed = false
        let hostingController = NSHostingController(rootView: view)
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 1100, height: 760))
        hostingController.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        let renderedView = hostingController.view
        let bitmap = try XCTUnwrap(renderedView.bitmapImageRepForCachingDisplay(in: renderedView.bounds))
        renderedView.cacheDisplay(in: renderedView.bounds, to: bitmap)

        XCTAssertTrue(regionContainsInk(NSRect(x: 0, y: 600, width: 1100, height: 160), in: bitmap, viewBounds: renderedView.bounds), "AI header did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 0, y: 520, width: 1100, height: 100), in: bitmap, viewBounds: renderedView.bounds), "Privacy banner did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 0, y: 120, width: 340, height: 400), in: bitmap, viewBounds: renderedView.bounds), "Conversation sidebar did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 340, y: 150, width: 760, height: 370), in: bitmap, viewBounds: renderedView.bounds), "AI empty state did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 340, y: 0, width: 760, height: 170), in: bitmap, viewBounds: renderedView.bounds), "AI composer did not render")
        window.close()
    }

    @MainActor
    func testMacAppRootKeepsCompleteAIWorkspaceVisibleInSplitLayout() throws {
        let defaultsName = "MacAIEndToEndLayoutTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defaults.removePersistentDomain(forName: defaultsName)
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }

        let appearance = AppearanceController(defaults: defaults)
        let walkthrough = WalkthroughController()
        let aiStore = AIWorkspaceStore(
            provider: MockAIProvider(),
            conversationStore: AIConversationStore(defaults: defaults)
        )
        let view = MacAppRootView(
            store: store,
            selectedTab: .constant(.ai),
            walkthroughController: walkthrough,
            aiWorkspaceStore: aiStore
        )
        .environmentObject(appearance)
        .environmentObject(walkthrough)

        let bounds = NSRect(x: 0, y: 0, width: 1600, height: 950)
        let bitmap = try XCTUnwrap(renderedBitmap(for: view, size: bounds.size))

        XCTAssertTrue(regionContainsInk(NSRect(x: 250, y: 800, width: 980, height: 150), in: bitmap, viewBounds: bounds), "AI header disappeared inside the app split view")
        XCTAssertTrue(regionContainsInk(NSRect(x: 250, y: 715, width: 980, height: 100), in: bitmap, viewBounds: bounds), "AI privacy banner disappeared inside the app split view")
        XCTAssertTrue(regionContainsInk(NSRect(x: 250, y: 120, width: 330, height: 580), in: bitmap, viewBounds: bounds), "Chat-history sidebar did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 580, y: 170, width: 650, height: 520), in: bitmap, viewBounds: bounds), "AI landing actions did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 580, y: 0, width: 650, height: 180), in: bitmap, viewBounds: bounds), "AI composer disappeared inside the app split view")
    }

    @MainActor
    func testPopulatedThreadAndProposalReviewFixturesRender() throws {
        let proposal = AITaskProposal(items: [
            AITaskProposalItem(
                displayText: "Draft launch brief",
                proposedTaskLine: "- [ ] Draft launch brief [status: active]",
                preferredProjectTitle: "General",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: "Schedule kickoff",
                proposedTaskLine: "- [ ] Schedule kickoff [status: active] [date: 2026-08-27]",
                preferredProjectTitle: "General",
                operation: .create
            )
        ])
        let conversation = Conversation(
            title: "Launch planning",
            messages: [
                ChatMessage(sender: .user, text: "Plan the launch"),
                ChatMessage(sender: .assistant, text: "Task proposal ready for review.", proposal: proposal)
            ]
        )
        let thread = VStack(spacing: 12) {
            ForEach(conversation.messages) { message in
                AIChatMessageBubble(
                    message: message,
                    workspaceStore: self.store,
                    confirmProposal: { _ in true },
                    discardProposal: { _ in },
                    regenerateProposal: { _ in true },
                    retryMessage: { _ in }
                )
            }
        }
        .padding()
        let threadBitmap = try XCTUnwrap(renderedBitmap(for: thread, size: NSSize(width: 800, height: 520)))
        XCTAssertTrue(
            regionContainsInk(NSRect(x: 0, y: 0, width: 800, height: 520), in: threadBitmap, viewBounds: NSRect(x: 0, y: 0, width: 800, height: 520)),
            "Populated AI thread did not render"
        )

        let review = AIProposalCardView(
            proposal: proposal,
            workspaceStore: store,
            confirm: { _ in true },
            regenerate: { true },
            close: {}
        )
        let reviewBounds = NSRect(x: 0, y: 0, width: 620, height: 680)
        let reviewBitmap = try XCTUnwrap(renderedWindowBitmap(for: review, size: reviewBounds.size))
        XCTAssertTrue(regionContainsInk(NSRect(x: 0, y: 540, width: 620, height: 140), in: reviewBitmap, viewBounds: reviewBounds), "Proposal review header did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 0, y: 120, width: 620, height: 420), in: reviewBitmap, viewBounds: reviewBounds), "Proposal review rows did not render")
        XCTAssertTrue(regionContainsInk(NSRect(x: 0, y: 0, width: 620, height: 120), in: reviewBitmap, viewBounds: reviewBounds), "Proposal review footer did not render")
    }

    @MainActor
    private func renderedBitmap<Content: View>(for content: Content, size: NSSize) -> NSBitmapImageRep? {
        let renderer = ImageRenderer(content: content.frame(width: size.width, height: size.height))
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let data = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: data)
    }

    @MainActor
    private func renderedWindowBitmap<Content: View>(for content: Content, size: NSSize) -> NSBitmapImageRep? {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        let hostingController = NSHostingController(rootView: content.frame(width: size.width, height: size.height))
        window.contentViewController = hostingController
        window.setContentSize(size)
        hostingController.view.frame = NSRect(origin: .zero, size: size)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let renderedView = hostingController.view
        guard let bitmap = renderedView.bitmapImageRepForCachingDisplay(in: renderedView.bounds) else { return nil }
        renderedView.cacheDisplay(in: renderedView.bounds, to: bitmap)
        return bitmap
    }

    private func regionContainsInk(
        _ region: NSRect,
        in bitmap: NSBitmapImageRep,
        viewBounds: NSRect
    ) -> Bool {
        let scaleX = CGFloat(bitmap.pixelsWide) / viewBounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / viewBounds.height
        let minX = max(0, Int(region.minX * scaleX))
        let maxX = min(bitmap.pixelsWide - 1, Int(region.maxX * scaleX))
        let minY = max(0, Int(region.minY * scaleY))
        let maxY = min(bitmap.pixelsHigh - 1, Int(region.maxY * scaleY))

        for y in stride(from: minY, through: maxY, by: 3) {
            for x in stride(from: minX, through: maxX, by: 3) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let luminance = (0.2126 * color.redComponent) + (0.7152 * color.greenComponent) + (0.0722 * color.blueComponent)
                if color.alphaComponent > 0.5, luminance < 0.62 { return true }
            }
        }
        return false
    }
}
