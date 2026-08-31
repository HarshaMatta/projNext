import SwiftUI

struct ContentHeader<Controls: View>: View {
    let title: String
    @ViewBuilder var controls: () -> Controls

    init(title: String, @ViewBuilder controls: @escaping () -> Controls = { EmptyView() }) {
        self.title = title
        self.controls = controls
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.literarySerif(34, weight: .semibold))
                .foregroundStyle(Color.inkPrimary)

            HStack(spacing: 10) {
                controls()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }
}
