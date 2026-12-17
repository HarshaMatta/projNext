import SwiftUI
import NextDomain

enum WorkspaceSessionSheet: Identifiable {
    case makeTime(DomainID?), chooseTask
    case edit(WorkspaceSessionDraft)
    case move(SessionMove)

    var id: String {
        switch self {
        case .makeTime(let taskID): "make-time-" + (taskID?.rawValue ?? "")
        case .move(let move): "move-" + move.session.id.rawValue
        case .chooseTask: "choose-task"
        case let .edit(draft): draft.id.uuidString
        }
    }
}

struct WorkspaceSessionDraft {
    let id = UUID()
    let sessionId: DomainID?
    let taskId: DomainID
    let revision: Int64?
    var start: Date
    var end: Date
    var zone: String
    var review: MakeTimeReview?
    private(set) var needsImportedTimeReview = false

    init(choice: MakeTimePlan.Choice) {
        taskId = choice.taskID
        sessionId = choice.review.move?.session.id
        revision = choice.review.move?.revision
        zone = choice.review.day.calendar.timeZone.identifier
        start = choice.start
        end = choice.end
        review = choice.review
    }

    init(taskId: DomainID, timeZone: TimeZone = .current, start: Date = Date()) {
        self.taskId = taskId; sessionId = nil; revision = nil
        self.start = start; end = start.addingTimeInterval(3600); zone = timeZone.identifier
    }

    init(record: SessionProjection, revision: Int64?, displayZone: TimeZone = .current) {
        sessionId = record.id; taskId = record.taskId; self.revision = revision
        switch record.timing {
        case let .resolved(start, end, zone):
            self.start = start.date; self.end = end.date; self.zone = zone
        case let .legacyLocalUnresolved(date, startMinute, endMinute, _):
            let day = try? PlanningDay(date, timeZone: displayZone)
            let start = day?.instant(at: Int(startMinute)) ?? day?.interval.start ?? .now
            let end = day?.instant(at: Int(endMinute)) ?? start
            self.start = start; self.end = max(start, end); zone = displayZone.identifier
            needsImportedTimeReview = true
        }
    }
}

