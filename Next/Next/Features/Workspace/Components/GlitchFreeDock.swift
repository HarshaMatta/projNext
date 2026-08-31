import SwiftUI

/// A workspace-tab dock whose indicator and active target share a matched-geometry namespace.
struct GlitchFreeDock: View {
    @Binding var activeTab: WorkspaceTab
    @Namespace private var dockNamespace

    @Environment(\.accessibilityDifferentiateWithoutColor) private var showBorders
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let spacing: CGFloat = 8
    private let inset: CGFloat = 10
    private let tabs: [WorkspaceTab] = [.todo, .dashboard, .schedule, .ai]

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(tabs) { tab in
                Button {
                    HapticFeedbackEngine.shared.timelineSnap(intensity: 0.35, sharpness: 0.3)
                    PaperMotion.perform(PaperMotion.interactive, reduceMotion: reduceMotion) {
                        activeTab = tab
                    }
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
                    .background {
                        if activeTab == tab {
                            // The active button is the source target for this tab's indicator geometry.
                            Color.clear
                                .matchedGeometryEffect(id: tab, in: dockNamespace, isSource: true)
                        }
                    }
                }
                .buttonStyle(.plain)
                .minimumTouchTarget()
                .accessibilityAddTraits(activeTab == tab ? .isSelected : [])
            }
        }
        .padding(inset)
        .background {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    let indicatorWidth = max(
                        0,
                        (proxy.size.width - (inset * 2) - (spacing * CGFloat(max(tabs.count - 1, 0)))) / CGFloat(max(tabs.count, 1))
                    )
                    let selectedIndex = CGFloat(tabs.firstIndex(of: activeTab) ?? 0)
                    let indicatorOffset = inset + (selectedIndex * (indicatorWidth + spacing))

                    // Keep this effect before frame/offset modifiers: reversing that order can clip
                    // the capsule or leave a transient duplicate during the matched-geometry handoff.
                    Capsule(style: .continuous)
                        .fill(Color.selectionAccent)
                        .matchedGeometryEffect(id: activeTab, in: dockNamespace, isSource: false)
                        .frame(width: indicatorWidth, height: max(proxy.size.height - (inset * 2), 0))
                        .offset(x: indicatorOffset, y: inset)
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous)
                .stroke(showBorders ? PaperTheme.emphasisLine : PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous))
        .paperSurface(fill: Color.surfaceOverlay, stroke: Color.clear, shadow: true)
    }
}
