import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct MobileAppRootView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var walkthroughController: WalkthroughController
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @Binding var selectedTab: WorkspaceTab
    @State private var isImportingVault = false

    init(
        workspaceStore: WorkspaceStore,
        walkthroughController: WalkthroughController,
        aiWorkspaceStore: AIWorkspaceStore,
        selectedTab: Binding<WorkspaceTab>
    ) {
        self.workspaceStore = workspaceStore
        self.walkthroughController = walkthroughController
        self.aiWorkspaceStore = aiWorkspaceStore
        self._selectedTab = selectedTab
    }

    init(workspaceStore: WorkspaceStore, walkthroughController: WalkthroughController) {
        self.init(
            workspaceStore: workspaceStore,
            walkthroughController: walkthroughController,
            aiWorkspaceStore: AIWorkspaceStore(),
            selectedTab: .constant(.dashboard)
        )
    }

    var body: some View {
        ZStack {
            Color.canvas.ignoresSafeArea()

            if workspaceStore.isInitialized {
                WorkspaceTabContainerView(
                    workspaceStore: workspaceStore,
                    aiWorkspaceStore: aiWorkspaceStore,
                    walkthroughController: walkthroughController,
                    activeTab: $selectedTab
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
            #if DEBUG
            if LaunchQAHarness.prepareWorkspaceIfRequested(store: workspaceStore) {
                walkthroughController.skip()
            } else {
                workspaceStore.restoreBookmarkedVaultIfAvailable()
            }
            #else
            workspaceStore.restoreBookmarkedVaultIfAvailable()
            #endif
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

typealias AppRootView = MobileAppRootView
