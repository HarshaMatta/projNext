import SwiftUI
import UserNotifications
import CryptoKit
import NextDomain

@MainActor
struct WorkspaceReminderSettings {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ binding: WorkspaceBinding) -> String {
        "next.workspace.reminders." + binding.subject.uuidString + "." + binding.workspaceId.rawValue
    }

    func preferences(for binding: WorkspaceBinding) -> WorkspaceReminderPreferences? {
        defaults.data(forKey: key(binding)).flatMap { try? JSONDecoder().decode(WorkspaceReminderPreferences.self, from: $0) }
    }

    func save(_ preferences: WorkspaceReminderPreferences, for binding: WorkspaceBinding) {
        if let bytes = try? JSONEncoder().encode(preferences) { defaults.set(bytes, forKey: key(binding)) }
    }
}

@MainActor
struct ReminderDelivery {
    var allowed: () async -> Bool
    var pending: () async -> [String: DateComponents]
    var remove: ([String]) -> Void
    var delivered: () async -> [String]
    var removeDelivered: ([String]) -> Void
    var schedule: (String, String, DateComponents) async throws -> Void

    static func system() -> Self {
        let center = UNUserNotificationCenter.current()
        return Self(allowed: { await center.notificationSettings().authorizationStatus.schedulesReminders },
                    pending: {
                        let requests = await center.pendingNotificationRequests().compactMap { request -> (String, DateComponents)? in
                            guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return nil }
                            return (request.identifier, trigger.dateComponents)
                        }
                        return Dictionary(uniqueKeysWithValues: requests)
                    },
                    remove: center.removePendingNotificationRequests(withIdentifiers:),
                    delivered: { await center.deliveredNotifications().map(\.request.identifier) },
                    removeDelivered: center.removeDeliveredNotifications(withIdentifiers:),
                    schedule: { id, body, parts in
                        let content = UNMutableNotificationContent()
                        content.title = "Next"
                        content.body = body
                        content.sound = .default
                        try await center.add(UNNotificationRequest(identifier: id, content: content,
                            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                    })
    }
}

@MainActor
final class AccountNotificationScheduler {
    static let shared = AccountNotificationScheduler(delivery: .system())
    private static let prefix = "next-account-reminder."
    private let delivery: ReminderDelivery
    private let preferences: @MainActor (WorkspaceBinding) -> WorkspaceReminderPreferences?
    private let now: () -> Date
    private let zone: @MainActor (WorkspaceBinding) -> TimeZone
    private var generation = UUID()
    private var operation: Task<Void, Never>?

    init(delivery: ReminderDelivery,
         preferences: @escaping @MainActor (WorkspaceBinding) -> WorkspaceReminderPreferences? = { WorkspaceReminderSettings().preferences(for: $0) },
         now: @escaping () -> Date = Date.init,
         zone: @escaping @MainActor (WorkspaceBinding) -> TimeZone = { WorkspacePlanningStore().preferences(for: $0).timeZone() }) {
        self.delivery = delivery
        self.preferences = preferences
        self.now = now
        self.zone = zone
    }

    func reconcile(_ snapshot: RepositorySnapshot?) async {
        let attempt = UUID()
        generation = attempt
        let previous = operation
        let next = Task {
            await previous?.value
            guard attempt == self.generation else { return }
            await self.apply(snapshot, attempt: attempt)
        }
        operation = next
        await next.value
        if generation == attempt { operation = nil }
    }

