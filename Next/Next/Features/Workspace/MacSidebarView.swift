#if os(macOS)
import SwiftUI

@MainActor
struct MacSidebarView: View {
    private enum SidebarSelection: Hashable {
        case tab(WorkspaceTab)
        case project(String)
    }

    @ObservedObject var workspaceStore: WorkspaceStore
    @State private var localSelectedTab: WorkspaceTab = .todo
    @State private var sidebarSelection: SidebarSelection? = .tab(.todo)
    @State private var searchText = ""
    @State private var isSearchPresented = false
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

    private var projectTitles: [String] {
        ["General"] + workspaceStore.projectRoutes
            .map(\.title)
            .filter { $0 != "General" }
    }

    private var filteredProjectTitles: [String] {
        guard !searchText.isEmpty else { return projectTitles }
        return projectTitles.filter {
            $0.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List(selection: $sidebarSelection) {
            Section("Shortcuts") {
                ForEach(WorkspaceTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon)
                        .tag(SidebarSelection.tab(tab))
                }
            }

            Section("Projects") {
                if filteredProjectTitles.isEmpty {
                    Text("No matching projects")
                } else {
                    ForEach(filteredProjectTitles, id: \.self) { projectTitle in
                        Label(
                            projectTitle,
                            systemImage: projectTitle == "General" ? "tray.full" : "number"
                        )
                        .tag(SidebarSelection.project(projectTitle))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .tint(Color.selectionAccent)
        .searchable(
            text: $searchText,
            isPresented: $isSearchPresented,
            placement: .sidebar,
            prompt: "Search projects"
        )
        .onAppear {
            sidebarSelection = .tab(activeTabBinding.wrappedValue)
        }
        .onChange(of: sidebarSelection) { _, selection in
            guard case let .tab(tab) = selection else { return }
            activeTabBinding.wrappedValue = tab
        }
        .onChange(of: activeTabBinding.wrappedValue) { _, tab in
            guard sidebarSelection != .tab(tab) else { return }
            sidebarSelection = .tab(tab)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macFocusSearch)) { _ in
            isSearchPresented = true
        }
    }
}
#endif
