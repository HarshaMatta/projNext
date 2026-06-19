import SwiftUI

struct WorkspaceHeader<TrailingContent: View>: View {
    let title: String
    let detail: String?
    private let trailingContent: TrailingContent

    init(
        title: String,
        detail: String? = nil,
        @ViewBuilder trailingContent: () -> TrailingContent
    ) {
        self.title = title
        self.detail = detail
        self.trailingContent = trailingContent()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.literarySerif(30, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.editorialSans(15))
                        .foregroundStyle(Color.inkSecondary)
                }
            }

            Spacer(minLength: 12)

            trailingContent
        }
    }
}

extension WorkspaceHeader where TrailingContent == EmptyView {
    init(title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) {
            EmptyView()
        }
    }
}
