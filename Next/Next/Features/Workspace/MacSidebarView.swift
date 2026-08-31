#if os(macOS)
import SwiftUI

@MainActor
struct MacSidebarView: View {
    private enum SidebarSelection: Hashable {
        case tab(WorkspaceTab)
        case project(String)
    }

    @ObservedObject var workspaceStore: WorkspaceStore
    @Binding var selectedTab: WorkspaceTab
    @State private var sidebarSelection: SidebarSelection? = .tab(.todo)
    @State private var searchText = ""
    @State private var isSearchPresented = false

    init(workspaceStore: WorkspaceStore, selectedTab: Binding<WorkspaceTab>) {
        self.workspaceStore = workspaceStore
        self._selectedTab = selectedTab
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

            Section {
                Link(destination: URL(string: "https://form.typeform.com/to/X2cU7AYA")!) {
                    Label("Found a bug?", systemImage: "ladybug")
                        .font(.editorialSans(13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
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
            sidebarSelection = .tab(selectedTab)
        }
        .onChange(of: sidebarSelection) { _, selection in
            guard case let .tab(tab) = selection else { return }
            selectedTab = tab
        }
        .onChange(of: selectedTab) { _, tab in
            guard sidebarSelection != .tab(tab) else { return }
            sidebarSelection = .tab(tab)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macFocusSearch)) { _ in
            isSearchPresented = true
        }
    }
}
#endif
