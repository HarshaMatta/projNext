import SwiftUI

struct FloatingPaperDock: View {
    @Binding var activeTab: WorkspaceTab
    @Environment(\.accessibilityDifferentiateWithoutColor) private var showBorders

    var body: some View {
        HStack(spacing: 8) {
            ForEach(WorkspaceTab.allCases) { tab in
                Button {
                    activeTab = tab
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 16, weight: .semibold))

                        Text(tab.title)
                            .font(.editorialSans(11, weight: .medium))
                    }
                    .foregroundStyle(Color.inkPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .paperSurface(
                        fill: activeTab == tab ? Color.surfaceSuccess : Color.surfaceMuted,
                        stroke: activeTab == tab || showBorders ? PaperTheme.emphasisLine : PaperTheme.softLine
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(activeTab == tab ? .isSelected : [])
            }
        }
        .padding(10)
        .paperSurface(fill: Color.surfaceOverlay, stroke: PaperTheme.emphasisLine, shadow: true)
    }
}
