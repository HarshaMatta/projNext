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
    let save: (WorkspacePlanningPreferences) -> Bool
    let notifications: () -> Void
    let export: () -> Void

    init(value: WorkspacePlanningPreferences, save: @escaping (WorkspacePlanningPreferences) -> Bool,
         notifications: @escaping () -> Void, export: @escaping () -> Void) {
        initial = value
        self.save = save
        self.notifications = notifications
        self.export = export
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
        Form {
            Section("Appearance") {
                Picker("Color scheme", selection: $appearance.mode) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Working hours") {
                Text("These preferences apply to Make Time on this device. You can still enter a one-time opening when planning.")
                    .foregroundStyle(.secondary)
                TextField("Start (HH:mm)", text: $hoursStart)
                TextField("End (HH:mm)", text: $hoursEnd)
                Toggle("Protect a break", isOn: $hasBreak)
                if hasBreak {
                    TextField("Break start (HH:mm)", text: $breakStart)
                    TextField("Break end (HH:mm)", text: $breakEnd)
                }
                DisclosureGroup("Working days") {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                        Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: Binding(
                            get: { weekdays.contains(day) },
                            set: { enabled in if enabled { weekdays.insert(day) } else { weekdays.remove(day) } }))
                    }
                }
                Toggle("Use device time zone", isOn: $deviceZone)
                if !deviceZone { TextField("Time zone, e.g. America/New_York", text: $zoneID) }
                overridesSection
                if draft == nil { Text("Use valid working hours and time zone. End times must follow start times.").foregroundStyle(.orange) }
            }
            Section("Apple Calendar") {
                Toggle("Include Calendar busy time", isOn: $includeCalendar)
                Text("Next uses busy intervals to avoid overlaps. It keeps event details in Calendar and leaves your events unchanged.")
                    .foregroundStyle(.secondary)
                if includeCalendar && !calendarAuthorized {
                    Button("Allow Calendar read access") {
                        Task { calendarAuthorized = await SystemCalendarService.shared.requestCalendarAccess() }
                    }
                    Text("If Calendar access is unavailable, you can still plan around Next bookings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Apple account") {
                Text("Signed in with Apple")
                Button("Notifications", action: notifications)
                Button("Export workspace", action: export)
                Link("Manage assistant access", destination: URL(string: "https://harshamatta.github.io/projNext/connect/manage.html")!)
                Link("Account and privacy support", destination: URL(string: "https://harshamatta.github.io/projNext/connect/support/")!)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save planning settings") {
                    guard let draft, save(draft) else { error = "Settings could not be saved for this account."; return }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(draft == nil)
            }
        }.formStyle(.grouped)
        .task {
            SystemCalendarService.shared.refreshAuthorizationState()
            calendarAuthorized = SystemCalendarService.shared.isAccessGranted
        }
        #if os(macOS)
        .frame(minWidth: 490, minHeight: 500)
        #endif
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
            ForEach(overrides) { item in
                HStack {
                    Text(item.date.rawValue + " · " + (item.hours.map { Self.format($0.start) + "–" + Self.format($0.end) } ?? "Closed"))
                    Spacer()
                    Button("Remove", role: .destructive) { overrides.removeAll { $0.date == item.date } }
                }
            }
            TextField("Date (YYYY-MM-DD)", text: $overrideDate)
            Toggle("Closed on this date", isOn: $overrideClosed)
            if !overrideClosed {
                TextField("Date start (HH:mm)", text: $overrideStart)
                TextField("Date end (HH:mm)", text: $overrideEnd)
            }
            Button("Set date exception") {
                guard let date = try? DateOnly(overrideDate) else { return }
                let range = overrideClosed ? nil : Self.range(overrideStart, overrideEnd)
                overrides.removeAll { $0.date == date }
                overrides.append(.init(date: date, hours: range))
                overrides.sort { $0.date.rawValue < $1.date.rawValue }
                overrideDate = ""
            }.disabled((try? DateOnly(overrideDate)) == nil || (!overrideClosed && Self.range(overrideStart, overrideEnd) == nil))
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
