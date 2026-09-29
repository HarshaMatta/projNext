import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct CalendarMetrics: Equatable, Sendable {
    let hourHeight: CGFloat
    let startHour: Int
    let endHour: Int

    init(hourHeight: CGFloat = 52, startHour: Int = 0, endHour: Int = 24) {
        precondition(hourHeight > 0)
        precondition(startHour < endHour)
        self.hourHeight = hourHeight
        self.startHour = startHour
        self.endHour = endHour
    }

    var visibleHours: Range<Int> {
        startHour..<endHour
    }

    var timelineHeight: CGFloat {
        height(from: Double(startHour), to: Double(endHour))
    }

    var columnHeight: CGFloat {
        hourHeight + timelineHeight
    }

    func yPosition(for hour: Double) -> CGFloat {
        let clampedHour = min(max(hour, Double(startHour)), Double(endHour))
        return CGFloat(clampedHour - Double(startHour)) * hourHeight
    }

    func height(from start: Double, to end: Double) -> CGFloat {
        max(yPosition(for: end) - yPosition(for: start), 0)
    }

    func yPosition(forMinute minute: Int) -> CGFloat {
        yPosition(for: Double(minute) / 60)
    }

    func snappedMinute(
        afterTranslating minute: Int,
        by translation: CGFloat,
        intervalMinutes: Int
    ) -> Int {
        precondition(intervalMinutes > 0)
        let translatedY = yPosition(forMinute: minute) + translation
        let clampedY = min(max(translatedY, 0), timelineHeight)
        let rawHour = Double(startHour) + Double(clampedY / hourHeight)
        let rawMinute = rawHour * 60
        let snapped = Int((rawMinute / Double(intervalMinutes)).rounded()) * intervalMinutes
        return min(max(snapped, startHour * 60), endHour * 60)
    }
}

enum CalendarEventAdjustment {
    static func moved(
        _ interval: TimeIntervalBlock,
        by translation: CGFloat,
        metrics: CalendarMetrics,
        snapIntervalMinutes: Int
    ) -> TimeIntervalBlock {
        let start = totalMinutes(hour: interval.startHour, minute: interval.startMinute)
        let duration = interval.durationInMinutes
        let proposedStart = metrics.snappedMinute(
            afterTranslating: start,
            by: translation,
            intervalMinutes: snapIntervalMinutes
        )
        let latestStart = metrics.endHour * 60 - duration
        let clampedStart = min(max(proposedStart, metrics.startHour * 60), latestStart)
        return makeInterval(start: clampedStart, end: clampedStart + duration)
    }

    static func resizedFromStart(
        _ interval: TimeIntervalBlock,
        by translation: CGFloat,
        metrics: CalendarMetrics,
        snapIntervalMinutes: Int
    ) -> TimeIntervalBlock {
        let start = totalMinutes(hour: interval.startHour, minute: interval.startMinute)
        let end = totalMinutes(hour: interval.endHour, minute: interval.endMinute)
        let proposedStart = metrics.snappedMinute(
            afterTranslating: start,
            by: translation,
            intervalMinutes: snapIntervalMinutes
        )
        let clampedStart = min(
            max(proposedStart, metrics.startHour * 60),
            end - snapIntervalMinutes
        )
        return makeInterval(start: clampedStart, end: end)
    }

    static func resizedFromEnd(
        _ interval: TimeIntervalBlock,
        by translation: CGFloat,
        metrics: CalendarMetrics,
        snapIntervalMinutes: Int
    ) -> TimeIntervalBlock {
        let start = totalMinutes(hour: interval.startHour, minute: interval.startMinute)
        let end = totalMinutes(hour: interval.endHour, minute: interval.endMinute)
        let proposedEnd = metrics.snappedMinute(
            afterTranslating: end,
            by: translation,
            intervalMinutes: snapIntervalMinutes
        )
        let clampedEnd = max(
            min(proposedEnd, metrics.endHour * 60),
            start + snapIntervalMinutes
        )
        return makeInterval(start: start, end: clampedEnd)
    }

    private static func totalMinutes(hour: Int, minute: Int) -> Int {
        hour * 60 + minute
    }

    private static func makeInterval(start: Int, end: Int) -> TimeIntervalBlock {
        TimeIntervalBlock(
            startHour: start / 60,
            startMinute: start % 60,
            endHour: end / 60,
            endMinute: end % 60
        )
    }
}

// MARK: - Desktop Schedule View
struct DesktopScheduleView: View {
    private enum CalendarScrollTarget: Hashable {
        case hour(Int)
    }

