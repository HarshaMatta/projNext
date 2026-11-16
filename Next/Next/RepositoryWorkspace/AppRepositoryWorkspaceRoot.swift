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
final class AppRepositoryWorkspaceSession: ObservableObject {
    @Published private(set) var model: RepositoryWorkspaceModel?
    @Published private(set) var failure: String?
    @Published private(set) var isLoading = true
    static let shared = AppRepositoryWorkspaceSession()
    @Published private(set) var needsSignIn = false
    @Published private(set) var syncIssue: String?
    private var opening = false
    private var generation = UUID()
    private var challenge = AppleSignInChallenge()
    private var credentials: NativeAccountSession?
    private var refreshTask: Task<NativeAccountSession, Error>?
    private var engine: SyncEngine?
    private let open: () async throws -> any TaskRepository
    private let usesAccount: Bool

    init(open: (() async throws -> any TaskRepository)? = nil) {
        self.open = open ?? { try await AppGroupRepositoryProvider.shared.repository() }
        self.usesAccount = open == nil
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        generation = UUID()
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
            let session = try await NativeAccountClient.configured().signIn(idToken: token, nonce: nonce)
            guard attempt == generation else { return }
            try NativeAccountKeychain.save(session)
            await start()
        } catch {
            guard attempt == generation else { return }
            failure = error.localizedDescription
        }
    }

    private func token(for attempt: UUID) async throws -> String {
        guard generation == attempt, let credentials else { throw AccountBindingError.signInRequired }
        if credentials.expiresAt.timeIntervalSinceNow > 60 { return credentials.accessToken }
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
        do {
            try NativeAccountKeychain.clear()
            generation = UUID()
            refreshTask?.cancel()
            refreshTask = nil
            challenge = AppleSignInChallenge()
            credentials = nil
            let oldEngine = engine
            engine = nil
            model?.retire()
            model = nil
            syncIssue = nil
            needsSignIn = false
            opening = false
            ActiveBindingStore.shared.clearBinding()
            try WidgetSnapshotStore().write(.empty)
            await oldEngine?.invalidate()
            WidgetCenter.shared.reloadAllTimelines()
            needsSignIn = true
            failure = AccountBindingError.signInRequired.localizedDescription
        } catch {
            failure = error.localizedDescription
        }
    }

    func synchronize() async {
        guard let model, let engine else { return }
        let attempt = generation
        do {
            _ = try await engine.syncCycle()
            guard generation == attempt else { return }
            syncIssue = nil
        } catch {
            guard generation == attempt else { return }
            syncIssue = error.localizedDescription
        }
        await model.refresh()
        if generation == attempt, let snapshot = model.snapshot {
            AppWidgetSnapshotCoordinator.shared.refresh(from: snapshot)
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
                guard let saved = try NativeAccountKeychain.load() else {
                    try WidgetSnapshotStore().write(.empty)
                    WidgetCenter.shared.reloadAllTimelines()
                    ActiveBindingStore.shared.clearBinding()
                    needsSignIn = true
                    throw AccountBindingError.signInRequired
                }
                let client = try NativeAccountClient.configured()
                guard client.project == saved.project else { throw NativeAccountError.configuration }
                try ActiveBindingStore.shared.saveBinding(saved.binding)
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
                    engine = SyncEngine(repository: repository,
                        transport: try NativeAccountClient.configured().syncTransport(),
                        tokenProvider: { try await self.token(for: attempt) }, workspaceId: credentials.binding.workspaceId, syncOwnerReviews: true)
                    ready.didCommit = { [weak self, weak ready] in
                        Task {
                            guard let self, self.generation == attempt else { return }
                            if let snapshot = try? await repository.snapshot(), self.generation == attempt {
                                AppWidgetSnapshotCoordinator.shared.refresh(from: snapshot)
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

    var body: some View {
        Group {
            if let model = session.model {
                RepositoryWorkspaceView(model: model, runID: "production")
                    .toolbar { Button("Sign Out") { Task { await session.signOut() } } }
                    .safeAreaInset(edge: .bottom) {
                        if let issue = session.syncIssue { Text(issue).font(.caption) }
                    }
                    .task(id: scenePhase) {
                        guard scenePhase == .active else { return }
                        while !Task.isCancelled {
                            await session.synchronize()
                            do { try await Task.sleep(for: .seconds(30)) } catch { return }
                        }
                    }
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
                    if session.needsSignIn {
                        SignInWithAppleButton(.signIn, onRequest: session.prepare) { result in
                            Task { await session.finish(result) }
                        }
                        .accessibilityIdentifier("account-sign-in")
                        .frame(width: 200, height: 44)
                    }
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
    }
}
