import SwiftUI
import Combine
import NextDomain

@main
struct NextApp: App {
    private let route: RepositoryLaunchRoute
    @StateObject private var launchServices: RouteServices<AccountAppServices>
    #if DEBUG
    @StateObject private var syntheticSession = SyntheticWorkspaceSession()
    #endif

    init() {
        let route = RepositoryLaunchRoute.select(arguments: ProcessInfo.processInfo.arguments,
                                                  environment: ProcessInfo.processInfo.environment)
        self.route = route
        _launchServices = StateObject(wrappedValue: RouteServices(route: route, makeLegacy: AccountAppServices.init))
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup { rootContent }
        .commands {
            if route == .normal {
                RepositoryMacCommands()
            }
        }
        Settings {
            if route == .normal {
                MacSettingsSceneContent(
                    appearanceController: appearanceController,
                    walkthroughController: walkthroughController
                )
            }
        }
        MenuBarExtra("Next", systemImage: "checkmark.circle", isInserted: .constant(route == .normal)) {
            if route == .normal {
                RepositoryMenuBar()
            }
        }.menuBarExtraStyle(.window)
        #else
        WindowGroup { rootContent }
        #endif
    }

    @ViewBuilder private var rootContent: some View {
        switch route {
        case .normal: AppRepositoryWorkspaceRoot()
                .locationThemed()
                .environmentObject(appearanceController)
                .preferredColorScheme(appearanceController.preferredColorScheme)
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

    // Appearance settings never construct the legacy vault workspace.
    private var appearanceController: AppearanceController { launchServices.legacy!.appearanceController }
    private var walkthroughController: WalkthroughController { launchServices.legacy!.walkthroughController }

}

#if os(macOS)
private struct MacSettingsSceneContent: View {
    @ObservedObject private var session = AppRepositoryWorkspaceSession.shared
    let appearanceController: AppearanceController
    let walkthroughController: WalkthroughController
    @State private var showNotifications = false
    @State private var showExport = false

    var body: some View {
        Group {
            if let model = session.model, let snapshot = model.snapshot {
                WorkspaceSettingsSheet(
                    value: model.planningPreferences ?? .init(),
                    model: model,
                    runID: "production",
                    isSynthetic: false,
                    save: { session.savePlanning($0, for: snapshot.binding) },
                    notifications: { showNotifications = true },
                    export: { showExport = true },
                    onSignOut: { Task { await session.signOut() } }
                )
                .sheet(isPresented: $showNotifications) {
                    WorkspaceNotificationSettings(snapshot: snapshot, onboarding: false) {
                        await session.saveReminders($0, for: snapshot.binding)
                    }
                }
                .sheet(isPresented: $showExport) {
                    WorkspaceExportSheet(model: model)
                }
            } else {
                SettingsSheet()
            }
        }
        .locationThemed()
        .environmentObject(appearanceController)
        .environmentObject(walkthroughController)
        .preferredColorScheme(appearanceController.preferredColorScheme)
        .frame(width: 560, height: 760)
    }
}
#endif

/// The actual @main App installs one StateObject holder. Non-normal routes never invoke the factory.
@MainActor final class RouteServices<Services: ObservableObject>: ObservableObject {
    let legacy: Services?
    private var observation: AnyCancellable?
    init(route: RepositoryLaunchRoute, makeLegacy: () -> Services) {
        legacy = route == .normal ? makeLegacy() : nil
        observation = legacy?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
}

@MainActor final class AccountAppServices: ObservableObject {
    let appearanceController: AppearanceController
    let walkthroughController: WalkthroughController
    private var observations: [AnyCancellable] = []
    init() {
        appearanceController = AppearanceController()
        walkthroughController = WalkthroughController()
        observations = [appearanceController.objectWillChange.eraseToAnyPublisher(),
                        walkthroughController.objectWillChange.eraseToAnyPublisher()].map { publisher in
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }
        }
    }
}
