import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct WorkspaceTabContainerView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @ObservedObject var aiWorkspaceStore: AIWorkspaceStore
    @State private var activeTab: WorkspaceTab = .todo
    @State private var scheduleSpan: ScheduleSpan = .oneDay
    @State private var isScheduleSheetPresented = false
    @State private var scheduleSheetDetent: BottomSheetDetent = .collapsed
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

                ScheduleView(
                    workspaceStore: workspaceStore,
                    scheduleSpan: $scheduleSpan,
                    isSheetPresented: $isScheduleSheetPresented,
                    sheetDetent: $scheduleSheetDetent
                )
                    .tag(WorkspaceTab.schedule)
                    .ignoresSafeArea(.keyboard, edges: .bottom)

                AIWorkspaceView(aiWorkspaceStore: aiWorkspaceStore, workspaceStore: workspaceStore)
                    .tag(WorkspaceTab.ai)
            }
            #if os(iOS) || os(visionOS)
            .tabViewStyle(.page(indexDisplayMode: .never))
            #endif

            if activeTab == .schedule && isScheduleSheetPresented {
                GeometryReader { sheetGeometry in
                    BottomSheet(
                        title: "Unscheduled Staging Pool",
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
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .coordinateSpace(name: scheduleWorkspaceCoordinateSpace)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !(activeTab == .schedule && isScheduleSheetPresented) {
                FloatingPaperDock(activeTab: $activeTab)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
        .onChange(of: activeTab) { _, newTab in
            dismissKeyboard()

            guard newTab != .schedule else { return }

            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                isScheduleSheetPresented = false
                scheduleSheetDetent = .collapsed
            }
        }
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
