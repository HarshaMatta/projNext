import SwiftUI
import Combine

@main
struct NextApp: App {
    private let route: RepositoryLaunchRoute
    @StateObject private var launchServices: RouteServices<LegacyAppServices>
    #if DEBUG
    @StateObject private var syntheticSession = SyntheticWorkspaceSession()
    #endif
    #if os(macOS)
    @State private var selectedTab: WorkspaceTab = .todo
    #endif

    init() {
        let route = RepositoryLaunchRoute.select(arguments: ProcessInfo.processInfo.arguments,
                                                  environment: ProcessInfo.processInfo.environment)
        self.route = route
        _launchServices = StateObject(wrappedValue: RouteServices(route: route, makeLegacy: LegacyAppServices.init))
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup { rootContent }
        .commands {
            if route == .normal {
                NextMacCommands(store: workspaceStore, appearanceController: appearanceController, selectedTab: $selectedTab)
            }
        }
        Settings {
            if route == .normal {
                SettingsSheet()
                    .locationThemed()
                    .environmentObject(appearanceController)
                    .environmentObject(walkthroughController)
                    .preferredColorScheme(appearanceController.preferredColorScheme)
                    .frame(width: 560, height: 760)
            }
        }
        MenuBarExtra("Next", systemImage: "checkmark.circle", isInserted: .constant(route == .normal)) {
            if route == .normal {
                MenuBarExtraContentView(workspaceStore: workspaceStore).locationThemed()
            }
        }.menuBarExtraStyle(.window)
        #else
        WindowGroup { rootContent }
        #endif
    }

    @ViewBuilder private var rootContent: some View {
        switch route {
        case .normal: AppRepositoryWorkspaceRoot()
        case .hostedTest:
            Color.clear.accessibilityIdentifier("hosted-test-root")
        case let .invalid(reason):
            Text("Synthetic workspace unavailable: \(reason)")
                .padding().accessibilityIdentifier("synthetic-invalid")
        #if DEBUG
        case let .synthetic(configuration):
            SyntheticWorkspaceRoot(configuration: configuration, session: syntheticSession)
        #endif
        }
    }

    // Evaluated only inside normal View/Commands branches; the installed App owns all services.
    private var appearanceController: AppearanceController { launchServices.legacy!.appearanceController }
    private var workspaceStore: WorkspaceStore { launchServices.legacy!.workspaceStore }
    private var walkthroughController: WalkthroughController { launchServices.legacy!.walkthroughController }
    private var handoffController: HandoffController { launchServices.legacy!.handoffController }

    private var legacyContent: some View {
        #if os(macOS)
            ContentView(workspaceStore: workspaceStore, selectedTab: $selectedTab)
                .frame(minWidth: 840, minHeight: 560)
                .accessibilityIdentifier("legacy-workspace")
                .id(appearanceController.themeRefreshID)
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: Binding(get: { appearanceController.isSettingsPresented }, set: { appearanceController.isSettingsPresented = $0 })) {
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
        #else
            ContentView(workspaceStore: workspaceStore)
                .accessibilityIdentifier("legacy-workspace")
                .id(appearanceController.themeRefreshID)
                .locationThemed()
                .environmentObject(appearanceController)
                .environmentObject(walkthroughController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
                .sheet(isPresented: Binding(get: { appearanceController.isSettingsPresented }, set: { appearanceController.isSettingsPresented = $0 })) {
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
        #endif
    }
}

/// The actual @main App installs one StateObject holder. Non-normal routes never invoke the factory.
@MainActor final class RouteServices<Services: ObservableObject>: ObservableObject {
    let legacy: Services?
    private var observation: AnyCancellable?
    init(route: RepositoryLaunchRoute, makeLegacy: () -> Services) {
        legacy = route == .normal ? makeLegacy() : nil
        observation = legacy?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
}

@MainActor final class LegacyAppServices: ObservableObject {
    let appearanceController: AppearanceController
    let workspaceStore: WorkspaceStore
    let walkthroughController: WalkthroughController
    let handoffController: HandoffController
    private var observations: [AnyCancellable] = []
    init() {
        AppGroupBookmarkMigration.migrateIfNeeded()
        KeychainCredentialMigration.migrateIfNeeded()
        appearanceController = AppearanceController()
        workspaceStore = WorkspaceStore()
        walkthroughController = WalkthroughController()
        handoffController = HandoffController()
        observations = [appearanceController.objectWillChange.eraseToAnyPublisher(),
                        workspaceStore.objectWillChange.eraseToAnyPublisher(),
                        walkthroughController.objectWillChange.eraseToAnyPublisher(),
                        handoffController.objectWillChange.eraseToAnyPublisher()].map { publisher in
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }
        }
    }
}
