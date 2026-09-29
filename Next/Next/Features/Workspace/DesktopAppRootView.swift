import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct DesktopAppRootView: View {
    nonisolated static let sidebarMinimumWidth: CGFloat = 200
    nonisolated static let sidebarIdealWidth: CGFloat = 240
    nonisolated static let sidebarMaximumWidth: CGFloat = 320
    nonisolated static let inspectorMinimumWidth: CGFloat = 280
    nonisolated static let inspectorIdealWidth: CGFloat = 340
    nonisolated static let inspectorMaximumWidth: CGFloat = 480

    @ObservedObject var store: WorkspaceStore
    @ObservedObject var walkthroughController: WalkthroughController
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @EnvironmentObject private var appearanceController: AppearanceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspaceLayoutMode) private var layoutMode
    
    var isSidebarCollapsed: Bool = false
    var isInspectorCollapsed: Bool = false
    var activePane: Int = 1
    
    @Binding var selectedTab: WorkspaceTab
    @State private var isImportingVault = false

    @State private var uiSidebarCollapsed: Bool = false
    @State private var uiInspectorCollapsed: Bool = false
    @State private var uiActivePane: Int = 1
    @State private var selectedProjectTitle: String?

    init() {
        self.store = WorkspaceStore()
        self.walkthroughController = WalkthroughController()
        self.aiWorkspaceStore = AIWorkspaceStore()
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
        self.aiWorkspaceStore = aiWorkspaceStore ?? AIWorkspaceStore()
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
                #if DEBUG && os(macOS)
                traceLayout("sidebar binding request=\(val)")
                #endif
                uiSidebarCollapsed = (val == .detailOnly)
            }
        )
    }

    private var computedInspectorPresented: Binding<Bool> {
        Binding(
            get: {
                aiWorkspaceStore.isAIAvailable && !uiInspectorCollapsed && selectedTab != .ai
            },
            set: { val in
                #if DEBUG && os(macOS)
                traceLayout("inspector binding request=\(val)")
                #endif
                if val && !aiWorkspaceStore.isAIAvailable {
                    uiInspectorCollapsed = true
                    // Defer .sheet presentation to avoid triggering a state
                    // change during a NSSplitViewController constraint update
                    // pass — which would cause re-entrant
                    // _postWindowNeedsUpdateConstraints on macOS 27.
                    Task { @MainActor in
                        appearanceController.presentSettings()
                    }
                } else {
                    uiInspectorCollapsed = !val
                }
            }
        )
    }

    @State private var isReviewModePresented = false
    @State private var isContextLogPresented = false
    @State private var workspaceSelectionMessage: String? = nil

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
                    DesktopSidebarView(
                        workspaceStore: store,
                        selectedTab: $selectedTab,
                        selectedProjectTitle: $selectedProjectTitle
                    )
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
                            DesktopTodoView(
                                store: store,
                                startChat: startChatFromTodo(_:),
                                walkthroughController: walkthroughController,
                                focusedProjectTitle: $selectedProjectTitle
                            )
                        case .schedule:
                            DesktopScheduleView(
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
                    .diagnosticInspector(isPresented: computedInspectorPresented) {
                        DesktopAIInspectorView(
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
                .navigationSplitViewStyle(.balanced)
            } else {
                OnboardingView(selectionMessage: workspaceSelectionMessage) {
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
            switch result {
            case .success(let urls):
                guard let selectedURL = urls.first else {
                    workspaceSelectionMessage = "No folder was selected. Choose a workspace folder when you’re ready."
                    return
                }
                workspaceSelectionMessage = nil
                store.linkWorkspaceFolder(at: selectedURL)
                walkthroughController.onboardingManager.notifyFolderLinked()
            case .failure:
                workspaceSelectionMessage = "No folder was selected. Choose a workspace folder when you’re ready."
            }
        }
        .task {
            guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
            #if DEBUG
            if LaunchQAHarness.prepareWorkspaceIfRequested(store: store) {
                walkthroughController.skip()
            } else {
                store.restoreBookmarkedVaultIfAvailable()
            }
            #else
            store.restoreBookmarkedVaultIfAvailable()
            #endif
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
            // Defer state mutations that affect NavigationSplitView column
            // visibility and inspector presentation. Firing these synchronously
            // during .onAppear (which is called mid-layout-pass on macOS 27)
            // causes re-entrant _postWindowNeedsUpdateConstraints exceptions.
            Task { @MainActor in
                uiSidebarCollapsed = isSidebarCollapsed || !layoutMode.keepsSidebarVisible
                uiInspectorCollapsed = isInspectorCollapsed || !layoutMode.keepsInspectorVisible
                uiActivePane = activePane
                if store.isInitialized {
                    walkthroughController.presentWhenWorkspaceIsReady()
                }
            }
        }
        .onChange(of: layoutMode) { _, newMode in
            #if DEBUG && os(macOS)
            traceLayout("applying mode=\(newMode)")
            #endif
            // Defer split-view and inspector state mutations. When these fire
            // during an AppKit constraint/layout pass, synchronous mutations to
            // uiSidebarCollapsed / uiInspectorCollapsed cause re-entrant
            // _postWindowNeedsUpdateConstraints exceptions on macOS 27.
            Task { @MainActor in
                if !newMode.keepsSidebarVisible {
                    uiSidebarCollapsed = true
                } else if newMode == .tabletRegular || newMode == .tabletWide || newMode == .macDesktop {
                    uiSidebarCollapsed = false
                }

                if !newMode.keepsInspectorVisible {
                    uiInspectorCollapsed = true
                }
            }
        }
        #if DEBUG && os(macOS)
        .modifier(DebugLayoutTraceModifier(
            selectedTab: selectedTab,
            layoutMode: layoutMode,
            uiSidebarCollapsed: uiSidebarCollapsed,
            uiInspectorCollapsed: uiInspectorCollapsed,
            inspectorPresented: computedInspectorPresented.wrappedValue,
            isAIAvailable: aiWorkspaceStore.isAIAvailable,
            themeRefreshID: appearanceController.themeRefreshID,
            isSettingsPresented: appearanceController.isSettingsPresented,
            traceLayout: traceLayout
        ))
        #endif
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
                .accessibilityIdentifier("workspace.inspector.toggle")
                .spotlightTarget(.aiInspectorSidebar)
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help("Toggle AI Inspector Panel (⌥⌘I)")
                .disabled(selectedTab == .ai)
                .opacity(selectedTab == .ai ? 0 : 1)
            }
        }
    }

    #if DEBUG && os(macOS)
    private func traceLayout(_ event: String) {
        NextLayoutTrace.record("\(event) mode=\(layoutMode) tab=\(selectedTab) sidebarCollapsed=\(uiSidebarCollapsed) inspectorCollapsed=\(uiInspectorCollapsed) inspectorPresented=\(computedInspectorPresented.wrappedValue) AI=\(aiWorkspaceStore.isAIAvailable)")
    }
    #endif

    func startChatFromTodo(_ prompt: String) {
        uiInspectorCollapsed = false
        Task {
            _ = await aiWorkspaceStore.startConversation(initialPrompt: prompt, using: store)
            uiInspectorCollapsed = false
        }
    }
}

