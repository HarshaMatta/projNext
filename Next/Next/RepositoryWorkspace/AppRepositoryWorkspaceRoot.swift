import SwiftUI
import Combine
import AuthenticationServices
import CryptoKit
import WidgetKit
import NextCore
import NextDomain
import NextStorage

struct AppleSignInChallenge {
    private var pending: (state: String, nonce: String)?

    mutating func prepare(_ request: ASAuthorizationAppleIDRequest) {
        let state = UUID().uuidString, nonce = UUID().uuidString
        pending = (state, nonce)
        request.state = state
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    mutating func consume(state: String?) -> String? {
        guard let pending, pending.state == state else { return nil }
        self.pending = nil
        return pending.nonce
    }
}

@MainActor
struct AccountRuntimeEffects {
    var loadCredentials: () throws -> NativeAccountSession? = { try NativeAccountKeychain.load() }
    var clearCredentials: () throws -> Void = { try NativeAccountKeychain.clear() }
    var clearBinding: () -> Void = { ActiveBindingStore.shared.clearBinding() }
    var clearProjection: () throws -> Void = { try WidgetSnapshotStore().write(.empty) }
    var reloadWidgets: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    var invalidateEngine: (SyncEngine?) async -> Void = { engine in await engine?.invalidate() }
    var reconcileNotifications: (RepositorySnapshot?) async -> Void = { await AccountNotificationScheduler.shared.reconcile($0) }
}

@MainActor
final class AppRepositoryWorkspaceSession: ObservableObject {
    private var modelObservation: AnyCancellable?
    @Published private(set) var model: RepositoryWorkspaceModel? {
        didSet {
            modelObservation = model?.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        }
    }
    @Published private(set) var failure: String?
    @Published private(set) var isLoading = true
    static let shared = AppRepositoryWorkspaceSession()
    @Published private(set) var needsSignIn = false
    @Published private(set) var needsReauthentication = false
    @Published private(set) var syncIssue: String?
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncedAt: Date?
    private var opening = false
    private var generation = UUID()
    private var challenge = AppleSignInChallenge()
    private var credentials: NativeAccountSession?
    private var refreshTask: Task<NativeAccountSession, Error>?
    private var engine: SyncEngine?
    private var accountScope: WidgetAccountScope?
    private var offeredIntro: Set<WorkspaceBinding> = []
    private let effects: AccountRuntimeEffects
    private let open: () async throws -> any TaskRepository
    private let usesAccount: Bool

    init(open: (() async throws -> any TaskRepository)? = nil, effects: AccountRuntimeEffects? = nil, usesAccount: Bool? = nil) {
        self.open = open ?? { try await AppGroupRepositoryProvider.shared.repository() }
        self.usesAccount = usesAccount ?? (open == nil)
        self.effects = effects ?? AccountRuntimeEffects()
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        if model == nil { generation = UUID() }
        challenge.prepare(request)
    }

    func finish(_ result: Result<ASAuthorization, Error>) async {
        let attempt = generation
        do {
            let authorization = try result.get()
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let nonce = challenge.consume(state: credential.state) else { throw NativeAccountError.callback }
            guard let bytes = credential.identityToken, let token = String(data: bytes, encoding: .utf8) else {
                throw NativeAccountError.callback
            }
            let binding = model != nil ? credentials?.binding : nil
            let session = try await NativeAccountClient.configured().signIn(idToken: token, nonce: nonce, expecting: binding)
            guard attempt == generation else { return }
            if model != nil {
                guard needsReauthentication, let established = credentials?.binding, session.binding == established else {
                    syncIssue = "Use the same Apple account to resume sync. To switch accounts, sign out first."
                    return
                }
                try NativeAccountKeychain.save(session)
                credentials = session
                needsReauthentication = false
                failure = nil
                await synchronize()
            } else {
                try NativeAccountKeychain.save(session)
                await start()
            }
        } catch ASAuthorizationError.canceled {
            guard attempt == generation else { return }
            failure = nil
        } catch {
            guard attempt == generation else { return }
            if model == nil { failure = error.localizedDescription }
            else { syncIssue = error.localizedDescription }
        }
    }

