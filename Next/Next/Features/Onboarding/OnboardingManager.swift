import Combine
import Foundation
import SwiftUI

/// Defines the five major phases of Next's macOS desktop onboarding walkthrough.
public enum OnboardingPhase: String, CaseIterable, Identifiable, Sendable {
    case setup = "Setup"
    case capture = "Capture"
    case schedule = "Schedule"
    case ai = "Automate (AI)"
    case review = "Review"
    case completed = "Completed"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .setup: "Phase 1: Local Vault & Data Sovereignty"
        case .capture: "Phase 2: Frictionless Capture & To-Do"
        case .schedule: "Phase 3: Tactile Time-Blocking & Calendar"
        case .ai: "Phase 4: AI Workspace & Inspector"
        case .review: "Phase 5: Daily Routines & Power Tools"
        case .completed: "Walkthrough Completed"
        }
    }
}

/// Fine-grained step model representing each step across the five walkthrough phases.
public enum OnboardingStep: String, CaseIterable, Identifiable, Sendable {
    // Phase 1: Setup
    case setupFolderLink
    case setupWorkspaceSeed

    // Phase 2: Capture
    case captureQuickAdd
    case captureProjectColor
    case captureTaskCompletion
    case captureTaskEditor

    // Phase 3: Schedule
    case scheduleTimelineSpan
    case scheduleUnscheduledRibbon
    case scheduleDragAndStretch
    case scheduleWorkingHours

    // Phase 4: AI
    case aiProviderSetup
    case aiProposalGeneration
    case aiInspectorSidebar

    // Phase 5: Review
    case reviewMode
    case menuBarExtra
    case systemIntegrations

    public var id: String { rawValue }

    public var phase: OnboardingPhase {
        switch self {
        case .setupFolderLink, .setupWorkspaceSeed:
            return .setup
        case .captureQuickAdd, .captureProjectColor, .captureTaskCompletion, .captureTaskEditor:
            return .capture
        case .scheduleTimelineSpan, .scheduleUnscheduledRibbon, .scheduleDragAndStretch, .scheduleWorkingHours:
            return .schedule
        case .aiProviderSetup, .aiProposalGeneration, .aiInspectorSidebar:
            return .ai
        case .reviewMode, .menuBarExtra, .systemIntegrations:
            return .review
        }
    }

    public var title: String {
        switch self {
        case .setupFolderLink: "Folder Linking & Plain Markdown"
        case .setupWorkspaceSeed: "Sample Workspace Seeding"
        case .captureQuickAdd: "Inline Quick Composer"
        case .captureProjectColor: "Visual Project Hierarchy & Context Menus"
        case .captureTaskCompletion: "Task Completion & Recurrence"
        case .captureTaskEditor: "Rich Task Editor & Quick Look"
        case .scheduleTimelineSpan: "Multi-Span Timeline Canvas"
        case .scheduleUnscheduledRibbon: "Unscheduled Ribbon (Backlog Staging)"
        case .scheduleDragAndStretch: "Drag-and-Drop & Block Stretching"
        case .scheduleWorkingHours: "Working Hours & Protected Time"
        case .aiProviderSetup: "AI Provider Setup (Apple Intelligence / BYOK)"
        case .aiProposalGeneration: "Proposal-Based AI Generation"
        case .aiInspectorSidebar: "macOS AI Inspector Sidebar"
        case .reviewMode: "Daily / Weekly Review Mode"
        case .menuBarExtra: "macOS Menu Bar Extra"
        case .systemIntegrations: "macOS System Integrations"
        }
    }

    public var message: String {
        switch self {
        case .setupFolderLink:
            "Next stores all tasks in plain .md files on your local drive or iCloud without proprietary lock-in."
        case .setupWorkspaceSeed:
            "We've seeded Welcome.md into your vault with interactive tutorial tasks to guide your desktop experience."
        case .captureQuickAdd:
            "Type 'Try Next Walkthrough' in the quick composer and press Return to instantly capture a task."
        case .captureProjectColor:
            "Right-click a project header in To-do to open the macOS context menu and choose a custom accent color."
        case .captureTaskCompletion:
            "Check off tasks directly in your list. Next supports recurring tasks like [repeat: daily] with automatic archiving."
        case .captureTaskEditor:
            "Double-click any task row to open the full editor with subtasks, links, or press Spacebar for Quick Look."
        case .scheduleTimelineSpan:
            "Switch between 1-Day, 2-Day, 3-Day, and Week views on your calendar timeline canvas."
        case .scheduleUnscheduledRibbon:
            "Your backlog lives in the Unscheduled Ribbon tray at the bottom, ready to be scheduled onto your day."
        case .scheduleDragAndStretch:
            "Drag 'Prepare demo' from the ribbon onto today's timeline, then drag the bottom handle to stretch its duration."
        case .scheduleWorkingHours:
            "Configure working hours, edit time blocks, and protect focus time buffers directly on your schedule."
        case .aiProviderSetup:
            "Next offers local Apple Intelligence heuristics or Bring Your Own Key (Anthropic, OpenAI, Gemini)."
        case .aiProposalGeneration:
            "Type 'Break down my product launch into 3 subtasks'. AI proposes changes first; nothing writes to disk until approved."
        case .aiInspectorSidebar:
            "Press Option-Command-I (⌥⌘I) or click the inspector icon to view project context logs side-by-side."
        case .reviewMode:
            "Press Command-R (⌘R) to launch the 3-step review sheet: Accomplishments → Past-Due Audit → Staging Setup."
        case .menuBarExtra:
            "Access quick task capture and your agenda directly from the macOS status bar without switching apps."
        case .systemIntegrations:
            "Integrate seamlessly with macOS Shortcuts, Focus Filters, Widgets, and Handoff across your devices."
        }
    }