typealias MacAppRootView = DesktopAppRootView

#if DEBUG && os(macOS)
/// Consolidates the 10 DEBUG-only layout trace modifiers into one struct so the
/// Swift type-checker doesn't time out on a deeply nested modifier chain.
private struct DebugLayoutTraceModifier: ViewModifier {
    let selectedTab: WorkspaceTab
    let layoutMode: WorkspaceLayoutMode
    let uiSidebarCollapsed: Bool
    let uiInspectorCollapsed: Bool
    let inspectorPresented: Bool
    let isAIAvailable: Bool
    let themeRefreshID: UUID
    let isSettingsPresented: Bool
    let traceLayout: (String) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { traceLayout("workspace appear identity=\(themeRefreshID)") }
            .onDisappear { traceLayout("workspace disappear identity=\(themeRefreshID)") }
            .onChange(of: selectedTab) { old, _ in traceLayout("tab from=\(old)") }
            .onChange(of: layoutMode) { old, _ in traceLayout("mode from=\(old)") }
            .onChange(of: uiSidebarCollapsed) { _, _ in traceLayout("sidebar") }
            .onChange(of: uiInspectorCollapsed) { _, _ in traceLayout("inspector collapsed") }
            .onChange(of: inspectorPresented) { _, _ in traceLayout("inspector presentation") }
            .onChange(of: isAIAvailable) { _, _ in traceLayout("AI availability") }
            .onChange(of: themeRefreshID) { old, _ in traceLayout("theme reconstruction from=\(old)") }
            .onChange(of: isSettingsPresented) { _, value in traceLayout("settings=\(value)") }
    }
}
#endif