    @ObservedObject var workspaceStore: WorkspaceStore
    let walkthroughController: WalkthroughController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspaceLayoutMode) private var layoutMode

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dayTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d"
        return formatter
    }()

    private static let currentTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    // Layout constants from design spec (internal for test access)
    var stagingRibbonHeight: CGFloat = 88
    var calendarMetrics = CalendarMetrics()
    var snapIntervalMinutes: Int = 15
    var activePopoverBlockID: String? = nil
    private let timeGutterWidth: CGFloat = 48
    private let dateHeaderHeight: CGFloat = 36
    private var snapMinutes: Int { snapIntervalMinutes }

    @State private var selectedSpan: ScheduleSpan = .oneDay
    @State private var centerDate: Date = Calendar.current.startOfDay(for: .now)
    @State private var editingBlock: ScheduleBlock? = nil
    @State private var isCreatingEvent = false
    @State private var hasAppliedInitialScroll = false
    @State private var isNowIndicatorVisible = true
    @State private var isStagingExpanded: Bool
    @State private var hasUserSetStagingExpansion = false
    @State private var weekPlanProposal: WeekPlanProposal? = nil
    @State private var isAvailabilitySettingsPresented = false
    @State private var externalCalendarBlocks: [String: [ScheduleBlock]] = [:]
    @State private var isCalendarAccessAlertPresented = false
    @ObservedObject private var calendarService = SystemCalendarService.shared
    @EnvironmentObject private var handoffController: HandoffController

    private var effectiveOnboardingManager: OnboardingManager? {
        walkthroughController?.onboardingManager
    }

    init(workspaceStore: WorkspaceStore, walkthroughController: WalkthroughController? = nil) {
        self.workspaceStore = workspaceStore
        self.walkthroughController = walkthroughController
        _isStagingExpanded = State(
            initialValue: Self.defaultStagingExpansion(
                taskCount: workspaceStore.cachedStagingGroups.flatMap(\.tasks).count
            )
        )
    }

    static func defaultStagingExpansion(taskCount: Int) -> Bool {
        taskCount > 0
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private var visibleDays: [ScheduleDay] {
        let count = selectedSpan.columnCount
        return (0..<count).compactMap { offset in
            guard let d = Calendar.current.date(byAdding: .day, value: offset, to: centerDate) else { return nil }
            return ScheduleDay(title: Self.dayTitleFormatter.string(from: d), date: Self.isoDateFormatter.string(from: d))
        }
    }

    private var unstagingTasks: [TaskItem] {
        workspaceStore.cachedStagingGroups.flatMap(\.tasks)
    }

    private var stagingExpansionBinding: Binding<Bool> {
        Binding(
            get: { isStagingExpanded },
            set: { isExpanded in
                hasUserSetStagingExpansion = true
                isStagingExpanded = isExpanded
            }
        )
    }

    private var initialScrollHour: Int {
        let firstEventHour = workspaceStore.scheduledBlocksByDate[Self.isoDateFormatter.string(from: centerDate)]?
            .map { block in
                Double(block.interval.startHour) + Double(block.interval.startMinute) / 60
            }
            .min()
        let targetHour = min(8, Int(floor(firstEventHour ?? 8)))
        return min(max(targetHour, calendarMetrics.startHour), calendarMetrics.endHour - 1)
    }

    private var isTodayVisible: Bool {
        visibleDays.contains { $0.date == isoToday() }
    }

    private var currentTimeHour: Double {
        let now = Date()
        let calendar = Calendar.current
        return Double(calendar.component(.hour, from: now))
            + Double(calendar.component(.minute, from: now)) / 60
    }

    private var canvasBackground: Color {
        Color.surface
    }

    private var ribbonBackground: Color {
        Color.surfaceMuted
    }

    private var stagingTrayHeight: CGFloat {
        isStagingExpanded ? stagingRibbonHeight + 52 : 52
    }

    private func isoToday() -> String {
        Self.isoDateFormatter.string(from: today)
    }

    var body: some View {
        VStack(spacing: 0) {
            ContentHeader(title: "Schedule") {
                ControlGroup {
                    Button(action: { shiftDays(by: -1) }) {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel("Previous Day")
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Previous Day (⌘[)")

                    Button("Today") {
                        PaperMotion.perform(.spring(response: 0.35, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                            centerDate = today
                        }
                    }
                    .keyboardShortcut("t", modifiers: .command)
                    .help("Go to Today (⌘T)")

                    Button(action: { shiftDays(by: 1) }) {
                        Image(systemName: "chevron.right")
                    }
                    .accessibilityLabel("Next Day")
                    .keyboardShortcut("]", modifiers: .command)
                    .help("Next Day (⌘])")
                }

                Picker("Span", selection: $selectedSpan) {
                    ForEach(ScheduleSpan.allCases) { span in
                        Text(span.pickerLabel).tag(span)
                    }
                }
                .spotlightTarget(.scheduleTimelineSpan)
                .onChange(of: selectedSpan) { _, _ in
                    effectiveOnboardingManager?.notifySpanChanged()
                }
                .pickerStyle(.segmented)
                .frame(width: 160)

                Spacer()

                Button {
                    if calendarService.isAccessGranted {
                        Task { await refreshCalendarOverlay() }
                    } else {
                        requestCalendarOverlay()
                    }
                } label: {
                    Image(systemName: calendarService.isAccessGranted ? "calendar.badge.checkmark" : "calendar")
                }
                .accessibilityLabel(calendarService.isAccessGranted ? "Refresh Calendar Events" : "Show Calendar Events")
                .help(calendarService.isAccessGranted ? "Refresh Calendar Events" : "Show Calendar Events")

                Button(action: createNewEvent) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New Scheduled Task/Event")
                .keyboardShortcut("n", modifiers: .command)
                .help("New Scheduled Task/Event (⌘N)")
            }

            ZStack(alignment: .bottom) {
                // ── Timeline Grid ───────────────────────────────────────────
                GeometryReader { geo in
                    let minimumColumnWidth: CGFloat = layoutMode.usesTouchMetrics ? 132 : 112
                    let fittedColumnWidth = max(
                        0,
                        (geo.size.width - timeGutterWidth) / CGFloat(selectedSpan.columnCount)
                    )
                    let columnWidth = max(minimumColumnWidth, fittedColumnWidth)
                    let contentWidth = max(
                        geo.size.width,
                        timeGutterWidth + columnWidth * CGFloat(selectedSpan.columnCount)
                    )

                    ScrollView(.horizontal, showsIndicators: selectedSpan.columnCount > 3) {
                        VStack(spacing: 0) {
                            dateHeaderBar(columnWidth: columnWidth)
                                .frame(height: dateHeaderHeight)

                            ScrollViewReader { scrollProxy in
                                ZStack(alignment: .bottomTrailing) {
                                ScrollView(.vertical, showsIndicators: true) {
                                    ZStack(alignment: .topLeading) {
                                        HStack(alignment: .top, spacing: 0) {
                                            timeGutter

                                            ForEach(visibleDays) { day in
                                                dayTimeline(day: day, columnWidth: columnWidth)
                                            }
                                        }
                                    }
                                    .frame(width: contentWidth, alignment: .leading)
                                    .frame(height: calendarMetrics.timelineHeight, alignment: .top)
                                    .padding(.bottom, stagingTrayHeight)
                                }
                                .onAppear {
                                    scrollToInitialPosition(using: scrollProxy)
                                }
                                .onChange(of: centerDate) { _, _ in
                                    hasAppliedInitialScroll = false
                                    scrollToInitialPosition(using: scrollProxy)
                                }
                                .onScrollGeometryChange(for: Bool.self) { geometry in
                                    guard isTodayVisible else { return true }
                                    let nowY = calendarMetrics.yPosition(for: currentTimeHour)
                                    return nowY >= geometry.visibleRect.minY && nowY <= geometry.visibleRect.maxY
                                } action: { _, isVisible in
                                    isNowIndicatorVisible = isVisible
                                }

                                if hasAppliedInitialScroll && isTodayVisible && !isNowIndicatorVisible {
                                    Button {
                                        PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                                            scrollProxy.scrollTo(
                                                CalendarScrollTarget.hour(Calendar.current.component(.hour, from: Date())),
                                                anchor: .center
                                            )
                                        }
                                    } label: {
                                        Label("Jump to Now", systemImage: "clock.arrow.circlepath")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .padding(12)
                                    .padding(.bottom, stagingTrayHeight)
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                                }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(width: contentWidth)
                    }
                }
                .spotlightTarget(.scheduleDragAndStretch)
                .accessibilityIdentifier("schedule.timeline")

                // ── Bottom Unscheduled Tray ─────────────────────────────────
                stagingRibbon
                    .spotlightTarget(.scheduleUnscheduledRibbon)
            }
        }
        .background(canvasBackground)
        .accessibilityIdentifier("schedule.workspace")
        .popover(item: $editingBlock) { block in
            DesktopScheduleBlockEditorPopover(
                block: block,
                workspaceStore: workspaceStore
            )
            .frame(width: 320)
        }
        .sheet(isPresented: $isCreatingEvent) {
            DesktopNewScheduleEventSheet(
                defaultDate: centerDate,
                projectTitles: workspaceStore.projectTitles
            ) { title, projectTitle, date, timeWindow in
                workspaceStore.createScheduledTask(
                    description: title,
                    projectTitle: projectTitle,
                    scheduledDate: date,
                    timeWindow: timeWindow
                )
            }
        }
        .sheet(isPresented: $isAvailabilitySettingsPresented) {
            AvailabilitySettingsSheet(model: workspaceStore.availabilityModel) { model in
                workspaceStore.saveAvailabilitySettings(model)
            }
        }
        .alert("Calendar Access Needed", isPresented: $isCalendarAccessAlertPresented) {
            Button("Open System Settings") {
                openCalendarPrivacySettings()
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Next can keep scheduling your tasks without Calendar access. Enable access in System Settings to display Calendar events as busy time.")
        }
        .sheet(isPresented: Binding(
            get: { weekPlanProposal != nil },
            set: { isPresented in
                if !isPresented { weekPlanProposal = nil }
            }
        )) {
            if let proposal = weekPlanProposal {
                WeekPlanPreviewSheet(
                    proposal: proposal,
                    weekDates: planningWeekDates,
                    existingSchedule: scheduleIncludingCalendarBusyTime,
                    availability: workspaceStore.availabilityModel,
                    onApply: { requests in
                        do {
                            let result = try await workspaceStore.applySchedulingBatchAndWait(requests)
                            guard result == .success else {
                                if case let .schedulingConflict(message) = result {
                                    workspaceStore.emitBanner(message)
                                    return false
                                }
                                workspaceStore.emitBanner("Week plan changed outside Next — nothing was written")
                                return false
                            }
                            workspaceStore.emitBanner("Applied \(requests.count) planned placement(s)")
                            weekPlanProposal = nil
                            return true
                        } catch {
                            workspaceStore.emitBanner("Unable to apply week plan — nothing was written")
                            return false
                        }
                    },
                    onReplan: {
                        weekPlanProposal = nil
                        DispatchQueue.main.async { autoPlanWeek() }
                    }
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .macJumpToToday)) { _ in
            PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
                centerDate = today
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .macPreviousDay)) { _ in
            shiftDays(by: -1)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macNextDay)) { _ in
            shiftDays(by: 1)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macSetScheduleSpan)) { notification in
            guard let rawValue = notification.object as? String,
                  let span = ScheduleSpan(rawValue: rawValue) else { return }
            selectedSpan = span
        }
        .onReceive(NotificationCenter.default.publisher(for: .macRequestNewScheduleEvent)) { _ in
            createNewEvent()
        }
        .onChange(of: workspaceStore.isWeekPlanPreviewRequested) { _, requested in
            guard requested, workspaceStore.consumeWeekPlanPreviewRequest() else { return }
            selectedSpan = .week
            autoPlanWeek()
        }
        .onAppear {
            NotificationCenter.default.post(name: .nextHandoffScheduleViewed, object: Self.isoDateFormatter.string(from: centerDate))
            guard workspaceStore.consumeWeekPlanPreviewRequest() else { return }
            selectedSpan = .week
            autoPlanWeek()
        }
        .onChange(of: centerDate) { _, date in
            NotificationCenter.default.post(name: .nextHandoffScheduleViewed, object: Self.isoDateFormatter.string(from: date))
        }
        .task(id: visibleDays.map(\.date)) {
            await refreshCalendarOverlay()
        }
        .onChange(of: calendarService.changeToken) { _, _ in
            Task { await refreshCalendarOverlay() }
        }
        .onChange(of: unstagingTasks.count) { _, taskCount in
            guard !hasUserSetStagingExpansion else { return }
            isStagingExpanded = Self.defaultStagingExpansion(taskCount: taskCount)
        }
    }

    // MARK: - Public Interface (also used by tests)

    func dropTaskOnTimeline(taskID: String, toTime: String) {
        guard let task = workspaceStore.task(for: taskID) else { return }
        let today = {
            Self.isoDateFormatter.string(from: Calendar.current.startOfDay(for: .now))
        }()
        workspaceStore.scheduleTask(task, on: today, timeWindow: toTime)
        walkthroughController?.complete(.schedule)
    }

    private func createNewEvent() {
        isCreatingEvent = true
    }

    private func autoPlanWeek() {
        selectedSpan = .week
        let visibleDateStrings = planningWeekDates
        let stagingTasks = workspaceStore.stagingBacklogTasks
        let availability = workspaceStore.availabilityModel
        let proposals = SchedulingConstraintSolver.proposeWeekPlan(
            stagingTasks: stagingTasks,
            targetDates: visibleDateStrings,
            existingSchedule: scheduleIncludingCalendarBusyTime,
            availability: availability
        )

        guard !proposals.isEmpty else {
            workspaceStore.emitBanner("No unassigned staging tasks fit into current free slots")
            return
        }

        weekPlanProposal = WeekPlanProposal(requests: proposals)
    }

    private var planningWeekDates: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // Monday
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: centerDate) else {
            return visibleDays.map(\.date)
        }
        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: interval.start)
                .map(Self.isoDateFormatter.string(from:))
        }
    }

    private var scheduleIncludingCalendarBusyTime: [String: [ScheduleBlock]] {
        var result = workspaceStore.scheduledBlocksByDate
        for (date, blocks) in externalCalendarBlocks {
            result[date, default: []].append(contentsOf: blocks)
        }
        return result
    }

    private func requestCalendarOverlay() {
        Task {
            guard await calendarService.requestCalendarAccess() else {
                workspaceStore.emitBanner("Calendar access was not granted")
                isCalendarAccessAlertPresented = true
                return
            }
            await refreshCalendarOverlay()
        }
    }

    private func openCalendarPrivacySettings() {
        #if os(macOS)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
        #else
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }

    private func refreshCalendarOverlay() async {
        guard calendarService.isAccessGranted else {
            externalCalendarBlocks = [:]
            return
        }
        externalCalendarBlocks = await calendarService.fetchExternalCalendarBlocks(for: visibleDays.map(\.date))
    }

    private func shiftDays(by count: Int) {
        guard let newDate = Calendar.current.date(byAdding: .day, value: count, to: centerDate) else { return }
        PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.8), reduceMotion: reduceMotion) {
            centerDate = newDate
        }
    }

    private func scrollToInitialPosition(using proxy: ScrollViewProxy) {
        guard !hasAppliedInitialScroll else { return }
        hasAppliedInitialScroll = true
        // Keep the first useful hour below the clipped top edge of the scroll view.
        let targetHour = max(calendarMetrics.startHour, initialScrollHour - 1)
        let target = CalendarScrollTarget.hour(targetHour)
        DispatchQueue.main.async {
            proxy.scrollTo(target, anchor: .top)
        }
    }

    // MARK: - Staging Ribbon

    private var stagingRibbon: some View {
        DisclosureGroup(isExpanded: stagingExpansionBinding) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if unstagingTasks.isEmpty {
                        Text("No unscheduled tasks")
                            .font(.system(size: 11))
                            .foregroundColor(.inkMuted)
                            .padding(.horizontal, 16)
                    } else {
                        ForEach(unstagingTasks) { task in
                            DesktopStagingChip(task: task)
                                .draggable(task.id) {
                                    DesktopStagingChip(task: task)
                                }
                        }
                    }

                    // Visual drop hint at end
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(PaperTheme.softLine, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(width: 90, height: 56)
                        .overlay(
                            Image(systemName: "plus")
                                .font(.system(size: 12))
                                .foregroundColor(.inkFaint)
                        )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
            }
            .frame(height: stagingRibbonHeight)
        } label: {
            HStack(spacing: 8) {
                Text("Unscheduled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("\(unstagingTasks.count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.horizontal, 7)
                    .frame(minHeight: 20)
                    .background(Color.surfaceMuted, in: Capsule())

                Spacer(minLength: 0)
            }
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, 12)
        .paperSurface(fill: ribbonBackground, stroke: PaperTheme.line, shadow: true)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    // MARK: - Time Gutter

    private var timeGutter: some View {
        VStack(spacing: 0) {
            ForEach(calendarMetrics.visibleHours, id: \.self) { hour in
                ZStack(alignment: .topTrailing) {
                    Color.clear
                    Text(hourLabel(hour))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundColor(.inkMuted)
                        .padding(.trailing, 6)
                        .offset(y: -7)
                }
                .frame(
                    width: timeGutterWidth,
                    height: calendarMetrics.height(from: Double(hour), to: Double(hour + 1))
                )
                .id(CalendarScrollTarget.hour(hour))
            }
        }
    }

    // MARK: - Date Header

    private func dateHeaderBar(columnWidth: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 0) {
            Color.clear
                .frame(width: timeGutterWidth)

            ForEach(visibleDays) { day in
                DesktopScheduleDayHeader(
                    title: day.title,
                    isToday: day.date == isoToday()
                )
                .frame(width: columnWidth, height: dateHeaderHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PaperTheme.line)
                .frame(height: 0.5)
        }
    }

    // MARK: - Day Timeline

    private func timelineGrid(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(calendarMetrics.visibleHours, id: \.self) { hour in
                let hourY = calendarMetrics.yPosition(for: Double(hour))
                let halfHourY = calendarMetrics.yPosition(for: Double(hour) + 0.5)

                Rectangle()
                    .fill(PaperTheme.line)
                    .frame(width: width, height: 0.5)
                    .offset(y: hourY)

                Rectangle()
                    .fill(PaperTheme.softLine)
                    .frame(width: width, height: 0.5)
                    .offset(y: halfHourY)
            }
        }
        .frame(width: width, height: calendarMetrics.timelineHeight, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func dayTimeline(day: ScheduleDay, columnWidth: CGFloat) -> some View {
        let isToday = day.date == isoToday()
        let blocks = (workspaceStore.scheduledBlocksByDate[day.date] ?? [])
            + (externalCalendarBlocks[day.date] ?? [])

        return ZStack(alignment: .topLeading) {
            timelineGrid(width: columnWidth)

            // Schedule blocks
            let engine = TimelineLayoutEngine(
                visibleHours: Array(calendarMetrics.visibleHours),
                rowHeight: calendarMetrics.hourHeight
            )
            let layouts = engine.layoutParameters(for: blocks, totalCanvasHeight: calendarMetrics.timelineHeight)
            let sortedBlocks = engine.sortedBlocks(blocks)
            let availableWidth = max(columnWidth - 4, 0)

            ForEach(sortedBlocks) { block in
                if let layout = layouts[block.id] {
                    let width = layout.width(in: availableWidth)
                    let x = layout.xOffset(in: availableWidth)

                    DesktopInteractiveScheduleBlock(
                        block: block,
                        metrics: calendarMetrics,
                        snapIntervalMinutes: snapMinutes,
                        width: width,
                        xOffset: x + 2,
                        onDoubleClick: { editingBlock = block },
                        onComplete: { workspaceStore.toggleCompletion(for: block) },
                        onUnschedule: {
                            if let task = workspaceStore.task(for: block.id) {
                                workspaceStore.updateTaskScheduledDate(task, newScheduledDate: nil)
                            }
                        },
                        onDelete: { workspaceStore.deleteTask(taskID: block.id) },
                        onPersistInterval: { newInterval in
                            workspaceStore.updateTaskInterval(for: block, to: newInterval)
                        }
                    )
                    .allowsHitTesting(!block.isGhost)
                }
            }

            if isToday {
                currentTimeLine
                    .zIndex(2)
            }
        }
        .coordinateSpace(name: "DesktopTimelineCanvas")
        .frame(width: columnWidth, height: calendarMetrics.timelineHeight)
        .dropDestination(for: String.self) { taskIDs, location in
            guard let taskID = taskIDs.first else { return false }
            return dropStagingTask(taskID, on: day.date, at: location.y)
        }
    }

    private func dropStagingTask(_ taskID: String, on date: String, at yOffset: CGFloat) -> Bool {
        guard let task = workspaceStore.task(for: taskID) else { return false }

        let relativeHours = Double(yOffset / calendarMetrics.hourHeight)
        let totalMinutes = Int((Double(calendarMetrics.startHour) + relativeHours) * 60)
        let snapped = (totalMinutes / snapMinutes) * snapMinutes
        let hour = min(23, max(0, snapped / 60))
        let minute = min(59, max(0, snapped % 60))
        let timeWindow = TimelineLayoutEngine.timeWindow(
            hour: hour,
            minute: minute,
            durationMinutes: 60
        )

        workspaceStore.scheduleTask(task, on: date, timeWindow: timeWindow)
        walkthroughController?.complete(.schedule)
        return true
    }

    // MARK: - Current Time Line

    private var currentTimeLine: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GeometryReader { _ in
                let timeHour = decimalHour(for: context.date)
                let yPos = calendarMetrics.yPosition(for: timeHour)

                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.steelBlue)
                        .frame(height: 1)
                        .offset(y: yPos)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.steelBlue)
                            .frame(width: 7, height: 7)

                        Text(Self.currentTimeFormatter.string(from: context.date))
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.steelBlue)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.surfaceOverlay, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .offset(x: -3.5, y: yPos - 8)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Helpers

    private func hourLabel(_ hour: Int) -> String {
        if hour == 0 { return "" }
        let suffix = hour < 12 ? "AM" : "PM"
        let h = hour == 12 ? 12 : hour % 12
        return "\(h)\(suffix)"
    }

    private func decimalHour(for date: Date) -> Double {
        let calendar = Calendar.current
        return Double(calendar.component(.hour, from: date))
            + Double(calendar.component(.minute, from: date)) / 60
    }
}

