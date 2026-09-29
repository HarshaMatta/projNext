import NextCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

enum AdaptiveLayoutPolicy {
    static func usesDesktopLayout(horizontalSizeClass: UserInterfaceSizeClass?) -> Bool {
        #if os(macOS)
        true
        #elseif os(iOS)
        horizontalSizeClass == .regular
        #else
        false
        #endif
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @EnvironmentObject private var walkthroughController: WalkthroughController
    @EnvironmentObject private var handoffController: HandoffController
    @Binding var selectedTab: WorkspaceTab
    @Environment(\.scenePhase) private var scenePhase

    init(
        workspaceStore: WorkspaceStore,
        aiWorkspaceStore: AIWorkspaceStore,
        selectedTab: Binding<WorkspaceTab>
    ) {
        self.workspaceStore = workspaceStore
        self.aiWorkspaceStore = aiWorkspaceStore
        self._selectedTab = selectedTab
    }

    init(workspaceStore: WorkspaceStore, selectedTab: Binding<WorkspaceTab>) {
        self.init(
            workspaceStore: workspaceStore,
            aiWorkspaceStore: AIWorkspaceStore(),
            selectedTab: selectedTab
        )
    }

    @State private var isQuickAddPresented = false

    private var layoutPlatform: WorkspaceLayoutPlatform {
        #if os(macOS)
        .mac
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
        #else
        .other
        #endif
    }

    private func layoutMode(for width: CGFloat) -> WorkspaceLayoutMode {
        #if DEBUG && os(macOS)
        if NextLayoutTrace.variant == .staticMode { return .macDesktop }
        #endif
        return WorkspaceLayoutPolicy.resolve(platform: layoutPlatform, width: width)
    }

    @ViewBuilder
    private func workspaceContent(layoutMode: WorkspaceLayoutMode) -> some View {
        if layoutMode.usesDesktopWorkspace {
            DesktopAppRootView(
                store: workspaceStore,
                selectedTab: $selectedTab,
                walkthroughController: walkthroughController,
                aiWorkspaceStore: aiWorkspaceStore
            )
        } else {
            MobileAppRootView(
                workspaceStore: workspaceStore,
                walkthroughController: walkthroughController,
                aiWorkspaceStore: aiWorkspaceStore,
                selectedTab: $selectedTab
            )
        }
    }

    #if os(macOS)
    /// Stable macOS layout path — no GeometryReader, so layout mode is never
    /// recalculated during an AppKit constraint pass. `.macDesktop` is the
    /// correct value for any macOS window at the standard 1180pt+ default size.
    @ViewBuilder
    private var macOSWorkspaceContent: some View {
        #if DEBUG
        let mode: WorkspaceLayoutMode = NextLayoutTrace.variant == .staticMode ? .macDesktop : layoutMode(for: 1280)
        #else
        let mode: WorkspaceLayoutMode = .macDesktop
        #endif
        workspaceContent(layoutMode: mode)
            .environment(\.workspaceLayoutMode, mode)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if DEBUG
            .onAppear { NextLayoutTrace.record("root appear (macOS static) mode=\(mode) animationsDisabled=\(LaunchQAHarness.disablesAnimations) mockAI=\(LaunchQAHarness.usesMockAI)") }
            .onDisappear { NextLayoutTrace.record("root disappear (macOS static)") }
            #endif
    }
    #endif

    var body: some View {
        Group {
            // ── macOS: bypass GeometryReader entirely ───────────────────────────
            // A root-level GeometryReader re-evaluates layout mode on every AppKit
            // constraint pass, causing re-entrant _postWindowNeedsUpdateConstraints
            // exceptions (App Store Review crash, macOS 27). macOS always resolves
            // to .macDesktop (window ≥ 1180pt default), so we inject the mode
            // statically and skip the reactive measurement. If compact-Mac support
            // is ever needed, read window size from NSWindow.didResizeNotification
            // (already wired below) and debounce it outside the constraint loop.
            #if os(macOS)
            macOSWorkspaceContent
            #else
            GeometryReader { geometry in
                let mode = layoutMode(for: geometry.size.width)

                workspaceContent(layoutMode: mode)
                    .environment(\.workspaceLayoutMode, mode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            #endif
        }
        #if DEBUG && os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            guard let window = note.object as? NSWindow,
                  window.identifier == MenuBarController.mainWindowIdentifier else { return }
            NextLayoutTrace.record("window resize frameWidth=\(window.frame.width) contentWidth=\(window.contentLayoutRect.width) live=\(window.inLiveResize)")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow,
                  window.identifier == MenuBarController.mainWindowIdentifier else { return }
            NextLayoutTrace.record("main window closing")
        }
        #endif
        #if DEBUG
        .transaction { transaction in
            if LaunchQAHarness.disablesAnimations {
                transaction.disablesAnimations = true
            }
        }
        #endif
        #if os(macOS)
        .sheet(isPresented: $isQuickAddPresented) {
            QuickAddCaptureSheetView(workspaceStore: workspaceStore)
        }
        #else
        .overlay {
            QuickCaptureOverlay(isPresented: $isQuickAddPresented) {
                QuickAddCaptureSheetView(
                    workspaceStore: workspaceStore,
                    onDismiss: { isQuickAddPresented = false }
                )
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .quickAddTaskTriggered)) { _ in
            isQuickAddPresented = true
        }
        .onOpenURL { url in
            guard let route = WidgetDeepLink(url: url) else { return }
            if route == .capture {
                isQuickAddPresented = true
            }
            switch route {
            case .todoToday:
                selectedTab = .todo
            case .schedule:
                selectedTab = .schedule
            case .ai:
                selectedTab = .ai
            case .capture:
                break
            }
            NotificationCenter.default.post(name: .widgetDeepLinkReceived, object: route)
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffTaskViewed)) { note in
            guard let task = note.object as? TaskItem else { return }
            handoffController.advertiseTaskViewing(
                taskID: task.stableID ?? task.id,
                taskTitle: task.displayDescription,
                projectTitle: task.projectTitle
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffScheduleViewed)) { note in
            guard let date = note.object as? String else { return }
            handoffController.advertiseScheduleViewing(dateString: date)
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffTaskRequested)) { note in
            selectedTab = .todo
            guard let identifier = note.object as? String,
                  workspaceStore.allTasks.contains(where: { ($0.stableID ?? $0.id) == identifier })
            else {
                workspaceStore.emitBanner("The Handoff task is no longer in this vault")
                return
            }
            workspaceStore.emitBanner("Opened task from Handoff")
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffScheduleRequested)) { _ in
            selectedTab = .schedule
        }
        .onChange(of: workspaceStore.isWeekPlanPreviewRequested) { _, requested in
            if requested { selectedTab = .schedule }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                workspaceStore.flush()
            }
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    @State static var tab: WorkspaceTab = .todo

    static var previews: some View {
        ContentView(workspaceStore: WorkspaceStore(), selectedTab: $tab)
            .environmentObject(AppearanceController())
            .environmentObject(WalkthroughController())
    }
}
