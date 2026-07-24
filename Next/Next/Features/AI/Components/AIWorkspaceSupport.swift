import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum AIWorkspaceLayout {
    static let defaultBottomPadding: CGFloat = 10
    static let minimumSidebarWidth: CGFloat = 280
    static let maximumSidebarWidth: CGFloat = 420
    static let headerButtonSize: CGFloat = 44
    static let bottomAnchorID = "ai-conversation-bottom-anchor"
    /// Clears the safe-area composer so the final proposal card remains fully scrollable.
    static let composerClearance: CGFloat = 96
    /// Keeps the floating jump control visually separated from the composer container.
    static let jumpButtonBottomPadding: CGFloat = 16
    static let verificationCommand = "xcodebuild -project Next.xcodeproj -scheme Next -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/next-derived CODE_SIGNING_ALLOWED=NO build"
}

nonisolated struct ChatSession: Identifiable {
    let id: UUID
    let title: String
    let preview: String
    let relativeTimestamp: String

    init(conversation: Conversation) {
        id = conversation.id
        title = conversation.title
        preview = conversation.messages.last?.text ?? ""
        relativeTimestamp = conversation.updatedAt.relativeTimestampLabel
    }
}

#if os(iOS)
enum AIWorkspaceHaptics {
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }

    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }
}
#else
enum AIWorkspaceHaptics {
    enum MockFeedbackStyle { case light, medium, heavy, soft, rigid }
    enum MockFeedbackType { case success, warning, error }

    static func selection() {}
    static func impact(_ style: MockFeedbackStyle) {}
    static func notification(_ type: MockFeedbackType) {}
}

enum DummyImpactGenerator {
    typealias FeedbackStyle = AIWorkspaceHaptics.MockFeedbackStyle
}

enum DummyNotificationGenerator {
    typealias FeedbackType = AIWorkspaceHaptics.MockFeedbackType
}

typealias UIImpactFeedbackGenerator = DummyImpactGenerator
typealias UINotificationFeedbackGenerator = DummyNotificationGenerator
#endif

enum AIWorkspacePasteboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif
    }
}

extension View {
    @ViewBuilder
    func nextInteractiveKeyboardDismissal() -> some View {
        #if os(visionOS)
        self
        #else
        scrollDismissesKeyboard(.interactively)
        #endif
    }
}

extension Date {
    nonisolated var relativeTimestampLabel: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: .now)
    }
}
