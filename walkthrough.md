# Vault Refactor Walkthrough

## Files Modified
- `Next/Next/App/AppRootView.swift`
- `Next/Next/Core/AI/AIConversationStore.swift`
- `Next/Next/Core/AI/AIWorkspaceStore.swift`
- `Next/Next/Core/Contracts/AppProtocols.swift`
- `Next/Next/Core/Extensions/String+TaskMetadata.swift`
- `Next/Next/Core/Extensions/LayoutPerformanceHelpers.swift`
- `Next/Next/Core/SampleData.swift`
- `Next/Next/Core/Vault/MidnightRolloverScheduler.swift`
- `Next/Next/Core/Vault/VaultSupportModels.swift`
- `Next/Next/Core/Vault/VaultWriter.swift`
- `Next/Next/Core/WorkspaceStore.swift`
- `Next/Next/Features/AI/AIWorkspaceView.swift`
- `Next/Next/Features/Onboarding/OnboardingView.swift`
- `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift`
- `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift`
- `Next/Next/Features/Schedule/ScheduleView.swift`
- `Next/Next/Features/Workspace/WorkspaceTabContainerView.swift`
- `Next/Next/Shared/Components/TransientBannerView.swift`
- removed `Next/Next/Shared/Models/TaskItem.swift`

## Structural Improvements

