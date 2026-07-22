#if os(macOS)
import SwiftUI

// MARK: - Next macOS Menu Bar Commands (M5)
struct NextMacCommands: Commands {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var appearanceController: AppearanceController
    @Binding var selectedTab: WorkspaceTab

    var body: some Commands {
        // ── File Menu ──────────────────────────────────────────────────
        CommandGroup(replacing: .newItem) {
            Button("New Task") {
                NotificationCenter.default.post(name: .macFocusQuickAdd, object: nil)
            }
            .keyboardShortcut("n", modifiers: .command)
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Open Vault…") {
                NotificationCenter.default.post(name: .macOpenVault, object: nil)
            }
            Button("Reveal Vault in Finder") {
                if let url = store.currentRootFolderURL {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            .disabled(store.currentRootFolderURL == nil)
        }

        // ── View Menu ──────────────────────────────────────────────────
        CommandMenu("View") {
            Button("Toggle Sidebar") {
                NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button("Toggle AI Inspector") {
                NotificationCenter.default.post(name: .macToggleInspector, object: nil)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])

            Divider()

            Button("Jump to Today") {
                NotificationCenter.default.post(name: .macJumpToToday, object: nil)
            }
            .keyboardShortcut("t", modifiers: .command)
        }

        CommandMenu("Appearance") {
            Picker("Appearance", selection: $appearanceController.mode) {
                ForEach(AppearanceMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbolName)
                        .tag(mode)
                }
            }
        }

        // ── Go Menu ────────────────────────────────────────────────────
        CommandMenu("Go") {
            Button("Schedule") {
                selectedTab = .schedule
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("To-do") {
                selectedTab = .todo
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("AI Chat") {
                selectedTab = .ai
            }
            .keyboardShortcut("3", modifiers: .command)

            Divider()

            Button("Previous Day") {
                NotificationCenter.default.post(name: .macPreviousDay, object: nil)
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("Next Day") {
                NotificationCenter.default.post(name: .macNextDay, object: nil)
            }
            .keyboardShortcut("]", modifiers: .command)
        }

        // ── AI Menu ────────────────────────────────────────────────────
        CommandMenu("AI") {
            Button("New Conversation") {
                NotificationCenter.default.post(name: .macNewAIConversation, object: nil)
            }

            Button("Ask About Today's Tasks") {
                NotificationCenter.default.post(name: .macAskAboutToday, object: nil)
            }

            Divider()

            Button("Clear Context Engine Log") {
                NotificationCenter.default.post(name: .macClearContextLog, object: nil)
            }
        }
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let macFocusQuickAdd      = Notification.Name("next.mac.focusQuickAdd")
    static let macOpenVault          = Notification.Name("next.mac.openVault")
    static let macToggleInspector    = Notification.Name("next.mac.toggleInspector")
    static let macJumpToToday        = Notification.Name("next.mac.jumpToToday")
    static let macPreviousDay        = Notification.Name("next.mac.previousDay")
    static let macNextDay            = Notification.Name("next.mac.nextDay")
    static let macNewAIConversation  = Notification.Name("next.mac.newAIConversation")
    static let macAskAboutToday      = Notification.Name("next.mac.askAboutToday")
    static let macClearContextLog    = Notification.Name("next.mac.clearContextLog")
}
#endif
