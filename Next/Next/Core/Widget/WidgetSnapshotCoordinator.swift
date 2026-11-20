import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

@MainActor
protocol WidgetSnapshotCoordinating: AnyObject {
    func refresh(state: any WorkspaceStateApplying)
    func refresh(from snapshot: RepositorySnapshot, scope: WidgetAccountScope?)
}

public struct RepositoryWidgetSnapshotProjector: Sendable {
    public static func project(
        snapshot: RepositorySnapshot,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> (categories: [SnapshotCategorySource], tasks: [SnapshotTaskSource]) {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        var categories: [SnapshotCategorySource] = []
        categories.append(SnapshotCategorySource(id: "general", name: "Inbox", paletteIdentifier: nil))
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                categories.append(SnapshotCategorySource(
                    id: entity.id.rawValue,
                    name: content.title,
                    paletteIdentifier: content.palette
                ))
            }
        }

        var sessionsByTask: [DomainID: [SessionProjection]] = [:]
        for session in snapshot.scheduleProjection.sessions {
            sessionsByTask[session.taskId, default: []].append(session)
        }

        var taskSources: [SnapshotTaskSource] = []
        for task in snapshot.taskProjections {
            let categoryID = task.content.projectId?.rawValue ?? "general"
            let isComplete = task.content.status == .completed

            var scheduledDate: String?
            var startMinute: Int?
            var endMinute: Int?

            if let due = task.content.due {
                switch due {
                case let .date(d):
                    scheduledDate = d.rawValue
                case let .instant(inst):
                    scheduledDate = formatter.string(from: inst.date)
                }
            }

            if let sessions = sessionsByTask[task.id], let firstSession = sessions.first {
                switch firstSession.timing {
                case let .legacyLocalUnresolved(localDate, sMin, eMin, _):
                    scheduledDate = localDate.rawValue
                    startMinute = Int(sMin)
                    endMinute = Int(eMin)
                case let .resolved(startAt, endAt, timeZoneId):
                    let tz = TimeZone(identifier: timeZoneId) ?? calendar.timeZone
                    var tzCalendar = calendar
                    tzCalendar.timeZone = tz
                    var tzFormatter = formatter
                    tzFormatter.timeZone = tz

                    scheduledDate = tzFormatter.string(from: startAt.date)
                    let startComps = tzCalendar.dateComponents([.hour, .minute], from: startAt.date)
                    let endComps = tzCalendar.dateComponents([.hour, .minute], from: endAt.date)
                    startMinute = (startComps.hour ?? 0) * 60 + (startComps.minute ?? 0)
                    endMinute = (endComps.hour ?? 0) * 60 + (endComps.minute ?? 0)
                }
            }

            taskSources.append(SnapshotTaskSource(
                id: task.id.rawValue,
                title: task.content.title,
                categoryID: categoryID,
                scheduledDate: scheduledDate,
                startMinute: startMinute,
                endMinute: endMinute,
                isComplete: isComplete
            ))
        }

        return (categories, taskSources)
    }

    public static func makeSnapshot(
        from snapshot: RepositorySnapshot,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        let (categories, tasks) = project(snapshot: snapshot, now: now, calendar: calendar)
        return WidgetSnapshotBuilder().makeSnapshot(
            categories: categories,
            tasks: tasks,
            now: now,
            calendar: calendar
        )
    }
}

@MainActor
final class AppWidgetSnapshotCoordinator: WidgetSnapshotCoordinating {
    static let shared = AppWidgetSnapshotCoordinator()

    private let builder: WidgetSnapshotBuilder
    private let store: WidgetSnapshotStore

