import SwiftUI

/// Select the launch route before constructing any legacy service or running migrations.
@main
struct NextApp: App {
    private let route = RepositoryLaunchRoute.select(
        arguments: ProcessInfo.processInfo.arguments,
        environment: ProcessInfo.processInfo.environment
    )

    @SceneBuilder var body: some Scene {
        switch route {
        case .normal:
            LegacyNextApp().body
        case .hostedTest:
            WindowGroup { Color.clear.accessibilityIdentifier("hosted-test-root") }
        case let .invalid(reason):
            WindowGroup {
                Text("Synthetic workspace unavailable: \(reason)")
                    .padding().accessibilityIdentifier("synthetic-invalid")
            }
        #if DEBUG
        case let .synthetic(configuration):
            WindowGroup { SyntheticWorkspaceRoot(configuration: configuration) }
        #endif
        }
    }
}


struct LegacyNextApp: App {
    @StateObject private var appearanceController = AppearanceController()
    @StateObject private var workspaceStore = WorkspaceStore()
    @StateObject private var walkthroughController = WalkthroughController()
    @StateObject private var handoffController = HandoffController()
    #if os(macOS)
    @State private var selectedTab: WorkspaceTab = .todo
    #endif

    init() {
        guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
        AppGroupBookmarkMigration.migrateIfNeeded()
        KeychainCredentialMigration.migrateIfNeeded()
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            if AppRuntimeEnvironment.isHostedUnitTest {
                Color.clear
            } else {
            ContentView(workspaceStore: workspaceStore, selectedTab: $selectedTab)
                .frame(minWidth: 840, minHeight: 560)
                .id(appearanceController.themeRefreshID)
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: $appearanceController.isSettingsPresented) {
                    SettingsSheet()
                        .locationThemed()
                        .environmentObject(appearanceController)
                        .environmentObject(walkthroughController)
                        .preferredColorScheme(appearanceController.preferredColorScheme)
                        .frame(minWidth: 520, minHeight: 680)
                }
                .environmentObject(handoffController)
                .userActivity(HandoffController.viewTaskActivityType) { _ in }
                .userActivity(HandoffController.viewScheduleActivityType) { _ in }
                .onContinueUserActivity(HandoffController.viewTaskActivityType) { activity in
                    handoffController.continueActivity(activity)
                }
                .onContinueUserActivity(HandoffController.viewScheduleActivityType) { activity in
                    handoffController.continueActivity(activity)
                }
            }
        }
        .commands {
            NextMacCommands(
                store: workspaceStore,
                appearanceController: appearanceController,
                selectedTab: $selectedTab
            )
        }

        Settings {
            if !AppRuntimeEnvironment.isHostedUnitTest {
            SettingsSheet()
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .frame(width: 560, height: 760)
            }
        }

        MenuBarExtra("Next", systemImage: "checkmark.circle") {
            if !AppRuntimeEnvironment.isHostedUnitTest {
            MenuBarExtraContentView(workspaceStore: workspaceStore)
                .locationThemed()
            }
        }
        .menuBarExtraStyle(.window)
        #else
        WindowGroup {
            if AppRuntimeEnvironment.isHostedUnitTest {
                Color.clear
            } else {
            ContentView(workspaceStore: workspaceStore)
                .id(appearanceController.themeRefreshID)
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: $appearanceController.isSettingsPresented) {
                    SettingsSheet()
                        .locationThemed()
                        .environmentObject(appearanceController)
                        .environmentObject(walkthroughController)
                        .preferredColorScheme(appearanceController.preferredColorScheme)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(Color.canvas)
                }
                .environmentObject(handoffController)
                .userActivity(HandoffController.viewTaskActivityType) { _ in }
                .userActivity(HandoffController.viewScheduleActivityType) { _ in }
                .onContinueUserActivity(HandoffController.viewTaskActivityType) { activity in
                    handoffController.continueActivity(activity)
                }
                .onContinueUserActivity(HandoffController.viewScheduleActivityType) { activity in
                    handoffController.continueActivity(activity)
                }
            }
        }
        #endif
    }
}
