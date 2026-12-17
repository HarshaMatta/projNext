import NextDomain
import SwiftUI

/// Pure multi-day Week workspace paired with the upgraded pop-up Unscheduled staging tray.
/// Contains zero embedded left-hand task list and zero top deadline chip strip.
struct WeekWorkspaceView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    let usesSplitShell: Bool
    @Binding var selectedScheduleDay: DateOnly?
    @Binding var spanDays: Int
    @Binding var iosSpanDays: Int
    let canEditSession: (SessionProjection, Set<DomainID>) -> Bool
    let onOpenTaskCapture: () -> Void
    let onOpenSessionSheet: (WorkspaceSessionSheet) -> Void

    @Environment(\.timeZone) private var planningZone
    @ObservedObject private var calendarService = SystemCalendarService.shared

    @State private var trayPresented: Bool
    @State private var trayMessage: String?
    @State private var scrollResetID = UUID()
    @State private var allDaysPresented = false
    #if os(macOS)
    @FocusState private var scheduleFocused: Bool
    #endif

    init(
        model: RepositoryWorkspaceModel,
        usesSplitShell: Bool,
        selectedScheduleDay: Binding<DateOnly?>,
        spanDays: Binding<Int>,
        iosSpanDays: Binding<Int>,
        canEditSession: @escaping (SessionProjection, Set<DomainID>) -> Bool,
        onOpenTaskCapture: @escaping () -> Void,
        onOpenSessionSheet: @escaping (WorkspaceSessionSheet) -> Void,
        initialTrayPresented: Bool = false
    ) {
        self.model = model
        self.usesSplitShell = usesSplitShell
        _selectedScheduleDay = selectedScheduleDay
        _spanDays = spanDays
        _iosSpanDays = iosSpanDays
        self.canEditSession = canEditSession
        self.onOpenTaskCapture = onOpenTaskCapture
        self.onOpenSessionSheet = onOpenSessionSheet
        _trayPresented = State(initialValue: initialTrayPresented)
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let projections = model.snapshot?.taskAndScheduleProjections()
            let eligibleTaskIDs = Set(model.sessionTaskChoices.map(\.id))
            let tasksByID = Dictionary(uniqueKeysWithValues: (projections?.tasks ?? []).map { ($0.id, $0) })
            let projectsByID = Dictionary(uniqueKeysWithValues: (model.snapshot?.projectProjections ?? []).map { ($0.id, $0) })
            let dayCount = usesSplitShell ? spanDays : iosSpanDays
            let anchor = selectedScheduleDay.flatMap { try? PlanningDay($0, timeZone: planningZone).interval.start } ?? now
            let days = makeDays(count: dayCount, starting: anchor)
            let stripDays = makeDays(count: 7, starting: stripAnchor(for: now))
            let spanInterval = days.first.flatMap { first in
                days.last.map { DateInterval(start: first.interval.start, end: $0.interval.end) }
            }
            let externalChecked = (model.planningPreferences?.externalCalendar ?? false) && calendarService.isAccessGranted
            let externalEvents = (model.planningPreferences?.externalCalendar ?? false)
                ? (spanInterval.flatMap { calendarService.visibleEvents(in: $0) } ?? [])
                : []
            let sessionRevisions: [DomainID: Int64] = Dictionary(
                uniqueKeysWithValues: (projections?.schedule.sessions ?? []).compactMap { session in
                    model.snapshot?.entity(session.id)?.confirmedRevision.map { (session.id, $0) }
                }
            )
            let cutoff = days.last?.interval.end ?? .distantFuture
            let unscheduledItems = model.snapshot.map {
                UnscheduledPlanningSupport.unscheduledItems(in: $0, now: now, zone: planningZone, cutoff: cutoff)
            } ?? []

            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: 10) {
                    toolbar(days: days, unscheduledCount: unscheduledItems.count, now: now)

                    if !usesSplitShell {
                        sevenDayStrip(stripDays: stripDays, activeDays: Set(days.map(\.date)), now: now)
                    }

                    if let trayMessage {
                        Text(trayMessage)
                            .font(.editorialSans(12, weight: .medium))
                            .foregroundStyle(Color.warning)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .paperSurface(fill: Color.warningSurface, stroke: Color.warning.opacity(0.35))
                    }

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
                        scrollResetID: scrollResetID,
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

                // Floating right overlay on macOS/iPadOS so dragging onto the live Week grid behind it works seamlessly
                if usesSplitShell && trayPresented {
                    UnscheduledTrayView(
                        items: unscheduledItems,
                        showProjectNames: true,
                        isBusy: model.isBusy || !model.canScheduleSessions,
                        onPlace: { item in
                            place(item: item, days: days, externalEvents: externalEvents, calendarChecked: externalChecked)
                        },
                        onAutoPlan: {
                            autoPlan(items: unscheduledItems, days: days, externalEvents: externalEvents, calendarChecked: externalChecked, now: now)
                        },
                        onClose: { trayPresented = false }
                    )
                    .frame(width: 380)
                    .frame(maxHeight: 520)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(PaperTheme.emphasisLine, lineWidth: 0.75)
                    )
                    .shadow(color: PaperTheme.shadow, radius: 14, x: 0, y: 6)
                    .padding(.top, 46)
                    .padding(.trailing, 4)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("week-unscheduled-panel")
                }
            }
            #if os(macOS)
            .focusable()
            .focused($scheduleFocused)
            .onAppear { scheduleFocused = true }
            .onReceive(NotificationCenter.default.publisher(for: .macPreviousDay)) { _ in
                stepSchedule(-1, currentCount: dayCount, now: now)
            }
            .onReceive(NotificationCenter.default.publisher(for: .macNextDay)) { _ in
                stepSchedule(1, currentCount: dayCount, now: now)
            }
            #endif
            #if os(iOS)
            .sheet(isPresented: Binding(
                get: { !usesSplitShell && trayPresented },
                set: { trayPresented = $0 }
            )) {
                UnscheduledTrayView(
                    items: unscheduledItems,
                    showProjectNames: true,
                    isBusy: model.isBusy || !model.canScheduleSessions,
                    onPlace: { item in
                        place(item: item, days: days, externalEvents: externalEvents, calendarChecked: externalChecked)
                    },
                    onAutoPlan: {
                        autoPlan(items: unscheduledItems, days: days, externalEvents: externalEvents, calendarChecked: externalChecked, now: now)
                    },
                    onClose: { trayPresented = false }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            #endif
            .sheet(isPresented: $allDaysPresented) {
                NavigationStack {
                    AllDaysAgendaView(model: model, isPresentedInSheet: true)
                }
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 580)
                #endif
            }
        }
    }

    // MARK: - Toolbar & 7-Day Date Strip

    private func toolbar(days: [PlanningDay], unscheduledCount: Int, now: Date) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { stepSchedule(-1, currentCount: days.count, now: now) } label: {
                    Image(systemName: "chevron.left").frame(width: 28, height: 28)
                }
                .keyboardShortcut(.leftArrow, modifiers: .option)
                .accessibilityLabel("Previous")
                .accessibilityIdentifier("week-prev")
                Button("Today") {
                    selectedScheduleDay = nil
                    scrollResetID = UUID()
                }
                .font(.editorialSans(12, weight: .medium))
                .padding(.horizontal, 6)
                .accessibilityIdentifier("reset-widget-schedule-date")
                Button { stepSchedule(1, currentCount: days.count, now: now) } label: {
                    Image(systemName: "chevron.right").frame(width: 28, height: 28)
                }
                .keyboardShortcut(.rightArrow, modifiers: .option)
                .accessibilityLabel("Next")
                .accessibilityIdentifier("week-next")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.inkSecondary)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)

            if usesSplitShell, let first = days.first, let last = days.last {
                Text(rangeTitle(first: first, last: last))
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.leading, 4)
            }

            let spanChoices = usesSplitShell ? [3, 5, 7] : [1, 2, 3]
            HStack(spacing: 2) {
                ForEach(spanChoices, id: \.self) { count in
                    let current = usesSplitShell ? spanDays : iosSpanDays
                    Button("\(count)") {
                        if usesSplitShell { spanDays = count } else { iosSpanDays = count }
                    }
                    .buttonStyle(.plain)
                    .font(.organicMono(11, weight: current == count ? .bold : .medium))
                    .foregroundStyle(current == count ? Color.inkPrimary : Color.inkMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(current == count ? Color.surfaceElevated : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityIdentifier("week-span-\(count)")
                }
            }
            .padding(2)
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)

            Spacer(minLength: 0)

            Button {
                trayMessage = nil
                trayPresented.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 13, weight: .medium))
                    if usesSplitShell {
                        Text("Unscheduled")
                            .font(.editorialSans(12, weight: .semibold))
                    }
                    if unscheduledCount > 0 {
                        Text("\(unscheduledCount)")
                            .font(.organicMono(11, weight: .bold))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.surfaceAccentSelected, in: Capsule(style: .continuous))
                    }
                }
                .foregroundStyle(Color.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .paperSurface(
                    fill: trayPresented ? Color.surfaceAccentSelected : Color.surfaceElevated,
                    stroke: trayPresented ? Color.selectionAccent : PaperTheme.emphasisLine
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("week-unscheduled-button")

            let unresolvedCount = (model.snapshot?.scheduleProjection.sessions ?? []).filter {
                if case .legacyLocalUnresolved = $0.timing { return true }
                return false
            }.count
            Menu {
                Button(unresolvedCount > 0 ? "All days & sessions (\(unresolvedCount) unresolved)" : "All days & sessions") {
                    allDaysPresented = true
                }
                .accessibilityIdentifier("week-open-all-days")
                Button("Add work session…") {
                    onOpenSessionSheet(.chooseTask)
                }
                .disabled(model.isBusy || model.requiresReload || !model.canScheduleSessions || model.sessionTaskChoices.isEmpty)
                .accessibilityIdentifier("week-add-session")
                Button("Make time…") {
                    onOpenSessionSheet(.makeTime(nil))
                }
                .disabled(model.isBusy || model.requiresReload)
                .accessibilityIdentifier("week-open-make-time")
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.inkSecondary)
                        .frame(width: 30, height: 30)
                        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                    if unresolvedCount > 0 {
                        Circle()
                            .fill(Color.warning)
                            .frame(width: 7, height: 7)
                            .offset(x: 2, y: -2)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Schedule options")
            .accessibilityIdentifier("week-options-menu")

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

    private func sevenDayStrip(stripDays: [PlanningDay], activeDays: Set<DateOnly>, now: Date) -> some View {
        let todayDate = try? PlanningDay(containing: now, timeZone: planningZone).date
        return HStack(spacing: 4) {
            ForEach(stripDays, id: \.date) { day in
                let isSelected = activeDays.contains(day.date)
                let isToday = day.date == todayDate
                Button {
                    selectedScheduleDay = day.date
                } label: {
                    VStack(spacing: 2) {
                        Text(day.interval.start.formatted(Date.FormatStyle(timeZone: planningZone).weekday(.abbreviated)))
                            .font(.editorialSans(10, weight: .medium))
                            .foregroundStyle(isToday ? Color.warning : Color.inkMuted)
                        Text(day.interval.start.formatted(Date.FormatStyle(timeZone: planningZone).day()))
                            .font(.organicMono(12, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isToday ? Color.warning : Color.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        isSelected ? Color.surfaceAccentSelected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isSelected ? Color.selectionAccent : Color.clear, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("week-strip-day-\(day.date.rawValue)")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .paperSurface(fill: Color.surface, stroke: PaperTheme.line)
    }

    // MARK: - Actions

    private func place(item: UnscheduledTaskItem, days: [PlanningDay], externalEvents: [ExternalCalendarEvent], calendarChecked: Bool) {
        trayMessage = nil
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
                if !usesSplitShell { trayPresented = false }
                onOpenSessionSheet(.edit(draft))
            case .unavailable:
                trayMessage = "No open gap on these days for \"\(item.task.content.title)\"."
            }
        }
    }

    private func autoPlan(items: [UnscheduledTaskItem], days: [PlanningDay], externalEvents: [ExternalCalendarEvent], calendarChecked: Bool, now: Date) {
        trayMessage = nil
        if !usesSplitShell {
            trayPresented = false
        }
        guard let snapshot = model.snapshot else { return }
        let previews = UnscheduledPlanningSupport.autoPlanPreviews(
            in: snapshot,
            tasks: items.map(\.task),
            days: days,
            zone: planningZone,
            preferences: model.planningPreferences,
            externalEvents: externalEvents,
            calendarChecked: calendarChecked,
            now: now
        )
        if previews.isEmpty {
            trayMessage = "No conflict-free time slots available across the visible days."
        } else {
            model.setPreviewBlocks(previews)
            trayPresented = false
        }
    }

    // MARK: - Date Math

    private func stripAnchor(for now: Date) -> Date {
        if let selectedScheduleDay,
           let day = try? PlanningDay(selectedScheduleDay, timeZone: planningZone) {
            return day.interval.start
        }
        return now
    }

    private func makeDays(count: Int, starting anchor: Date) -> [PlanningDay] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = planningZone
        return (0..<max(count, 1)).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: anchor) else { return nil }
            return try? PlanningDay(containing: date, timeZone: planningZone)
        }
    }

    private func stepSchedule(_ direction: Int, currentCount: Int, now: Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = planningZone
        let current = selectedScheduleDay.flatMap { try? PlanningDay($0, timeZone: planningZone).interval.start } ?? now
        let step = max(1, currentCount == 1 ? 1 : (currentCount == 7 ? 7 : 3)) * direction
        if let nextDate = cal.date(byAdding: .day, value: step, to: current),
           let day = try? PlanningDay(containing: nextDate, timeZone: planningZone) {
            selectedScheduleDay = day.date
        }
    }

    private func rangeTitle(first: PlanningDay, last: PlanningDay) -> String {
        let style = Date.FormatStyle(timeZone: planningZone).month(.abbreviated).day()
        return "\(first.interval.start.formatted(style)) – \(last.interval.start.formatted(style))"
    }
}
