import SwiftUI

struct LocationThemeCarouselPicker: View {
    @EnvironmentObject private var appearanceController: AppearanceController
    @State private var selectedTheme: LocationTheme = .cupertino

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Environment / Location Theme")
                .font(.literarySerif(21, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(LocationTheme.allCases) { theme in
                        themePreviewCard(theme)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
            }

            HStack(spacing: 12) {
                let isCurrent = selectedTheme == appearanceController.locationTheme
                Text(isCurrent
                    ? "This theme is active."
                    : "Apply \(selectedTheme.displayName) to refresh the workspace.")
                    .font(.editorialSans(13))
                    .foregroundStyle(Color.inkSecondary)

                Spacer(minLength: 0)

                Button {
                    appearanceController.applyLocationTheme(selectedTheme)
                } label: {
                    Label("Apply Theme", systemImage: "arrow.clockwise")
                        .font(.editorialSans(13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(isCurrent ? Color.surfaceMuted : selectedTheme.palette.accent, in: Capsule())
                        .foregroundStyle(isCurrent ? Color.inkMuted : .white)
                }
                .buttonStyle(.plain)
                .disabled(isCurrent)
                .accessibilityHint("Refreshes the workspace using the selected color theme")
            }
        }
        .onAppear {
            selectedTheme = appearanceController.locationTheme
        }
        .onChange(of: appearanceController.locationTheme) { _, theme in
            selectedTheme = theme
        }
    }

    private func themePreviewCard(_ theme: LocationTheme) -> some View {
        let isSelected = selectedTheme == theme
        let palette = theme.palette

        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                selectedTheme = theme
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                // Header: Title & Checkmark
                HStack {
                    Text(theme.displayName)
                        .font(.editorialSans(14, weight: .bold))
                        .foregroundStyle(palette.ink)

                    Spacer(minLength: 8)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : palette.ink.opacity(0.3))
                }

                Text(theme.tagline)
                    .font(.editorialSans(11))
                    .foregroundStyle(palette.ink.opacity(0.7))
                    .lineLimit(1)

                // Mini Preview Paper Surface
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 8, height: 8)

                        Text("Sample Workspace Card")
                            .font(.editorialSans(10, weight: .semibold))
                            .foregroundStyle(palette.ink)

                        Spacer()
                    }

                    // 6-Slot Project Color Swatches
                    HStack(spacing: 4) {
                        ForEach(palette.projectColors) { projColor in
                            Circle()
                                .fill(projColor.color)
                                .frame(width: 14, height: 14)
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(10)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(palette.ink.opacity(0.12), lineWidth: 0.5)
                }
            }
            .padding(12)
            .frame(width: 220)
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? palette.accent : palette.ink.opacity(0.15), lineWidth: isSelected ? 2 : 0.5)
            }
            .shadow(color: isSelected ? palette.accent.opacity(0.2) : Color.black.opacity(0.04), radius: isSelected ? 6 : 2, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.displayName) theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