struct WorkspaceSessionEditor: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: WorkspaceSessionDraft
    @State private var confirmDeletion = false
    @State private var confirmLate = false
    @State private var reviewedDeadline: RepositoryWorkspaceModel.SessionDeadlineReview?
    @State private var reviewedWarning: String?
    @State private var confirmImportedTime = false
    var projectTarget: DateOnly? = nil
    var confirmDeadlineWarning = false

    private var lateWarning: String? {
        guard let task = model.tasks.first(where: { $0.id == draft.taskId }),
              let zone = TimeZone(identifier: draft.zone) else { return nil }
        if let cutoff = try? SchedulingConstraintSolverV2.deadline(task.content.due, in: zone), draft.end > cutoff {
            return "This session ends after the deadline. Saving leaves the deadline unchanged."
        }
        if let projectTarget, let cutoff = try? SchedulingConstraintSolverV2.deadline(.date(projectTarget), in: zone), draft.end > cutoff {
            return "This session ends after the project target."
        }
        return nil
    }

    private func beginSave() {
        if draft.needsImportedTimeReview {
            confirmImportedTime = true
        } else {
            reviewDeadlineAndSave()
        }
    }

    private func reviewDeadlineAndSave() {
        if confirmDeadlineWarning, let task = model.tasks.first(where: { $0.id == draft.taskId }) {
            reviewedDeadline = .init(taskID: task.id, due: task.content.due,
                                     projectID: task.content.projectId, target: projectTarget)
            if let warning = lateWarning {
                reviewedWarning = warning
                confirmLate = true
                return
            }
        }
        save()
    }

    private func save() {
        let reviewed = reviewedDeadline
        Task { if await model.saveWorkSession(id: draft.sessionId, taskId: draft.taskId, start: draft.start,
            end: draft.end, timeZoneId: draft.zone, reviewedRevision: draft.revision, review: draft.review,
            deadlineReview: reviewed) { dismiss() } }
    }

    var body: some View {
        Form {
            Text(draft.sessionId == nil ? "Add work session" : "Edit work session").font(.headline).accessibilityIdentifier("session-editor-heading")
            if let task = model.tasks.first(where: { $0.id == draft.taskId }) {
                Text(task.content.title).font(.title3)
                if let lateWarning {
                    Label(lateWarning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).accessibilityIdentifier("session-deadline-warning")
                }
            }
            if let id = draft.sessionId, let session = model.snapshot?.scheduleProjection.sessions.first(where: { $0.id == id }) {
                if case let .resolved(start, end, _) = session.timing {
                    DisclosureGroup("Saved times in UTC") {
                        Text("\(start.date.ISO8601Format()) – \(end.date.ISO8601Format())")
                            .font(.caption).accessibilityIdentifier("session-saved-instants")
                    }
                } else {
                    Text("This imported time has no confirmed instant. Choose both times before saving.")
                        .foregroundStyle(.orange)
                }
            }
            if confirmDeadlineWarning {
                let display = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: draft.zone) ?? .gmt)
                Text(draft.start.formatted(display) + " – " + draft.end.formatted(display))
                    .accessibilityIdentifier("project-session-preview")
                    .accessibilityValue(draft.start.ISO8601Format() + " to " + draft.end.ISO8601Format())
            }
            DatePicker("Start", selection: $draft.start).accessibilityIdentifier("session-editor-start").environment(\.timeZone, TimeZone(identifier: draft.zone) ?? .gmt)
            if let move = draft.review?.move {
                Text("Ends \(draft.end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: draft.zone) ?? .gmt))) · Original duration preserved")
                    .onChange(of: draft.start) { _, start in
                        let adjusted = SessionMove.adjustedInterval(from: start, duration: move.original.duration)
                        if draft.start != adjusted.start { draft.start = adjusted.start }
                        draft.end = adjusted.end
                    }
            } else {
                DatePicker("End", selection: $draft.end).accessibilityIdentifier("session-editor-end").environment(\.timeZone, TimeZone(identifier: draft.zone) ?? .gmt)
            }
            HStack {
                TextField("IANA time zone", text: $draft.zone).submitLabel(.done).accessibilityIdentifier("session-editor-zone")
                if !draft.zone.isEmpty {
                    Button { draft.zone = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.borderless).accessibilityLabel("Clear time zone").accessibilityIdentifier("session-editor-clear-zone")
                }
            }
            Text("Changing the display zone preserves these instants. Task deadlines are independent.").font(.caption)
            if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    beginSave()
                }.keyboardShortcut(.defaultAction).disabled(model.isBusy || draft.end <= draft.start || TimeZone(identifier: draft.zone) == nil).accessibilityIdentifier("session-editor-save")
                if draft.sessionId != nil && draft.review == nil { Button("Delete", role: .destructive) { confirmDeletion = true }.accessibilityIdentifier("session-editor-delete") }
            }.buttonStyle(.borderless)
        }.formStyle(.grouped)
        .confirmationDialog("Save a late session?", isPresented: $confirmLate) {
            Button("Save session") { save() }
            Button("Keep editing", role: .cancel) {}
        } message: { Text(reviewedWarning ?? "The timing changed.") }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 400)
        #endif
        .alert("Confirm imported session times?", isPresented: $confirmImportedTime) {
            Button("Use these times") { reviewDeadlineAndSave() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            let style = Date.FormatStyle(date: .abbreviated, time: .shortened,
                                         timeZone: TimeZone(identifier: draft.zone) ?? .gmt)
            Text(draft.start.formatted(style) + " – " + draft.end.formatted(style) + " · " + draft.zone)
        }
        .confirmationDialog("Delete this work session?", isPresented: $confirmDeletion) {
            Button("Delete work session", role: .destructive) {
                Task { if let id = draft.sessionId, let revision = draft.revision,
                    await model.deleteWorkSession(id: id, reviewedRevision: revision) { dismiss() } }
            }
        }
    }
}

