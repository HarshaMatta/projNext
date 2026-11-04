import SwiftUI
import UniformTypeIdentifiers

struct AppRootView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var walkthroughController: WalkthroughController
    @StateObject private var aiWorkspaceStore = AIWorkspaceStore()
    @State private var isImportingVault = false

    var body: some View {
        ZStack {
            Color.canvas.ignoresSafeArea()

            if workspaceStore.isInitialized {
                WorkspaceTabContainerView(
                    workspaceStore: workspaceStore,
                    aiWorkspaceStore: aiWorkspaceStore,
                    walkthroughController: walkthroughController
                )
            } else {
                OnboardingView {
                    isImportingVault = true
                }
            }
        }
        .overlay(alignment: .top) {
            if let bannerMessage = workspaceStore.bannerMessage {
                TransientBannerView(message: bannerMessage)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .fileImporter(
            isPresented: $isImportingVault,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let selectedURL = urls.first else { return }
            workspaceStore.linkWorkspaceFolder(at: selectedURL)
        }
        .task {
            guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
            workspaceStore.restoreBookmarkedVaultIfAvailable()
        }
        .onChange(of: workspaceStore.isInitialized) { _, isInitialized in
            guard isInitialized else { return }
            walkthroughController.presentWhenWorkspaceIsReady()
        }
        .onAppear {
            guard workspaceStore.isInitialized else { return }
            walkthroughController.presentWhenWorkspaceIsReady()
        }
    }
}
