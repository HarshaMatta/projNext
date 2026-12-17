import NextDomain
import SwiftUI

/// Paper-native All Days agenda showing unresolved imported sessions, overdue/upcoming deadlines,
/// and all scheduled sessions across any date. Reachable from Week's overflow menu and Settings diagnostics.
struct AllDaysAgendaView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    var isPresentedInSheet: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var planningZone

    @State private var sessionSheet: WorkspaceSessionSheet?
    @State private var capture: TaskEditorDraft?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let projections = model.snapshot?.taskAndScheduleProjections()
            let tasks = projections?.tasks ?? []
            let titles = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.content.title) })
            let openTasks = tasks.filter { $0.content.status == .open }
            let openIDs = Set(openTasks.map(\.id))
            let eligible = Set(model.sessionTaskChoices.map(\.id))
            let schedule = projections?.schedule
            let agenda = schedule?.agenda(on: nil, openTaskIDs: openIDs, timeZone: planningZone)
            let overlaps = schedule?.overlappingSessionIDs ?? []
            let unresolvedSessions = (agenda?.sessions ?? []).filter {
                if case .legacyLocalUnresolved = $0.timing { return true }
                return false
            }
            let resolvedSessions = (agenda?.sessions ?? []).filter {
                if case .legacyLocalUnresolved = $0.timing { return false }
                return true
            }
            let overdueDeadlines = (agenda?.deadlines ?? []).filter { item in
                guard openIDs.contains(item.taskId),
                      let cutoff = try? SchedulingConstraintSolverV2.deadline(item.due, in: planningZone) else {
                    return false
                }
                return cutoff <= now
            }
            let overdueIDs = Set(overdueDeadlines.map(\.taskId))
            let upcomingDeadlines = (agenda?.deadlines ?? []).filter { !overdueIDs.contains($0.taskId) }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard(eligible: eligible)

                    if !unresolvedSessions.isEmpty {
                        sectionCard(
                            title: "Unresolved imported sessions",
                            subtitle: "Review and confirm exact times before syncing or scheduling."
                        ) {
                            ForEach(unresolvedSessions) { session in
                                sessionRow(
                                    session,
                                    titles: titles,
                                    openIDs: openIDs,
                                    eligible: eligible,
                                    overlaps: overlaps,
                                    now: now,
                                    isUnresolved: true
                                )
                            }
                        }
                    }

                    if !overdueDeadlines.isEmpty {
                        sectionCard(title: "Overdue deadlines") {
                            ForEach(overdueDeadlines) { item in
                                deadlineRow(item, titles: titles, eligible: eligible, isOverdue: true)
                            }
                        }
                    }

                    if !upcomingDeadlines.isEmpty {
                        sectionCard(title: "Deadlines") {
                            ForEach(upcomingDeadlines) { item in
                                deadlineRow(item, titles: titles, eligible: eligible, isOverdue: false)
                            }
                        }
                    }

                    sectionCard(title: "All work sessions") {
                        if resolvedSessions.isEmpty && unresolvedSessions.isEmpty {
                            Text("No work sessions scheduled yet.")
                                .font(.editorialSans(13))
                                .foregroundStyle(Color.inkSecondary)
                        } else if resolvedSessions.isEmpty {
                            Text("No confirmed sessions yet.")
                                .font(.editorialSans(13))
                                .foregroundStyle(Color.inkSecondary)
                        } else {
                            ForEach(resolvedSessions) { session in
                                sessionRow(
                                    session,
                                    titles: titles,
                                    openIDs: openIDs,
                                    eligible: eligible,
                                    overlaps: overlaps,
                                    now: now,
                                    isUnresolved: false
                                )
                            }
                        }
                    }
                }
                .padding(16)
            }
            .accessibilityIdentifier("all-days-scroll")
            .background(Color.canvas)
            .navigationTitle("All days")
            .toolbar {
                if isPresentedInSheet {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("all-days-done")
                    }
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
                    MakeTimeSheet(model: model, focus: taskID, weekly: true)
                case .move(let move):
                    MakeTimeSheet(model: model, focus: move.session.taskId, move: move, weekly: true)
                case .chooseTask:
                    NavigationStack {
                        List(model.sessionTaskChoices) { task in
                            Button(task.content.title) {
                                sessionSheet = .edit(WorkspaceSessionDraft(
                                    taskId: task.id,
                                    timeZone: planningZone,
                                    start: Date()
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
        }
    }

    private func headerCard(eligible: Set<DomainID>) -> some View {
        HStack(spacing: 10) {
            Button {
                sessionSheet = .chooseTask
            } label: {
                Label("Add work session", systemImage: "plus.circle")
                    .font(.editorialSans(13, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy || model.requiresReload || !model.canScheduleSessions || eligible.isEmpty)
            .accessibilityIdentifier("session-add")

            Button {
                sessionSheet = .makeTime(nil)
            } label: {
                Label("Make time", systemImage: "calendar.badge.plus")
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .paperSurface(fill: Color.surfaceElevated, stroke: PaperTheme.emphasisLine)
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy || model.requiresReload)
            .accessibilityIdentifier("make-time")

            Spacer(minLength: 0)
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.literarySerif(18, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            if let subtitle {
                Text(subtitle)
                    .font(.editorialSans(12))
                    .foregroundStyle(Color.inkSecondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                content()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCardStyle()
    }

    private func deadlineRow(
        _ item: DeadlineProjection,
        titles: [DomainID: String],
        eligible: Set<DomainID>,
        isOverdue: Bool
    ) -> some View {
        let labelText = "\(titles[item.taskId] ?? "Task") · \(RepositoryWorkspaceModel.deadlineText(item.due))"
        return HStack(alignment: .center, spacing: 8) {
            Text(labelText)
                .font(.editorialSans(13, weight: .medium))
                .foregroundStyle(isOverdue ? Color.warning : Color.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("deadline-\(item.taskId.rawValue)")

            if eligible.contains(item.taskId) {
                Button("Make time") {
                    sessionSheet = .makeTime(item.taskId)
                }
                .buttonStyle(.plain)
                .font(.editorialSans(12, weight: .medium))
                .foregroundStyle(Color.inkPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                .disabled(model.isBusy || model.requiresReload)
                .accessibilityIdentifier((isOverdue ? "make-time-overdue-" : "make-time-deadline-") + item.taskId.rawValue)
            }

            Button("Edit") {
                capture = model.beginTaskEditor(TaskPresentationID(rawValue: item.taskId.rawValue))
            }
            .buttonStyle(.plain)
            .font(.editorialSans(12, weight: .medium))
            .foregroundStyle(Color.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
            .disabled(model.isBusy || model.requiresReload)
            .accessibilityIdentifier((isOverdue ? "edit-overdue-" : "edit-deadline-") + item.taskId.rawValue)
        }
        .padding(10)
        .paperSurface(fill: isOverdue ? Color.warningSurface : Color.surface, stroke: PaperTheme.line)
    }

    private func sessionRow(
        _ session: SessionProjection,
        titles: [DomainID: String],
        openIDs: Set<DomainID>,
        eligible: Set<DomainID>,
        overlaps: Set<DomainID>,
        now: Date,
        isUnresolved: Bool
    ) -> some View {
        let summary = "\(titles[session.taskId] ?? "Task") · \(RepositoryWorkspaceModel.sessionText(session.timing, displayZone: planningZone))"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(summary)
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(isUnresolved ? Color.warning : Color.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("session-\(session.id.rawValue)")

                Button {
                    sessionSheet = .edit(WorkspaceSessionDraft(
                        record: session,
                        revision: model.snapshot?.entity(session.id)?.confirmedRevision,
                        displayZone: planningZone
                    ))
                } label: {
                    Text(isUnresolved ? "Confirm" : "Edit")
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .paperSurface(
                            fill: isUnresolved ? Color.surfaceAccentSelected : Color.surfaceMuted,
                            stroke: isUnresolved ? Color.selectionAccent : PaperTheme.line
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(summary)
                .accessibilityIdentifier("session-open-\(session.id.rawValue)")
            }

            if overlaps.contains(session.id) {
                Label("Overlaps another work session. Edit to choose a different time.", systemImage: "exclamationmark.triangle")
                    .font(.editorialSans(11))
                    .foregroundStyle(Color.warning)
                    .accessibilityIdentifier("session-overlap-\(session.id.rawValue)")
            }

            if openIDs.contains(session.taskId),
               case let .resolved(_, end, _) = session.timing,
               end.date <= now {
                Text("Ended earlier · reschedule if unfinished")
                    .font(.editorialSans(11))
                    .foregroundStyle(Color.warning)
            }

            if let snapshot = model.snapshot,
               model.canScheduleSessions,
               openIDs.contains(session.taskId),
               let move = SessionMove(session, in: snapshot),
               model.recordBlockReason(session.id) == nil,
               eligible.contains(session.taskId) {
                Button("Find another time") {
                    sessionSheet = .move(move)
                }
                .buttonStyle(.plain)
                .font(.editorialSans(12, weight: .medium))
                .foregroundStyle(Color.selectionAccent)
                .accessibilityIdentifier("move-\(session.id.rawValue)")
            }
        }
        .padding(10)
        .paperSurface(fill: isUnresolved ? Color.warningSurface : Color.surface, stroke: PaperTheme.line)
    }
}