struct MakeTimeSheet: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss

    struct Opening: Identifiable, Equatable {
        let id = UUID()
        var start: Date
        var end: Date
    }

    @State private var openings: [Opening]
    @State private var splitWork = false
    let move: SessionMove?
    @State private var selection: PlanningSelection
    @State private var choice: MakeTimePlan.Choice?
    @State private var nestedMove: SessionMove?
    @State private var blockLimit: Int?
    @ObservedObject private var calendar = SystemCalendarService.shared
    @State private var calendarReading: WorkspaceCalendarReading?

    private var calendarQuery: WorkspaceCalendarQuery {
        let first = openings.map(\.start).min(), last = openings.map(\.end).max()
        let range: DateInterval?
        if let first, let last, first < last,
           let startDay = try? PlanningDay(containing: first, timeZone: zone),
           let endDay = try? PlanningDay(containing: last.addingTimeInterval(-0.001), timeZone: zone) {
            range = DateInterval(start: startDay.interval.start, end: endDay.interval.end)
        } else { range = nil }
        return WorkspaceCalendarQuery(enabled: preferences?.externalCalendar == true, range: range, revision: calendar.changeToken)
    }

    var projectScope: DomainID? = nil
    private let preferences: WorkspacePlanningPreferences?
    private var zone: TimeZone { preferences?.timeZone() ?? .current }

    init(model: RepositoryWorkspaceModel, focus: DomainID? = nil, move: SessionMove? = nil, weekly: Bool = false, projectScope: DomainID? = nil) {
        self.projectScope = projectScope
        preferences = model.planningPreferences
        self.move = move
        self.model = model
        _selection = State(initialValue: PlanningSelection(focus: focus))
        if let preferences {
            let now = Date()
            _openings = State(initialValue: Self.configuredOpenings(preferences, days: weekly ? 7 : 3, starting: now, now: now))
        } else {
            _openings = State(initialValue: Self.defaultOpenings(weekly: weekly, hasMove: move != nil))
        }
    }

    static func defaultOpenings(weekly: Bool, hasMove: Bool, now: Date = Date(), zone: TimeZone = .current) -> [Opening] {
        preset(days: weekly ? 7 : 3, starting: now, now: now, zone: zone)
    }

    static func preset(days: Int, starting date: Date, now: Date = Date(), zone: TimeZone = .current) -> [Opening] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let roundedNow = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.down) * 300 + 300)
        var anchor = max(date, now)
        if days == 1, calendar.isDate(anchor, inSameDayAs: now), calendar.component(.hour, from: roundedNow) >= 17 {
            anchor = calendar.date(byAdding: .day, value: 1, to: anchor) ?? anchor
        }
        let built = (0..<days).flatMap { offset -> [Opening] in
            guard let target = calendar.date(byAdding: .day, value: offset, to: anchor) else { return [] }
            return [(9, 12), (13, 17)].compactMap { lower, upper in
                guard let a = calendar.date(bySettingHour: lower, minute: 0, second: 0, of: target),
                      let b = calendar.date(bySettingHour: upper, minute: 0, second: 0, of: target),
                      b > roundedNow else { return nil }
                let clampedStart = max(a, roundedNow)
                guard b > clampedStart else { return nil }
                return Opening(start: clampedStart, end: b)
            }
        }
        if !built.isEmpty { return built }
        // Fallback to tomorrow morning if nothing future remains in the requested span.
        let nextMorning = calendar.nextDate(after: roundedNow, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime) ?? roundedNow
        return [Opening(start: nextMorning, end: nextMorning.addingTimeInterval(3 * 3600))]
    }

    static func nextOpening(after last: Opening, zone: TimeZone = .current) -> Opening {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let candidateStart = last.end.addingTimeInterval(1800)
        if let day = try? PlanningDay(containing: candidateStart, timeZone: zone),
           candidateStart.addingTimeInterval(3600) <= day.interval.end {
            return Opening(start: candidateStart, end: candidateStart.addingTimeInterval(3600))
        }
        let nextDay = calendar.nextDate(after: last.end, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime) ?? candidateStart
        return Opening(start: nextDay, end: nextDay.addingTimeInterval(3600))
    }

    static func configuredOpenings(_ preferences: WorkspacePlanningPreferences, days: Int, starting date: Date, now: Date) -> [Opening] {
        let rounded = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.down) * 300 + 300)
        return preferences.openings(days: days, starting: date, noEarlierThan: rounded).map { Opening(start: $0.start, end: $0.end) }
    }

    private func choosePreset(days: Int, starting date: Date) {
        if let preferences { openings = Self.configuredOpenings(preferences, days: days, starting: date, now: Date()) }
        else { openings = Self.preset(days: days, starting: date) }
    }

    private var availabilityFields: some View {
        Group {
            HStack {
                Button("Full day") { choosePreset(days: 1, starting: openings.first?.start ?? Date()) }
                Spacer()
                Button("Seven days") { choosePreset(days: 7, starting: openings.first?.start ?? Date()) }
            }.buttonStyle(.borderless)
            Text(preferences == nil ? "Presets use 9–12 and 1–5. Edit the hours for this plan." : "Presets use your working days, breaks and date exceptions. Edit these hours for this plan.")
                .font(.caption).foregroundStyle(.secondary)
            if let first = openings.first {
                Text(first.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                     (openings.last?.end ?? first.end).formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
            }
            DisclosureGroup("Edit hours · \(openings.count) \(openings.count == 1 ? "opening" : "openings")") {
                ForEach($openings) { $opening in
                    DisclosureGroup {
                        DatePicker("From", selection: $opening.start).environment(\.timeZone, zone)
                            .onChange(of: opening.start) { old, new in
                                opening.end = new.addingTimeInterval(max(900, opening.end.timeIntervalSince(old)))
                            }
                        DatePicker("Until", selection: $opening.end).environment(\.timeZone, zone)
                        if openings.count > 1 {
                            Button("Remove opening") {
                                let id = opening.id
                                openings.removeAll { $0.id == id }
                            }.buttonStyle(.borderless)
                        }
                    } label: {
                        Text(opening.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                             opening.end.formatted(date: .omitted, time: .shortened))
                            .monospacedDigit()
                    }
                }
            }
            Button("Add opening") {
                if let last = openings.last {
                    openings.append(Self.nextOpening(after: last, zone: zone))
                } else {
                    let start = Date().addingTimeInterval(15 * 60)
                    if let day = try? PlanningDay(containing: start, timeZone: zone) {
                        openings.append(Opening(start: start, end: min(start.addingTimeInterval(3600), day.interval.end)))
                    }
                }
            }.buttonStyle(.borderless)
            if move == nil { Toggle("Split estimated work across openings", isOn: $splitWork) }
        }
    }

    private func preview(_ snapshot: RepositorySnapshot, _ candidates: [TaskProjection]) -> MakeTimePlan? {
        guard openings.allSatisfy({ $0.start < $0.end }) else { return nil }
        let query = calendarQuery
        if query.enabled && calendarReading?.query != query { return nil }
        let busy = query.enabled ? calendarReading?.busy : nil
        return try? MakeTimePlan(snapshot: snapshot, tasks: candidates,
            windows: openings.map { DateInterval(start: $0.start, end: $0.end) }, zone: zone, now: Date(),
            blockLimit: selection.focus == nil ? nil : blockLimit, splitWork: splitWork, focused: selection.focus != nil,
            move: move, externalBusy: busy ?? [], checkedCalendar: busy != nil, protectedBreak: preferences?.protectedBreak)
    }

    var body: some View {
        let tasks = model.sessionTaskChoices.filter {
            $0.content.status == .open && (projectScope == nil || $0.content.projectId == projectScope)
        }
        VStack(spacing: 0) {
            HStack {
                Text(move == nil ? "Make time" : "Find another time").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityIdentifier("make-time-close")
            }.padding(.horizontal, 20).padding(.vertical, 12).background(.background)
            Divider()
            Form {
                if calendarQuery.enabled {
                    if calendarReading?.query != calendarQuery {
                        Text("Checking Calendar availability…").foregroundStyle(.secondary)
                    } else if calendarReading?.busy == nil {
                        Text("Calendar availability is unavailable for these times. Suggestions use Next bookings.").foregroundStyle(.secondary)
                    } else {
                        Text("Calendar busy time is included.").foregroundStyle(.secondary)
                    }
                }
                if let snapshot = model.snapshot {
                    let candidates = selection.candidates(in: tasks)
                    let plan = preview(snapshot, candidates)
                    if candidates.isEmpty && selection.focus == nil && !tasks.isEmpty {
                        Text("Include a task to see suggestions.")
                    } else if candidates.isEmpty {
                        Text(tasks.isEmpty && model.tasks.isEmpty ? "Add an open task to see suggestions." : "No eligible open tasks. Check More → Outbox for pending changes.")
                    } else if let plan {
                        Section(move == nil ? "Suggested plan" : "Alternatives") {
                            if move == nil {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("\(plan.proposedMinutes) min suggested · \(plan.freeMinutes) min available")
                                        .font(.subheadline).monospacedDigit()
                                    if plan.hasDisputedBookings {
                                        Text("Resolve overlapping bookings to see a shortage estimate.")
                                            .foregroundStyle(.orange).font(.callout.weight(.medium))
                                    } else if plan.shortfall > 0 {
                                        Text(selection.focus == nil
                                            ? "At least \(plan.shortfall) min short for deadlines in these hours"
                                            : "At least \(plan.shortfall) min short in these hours")
                                            .foregroundStyle(.orange).font(.callout.weight(.medium))
                                    }
                                    if plan.overdueCount > 0 {
                                        Text("\(plan.overdueCount) overdue task\(plan.overdueCount == 1 ? " needs" : "s need") a new deadline or catch-up time")
                                            .font(.caption).foregroundStyle(.orange)
                                    }
                                    if plan.backlogMinutes > 0 {
                                        Text("\(plan.backlogMinutes) min of later or undated work")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if plan.unknownEstimateCount > 0 {
                                        Text("\(plan.unknownEstimateCount) task\(plan.unknownEstimateCount == 1 ? "" : "s") without an estimate (30 min assumed)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if !plan.tradeoffs.isEmpty {
                                        Text("Other deadlines if you accept this plan").font(.caption.bold())
                                        ForEach(plan.tradeoffs.indices, id: \.self) { index in
                                            Text(plan.tradeoffs[index]).font(.callout).foregroundStyle(.orange)
                                        }
                                    }
                                    if plan.freeMinutes > 0 {
                                        ProgressView(value: Double(plan.proposedMinutes), total: Double(plan.freeMinutes))
                                            .accessibilityLabel("Suggested time")
                                    }
                                }
                                if plan.choices.isEmpty {
                                    Text(plan.unplaced.isEmpty ? "Estimated work already has time booked." : "No block fits. Try different hours or focus on one task to book a shorter block.")
                                }
                            } else if !plan.tradeoffs.isEmpty {
                                ForEach(plan.tradeoffs.indices, id: \.self) { index in
                                    Text(plan.tradeoffs[index]).font(.callout).foregroundStyle(.orange)
                                }
                            }
                            ForEach(plan.choices) { item in
                                Button { choice = item } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.review.task.content.title).font(.headline)
                                            Text(item.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                                                 item.end.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                                            Text(item.reason).font(.caption).foregroundStyle(.secondary)
                                            if let warning = item.warning {
                                                Label(warning, systemImage: "exclamationmark.triangle")
                                                    .font(.caption).foregroundStyle(.orange)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .disabled(!model.canScheduleSessions || model.isBusy || model.requiresReload)
                                .accessibilityHint("Review or adjust this block before saving.")
                                .accessibilityIdentifier("make-time-\(item.taskID.rawValue)-\(Int(item.start.timeIntervalSince1970))")
                            }
                        }
                        if let alternatives = plan.capacityAlternatives {
                            Section("Review options for the shortfall") {
                                if let task = alternatives.postpone {
                                    Text("Postpone \(task.content.title) in this plan. Its saved deadline stays the same.")
                                    Button("Preview work without this ticket") { selection.include(task, enabled: false) }
                                }
                                if let extra = alternatives.extraOpening {
                                    let style = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: zone)
                                    Text("Add \(extra.start.formatted(style)) – \(extra.end.formatted(style)).")
                                    Button("Preview an extra opening") {
                                        openings.append(Opening(start: extra.start, end: extra.end))
                                        openings.sort { $0.start < $1.start }
                                    }
                                } else {
                                    Text("The current schedule has no additional opening before the first cutoff.")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !plan.replanSuggestions.isEmpty {
                            Section("Make room by moving a block") {
                                Text("Confirming one move frees space without automatically shifting other bookings.")
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(plan.replanSuggestions) { suggestion in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(suggestion.movingTaskTitle) · frees \(suggestion.freedMinutes) min for \(suggestion.blockedTaskTitle)")
                                            .font(.subheadline.weight(.medium))
                                        Text(RepositoryWorkspaceModel.sessionText(suggestion.move.session.timing, displayZone: .current))
                                            .font(.caption).foregroundStyle(.secondary)
                                        if let alt = suggestion.alternative {
                                            Button {
                                                choice = alt
                                            } label: {
                                                Label("Move to \(alt.start.formatted(date: .abbreviated, time: .shortened))…", systemImage: "arrow.triangle.2.circlepath")
                                                    .font(.caption)
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(!model.canScheduleSessions || model.isBusy || model.requiresReload)
                                        } else {
                                            Button {
                                                nestedMove = suggestion.move
                                            } label: {
                                                Label("Find another time…", systemImage: "calendar.badge.clock")
                                                    .font(.caption)
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(!model.canScheduleSessions || model.isBusy || model.requiresReload)
                                        }
                                    }
                                    .accessibilityIdentifier("replan-suggestion-\(suggestion.move.session.id.rawValue)")
                                }
                            }
                        }
                        if !plan.unplaced.isEmpty {
                            Section("Needs a decision") {
                                if selection.focus == nil {
                                    Text("Choose a focus to try a shorter block.").font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(plan.unplaced.indices, id: \.self) { Text(plan.unplaced[$0]) }
                            }
                        }
                    } else {
                        if !calendarQuery.enabled || calendarReading?.query == calendarQuery {
                            Text("Keep each opening within one day and include at least one future minute.")
                        }
                    }
                }
                Section("When are you free?") {
                    availabilityFields
                    if let move {
                        Text("Replace \(RepositoryWorkspaceModel.sessionText(move.session.timing, displayZone: .current))")
                        Text("Choose one alternative. Save moves only this block and keeps its duration.")
                            .font(.caption)
                    } else {
                        Picker("Focus", selection: $selection.focus) {
                            Text("Active tasks").tag(DomainID?.none)
                            ForEach(tasks) { task in Text(task.content.title).tag(Optional(task.id)) }
                        }
                        .accessibilityIdentifier("make-time-focus")
                        .onChange(of: selection.focus) { _, _ in blockLimit = nil }
                        if selection.focus != nil {
                            Picker("Block length", selection: $blockLimit) {
                                Text("All remaining work").tag(Int?.none)
                                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                                    Text("Up to \(minutes) min").tag(Optional(minutes))
                                }
                            }
                        }
                        if selection.focus == nil, !tasks.isEmpty {
                            let included = selection.candidates(in: tasks).count
                            DisclosureGroup("\(included) of \(tasks.count) tasks included") {
                                Text("Changes apply only to this preview. Existing bookings stay in place.")
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(tasks) { task in
                                    Toggle(task.content.title + (task.content.ticketPlanning.state == .backlog ? " · Backlog" : ""), isOn: Binding(
                                        get: { selection.includes(task) },
                                        set: { selection.include(task, enabled: $0) }
                                    )).accessibilityIdentifier("include-\(task.id.rawValue)")
                                }
                                if included < tasks.count {
                                    Button("Include all tasks") { for task in tasks { selection.include(task, enabled: true) } }
                                }
                            }
                        }
                    }
                    if !model.canScheduleSessions {
                        Text("Preview only · Sync required to verify existing bookings and save.").foregroundStyle(.orange)
                    } else if tasks.contains(where: { $0.confirmedRevision == nil }) {
                        Text("New tasks and their blocks are saved locally. Tasks sync first.").font(.caption)
                    }
                    Text("Next bookings only · \(TimeZone.current.identifier)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .onChange(of: model.snapshot?.scheduleProjection.sessions) { _, sessions in
                if let move, let sessions, !sessions.contains(move.session) { dismiss() }
            }
            .task(id: calendarQuery) {
            calendarReading = WorkspaceCalendarReading(query: calendarQuery, calendar: calendar)
        }
        .sheet(item: $choice) { item in
                WorkspaceSessionEditor(model: model, draft: WorkspaceSessionDraft(choice: item))
            }
            .sheet(item: $nestedMove) { targetMove in
                MakeTimeSheet(model: model, focus: targetMove.session.taskId, move: targetMove, weekly: true)
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 500, idealHeight: 640)
        #endif
    }
}
