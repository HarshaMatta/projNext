#if os(macOS)
import SwiftUI
import NextStorage

// MARK: - Next macOS Menu Bar Commands (M5)
struct NextMacCommands: Commands {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var appearanceController: AppearanceController
    @Binding var selectedTab: WorkspaceTab

    var body: some Commands {
        // ── File Menu ──────────────────────────────────────────────────
        CommandGroup(replacing: .newItem) {
            Button("New Event") {
                selectedTab = .schedule
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .macRequestNewScheduleEvent, object: nil)
                }
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Task") {
                NotificationCenter.default.post(name: .macFocusQuickAdd, object: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Reveal Database in Finder") {
                if let root = try? AccountStorageManager.defaultRootDirectory() {
                    NSWorkspace.shared.activateFileViewerSelecting([root])
                }
            }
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

            Button("Start Review Mode") {
                NotificationCenter.default.post(name: .macStartReviewMode, object: nil)
            }
            .keyboardShortcut("r", modifiers: .command)

            Button("Jump to Today") {
                NotificationCenter.default.post(name: .macJumpToToday, object: nil)
            }
            .keyboardShortcut("t", modifiers: .command)

            Divider()

            Button("Show 1 Day") {
                selectScheduleSpan(.oneDay)
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("Show 2 Days") {
                selectScheduleSpan(.twoDay)
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("Show 3 Days") {
                selectScheduleSpan(.threeDay)
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("Show Week (7 Days)") {
                selectScheduleSpan(.week)
            }
            .keyboardShortcut("4", modifiers: .command)

            Divider()

            Button("Focus Search") {
                NotificationCenter.default.post(name: .macFocusSearch, object: nil)
            }
            .keyboardShortcut("f", modifiers: .command)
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
            Button("Dashboard") {
                selectedTab = .dashboard
            }
            .keyboardShortcut("1", modifiers: [.command, .shift])

            Button("To-do") {
                selectedTab = .todo
            }
            .keyboardShortcut("2", modifiers: [.command, .shift])

            Button("Schedule") {
                selectedTab = .schedule
            }
            .keyboardShortcut("3", modifiers: [.command, .shift])

            Button("AI Chat") {
                selectedTab = .ai
            }
            .keyboardShortcut("4", modifiers: [.command, .shift])

            Divider()

            Button("Previous Day") {
                NotificationCenter.default.post(name: .macPreviousDay, object: nil)
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)

            Button("Next Day") {
                NotificationCenter.default.post(name: .macNextDay, object: nil)
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)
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

    private func selectScheduleSpan(_ span: ScheduleSpan) {
        selectedTab = .schedule
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .macSetScheduleSpan, object: span.rawValue)
        }
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let macFocusQuickAdd      = Notification.Name("next.mac.focusQuickAdd")
    static let macFocusSearch        = Notification.Name("next.mac.focusSearch")
    static let macOpenVault          = Notification.Name("next.mac.openVault")
    static let macToggleInspector    = Notification.Name("next.mac.toggleInspector")
    static let macJumpToToday        = Notification.Name("next.mac.jumpToToday")
    static let macPreviousDay        = Notification.Name("next.mac.previousDay")
    static let macNextDay            = Notification.Name("next.mac.nextDay")
    static let macSetScheduleSpan    = Notification.Name("next.mac.setScheduleSpan")
    static let macRequestNewScheduleEvent = Notification.Name("next.mac.requestNewScheduleEvent")
    static let macNewAIConversation  = Notification.Name("next.mac.newAIConversation")
    static let macAskAboutToday      = Notification.Name("next.mac.askAboutToday")
    static let macClearContextLog    = Notification.Name("next.mac.clearContextLog")
    static let macStartReviewMode    = Notification.Name("next.mac.startReviewMode")
}
#endif
