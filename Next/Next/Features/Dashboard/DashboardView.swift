import SwiftUI

@MainActor
struct DashboardView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    let pendingProposalCount: Int
    let onOpenAIChat: () -> Void
    @StateObject private var widgetSettings = DashboardWidgetSettings()
    @StateObject private var focusTimerState = LiveFocusTimerState()
    @State private var isCustomizeSheetPresented = false
    @Environment(\.workspaceLayoutMode) private var layoutMode

    init(
        workspaceStore: WorkspaceStore,
        pendingProposalCount: Int = 0,
        onOpenAIChat: @escaping () -> Void = {}
    ) {
        self.workspaceStore = workspaceStore
        self.pendingProposalCount = pendingProposalCount
        self.onOpenAIChat = onOpenAIChat
    }

    private var snapshot: DashboardMetricsSnapshot {
        DashboardMetricsEngine.computeSnapshot(
            from: workspaceStore.allTasks,
            availability: workspaceStore.schedulingAvailability
        )
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 20) {
                    headerView
                    statCardsGrid(availableWidth: geometry.size.width)
                    dashboardContent(availableWidth: geometry.size.width)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.canvas)
        .accessibilityIdentifier("dashboard.workspace")
        .sheet(isPresented: $isCustomizeSheetPresented) {
            WidgetCustomizeSheet(settings: widgetSettings)
        }
    }

    // MARK: - Header
    private var headerView: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Dashboard")
                    .font(.system(size: 28, weight: .bold, design: .serif))
                    .foregroundStyle(Color.primary)
                
                Text(formattedDate())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: { isCustomizeSheetPresented = true }) {
                Label("Customize Widgets", systemImage: "slider.horizontal.3")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.surfaceElevated, in: Capsule())
                    .overlay(Capsule().stroke(Color.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Summary Stat Cards
    private func statCardsGrid(availableWidth: CGFloat) -> some View {
        LazyVGrid(columns: statCardColumns(availableWidth: availableWidth), spacing: 12) {
            if widgetSettings.isEnabled(.executionPulse) {
                DashboardStatCard(
                    title: "Velocity",
                    value: "\(Int(snapshot.todayVelocity * 100))%",
                    subtitle: "\(snapshot.completedTodayCount) of \(snapshot.totalTodayCount) completed today",
                    icon: "chart.bar.fill",
                    accentColor: .blue
                )
            }

            DashboardStatCard(
                title: "Focus Time",
                value: "\(snapshot.completedFocusMinutesToday / 60)h \(snapshot.completedFocusMinutesToday % 60)m",
                subtitle: "\(snapshot.plannedFocusMinutesToday / 60)h planned today",
                icon: "clock.fill",
                accentColor: .purple
            )

            if widgetSettings.isEnabled(.procrastinationHeatmap) {
                DashboardStatCard(
                    title: "Friction Tasks",
                    value: "\(snapshot.highFrictionTasks.count)",
                    subtitle: "Tasks rolled 2+ times",
                    icon: "flame.fill",
                    accentColor: .orange
                )
            }

            if widgetSettings.isEnabled(.vaultHealth) {
                DashboardStatCard(
                    title: "Vault Health",
                    value: snapshot.vaultHealth.totalWarnings == 0 ? "100%" : "\(snapshot.vaultHealth.totalWarnings) Alerts",
                    subtitle: snapshot.vaultHealth.totalWarnings == 0 ? "Clean vault format" : "Warnings detected",
                    icon: "shield.fill",
                    accentColor: snapshot.vaultHealth.totalWarnings == 0 ? .green : .red
                )
            }
        }
    }

    private func statCardColumns(availableWidth: CGFloat) -> [GridItem] {
        let count: Int
        if availableWidth >= 1_050 {
            count = 4
        } else if availableWidth >= 560 {
            count = 2
        } else {
            count = 1
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    @ViewBuilder
    private func dashboardContent(availableWidth: CGFloat) -> some View {
        if !layoutMode.usesDesktopWorkspace || availableWidth < 560 {
            singleColumnLayout
        } else if availableWidth < 900 {
            twoColumnLayout
        } else {
            wideDesktopLayout
        }
    }

    // MARK: - Wide Desktop Grid
    private var wideDesktopLayout: some View {
        HStack(alignment: .top, spacing: 20) {
            // Column 1: Today Timeline (Tall Left Column)
            if widgetSettings.isEnabled(.todayTimeline) {
                VStack(spacing: 20) {
                    TodayTimelineWidget(workspaceStore: workspaceStore)
                }
                .frame(maxWidth: .infinity)
            }

            // Column 2: Focus & Workload Center Stack
            VStack(spacing: 20) {
                if widgetSettings.isEnabled(.focusTimer) {
                    LiveFocusTimerWidget(store: workspaceStore, timerState: focusTimerState)
                }

                if widgetSettings.isEnabled(.nextUp) {
                    NextUpWidget(
                        nextUpTask: snapshot.nextUpTask,
                        onStartFocus: focusTimerState.start(task:),
                        onComplete: { task in workspaceStore.completeTask(task) }
                    )
                }

                if widgetSettings.isEnabled(.capacityGauge) {
                    capacityFillWidget
                }
            }
            .frame(maxWidth: .infinity)

            // Column 3: Analytics & Vault Health Right Sidebar Stack
            VStack(spacing: 20) {
                if widgetSettings.isEnabled(.deadlineRadar) {
                    DeadlineRadarWidget(
                        deadlineTasks: snapshot.deadlineTasks,
                        onComplete: { task in workspaceStore.completeTask(task) }
                    )
                }

                if widgetSettings.isEnabled(.procrastinationHeatmap) {
                    ProcrastinationHeatmapWidget(
                        highFrictionTasks: snapshot.highFrictionTasks,
                        onBatchRollover: handleBatchRollover,
                        onComplete: { task in workspaceStore.completeTask(task) }
                    )
                }

                if widgetSettings.isEnabled(.vaultHealth) {
                    VaultHealthWidget(
                        summary: snapshot.vaultHealth,
                        onCleanVault: handleCleanVault
                    )
                }

                if widgetSettings.isEnabled(.aiHub) {
                    AILayerWidget(
                        tokenUsage: snapshot.dailyTokenUsage,
                        tokenLimit: snapshot.dailyTokenLimit,
                        usagePercentage: snapshot.tokenUsagePercentage,
                        pendingProposalCount: pendingProposalCount,
                        onOpenAIChat: onOpenAIChat
                    )
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Tablet / Compact Desktop Grid
    private var twoColumnLayout: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 16) {
                if widgetSettings.isEnabled(.todayTimeline) {
                    TodayTimelineWidget(workspaceStore: workspaceStore)
                }
                if widgetSettings.isEnabled(.nextUp) {
                    NextUpWidget(
                        nextUpTask: snapshot.nextUpTask,
                        onStartFocus: focusTimerState.start(task:),
                        onComplete: { task in workspaceStore.completeTask(task) }
                    )
                }
                if widgetSettings.isEnabled(.deadlineRadar) {
                    DeadlineRadarWidget(
                        deadlineTasks: snapshot.deadlineTasks,
                        onComplete: { task in workspaceStore.completeTask(task) }
                    )
                }
                if widgetSettings.isEnabled(.capacityGauge) {
                    capacityFillWidget
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 16) {
                if widgetSettings.isEnabled(.focusTimer) {
                    LiveFocusTimerWidget(store: workspaceStore, timerState: focusTimerState)
                }
                if widgetSettings.isEnabled(.procrastinationHeatmap) {
                    ProcrastinationHeatmapWidget(
                        highFrictionTasks: snapshot.highFrictionTasks,
                        onBatchRollover: handleBatchRollover,
                        onComplete: { task in workspaceStore.completeTask(task) }
                    )
                }
                if widgetSettings.isEnabled(.vaultHealth) {
                    VaultHealthWidget(
                        summary: snapshot.vaultHealth,
                        onCleanVault: handleCleanVault
                    )
                }
                if widgetSettings.isEnabled(.aiHub) {
                    AILayerWidget(
                        tokenUsage: snapshot.dailyTokenUsage,
                        tokenLimit: snapshot.dailyTokenLimit,
                        usagePercentage: snapshot.tokenUsagePercentage,
                        pendingProposalCount: pendingProposalCount,
                        onOpenAIChat: onOpenAIChat
                    )
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Single Column Stack
    private var singleColumnLayout: some View {
        VStack(spacing: 16) {
            if widgetSettings.isEnabled(.todayTimeline) {
                TodayTimelineWidget(workspaceStore: workspaceStore)
            }
            if widgetSettings.isEnabled(.focusTimer) {
                    LiveFocusTimerWidget(store: workspaceStore, timerState: focusTimerState)
            }
            if widgetSettings.isEnabled(.nextUp) {
                NextUpWidget(
                    nextUpTask: snapshot.nextUpTask,
                    onStartFocus: focusTimerState.start(task:),
                    onComplete: { task in workspaceStore.completeTask(task) }
                )
            }
            if widgetSettings.isEnabled(.deadlineRadar) {
                DeadlineRadarWidget(
                    deadlineTasks: snapshot.deadlineTasks,
                    onComplete: { task in workspaceStore.completeTask(task) }
                )
            }
            if widgetSettings.isEnabled(.procrastinationHeatmap) {
                ProcrastinationHeatmapWidget(
                    highFrictionTasks: snapshot.highFrictionTasks,
                    onBatchRollover: handleBatchRollover,
                    onComplete: { task in workspaceStore.completeTask(task) }
                )
            }
            if widgetSettings.isEnabled(.vaultHealth) {
                VaultHealthWidget(
                    summary: snapshot.vaultHealth,
                    onCleanVault: handleCleanVault
                )
            }
            if widgetSettings.isEnabled(.capacityGauge) {
                capacityFillWidget
            }
            if widgetSettings.isEnabled(.aiHub) {
                AILayerWidget(
                    tokenUsage: snapshot.dailyTokenUsage,
                    tokenLimit: snapshot.dailyTokenLimit,
                    usagePercentage: snapshot.tokenUsagePercentage,
                    pendingProposalCount: pendingProposalCount,
                    onOpenAIChat: onOpenAIChat
                )
            }
        }
    }

    // MARK: - Capacity Fill Widget Subview
    private var capacityFillWidget: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Capacity Fill Gauge", systemImage: "gauge.with.dots.needle.50percent")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Spacer()
                Text("\(Int(snapshot.capacityFillPercentage * 100))% Capacity")
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(snapshot.capacityFillPercentage > 1.0 ? Color.red : Color.blue)
            }

            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    let width = max(0, min(geo.size.width, geo.size.width * CGFloat(snapshot.capacityFillPercentage)))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.surfaceMuted)
                            .frame(height: 8)
                        Capsule()
                            .fill(snapshot.capacityFillPercentage > 1.0 ? Color.red : Color.blue)
                            .frame(width: width, height: 8)
                    }
                }
                .frame(height: 8)

                HStack {
                    Text("\(snapshot.plannedFocusMinutesToday / 60)h \(snapshot.plannedFocusMinutesToday % 60)m Planned")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Max \(snapshot.maxWorkingMinutesToday / 60)h/day")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.line.opacity(0.6), lineWidth: 1)
        )
    }

    // MARK: - Helper Actions
    private func formattedDate() -> String {
        Self.dashboardDateFormatter.string(from: Date())
    }

    private func handleBatchRollover() {
        let todayStr = MarkdownTaskParser.isoDateFormatter.string(from: Date())
        let requests = snapshot.highFrictionTasks.compactMap { task -> BatchTaskMutationRequest? in
            let parser = MarkdownTaskParser()
            let updatedLine = parser.upsertingToken(named: "date", value: todayStr, in: task.rawLine)
            return BatchTaskMutationRequest(task: task, updatedLine: updatedLine, isCompletedCheckbox: task.isCompletedCheckbox, explicitStatus: task.explicitStatus, effectiveStatus: task.effectiveStatus, scheduledDate: todayStr, scheduledTimeWindow: task.scheduledTimeWindow, scheduledTimeBlock: task.scheduledTimeBlock, rolledCount: task.rolledCount, isRolled: task.isRolled, priority: task.priority, estimate: task.estimate, spent: task.spent)
        }
        guard !requests.isEmpty else { return }
        Task {
            do {
                guard try await workspaceStore.applyBatchAndWait(requests) == .success else {
                    workspaceStore.emitBanner("Rollover could not be saved because tasks changed")
                    return
                }
                workspaceStore.emitBanner("Rolled friction tasks to today")
            } catch {
                workspaceStore.emitBanner("Unable to roll friction tasks to today")
            }
        }
    }

    private func handleCleanVault() {
        let parser = MarkdownTaskParser()
        var requests: [BatchTaskMutationRequest] = []
        for task in workspaceStore.allTasks where !task.warnings.isEmpty {
            if let sanitized = parser.sanitizedCheckboxLine(from: task.rawLine) {
                requests.append(
                    BatchTaskMutationRequest(
                        task: task,
                        updatedLine: sanitized,
                        isCompletedCheckbox: task.isCompletedCheckbox,
                        explicitStatus: task.explicitStatus,
                        effectiveStatus: task.effectiveStatus,
                        scheduledDate: task.scheduledDate,
                        scheduledTimeWindow: task.scheduledTimeWindow,
                        scheduledTimeBlock: task.scheduledTimeBlock,
                        rolledCount: task.rolledCount,
                        isRolled: task.isRolled,
                        priority: task.priority,
                        estimate: task.estimate,
                        spent: task.spent
                    )
                )
            }
        }
        if !requests.isEmpty {
            workspaceStore.applyBatch(requests)
            workspaceStore.emitBanner("Cleaned \(requests.count) task formatting warnings")
        }
    }

    private static let dashboardDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMdyyyy")
        return formatter
    }()
}