typealias MacScheduleView = DesktopScheduleView

// MARK: - Day Header

struct DesktopScheduleDayHeader: View {
    let title: String
    let isToday: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(title: String, isToday: Bool) {
        self.title = title
        self.isToday = isToday
    }

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundColor(isToday ? .steelBlue : .inkSecondary)
            .multilineTextAlignment(.center)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
    }
}

typealias MacScheduleDayHeader = DesktopScheduleDayHeader

// MARK: - Staging Chip

struct DesktopStagingChip: View {
    let task: TaskItem
    @Environment(\.colorScheme) private var colorScheme

    init(task: TaskItem) {
        self.task = task
    }

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var chipBackground: Color {
        Color.surfaceElevated
    }

    private var chipBorder: Color {
        PaperTheme.line
    }

    private var chipTitleInk: Color {
        Color.inkPrimary
    }

    private var chipSecondaryInk: Color {
        Color.inkSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.displayDescription)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(chipTitleInk)
                .lineLimit(2)

            HStack(spacing: 4) {
                Circle()
                    .fill(Color.color(for: task.palette, isLight: isLightMode))
                    .frame(width: 6, height: 6)
                Text(task.projectTitle)
                    .font(.system(size: 10))
                    .foregroundColor(chipSecondaryInk)
            }
        }
        .frame(minWidth: 90, maxWidth: 140, alignment: .leading)
        .frame(height: 56)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .paperSurface(fill: chipBackground, stroke: chipBorder, shadow: true)
    }
}

