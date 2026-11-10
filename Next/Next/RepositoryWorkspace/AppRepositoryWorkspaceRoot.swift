import SwiftUI
import Combine
import NextDomain
import NextStorage

@MainActor
final class AppRepositoryWorkspaceSession: ObservableObject {
    @Published private(set) var model: RepositoryWorkspaceModel?
    @Published private(set) var failure: String?
    @Published private(set) var isLoading = true
    private var started = false

    func start() async {
        guard !started else { return }
        started = true
        do {
            let repository = try await AppGroupRepositoryProvider.shared.repository()
            let ready = RepositoryWorkspaceModel(repository: repository)
            await ready.refresh()
            self.model = ready
            self.isLoading = false
        } catch {
            self.failure = String(describing: error)
            self.isLoading = false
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
