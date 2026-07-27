import SwiftUI

@main
struct NextApp: App {
    @StateObject private var appearanceController = AppearanceController()
    @StateObject private var workspaceStore = WorkspaceStore()
    @StateObject private var walkthroughController = WalkthroughController()
    #if os(macOS)
    @State private var selectedTab: WorkspaceTab = .todo
    #endif

    init() {
        AppGroupBookmarkMigration.migrateIfNeeded()
        KeychainCredentialMigration.migrateIfNeeded()
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            ContentView(workspaceStore: workspaceStore, selectedTab: $selectedTab)
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: $appearanceController.isSettingsPresented) {
                    SettingsSheet()
                        .environmentObject(appearanceController)
                        .environmentObject(walkthroughController)
                        .preferredColorScheme(appearanceController.preferredColorScheme)
                        .frame(minWidth: 520, minHeight: 680)
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            NextMacCommands(
                store: workspaceStore,
                appearanceController: appearanceController,
                selectedTab: $selectedTab
            )
        }

        Settings {
            SettingsSheet()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .frame(width: 560, height: 760)
        }
        #else
        WindowGroup {
            ContentView(workspaceStore: workspaceStore)
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: $appearanceController.isSettingsPresented) {
                    SettingsSheet()
                        .environmentObject(appearanceController)
                        .environmentObject(walkthroughController)
                        .preferredColorScheme(appearanceController.preferredColorScheme)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(Color.canvas)
                }
        }
        #endif
    }
}