typealias MacStagingChip = DesktopStagingChip

// MARK: - Interactive Schedule Block

private struct DesktopInteractiveScheduleBlock: View {
    private enum AdjustmentMode {
        case move
        case resizeStart
        case resizeEnd
    }

    let block: ScheduleBlock
    let metrics: CalendarMetrics
    let snapIntervalMinutes: Int
    let width: CGFloat
    let xOffset: CGFloat
    let onDoubleClick: () -> Void
    let onComplete: () -> Void
    let onUnschedule: () -> Void
    let onDelete: () -> Void
    let onPersistInterval: (TimeIntervalBlock) -> Void

    @State private var previewInterval: TimeIntervalBlock?

    private var liveInterval: TimeIntervalBlock {
        previewInterval ?? block.interval
    }

    private var liveBlock: ScheduleBlock {
        ScheduleBlock(
            id: block.id,
            title: block.title,
            interval: liveInterval,
            palette: block.palette,
            isCompleted: block.isCompleted,
            isGhost: false
        )
    }

    var body: some View {
        let liveStartHour = decimalHour(hour: liveInterval.startHour, minute: liveInterval.startMinute)
        let liveEndHour = decimalHour(hour: liveInterval.endHour, minute: liveInterval.endMinute)
        let liveY = metrics.yPosition(for: liveStartHour)
        let liveHeight = renderedHeight(from: liveStartHour, to: liveEndHour)

        DesktopScheduleBlockView(
            block: liveBlock,
            onDoubleClick: onDoubleClick,
            onComplete: onComplete,
            onUnschedule: onUnschedule,
            onDelete: onDelete,
            isAdjusting: previewInterval != nil,
            onMoveChanged: { updatePreview(for: .move, translation: $0) },
            onMoveEnded: { finishAdjustment(.move, translation: $0) },
            onResizeStartChanged: { updatePreview(for: .resizeStart, translation: $0) },
            onResizeStartEnded: { finishAdjustment(.resizeStart, translation: $0) },
            onResizeEndChanged: { updatePreview(for: .resizeEnd, translation: $0) },
            onResizeEndEnded: { finishAdjustment(.resizeEnd, translation: $0) }
        )
        .frame(width: width, height: liveHeight, alignment: .topLeading)
        .background(alignment: .topLeading) {
            if previewInterval != nil {
                let originalStartHour = decimalHour(
                    hour: block.interval.startHour,
                    minute: block.interval.startMinute
                )
                let originalEndHour = decimalHour(
                    hour: block.interval.endHour,
                    minute: block.interval.endMinute
                )
                let originalY = metrics.yPosition(for: originalStartHour)
                let originalHeight = renderedHeight(from: originalStartHour, to: originalEndHour)

                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        PaperTheme.emphasisLine,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
                    .frame(width: width, height: originalHeight)
                    .offset(y: originalY - liveY)
                    .allowsHitTesting(false)
            }
        }
        .offset(x: xOffset, y: liveY)
        .zIndex(previewInterval == nil ? 1 : 3)
    }

