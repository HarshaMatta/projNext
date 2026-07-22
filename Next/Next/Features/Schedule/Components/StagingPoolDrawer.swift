import SwiftUI

struct StagingPoolDrawer: View {
    let groups: [StagingTaskGroup]
    @State private var selectedGroupHeader = ""

    private var tasks: [TaskItem] {
        guard !selectedGroupHeader.isEmpty else {
            return groups.flatMap(\.tasks)
        }

        return groups.first(where: { $0.header == selectedGroupHeader })?.tasks ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if groups.count > 1 {
                HStack {
                    Text("Show unscheduled")
                        .font(.editorialSans(13, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)

                    Spacer()

                    Picker("Unscheduled day", selection: $selectedGroupHeader) {
                        Text("All days").tag("")
                        ForEach(groups) { group in
                            Text(group.header).tag(group.header)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .accessibilityLabel("Unscheduled day")
                    .accessibilityHint("Filters this list independently of the calendar's visible-day control.")
                }
            }

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(tasks) { task in
                        StagingTaskTile(task: task)
                    }

                    if tasks.isEmpty {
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
