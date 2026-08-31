import NextCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @EnvironmentObject private var walkthroughController: WalkthroughController
    @EnvironmentObject private var handoffController: HandoffController
    #if os(macOS)
    @Binding var selectedTab: WorkspaceTab
    #endif
    @Environment(\.scenePhase) private var scenePhase

    init() {
        self.workspaceStore = WorkspaceStore()
        #if os(macOS)
        self._selectedTab = .constant(.todo)
        #endif
    }

    #if os(macOS)
    init(workspaceStore: WorkspaceStore, selectedTab: Binding<WorkspaceTab>) {
        self.workspaceStore = workspaceStore
        self._selectedTab = selectedTab
    }
    #else
    init(workspaceStore: WorkspaceStore) {
        self.workspaceStore = workspaceStore
    }
    #endif

    @State private var isQuickAddPresented = false

    var body: some View {
        Group {
            #if os(macOS)
            MacAppRootView(
                store: workspaceStore,
                selectedTab: $selectedTab,
                walkthroughController: walkthroughController
            )
            #else
            AppRootView(workspaceStore: workspaceStore, walkthroughController: walkthroughController)
            #endif
        }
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
            #if os(macOS)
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
            #endif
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
            #if os(macOS)
            selectedTab = .todo
            #endif
            guard let identifier = note.object as? String,
                  workspaceStore.allTasks.contains(where: { ($0.stableID ?? $0.id) == identifier })
            else {
                workspaceStore.emitBanner("The Handoff task is no longer in this vault")
                return
            }
            workspaceStore.emitBanner("Opened task from Handoff")
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffScheduleRequested)) { _ in
            #if os(macOS)
            selectedTab = .schedule
            #endif
        }
        #if os(macOS)
        .onChange(of: workspaceStore.isWeekPlanPreviewRequested) { _, requested in
            if requested { selectedTab = .schedule }
        }
        #endif
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                workspaceStore.flush()
            }
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    #if os(macOS)
    @State static var tab: WorkspaceTab = .todo
    #endif

    static var previews: some View {
        #if os(macOS)
        ContentView(workspaceStore: WorkspaceStore(), selectedTab: $tab)
            .environmentObject(AppearanceController())
            .environmentObject(WalkthroughController())
        #else
        ContentView(workspaceStore: WorkspaceStore())
            .environmentObject(AppearanceController())
            .environmentObject(WalkthroughController())
        #endif
    }
}
