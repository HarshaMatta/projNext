import SwiftUI

struct ContentView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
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

    var body: some View {
        Group {
            #if os(macOS)
            MacAppRootView(store: workspaceStore, selectedTab: $selectedTab)
                .frame(minWidth: 1000, minHeight: 650)
            #else
            AppRootView(workspaceStore: workspaceStore)
            #endif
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
        #else
        ContentView(workspaceStore: WorkspaceStore())
            .environmentObject(AppearanceController())
        #endif
    }
}
