import SwiftUI

@main
struct NextApp: App {
    @StateObject private var appearanceController = AppearanceController()
    @StateObject private var workspaceStore = WorkspaceStore()
    #if os(macOS)
    @State private var selectedTab: WorkspaceTab = .todo
    #endif

    var body: some Scene {
        WindowGroup {
            #if os(macOS)
            ContentView(workspaceStore: workspaceStore, selectedTab: $selectedTab)
                .environmentObject(appearanceController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
            #else
            ContentView(workspaceStore: workspaceStore)
                .environmentObject(appearanceController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: $appearanceController.isSettingsPresented) {
                    AppearanceSettingsView()
                        .environmentObject(appearanceController)
                        .preferredColorScheme(appearanceController.preferredColorScheme)
                        .presentationDetents([.height(320)])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(Color.canvas)
                }
            #endif
        }
        #if os(macOS)
        .windowResizability(.contentMinSize)
        .commands {
            NextMacCommands(
                store: workspaceStore,
                appearanceController: appearanceController,
                selectedTab: $selectedTab
            )
        }
        #endif
    }
}
