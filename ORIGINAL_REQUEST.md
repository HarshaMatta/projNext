# Original User Request

## Initial Request — 2026-06-16T17:39:12-04:00

Build the macOS native version of the "Next" productivity application based on the provided Next macOS Design Plan, implementing a three-pane desktop layout, a dense desktop design system, specialized components (staging pool, schedule timeline, AI inspector), and keyboard/menu shortcuts.

Working directory: /Users/harsha/Harsha/Code/projNext
Integrity mode: development

## Requirements

### R1. macOS Shell & Three-Pane Navigation
Implement `MacAppRootView` with a native `NavigationSplitView` showing:
- Pane 1: Fixed, collapsible Left Sidebar (200-280px) showing Vault navigator, project list, and shortcuts.
- Pane 2: Flex-width Center Canvas supporting the Schedule timeline, To-do list, and AI conversation list.
- Pane 3: Collapsible Trailing AI Inspector (240px fixed) with custom composer and conversation status.
Include the window toolbar (sidebar toggle, title, inspector toggle) and secondary platform-colored canvas toolbar.

### R2. Dense To-Do List View
Port the iOS To-do view into a desktop-optimized, dense list (30px row height):
- Replace swipe actions with checkbox clicks and right-click context menus.
- Accordion project groups that expand/collapse on click.
- Persistent quick-add row at the top with keyboard bindings.
- Drag-and-drop to reorder rows within a project group.

### R3. Schedule Canvas & Horizontal Staging Ribbon
- **Horizontal Staging Ribbon**: A persistent 88px tall ribbon showing unscheduled tasks as draggable chips.
- **Timeline Grid**: 52px hour height with 15-minute drop snapping, today-tinting, and a current-time indicator line.
- **Schedule Blocks**: Resizable blocks supporting double-click popovers for editing and right-click context menus.
- Support `NSItemProvider`-based dragging of chips from the staging ribbon onto the timeline grid.

### R4. Trailing AI Inspector
- Message thread view with right-aligned user and left-aligned AI bubbles, with code blocks formatted in monospace.
- Context engine status log (collapsible, 10px monospace).
- Multi-line text composer that sends on Enter and inserts newlines on Shift+Enter.
- Inline proposal cards that show proposed tasks in markdown and allow "Approve & inject" or "Dismiss" options, routing edits safely via the existing `WorkspaceStore`.

### R5. Shortcuts & Menu Bar
- Implement all global keyboard shortcuts (e.g., ⌘N, ⌘⌥S, ⌘⌥I, ⌘1-3, ⌘[, ⌘], ⌘T) and row-focused shortcuts.
- Add macOS menu bar commands (`File`, `Edit`, `View`, `Go`, `AI`) to trigger the app's actions natively.

## Verification Plan

### Automated Tests
- Build and run unit tests for macOS using:
  `xcodebuild test -scheme Next -destination 'platform=macOS,arch=arm64'`

## Acceptance Criteria

### Shell & UI Layout
- [ ] The app window has a minimum size constraint of 1000x650pt and launches in a three-pane layout.
- [ ] Sidebar (left) and AI Inspector (right) can be toggled via buttons on the window toolbar and via shortcuts (⌘⌥S, ⌘⌥I).
- [ ] Colors use the Paper Design System macOS tokens (Pressed Cotton, Linen, Warm Alabaster, Steel Blue).

### Components & Interaction
- [ ] Tasks can be added via the quick-add row using Enter, marked complete by clicking the checkbox, and context-clicked.
- [ ] Tasks in the staging ribbon can be dragged and successfully dropped onto the schedule timeline, snap to 15-minute intervals, and display correctly as schedule blocks.
- [ ] Double-clicking a schedule block opens an inline popover for editing rather than a full-sheet presentation.
- [ ] The composer sends prompt messages to the AI inspector on Enter, and Shift+Enter creates a new line.

## Follow-up — 2026-06-17T04:56:50Z

