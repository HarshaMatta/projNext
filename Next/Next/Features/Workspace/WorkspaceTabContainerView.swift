import SwiftUI
import NextCore
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct WorkspaceTabContainerView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @ObservedObject var walkthroughController: WalkthroughController
    @State private var activeTab: WorkspaceTab = .dashboard
    @State private var scheduleSpan: ScheduleSpan = .oneDay
    @State private var isScheduleSheetPresented = false
    @State private var scheduleSheetDetent: BottomSheetDetent = .collapsed
    @State private var isAIInputFocused = false
    @State private var isAIInConversation = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let scheduleDays = ScheduleDay.upcoming()

    private var visibleScheduleDays: [ScheduleDay] {
        Array(scheduleDays.prefix(scheduleSpan.columnCount))
    }

    var body: some View {
        ZStack {
            TabView(selection: $activeTab) {
                TodoView(
                    workspaceStore: workspaceStore,
                    startChat: startChatFromDashboard(_:)
                )
                    .tag(WorkspaceTab.todo)

                DashboardView(
                    workspaceStore: workspaceStore,
                    pendingProposalCount: aiWorkspaceStore.pendingProposalCount,
                    onOpenAIChat: { activeTab = .ai }
                )
                    .tag(WorkspaceTab.dashboard)

                ScheduleView(
                    workspaceStore: workspaceStore,
                    scheduleSpan: $scheduleSpan,
                    isSheetPresented: $isScheduleSheetPresented,
                    sheetDetent: $scheduleSheetDetent
                )
                    .tag(WorkspaceTab.schedule)
                    .ignoresSafeArea(.keyboard, edges: .bottom)

                AIWorkspaceView(
                    aiWorkspaceStore: aiWorkspaceStore,
                    workspaceStore: workspaceStore,
                    isChatInputFocused: $isAIInputFocused,
                    isInConversation: $isAIInConversation
                )
                    .tag(WorkspaceTab.ai)
            }
            #if os(iOS) || os(visionOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif

            if activeTab == .schedule && isScheduleSheetPresented {
                GeometryReader { sheetGeometry in
                    BottomSheet(
                        title: "Unscheduled",
                        detent: $scheduleSheetDetent,
                        availableHeight: sheetGeometry.size.height,
                        onClose: {
                            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                                isScheduleSheetPresented = false
                                scheduleSheetDetent = .collapsed
                            }
                        }
                    ) {
                        StagingPoolDrawer(groups: workspaceStore.cachedStagingGroups)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .zIndex(2)
                    .transition(PaperMotion.transition(.move(edge: .bottom).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .coordinateSpace(name: scheduleWorkspaceCoordinateSpace)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if shouldShowDock {
                VStack(spacing: 8) {
                    if activeTab == .todo {
                        BottomQuickCaptureBar {
                            NotificationCenter.default.post(name: .quickAddTaskTriggered, object: nil)
                        }
                        .padding(.horizontal, 16)
                    }

                    FloatingPaperDock(activeTab: $activeTab)
                        .padding(.horizontal, 24)
                }
                .padding(.top, 8)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isAIInConversation)
        .overlay(alignment: .bottom) {
            if let step = walkthroughController.activeStep {
                WalkthroughCoachmark(
                    step: step,
                    advance: walkthroughController.advance,
                    dismiss: walkthroughController.skip
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 78)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: welcomePresentation) {
            WalkthroughWelcomeSheet(
                begin: walkthroughController.begin,
                skip: walkthroughController.skip
            )
            .presentationDetents([.height(420)])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.canvas)
        }
        .onChange(of: activeTab) { _, newTab in
            dismissKeyboard()
            isAIInputFocused = false

            guard newTab != .schedule else { return }

            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                isScheduleSheetPresented = false
                scheduleSheetDetent = .collapsed
            }
        }
        .onChange(of: walkthroughController.activeStep) { _, step in
            guard let step else { return }
            activeTab = step.tab
        }
        .onChange(of: workspaceStore.isWeekPlanPreviewRequested) { _, requested in
            if requested { activeTab = .schedule }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffTaskRequested)) { _ in
            activeTab = .todo
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextHandoffScheduleRequested)) { _ in
            activeTab = .schedule
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetDeepLinkReceived)) { note in
            guard let route = note.object as? WidgetDeepLink else { return }
            switch route {
            case .todoToday:
                activeTab = .todo
            case .schedule:
                activeTab = .schedule
            case .ai:
                activeTab = .ai
            case .capture:
                break
            }
        }
    }

    private var welcomePresentation: Binding<Bool> {
        Binding(
            get: { walkthroughController.isWelcomePresented },
            set: { isPresented in
                if !isPresented && walkthroughController.isWelcomePresented {
                    walkthroughController.skip()
                }
            }
        )
    }

    private var shouldShowDock: Bool {
        !(activeTab == .schedule && isScheduleSheetPresented)
            && !(activeTab == .ai && isAIInConversation)
    }

    private func dismissKeyboard() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    private func startChatFromDashboard(_ prompt: String) {
        Task {
            guard await aiWorkspaceStore.startConversation(initialPrompt: prompt, using: workspaceStore) != nil else {
                return
            }

            activeTab = .ai
        }
    }
}
