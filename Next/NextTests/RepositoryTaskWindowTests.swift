#if os(macOS)
import XCTest
import SwiftUI
import AppKit
import NextDomain
@testable import Next

@MainActor final class RepositoryTaskWindowTests: XCTestCase {
    private func open(accessible: Bool = false) async throws -> (NSWindow, RepositoryWorkspaceModel) {
        let repo = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        try await repo.cacheConfirmed(SyntheticWorkspaceSeed.records())
        let model = RepositoryWorkspaceModel(repository: repo); await model.refresh()
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1100, height: 850), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: RepositoryWorkspaceView(model: model, runID: "hosted-keyboard").environment(\.dynamicTypeSize, accessible ? .accessibility3 : .large).environment(\.accessibilityReduceMotion, accessible))
        window.setContentSize(NSSize(width: 1100, height: 850))
        window.contentViewController?.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 850)
        window.makeKeyAndOrderFront(nil); window.layoutIfNeeded(); NSApp.activate(ignoringOtherApps: true)
        await wait("Task list mounted at usable size") { window.isKeyWindow && window.contentView!.bounds.height >= 600 && self.find("task-list", window) != nil }
        return (window, model)
    }
    private func find(_ identifier: String, _ window: NSWindow) -> NSObject? {
        var visited = Set<ObjectIdentifier>()
        func visit(_ value: Any) -> NSObject? {
            guard let object = value as? NSObject, visited.insert(ObjectIdentifier(object)).inserted else { return nil }
            if object.responds(to: NSSelectorFromString("accessibilityIdentifier")), object.value(forKey: "accessibilityIdentifier") as? String == identifier { return object }
            if object.responds(to: NSSelectorFromString("accessibilityChildren")), let children = object.value(forKey: "accessibilityChildren") as? [Any] {
                for child in children { if let found = visit(child) { return found } }
            }
            return nil
        }
        for root in [window.contentView, window.attachedSheet?.contentView].compactMap({ $0 }) { if let found = visit(root) { return found } }
        return nil
    }
    private func value(_ identifier: String, _ window: NSWindow) -> String {
        guard let object = find(identifier, window), object.responds(to: NSSelectorFromString("accessibilityValue")) else { return "" }
        return object.value(forKey: "accessibilityValue") as? String ?? ""
    }
    private func wait(_ message: String, _ condition: @escaping () -> Bool) async {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = await XCTWaiter.fulfillment(of: [expected], timeout: 12)
        if result != .completed {
            var lines: [String] = [], visited = Set<ObjectIdentifier>()
            func dump(_ value: Any, _ depth: Int) {
                guard depth < 20, let object = value as? NSObject, visited.insert(ObjectIdentifier(object)).inserted else { return }
                let id = object.responds(to: NSSelectorFromString("accessibilityIdentifier")) ? String(describing: object.value(forKey: "accessibilityIdentifier")) : "no-id"
                lines.append("\(depth) \(type(of: object)) \(id)")
                if object.responds(to: NSSelectorFromString("accessibilityChildren")), let children = object.value(forKey: "accessibilityChildren") as? [Any] { for child in children { dump(child, depth + 1) } }
            }
            for window in NSApp.windows { if let view = window.contentView { dump(view, 0) } }
            let a = XCTAttachment(string: message + "\n" + lines.joined(separator: "\n")); a.name = "mac-AX-failure-" + message; a.lifetime = .keepAlways; add(a)
        }
        XCTAssertEqual(result, .completed, message + " · windows: " + NSApp.windows.map { "\($0.frame) firstResponder=\(String(describing: $0.firstResponder)) sheet=\(String(describing: $0.attachedSheet))" }.joined(separator: "; "))
    }
    private func event(_ window: NSWindow, code: UInt16, characters: String, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    private func key(_ window: NSWindow, code: UInt16, characters: String) throws {
        let target = window.attachedSheet ?? window, e = try event(target, code: code, characters: characters)
        if window.attachedSheet != nil && (code == 36 || code == 53), target.performKeyEquivalent(with: e) { return }
        NSApp.sendEvent(e)
    }
    private func capture(_ window: NSWindow, name: String) throws {
        let view = try XCTUnwrap(window.contentView), bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size); image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testActualWindowArrowReturnEscapeCompletionAndFocus() async throws {
        let (window, model) = try await open(); defer { window.close() }
        try key(window, code: 125, characters: String(UnicodeScalar(NSDownArrowFunctionKey)!))
        await wait("Arrow selects Inbox task") { self.find("selection-synthetic:task:b", window) != nil }
        try key(window, code: 36, characters: "\r")
        await wait("Return opens editor") { self.find("task-editor-title", window) != nil }
        XCTAssertNotNil((window.attachedSheet ?? window).firstResponder)
        try capture(window.attachedSheet ?? window, name: "mac-editor-focused")
        try key(window, code: 53, characters: "\u{1b}")
        await wait("Escape dismisses editor") { self.find("task-editor-title", window) == nil }
        try key(window, code: 49, characters: " ")
        await wait("Space durably stages completion") { model.snapshot?.outbox.count == 1 }
        XCTAssertEqual(model.snapshot?.outbox.first?.request.action, .completeTask)
        try capture(window, name: "mac-completion-pending")
    }
    func testActualWindowQuickCaptureShortcutAndReturnSave() async throws {
        let (window, model) = try await open(); defer { window.close() }
        let shortcut = try event(window, code: 45, characters: "n", modifiers: [.command, .shift])
        XCTAssertTrue(window.performKeyEquivalent(with: shortcut))
        await wait("Shortcut opens capture") { self.find("task-editor-title", window) != nil }
        let responder = (window.attachedSheet ?? window).firstResponder as? NSTextView
        XCTAssertNotNil(responder); responder?.insertText("Mac keyboard capture")
        await wait("Native field editor contains typed capture") { responder?.string == "Mac keyboard capture" }
        try key(window, code: 36, characters: "\r")
        await wait("Return saves capture") { model.tasks.contains { $0.content.title == "Mac keyboard capture" } }
        XCTAssertEqual(model.snapshot?.outbox.count, 1)
        try capture(window, name: "mac-keyboard-capture")
    }
    func testActualWindowSiblingReorderAndDeleteRequireConfirmation() async throws {
        let (window, model) = try await open(); defer { window.close() }
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        try key(window, code: 125, characters: down); try key(window, code: 125, characters: down)
        await wait("Second arrow selects project task") { self.find("selection-synthetic:task:a", window) != nil }
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 125, characters: down, modifiers: [.command, .option])))
        await wait("Reorder opens explicit review") { self.find("confirm-local-action", window) != nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try key(window, code: 36, characters: "\r")
        await wait("Reorder commits one group") { model.snapshot?.actionGroups.count == 1 }
        let group = try XCTUnwrap(model.snapshot?.actionGroups.first)
        XCTAssertEqual(group.group.preview.effects.count, 2)
        await model.cancelGroup(group.group.operationId)
        try key(window, code: 51, characters: "\u{7f}")
        await wait("Delete opens explicit review") { self.find("confirm-local-action", window) != nil }
        XCTAssertEqual(model.snapshot?.actionGroups.count, 1)
        try capture(window.attachedSheet ?? window, name: "mac-delete-confirmation")
        try key(window, code: 53, characters: "\u{1b}")
        await wait("Delete cancellation dismisses review") { self.find("confirm-local-action", window) == nil }
        XCTAssertTrue(model.tasks.contains { $0.id == SyntheticWorkspaceSeed.conflictTaskID })
    }
    func testLargeTypeReduceMotionKeepsControlsAccessible() async throws {
        let (window, _) = try await open(accessible: true); defer { window.close() }
        XCTAssertGreaterThanOrEqual(window.contentView!.bounds.width, 720)
        await wait("Large type capture remains accessible") { self.find("add-task", window) != nil }
        try capture(window, name: "mac-large-type-reduce-motion")
    }
}
#endif
