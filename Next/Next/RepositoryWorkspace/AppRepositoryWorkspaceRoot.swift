import SwiftUI
import Combine
import NextDomain
import NextStorage

@MainActor
final class AppRepositoryWorkspaceSession: ObservableObject {
    @Published private(set) var model: RepositoryWorkspaceModel?
    @Published private(set) var failure: String?
    @Published private(set) var isLoading = true
    private var opening = false
    private let open: () async throws -> any TaskRepository

    init(open: @escaping () async throws -> any TaskRepository = { try await AppGroupRepositoryProvider.shared.repository() }) {
        self.open = open
    }

    func start() async {
        guard !opening, model == nil else { return }
        opening = true
        failure = nil
        isLoading = true
        defer { opening = false; isLoading = false }
        do {
            let repository = try await open()
            let ready = RepositoryWorkspaceModel(repository: repository)
            await ready.refresh()
            if let error = ready.errorMessage {
                failure = error
            } else {
                model = ready
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}

struct AppRepositoryWorkspaceRoot: View {
    @StateObject private var session = AppRepositoryWorkspaceSession()

    var body: some View {
        Group {
            if let model = session.model {
                RepositoryWorkspaceView(model: model, runID: "production")
            } else if let failure = session.failure {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundStyle(.red)
                    Text("Workspace unavailable")
                        .font(.headline)
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await session.start() }
                    }
                }
                .padding()
                .accessibilityIdentifier("repository-workspace-error")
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
