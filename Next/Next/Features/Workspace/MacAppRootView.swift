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
    @StateObject private var aiWorkspaceStore = AIWorkspaceStore()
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
        self._selectedTab = .constant(.todo)
        self.isSidebarCollapsed = false
        self.isInspectorCollapsed = false
        self.uiSidebarCollapsed = false
        self.uiInspectorCollapsed = false
        self.activePane = 1
        self.uiActivePane = 1
    }

    init(store: WorkspaceStore, selectedTab: Binding<WorkspaceTab> = .constant(.todo)) {
        self.store = store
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
                !uiInspectorCollapsed
            },
            set: { val in
                uiInspectorCollapsed = !val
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
                        case .todo:
                            MacTodoView(store: store, startChat: startChatFromTodo(_:))
                        case .schedule:
                            MacScheduleView(workspaceStore: store)
                        case .ai:
                            AIWorkspaceView(aiWorkspaceStore: aiWorkspaceStore, workspaceStore: store)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .inspector(isPresented: computedInspectorPresented) {
                        MacAIInspectorView(store: store, aiWorkspaceStore: aiWorkspaceStore)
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.canvas)
            }
        }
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
        }
        .task {
            store.restoreBookmarkedVaultIfAvailable()
        }
        .onAppear {
            uiSidebarCollapsed = isSidebarCollapsed
            uiInspectorCollapsed = isInspectorCollapsed
            uiActivePane = activePane
        }
        // ── Menu bar / keyboard shortcut notifications ─────────────
        .onReceive(NotificationCenter.default.publisher(for: .macToggleInspector)) { _ in
            uiInspectorCollapsed.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .macOpenVault)) { _ in
            isImportingVault = true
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
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: {
                    NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
                }) {
                    Label("Toggle Sidebar", systemImage: "sidebar.left")
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
            }
            
            ToolbarItem(placement: .principal) {
                Text(selectedTab.title)
                    .font(.headline)
            }
            
            ToolbarItem(placement: .primaryAction) {
                Button(action: {
                    uiInspectorCollapsed.toggle()
                }) {
                    Label("Toggle Inspector", systemImage: "sidebar.right")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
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