    private func updatePreview(for mode: AdjustmentMode, translation: CGFloat) {
        previewInterval = adjustedInterval(for: mode, translation: translation)
    }

    private func finishAdjustment(_ mode: AdjustmentMode, translation: CGFloat) {
        let finalInterval = adjustedInterval(for: mode, translation: translation)
        previewInterval = nil
        guard finalInterval != block.interval else { return }
        onPersistInterval(finalInterval)
    }

    private func adjustedInterval(for mode: AdjustmentMode, translation: CGFloat) -> TimeIntervalBlock {
        switch mode {
        case .move:
            CalendarEventAdjustment.moved(
                block.interval,
                by: translation,
                metrics: metrics,
                snapIntervalMinutes: snapIntervalMinutes
            )
        case .resizeStart:
            CalendarEventAdjustment.resizedFromStart(
                block.interval,
                by: translation,
                metrics: metrics,
                snapIntervalMinutes: snapIntervalMinutes
            )
        case .resizeEnd:
            CalendarEventAdjustment.resizedFromEnd(
                block.interval,
                by: translation,
                metrics: metrics,
                snapIntervalMinutes: snapIntervalMinutes
            )
        }
    }

    private func decimalHour(hour: Int, minute: Int) -> Double {
        Double(hour) + Double(minute) / 60
    }

