import NextDomain
import SwiftUI

enum QuickPlanIntent {
    case fillFreeTimeToday
    case scheduleWeekDeadlines
    case reschedulePastUnfinished
    case focusOnOneTask(TaskProjection)
}

enum QuickPlanSolver {
    static func generatePreviews(
        intent: QuickPlanIntent,
        in snapshot: RepositorySnapshot,
        zone: TimeZone,
        preferences: WorkspacePlanningPreferences?,
        externalEvents: [ExternalCalendarEvent],
        calendarChecked: Bool = false,
        now: Date
    ) -> [MakeTimePreviewBlock] {
        guard let today = try? PlanningDay(containing: now, timeZone: zone) else { return [] }

        switch intent {
        case .fillFreeTimeToday:
            let items = UnscheduledPlanningSupport.unscheduledItems(in: snapshot, now: now, zone: zone)
            let tasks = items.map(\.task)
            return UnscheduledPlanningSupport.autoPlanPreviews(
                in: snapshot,
                tasks: tasks,
                days: [today],
                zone: zone,
                preferences: preferences,
                externalEvents: externalEvents,
                calendarChecked: calendarChecked,
                now: now
            )

        case .scheduleWeekDeadlines:
            let days = makeDays(count: 7, starting: today.interval.start, zone: zone)
            let cutoff = days.last?.interval.end ?? .distantFuture
            let items = UnscheduledPlanningSupport.unscheduledItems(in: snapshot, now: now, zone: zone, cutoff: cutoff)
            let deadlineTasks = items.filter { $0.task.content.due != nil }.map(\.task)
            return UnscheduledPlanningSupport.autoPlanPreviews(
                in: snapshot,
                tasks: deadlineTasks,
                days: days,
                zone: zone,
                preferences: preferences,
                externalEvents: externalEvents,
                calendarChecked: calendarChecked,
                now: now
            )

        case .reschedulePastUnfinished:
            let projections = snapshot.taskAndScheduleProjections()
            let tasksByID = Dictionary(uniqueKeysWithValues: projections.tasks.map { ($0.id, $0) })
            let days = makeDays(count: 3, starting: today.interval.start, zone: zone)
            let windows = UnscheduledPlanningSupport.planningWindows(for: days, zone: zone, preferences: preferences, now: now)
            guard !windows.isEmpty else { return [] }
            let externalBusy = externalEvents.map { DateInterval(start: $0.start, end: $0.end) }
            let bookings = PlanningBookings(sessions: projections.schedule.sessions, now: now)

            let pastSessions = projections.schedule.sessions.filter { session in
                guard let owner = tasksByID[session.taskId],
                      UnscheduledPlanningSupport.canSchedule(owner, in: snapshot, bookings: bookings),
                      case let .resolved(_, end, _) = session.timing else { return false }
                return end.date < now
            }.prefix(5)

            var reservedWindows = externalBusy
            var result: [MakeTimePreviewBlock] = []
            for session in pastSessions {
                guard let move = SessionMove(session, in: snapshot),
                      let owner = tasksByID[session.taskId],
                      let plan = try? MakeTimePlan(
                        snapshot: snapshot,
                        tasks: [owner],
                        windows: windows,
                        zone: zone,
                        now: now,
                        blockLimit: nil,
                        splitWork: false,
                        focused: false,
                        move: move,
                        externalBusy: reservedWindows,
                        checkedCalendar: calendarChecked,
                        protectedBreak: preferences?.protectedBreak
                      ),
                      let choice = plan.choices.first else { continue }
                reservedWindows.append(DateInterval(start: choice.start, end: choice.end))
                let cutoff = UnscheduledPlanningSupport.deadlineCutoff(for: owner, in: snapshot, zone: zone)
                result.append(MakeTimePreviewBlock(
                    taskID: owner.id,
                    title: owner.content.title,
                    projectID: owner.content.projectId,
                    start: choice.start,
                    end: choice.end,
                    review: choice.review,
                    endsAfterDeadline: cutoff.map { choice.end > $0 } ?? false
                ))
            }
            return result

        case let .focusOnOneTask(task):
            let days = makeDays(count: 3, starting: today.interval.start, zone: zone)
            if let choice = UnscheduledPlanningSupport.singlePlacementChoice(
                for: task,
                in: snapshot,
                days: days,
                zone: zone,
                preferences: preferences,
                externalEvents: externalEvents,
                calendarChecked: calendarChecked,
                now: now
            ) {
                return [MakeTimePreviewBlock(
                    taskID: task.id,
                    title: task.content.title,
                    projectID: task.content.projectId,
                    start: choice.start,
                    end: choice.end,
                    review: choice.review,
                    endsAfterDeadline: choice.requiresDeadlineConfirmation
                )]
            }
            return []
        }
    }

    private static func makeDays(count: Int, starting anchor: Date, zone: TimeZone) -> [PlanningDay] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return (0..<max(1, count)).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: anchor) else { return nil }
            return try? PlanningDay(containing: date, timeZone: zone)
        }
    }
}

