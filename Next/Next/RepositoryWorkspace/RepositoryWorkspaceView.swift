import NextDomain
import SwiftUI

struct RepositoryWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let isSynthetic: Bool
    let runID: String

    enum SectionName: String, Hashable {
        case today = "Today", week = "Week", lists = "Lists", review = "Review"
        case history = "All days", outbox = "Outbox", imports = "Import", reconciliation = "Reconciliation"

        var normalizedPrimary: SectionName {
            switch self {
            case .reconciliation: return .review
            case .history, .outbox, .imports: return .today
            default: return self
            }
        }
    }

    private enum SidebarDestination: Hashable {
        case section(SectionName)
        case inbox
        case project(DomainID)
    }

    @Environment(\.timeZone) private var planningZone
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("next.workspace.landing") private var landing = SectionName.today

    @State private var tab: SectionName
    @State private var sidebarSelection: SidebarDestination?
    @State private var capture: TaskEditorDraft?
    @State private var sessionSheet: WorkspaceSessionSheet?
    @State private var projectPath: [DomainID] = []
    @State private var exportPresented = false
    @State private var settingsPresented = false
    @State private var notificationsPresented = false
    @Binding private var pendingAction: WorkspaceLaunchAction?
    @State private var selectedScheduleDay: DateOnly?
    @State private var filteredScheduleDay: DateOnly?
    @State private var scheduleIssue: String?
    @State private var showAssistantShortcut = false
    @State private var quickPlanPresented = false
    @State private var spanDays: Int = 5
    @State private var iosSpanDays: Int = 3
    @ObservedObject private var calendarService = SystemCalendarService.shared
    private let showWorkspaceSettings: (() -> Void)?
    private let initialWeekTrayPresented: Bool

    init(
        model: RepositoryWorkspaceModel,
        runID: String = "production",
        isSynthetic: Bool = false,
        initialSection: SectionName? = nil,
        initialWeekTrayPresented: Bool = false,
        pendingAction: Binding<WorkspaceLaunchAction?> = .constant(nil),
        showWorkspaceSettings: (() -> Void)? = nil
    ) {
        _pendingAction = pendingAction
        self.showWorkspaceSettings = showWorkspaceSettings
        self.initialWeekTrayPresented = initialWeekTrayPresented
        self.model = model
        self.runID = runID
        self.isSynthetic = isSynthetic
        let saved = UserDefaults.standard.string(forKey: "next.workspace.landing").flatMap(SectionName.init(rawValue:))
        let initial = (initialSection ?? saved ?? .today).normalizedPrimary
        _tab = State(initialValue: initial)
        _sidebarSelection = State(initialValue: .section(initial))
    }

    private var usesSplitShell: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass == .regular
        #endif
    }

    private var activeProjectID: DomainID? {
        if case let .project(id) = sidebarSelection, usesSplitShell {
            return id
        }
        return projectPath.last
    }

    var body: some View {
        Group {
            if usesSplitShell {
                splitShell
            } else {
                compactShell
            }
        }
        .background(Color.canvas)
        .overlay(alignment: usesSplitShell ? .bottomLeading : .bottom) {
            WorkspaceUndoToast(controller: model.undoController)
                .padding(.leading, usesSplitShell ? 24 : 0)
                .padding(.bottom, usesSplitShell ? 18 : 88)
        }
        .onChange(of: pendingAction, initial: true) { _, value in
            if let value { open(value); pendingAction = nil }
        }
        .onOpenURL { url in
            if isSynthetic, let action = WorkspaceLaunchAction(url: url) { open(action) }
        }
        .alert("Assistant shortcut", isPresented: $showAssistantShortcut) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The native AI screen is unavailable from this shortcut. Approved assistant connections are unchanged.")
        }
        .sheet(isPresented: $exportPresented) { WorkspaceExportSheet(model: model) }
        .sheet(isPresented: $quickPlanPresented) {
            QuickPlanSheet(model: model) { previews, target in
                model.setPreviewBlocks(previews)
                tab = target
                sidebarSelection = .section(target)
            }
        }
        .sheet(isPresented: $settingsPresented) {
            WorkspaceSettingsSheet(
                value: model.planningPreferences ?? .init(),
                model: model,
                runID: runID,
                isSynthetic: isSynthetic,
                save: { updated in
                    model.planningPreferences = updated
                    if let binding = model.snapshot?.binding {
                        return WorkspacePlanningStore().save(updated, for: binding)
                    }
                    return true
                },
                notifications: { notificationsPresented = true },
                export: { exportPresented = true }
            )
            .environmentObject(AppearanceController.current ?? AppearanceController())
        }
        .sheet(isPresented: $notificationsPresented) {
            if let snapshot = model.snapshot {
                WorkspaceNotificationSettings(snapshot: snapshot, onboarding: false) { _ in true }
            }
        }
        .sheet(item: $capture) { value in
            TaskEditorSheet(
                draft: value,
                projects: model.projectChoices(forCapture: value.taskID == nil),
                parents: model.parentChoices,
                busy: model.isBusy,
                error: model.errorMessage,
                save: model.saveTaskEditor,
                confirm: model.confirmAction,
                discardReview: model.discardAction,
                cancel: model.discardEditor
            )
        }
        .sheet(item: $sessionSheet) { sheet in
            switch sheet {
            case .makeTime(let taskID):
                MakeTimeSheet(model: model, focus: taskID, weekly: tab == .week)
            case .move(let move):
                MakeTimeSheet(model: model, focus: move.session.taskId, move: move, weekly: tab == .week)
            case .chooseTask:
                NavigationStack {
                    List(model.sessionTaskChoices) { task in
                        Button(task.content.title) {
                            let start = filteredScheduleDay.flatMap { try? PlanningDay($0, timeZone: planningZone) }?
                                .instant(at: 9 * 60)
                            sessionSheet = .edit(WorkspaceSessionDraft(
                                taskId: task.id,
                                timeZone: planningZone,
                                start: tab == .week ? start ?? Date() : Date()
                            ))
                        }
                        .accessibilityIdentifier("session-task-\(task.id.rawValue)")
                    }
                    .navigationTitle("Choose a task")
                    .toolbar { Button("Cancel") { sessionSheet = nil } }
                }
            case let .edit(draft):
                WorkspaceSessionEditor(
                    model: model,
                    draft: draft,
                    projectTarget: model.projectTarget(for: draft.taskId),
                    confirmDeadlineWarning: true
                )
            }
        }
        #if os(macOS)
        .frame(minWidth: 780, minHeight: 600)
        .focusedSceneValue(\.repositoryCommands, RepositoryCommandActions(
            capture: { capture = model.beginTaskEditor(projectID: activeProjectID.map { TaskPresentationID(rawValue: $0.rawValue) }) },
            edit: nil,
            toggle: nil,
            undo: model.undoController.canUndo ? { Task { await model.performUndo() } } : nil,
            quickPlan: { quickPlanPresented = true }
        ))
        #endif
    }

    // MARK: - macOS / Regular Split Shell

    private var splitShell: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        sidebarSectionTitle("Workspace")
                        sidebarPrimaryRow(.today, icon: "sun.max")
                        sidebarPrimaryRow(.week, icon: "calendar")
                        sidebarPrimaryRow(.lists, icon: "list.bullet")
                        sidebarReviewRow

                        sidebarSectionTitle("Projects")
                            .padding(.top, 14)

                        let inboxSelected = sidebarSelection == .inbox
                        Button {
                            sidebarSelection = .inbox
                            tab = .lists
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "tray")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(inboxSelected ? Color.inkPrimary : Color.inkSecondary)
                                    .frame(width: 20)
                                Text("Inbox")
                                    .font(.editorialSans(14, weight: inboxSelected ? .semibold : .medium))
                                    .foregroundStyle(Color.inkPrimary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                inboxSelected ? Color.surfaceAccentSelected : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(inboxSelected ? Color.selectionAccent.opacity(0.6) : Color.clear, lineWidth: 0.75)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sidebar-inbox")

                        ForEach(model.snapshot?.projectProjections ?? []) { project in
                            let palette = ProjectPalette(rawValue: project.content.palette ?? "") ?? .slate
                            let color = PaperTheme.color(for: palette, isLight: colorScheme != .dark)
                            let isSelected = sidebarSelection == .project(project.id)
                            Button {
                                sidebarSelection = .project(project.id)
                            } label: {
                                HStack(spacing: 9) {
                                    Circle()
                                        .fill(color)
                                        .frame(width: 8, height: 8)
                                        .frame(width: 20)
                                    Text(project.content.title)
                                        .font(.editorialSans(14, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(Color.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    isSelected ? Color.surfaceAccentSelected : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(isSelected ? Color.selectionAccent.opacity(0.6) : Color.clear, lineWidth: 0.75)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("sidebar-project-\(project.id.rawValue)")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }

                Divider()

                Button {
                    quickPlanPresented = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Color.inkSecondary)
                        Text("Quick Plan")
                            .font(.editorialSans(14, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                        Spacer()
                        #if os(macOS)
                        Text("⌘K")
                            .font(.organicMono(10, weight: .medium))
                            .foregroundStyle(Color.inkMuted)
                        #endif
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sidebar-quick-plan")

                Button {
                    openSettings()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape")
                            .foregroundStyle(Color.inkSecondary)
                        Text("Settings")
                            .font(.editorialSans(14, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sidebar-settings")
            }
            .background(Color.sidebarShade)
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 290)
        } detail: {
            Group {
                if case let .project(projectID) = sidebarSelection {
                    ProjectWorkspace(model: model, projectID: projectID, preferences: runID)
                } else {
                    NavigationStack(path: $projectPath) {
                        mainSectionContent(showHeader: true)
                            .navigationDestination(for: DomainID.self) {
                                ProjectWorkspace(model: model, projectID: $0, preferences: runID)
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvas)
        }
        .onChange(of: sidebarSelection) { _, selection in
            if !projectPath.isEmpty {
                projectPath.removeAll()
            }
            if case let .section(section) = selection {
                tab = section
            }
        }
    }

    private func sidebarSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.editorialSans(11, weight: .semibold))
            .foregroundStyle(Color.inkMuted)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }

    private func sidebarPrimaryRow(_ section: SectionName, icon: String) -> some View {
        let isSelected = sidebarSelection == .section(section)
        return Button {
            sidebarSelection = .section(section)
            tab = section
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? Color.inkPrimary : Color.inkSecondary)
                    .frame(width: 20)
                Text(section.rawValue)
                    .font(.editorialSans(14, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(Color.inkPrimary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? Color.surfaceAccentSelected : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.selectionAccent.opacity(0.6) : Color.clear, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar-\(section.rawValue.lowercased())")
    }

    private var sidebarReviewRow: some View {
        let isSelected = sidebarSelection == .section(.review)
        return Button {
            sidebarSelection = .section(.review)
            tab = .review
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? Color.inkPrimary : Color.inkSecondary)
                    .frame(width: 20)
                Text("Review")
                    .font(.editorialSans(14, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(Color.inkPrimary)
                Spacer()
                if model.reviewCount > 0 {
                    Text("\(model.reviewCount)")
                        .font(.organicMono(11, weight: .semibold))
                        .foregroundStyle(Color.inkSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.surfaceMuted, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? Color.surfaceAccentSelected : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.selectionAccent.opacity(0.6) : Color.clear, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar-review")
    }

    // MARK: - iOS Compact Shell

    private var compactShell: some View {
        NavigationStack(path: $projectPath) {
            VStack(spacing: 10) {
                compactHeader
                mainSectionContent(showHeader: false)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .background(Color.canvas)
            #if os(iOS)
            .toolbar(projectPath.isEmpty ? .hidden : .visible, for: .navigationBar)
            #endif
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if projectPath.isEmpty {
                    V2PaperDock(
                        activeTab: $tab,
                        onQuickCapture: {
                            capture = model.beginTaskEditor(projectID: activeProjectID.map { TaskPresentationID(rawValue: $0.rawValue) })
                        }
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(
                        LinearGradient(
                            stops: [
                                .init(color: Color.canvas.opacity(0.0), location: 0.0),
                                .init(color: Color.canvas, location: 0.14),
                                .init(color: Color.canvas, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .ignoresSafeArea(edges: .bottom)
                    )
                }
            }
            .navigationDestination(for: DomainID.self) {
                ProjectWorkspace(model: model, projectID: $0, preferences: runID)
            }
        }
    }

    private var compactHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.normalizedPrimary.rawValue)
                    .font(.literarySerif(28, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                if isSynthetic {
                    Text("Synthetic (\(runID))")
                        .font(.organicMono(10))
                        .foregroundStyle(Color.inkMuted)
                        .accessibilityIdentifier("synthetic-workspace")
                }
            }

            Spacer()

            HeaderActionButton(
                systemName: "sparkles",
                accessibilityLabel: "Quick Plan"
            ) {
                quickPlanPresented = true
            }
            .accessibilityIdentifier("header-quick-plan-button")

            Button {
                tab = .review
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tab == .review ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tab == .review ? Color.selectionAccent : Color.inkMuted)
                        .frame(width: 38, height: 38)
                        .background(tab == .review ? Color.surfaceAccentSelected : Color.surfaceEditor)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .paperControlBorder(
                            RoundedRectangle(cornerRadius: 12, style: .continuous),
                            stroke: tab == .review ? Color.selectionAccent : PaperTheme.emphasisLine
                        )

                    if model.reviewCount > 0 {
                        Text("\(model.reviewCount)")
                            .font(.organicMono(9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.warning, in: Capsule())
                            .offset(x: 5, y: -5)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Review")
            .accessibilityIdentifier("header-review-button")

            HeaderActionButton(
                systemName: "gearshape.fill",
                accessibilityLabel: "Settings"
            ) {
                openSettings()
            }
            .accessibilityIdentifier("header-settings-button")
        }
    }

    // MARK: - Main Section Content

    @ViewBuilder
    private func mainSectionContent(showHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if showHeader {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.normalizedPrimary.rawValue)
                            .font(.literarySerif(28, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                        if isSynthetic {
                            Text("Synthetic workspace (\(runID))")
                                .font(.organicMono(10))
                                .foregroundStyle(Color.inkMuted)
                                .accessibilityIdentifier("synthetic-workspace")
                        }
                    }

                    Spacer()
                }
                .padding(.top, 12)
            }

            if let error = model.errorMessage {
                HStack {
                    Text(error)
                        .font(.editorialSans(13))
                        .foregroundStyle(Color.destructive)
                        .accessibilityIdentifier("repository-error")
                    if model.requiresReload {
                        Spacer()
                        Button("Reload saved changes") { Task { await model.refresh() } }
                            .disabled(model.isBusy)
                            .accessibilityIdentifier("repository-reload")
                    }
                }
                .padding(10)
                .paperSurface(fill: Color.warningSurface, stroke: Color.destructiveStroke)
            }

            switch tab.normalizedPrimary {
            case .lists:
                tasks
            case .today:
                TodayWorkspaceView(
                    model: model,
                    usesSplitShell: usesSplitShell,
                    canEditSession: canAdjustSchedule,
                    onOpenTaskCapture: { capture = model.beginTaskEditor() },
                    onOpenSessionSheet: { sessionSheet = $0 }
                )
            case .week:
                WeekWorkspaceView(
                    model: model,
                    usesSplitShell: usesSplitShell,
                    selectedScheduleDay: $selectedScheduleDay,
                    spanDays: $spanDays,
                    iosSpanDays: $iosSpanDays,
                    canEditSession: canAdjustSchedule,
                    onOpenTaskCapture: { capture = model.beginTaskEditor() },
                    onOpenSessionSheet: { sessionSheet = $0 },
                    initialTrayPresented: initialWeekTrayPresented
                )
            case .review:
                reconciliation
            default:
                tasks
            }
        }
        .padding(.horizontal, usesSplitShell ? 20 : 0)
        .padding(.bottom, usesSplitShell ? 16 : 0)
    }

    // MARK: - Subviews & Routing

    @ViewBuilder
    private var reconciliation: some View {
        if usesSplitShell {
            ReconciliationInboxView(model: model)
        } else {
            ReconciliationInboxView(model: model)
                .contentMargins(.bottom, 86, for: .scrollContent)
        }
    }

    private var tasks: some View {
        RepositoryTodoWorkspace(
            model: model,
            showLocalActions: { openSettings() },
            openQuickPlan: { quickPlanPresented = true }
        ) { id in
            guard let taskID = DomainID(rawValue: id.rawValue) else { return }
            sessionSheet = .makeTime(taskID)
        }
    }

    private func openSettings() {
        if let showWorkspaceSettings {
            showWorkspaceSettings()
        } else {
            settingsPresented = true
        }
    }

    private func open(_ action: WorkspaceLaunchAction) {
        projectPath = []
        switch action {
        case let .project(id):
            if usesSplitShell {
                sidebarSelection = .project(id)
            } else {
                tab = .lists
                projectPath = [id]
            }
        case .today:
            tab = .today
            sidebarSelection = .section(.today)
        case let .schedule(day):
            selectedScheduleDay = day
            filteredScheduleDay = day
            tab = .week
            sidebarSelection = .section(.week)
        case .capture:
            tab = .today
            sidebarSelection = .section(.today)
            capture = model.beginTaskEditor()
        case .weekPlanning:
            selectedScheduleDay = nil
            filteredScheduleDay = nil
            tab = .week
            sidebarSelection = .section(.week)
            sessionSheet = .makeTime(nil)
        case .assistant:
            showAssistantShortcut = true
        }
    }

    private func canAdjustSchedule(_ session: SessionProjection, eligible: Set<DomainID>) -> Bool {
        model.canScheduleSessions && !model.isBusy && !model.requiresReload
            && eligible.contains(session.taskId) && session.pendingState == nil
            && session.localActionStatus == nil && model.snapshot?.entity(session.id)?.confirmedRevision != nil
    }
}

/// iOS floating bottom dock: `Today | Week | Lists` + trailing `+` quick-capture button.
private struct V2PaperDock: View {
    @Binding var activeTab: RepositoryWorkspaceView.SectionName
    let onQuickCapture: () -> Void
    @Namespace private var dockNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let items: [(section: RepositoryWorkspaceView.SectionName, title: String, icon: String)] = [
        (.today, "Today", "sun.max"),
        (.week, "Week", "calendar"),
        (.lists, "Lists", "list.bullet"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(items, id: \.section) { item in
                    let isSelected = activeTab.normalizedPrimary == item.section
                    Button {
                        PaperMotion.perform(PaperMotion.interactive, reduceMotion: reduceMotion) {
                            activeTab = item.section
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.system(size: 15, weight: .semibold))
                            Text(item.title)
                                .font(.editorialSans(11, weight: .medium))
                        }
                        .foregroundStyle(isSelected ? Color.inkPrimary : Color.inkMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(Color.surfaceAccentSelected)
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(Color.selectionAccent, lineWidth: 0.5)
                                    )
                                    .matchedGeometryEffect(id: "v2-dock-pill", in: dockNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("dock-\(item.title.lowercased())")
                }
            }
            .padding(6)
            .paperSurface(fill: Color.surfaceOverlay, stroke: PaperTheme.softLine, shadow: true)

            Button(action: onQuickCapture) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.canvas)
                    .frame(width: 50, height: 50)
                    .background(Color.inkPrimary, in: Circle())
                    .shadow(color: PaperTheme.shadow, radius: 5, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add task")
            .accessibilityIdentifier("add-task")
        }
    }
}