    init(
        builder: WidgetSnapshotBuilder = WidgetSnapshotBuilder(),
        store: WidgetSnapshotStore? = nil
    ) {
        self.builder = builder
        self.store = store ?? (AppRuntimeEnvironment.isHostedUnitTest
            ? WidgetSnapshotStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("Next-hosted-widget-\(UUID().uuidString).json"))
            : WidgetSnapshotStore())
    }

    func refresh(state: any WorkspaceStateApplying) {
        let previous = try? store.read()
        let categories = categorySources(state: state)
        let tasks = state.currentTasks.map(taskSource)
        let next = builder.makeSnapshot(categories: categories, tasks: tasks)

        do {
            try store.write(next)
        } catch {
            print("Unable to write widget snapshot: \(error)")
            return
        }

        guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
        affectedKinds(previous: previous, next: next).forEach {
            WidgetCenter.shared.reloadTimelines(ofKind: $0.rawValue)
        }
    }

    func refresh(from snapshot: RepositorySnapshot, scope: WidgetAccountScope?) {
        guard let scope, scope.subject == snapshot.binding.subject,
              scope.workspaceId == snapshot.binding.workspaceId.rawValue,
              scope == WidgetAccountScope.current(in: UserDefaults(suiteName: WidgetSnapshotStore.defaultAppGroupIdentifier) ?? .standard) else { return }
        let previous = try? store.read()
        let next = RepositoryWidgetSnapshotProjector.makeSnapshot(from: snapshot)

        do {
            try store.write(next, scope: scope)
        } catch {
            print("Unable to write widget snapshot: \(error)")
            return
        }

        guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
        affectedKinds(previous: previous, next: next).forEach {
            WidgetCenter.shared.reloadTimelines(ofKind: $0.rawValue)
        }
    }

    nonisolated static func refreshWidgets(
        from repository: any TaskRepository,
        expectedScope: WidgetAccountScope?,
        store: WidgetSnapshotStore = WidgetSnapshotStore(),
        accountStore: ActiveBindingStore = .shared
    ) async {
        guard let expectedScope, expectedScope.generation == accountStore.generation,
              let binding = try? accountStore.activeBinding(), binding.subject == expectedScope.subject,
              binding.workspaceId.rawValue == expectedScope.workspaceId else { return }
        guard let snapshot = try? await repository.snapshot() else { return }
        await MainActor.run {
            guard expectedScope.generation == accountStore.generation,
                  expectedScope.subject == snapshot.binding.subject,
                  expectedScope.workspaceId == snapshot.binding.workspaceId.rawValue,
                  (try? accountStore.activeBinding()) == snapshot.binding else { return }
            let next = RepositoryWidgetSnapshotProjector.makeSnapshot(from: snapshot)
            try? store.write(next, scope: expectedScope)
            guard !AppRuntimeEnvironment.isHostedUnitTest else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func categorySources(state: any WorkspaceStateApplying) -> [SnapshotCategorySource] {
        var titles = state.currentTaskRoutes.map(\.title)
        titles.append(contentsOf: state.currentTasks.map(\.projectTitle))
        titles.append("General")
        var seen = Set<String>()
        return titles.compactMap { title in
            let id = WidgetCategoryID.make(from: title)
            guard seen.insert(id).inserted else { return nil }
            let displayName = id == "general" ? "Inbox" : title
            return SnapshotCategorySource(
                id: id,
                name: displayName,
                paletteIdentifier: ProjectAccentCatalog.shared.palette(for: title).rawValue
            )
        }
    }

    private func taskSource(_ task: TaskItem) -> SnapshotTaskSource {
        SnapshotTaskSource(
            id: task.stableID ?? task.id,
            title: task.displayDescription,
            categoryID: WidgetCategoryID.make(from: task.projectTitle),
            scheduledDate: task.scheduledDate,
            startMinute: task.scheduledTimeBlock.map {
                ($0.startHour * 60) + $0.startMinute
            },
            endMinute: task.scheduledTimeBlock.map {
                ($0.endHour * 60) + $0.endMinute
            },
            isComplete: task.isCompleted
        )
    }

    private func affectedKinds(previous: WidgetSnapshot?, next: WidgetSnapshot) -> Set<WidgetKind> {
        guard let previous else { return Set(WidgetKind.allCases) }
        var kinds = Set<WidgetKind>()
        if previous.todayTasks != next.todayTasks {
            kinds.insert(.today)
            kinds.insert(.todayGlance)
        }
        if previous.categories != next.categories {
            kinds.insert(.today)
            kinds.insert(.todayGlance)
            kinds.insert(.quickCapture)
        }
        if previous.scheduleBlocks != next.scheduleBlocks {
            kinds.insert(.upNext)
            kinds.insert(.todayGlance)
            kinds.insert(.nextEventLockScreen)
        }
        if previous.completionRing != next.completionRing {
            kinds.insert(.taskProgressLockScreen)
        }
        return kinds
    }
}