    private func renderedHeight(from start: Double, to end: Double) -> CGFloat {
        max(
            metrics.height(from: start, to: end),
            metrics.height(
                from: Double(metrics.startHour),
                to: Double(metrics.startHour) + 0.5
            )
        )
    }
}

// MARK: - Desktop Schedule Block View

struct DesktopScheduleBlockView: View {
    let block: ScheduleBlock
    let onDoubleClick: () -> Void
    let onComplete: () -> Void
    let onUnschedule: () -> Void
    let onDelete: () -> Void
    var isAdjusting = false
    var onMoveChanged: (CGFloat) -> Void = { _ in }
    var onMoveEnded: (CGFloat) -> Void = { _ in }
    var onResizeStartChanged: (CGFloat) -> Void = { _ in }
    var onResizeStartEnded: (CGFloat) -> Void = { _ in }
    var onResizeEndChanged: (CGFloat) -> Void = { _ in }
    var onResizeEndEnded: (CGFloat) -> Void = { _ in }

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    init(
        block: ScheduleBlock,
        onDoubleClick: @escaping () -> Void,
        onComplete: @escaping () -> Void,
        onUnschedule: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        isAdjusting: Bool = false,
        onMoveChanged: @escaping (CGFloat) -> Void = { _ in },
        onMoveEnded: @escaping (CGFloat) -> Void = { _ in },
        onResizeStartChanged: @escaping (CGFloat) -> Void = { _ in },
        onResizeStartEnded: @escaping (CGFloat) -> Void = { _ in },
        onResizeEndChanged: @escaping (CGFloat) -> Void = { _ in },
        onResizeEndEnded: @escaping (CGFloat) -> Void = { _ in }
    ) {
        self.block = block
        self.onDoubleClick = onDoubleClick
        self.onComplete = onComplete
        self.onUnschedule = onUnschedule
        self.onDelete = onDelete
        self.isAdjusting = isAdjusting
        self.onMoveChanged = onMoveChanged
        self.onMoveEnded = onMoveEnded
        self.onResizeStartChanged = onResizeStartChanged
        self.onResizeStartEnded = onResizeStartEnded
        self.onResizeEndChanged = onResizeEndChanged
        self.onResizeEndEnded = onResizeEndEnded
    }

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var cardFillColor: Color {
        block.isCompleted ? Color.surfaceMuted : Color.surfaceElevated
    }