    private func token(for attempt: UUID, force: Bool = false) async throws -> String {
        guard generation == attempt, let credentials else { throw AccountBindingError.signInRequired }
        if !force && credentials.expiresAt.timeIntervalSinceNow > 60 { return credentials.accessToken }
        if let refreshTask { return try await refreshTask.value.accessToken }
        let task = Task {
            let session = try await NativeAccountClient.configured().refresh(credentials)
            guard generation == attempt else { throw AccountBindingError.signInRequired }
            try NativeAccountKeychain.save(session)
            self.credentials = session
            return session
        }
        refreshTask = task
        defer { if generation == attempt { refreshTask = nil } }
        return try await task.value.accessToken
    }

    func signOut() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do { try effects.clearCredentials() }
        catch {
            // Credential deletion is the barrier: preserve the live session on failure.
            syncIssue = "Sign-out failed. Try again."
            return
        }
        generation = UUID()
        let retirement = generation
        refreshTask?.cancel()
        refreshTask = nil
        challenge = AppleSignInChallenge()
        credentials = nil
        accountScope = nil
        let oldEngine = engine
        engine = nil
        model?.retire()
        model = nil
        syncIssue = nil
        isSyncing = false
        lastSyncedAt = nil
        needsSignIn = false
        needsReauthentication = false
        opening = false
        effects.clearBinding()
        var cleanupFailed = false
        do { try effects.clearProjection() } catch { cleanupFailed = true }
        // Neither projection I/O nor a stale rendered widget may keep the old
        // engine live or prevent the signed-out screen from becoming reachable.
        effects.reloadWidgets()
        // Cancel the authenticated outbox before waiting for notification I/O.
        await effects.invalidateEngine(oldEngine)
        guard generation == retirement else { return }
        if usesAccount { await effects.reconcileNotifications(nil) }
        guard generation == retirement else { return }
        needsSignIn = true
        failure = cleanupFailed
            ? "Signed out. Widget refresh may be delayed."
            : nil
    }

    func shouldOfferIntro(for binding: WorkspaceBinding) -> Bool {
        usesAccount && credentials?.binding == binding && WorkspaceReminderSettings().preferences(for: binding) == nil
            && offeredIntro.insert(binding).inserted
    }

    func saveReminders(_ preferences: WorkspaceReminderPreferences, for binding: WorkspaceBinding) async -> Bool {
        guard usesAccount, let snapshot = model?.snapshot, snapshot.binding == binding, credentials?.binding == binding else { return false }
        WorkspaceReminderSettings().save(preferences, for: binding)
        await effects.reconcileNotifications(snapshot)
        return credentials?.binding == binding
    }

    func savePlanning(_ preferences: WorkspacePlanningPreferences, for binding: WorkspaceBinding) -> Bool {
        guard usesAccount, let model, model.snapshot?.binding == binding, credentials?.binding == binding,
              WorkspacePlanningStore().save(preferences, for: binding) else { return false }
        model.planningPreferences = preferences
        if let snapshot = model.snapshot { Task { await self.refreshReminders(snapshot) } }
        return true
    }

    func refreshReminders(_ snapshot: RepositorySnapshot) async {
        guard usesAccount, credentials?.binding == snapshot.binding, model?.snapshot == snapshot else { return }
        await effects.reconcileNotifications(snapshot)
    }

    func synchronize() async {
        guard !isSyncing, !needsReauthentication, let model, let engine else { return }
        let attempt = generation
        isSyncing = true
        defer { if generation == attempt { isSyncing = false } }
        do {
            let status = try await engine.syncCycle()
            guard generation == attempt else { return }
            switch status {
            case .completed, .cursorExpiredRecovered:
                syncIssue = nil
                lastSyncedAt = Date()
            case .conflictEncountered:
                syncIssue = "Change needs review in More → Outbox."
            case .permissionRequired:
                syncIssue = "Access required. Retry in More → Outbox."
            case .offline:
                syncIssue = "Offline. Saved changes will sync when connected."
            case .retryDeferred:
                syncIssue = "A saved change is waiting to retry. Other changes can still sync."
            }
        } catch {
            guard generation == attempt else { return }
            if (error as? SyncError) == .unauthorized || (error as? NativeAccountError) == .sessionExpired {
                model.clearConnections()
                needsReauthentication = true
                syncIssue = "Sign in again to sync saved changes."
            } else {
                syncIssue = (error as? SyncError) == .rateLimited
                    ? "Sync limit reached. Saved changes will retry later."
                    : "Sync failed. Try again."
            }
        }
        await model.refresh()
        if generation == attempt, let snapshot = model.snapshot {
            AppWidgetSnapshotCoordinator.shared.refresh(from: snapshot, scope: accountScope)
        }
    }

