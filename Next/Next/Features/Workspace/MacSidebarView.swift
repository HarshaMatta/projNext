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
            // Vault Navigator section
            VStack(alignment: .leading, spacing: 6) {
                Text("VAULT NAVIGATOR")
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundColor(.secondary)

                HStack {
                    Image(systemName: "folder.fill")
                        .foregroundColor(.accentColor)
                    if let rootURL = workspaceStore.currentRootFolderURL {
                        Text(rootURL.lastPathComponent)
                            .font(.body)
                            .lineLimit(1)
                    } else {
                        Text("No Vault Linked")
                            .font(.body)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding()

            Divider()

            // Shortcuts to Tabs
            List {
                Section(header: Text("SHORTCUTS").font(.caption).bold()) {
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
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .background(activeTabBinding.wrappedValue == tab ? Color.pressedCotton : Color.clear)
                        .cornerRadius(6)
                    }
                }

                // Active Project List
                Section(header: Text("ACTIVE PROJECTS").font(.caption).bold()) {
                    if workspaceStore.projectRoutes.isEmpty {
                        Text("No projects")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .padding(.leading, 8)
                    } else {
                        ForEach(workspaceStore.projectRoutes, id: \.self) { route in
                            HStack {
                                Image(systemName: "number")
                                    .foregroundColor(.secondary)
                                Text(route.title)
                                    .font(.body)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 8)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }
}
#endif
