import SwiftUI

struct ContentView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @EnvironmentObject private var walkthroughController: WalkthroughController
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
        .sheet(isPresented: $isQuickAddPresented) {
            QuickAddCaptureSheetView(workspaceStore: workspaceStore)
        }
        .onReceive(NotificationCenter.default.publisher(for: .quickAddTaskTriggered)) { _ in
            isQuickAddPresented = true
        }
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
