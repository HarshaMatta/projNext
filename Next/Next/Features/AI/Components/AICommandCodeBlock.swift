import SwiftUI

struct AICommandCodeBlock: View {
    let command: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Verified with:")
                .font(.editorialSans(12, weight: .medium))
                .foregroundStyle(Color.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: command)
                    .font(.organicMono(11))
                    .foregroundStyle(Color.inkPrimary)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .background(Color.surfaceEditor)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(PaperTheme.softLine, lineWidth: 0.5)
            )
        }
    }
}
