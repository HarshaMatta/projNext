import SwiftUI

@main
struct NextApp: App {
    @StateObject private var appearanceController = AppearanceController()
    @StateObject private var workspaceStore: WorkspaceStore
    @StateObject private var aiWorkspaceStore: AIWorkspaceStore
    @StateObject private var walkthroughController = WalkthroughController()
    @StateObject private var handoffController = HandoffController()
    @State private var selectedTab: WorkspaceTab
    #if os(macOS)
    private let menuBarController: MenuBarController
    #endif
    #if DEBUG
    private let isUnitTestHost: Bool
    #endif

    init() {
        #if DEBUG
        // Keep diagnostic fixture bookmarks separate from the user's real vault bookmark.
        let store = LaunchQAHarness.isActive
            ? WorkspaceStore(
                worker: BackgroundVaultWorker(bookmarkResolver: UserDefaultsBookmarkResolver(storageKey: "Next.QA.vaultBookmarkData")),
                bookmarkStorage: BookmarkStorageService(storageKey: "Next.QA.vaultBookmarkData")
            )
            : WorkspaceStore()
        #else
        let store = WorkspaceStore()
        #endif
        _workspaceStore = StateObject(wrappedValue: store)
        #if DEBUG
        let process = ProcessInfo.processInfo
        let isXCTestProcess = NSClassFromString("XCTestCase") != nil
            || process.environment.keys.contains { $0.localizedCaseInsensitiveContains("xctest") }
        isUnitTestHost = isXCTestProcess && !LaunchQAHarness.isActive
        #endif
        #if os(macOS)
        #if DEBUG
        menuBarController = MenuBarController(workspaceStore: store, showsStatusItem: !isUnitTestHost)
        #else
        menuBarController = MenuBarController(workspaceStore: store)
        #endif
        #endif
        #if DEBUG
        _selectedTab = State(initialValue: LaunchQAHarness.requestedTab ?? .todo)
        if LaunchQAHarness.isActive {
            let suiteName = "com.matta.Next.QAHarness"
            let defaults = UserDefaults(suiteName: suiteName) ?? .standard
            defaults.removePersistentDomain(forName: suiteName)
            let conversations = AIConversationStore(defaults: defaults)
            conversations.saveConversations([])
            _aiWorkspaceStore = StateObject(
                wrappedValue: AIWorkspaceStore(
                    provider: LaunchQAHarness.usesMockAI ? MockAIProvider() : nil,
                    conversationStore: conversations,
                    executionModeResolver: { .unavailable }
                )
            )
        } else {
            _aiWorkspaceStore = StateObject(wrappedValue: AIWorkspaceStore())
        }
        #else
        _selectedTab = State(initialValue: .todo)
        _aiWorkspaceStore = StateObject(wrappedValue: AIWorkspaceStore())
        #endif
        AppGroupBookmarkMigration.migrateIfNeeded()
        KeychainCredentialMigration.migrateIfNeeded()
    }

    var body: some Scene {
        #if os(macOS)
        Window("Next", id: "main") {
            #if DEBUG
            if isUnitTestHost {
                Color.clear
                    .frame(width: 1, height: 1)
            } else {
                macMainContent
            }
            #else
            macMainContent
            #endif
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            NextMacCommands(
                store: workspaceStore,
                aiWorkspaceStore: aiWorkspaceStore,
                appearanceController: appearanceController,
                selectedTab: $selectedTab
            )
        }

        Settings {
            SettingsSheet(onAIConfigurationChanged: aiWorkspaceStore.refreshExecutionMode)
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .frame(width: 560, height: 760)
        }
        #else
        WindowGroup {
            ContentView(
                workspaceStore: workspaceStore,
                aiWorkspaceStore: aiWorkspaceStore,
                selectedTab: $selectedTab
            )
                .id(appearanceController.themeRefreshID)
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: $appearanceController.isSettingsPresented) {
                    SettingsSheet(onAIConfigurationChanged: aiWorkspaceStore.refreshExecutionMode)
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
        #endif
    }

    #if os(macOS)
    private var macMainContent: some View {
        ContentView(
            workspaceStore: workspaceStore,
            aiWorkspaceStore: aiWorkspaceStore,
            selectedTab: $selectedTab
        )
        .frame(minWidth: 840, minHeight: 560)
        .background(MainWindowRegistrationView(controller: menuBarController))
        .id(appearanceController.themeRefreshID)
        .locationThemed()
        .environmentObject(appearanceController)
        .environmentObject(walkthroughController)
        .preferredColorScheme(appearanceController.preferredColorScheme)
        .sheet(isPresented: $appearanceController.isSettingsPresented) {
            SettingsSheet(onAIConfigurationChanged: aiWorkspaceStore.refreshExecutionMode)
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
    #endif
}
