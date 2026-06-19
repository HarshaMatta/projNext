import SwiftUI

struct TransientBannerView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.editorialSans(14, weight: .semibold))
            .foregroundStyle(Color.inkPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .paperSurface(fill: Color.surfaceElevated, stroke: PaperTheme.emphasisLine, shadow: true)
            .padding(.horizontal, 20)
    }
}
