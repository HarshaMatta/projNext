> **V2 planning update (2026-11-03):** For the structured-storage and assistant-integration rebuild, start at [the Next V2 delivery hub](planning/next-v2/README.md). This document is retained as historical context; its checkboxes are not the live V2 progress tracker.

# Project: Next macOS Native App

## Architecture
The application is a local-first markdown vault-backed productivity app. We are building the macOS native version which uses a three-pane layout, custom desktop-optimized views, and keyboard/menu integration.
- `MacAppRootView` acts as the native root view on macOS. It manages a `NavigationSplitView` with Left Sidebar, Flex-width Center Canvas, and Collapsible Trailing AI Inspector.
- The sidebar selection switches the active view in the center canvas (To-do View, Schedule View, AI chat or project filtered views) and manages vault importing.
- The center canvas displays the desktop-optimized, dense views:
  - `MacTodoView` with 30px row height, expand/collapse accordions, and drag-and-drop.
  - `MacScheduleView` with horizontal staging ribbon, timeline grid (52px hour height, 15-min drop snapping), drag and drop, and editing popover.
- The trailing AI Inspector is a collapsible pane containing conversation status/logs, chat details, multi-line text composer, and inline proposal cards.
- The macOS menu bar commands map system action triggers.

## Milestones
| # | Name | Scope | Dependencies | Status |
|---|---|---|---|---|
| M1 | Sandbox security | Implement security-scoped URL bookmark persistence (`BookmarkStorageService`), AppKit alert panels for re-authentication on `isStale`, and background/window focus file flushing. | none | DONE |
| M2 | 24-Hour canvas | Implement configurable 24-hour daily timeline grid continuous canvas and explicit 5-day (Work Week) and 7-day (Full Week) layout frames. | M1 | DONE |
| M3 | Swipe/reorder | Implement custom scrollable TodoView accordion list swipe gestures and precise drag-and-drop trackpad reordering setups. | M2 | DONE |
| M4 | Metadata/Archiving | Implement priority markers, effort estimations, deep work tags parsing, and background completed task pruning (completed >30 days) to `*.archive.md`. | M3 | DONE |
| M5 | Keyboard/Desktop | Implement global macOS keyboard shortcut binds (Cmd+N, Cmd+T, Cmd+1-3), menu commands loop, focus indicator rings, hovers, and tooltips. | M4 | DONE |
| M6 | E2E Verification | Design, build, compile, and execute the comprehensive E2E test suite covering requirements R1-R5. | M5 | IN_PROGRESS |

## Interface Contracts
### WorkspaceStore ↔ Views
- `WorkspaceStore` continues to expose tasks, projects, scheduling, and write mutations.
- The new macOS views read properties directly from `WorkspaceStore` and submit task operations.

## Code Layout
- `Next/Next/Features/Workspace/MacAppRootView.swift`
- `Next/Next/Features/Todo/MacTodoView.swift`
- `Next/Next/Features/Schedule/MacScheduleView.swift`
- `Next/Next/Features/AI/MacAIInspectorView.swift`
- `Next/Next/Features/Workspace/MacSidebarView.swift`