    public var exerciseHint: String? {
        switch self {
        case .setupFolderLink:
            "Click 'Choose workspace folder' to select your vault directory."
        case .captureQuickAdd:
            "Try typing 'Try Next Walkthrough' and press Return."
        case .captureProjectColor:
            "Right-click the 'General' header and pick a color."
        case .captureTaskCompletion:
            "Click a task checkbox to complete it."
        case .scheduleDragAndStretch:
            "Drag a task onto the timeline and stretch its bottom handle."
        case .aiProposalGeneration:
            "Type a prompt and click 'Approve Selected'."
        case .aiInspectorSidebar:
            "Press ⌥⌘I to open or close the Inspector panel."
        case .reviewMode:
            "Press ⌘R or click Review to launch Review Mode."
        default:
            nil
        }
    }

    var targetTab: WorkspaceTab? {
        switch self {
        case .setupFolderLink, .setupWorkspaceSeed:
            return nil
        case .captureQuickAdd, .captureProjectColor, .captureTaskCompletion, .captureTaskEditor:
            return .todo
        case .scheduleTimelineSpan, .scheduleUnscheduledRibbon, .scheduleDragAndStretch, .scheduleWorkingHours:
            return .schedule
        case .aiProviderSetup, .aiProposalGeneration, .aiInspectorSidebar:
            return .ai
        case .reviewMode, .menuBarExtra, .systemIntegrations:
            return nil
        }
    }
}

/// State Manager for Next's interactive macOS Onboarding Walkthrough.
@MainActor
public final class OnboardingManager: ObservableObject {
    @Published public private(set) var currentPhase: OnboardingPhase = .setup
    @Published public private(set) var currentStep: OnboardingStep? = nil
    @Published public private(set) var isWelcomePresented: Bool = false
    @Published public private(set) var isCompleted: Bool = false

    private let defaults: UserDefaults
    private let completionKey: String
    private var hasCheckedFirstRun = false

    public init(
        defaults: UserDefaults = .standard,
        completionKey: String = "Next.hasCompletedOnboardingWalkthrough"
    ) {
        self.defaults = defaults
        self.completionKey = completionKey
        self.isCompleted = defaults.bool(forKey: completionKey)
    }

    public var currentStepIndex: Int {
        guard let currentStep else { return 0 }
        return OnboardingStep.allCases.firstIndex(of: currentStep) ?? 0
    }

    public var totalStepsCount: Int {
        OnboardingStep.allCases.count
    }

    public func presentWhenWorkspaceIsReady() {
        guard !hasCheckedFirstRun else { return }
        hasCheckedFirstRun = true
        if !defaults.bool(forKey: completionKey) {
            isWelcomePresented = true
        }
    }

    public func begin() {
        isWelcomePresented = false
        currentStep = .captureQuickAdd
        updatePhase()
    }

    public func advance() {
        guard let step = currentStep else { return }
        let steps = OnboardingStep.allCases
        guard let index = steps.firstIndex(of: step) else { return }

        if index + 1 < steps.count {
            currentStep = steps[index + 1]
            updatePhase()
        } else {
            finish()
        }
    }

    public func previous() {
        guard let step = currentStep else { return }
        let steps = OnboardingStep.allCases
        guard let index = steps.firstIndex(of: step) else { return }

        if index > 0 {
            currentStep = steps[index - 1]
            updatePhase()
        }
    }

    public func skip() {
        finish()
    }

    public func replay() {
        isWelcomePresented = true
        currentStep = .setupFolderLink
        updatePhase()
    }

    public func resetTutorial() {
        defaults.removeObject(forKey: completionKey)
        isCompleted = false
        replay()
    }

    public func finish() {
        defaults.set(true, forKey: completionKey)
        isCompleted = true
        isWelcomePresented = false
        currentStep = nil
        currentPhase = .completed
    }

    // MARK: - Event Listeners for Interactive Auto-Advancement

    public func notifyFolderLinked() {
        if currentStep == .setupFolderLink {
            currentStep = .setupWorkspaceSeed
            updatePhase()
        }
    }

    public func notifyTaskCreated(description: String) {
        if currentStep == .captureQuickAdd {
            advance()
        }
    }

    public func notifyProjectColorChanged() {
        if currentStep == .captureProjectColor {
            advance()
        }
    }

    public func notifyTaskCompleted() {
        if currentStep == .captureTaskCompletion {
            advance()
        }
    }

    public func notifyTaskEdited() {
        if currentStep == .captureTaskEditor {
            advance()
        }
    }

    public func notifySpanChanged() {
        if currentStep == .scheduleTimelineSpan {
            advance()
        }
    }

    public func notifyTaskScheduled() {
        if currentStep == .scheduleDragAndStretch {
            advance()
        }
    }

    public func notifyAIProposalApproved() {
        if currentStep == .aiProposalGeneration {
            advance()
        }
    }

    public func notifyInspectorToggled() {
        if currentStep == .aiInspectorSidebar {
            advance()
        }
    }

    public func notifyReviewModeOpened() {
        if currentStep == .reviewMode {
            advance()
        }
    }

    private func updatePhase() {
        if let currentStep {
            currentPhase = currentStep.phase
        } else if isCompleted {
            currentPhase = .completed
        }
    }
}