/// Structured Command Palette (⌘K) Quick-Plan sheet.
/// Resolves each deterministic intent directly into Layer 4 ghost previews — never freeform chat.
struct QuickPlanSheet: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let onApplyPreviews: ([MakeTimePreviewBlock], RepositoryWorkspaceView.SectionName) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var planningZone
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var calendarService = SystemCalendarService.shared

    @State private var pickingFocusTask = false
    @State private var statusMessage: String?
    @State private var sheetContentHeight: CGFloat = 0

    var body: some View {
        let now = Date()
        let unscheduled = model.snapshot.map {
            UnscheduledPlanningSupport.unscheduledItems(in: $0, now: now, zone: planningZone)
        } ?? []

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.inkSecondary)
                    Text("Quick Plan")
                        .font(.literarySerif(22, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                }

                Spacer()

                #if os(macOS)
                Text("⌘K")
                    .font(.organicMono(11, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                #endif

                Button("Close") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .keyboardShortcut(.cancelAction)
            }

            Text("Choose an action to preview blocks on your schedule before saving.")
                .font(.editorialSans(13))
                .foregroundStyle(Color.inkSecondary)

            if let statusMessage {
                Text(statusMessage)
                    .font(.editorialSans(12, weight: .medium))
                    .foregroundStyle(Color.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .paperSurface(fill: Color.warningSurface, stroke: Color.warning.opacity(0.35))
            }

            if pickingFocusTask {
                focusTaskPicker(items: unscheduled, now: now)
            } else {
                VStack(spacing: 8) {
                    intentRow(
                        title: "Fill my free time today",
                        subtitle: "Book unscheduled priority tasks around today's calendar",
                        icon: "sun.max"
                    ) {
                        runIntent(.fillFreeTimeToday, target: .today, now: now)
                    }

                    intentRow(
                        title: "Schedule unbooked deadlines this week",
                        subtitle: "Distribute tasks due in the next 7 days",
                        icon: "calendar.badge.clock"
                    ) {
                        runIntent(.scheduleWeekDeadlines, target: .week, now: now)
                    }

                    intentRow(
                        title: "Reschedule past unfinished sessions",
                        subtitle: "Find clean upcoming openings for missed blocks",
                        icon: "arrow.uturn.forward.circle"
                    ) {
                        runIntent(.reschedulePastUnfinished, target: .week, now: now)
                    }

                    intentRow(
                        title: "Focus on one task",
                        subtitle: "Pick a task for a dedicated deep-work session",
                        icon: "target"
                    ) {
                        statusMessage = nil
                        pickingFocusTask = true
                    }
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 440)
        #else
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            if abs(newHeight - sheetContentHeight) > 2 {
                sheetContentHeight = newHeight
            }
        }
        #endif
        .background(Color.canvas)
        .presentationBackground(Color.canvas)
        #if os(iOS)
        .presentationDetents(sheetContentHeight > 120 ? [.height(ceil(sheetContentHeight) + 12)] : [.medium])
        .presentationDragIndicator(.visible)
        .modifier(QuickPlanFittedModifier())
        #endif
    }

    private func intentRow(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .frame(width: 32, height: 32)
                    .background(Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.editorialSans(14, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                    Text(subtitle)
                        .font(.editorialSans(12))
                        .foregroundStyle(Color.inkSecondary)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.inkSubtle)
            }
            .padding(12)
            .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy || !model.canScheduleSessions)
    }

    private func focusTaskPicker(items: [UnscheduledTaskItem], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                pickingFocusTask = false
                statusMessage = nil
            } label: {
                Label("Back to intents", systemImage: "chevron.left")
                    .font(.editorialSans(12, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
            }
            .buttonStyle(.plain)

            if items.isEmpty {
                Text("No open unscheduled tasks available.")
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(16)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(items) { item in
                            let palette = ProjectPalette(rawValue: item.project?.content.palette ?? "") ?? .slate
                            let accent = PaperTheme.color(for: palette, isLight: colorScheme != .dark)
                            Button {
                                runIntent(.focusOnOneTask(item.task), target: .today, now: now)
                            } label: {
                                HStack(spacing: 10) {
                                    Circle().fill(accent).frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.task.content.title)
                                            .font(.editorialSans(13, weight: .medium))
                                            .foregroundStyle(Color.inkPrimary)
                                            .lineLimit(1)
                                        if !item.metadataText.isEmpty {
                                            Text(item.metadataText)
                                                .font(.organicMono(11))
                                                .foregroundStyle(item.isOverdue ? Color.warning : Color.inkMuted)
                                        }
                                    }
                                    Spacer()
                                    Text("Preview")
                                        .font(.editorialSans(11, weight: .semibold))
                                        .foregroundStyle(Color.inkSecondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
    }

    private func runIntent(_ intent: QuickPlanIntent, target: RepositoryWorkspaceView.SectionName, now: Date) {
        statusMessage = nil
        guard let snapshot = model.snapshot else { return }
        let spanEnd = Calendar(identifier: .gregorian).date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86400)
        let spanInterval = DateInterval(start: now, end: spanEnd)
        let externalChecked = (model.planningPreferences?.externalCalendar ?? false) && calendarService.isAccessGranted
        let externalEvents = (model.planningPreferences?.externalCalendar ?? false)
            ? (calendarService.visibleEvents(in: spanInterval) ?? [])
            : []

        let previews = QuickPlanSolver.generatePreviews(
            intent: intent,
            in: snapshot,
            zone: planningZone,
            preferences: model.planningPreferences,
            externalEvents: externalEvents,
            calendarChecked: externalChecked,
            now: now
        )
        if previews.isEmpty {
            statusMessage = "No open conflict-free slots found for that action."
        } else {
            onApplyPreviews(previews, target)
            dismiss()
        }
    }
}

#if os(iOS)
private struct QuickPlanFittedModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.presentationSizing(.fitted)
        } else {
            content
        }
    }
}
#endif
