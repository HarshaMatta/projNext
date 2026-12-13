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
    public static func makeSnapshot(
        from snapshot: RepositorySnapshot,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        guard let today = try? PlanningDay(containing: now, timeZone: calendar.timeZone),
              let tomorrow = try? PlanningDay(containing: today.interval.end, timeZone: calendar.timeZone)
        else { return .empty }

        let categories = snapshot.projectProjections.map {
            SnapshotCategorySource(id: $0.id.rawValue, name: $0.content.title, paletteIdentifier: $0.content.palette)
        }
        let tasks = snapshot.taskProjections
        let sessions = Dictionary(grouping: snapshot.scheduleProjection.sessions, by: \.taskId)
        // A task contributes once to counts and Today, regardless of its number of bookings.
        let sources = tasks.map { task in
            SnapshotTaskSource(id: task.id.rawValue, title: task.content.title,
                categoryID: task.content.projectId?.rawValue ?? "general",
                scheduledDate: today.includes(task, sessions: sessions[task.id] ?? []) ? today.date.rawValue : nil,
                startMinute: nil, endMinute: nil, isComplete: task.content.status == .completed)
        }
        let summary = WidgetSnapshotBuilder().makeSnapshot(categories: categories, tasks: sources,
            now: now, calendar: today.calendar)
        let deadlines = Dictionary(uniqueKeysWithValues: tasks.compactMap { task -> (String, Date)? in
            switch task.content.due {
            case .date(let date):
                guard let day = try? PlanningDay(date, timeZone: calendar.timeZone) else { return nil }
                return (task.id.rawValue, day.interval.start)
            case .instant(let instant): return (task.id.rawValue, instant.date)
            case nil: return nil
            }
        })
        let todayTasks = summary.todayTasks.map {
            WidgetTask(id: $0.id, title: $0.title, categoryID: $0.categoryID,
                       isComplete: $0.isComplete, dueDate: deadlines[$0.id])
        }

        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.content) })
        var blocks: [WidgetScheduleBlock] = []
        for day in [today, tomorrow] {
            // Unresolved legacy times remain visible in Today without inventing an instant.
            let slices = sessions.values.joined().compactMap { session -> (SessionProjection, DateInterval)? in
                guard case let .resolved(start, end, _) = session.timing,
                      let portion = day.interval.intersection(with: DateInterval(start: start.date, end: end.date)),
                      portion.duration > 0 else { return nil }
                return (session, portion)
            }
            let total = slices.reduce(0) { $0 + $1.1.duration }
            for (session, portion) in slices {
                guard let task = byID[session.taskId] else { continue }
                let id = portion.start == day.interval.start && day.date == tomorrow.date
                    ? "\(session.id.rawValue)/\(day.date.rawValue)" : session.id.rawValue
                blocks.append(WidgetScheduleBlock(id: id, title: task.title,
                    categoryID: task.projectId?.rawValue ?? "general", dayIdentifier: day.date.rawValue,
                    startTime: portion.start, endTime: portion.end,
                    stripFraction: portion.duration / total, isComplete: task.status == .completed))
            }
        }
        blocks.sort { $0.startTime == $1.startTime ? $0.id < $1.id : $0.startTime < $1.startTime }
        return WidgetSnapshot(generatedAt: now, categories: summary.categories, todayTasks: todayTasks,
                              scheduleBlocks: blocks, completionRing: summary.completionRing)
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
