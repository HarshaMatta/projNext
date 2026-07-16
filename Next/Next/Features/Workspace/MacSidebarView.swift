#if os(macOS)
import SwiftUI

@MainActor
struct MacSidebarView: View {
    @ObservedObject var workspaceStore: WorkspaceStore
    @State private var localSelectedTab: WorkspaceTab = .todo
    var selectedTabBinding: Binding<WorkspaceTab>? = nil

    init(store: WorkspaceStore) {
        self.workspaceStore = store
        self.selectedTabBinding = nil
    }

    init(workspaceStore: WorkspaceStore, selectedTab: Binding<WorkspaceTab>) {
        self.workspaceStore = workspaceStore
        self.selectedTabBinding = selectedTab
    }

    private var activeTabBinding: Binding<WorkspaceTab> {
        selectedTabBinding ?? Binding(
            get: { localSelectedTab },
            set: { localSelectedTab = $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("VAULT NAVIGATOR")
                    .font(.organicMono(10, weight: .bold))
                    .foregroundStyle(Color.inkMuted)

                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(Color.matcha)
                    if let rootURL = workspaceStore.currentRootFolderURL {
                        Text(rootURL.lastPathComponent)
                            .font(.editorialSans(13, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .lineLimit(1)
                    } else {
                        Text("No Vault Linked")
                            .font(.editorialSans(13))
                            .foregroundStyle(Color.inkSecondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .paperSurface(fill: Color.surface, stroke: PaperTheme.line, shadow: true)
            }
            .padding(12)

            List {
                Section(header: Text("SHORTCUTS").font(.organicMono(10, weight: .bold)).foregroundStyle(Color.inkMuted)) {
                    ForEach(WorkspaceTab.allCases) { tab in
                        Button(action: {
                            activeTabBinding.wrappedValue = tab
                        }) {
                            HStack {
                                Image(systemName: tab.icon)
                                    .frame(width: 20)
                                Text(tab.title)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .font(.editorialSans(13, weight: activeTabBinding.wrappedValue == tab ? .semibold : .medium))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        .paperSurface(
                            fill: activeTabBinding.wrappedValue == tab ? Color.surfaceSuccess : Color.surfaceMuted,
                            stroke: activeTabBinding.wrappedValue == tab ? PaperTheme.emphasisLine : PaperTheme.softLine,
                            shadow: activeTabBinding.wrappedValue == tab
                        )
                        .listRowBackground(Color.clear)
                    }
                }

                Section(header: Text("ACTIVE PROJECTS").font(.organicMono(10, weight: .bold)).foregroundStyle(Color.inkMuted)) {
                    if workspaceStore.projectRoutes.isEmpty {
                        Text("No projects")
                            .font(.editorialSans(12))
                            .foregroundStyle(Color.inkMuted)
                            .padding(.leading, 8)
                    } else {
                        ForEach(workspaceStore.projectRoutes, id: \.self) { route in
                            HStack {
                                Image(systemName: "number")
                                    .foregroundStyle(Color.inkMuted)
                                Text(route.title)
                                    .font(.editorialSans(13))
                                    .foregroundStyle(Color.inkPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 8)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .background(Color.canvas)
    }
}
#endif