    private var cardTintColor: Color {
        PaperTheme.color(for: block.palette, isLight: isLightMode)
    }

    private var cardBorderColor: Color {
        PaperTheme.line
    }

    private var titleInk: Color {
        Color.inkPrimary
    }

    private var secondaryInk: Color {
        Color.inkSecondary
    }

    var displayTitle: String {
        let trimmedTitle = block.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedTitle.isEmpty ? "Untitled event" : trimmedTitle
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Card background
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFillColor)
                .brightness(colorScheme == .dark ? 0.03 : 0.005)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(cardTintColor)
                .frame(width: 3)
                .padding(.leading, 2)
                .padding(.vertical, 4)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isHovered ? PaperTheme.emphasisLine : cardBorderColor, lineWidth: isHovered ? 1 : 0.5)

            ViewThatFits(in: .vertical) {
                blockLabels(showsTimeRange: true, titleLineLimit: 2)
                blockLabels(showsTimeRange: false, titleLineLimit: 2)
                blockLabels(showsTimeRange: false, titleLineLimit: 1)
            }
            .padding(.vertical, 5)
            .padding(.leading, 9)
            .padding(.trailing, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if isAdjusting {
                Text(timeRangeLabel)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.inkPrimary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Color.surfaceOverlay, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(4)
                    .allowsHitTesting(false)
            } else if isHovered {
                Button(action: onDoubleClick) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .padding(3)
                        .background(Color.surfaceOverlay)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(4)
            }

            if isHovered || isAdjusting {
                VStack(spacing: 0) {
                    resizeHandle
                        .highPriorityGesture(resizeStartGesture)

                    Spacer(minLength: 0)

                    resizeHandle
                        .highPriorityGesture(resizeEndGesture)
                }
                .padding(.horizontal, 8)
                .allowsHitTesting(true)
            }
        }
        .compositingGroup()
        .shadow(color: PaperTheme.shadow, radius: isHovered ? 3 : 2, x: 0, y: 1)
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { onDoubleClick() }
        .gesture(moveGesture)
        .contextMenu {
            Button("Edit") { onDoubleClick() }
            Button(block.isCompleted ? "Mark Incomplete" : "Mark Complete") { onComplete() }
            Button("Unschedule") { onUnschedule() }
            Divider()
            Button("Delete", role: .destructive) { onDelete() }
        }
    }

    private func blockLabels(showsTimeRange: Bool, titleLineLimit: Int) -> some View {
        HStack(alignment: .top, spacing: 5) {
            completionButton

            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(titleInk)
                    .strikethrough(block.isCompleted, color: Color.inkMuted)
                    .lineLimit(titleLineLimit)
                    .minimumScaleFactor(0.85)

                if showsTimeRange {
                    Text(timeRangeLabel)
                        .font(.caption2)
                        .foregroundColor(secondaryInk)
                }
            }
            .opacity(block.isCompleted ? 0.48 : 1)
        }
    }

    private var completionButton: some View {
        Button(action: onComplete) {
            ZStack {
                Circle()
                    .fill(block.isCompleted ? cardTintColor : Color.clear)
                    .frame(width: 14, height: 14)

                Circle()
                    .stroke(cardTintColor, lineWidth: 1)
                    .frame(width: 14, height: 14)

                if block.isCompleted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.surface)
                }
            }
            .frame(width: 16, height: 16)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(block.isCompleted ? "Mark incomplete" : "Mark complete")
    }

    private var resizeHandle: some View {
        Capsule(style: .continuous)
            .fill(PaperTheme.emphasisLine)
            .frame(width: 30, height: 4)
            .frame(maxWidth: .infinity)
            .frame(height: 10)
            .contentShape(Rectangle())
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("DesktopTimelineCanvas"))
            .onChanged { onMoveChanged($0.translation.height) }
            .onEnded { onMoveEnded($0.translation.height) }
    }

    private var resizeStartGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("DesktopTimelineCanvas"))
            .onChanged { onResizeStartChanged($0.translation.height) }
            .onEnded { onResizeStartEnded($0.translation.height) }
    }

    private var resizeEndGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("DesktopTimelineCanvas"))
            .onChanged { onResizeEndChanged($0.translation.height) }
            .onEnded { onResizeEndEnded($0.translation.height) }
    }

    private var timeRangeLabel: String {
        let sh = block.interval.startHour
        let sm = block.interval.startMinute
        let dur = block.interval.durationInMinutes
        let eh = (sh * 60 + sm + dur) / 60
        let em = (sh * 60 + sm + dur) % 60
        return "\(formatTime(sh, sm))–\(formatTime(eh, em))"
    }

    private func formatTime(_ hour: Int, _ minute: Int) -> String {
        let suffix = hour < 12 ? "am" : "pm"
        let h = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return minute == 0 ? "\(h)\(suffix)" : "\(h):\(String(format: "%02d", minute))\(suffix)"
    }
}