### Keyboard Performance Optimization
- Removed the root-level `GeometryReader` from [WorkspaceTabContainerView.swift](file:///Users/harsha/Harsha/Code/projNext/Next/Next/Features/Workspace/WorkspaceTabContainerView.swift). Wrapped only the bottom sheet in a local `GeometryReader` so that the entire app layout isn't forced to re-evaluate frame-by-frame when the keyboard opens on other tabs.
- Applied `.ignoresSafeArea(.keyboard, edges: .bottom)` to [ScheduleView.swift](file:///Users/harsha/Harsha/Code/projNext/Next/Next/Features/Schedule/ScheduleView.swift) inside the container. This completely isolates the heavy 24-hour hour grid and staging drawer calculations from keyboard transitions.
- Clamped dynamic `GeometryReader` bounds inside `ScheduleView` to non-negative values to eliminate runtime `Invalid frame dimension (negative or non-finite)` layout exceptions.

### Cross-Platform macOS Compile Safety
- Added `#if canImport(UIKit)` checks and custom mock compiler fallbacks to [LayoutPerformanceHelpers.swift](file:///Users/harsha/Harsha/Code/projNext/Next/Next/Core/Extensions/LayoutPerformanceHelpers.swift) for pan gestures and direct CALayer-drag modifications when building on macOS.
- Integrated platform-specific pasteboard copying in [AIWorkspaceView.swift](file:///Users/harsha/Harsha/Code/projNext/Next/Next/Features/AI/AIWorkspaceView.swift) using `UIPasteboard` on iOS and `NSPasteboard` on macOS.
- Declared dummy fallback struct types and private typealiases for haptic generators to allow iOS-first feedback APIs to compile cleanly on macOS.

### Vault access and lifecycle
- `AppRootView` now boots through bookmark restoration or folder import instead of sample task initialization.
- `WorkspaceStore` now owns vault selection, security-scoped access, discovery, reload, banner state, and rollover scheduling.
- The onboarding flow is now the vault-linking entry point.

### Parsing and task identity
- `MarkdownTaskParser` centralizes regex-backed checkbox and token parsing.
- `TaskItem` is now vault-backed and carries stable line identity, source metadata, scheduling tokens, warnings, and project ownership.
- Bare unchecked checkboxes are normalized to `[status: active]`.
- Unparented checkbox lines discovered in project note files are transferred into `General.tasks.md`.

### Conflict-safe writes
- `VaultWriter` re-reads file contents and validates both line hash and file modification date before replacing a line.
- Write conflicts trigger a transient banner and an in-memory refresh instead of unsafe overwrite behavior.
- Scheduling removes `[rolled: X]` before persisting the new date and time tokens.

### Todo and schedule projections
- `WorkspaceStore` now exposes read-only projections for:
  - project accordion groups
  - schedule slot lookup
  - staging groups by date
- `TodoView` now renders project-grouped `DisclosureGroup` sections with metadata-stripped task labels and iOS-only swipe actions.
- `ScheduleView` and `ScheduleTimelineGrid` consume store indexes instead of prototype sample-data scans.

### Bottom sheet and drag behavior
- The staging drawer now supports an iOS-first long-press lift interaction with haptic feedback and coordinate tracking.
- Manual drag targeting resolves against measured timeline slot frames and still routes all scheduling through `executeTimelineDrop(for:destinationDate:destinationTimeWindow:)`.
- Existing plus-button and sheet behavior remain intact at the view contract level.

### AI gating
- `AIWorkspaceStore` and `AIConversationStore` scaffold a local-first AI workspace with 168-hour message pruning.
- Commentary text is appended only to project note files.
- Proposed tasks render as approval cards and require `Confirm & Inject` before any task-file mutation occurs.
- Approved task routing uses deterministic normalized project-title token overlap, with `< 0.90` confidence falling back to `General.tasks.md`.

## Build Verification
- `xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'generic/platform=macOS' -derivedDataPath /private/tmp/NextDerivedData-mac-final CODE_SIGNING_ALLOWED=NO build`
  - Result: succeeded (verified clean fallback targets compile)
- `xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/NextDerivedData-ios-final CODE_SIGNING_ALLOWED=NO build`
  - Result: succeeded (verified main target compiles)

## TaskRowView Long-Press Refactoring
- **Rebuilt TaskRowView from scratch:** Cleanly isolated TaskRowView state and action signatures to align precisely with `TodoView.swift`.
- **Restored Long-Press Gesture:** Long-pressing a task row triggers a medium/large sheet presenting `TaskPropertyEditorSheet`.
- **Native SwiftUI Gestures:** Used `.onLongPressGesture(minimumDuration: 0.5)` directly on the card stack, completely replacing the scroll-laggy `.simultaneousGesture(LongPressGesture())` wrapper which was causing scroll capture conflicts in the ScrollView container.
- **Clean Task Edit Sheet:**
  - Added a descriptive edit TextField for task name description.
  - Implemented a project/section dropdown Menu supporting "General", existing vault projects (`availableProjectTitles`), and "New Project…".
  - Integrated a sub-presented input Alert for creating new projects.
  - **Removed all schedule-changing and due-date logic:** Date pickers, due date indicators, and swipe assignment options like "Today" / "Tomorrow" were completely excised from both the editor sheet and the row to align with design specs.
  - Custom circular checkbox button on strict trailing edge maintains a `44x44` pt touch target.

## Build Caveats
- Build logs still emit environment warnings related to CoreSimulator, provisioning, and AppIntents metadata.
- Those warnings did not block the final generic macOS or iOS builds.

## Verification Limits
- Verified compile health on iOS and macOS architectures; runtime interaction flows should be manually reviewed.

## Mac Todo View & Drag-and-Drop Polishing
- **Fixed Task Reordering logic**: Removed custom off-by-one single-element list-reorder calculation in [WorkspaceStore.swift](file:///Users/harsha/Harsha/Code/projNext/Next/Next/Core/WorkspaceStore.swift) and migrated to standard Swift `Array.move(fromOffsets:toOffset:)`. This resolved the `testTaskDragAndDropReorderEndToEnd` test failure, and the entire test suite now passes with `** TEST SUCCEEDED **`.
- **Aesthetic To-do Rows on macOS**: Replaced the bare HStack-based list rows in [MacTodoView.swift](file:///Users/harsha/Harsha/Code/projNext/Next/Next/Features/Todo/MacTodoView.swift) with a custom `MacTaskRow` view helper. The row features:
  - Custom circular checkbox in project accent colors.
  - Custom typography using `.editorialSans`.
  - Format/syntax warnings, matching the iOS design.
  - Highlighted capsules for scheduled dates.
  - Time/Duration formatting for scheduled tasks.
- **Desktop Task Editing**: Added double-click interaction and a `"Edit Task..."` context menu option on macOS task rows that triggers a clean `MacTaskEditorPopover` inline editor, eliminating unnecessary state management sheets.

