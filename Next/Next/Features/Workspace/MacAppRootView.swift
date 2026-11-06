#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct MacAppRootView: View {
    nonisolated static let sidebarMinimumWidth: CGFloat = 200
    nonisolated static let sidebarIdealWidth: CGFloat = 240
    nonisolated static let sidebarMaximumWidth: CGFloat = 320
    nonisolated static let inspectorMinimumWidth: CGFloat = 280
    nonisolated static let inspectorIdealWidth: CGFloat = 340
    nonisolated static let inspectorMaximumWidth: CGFloat = 480

    @ObservedObject var store: WorkspaceStore
    @ObservedObject var walkthroughController: WalkthroughController
    @StateObject private var aiWorkspaceStore: AIWorkspaceStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    var isSidebarCollapsed: Bool = false
    var isInspectorCollapsed: Bool = false
    
    var activePane: Int = 1
    
    @Binding var selectedTab: WorkspaceTab
    @State private var isImportingVault = false

    @State private var uiSidebarCollapsed: Bool = false
    @State private var uiInspectorCollapsed: Bool = false
    @State private var uiActivePane: Int = 1

    init() {
        self.store = WorkspaceStore()
        self.walkthroughController = WalkthroughController()
        self._aiWorkspaceStore = StateObject(wrappedValue: AIWorkspaceStore())
        self._selectedTab = .constant(.dashboard)
        self.isSidebarCollapsed = false
        self.isInspectorCollapsed = false
        self.uiSidebarCollapsed = false
        self.uiInspectorCollapsed = false
        self.activePane = 1
        self.uiActivePane = 1
    }

    init(
        store: WorkspaceStore,
        selectedTab: Binding<WorkspaceTab> = .constant(.dashboard),
        walkthroughController: WalkthroughController? = nil,
        aiWorkspaceStore: AIWorkspaceStore? = nil
    ) {
        self.store = store
        self.walkthroughController = walkthroughController ?? WalkthroughController()
        self._aiWorkspaceStore = StateObject(wrappedValue: aiWorkspaceStore ?? AIWorkspaceStore())
        self._selectedTab = selectedTab
        self.isSidebarCollapsed = false
        self.isInspectorCollapsed = false
        self.uiSidebarCollapsed = false
        self.uiInspectorCollapsed = false
        self.activePane = 1
        self.uiActivePane = 1
    }

    private var computedColumnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: {
                uiSidebarCollapsed ? .detailOnly : .all
            },
            set: { val in
                uiSidebarCollapsed = (val == .detailOnly)
            }
        )
    }

    private var computedInspectorPresented: Binding<Bool> {
        Binding(
            get: {
                !uiInspectorCollapsed && selectedTab != .ai
            },
            set: { val in
                uiInspectorCollapsed = !val
            }
        )
    }

    @State private var isReviewModePresented = false
    @State private var isContextLogPresented = false

    var welcomePresentation: Binding<Bool> {
        Binding(
            get: { walkthroughController.isWelcomePresented },
            set: { isPresented in
                if !isPresented && walkthroughController.isWelcomePresented {
                    walkthroughController.skip()
                }
            }
        )
    }

    var body: some View {
        ZStack {
            if store.isInitialized {
                NavigationSplitView(columnVisibility: computedColumnVisibility) {
                    MacSidebarView(workspaceStore: store, selectedTab: $selectedTab)
                        .navigationSplitViewColumnWidth(
                            min: Self.sidebarMinimumWidth,
                            ideal: Self.sidebarIdealWidth,
                            max: Self.sidebarMaximumWidth
                        )
                } detail: {
                    VStack(spacing: 0) {
                        switch selectedTab {
                        case .dashboard:
                            DashboardView(
                                workspaceStore: store,
                                pendingProposalCount: aiWorkspaceStore.pendingProposalCount,
                                onOpenAIChat: { selectedTab = .ai }
                            )
                        case .todo:
                            MacTodoView(
                                store: store,
                                startChat: startChatFromTodo(_:),
                                walkthroughController: walkthroughController
                            )
                        case .schedule:
                            MacScheduleView(
                                workspaceStore: store,
                                walkthroughController: walkthroughController
                            )
                        case .ai:
                            AIWorkspaceView(
                                aiWorkspaceStore: aiWorkspaceStore,
                                workspaceStore: store,
                                isChatInputFocused: .constant(false)
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .inspector(isPresented: computedInspectorPresented) {
                        MacAIInspectorView(
                            store: store,
                            aiWorkspaceStore: aiWorkspaceStore,
                            activeTab: selectedTab
                        )
                            .inspectorColumnWidth(
                                min: Self.inspectorMinimumWidth,
                                ideal: Self.inspectorIdealWidth,
                                max: Self.inspectorMaximumWidth
                            )
                    }
                }
            } else {
                OnboardingView {
                    isImportingVault = true
                }
                .spotlightTarget(.setupFolderLink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.canvas)
            }
        }
        .overlay {
            MacSpotlightTourOverlay(onboardingManager: walkthroughController.onboardingManager)
        }
        .environmentObject(walkthroughController.onboardingManager)
        .overlay(alignment: .top) {
            if let bannerMessage = store.bannerMessage {
                TransientBannerView(message: bannerMessage)
                    .padding(.top, 14)
                    .transition(PaperMotion.transition(.move(edge: .top).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .fileImporter(
            isPresented: $isImportingVault,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let selectedURL = urls.first else { return }
            store.linkWorkspaceFolder(at: selectedURL)
            walkthroughController.onboardingManager.notifyFolderLinked()
        }
        .task {
            guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
            store.restoreBookmarkedVaultIfAvailable()
        }
        .onChange(of: store.isInitialized) { _, isInitialized in
            guard isInitialized else { return }
            walkthroughController.presentWhenWorkspaceIsReady()
        }
        .sheet(isPresented: welcomePresentation) {
            WalkthroughWelcomeSheet(
                begin: walkthroughController.begin,
                skip: walkthroughController.skip
            )
        }
        .sheet(isPresented: $isReviewModePresented) {
            ReviewModeView(workspaceStore: store)
        }
        .sheet(isPresented: $isContextLogPresented) {
            ContextEngineLogSheet(workspaceStore: store)
        }
        .onAppear {
            uiSidebarCollapsed = isSidebarCollapsed
            uiInspectorCollapsed = isInspectorCollapsed
            uiActivePane = activePane
            if store.isInitialized {
                walkthroughController.presentWhenWorkspaceIsReady()
            }
        }
        // ── Menu bar / keyboard shortcut notifications ─────────────
        .onReceive(NotificationCenter.default.publisher(for: .macToggleInspector)) { _ in
            uiInspectorCollapsed.toggle()
            walkthroughController.onboardingManager.notifyInspectorToggled()
        }
        .onReceive(NotificationCenter.default.publisher(for: .macOpenVault)) { _ in
            isImportingVault = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .macStartReviewMode)) { _ in
            isReviewModePresented = true
            walkthroughController.onboardingManager.notifyReviewModeOpened()
        }
        .onReceive(NotificationCenter.default.publisher(for: .macClearContextLog)) { _ in
            isContextLogPresented = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .macNewAIConversation)) { _ in
            aiWorkspaceStore.prepareForNewConversation()
            selectedTab = .ai
        }
        .onReceive(NotificationCenter.default.publisher(for: .macAskAboutToday)) { _ in
            selectedTab = .ai
            Task {
                await aiWorkspaceStore.sendMessage("What tasks do I have scheduled today?", using: store)
            }
        }
        .onChange(of: walkthroughController.onboardingManager.currentStep) { _, step in
            guard let tab = step?.targetTab else { return }
            selectedTab = tab
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: {
                    uiInspectorCollapsed.toggle()
                    walkthroughController.onboardingManager.notifyInspectorToggled()
                }) {
                    Image(systemName: "sidebar.right")
                }
                .accessibilityLabel("Toggle AI Inspector")
                .spotlightTarget(.aiInspectorSidebar)
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help("Toggle AI Inspector Panel (⌥⌘I)")
                .disabled(selectedTab == .ai)
                .opacity(selectedTab == .ai ? 0 : 1)
            }
        }
    }

    func startChatFromTodo(_ prompt: String) {
        uiInspectorCollapsed = false
        Task {
            _ = await aiWorkspaceStore.startConversation(initialPrompt: prompt, using: store)
            uiInspectorCollapsed = false
        }
    }
}
#endif
