import Combine
import Foundation
import SwiftUI

/// Compatibility controller that wraps `OnboardingManager` for lightweight call sites and unit tests.
@MainActor
public final class WalkthroughController: ObservableObject {
    public enum Step: Int, CaseIterable, Equatable {
        case capture
        case schedule
        case ai

        public var title: String {
            switch self {
            case .capture: "Capture what matters"
            case .schedule: "Give it a place in your day"
            case .ai: "Let AI draft, then you decide"
            }
        }

        public var message: String {
            switch self {
            case .capture:
                "Add a task in To-do. Your source Markdown stays the source of truth, so you can keep using it outside Next too."
            case .schedule:
                "Open the Unscheduled tray, then drag a task onto the timeline. Next keeps the plan visible without hiding your backlog."
            case .ai:
                "Ask in plain language. Next proposes changes first; nothing is written to your workspace until you approve it."
            }
        }

        public var symbolName: String {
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

        public var actionTitle: String {
            switch self {
            case .capture: "Show scheduling"
            case .schedule: "Show AI"
            case .ai: "Finish walkthrough"
            }
        }
    }

    @Published public private(set) var isWelcomePresented = false
    @Published public private(set) var activeStep: Step?

    public let onboardingManager: OnboardingManager
    private var cancellables = Set<AnyCancellable>()

    public init(
        defaults: UserDefaults = .standard,
        completionKey: String = "Next.hasCompletedWalkthrough"
    ) {
        self.onboardingManager = OnboardingManager(defaults: defaults, completionKey: completionKey)
        
        onboardingManager.$isWelcomePresented
            .sink { [weak self] val in self?.isWelcomePresented = val }
            .store(in: &cancellables)

        onboardingManager.$currentStep
            .sink { [weak self] step in
                guard let step else {
                    self?.activeStep = nil
                    return
                }
                switch step.phase {
                case .capture: self?.activeStep = .capture
                case .schedule: self?.activeStep = .schedule
                case .ai: self?.activeStep = .ai
                default: break
                }
            }
            .store(in: &cancellables)
    }

    public func presentWhenWorkspaceIsReady() {
        onboardingManager.presentWhenWorkspaceIsReady()
    }

    public func begin() {
        onboardingManager.begin()
    }

    public func advance() {
        guard let activeStep else { return }
        switch activeStep {
        case .capture:
            self.activeStep = .schedule
            onboardingManager.notifyTaskEdited()
        case .schedule:
            self.activeStep = .ai
            onboardingManager.notifyTaskScheduled()
        case .ai:
            finish()
        }
    }

    public func complete(_ step: Step) {
        guard activeStep == step else { return }
        advance()
    }

    public func skip() {
        onboardingManager.skip()
        finish()
    }

    public func replay() {
        onboardingManager.replay()
        activeStep = nil
    }

    private func finish() {
        onboardingManager.finish()
        activeStep = nil
    }
}