An elite macOS native port of Project-Next, upgrading the workspace schedule/canvas with sandbox-compliant URL security bookmarks, 24-hour continuous timeline grid, and multi-day trackpad gesture reordering.

Working directory: /Users/harsha/Harsha/Code/projNext
Integrity mode: development

## Requirements

### R1. Sandbox Security & Automated Lifecycle Bookmarks
Implement security-scoped URL bookmark persistence (`BookmarkStorageService`) to retain folder access across app cycles. Display standard platform-compliant AppKit/SwiftUI alert panels requesting re-authentication of the target folder vault if permissions are stale/revoked (`isStale = true`). Hook into AppKit scene phase / window lifecycle notifications to flush files to disk instantly when the user cmd-tabs or hides the application interface.

### R2. Configurable 24-Hour Canvas & Expanded Horizontal Layout
Destroy the hardcoded 9-to-17 daytime limitations and 3-day view blocks. Port the daily timeline grid to a dynamically adjustable, full 24-hour continuous canvas view. Introduce an explicit multi-day layout engine that scales across large desktop architectures, generating complete 5-day (Work Week) and 7-day (Full Week) view frames optimized for ultra-wide displays and macOS window sizing.

### R3. Rich Accordion Swipe & Trackpad Reordering Controls
Bring the "Digital Paper Accordion" styling to macOS without using clunky mobile List parameters. Inject native `.swipeActions` or trackpad-friendly swipe gestures inside our custom `TodoView` ScrollViews. Port the timeline item shifting logic from touch coordinates to precision cursor drag-and-drop actions via native `.reorderContainer` setups across custom layouts and stacks, ensuring item positions track perfectly with mouse movements.

### R4. Extended Metadata & Automated Data Pruning
Expand the markdown parsing vocabulary to fully process high-fidelity productivity tags: priority markers (`[priority: high]`), effort estimations (`[effort: 45m]`), and deep work classification brackets (`[tag: deepwork]`). Build a background file worker that tracks task line age: automatically strip out tasks completed longer than 30 days from active `*.tasks.md` profiles and append them as plain-text markdown checkboxes into a compressed/consolidated local `*.archive.md` document.

### R5. AppKit Keyboard Controls & Desktop Affordances
Build a robust, global macOS menu bar action loop and keyboard shortcut registry. Add fast navigation binds (e.g., `Cmd + N` for instant item creation, `Cmd + T` for jumping to Today, `Cmd + 1-3` for changing panel focus zones). Implement explicit cursor hover actions, tooltips, and clear desktop focus indicator rings across every critical view cell component (`ScheduleBlockView`, `TaskRowView`, `StagingPoolDrawer`).

## Acceptance Criteria

### Compiles and Runs
- [ ] The app compiles and builds successfully on macOS via `swift build` or Xcode command-line build tools.

### Sandbox Security
- [ ] Sandbox bookmark persistence restores folder context on restart, or prompts user with a standard macOS AppKit alert if stale/revoked.
- [ ] Active files are flushed to disk when the app enters the background or window focus is lost.

### Schedule Layouts & Drag-and-Drop
- [ ] The schedule grid runs on a full 24-hour canvas and supports 5-day and 7-day spans.
- [ ] Drag-and-drop workspace items snap properly on trackpads/mice using macOS layout constraints.

### Task Pruning & Parsing
- [ ] Priority, effort, and tags are correctly parsed from markdown lines and shown in the UI.
- [ ] Background worker archives completed tasks older than 30 days into a matching plain-text `.archive.md` file (e.g., `General.archive.md`) on vault load.

### Keyboard & Focus Binds
- [ ] Cmd+N, Cmd+T, and Cmd+1-3 shortcut binds perform their respective workspace actions.
- [ ] Focus rings, hover states, and tooltips are displayed on schedule and todo row components.

Please report the current status of the Project Orchestrator and the progress on implementation and E2E test execution.

## Follow-up — 2026-06-17T09:41:12Z

Please report the current status of the new Project Orchestrator db171380 and the progress on implementation milestones after resuming.
