import SwiftUI

struct PaperCheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    if configuration.isOn {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.accentColor)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.white)
                    } else {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Color.inkMuted.opacity(0.4), lineWidth: 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.surfaceEditor)
                            )
                    }
                }
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())

                configuration.label
            }
        }
        .buttonStyle(.plain)
    }
}

extension ToggleStyle where Self == PaperCheckboxToggleStyle {
    static var paperCheckbox: PaperCheckboxToggleStyle {
        PaperCheckboxToggleStyle()
    }
}