    private func apply(_ snapshot: RepositorySnapshot?, attempt: UUID) async {
        let pending = await delivery.pending().filter { $0.key.hasPrefix(Self.prefix) }
        let authorized = snapshot == nil ? false : await delivery.allowed()
        guard generation == attempt else { return }
        guard let snapshot, authorized, let preferences = preferences(snapshot.binding), preferences.enabled else {
            delivery.remove(Array(pending.keys))
            let delivered = await delivery.delivered().filter { $0.hasPrefix(Self.prefix) }
            guard generation == attempt else { return }
            delivery.removeDelivered(delivered)
            return
        }
        let reminders = WorkspaceReminder.reminders(snapshot: snapshot, preferences: preferences, now: now(), zone: zone(snapshot.binding))
        let expected = Set(reminders.map { Self.id($0, binding: snapshot.binding) })
        delivery.remove(pending.keys.filter { !expected.contains($0) })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        for reminder in reminders {
            guard generation == attempt else { return }
            let id = Self.id(reminder, binding: snapshot.binding)
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.fireAt)
            parts.calendar = calendar
            parts.timeZone = .gmt
            if pending[id] == parts { continue }
            let body: String
            switch reminder.kind {
            case .deadline: body = "A ticket is due."
            case .session: body = "A work session is starting."
            case .morning: body = "Review Today and make a plan."
            case .checkIn: body = "Did your work session happen? Open Next to review it."
            }
            do { try await delivery.schedule(id, body, parts) }
            catch { continue } // Leave other reminders intact and retry on the next reconciliation.
        }
    }

    private static func id(_ reminder: WorkspaceReminder, binding: WorkspaceBinding) -> String {
        let seed = [binding.subject.uuidString, binding.workspaceId.rawValue, reminder.key].joined(separator: "|")
        let digest = SHA256.hash(data: Data(seed.utf8)).map { String(format: "%02x", $0) }.joined()
        return prefix + digest
    }
}

struct WorkspaceNotificationSettings: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: RepositorySnapshot
    let onboarding: Bool
    let save: (WorkspaceReminderPreferences) async -> Bool
    @State private var preferences: WorkspaceReminderPreferences
    @State private var denied = false
    @State private var saving = false

    init(snapshot: RepositorySnapshot, onboarding: Bool, save: @escaping (WorkspaceReminderPreferences) async -> Bool) {
        self.snapshot = snapshot
        self.onboarding = onboarding
        self.save = save
        _preferences = State(initialValue: WorkspaceReminderSettings().preferences(for: snapshot.binding) ?? .init())
    }

    var body: some View {
        Form {
            if onboarding {
                Section {
                    Text("Welcome to Next").font(.title2.bold())
                    Text("Use Today to see what needs your attention. Capture a ticket in Lists and give it time in Week.")
                }
            }
            Section("Notifications on this device") {
                Toggle("Deadlines", isOn: $preferences.deadlines)
                Toggle("Work sessions", isOn: $preferences.sessions)
                Toggle("Morning planning at 8 am", isOn: $preferences.mornings)
                Toggle("Check in after work sessions", isOn: $preferences.missedSessions)
                Text("Alerts use your planning time zone and keep ticket titles out of the notification.")
                    .font(.caption).foregroundStyle(.secondary)
                if denied { Text("Notifications are off in System Settings. You can allow them there later.").foregroundStyle(.orange) }
            }
            HStack {
                if onboarding {
                    Button("Skip for now") { submit(.init(), requestPermission: false) }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(onboarding ? "Continue" : "Save") { submit(preferences, requestPermission: true) }
                    .keyboardShortcut(.defaultAction)
            }.disabled(saving)
        }
        .formStyle(.grouped)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 330)
        #endif
        .interactiveDismissDisabled(onboarding || saving)
        .task {
            denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        }
    }

    private func submit(_ chosen: WorkspaceReminderPreferences, requestPermission: Bool) {
        saving = true
        Task {
            defer { saving = false }
            var allowed = true
            if chosen.enabled && requestPermission {
                let center = UNUserNotificationCenter.current()
                let state = await center.notificationSettings().authorizationStatus
                if state == .notDetermined {
                    allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) == true
                } else { allowed = state.schedulesReminders }
            }
            let alreadyShown = denied
            denied = !allowed
            if await save(chosen), allowed || alreadyShown || !requestPermission { dismiss() }
        }
    }
}

private extension UNAuthorizationStatus {
    var schedulesReminders: Bool {
        #if os(iOS)
        if self == .ephemeral { return true }
        #endif
        return self == .authorized || self == .provisional
    }
}
