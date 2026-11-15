#if DEBUG
import SwiftUI
import Combine
import NextDomain

/// Shared by every synthetic window in this process. A reset is applied once before opening SQLite.
@MainActor final class SyntheticWorkspaceSession: ObservableObject {
    @Published private(set) var model: RepositoryWorkspaceModel?
    @Published private(set) var failure: String?
    private var started = false
    func open(_ configuration: SyntheticWorkspaceConfiguration) async {
        guard !started else { return }
        started = true
        do {
            let repository = try await SyntheticWorkspaceSeed.open(configuration)
            let boundary: any TaskRepository = configuration.failNextWrite ? SyntheticFailureRepository(base: repository) : repository
            let ready = RepositoryWorkspaceModel(repository: boundary)
            await ready.refresh(); model = ready
        } catch { failure = String(describing: error) }
    }
}

struct SyntheticWorkspaceRoot: View {
    let configuration: SyntheticWorkspaceConfiguration
    @ObservedObject var session: SyntheticWorkspaceSession
    var body: some View {
        Group {
            if let model = session.model { RepositoryWorkspaceView(model: model, runID: configuration.runID, isSynthetic: true) }
            else if let failure = session.failure { Text("Synthetic workspace unavailable: \(failure)").accessibilityIdentifier("synthetic-open-error") }
            else { ProgressView("Opening synthetic repository") }
        }
        .task { await session.open(configuration) }
    }
}
#endif
