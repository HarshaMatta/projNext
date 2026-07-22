import SwiftUI

struct FloatingPaperDock: View {
    @Binding var activeTab: WorkspaceTab

    var body: some View {
        GlitchFreeDock(activeTab: $activeTab)
    }
}
