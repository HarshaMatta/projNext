import SwiftUI

struct ProjectPalettePicker: View {
    let projectTitle: String
    let selectedPalette: ProjectPalette
    let selectPalette: (ProjectPalette) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Project Color")
                .font(.organicMono(11, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .textCase(.uppercase)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(ProjectPalette.allCases.filter { $0 != .none }, id: \.self) { palette in
                        let paletteColor = PaperTheme.color(for: palette, isLight: colorScheme != .dark)

                        Button {
                            selectPalette(palette)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(paletteColor)
                                    .frame(width: 36, height: 36)

                                if selectedPalette == palette {
                                    Circle()
                                    .stroke(Color.selectionAccent, lineWidth: 2)
                                        .frame(width: 44, height: 44)
                                }
                            }
                            .padding(4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Use \(palette.rawValue) for \(projectTitle)")
                        .accessibilityAddTraits(selectedPalette == palette ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }
}
