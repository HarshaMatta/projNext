import Foundation
import NextCore
import WidgetKit

@MainActor
protocol WidgetSnapshotCoordinating: AnyObject {
    func refresh(state: any WorkspaceStateApplying)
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
