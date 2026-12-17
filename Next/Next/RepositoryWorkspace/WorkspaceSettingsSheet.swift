import SwiftUI
import NextDomain

@MainActor
struct WorkspacePlanningStore {
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ binding: WorkspaceBinding) -> String {
        "next.workspace.planning." + binding.subject.uuidString + "." + binding.workspaceId.rawValue
    }

    func preferences(for binding: WorkspaceBinding) -> WorkspacePlanningPreferences {
        guard let data = defaults.data(forKey: key(binding)),
              let value = try? JSONDecoder().decode(WorkspacePlanningPreferences.self, from: data), value.valid else { return .init() }
        return value
    }

    func save(_ value: WorkspacePlanningPreferences, for binding: WorkspaceBinding) -> Bool {
        guard value.valid, let data = try? JSONEncoder().encode(value) else { return false }
        defaults.set(data, forKey: key(binding))
        return true
    }
}

struct WorkspaceSettingsSheet: View {
    @EnvironmentObject private var appearance: AppearanceController
    @Environment(\.dismiss) private var dismiss
    @State private var weekdays: Set<Int>
    @State private var hoursStart: String
    @State private var hoursEnd: String
    @State private var hasBreak: Bool
    @State private var breakStart: String
    @State private var breakEnd: String
    @State private var deviceZone: Bool
    @State private var zoneID: String
    @State private var overrides: [WorkspacePlanningPreferences.DateOverride]
    @State private var overrideDate = ""
    @State private var overrideClosed = true
    @State private var overrideStart = "09:00"
    @State private var overrideEnd = "17:00"
    @State private var error: String?
    @State private var includeCalendar: Bool
    @State private var calendarAuthorized = false
    private let initial: WorkspacePlanningPreferences
    private let model: RepositoryWorkspaceModel?
    private let runID: String
    private let isSynthetic: Bool
    let save: (WorkspacePlanningPreferences) -> Bool
    let notifications: () -> Void
    let export: () -> Void
    let onSignOut: (() -> Void)?

