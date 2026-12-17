import NextDomain
import SwiftUI

/// Focused single-day execution screen: clean Focus task rail + 1-day shared MultiDayTimelineCanvas.
/// Leaves out triage banners, header calendar toggles, and Make time chrome.
struct TodayWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let usesSplitShell: Bool
    let canEditSession: (SessionProjection, Set<DomainID>) -> Bool
    let onOpenTaskCapture: () -> Void
    let onOpenSessionSheet: (WorkspaceSessionSheet) -> Void

    @Environment(\.timeZone) private var planningZone
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var calendarService = SystemCalendarService.shared

    @State private var quickTitle = ""
    @State private var noSlotMessage: String?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let projections = model.snapshot?.taskAndScheduleProjections()
            let eligibleTaskIDs = Set(model.sessionTaskChoices.map(\.id))
            let tasksByID = Dictionary(uniqueKeysWithValues: (projections?.tasks ?? []).map { ($0.id, $0) })
            let projectsByID = Dictionary(uniqueKeysWithValues: (model.snapshot?.projectProjections ?? []).map { ($0.id, $0) })
            let todayDay = (try? PlanningDay(containing: now, timeZone: planningZone))
            let days = todayDay.map { [$0] } ?? []
            let spanInterval = todayDay?.interval
            let externalChecked = (model.planningPreferences?.externalCalendar ?? false) && calendarService.isAccessGranted
            let externalEvents = (model.planningPreferences?.externalCalendar ?? false)
                ? (spanInterval.flatMap { calendarService.visibleEvents(in: $0) } ?? [])
                : []
            let sessionRevisions: [DomainID: Int64] = Dictionary(
                uniqueKeysWithValues: (projections?.schedule.sessions ?? []).compactMap { session in
                    model.snapshot?.entity(session.id)?.confirmedRevision.map { (session.id, $0) }
                }
            )
            let focusItems = todayFocusItems(
                tasks: projections?.tasks ?? [],
                sessions: projections?.schedule.sessions ?? [],
                projectsByID: projectsByID,
                today: todayDay,
                now: now
            )

            VStack(alignment: .leading, spacing: 12) {
                headerBar(now: now)

                if let noSlotMessage {
                    Text(noSlotMessage)
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.warning)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .paperSurface(fill: Color.warningSurface, stroke: Color.warning.opacity(0.35))
                }

                    focusSection(
                        items: focusItems,
                        today: todayDay,
                        days: days,
                        externalEvents: externalEvents,
                        calendarChecked: externalChecked
                    )

                    MultiDayTimelineCanvas(
                        days: days,
                        tasksByID: tasksByID,
                        projectsByID: projectsByID,
                        sessions: projections?.schedule.sessions ?? [],
                        sessionRevisions: sessionRevisions,
                        overlappingSessionIDs: projections?.schedule.overlappingSessionIDs ?? [],
                        externalEvents: externalEvents,
                        previewBlocks: model.previewBlocks,
                        dimmedProjectFilter: nil,
                        workingHoursStartMinute: model.planningPreferences?.hours.start ?? 9 * 60,
                        canEditSession: { canEditSession($0, eligibleTaskIDs) },
                        metrics: ScheduleLayoutMetrics(),
                        onTapEmptySlot: { _, _ in
                            guard model.canScheduleSessions, !model.sessionTaskChoices.isEmpty else { return }
                            onOpenSessionSheet(.chooseTask)
                        },
                        onDropTask: { rawID, day, start in
                            guard model.canScheduleSessions,
                                  let taskID = DomainID(rawValue: rawID),
                                  eligibleTaskIDs.contains(taskID) else { return false }
                            Task {
                                switch await model.dropTaskOutcome(rawTaskID: rawID, on: day, start: start, zone: planningZone) {
                                case .scheduled, .failed:
                                    break
                                case let .needsConfirmation(draft):
                                    onOpenSessionSheet(.edit(draft))
                                }
                            }
                            return true
                        },
                        onMoveSession: { session, rev, newStart, newEnd in
                            guard let rev,
                                  let task = tasksByID[session.taskId] else { return }
                            let needsReview: Bool = {
                                if case .legacyLocalUnresolved = session.timing { return true }
                                if let snapshot = model.snapshot,
                                   let cutoff = UnscheduledPlanningSupport.deadlineCutoff(for: task, in: snapshot, zone: planningZone) {
                                    return newEnd > cutoff
                                }
                                return false
                            }()
                            if needsReview {
                                var draft = WorkspaceSessionDraft(record: session, revision: rev, displayZone: planningZone)
                                draft.start = newStart
                                draft.end = newEnd
                                onOpenSessionSheet(.edit(draft))
                            } else {
                                Task {
                                    _ = await model.saveWorkSession(
                                        id: session.id,
                                        taskId: session.taskId,
                                        start: newStart,
                                        end: newEnd,
                                        timeZoneId: planningZone.identifier,
                                        reviewedRevision: rev
                                    )
                                }
                            }
                        },
                        onResizeSession: { session, rev, newEnd in
                            guard let rev,
                                  let task = tasksByID[session.taskId],
                                  case let .resolved(start, _, _) = session.timing else { return }
                            let needsReview: Bool = {
                                if let snapshot = model.snapshot,
                                   let cutoff = UnscheduledPlanningSupport.deadlineCutoff(for: task, in: snapshot, zone: planningZone) {
                                    return newEnd > cutoff
                                }
                                return false
                            }()
                            if needsReview {
                                var draft = WorkspaceSessionDraft(record: session, revision: rev, displayZone: planningZone)
                                draft.end = newEnd
                                onOpenSessionSheet(.edit(draft))
                            } else {
                                Task {
                                    _ = await model.saveWorkSession(
                                        id: session.id,
                                        taskId: session.taskId,
                                        start: start.date,
                                        end: newEnd,
                                        timeZoneId: planningZone.identifier,
                                        reviewedRevision: rev
                                    )
                                }
                            }
                        },
                    onToggleTaskCompletion: { task in
                        Task { _ = await model.toggle(task.id) }
                    },
                    onEditSessionDetails: { session in
                        onOpenSessionSheet(.edit(WorkspaceSessionDraft(
                            record: session,
                            revision: model.snapshot?.entity(session.id)?.confirmedRevision,
                            displayZone: planningZone
                        )))
                    },
                    onReplanSession: { session in
                        guard let snapshot = model.snapshot,
                              let move = SessionMove(session, in: snapshot) else { return }
                        onOpenSessionSheet(.move(move))
                    },
                    onDeleteSession: { session in
                        guard let rev = model.snapshot?.entity(session.id)?.confirmedRevision else { return }
                        Task { _ = await model.deleteWorkSession(id: session.id, reviewedRevision: rev) }
                    },
                    onAcceptPreviews: {
                        Task { _ = await model.acceptPreviewBlocks() }
                    },
                    onDiscardPreviews: {
                        model.discardPreviewBlocks()
                    }
                )
                .environment(\.timeZone, planningZone)
            }
        }
    }

    private func headerBar(now: Date) -> some View {
        HStack(spacing: 10) {
            Text(now.formatted(Date.FormatStyle(timeZone: planningZone).weekday(.wide).month(.abbreviated).day()))
                .font(.editorialSans(13, weight: .medium))
                .foregroundStyle(Color.inkSecondary)

            Spacer(minLength: 0)

            if usesSplitShell {
                Button(action: onOpenTaskCapture) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .frame(width: 30, height: 30)
                        .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.emphasisLine)
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy || model.requiresReload)
                .accessibilityIdentifier("add-task")
            }
        }
    }

    private func focusSection(
        items: [UnscheduledTaskItem],
        today: PlanningDay?,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Focus")
                    .font(.editorialSans(12, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)

                Text("\(items.count)")
                    .font(.organicMono(11, weight: .medium))
                    .foregroundStyle(Color.inkMuted)

                Spacer(minLength: 0)
            }

            if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items) { item in
                            focusChip(item: item, days: days, externalEvents: externalEvents, calendarChecked: calendarChecked)
                        }
                    }
                    .padding(.trailing, 24)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: items.count > 2 ? 0.90 : 1.0),
                            .init(color: items.count > 2 ? .black.opacity(0.15) : .black, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }

            HStack(spacing: 8) {
                TextField("Add a task for today...", text: $quickTitle)
                    .textFieldStyle(.plain)
                    .font(.editorialSans(13))
                    .submitLabel(.done)
                    .onSubmit { submitQuickAdd(today: today) }
                    .accessibilityIdentifier("today-quick-add-field")

                if !quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add") { submitQuickAdd(today: today) }
                        .buttonStyle(.plain)
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .paperSurface(fill: Color.surfaceAccentSelected, stroke: Color.selectionAccent)
                        .accessibilityIdentifier("today-quick-add-submit")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.line)
        }
    }

    private func focusChip(
        item: UnscheduledTaskItem,
        days: [PlanningDay],
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool
    ) -> some View {
        let palette = ProjectPalette(rawValue: item.project?.content.palette ?? "") ?? .slate
        let accent = PaperTheme.color(for: palette, isLight: colorScheme != .dark)

        return HStack(spacing: 8) {
            Button {
                Task { _ = await model.toggle(item.task.id) }
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(item.task.content.title)")

            VStack(alignment: .leading, spacing: 1) {
                Text(item.task.content.title)
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(1)
                if !item.metadataText.isEmpty {
                    Text(item.metadataText)
                        .font(.organicMono(10))
                        .foregroundStyle(item.isOverdue ? Color.warning : Color.inkMuted)
                }
            }

            if item.isScheduled {
                Label("Scheduled", systemImage: "checkmark")
                    .font(.editorialSans(11, weight: .semibold))
                    .foregroundStyle(Color.selectionAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.surfaceAccentSelected, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityIdentifier("focus-scheduled-\(item.task.id.rawValue)")
            } else {
                Button("Place") {
                    noSlotMessage = nil
                    Task {
                        switch await model.placeUnscheduledTaskOutcome(
                            item.task,
                            days: days,
                            zone: planningZone,
                            externalEvents: externalEvents,
                            calendarChecked: calendarChecked
                        ) {
                        case .placed:
                            break
                        case let .needsConfirmation(draft):
                            onOpenSessionSheet(.edit(draft))
                        case .unavailable:
                            noSlotMessage = "No open slot left today for \"\(item.task.content.title)\"."
                        }
                    }
                }
                .buttonStyle(.plain)
                .font(.editorialSans(11, weight: .semibold))
                .foregroundStyle(Color.inkSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .disabled(model.isBusy || !model.canScheduleSessions)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
        .draggable(item.task.id.rawValue)
    }

    private func submitQuickAdd(today: PlanningDay?) {
        let title = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        quickTitle = ""
        let due = today.map { DueValue.date($0.date) }
        Task { _ = await model.quickAddTask(title: title, projectID: nil, due: due) }
    }

    private func todayFocusItems(
        tasks: [TaskProjection],
        sessions: [SessionProjection],
        projectsByID: [DomainID: ProjectProjection],
        today: PlanningDay?,
        now: Date
    ) -> [UnscheduledTaskItem] {
        guard let snapshot = model.snapshot else { return [] }
        let allUnscheduled = UnscheduledPlanningSupport.unscheduledItems(in: snapshot, now: now, zone: planningZone)
        let bookedTodayIDs: Set<DomainID> = {
            guard let today else { return [] }
            return Set(sessions.filter { today.overlaps($0.timing) }.map(\.taskId))
        }()

        var filtered = allUnscheduled.filter { item in
            if item.isOverdue { return true }
            if let today, today.contains(item.task.content.due) { return true }
            if bookedTodayIDs.contains(item.task.id) { return true }
            return false
        }

        // Also surface fully scheduled Today tasks so users see their `Scheduled` state in Focus
        let includedIDs = Set(filtered.map(\.id))
        let bookings = PlanningBookings(sessions: sessions, now: now)
        for task in tasks where task.content.status == .open && !includedIDs.contains(task.id) && bookedTodayIDs.contains(task.id) {
            let est = task.content.estimateSeconds.map { max(1, Int((Double($0) / 60.0).rounded())) }
            let bookedMins = max(0, Int((bookings.bookedSeconds(for: task.id, before: .distantFuture) / 60.0).rounded()))
            filtered.append(UnscheduledTaskItem(
                task: task,
                project: task.content.projectId.flatMap { projectsByID[$0] },
                remainingMinutes: 0,
                estimatedMinutes: est,
                bookedMinutes: bookedMins,
                isOverdue: false,
                dueSortKey: nil,
                metadataText: bookedMins > 0 ? "\(UnscheduledPlanningSupport.formatShortDuration(bookedMins)) booked" : ""
            ))
        }
        return Array(filtered.prefix(8))
    }
}
