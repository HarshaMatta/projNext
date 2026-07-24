import Combine
import Foundation

/// Persists a lightweight, replayable product tour without modifying the linked Markdown vault.
@MainActor
final class WalkthroughController: ObservableObject {
    enum Step: Int, CaseIterable, Equatable {
        case capture
        case schedule
        case ai

        var title: String {
            switch self {
            case .capture: "Capture what matters"
            case .schedule: "Give it a place in your day"
            case .ai: "Let AI draft, then you decide"
            }
        }

        var message: String {
            switch self {
            case .capture:
                "Add a task in To-do. Your source Markdown stays the source of truth, so you can keep using it outside Next too."
            case .schedule:
                "Open the Unscheduled tray, then drag a task onto the timeline. Next keeps the plan visible without hiding your backlog."
            case .ai:
                "Ask in plain language. Next proposes changes first; nothing is written to your workspace until you approve it."
            }
        }

        var symbolName: String {
            switch self {
            case .capture: "square.and.pencil"
            case .schedule: "calendar.badge.clock"
            case .ai: "sparkles"
            }
        }

        var tab: WorkspaceTab {
            switch self {
            case .capture: .todo
            case .schedule: .schedule
            case .ai: .ai
            }
        }

        var actionTitle: String {
            switch self {
            case .capture: "Show scheduling"
            case .schedule: "Show AI"
            case .ai: "Finish walkthrough"
            }
        }
    }

    @Published private(set) var isWelcomePresented = false
    @Published private(set) var activeStep: Step?

    private let defaults: UserDefaults
    private let completionKey: String
    private var hasCheckedForFirstRun = false

    init(defaults: UserDefaults = .standard, completionKey: String = "Next.hasCompletedWalkthrough") {
        self.defaults = defaults
        self.completionKey = completionKey
    }

    func presentWhenWorkspaceIsReady() {
        guard !hasCheckedForFirstRun else { return }
        hasCheckedForFirstRun = true
        guard !defaults.bool(forKey: completionKey) else { return }
        isWelcomePresented = true
    }

    func begin() {
        isWelcomePresented = false
        activeStep = .capture
    }

    func advance() {
        guard let activeStep else { return }
        guard let nextStep = Step(rawValue: activeStep.rawValue + 1) else {
            finish()
            return
        }

        self.activeStep = nextStep
    }

    /// Called by the real feature surfaces after the user performs the action being taught.
    func complete(_ step: Step) {
        guard activeStep == step else { return }
        advance()
    }

    func skip() {
        finish()
    }

    func replay() {
        isWelcomePresented = true
        activeStep = nil
    }

    private func finish() {
        defaults.set(true, forKey: completionKey)
        isWelcomePresented = false
        activeStep = nil
    }
}