    init(
        value: WorkspacePlanningPreferences,
        model: RepositoryWorkspaceModel? = nil,
        runID: String = "production",
        isSynthetic: Bool = false,
        save: @escaping (WorkspacePlanningPreferences) -> Bool,
        notifications: @escaping () -> Void,
        export: @escaping () -> Void,
        onSignOut: (() -> Void)? = nil
    ) {
        initial = value
        self.model = model
        self.runID = runID
        self.isSynthetic = isSynthetic
        self.save = save
        self.notifications = notifications
        self.export = export
        self.onSignOut = onSignOut
        _weekdays = State(initialValue: value.weekdays)
        _hoursStart = State(initialValue: Self.format(value.hours.start))
        _hoursEnd = State(initialValue: Self.format(value.hours.end))
        _hasBreak = State(initialValue: value.protectedBreak != nil)
        _breakStart = State(initialValue: Self.format(value.protectedBreak?.start ?? 720))
        _breakEnd = State(initialValue: Self.format(value.protectedBreak?.end ?? 780))
        _deviceZone = State(initialValue: value.timeZoneIdentifier == nil)
        _zoneID = State(initialValue: value.timeZoneIdentifier ?? TimeZone.current.identifier)
        _overrides = State(initialValue: value.overrides)
        _includeCalendar = State(initialValue: value.externalCalendar)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    header

                    appearanceSection
                    calendarSection
                    workingHoursSection
                    accountAndToolsSection

                    if let error {
                        Text(error)
                            .font(.editorialSans(13))
                            .foregroundStyle(Color.destructive)
                    }

                    HStack(spacing: 12) {
                        Button("Cancel") { dismiss() }
                            .buttonStyle(.plain)
                            .font(.editorialSans(15, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.line)
                            .keyboardShortcut(.cancelAction)

                        Spacer()

                        Button("Save planning settings") {
                            guard let draft, save(draft) else {
                                error = "Settings could not be saved for this account."
                                return
                            }
                            dismiss()
                        }
                        .buttonStyle(.plain)
                        .font(.editorialSans(15, weight: .semibold))
                        .foregroundStyle(Color.canvas)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(draft == nil ? Color.inkMuted : Color.inkPrimary, in: RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                        .keyboardShortcut(.defaultAction)
                        .disabled(draft == nil)
                        .accessibilityIdentifier("settings-save")
                    }
                }
                .padding(20)
                .padding(.bottom, 32)
            }
            .accessibilityIdentifier("settings-scroll")
            .background(Color.canvas)
            #if os(iOS)
            .safeAreaPadding(.bottom, 16)
            #endif
            .task {
                SystemCalendarService.shared.refreshAuthorizationState()
                calendarAuthorized = SystemCalendarService.shared.isAccessGranted
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 760, idealHeight: 860)
        #endif
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings")
                    .font(.literarySerif(30, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text("Appearance, Apple Calendar overlay, working hours, and sync diagnostics.")
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkSecondary)
            }

            Spacer(minLength: 12)

            PaperIconButton(
                systemName: "xmark",
                fill: .surfaceEditor,
                symbolColor: .inkMuted,
                accessibilityLabel: "Close settings"
            ) {
                dismiss()
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Appearance")
                .font(.literarySerif(20, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            HStack(spacing: 8) {
                ForEach(AppearanceMode.allCases) { mode in
                    let active = appearance.mode == mode
                    Button {
                        appearance.mode = mode
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.symbolName)
                            Text(mode.title)
                        }
                        .font(.editorialSans(13, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .paperSurface(
                            fill: active ? Color.surfaceAccentSelected : Color.surfaceMuted,
                            stroke: active ? Color.selectionAccent : PaperTheme.emphasisLine
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            LocationThemeCarouselPicker()
        }
    }

    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apple Calendar")
                .font(.literarySerif(20, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show Apple Calendar events", isOn: $includeCalendar)
                    .font(.editorialSans(15, weight: .medium))
                    .accessibilityIdentifier("settings-calendar-toggle")

                Text("Display read-only busy bands on Today, Week, and Project schedules, and avoid overlaps during Auto-plan.")
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)

                if includeCalendar && !calendarAuthorized {
                    Button("Allow Calendar read access") {
                        Task { calendarAuthorized = await SystemCalendarService.shared.requestCalendarAccess() }
                    }
                    .font(.editorialSans(13, weight: .semibold))
                    .foregroundStyle(Color.selectionAccent)
                    .buttonStyle(.plain)
                } else if includeCalendar && calendarAuthorized {
                    Label("Calendar access granted", systemImage: "checkmark.circle")
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                }
            }
            .padding(14)
            .paperCardStyle()
        }
    }

    private var workingHoursSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Working hours")
                .font(.literarySerif(20, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            VStack(alignment: .leading, spacing: 12) {
                Text("Used by Quick Plan and Auto-plan on this device.")
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Start (HH:mm)").font(.organicMono(11)).foregroundStyle(Color.inkMuted)
                        TextField("09:00", text: $hoursStart).textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("End (HH:mm)").font(.organicMono(11)).foregroundStyle(Color.inkMuted)
                        TextField("17:00", text: $hoursEnd).textFieldStyle(.roundedBorder)
                    }
                }

                Toggle("Protect a break", isOn: $hasBreak)
                    .font(.editorialSans(14, weight: .medium))

                if hasBreak {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Break start").font(.organicMono(11)).foregroundStyle(Color.inkMuted)
                            TextField("12:00", text: $breakStart).textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Break end").font(.organicMono(11)).foregroundStyle(Color.inkMuted)
                            TextField("13:00", text: $breakEnd).textFieldStyle(.roundedBorder)
                        }
                    }
                }

                DisclosureGroup("Working days") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                            Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: Binding(
                                get: { weekdays.contains(day) },
                                set: { enabled in if enabled { weekdays.insert(day) } else { weekdays.remove(day) } }
                            ))
                            .font(.editorialSans(14))
                        }
                    }
                    .padding(.top, 6)
                }

                Toggle("Use device time zone", isOn: $deviceZone)
                    .font(.editorialSans(14, weight: .medium))
                if !deviceZone {
                    TextField("Time zone, e.g. America/New_York", text: $zoneID)
                        .textFieldStyle(.roundedBorder)
                }

                overridesSection

                if draft == nil {
                    Text("Use valid working hours and time zone. End times must follow start times.")
                        .font(.editorialSans(12))
                        .foregroundStyle(Color.warning)
                }
            }
            .padding(14)
            .paperCardStyle()
        }
    }

    private var accountAndToolsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Workspace & Diagnostics")
                .font(.literarySerif(20, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            VStack(spacing: 8) {
                if let model {
                    NavigationLink {
                        OutboxDiagnosticsView(model: model, runID: runID, isSynthetic: isSynthetic)
                    } label: {
                        let outboxCount = model.snapshot?.outbox.count ?? 0
                        settingsRowLabel(
                            outboxCount > 0 ? "Sync Diagnostics (SQLite / Outbox · \(outboxCount))" : "Sync Diagnostics (SQLite / Outbox)",
                            systemImage: "externaldrive.badge.checkmark"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-sync-diagnostics")

                    NavigationLink {
                        LegacyImportView(model: model, isSynthetic: isSynthetic)
                    } label: {
                        settingsRowLabel("Import Legacy Markdown Vault", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-legacy-import")

                    NavigationLink {
                        AllDaysAgendaView(model: model, isPresentedInSheet: false)
                    } label: {
                        let unresolvedCount = (model.snapshot?.scheduleProjection.sessions ?? []).filter {
                            if case .legacyLocalUnresolved = $0.timing { return true }
                            return false
                        }.count
                        settingsRowLabel(
                            unresolvedCount > 0
                                ? "All Days & Imported Sessions (\(unresolvedCount) unresolved)"
                                : "All Days & Sessions",
                            systemImage: "calendar.badge.clock"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-all-days")
                }

                Button(action: export) {
                    settingsRowLabel("Export workspace", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.plain)

                Button(action: notifications) {
                    settingsRowLabel("Notifications", systemImage: "bell")
                }
                .buttonStyle(.plain)

                Link(destination: URL(string: "https://harshamatta.github.io/projNext/connect/manage.html")!) {
                    settingsRowLabel("Manage assistant access", systemImage: "sparkles")
                }
                .buttonStyle(.plain)

                Link(destination: URL(string: "https://harshamatta.github.io/projNext/connect/support/")!) {
                    settingsRowLabel("Account and privacy support", systemImage: "questionmark.circle")
                }
                .buttonStyle(.plain)

                if let onSignOut {
                    Button(role: .destructive, action: onSignOut) {
                        settingsRowLabel("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", tint: .destructive)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func settingsRowLabel(_ title: String, systemImage: String, tint: Color = .inkPrimary) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
                .font(.editorialSans(14, weight: .semibold))
                .foregroundStyle(tint)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine)
    }

    private var draft: WorkspacePlanningPreferences? {
        guard let hours = Self.range(hoursStart, hoursEnd) else { return nil }
        var value = initial
        value.hours = hours
        value.protectedBreak = hasBreak ? Self.range(breakStart, breakEnd) : nil
        if hasBreak && value.protectedBreak == nil { return nil }
        value.weekdays = weekdays
        value.timeZoneIdentifier = deviceZone ? nil : zoneID.trimmingCharacters(in: .whitespacesAndNewlines)
        value.overrides = overrides
        value.externalCalendar = includeCalendar
        return value.valid ? value : nil
    }

    private var overridesSection: some View {
        DisclosureGroup("Specific dates") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(overrides) { item in
                    HStack {
                        Text(item.date.rawValue + " · " + (item.hours.map { Self.format($0.start) + "–" + Self.format($0.end) } ?? "Closed"))
                            .font(.organicMono(12))
                        Spacer()
                        Button("Remove", role: .destructive) { overrides.removeAll { $0.date == item.date } }
                            .font(.editorialSans(12))
                    }
                }
                TextField("Date (YYYY-MM-DD)", text: $overrideDate)
                    .textFieldStyle(.roundedBorder)
                Toggle("Closed on this date", isOn: $overrideClosed)
                    .font(.editorialSans(13))
                if !overrideClosed {
                    HStack {
                        TextField("Date start (HH:mm)", text: $overrideStart).textFieldStyle(.roundedBorder)
                        TextField("Date end (HH:mm)", text: $overrideEnd).textFieldStyle(.roundedBorder)
                    }
                }
                Button("Set date exception") {
                    guard let date = try? DateOnly(overrideDate) else { return }
                    let range = overrideClosed ? nil : Self.range(overrideStart, overrideEnd)
                    overrides.removeAll { $0.date == date }
                    overrides.append(.init(date: date, hours: range))
                    overrides.sort { $0.date.rawValue < $1.date.rawValue }
                    overrideDate = ""
                }
                .disabled((try? DateOnly(overrideDate)) == nil || (!overrideClosed && Self.range(overrideStart, overrideEnd) == nil))
            }
            .padding(.top, 6)
        }
    }

    static func format(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    static func range(_ start: String, _ end: String) -> WorkspacePlanningPreferences.Hours? {
        func minutes(_ input: String) -> Int? {
            let parts = input.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
                  (0...24).contains(hour), (0..<60).contains(minute) else { return nil }
            return hour * 60 + minute
        }
        guard let a = minutes(start), let b = minutes(end) else { return nil }
        let hours = WorkspacePlanningPreferences.Hours(start: a, end: b)
        return hours.valid ? hours : nil
    }
}
