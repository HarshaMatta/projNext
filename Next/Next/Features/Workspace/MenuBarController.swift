import SwiftUI
import NextCore

#if os(macOS)
import AppKit
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    static weak var shared: MenuBarController?
    static let mainWindowIdentifier = NSUserInterfaceItemIdentifier("Next.MainWindow")

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let workspaceStore: WorkspaceStore
    private let windowsProvider: () -> [NSWindow]
    private let activateApplication: () -> Void
    private let openExternalURL: (URL) -> Void
    private weak var registeredMainWindow: NSWindow?
    private var openMainWindow: (() -> Void)?

    init(
        workspaceStore: WorkspaceStore,
        windowsProvider: (() -> [NSWindow])? = nil,
        activateApplication: (() -> Void)? = nil,
        showsStatusItem: Bool = true,
        openExternalURL: @escaping (URL) -> Void = { url in
            NSWorkspace.shared.open(url)
        }
    ) {
        self.workspaceStore = workspaceStore
        self.windowsProvider = windowsProvider ?? { NSApplication.shared.windows }
        self.activateApplication = activateApplication ?? {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        self.openExternalURL = openExternalURL
        super.init()
        Self.shared = self
        if showsStatusItem {
            setupStatusItem()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "Next")
            button.toolTip = "Next — Today's Tasks"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp])
        }
        self.statusItem = item
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if let popover = popover, popover.isShown {
            closePopover()
        } else {
            showPopover(button: button)
        }
    }

    func showPopover(button: NSStatusBarButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let contentView = MenuBarExtraContentView(
            workspaceStore: workspaceStore,
            onOpenNext: { [weak self] in
                self?.openNext()
            }
        )
        .locationThemed()

        let hostingController = NSHostingController(rootView: contentView)
        popover.contentViewController = hostingController
        self.popover = popover

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func closePopover() {
        popover?.performClose(nil)
        popover = nil
    }

    func openNext() {
        closePopover()

        let route = WidgetDeepLink.todoToday()
        if presentExistingMainWindow() {
            publish(route)
            return
        }

        if let openMainWindow {
            activateApplication()
            openMainWindow()
            focusNewMainWindow(route: route, attemptsRemaining: 10)
        } else {
            // This path is retained for unusual early-lifecycle cases where the
            // SwiftUI scene has not registered its openWindow action yet.
            openExternalURL(route.url)
        }
    }

    func registerMainWindow(_ window: NSWindow?, openWindow: @escaping () -> Void) {
        openMainWindow = openWindow
        guard let window else { return }
        window.identifier = Self.mainWindowIdentifier
        registeredMainWindow = window
    }

    @discardableResult
    private func presentExistingMainWindow() -> Bool {
        let window = registeredMainWindow ?? Self.findMainWindow(in: windowsProvider())
        guard let window else { return false }

        registeredMainWindow = window
        activateApplication()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        return true
    }

    private func focusNewMainWindow(route: WidgetDeepLink, attemptsRemaining: Int) {
        if presentExistingMainWindow() {
            publish(route)
            return
        }

        guard attemptsRemaining > 0 else {
            openExternalURL(route.url)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.focusNewMainWindow(route: route, attemptsRemaining: attemptsRemaining - 1)
        }
    }

    private func publish(_ route: WidgetDeepLink) {
        NotificationCenter.default.post(name: .widgetDeepLinkReceived, object: route)
    }

    static func findMainWindow(in windows: [NSWindow]) -> NSWindow? {
        if let mainWindow = windows.first(where: {
            $0.identifier == mainWindowIdentifier && isMainWindowCandidate($0)
        }) {
            return mainWindow
        }

        return windows.first(where: isMainWindowCandidate)
    }

    private static func isMainWindowCandidate(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel),
              window.level == .normal,
              window.sheetParent == nil,
              window.styleMask.contains(.titled)
        else { return false }

        let identity = [window.identifier?.rawValue, window.title]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        return !identity.contains("settings") && !identity.contains("preferences")
    }

    deinit {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
    }

    // MARK: - NSPopoverDelegate
    func popoverDidClose(_ notification: Notification) {
        popover = nil
    }
}

/// Bridges the SwiftUI scene's `openWindow` action and concrete NSWindow back to
/// the AppKit status-item controller. The retained action continues to work after
/// the user closes the last main window.
struct MainWindowRegistrationView: NSViewRepresentable {
    @Environment(\.openWindow) private var openWindow
    let controller: MenuBarController

    func makeNSView(context: Context) -> MainWindowObservingView {
        let view = MainWindowObservingView()
        view.onWindowChange = register
        return view
    }

    func updateNSView(_ nsView: MainWindowObservingView, context: Context) {
        nsView.onWindowChange = register
        register(nsView.window)
    }

    private func register(_ window: NSWindow?) {
        controller.registerMainWindow(window) {
            openWindow(id: "main")
        }
    }
}

final class MainWindowObservingView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}
#endif
