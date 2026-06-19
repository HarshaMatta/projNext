import SwiftUI

struct StagingPoolDrawer: View {
    let groups: [StagingTaskGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.header)
                                .font(.organicMono(12, weight: .semibold))
                                .foregroundStyle(Color.inkPrimary)

                            ForEach(group.tasks) { task in
                                StagingTaskTile(task: task)
                            }
                        }
                    }

                    if groups.isEmpty {
                        Text("No schedulable tasks are available right now.")
                            .font(.editorialSans(14))
                            .foregroundStyle(Color.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .paperSurface()
                    }
                }
                .padding(.bottom, 34)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}

private struct StagingTaskTile: View {
    let task: TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(task.projectTitle)
                .font(.organicMono(10, weight: .medium))
                .foregroundStyle(Color.inkMuted)

            Text(task.displayDescription)
                .font(.editorialSans(15, weight: .medium))
                .foregroundStyle(Color.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .paperSurface()
        .draggable(task.id) {
            Text(task.displayDescription)
                .font(.editorialSans(14, weight: .medium))
                .foregroundStyle(Color.inkPrimary)
                .padding(12)
                .paperSurface()
        }
    }
}