    func start() async {
        guard !opening, model == nil else { return }
        opening = true
        failure = nil
        isLoading = true
        let attempt = generation
        defer { if generation == attempt { opening = false; isLoading = false } }
        do {
            if usesAccount {
                guard let saved = try effects.loadCredentials() else {
                    accountScope = nil
                    effects.clearBinding()
                    needsSignIn = true
                    do { try effects.clearProjection() }
                    catch { failure = "Signed out. Widget refresh may be delayed." }
                    effects.reloadWidgets()
                    if usesAccount { await effects.reconcileNotifications(nil) }
                    return
                }
                let client = try NativeAccountClient.configured()
                guard client.project == saved.project else { throw NativeAccountError.configuration }
                try ActiveBindingStore.shared.saveBinding(saved.binding)
                accountScope = WidgetAccountScope.current(in: UserDefaults(suiteName: WidgetSnapshotStore.defaultAppGroupIdentifier) ?? .standard)
                credentials = saved
                needsSignIn = false
            }
            let repository = try await open()
            guard generation == attempt else { return }
            let ready = RepositoryWorkspaceModel(repository: repository, accountWorkspace: usesAccount)
            await ready.refresh()
            guard generation == attempt else { return }
            if let error = ready.errorMessage {
                failure = error
            } else {
                if let credentials {
                    ready.planningPreferences = WorkspacePlanningStore().preferences(for: credentials.binding)
                    engine = SyncEngine(repository: repository,
                        transport: try NativeAccountClient.configured().syncTransport(),
                        tokenProvider: { try await self.token(for: attempt) }, workspaceId: credentials.binding.workspaceId,
                        syncOwnerReviews: true, renewCredentials: { _ = try await self.token(for: attempt, force: true) })
                    let binding = credentials.binding
                    ready.loadConnections = { [weak self, weak ready] in
                        guard let self, let ready, self.generation == attempt, self.model === ready,
                              !self.needsReauthentication else { throw AccountBindingError.signInRequired }
                        let token = try await self.token(for: attempt)
                        guard self.generation == attempt, self.credentials?.binding == binding,
                              !self.needsReauthentication else { throw AccountBindingError.signInRequired }
                        return try await NativeAccountClient.configured().connections(binding: binding, token: token)
                    }
                    let establishedScope = accountScope
                    ready.didCommit = { [weak self, weak ready] in
                        Task {
                            guard let self, self.generation == attempt else { return }
                            if let snapshot = try? await repository.snapshot(), self.generation == attempt {
                                AppWidgetSnapshotCoordinator.shared.refresh(from: snapshot, scope: establishedScope)
                            }
                            guard ready != nil else { return }
                            await self.synchronize()
                        }
                    }
                }
                model = ready
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}

struct AppRepositoryWorkspaceRoot: View {
    @ObservedObject private var session = AppRepositoryWorkspaceSession.shared
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var intentMailbox = WorkspaceIntentMailbox.shared
    @State private var pendingWorkspaceAction: WorkspaceLaunchAction?
    @State private var confirmSignOut = false
    @State private var notificationPrompt: NotificationPrompt?
    private enum NotificationPrompt: String, Identifiable {
        case intro, notifications, settings, export
        var id: Self { self }
    }

    var body: some View {
        Group {
            if let model = session.model {
                RepositoryWorkspaceView(model: model, runID: "production", pendingAction: $pendingWorkspaceAction,
                                        showWorkspaceSettings: { notificationPrompt = .settings })
                    .environment(\.timeZone, model.planningPreferences?.timeZone() ?? .current)
                    .sheet(item: $notificationPrompt) { prompt in
                        if let snapshot = model.snapshot {
                            switch prompt {
                            case .intro, .notifications:
                                WorkspaceNotificationSettings(snapshot: snapshot, onboarding: prompt == .intro) {
                                    await session.saveReminders($0, for: snapshot.binding)
                                }
                            case .settings:
                                WorkspaceSettingsSheet(
                                    value: model.planningPreferences ?? .init(),
                                    model: model,
                                    runID: "production",
                                    isSynthetic: false,
                                    save: { session.savePlanning($0, for: snapshot.binding) },
                                    notifications: { notificationPrompt = .notifications },
                                    export: { notificationPrompt = .export },
                                    onSignOut: {
                                        notificationPrompt = nil
                                        if model.pendingSyncCount > 0 { confirmSignOut = true }
                                        else { Task { await session.signOut() } }
                                    }
                                )
                            case .export:
                                WorkspaceExportSheet(model: model)
                            }
                        }
                    }
                    .task(id: model.snapshot) {
                        guard let snapshot = model.snapshot else { return }
                        if session.shouldOfferIntro(for: snapshot.binding) { notificationPrompt = .intro }
                        await session.refreshReminders(snapshot)
                    }
                    .toolbar {
                        Button {
                            Task { await session.synchronize() }
                        } label: {
                            Label(session.isSyncing ? "Syncing" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(session.isSyncing || session.needsReauthentication)
                        .accessibilityIdentifier("workspace-sync-now")
                        Button("Sign Out") {
                            if model.pendingSyncCount > 0 { confirmSignOut = true }
                            else { Task { await session.signOut() } }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 6) {
                            if session.needsReauthentication {
                                SignInWithAppleButton(.continue, onRequest: session.prepare) { result in
                                    Task { await session.finish(result) }
                                }.frame(width: 210, height: 36)
                                    .accessibilityIdentifier("account-reauthenticate")
                            }
                            syncStatusBar(pendingCount: model.pendingSyncCount)
                        }
                    }
                    .confirmationDialog("Sign out with unsynced changes?", isPresented: $confirmSignOut) {
                        Button("Sign Out", role: .destructive) { Task { await session.signOut() } }
                        Button("Keep working", role: .cancel) {}
                    } message: {
                        Text("Your unsynced changes stay on this device. Sign in to the same Apple account to resume synchronization.")
                    }
                    .task(id: scenePhase) {
                        guard scenePhase == .active else { return }
                        while !Task.isCancelled {
                            await session.synchronize()
                            do { try await Task.sleep(for: .seconds(30)) } catch { return }
                        }
                    }
            } else if session.needsSignIn && !session.isLoading {
                VStack(spacing: 12) {
                    Text("Sign in to Next").font(.headline)
                        .accessibilityIdentifier("repository-signed-out")
                    if let failure = session.failure {
                        Text(failure).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("account-sign-in-error")
                    }
                    SignInWithAppleButton(.signIn, onRequest: session.prepare) { result in
                        Task { await session.finish(result) }
                    }
                    .accessibilityIdentifier("account-sign-in")
                    .frame(width: 200, height: 44)
                }.padding()
            } else if let failure = session.failure {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundStyle(.red)
                    Text("Workspace unavailable")
                        .font(.headline)
                        .accessibilityIdentifier("repository-workspace-error")
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await session.start() }
                    }
                }
                .padding()
            } else {
                ProgressView("Opening workspace...")
                    .accessibilityIdentifier("repository-workspace-loading")
            }
        }
        .task {
            await session.start()
        }
        .onOpenURL { url in
            if let action = WorkspaceLaunchAction(url: url) { pendingWorkspaceAction = action }
        }
        .onChange(of: intentMailbox.request, initial: true) { _, request in
            if let request, let action = intentMailbox.take(request.id) { pendingWorkspaceAction = action }
        }
    }

    @ViewBuilder private func syncStatusBar(pendingCount: Int) -> some View {
        if let issue = session.syncIssue {
            Text(pendingCount > 0 ? "\(issue) · \(pendingCount) pending" : issue)
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal)
                .padding(.vertical, 4)
                .accessibilityIdentifier("workspace-sync-status")
        } else if session.isSyncing || session.lastSyncedAt != nil || pendingCount > 0 {
            HStack(spacing: 8) {
                if session.isSyncing {
                    Text("Syncing…")
                } else if let last = session.lastSyncedAt {
                    Text("Synced \(last.formatted(date: .omitted, time: .shortened))")
                }
                if pendingCount > 0 {
                    Text("· \(pendingCount) pending")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            .padding(.vertical, 4)
            .accessibilityIdentifier("workspace-sync-status")
        }
    }
}