typealias MacScheduleBlockView = DesktopScheduleBlockView

// MARK: - Schedule Block Editor Popover

struct DesktopScheduleBlockEditorPopover: View {
    let block: ScheduleBlock
    @ObservedObject var workspaceStore: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var startHour: Int = 9
    @State private var startMinute: Int = 0
    @State private var durationMinutes: Int = 60

    init(block: ScheduleBlock, workspaceStore: WorkspaceStore) {
        self.block = block
        self.workspaceStore = workspaceStore
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Block")
                .font(.headline)

            TextField("Task title", text: $title)
                .textFieldStyle(.roundedBorder)

            HStack {
                Text("Start")
                Stepper("\(formatTime(startHour, startMinute))", value: $startHour, in: 0...23)
                Stepper(":\(String(format: "%02d", startMinute))", value: $startMinute, in: 0...45, step: 15)
            }

            HStack {
                Text("Duration")
                Stepper("\(durationMinutes) min", value: $durationMinutes, in: 15...480, step: 15)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
                Spacer()
                Button("Save") {
                    let endTotalMins = startHour * 60 + startMinute + durationMinutes
                    let newInterval = TimeIntervalBlock(
                        startHour: startHour,
                        startMinute: startMinute,
                        endHour: min(23, endTotalMins / 60),
                        endMinute: endTotalMins % 60
                    )
                    workspaceStore.updateTaskInterval(for: block, to: newInterval)
                    if !title.isEmpty && title != block.title {
                        if let task = workspaceStore.task(for: block.id) {
                            workspaceStore.updateTaskDescription(task, newDescription: title)
                        }
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .onAppear {
            title = block.title
            startHour = block.interval.startHour
            startMinute = block.interval.startMinute
            durationMinutes = block.interval.durationInMinutes
        }
    }

    private func formatTime(_ hour: Int, _ minute: Int) -> String {
        let suffix = hour < 12 ? "AM" : "PM"
        let h = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return "\(h):\(String(format: "%02d", minute)) \(suffix)"
    }
}

typealias MacScheduleBlockEditorPopover = DesktopScheduleBlockEditorPopover

// MARK: - Helpers

private extension TaskItem {
    @MainActor
    var palette: ProjectPalette {
        ProjectAccentCatalog.shared.palette(for: projectTitle)
    }
}

struct DesktopNewScheduleEventSheet: View {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    let projectTitles: [String]
    let onCreate: (_ title: String, _ projectTitle: String?, _ date: String, _ timeWindow: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var selectedProject = "General"
    @State private var date: Date
    @State private var startTime: Date
    @State private var endTime: Date

    init(
        defaultDate: Date,
        projectTitles: [String],
        onCreate: @escaping (_ title: String, _ projectTitle: String?, _ date: String, _ timeWindow: String) -> Void
    ) {
        self.projectTitles = Array(Set(["General"] + projectTitles)).sorted { lhs, rhs in
            lhs == "General" || (rhs != "General" && lhs < rhs)
        }
        self.onCreate = onCreate

        let calendar = Calendar.current
        let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: defaultDate) ?? defaultDate
        _date = State(initialValue: defaultDate)
        _startTime = State(initialValue: start)
        _endTime = State(initialValue: calendar.date(byAdding: .hour, value: 1, to: start) ?? start)
    }

    private var normalizedTitle: String {
        title.normalizedWhitespace()
    }

    private var isValid: Bool {
        !normalizedTitle.isEmpty && endTime > startTime
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Event")
                .font(.literarySerif(24, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            Form {
                TextField("Event title", text: $title)

                Picker("Project", selection: $selectedProject) {
                    ForEach(projectTitles, id: \.self) { projectTitle in
                        Text(projectTitle).tag(projectTitle)
                    }
                }

                DatePicker("Date", selection: $date, displayedComponents: .date)
                DatePicker("Starts", selection: $startTime, displayedComponents: .hourAndMinute)
                DatePicker("Ends", selection: $endTime, displayedComponents: .hourAndMinute)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()

                Button("Cancel", role: .cancel) {
                    dismiss()
                }

                Button("Create") {
                    let dateValue = Self.dateFormatter.string(from: date)
                    let timeWindow = "\(Self.timeFormatter.string(from: startTime))-\(Self.timeFormatter.string(from: endTime))"
                    onCreate(
                        normalizedTitle,
                        selectedProject == "General" ? nil : selectedProject,
                        dateValue,
                        timeWindow
                    )
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(24)
        .frame(width: 440, height: 430)
        .background(Color.canvas)
    }
}

typealias MacNewScheduleEventSheet = DesktopNewScheduleEventSheet
