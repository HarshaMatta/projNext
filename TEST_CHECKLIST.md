# Next Manual Test Checklist

> Static inventory only. No item in this document is marked working, tested, passing, or verified. A pre-check describes only what could be traced in source. Harsha owns every manual result.

## Audit basis

- Inspected checkout: local `main` at `55b0a2e`, which was 14 commits ahead of `origin/main` when the inventory began.
- Application targets discovered: `Next` app, `NextTests`, and `nextWidgetExtension`.
- Supported app SDK families in the Xcode project: iOS/iPadOS, macOS, and visionOS. The requested platform labels focus on iOS and macOS; visionOS shares most non-macOS code but should receive a separate smoke pass if it is a release target.
- No share-extension target or share-extension source directory was discovered.
- `feature/liquid-glass-migration` has no commits unique from local `main` and is 22 commits behind it. It is an older ancestor snapshot, not a parallel migration tip.
- Repository-wide source searches covered SwiftUI controls, gestures, drag/drop, keyboard commands, focus/submission, presentations, file panels, AppKit bridges, App Intents, widgets, Live Activities, Handoff, Focus filters, and custom hit-testing.

## Manual setup matrix

Prepare disposable vault copies. Do not use the only copy of a real vault for destructive, conflict, deletion, or external-edit checks.

- `UNLINKED`: no restorable vault bookmark.
- `EMPTY_VAULT`: linked, writable vault with no tasks.
- `POPULATED_VAULT`: tasks in General and at least two projects.
- `MULTI_PROJECT`: General plus two named projects with different colors.
- `COMPLETED_TASKS`: incomplete and completed tasks, including completed parent/child rows.
- `RECURRING_TASKS`: daily, weekly, and monthly tasks with stable IDs.
- `SCHEDULED_AND_UNSCHEDULED`: scheduled blocks plus staging/backlog tasks.
- `OVERLAPPING_EVENTS`: at least three same-day overlapping blocks.
- `DAY_BOUNDARIES`: blocks around midnight and the minimum 15-minute duration.
- `VAULT_DOWNLOADING`: an iCloud-backed task file not yet materialized locally.
- `VAULT_UNAVAILABLE`: inaccessible/deleted linked folder or file.
- `VAULT_REAUTH_REQUIRED`: stale security-scoped bookmark.
- `EXTERNAL_EDIT`: a second editor/device changes a task line during an open edit.
- `SECOND_DEVICE_OR_SHARED_VAULT`: same vault available on two signed-in devices.
- `AI_UNCONFIGURED`: no eligible Apple Intelligence route and no usable API key.
- `AI_CONFIGURED`: selected provider with a disposable valid credential.
- `CALENDAR_GRANTED` / `CALENDAR_DENIED`: macOS Calendar permission states.
- `LIVE_ACTIVITY_ALLOWED` / `LIVE_ACTIVITY_DENIED`: iOS system Live Activity states.
- `REDUCE_MOTION` and `DIFFERENTIATE_WITHOUT_COLOR`: accessibility settings enabled individually.

## Source ownership and coverage manifest

| Source set | Primary checklist owner | Coverage note |
|---|---|---|
| `Next/Next/Features/Todo/**` | Task list and task/project management | All view, editor, export, bulk-action, row, and custom task-control files |
| `Next/Next/Features/Schedule/**` | Calendar and scheduling | All shared/macOS schedule views, components, gestures, models, availability, and week-plan UI |
| `Next/Next/Features/AI/**` | AI workspace and Settings | All conversations, composer, proposals, inspector, provider settings, and support views |
| `Next/Next/Features/Onboarding/**` | Onboarding and empty states | Welcome, coachmarks, walkthrough controller, and first-link flow |
| `Next/Next/Features/Workspace/**` | Navigation/search/platform surfaces | Tabs, docks, sidebar, app root, menu-bar extra, and workspace model |
| `Next/Next/Shared/Components/**` | Consuming screen plus Settings | Custom icon/settings/header/shell/banner/palette wrappers traced through call sites |
| `Next/Next/App/**`, `ContentView.swift`, `NextApp.swift` | Navigation, vault, and platform entry points | Root routing, commands, sheets, file importer, Handoff receivers, scenes |
| `Next/Next/Core/Intents/**` | Platform/system entry points | App Shortcuts, entity queries, Focus filter, create/toggle/get/plan/quick-add intents |
| `Next/nextWidget/**`, `Shared/NextLiveActivity.swift` | Widgets and Live Activity | Conventional widget, configuration intent, control widgets, Activity UI |
| `Next/Next/Core/Vault/**` | Vault/sync plus consuming features | User-visible permission, external-change, availability, conflict, notification, and mutation results traced to UI |
| `Next/Next/Core/Workspace/**`, `WorkspaceStore.swift` | Consuming feature plus vault/sync | Mutations, bookmark restore, Handoff, availability, projections, planning, Live Activity |
| `Next/Next/Core/AI/**` | AI workspace and Settings | Provider selection, credentials, routing, proposal and transcript behavior |
| `Next/Next/Core/Appearance/**`, `DesignSystem/**` | Settings/liquid-glass review | Appearance controls and passive theme/motion implementation |
| `Next/Next/Core/Contracts/**`, `Core/Extensions/**`, `Core/SampleData.swift` | Reconciliation | Indirect behavior and parsing/layout helpers; no independent visible root |
| `Next/NextTests/**` | Reconciliation evidence only | Used to clarify intent; never converted into pass/fail claims |
| `Next/Next.xcodeproj/project.pbxproj`, entitlements, generated Info settings | Platform/target reconciliation | Target membership, platforms, capabilities, and missing/conditional configuration |

## Walk order

The sections below intentionally retain duplicate ways to invoke the same operation. Test each checkbox independently: touch/click, swipe, context menu, keyboard shortcut, menu command, widget, Intent, and Handoff are distinct manual paths.


## 1. Task list and task/project management

TASK LIST / TASK & PROJECT MANAGEMENT — SOURCE-BACKED MANUAL INVENTORY

Scope note: Static enumeration only. No item below is claimed working, tested, passing, or verified. “Looks complete” means only that a visible trigger is connected to a handler in the inspected source.

IOS TASK LIST AND QUICK COMPOSER

- [ ] Open appearance/settings from the To-do header
  - Location: Next/Next/Features/Todo/TodoView.swift:32 — TodoView; Next/Next/Shared/Components/AppearanceSettingsButton.swift:7 — AppearanceSettingsButton
  - Steps: Launch on iOS > open To-do > tap the gear button in the header.
  - Setup: POPULATED_VAULT or EMPTY_VAULT.
  - Visibility: Always shown in the iOS To-do header.
  - Platform: iOS only (TodoView is the reachable iOS task screen; macOS routes to MacTodoView).
  - Intended observable effect: Present the app settings surface.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: AppearanceSettingsButton calls appearanceController.presentSettings().

- [ ] Expand or collapse a project section
  - Location: Next/Next/Features/Todo/TodoView.swift:50 — TodoView
  - Steps: Launch on iOS > open To-do > tap a project’s disclosure chevron/header; tap again.
  - Setup: POPULATED_VAULT with at least one project group.
  - Visibility: One DisclosureGroup per projectTaskGroups entry.
  - Platform: iOS only.
  - Intended observable effect: Hide or reveal that project’s task rows.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: DisclosureGroup(isExpanded: binding(for: group.id)); binding mutates expandedGroupIDs.

- [ ] Open project-color editor by long-pressing a project header
  - Location: Next/Next/Features/Todo/TodoView.swift:108 — TodoView
  - Steps: Launch on iOS > open To-do > press and hold a project header for at least 0.5 seconds.
  - Setup: POPULATED_VAULT with at least one project group.
  - Visibility: Gesture exists on every project header, whether its tasks are expanded or collapsed.
  - Platform: iOS only.
  - Intended observable effect: Provide haptic feedback and present the project-color sheet.
  - Priority: Low
  - Pre-check: Looks complete, but there is no visible hint that the header supports a long press.
  - Evidence: onLongPressGesture sets colorEditingGroup; sheet(item:) at TodoView.swift:164.

- [ ] Choose a project color
  - Location: Next/Next/Shared/Components/ProjectPalettePicker.swift:22 — ProjectPalettePicker; Next/Next/Features/Todo/TodoView.swift:457 — ProjectColorEditorSheet
  - Steps: Open To-do > long-press a project header > tap any color circle.
  - Setup: POPULATED_VAULT with a project group; vault must be writable.
  - Visibility: All ProjectPalette cases except .none are offered; current choice has a selection ring.
  - Platform: Both (shared picker; this path is iOS).
  - Intended observable effect: Update the project accent color, persist project frontmatter, and dismiss the sheet.
  - Priority: Low
  - Pre-check: Looks complete; check external-write conflict banner carefully.
  - Evidence: selectPalette calls workspaceStore.updateProjectColor and dismiss().

- [ ] Type a task in the inline quick composer
  - Location: Next/Next/Features/Todo/TodoView.swift:298 — QuickAddTaskCard
  - Steps: Launch on iOS > open To-do > tap “Add a task...” > type one or more lines.
  - Setup: Linked writable vault.
  - Visibility: Always shown at the top of To-do.
  - Platform: iOS only.
  - Intended observable effect: Hold a 1–3-line draft and reveal composer options.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: TextField binds draftTask; onTapGesture sets isExpanded.

- [ ] Expand the quick composer by tapping its text field
  - Location: Next/Next/Features/Todo/TodoView.swift:306 — QuickAddTaskCard
  - Steps: Open To-do > tap inside “Add a task...”.
  - Setup: Any initialized vault.
  - Visibility: Always available, including with an empty draft.
  - Platform: iOS only.
  - Intended observable effect: Reveal date, project, close, and conditional input controls.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: TextField.onTapGesture animates isExpanded = true.

- [ ] Add a quick task with the keyboard submit action
  - Location: Next/Next/Features/Todo/TodoView.swift:311 — QuickAddTaskCard; TodoView.swift:217 — TodoView.createTask
  - Steps: Open To-do > enter a valid description > optionally set project/date > press the keyboard Done/Return submit action.
  - Setup: Linked writable vault; if New Project is selected, supply a nonblank project name.
  - Visibility: Text field is always present.
  - Platform: iOS only.
  - Intended observable effect: Append the task to the selected/general project file, clear composer state, collapse composer, and complete the capture walkthrough step.
  - Priority: High
  - Pre-check: Looks complete; createTask silently returns if the store has no currentGeneralTasksURL.
  - Evidence: onSubmit(addTask) -> TodoView.createTask -> WorkspaceStore.createTask.

- [ ] Expand the quick composer with the plus button
  - Location: Next/Next/Features/Todo/TodoView.swift:313 — QuickAddTaskCard
  - Steps: Open To-do > while the composer is collapsed, tap the circular plus button.
  - Setup: Any initialized vault.
  - Visibility: Always shown.
  - Platform: iOS only.
  - Intended observable effect: Expand the composer without creating a task.
  - Priority: High
  - Pre-check: Looks complete; the icon-only button has no explicit accessibility label in this view.
  - Evidence: Button branches on isExpanded and sets isExpanded = true.

- [ ] Add a quick task with the plus button
  - Location: Next/Next/Features/Todo/TodoView.swift:313 — QuickAddTaskCard; TodoView.swift:217 — TodoView.createTask
  - Steps: Open To-do > expand composer > enter a valid task and any options > tap plus.
  - Setup: Linked writable vault; nonblank description; nonblank project name when New Project is selected.
  - Visibility: Button is disabled while expanded if the description or required new-project name is blank.
  - Platform: iOS only.
  - Intended observable effect: Create the task, reset fields, and collapse the composer.
  - Priority: High
  - Pre-check: Looks complete; no progress state is shown while the asynchronous vault append runs.
  - Evidence: Button calls addTask(); disabled(isExpanded && isAddDisabled).

- [ ] Add or remove a scheduled date in quick add
  - Location: Next/Next/Features/Todo/TodoView.swift:340 — QuickAddTaskCard
  - Steps: Open To-do > expand composer > tap “Add date”; tap the dated chip again to remove it.
  - Setup: Any initialized vault.
  - Visibility: Only while composer is expanded.
  - Platform: iOS only.
  - Intended observable effect: Toggle inclusion of draftScheduledDate and show/hide the compact date picker.
  - Priority: High
  - Pre-check: Looks complete; icon/chip has no explicit accessibility label.
  - Evidence: Button toggles includesScheduledDate.

- [ ] Choose General or an existing project in quick add
  - Location: Next/Next/Features/Todo/TodoView.swift:364 — QuickAddTaskCard
  - Steps: Open To-do > expand composer > tap the project chip > choose General or an existing project.
  - Setup: Any initialized vault; use MULTI_PROJECT to cover non-General choices.
  - Visibility: Only while composer is expanded.
  - Platform: iOS only.
  - Intended observable effect: Change the task’s destination project and update the composer accent.
  - Priority: High
  - Pre-check: Looks complete; inspect for duplicate “General” if projectRoutes itself contains General because projectOptions prepends General.
  - Evidence: Menu buttons assign selectedProjectTitle.

- [ ] Select “New Project…” in quick add
  - Location: Next/Next/Features/Todo/TodoView.swift:366 — QuickAddTaskCard
  - Steps: Open To-do > expand composer > open project menu > choose “New Project…”.
  - Setup: Any initialized writable vault.
  - Visibility: Last item in the project menu.
  - Platform: iOS only.
  - Intended observable effect: Reveal a new-project-name text field and require a name before adding.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Menu button assigns QuickAddTaskCard.newProjectOption.

- [ ] Enter a new project name in quick add
  - Location: Next/Next/Features/Todo/TodoView.swift:412 — QuickAddTaskCard
  - Steps: Open To-do > expand composer > choose New Project… > type a project name.
  - Setup: Linked writable vault.
  - Visibility: Only when selectedProjectTitle == newProjectOption.
  - Platform: iOS only.
  - Intended observable effect: Set the destination name; creating the task creates/uses “01_Projects/<name>.tasks.md”.
  - Priority: High
  - Pre-check: Looks complete; no duplicate-name warning is presented and matching is case-sensitive at the filesystem target fallback.
  - Evidence: TextField binds newProjectTitle; createTask resolves it as projectTitle.

- [ ] Choose the quick-add date
  - Location: Next/Next/Features/Todo/TodoView.swift:402 — QuickAddTaskCard
  - Steps: Open To-do > expand composer > tap Add date > operate the compact date picker.
  - Setup: Any initialized vault.
  - Visibility: Only when includesScheduledDate is true.
  - Platform: iOS only.
  - Intended observable effect: Change draftScheduledDate used on creation.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: DatePicker binds draftScheduledDate.

- [ ] Close/collapse the quick composer
  - Location: Next/Next/Features/Todo/TodoView.swift:388 — QuickAddTaskCard
  - Steps: Open To-do > expand composer > tap the x button.
  - Setup: Any initialized vault; optionally enter draft values first.
  - Visibility: Only while expanded.
  - Platform: iOS only.
  - Intended observable effect: Collapse options while retaining the current draft and option state.
  - Priority: Med
  - Pre-check: Looks complete; retained hidden options/draft should be checked carefully, and the icon-only x lacks an explicit accessibility label.
  - Evidence: Button sets isExpanded = false and does not reset bindings.

IOS TASK ROW

- [ ] Mark a non-recurring task complete or incomplete with its checkbox
  - Location: Next/Next/Features/Todo/TactileTaskRow.swift:49 — TactileTaskRow; Next/Next/Core/Workspace/TaskMutationService.swift:86 — TaskMutationService
  - Steps: Open To-do > expand a project > tap an active task’s circle; find the completed task and tap its checked circle again.
  - Setup: POPULATED_VAULT with one non-recurring task; vault writable.
  - Visibility: Checkbox exists on every task row.
  - Platform: iOS only in the reachable hierarchy.
  - Intended observable effect: Immediately animate checkbox/strike-through, then after 300 ms persist completed/active checkbox and status metadata and reorder by projection.
  - Priority: High
  - Pre-check: Looks complete; the delayed model update is cancelled if the row disappears before 300 ms, so test rapid navigation/filter changes carefully.
  - Evidence: TactileTaskRow.toggleCompletion -> TodoView toggle closure -> workspaceStore.toggleTaskCompletion.

- [ ] Complete a recurring task from its checkbox
  - Location: Next/Next/Features/Todo/TactileTaskRow.swift:49 — TactileTaskRow; Next/Next/Core/Workspace/TaskMutationService.swift:1050 — completeRecurringTask
  - Steps: Open To-do > expand a project > tap the checkbox on a task carrying [repeat: daily/weekly/monthly/yearly].
  - Setup: RECURRING_TASKS covering each cadence, scheduled-anchor and completion-anchor, with writable vault and timezone variants.
  - Visibility: Same checkbox as ordinary completion; recurrence badge is passive.
  - Platform: iOS only in this path.
  - Intended observable effect: Atomically mark the current occurrence completed with completed-at and append a new active occurrence on the computed next date with a new stable ID.
  - Priority: High
  - Pre-check: Looks complete; carefully inspect month-end/year-end/time-zone recurrence and the new occurrence’s destination file.
  - Evidence: toggleTaskCompletion detects recurrence then calls completeRecurringTask.

- [ ] Begin inline task-title editing
  - Location: Next/Next/Features/Todo/TaskRowView.swift:129 — TaskRowView
  - Steps: Open To-do > expand a project > tap a task’s title text.
  - Setup: POPULATED_VAULT.
  - Visibility: Available while the row is not already editing.
  - Platform: iOS only in the reachable hierarchy.
  - Intended observable effect: Replace title text with a focused inline TextField and advertise the task through Handoff.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: onTapGesture(beginEditing); beginEditing posts nextHandoffTaskViewed and sets isEditing.

- [ ] Commit inline task-title editing with keyboard submit
  - Location: Next/Next/Features/Todo/TaskRowView.swift:114,120 — TaskRowView
  - Steps: Open To-do > tap a task title > edit it > press Done/Return.
  - Setup: POPULATED_VAULT with writable source file.
  - Visibility: TextField exists only while isEditing.
  - Platform: iOS only.
  - Intended observable effect: Normalize whitespace and persist a nonblank changed description while retaining metadata tokens.
  - Priority: High
  - Pre-check: Looks complete; blank input silently restores the old title.
  - Evidence: TextField.onSubmit(commitInlineEdit) -> updateTaskDescription.

- [ ] Commit inline task-title editing by moving focus away
  - Location: Next/Next/Features/Todo/TaskRowView.swift:234 — TaskRowView
  - Steps: Open To-do > tap a title > change it > dismiss the keyboard or focus another control.
  - Setup: POPULATED_VAULT.
  - Visibility: Only after inline editing begins.
  - Platform: iOS only.
  - Intended observable effect: Commit the normalized changed title when isEditing becomes false.
  - Priority: High
  - Pre-check: Couldn't fully trace every OS focus-dismiss path; the onChange hook is connected.
  - Evidence: onChange(of: isEditing) calls commitInlineEdit when false.

- [ ] Swipe a task row from the trailing edge
  - Location: Next/Next/Features/Todo/TaskRowView.swift:611 — TaskSwipeModifier
  - Steps: Open To-do > expand a project > swipe a task row left > tap Complete or perform the full swipe.
  - Setup: POPULATED_VAULT; test active, completed, and recurring rows.
  - Visibility: Compiled only on iOS.
  - Platform: iOS only.
  - Intended observable effect: Toggle the task’s completion state; recurring completion creates the next occurrence.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — the action is always labeled “Complete” even on a completed task, but its handler toggles and will mark that task incomplete.
  - Evidence: swipeActions Button("Complete", action: markComplete); markComplete is toggleCompletion.

- [ ] Open the full task-property editor by long press
  - Location: Next/Next/Features/Todo/TaskRowView.swift:223 — TaskRowView
  - Steps: Open To-do > expand a project > press and hold anywhere on a task row for at least 0.5 seconds.
  - Setup: POPULATED_VAULT.
  - Visibility: Entire row has a rectangular hit shape.
  - Platform: iOS only.
  - Intended observable effect: Provide haptic feedback and present the edit-task sheet.
  - Priority: High
  - Pre-check: Looks complete; this gesture overlaps child controls and should be checked carefully on checkbox/title.
  - Evidence: onLongPressGesture -> handleLongPress -> isDetailEditorPresented = true.

- [ ] Dismiss the task-property editor with the sheet drag gesture
  - Location: Next/Next/Features/Todo/TaskRowView.swift:240,261 — TaskRowView
  - Steps: Long-press a task > drag the visible sheet indicator downward.
  - Setup: POPULATED_VAULT.
  - Visibility: Sheet uses medium and large detents with a visible drag indicator.
  - Platform: iOS only.
  - Intended observable effect: Resize or dismiss the editor without invoking Save Changes.
  - Priority: Med
  - Pre-check: Looks complete; unsaved draft values have no confirmation.
  - Evidence: presentationDetents([.medium, .large]) and presentationDragIndicator(.visible).

- [ ] Edit the task name in the property editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:399 — TaskPropertyEditorSheet
  - Steps: Long-press a task > tap Task Name > edit the text.
  - Setup: POPULATED_VAULT.
  - Visibility: Always in the editor.
  - Platform: iOS only.
  - Intended observable effect: Change the in-sheet draft; persistence waits for Save Changes.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: TextField binds draftDescription.

- [ ] Choose General or an existing project in the property editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:410-416 — TaskPropertyEditorSheet
  - Steps: Long-press a task > open Section menu > choose General or another project.
  - Setup: MULTI_PROJECT.
  - Visibility: Always in editor; existing titles are generated dynamically.
  - Platform: iOS only.
  - Intended observable effect: Change selectedProjectTitle; Save Changes moves the task and its subtree if applicable.
  - Priority: High
  - Pre-check: Looks complete; test a parent with nested subtasks because moveTask moves the entire subtree.
  - Evidence: Menu buttons assign selectedProjectTitle; onSave calls moveTask.

- [ ] Start creation of a new project from the task editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:419 — TaskPropertyEditorSheet
  - Steps: Long-press a task > open Section menu > tap “New Project…”.
  - Setup: Linked writable vault.
  - Visibility: Always last in the Section menu.
  - Platform: iOS only.
  - Intended observable effect: Present the New Project alert.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Button sets showingNewProjectAlert = true.

- [ ] Type a new project name in the editor alert
  - Location: Next/Next/Features/Todo/TaskRowView.swift:565 — TaskPropertyEditorSheet
  - Steps: Open New Project… from the task editor > type in Project Name.
  - Setup: Linked writable vault.
  - Visibility: Only while New Project alert is presented.
  - Platform: iOS only.
  - Intended observable effect: Build the proposed project title.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Alert TextField binds newProjectName.

- [ ] Cancel new project creation
  - Location: Next/Next/Features/Todo/TaskRowView.swift:566 — TaskPropertyEditorSheet
  - Steps: Open New Project… alert > optionally type a name > tap Cancel.
  - Setup: Linked vault.
  - Visibility: Only in the New Project alert.
  - Platform: iOS only.
  - Intended observable effect: Clear the draft project name and leave the existing section selection unchanged.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: Cancel sets newProjectName = "".

- [ ] Accept a new project name
  - Location: Next/Next/Features/Todo/TaskRowView.swift:569 — TaskPropertyEditorSheet
  - Steps: Open New Project… alert > enter a nonblank name > tap Create.
  - Setup: Linked writable vault.
  - Visibility: Only in the New Project alert.
  - Platform: iOS only.
  - Intended observable effect: Select the normalized new name; the project file is not created until Save Changes moves the task.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Create is not disabled for blank input; a blank name simply does nothing and dismisses the alert.
  - Evidence: Create normalizes and conditionally assigns selectedProjectTitle.

- [ ] Add or remove a date in the task editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:442 — TaskPropertyEditorSheet
  - Steps: Long-press a task > tap Add date; tap the dated chip again to remove it.
  - Setup: POPULATED_VAULT.
  - Visibility: Always in the Date section.
  - Platform: iOS only.
  - Intended observable effect: Toggle whether Save Changes persists a scheduled date.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Button toggles includesScheduledDate and initializes draft date.

- [ ] Clear a date in the task editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:472 — TaskPropertyEditorSheet
  - Steps: Long-press a dated task > tap Clear.
  - Setup: Task with scheduledDate.
  - Visibility: Only while includesScheduledDate is true.
  - Platform: iOS only.
  - Intended observable effect: Hide the picker and cause Save Changes to remove date/time scheduling metadata.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Clear sets includesScheduledDate = false; updateTaskScheduledDate(nil) removes date/time.

- [ ] Choose a date in the task editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:484 — TaskPropertyEditorSheet
  - Steps: Long-press a task > enable date > interact with the graphical calendar.
  - Setup: POPULATED_VAULT.
  - Visibility: Only while includesScheduledDate is true.
  - Platform: iOS only.
  - Intended observable effect: Change draftScheduledDate.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: graphical DatePicker binds draftScheduledDate.

- [ ] Save changes from the task editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:514 — TaskPropertyEditorSheet
  - Steps: Long-press a task > change one field, then repeat changing name, date, and project together > tap Save Changes.
  - Setup: POPULATED_VAULT, MULTI_PROJECT, writable vault; include a parent task with subtasks.
  - Visibility: Always at bottom of editor.
  - Platform: iOS only.
  - Intended observable effect: Persist changed description/date/project and dismiss.
  - Priority: High
  - Pre-check: Couldn't fully trace safely — changing multiple fields invokes separate asynchronous mutations using closures over the original TaskItem; conflict-safe hashes may make later operations conflict or overwrite, so multi-field saves need careful manual scrutiny.
  - Evidence: onSave sequentially calls updateDescription, updateScheduledDate, and moveTask.

- [ ] Delete a task from the task editor
  - Location: Next/Next/Features/Todo/TaskRowView.swift:532 — TaskPropertyEditorSheet
  - Steps: Long-press a task > tap Delete Task.
  - Setup: POPULATED_VAULT with a disposable task; writable vault.
  - Visibility: Always at bottom of editor.
  - Platform: iOS only.
  - Intended observable effect: Optimistically remove the task, persist line deletion, and dismiss.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — destructive deletion has no confirmation; deleteTask removes only the selected line, so test parent tasks with children for orphan behavior.
  - Evidence: Button calls onDelete then dismiss; TaskMutationService.deleteTask deletes one task ID/line.

MACOS TASK LIST AND QUICK ADD

- [ ] Type in the macOS quick-add field
  - Location: Next/Next/Features/Todo/MacTodoView.swift:59 — MacTodoView
  - Steps: Launch on macOS > choose To-do > click “Add a task...” > type text.
  - Setup: Linked vault.
  - Visibility: Always at top of the task list.
  - Platform: macOS only.
  - Intended observable effect: Set the quick-add draft.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: TextField binds quickAddDescription.

- [ ] Add a macOS quick task with Return
  - Location: Next/Next/Features/Todo/MacTodoView.swift:61 — MacTodoView
  - Steps: To-do > type a nonblank quick-add draft > optionally choose project/date > press Return.
  - Setup: Linked writable vault.
  - Visibility: Quick-add field always shown.
  - Platform: macOS only.
  - Intended observable effect: Append the task, clear the description, turn off the date, and complete capture walkthrough step.
  - Priority: High
  - Pre-check: Looks complete; quickAddProject remains selected after creation.
  - Evidence: onSubmit -> addQuickTask.

- [ ] Choose the macOS quick-add project
  - Location: Next/Next/Features/Todo/MacTodoView.swift:70 — MacTodoView
  - Steps: To-do > open the project picker next to quick add > choose a project.
  - Setup: MULTI_PROJECT.
  - Visibility: Always shown; options include General plus route titles.
  - Platform: macOS only.
  - Intended observable effect: Set the target task file for the next quick task.
  - Priority: High
  - Pre-check: Looks complete; onAppear selects the first project title when any exist, overriding the declared General default.
  - Evidence: Picker binds quickAddProject; onAppear lines 284-286 changes it.

- [ ] Toggle date inclusion in macOS quick add
  - Location: Next/Next/Features/Todo/MacTodoView.swift:79 — MacTodoView
  - Steps: To-do > click the calendar toggle; click again.
  - Setup: Linked vault.
  - Visibility: Always next to project picker.
  - Platform: macOS only.
  - Intended observable effect: Show/hide the quick-add date picker and control whether the task has a date.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Toggle binds hasDate.

- [ ] Choose a macOS quick-add date
  - Location: Next/Next/Features/Todo/MacTodoView.swift:86 — MacTodoView
  - Steps: To-do > enable calendar toggle > operate compact date picker.
  - Setup: Linked vault.
  - Visibility: Only while hasDate is true.
  - Platform: macOS only.
  - Intended observable effect: Change quickAddDate used at creation.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: DatePicker binds quickAddDate.

- [ ] Add a macOS quick task with the plus button
  - Location: Next/Next/Features/Todo/MacTodoView.swift:92 — MacTodoView
  - Steps: To-do > enter a description and options > click plus.
  - Setup: Linked writable vault; nonblank description.
  - Visibility: Always shown and not visually/code-disabled for blank input.
  - Platform: macOS only.
  - Intended observable effect: Add the task and reset description/date.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — the plus button remains enabled on blank input and silently does nothing; it has no explicit accessibility label/help.
  - Evidence: Button(action: addQuickTask); addQuickTask guards nonblank.

- [ ] Expand or collapse a macOS project group
  - Location: Next/Next/Features/Todo/MacTodoView.swift:140 — MacTodoView
  - Steps: To-do > click a project header; click again.
  - Setup: POPULATED_VAULT.
  - Visibility: One header per project group.
  - Platform: macOS only.
  - Intended observable effect: Reveal/hide open and completed task sections.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: onTapGesture mutates uiExpandedProjectGroups.

- [ ] Edit project color from the macOS project context menu
  - Location: Next/Next/Features/Todo/MacTodoView.swift:132-134 — MacTodoView
  - Steps: To-do > right-click a project header > choose Edit Project Color… > choose a color.
  - Setup: POPULATED_VAULT; writable vault.
  - Visibility: Context menu on every project header.
  - Platform: macOS only.
  - Intended observable effect: Open color popover, persist the chosen color, then dismiss.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: context menu sets colorEditingGroup; ProjectPalettePicker callback updates project color.

- [ ] Ask AI about a project from its context menu
  - Location: Next/Next/Features/Todo/MacTodoView.swift:136 — MacTodoView
  - Steps: To-do > right-click a project header > choose Ask AI about this Project.
  - Setup: AI_CONFIGURED; project group exists.
  - Visibility: Context menu on every project header.
  - Platform: macOS only.
  - Intended observable effect: Open the AI inspector if collapsed and start a conversation with a project-review prompt.
  - Priority: Med
  - Pre-check: Couldn't fully trace provider success here; handoff to MacAppRootView.startChatFromTodo is connected.
  - Evidence: startChat(TodoAIHandoffPrompt.project(group.title)).

- [ ] Expand or collapse completed tasks within a macOS project
  - Location: Next/Next/Features/Todo/MacTodoView.swift:178 — MacTodoView
  - Steps: Expand a project containing completed tasks > click the Completed subheader; click again.
  - Setup: COMPLETED_TASKS in at least one expanded project.
  - Visibility: Only when completedTasks is nonempty and project is expanded.
  - Platform: macOS only.
  - Intended observable effect: Reveal/hide completed rows.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: onTapGesture mutates uiExpandedCompletedGroups.

- [ ] Toggle task completion with the macOS checkbox
  - Location: Next/Next/Features/Todo/MacTodoView.swift:503 — MacTaskRow; Next/Next/Core/Workspace/TaskMutationService.swift:86 — TaskMutationService
  - Steps: Expand a project > click a task circle; expand Completed and click the checked circle to reopen.
  - Setup: POPULATED_VAULT; include non-recurring and RECURRING_TASKS.
  - Visibility: Checkbox exists on every open/completed row.
  - Platform: macOS only.
  - Intended observable effect: Toggle ordinary tasks; completing recurring tasks archives current occurrence and appends the next one.
  - Priority: High
  - Pre-check: Looks complete; no explicit accessibility label is supplied on the macOS checkbox.
  - Evidence: Button calls workspaceStore.toggleTaskCompletion(task).

- [ ] Open task editor by double-clicking a macOS row
  - Location: Next/Next/Features/Todo/MacTodoView.swift:315 — MacTodoView.taskRow
  - Steps: To-do > expand a project > double-click a task row.
  - Setup: POPULATED_VAULT.
  - Visibility: Entire row is rectangular hit target.
  - Platform: macOS only.
  - Intended observable effect: Present MacTaskEditorPopover for that task.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: onTapGesture(count: 2) sets editingTask.

- [ ] Open task editor from the macOS context menu
  - Location: Next/Next/Features/Todo/MacTodoView.swift:319 — MacTodoView.taskRow
  - Steps: To-do > right-click a task row > choose Edit Task….
  - Setup: POPULATED_VAULT.
  - Visibility: Context menu on every task row.
  - Platform: macOS only.
  - Intended observable effect: Present MacTaskEditorPopover.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Button sets editingTask.

- [ ] Toggle completion from the macOS task context menu
  - Location: Next/Next/Features/Todo/MacTodoView.swift:325 — MacTodoView.taskRow
  - Steps: To-do > right-click an active task > choose Mark Complete; right-click a completed task > choose Mark Incomplete.
  - Setup: POPULATED_VAULT; include recurring task.
  - Visibility: Dynamic title reflects isCompletedCheckbox only.
  - Platform: macOS only.
  - Intended observable effect: Toggle completion or advance recurring occurrence.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — label uses only isCompletedCheckbox while the action logic also treats effectiveStatus == completed as completed, so metadata-only completed tasks may show the wrong menu title.
  - Evidence: Button label checks task.isCompletedCheckbox; handler calls toggleTaskCompletion.

- [ ] Move a macOS task to another project
  - Location: Next/Next/Features/Todo/MacTodoView.swift:329-337 — MacTodoView.taskRow
  - Steps: To-do > right-click a task > open Move to Project > choose another project.
  - Setup: MULTI_PROJECT; writable vault; include a parent with subtasks.
  - Visibility: Menu shows “No other projects” if none exist.
  - Platform: macOS only.
  - Intended observable effect: Move the task and its descendant subtree to the selected project file.
  - Priority: High
  - Pre-check: Looks complete; test subtree integrity and cross-file conflict handling.
  - Evidence: Menu button calls workspaceStore.moveTask.

- [ ] Ask AI about a macOS task
  - Location: Next/Next/Features/Todo/MacTodoView.swift:345 — MacTodoView.taskRow
  - Steps: To-do > right-click a task > choose Ask AI about this Task.
  - Setup: AI_CONFIGURED; POPULATED_VAULT.
  - Visibility: Context menu on every task.
  - Platform: macOS only.
  - Intended observable effect: Open AI inspector and start a task-planning conversation.
  - Priority: Med
  - Pre-check: Couldn't fully trace AI provider result here; UI handoff is connected.
  - Evidence: startChat(TodoAIHandoffPrompt.task(task)).

- [ ] Delete a macOS task from its context menu
  - Location: Next/Next/Features/Todo/MacTodoView.swift:351 — MacTodoView.taskRow
  - Steps: To-do > right-click a disposable task > choose Delete Task.
  - Setup: POPULATED_VAULT with writable source.
  - Visibility: Context menu on every task.
  - Platform: macOS only.
  - Intended observable effect: Optimistically remove and persist deletion of the selected task line.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — no confirmation and no descendant cleanup when deleting a parent.
  - Evidence: Button calls workspaceStore.deleteTask(taskID:).

- [ ] Reorder macOS tasks by drag and drop
  - Location: Next/Next/Features/Todo/MacTodoView.swift:355-366 — MacTodoView.taskRow; MacTodoView.swift:456-477 — TaskDropDelegate
  - Steps: Expand a project > drag a task row over another task in the same project > drop.
  - Setup: At least two tasks in the same project/file; include nested subtree.
  - Visibility: onDrag/onDrop attached to every task row.
  - Platform: macOS only.
  - Intended observable effect: Reorder task/subtree units in the source file.
  - Priority: High
  - Pre-check: Couldn't fully trace all visual/drop behavior — reorder occurs in dropEntered before performDrop, there is no drop indicator, and cross-project drags are silently ignored.
  - Evidence: TaskDropDelegate.dropEntered calls onMove; reorderTasks persists atomic mutations.

- [ ] Edit task name in the macOS editor popover
  - Location: Next/Next/Features/Todo/MacTodoView.swift:633 — MacTaskEditorPopover
  - Steps: Double-click or context-menu Edit Task > edit Task name.
  - Setup: POPULATED_VAULT.
  - Visibility: Always in editor popover.
  - Platform: macOS only.
  - Intended observable effect: Change draft description until Save.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: TextField binds draftDescription.

- [ ] Choose project in the macOS editor popover
  - Location: Next/Next/Features/Todo/MacTodoView.swift:636 — MacTaskEditorPopover
  - Steps: Open task editor > open Project picker > choose another project.
  - Setup: MULTI_PROJECT.
  - Visibility: Always in editor.
  - Platform: macOS only.
  - Intended observable effect: Set destination for Save.
  - Priority: High
  - Pre-check: Looks complete; no New Project option exists in the macOS editor.
  - Evidence: Picker binds selectedProjectTitle.

- [ ] Toggle schedule-date inclusion in the macOS editor
  - Location: Next/Next/Features/Todo/MacTodoView.swift:643 — MacTaskEditorPopover
  - Steps: Open task editor > click Schedule Date on/off.
  - Setup: POPULATED_VAULT.
  - Visibility: Always in editor.
  - Platform: macOS only.
  - Intended observable effect: Show/hide DatePicker and decide whether Save preserves/removes date.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Toggle binds includesScheduledDate.

- [ ] Choose date in the macOS editor
  - Location: Next/Next/Features/Todo/MacTodoView.swift:646 — MacTaskEditorPopover
  - Steps: Open task editor > enable Schedule Date > choose a date.
  - Setup: POPULATED_VAULT.
  - Visibility: Only while includesScheduledDate is true.
  - Platform: macOS only.
  - Intended observable effect: Change draftScheduledDate.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: compact DatePicker binds draftScheduledDate.

- [ ] Cancel macOS task editing
  - Location: Next/Next/Features/Todo/MacTodoView.swift:651 — MacTaskEditorPopover
  - Steps: Open editor > change fields > click Cancel.
  - Setup: POPULATED_VAULT.
  - Visibility: Always in editor.
  - Platform: macOS only.
  - Intended observable effect: Dismiss without explicitly invoking mutation methods.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: Cancel calls dismiss().

- [ ] Save macOS task edits
  - Location: Next/Next/Features/Todo/MacTodoView.swift:654 — MacTaskEditorPopover
  - Steps: Open editor > change one field, then repeat with name/date/project together > click Save.
  - Setup: POPULATED_VAULT, MULTI_PROJECT, writable vault.
  - Visibility: Always in editor.
  - Platform: macOS only.
  - Intended observable effect: Persist changed description, date, and project and dismiss.
  - Priority: High
  - Pre-check: Couldn't fully trace safely — like iOS, this invokes separate asynchronous mutations from the original captured TaskItem, so multi-field edits may conflict; Save is not disabled when the description is blank and then silently leaves the old description.
  - Evidence: Save sequentially calls updateTaskDescription, updateTaskScheduledDate, moveTask.

- [ ] Choose a project color in the macOS popover
  - Location: Next/Next/Features/Todo/MacTodoView.swift:442 — MacProjectColorPopover; Next/Next/Shared/Components/ProjectPalettePicker.swift:22 — ProjectPalettePicker
  - Steps: Right-click project > Edit Project Color… > click a color circle.
  - Setup: POPULATED_VAULT; writable vault.
  - Visibility: Popover only after context-menu action.
  - Platform: macOS only in this path.
  - Intended observable effect: Persist the palette and close the popover.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: Picker callback calls updateProjectColor then dismiss.

MACOS EXPORT / QUICK LOOK

- [ ] Open the task export toolbar menu
  - Location: Next/Next/Features/Todo/MacTodoView.swift:224 — MacTodoView
  - Steps: To-do > click the toolbar “Export Tasks” icon/menu.
  - Setup: Initialized vault; test both empty and populated task sets.
  - Visibility: macOS To-do toolbar.
  - Platform: macOS only.
  - Intended observable effect: Reveal Export Tasks and Quick Look Export commands.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: ToolbarItem contains Menu with Label("Export Tasks").

- [ ] Export all tasks to a Markdown file
  - Location: Next/Next/Features/Todo/MacTodoView.swift:225,249 — MacTodoView; Next/Next/Features/Todo/TaskDocumentExporter.swift:35 — TaskExportBuilder
  - Steps: To-do > Export Tasks toolbar menu > Export Tasks > choose destination/name in system save panel > Save; repeat and cancel.
  - Setup: POPULATED_VAULT and EMPTY_VAULT; writable export destination.
  - Visibility: Toolbar menu command.
  - Platform: macOS only.
  - Intended observable effect: Create a plain-text Markdown export containing all tasks and date/priority metadata.
  - Priority: Med
  - Pre-check: Looks complete; export uses checkbox state only for completion and omits other metadata such as recurrence, tags, links, hierarchy, time, status-only completion, so compare intended scope carefully.
  - Evidence: TaskExportBuilder.markdown -> fileExporter(defaultFilename: "Next Tasks").

- [ ] Preview the all-task Markdown export
  - Location: Next/Next/Features/Todo/MacTodoView.swift:234,259 — MacTodoView; Next/Next/Features/Todo/TaskDocumentExporter.swift:78 — MacQuickLookPreview
  - Steps: To-do > Export Tasks toolbar menu > Quick Look Export.
  - Setup: POPULATED_VAULT or EMPTY_VAULT.
  - Visibility: Toolbar menu command.
  - Platform: macOS only.
  - Intended observable effect: Create a temporary Markdown file and present it in a 640×480 Quick Look sheet.
  - Priority: Med
  - Pre-check: Looks complete; temporary preview files are not explicitly cleaned up.
  - Evidence: temporaryMarkdownFile sets previewURL; sheet(item:) renders QLPreviewView.

- [ ] Interact with/dismiss the macOS Quick Look export sheet
  - Location: Next/Next/Features/Todo/MacTodoView.swift:259 — MacTodoView; Next/Next/Features/Todo/TaskDocumentExporter.swift:81 — MacQuickLookPreview
  - Steps: Open Quick Look Export > use any Quick Look-native controls shown > close/dismiss the sheet.
  - Setup: A successfully generated preview.
  - Visibility: Only while previewURL is nonnil.
  - Platform: macOS only.
  - Intended observable effect: Inspect the generated Markdown preview and return to To-do.
  - Priority: Low
  - Pre-check: Couldn't fully trace — controls are owned by QLPreviewView/system UI and no explicit close button is supplied in app code.
  - Evidence: QLPreviewView(frame:style:) embedded in sheet(item:).

MACOS BULK ACTIONS — PRESENT IN SOURCE BUT CURRENTLY UNREACHABLE

- [ ] Complete all selected tasks
  - Location: Next/Next/Features/Todo/MacTodoView.swift:729 — BulkActionBarView
  - Steps: Intended path: select multiple tasks in To-do > click Complete All.
  - Setup: At least two selectable tasks.
  - Visibility: Intended only when selectedTaskIDs is nonempty.
  - Platform: macOS only.
  - Intended observable effect: Atomically set checkbox/status completed on selected tasks, then deselect.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — selectedTaskIDs is declared/read/cleared but never populated anywhere, so no human selection path reaches this bar.
  - Evidence: selectedTaskIDs occurrences are only declaration at line 46, visibility/read at 205-206, and clear at 213.

- [ ] Reschedule all selected tasks to today
  - Location: Next/Next/Features/Todo/MacTodoView.swift:739 — BulkActionBarView
  - Steps: Intended path: select multiple tasks > click Today.
  - Setup: At least two selectable tasks, including dated/undated/completed cases.
  - Visibility: Intended only when selectedTaskIDs is nonempty; currently unreachable.
  - Platform: macOS only.
  - Intended observable effect: Add today’s date, set status scheduled, reopen checkbox, and deselect.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — no selection interaction populates selectedTaskIDs; additionally this preserves existing time blocks even though it changes date/status.
  - Evidence: rescheduleSelected builds BatchTaskMutationRequest; no selectedTaskIDs insert/toggle call exists.

- [ ] Set all selected tasks to P1 priority
  - Location: Next/Next/Features/Todo/MacTodoView.swift:749 — BulkActionBarView
  - Steps: Intended path: select multiple tasks > click P1 Priority.
  - Setup: At least two selectable tasks with varied priorities.
  - Visibility: Intended only when selectedTaskIDs is nonempty; currently unreachable.
  - Platform: macOS only.
  - Intended observable effect: Upsert [priority: p1] on each selection and deselect.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — no selection interaction populates selectedTaskIDs.
  - Evidence: setPrioritySelected creates batch requests; selectedTaskIDs has no population call.

- [ ] Deselect all selected tasks
  - Location: Next/Next/Features/Todo/MacTodoView.swift:761 — BulkActionBarView
  - Steps: Intended path: select one or more tasks > click Deselect.
  - Setup: Nonempty task selection.
  - Visibility: Intended only while selection exists; currently unreachable.
  - Platform: macOS only.
  - Intended observable effect: Clear selection and hide bulk bar.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — the same absent selection mechanism prevents this button from appearing.
  - Evidence: onDeselectAll removes all selectedTaskIDs.

MACOS DAILY / WEEKLY REVIEW

- [ ] Open Review Mode from the toolbar
  - Location: Next/Next/Features/Workspace/MacAppRootView.swift:230-236 — MacAppRootView
  - Steps: Launch on macOS > click Review in the main toolbar.
  - Setup: Initialized vault; test with completed, past-due, and staging tasks.
  - Visibility: Main macOS toolbar.
  - Platform: macOS only.
  - Intended observable effect: Present ReviewModeView as a sheet.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: Button sets isReviewModePresented; sheet at MacAppRootView.swift:188.

- [ ] Open Review Mode from the View menu
  - Location: Next/Next/App/NextMacCommands.swift:54 — NextMacCommands
  - Steps: Launch on macOS > menu bar View > Start Review Mode.
  - Setup: Initialized vault.
  - Visibility: macOS View menu.
  - Platform: macOS only.
  - Intended observable effect: Post a notification consumed by MacAppRootView and present review sheet.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: macStartReviewMode notification -> MacAppRootView line 209.

- [ ] Open Review Mode with Command-R
  - Location: Next/Next/App/NextMacCommands.swift:57 — NextMacCommands; Next/Next/Features/Workspace/MacAppRootView.swift:236 — MacAppRootView
  - Steps: Launch on macOS > press Command-R.
  - Setup: Initialized vault.
  - Visibility: Keyboard shortcut is registered on both the menu command and toolbar Review button.
  - Platform: macOS only.
  - Intended observable effect: Present ReviewModeView.
  - Priority: Med
  - Pre-check: Couldn't fully trace shortcut arbitration — Command-R is declared twice for two controls that set/publish the same outcome.
  - Evidence: Two .keyboardShortcut("r", modifiers: .command) declarations.

- [ ] Close Review Mode
  - Location: Next/Next/Features/Todo/MacTodoView.swift:908 — ReviewModeView
  - Steps: Open Review Mode > click Close.
  - Setup: Review sheet open.
  - Visibility: Always in review header.
  - Platform: macOS only.
  - Intended observable effect: Dismiss without applying queued past-due reschedules.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: Close calls dismiss().

- [ ] Jump directly to Accomplishments
  - Location: Next/Next/Features/Todo/MacTodoView.swift:923 — ReviewModeView
  - Steps: Open Review Mode > click “1. Accomplishments”.
  - Setup: Review sheet open; COMPLETED_TASKS helpful.
  - Visibility: Always in the three-step selector.
  - Platform: macOS only.
  - Intended observable effect: Show up to ten completed tasks or the empty message.
  - Priority: Med
  - Pre-check: Looks complete; completedTasks is not filtered to today despite text saying “completed ... today”.
  - Evidence: ForEach ReviewStep button sets currentStep; completedTasks filters all completed tasks.

- [ ] Jump directly to Past-Due Audit
  - Location: Next/Next/Features/Todo/MacTodoView.swift:923 — ReviewModeView
  - Steps: Open Review Mode > click “2. Past-Due Audit”.
  - Setup: Include past-due active tasks, completed past-due tasks, undated tasks.
  - Visibility: Always in step selector.
  - Platform: macOS only.
  - Intended observable effect: Show active tasks whose scheduledDate string is earlier than today.
  - Priority: Med
  - Pre-check: Looks complete; comparison assumes valid sortable ISO date strings.
  - Evidence: step button sets .pastDue; pastDueTasks uses date < todayString.

- [ ] Jump directly to Staging Setup
  - Location: Next/Next/Features/Todo/MacTodoView.swift:923 — ReviewModeView
  - Steps: Open Review Mode > click “3. Staging Setup”.
  - Setup: Include staging backlog tasks and an empty staging backlog.
  - Visibility: Always in step selector.
  - Platform: macOS only.
  - Intended observable effect: Show staging count and Auto-Plan action.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: step button sets .stagingSetup.

- [ ] Navigate backward in Review Mode
  - Location: Next/Next/Features/Todo/MacTodoView.swift:965 — ReviewModeView
  - Steps: Open Review > go to Past-Due or Staging > click Previous.
  - Setup: Review sheet open on step 2 or 3.
  - Visibility: Hidden on Accomplishments.
  - Platform: macOS only.
  - Intended observable effect: Move to the preceding review step.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: ReviewStep(rawValue: currentStep.rawValue - 1).

- [ ] Navigate forward in Review Mode
  - Location: Next/Next/Features/Todo/MacTodoView.swift:977 — ReviewModeView
  - Steps: Open Review > click Next Step from Accomplishments, then from Past-Due.
  - Setup: Review sheet open on step 1 or 2.
  - Visibility: Replaced by Complete Review on Staging Setup.
  - Platform: macOS only.
  - Intended observable effect: Move to the next review step.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: ReviewStep(rawValue: currentStep.rawValue + 1).

- [ ] Queue a past-due task to move to today
  - Location: Next/Next/Features/Todo/MacTodoView.swift:1066 — ReviewModeView
  - Steps: Review Mode > Past-Due Audit > click Move to Today on one or more rows.
  - Setup: At least one active task with scheduledDate before today.
  - Visibility: One button per pastDueTasks row.
  - Platform: macOS only.
  - Intended observable effect: Queue today’s date in pastDueReschedules for later application.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — there is no visible selected/queued state, clicking repeatedly is indistinguishable, and the mutation is not applied until Complete Review on step 3.
  - Evidence: Button only assigns pastDueReschedules[task.id].

- [ ] Complete Review and apply queued reschedules
  - Location: Next/Next/Features/Todo/MacTodoView.swift:989 — ReviewModeView
  - Steps: Queue one or more Move to Today actions > navigate to Staging Setup > click Complete Review.
  - Setup: Past-due tasks; also test no queued changes.
  - Visibility: Only on Staging Setup.
  - Platform: macOS only.
  - Intended observable effect: Batch-apply queued date/status changes and dismiss.
  - Priority: High
  - Pre-check: Looks complete; no success/failure wait occurs before dismiss because applyBatch launches asynchronous work.
  - Evidence: completeReview builds requests, calls workspaceStore.applyBatch, then dismisses.

- [ ] Auto-plan the week from Review Mode
  - Location: Next/Next/Features/Todo/MacTodoView.swift:1093 — ReviewModeView; Next/Next/Core/WorkspaceStore.swift:582 — WorkspaceStore
  - Steps: Review Mode > Staging Setup > click Auto-Plan Week Now.
  - Setup: SCHEDULED_AND_UNSCHEDULED with availability; include no feasible tasks and conflicts.
  - Visibility: Always on Staging Setup, including zero staging tasks.
  - Platform: macOS only.
  - Intended observable effect: Generate scheduling requests, apply them when nonempty, and dismiss review.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — button is enabled when stagingTasks is empty, there is no preview/confirmation, and the sheet dismisses immediately even if planning yields no requests or persistence later fails.
  - Evidence: Button calls workspaceStore.autoPlanWeek() then dismiss().

GLOBAL QUICK-ADD CAPTURE SHEET

- [ ] Open the global Quick Add Task capture sheet
  - Location: Next/Next/Core/Intents/QuickAddTaskIntent.swift:5-12 — QuickAddTaskIntent; Next/Next/ContentView.swift:44-48 — ContentView
  - Steps: Invoke the “Quick Add Task” App Intent/control widget so Next opens.
  - Setup: Install/enable the control widget or invoke the App Intent; initialized vault.
  - Visibility: External/system entry point, not a button inside the task list.
  - Platform: Both (intent declares iOS/macOS availability through its control widget).
  - Intended observable effect: Open the app and present QuickAddCaptureSheetView.
  - Priority: High
  - Pre-check: Couldn't fully trace reliably — the intent posts process-local NotificationCenter and the sheet only listens in ContentView; confirm the intent executes in the same process and the observer is installed before the post.
  - Evidence: QuickAddTaskIntent.perform posts quickAddTaskTriggered; ContentView receives it and sets isQuickAddPresented.

- [ ] Type a task in the global Quick Add sheet
  - Location: Next/Next/Features/Todo/QuickAddCaptureSheetView.swift:14 — QuickAddCaptureSheetView
  - Steps: Open global Quick Add > type in “What needs to be done?”.
  - Setup: Quick Add sheet reachable; linked vault.
  - Visibility: Always at top of sheet.
  - Platform: Both.
  - Intended observable effect: Set a 3–6-line draft.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: TextField binds draftTask.

- [ ] Choose a project in the global Quick Add sheet
  - Location: Next/Next/Features/Todo/QuickAddCaptureSheetView.swift:21 — QuickAddCaptureSheetView
  - Steps: Open global Quick Add > open Project picker > select a project.
  - Setup: MULTI_PROJECT.
  - Visibility: Always in Form.
  - Platform: Both.
  - Intended observable effect: Set projectTitle for save.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — picker iterates workspaceStore.projectTitles without explicitly adding General, while state defaults to “General”; if General is not a route title the selection has no matching picker row.
  - Evidence: Picker selection defaults General; ForEach only workspaceStore.projectTitles.

- [ ] Toggle date inclusion in the global Quick Add sheet
  - Location: Next/Next/Features/Todo/QuickAddCaptureSheetView.swift:27 — QuickAddCaptureSheetView
  - Steps: Open global Quick Add > toggle Schedule Date on/off.
  - Setup: Quick Add sheet open.
  - Visibility: Always in Form.
  - Platform: Both.
  - Intended observable effect: Show/hide DatePicker and determine whether save includes a date.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Toggle binds includesScheduledDate.

- [ ] Choose a date in the global Quick Add sheet
  - Location: Next/Next/Features/Todo/QuickAddCaptureSheetView.swift:30 — QuickAddCaptureSheetView
  - Steps: Open global Quick Add > enable Schedule Date > choose a date.
  - Setup: Quick Add sheet open.
  - Visibility: Only when includesScheduledDate is true.
  - Platform: Both.
  - Intended observable effect: Set draftScheduledDate.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: DatePicker binds draftScheduledDate.

- [ ] Cancel global Quick Add
  - Location: Next/Next/Features/Todo/QuickAddCaptureSheetView.swift:45 — QuickAddCaptureSheetView
  - Steps: Open global Quick Add > enter/change fields > click/tap Cancel.
  - Setup: Quick Add sheet open.
  - Visibility: Toolbar cancellation action.
  - Platform: Both.
  - Intended observable effect: Dismiss without creating a task.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: Cancel calls dismiss().

- [ ] Add a task from global Quick Add
  - Location: Next/Next/Features/Todo/QuickAddCaptureSheetView.swift:50 — QuickAddCaptureSheetView
  - Steps: Open global Quick Add > enter nonblank task > choose project/date > tap Add.
  - Setup: Linked writable vault; nonblank description.
  - Visibility: Toolbar confirmation action; disabled only for blank description.
  - Platform: Both.
  - Intended observable effect: Create the task with selected project/date and dismiss.
  - Priority: High
  - Pre-check: Looks complete aside from the project-picker/default mismatch described above; no progress/error state exists inside the sheet.
  - Evidence: Add -> saveTask -> workspaceStore.createTask -> dismiss.

ORPHANED / UNREACHABLE TASK-SURFACE CODE

- [ ] iOS Quick Look preview modifier
  - Location: Next/Next/Features/Todo/TaskDocumentExporter.swift:94-101 — QuickLookPreviewModifier
  - Steps: No human trigger could be found in the current source.
  - Setup: N/A.
  - Visibility: Defined for iOS but has no call site anywhere in Next/Next.
  - Platform: iOS only.
  - Intended observable effect: Intended to bind a URL into the system quickLookPreview presentation.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — the modifier is never applied, and no iOS task export action sets a preview URL.
  - Evidence: Repository search finds only the type definition and its internal quickLookPreview call.

RECONCILIATION / PASSIVE ITEMS

- Task date pills, warning chips, recurrence badges, rolled-count badges, tags, links, duration text, and subtask progress in TaskRowView are Text-only. In particular, parsed task.links render as Text rather than Link/openURL and are not interactive.
- The empty-task states in TodoView and MacTodoView contain no controls.
- TaskRowView.handleCheckboxToggle at line 317 is dead private code with no call site; the reachable checkbox behavior is TactileTaskRow.toggleCompletion.
- Next/Next/Features/Todo/Components/BulkActionBarView.swift contains no implementation beyond an import/comment placeholder; the actual BulkActionBarView is embedded in MacTodoView.swift.
- MacTodoView.addTask(title:) at line 404 and reorderTasks(fromOffsets:toOffset:) at line 411 have no call sites; the reachable creation/reorder handlers are addQuickTask and reorderTasks(in:...).
- Recurrence, priority, estimate, tags, links, deadlines, time zones, recurrence anchor, stable hierarchy, and raw metadata are displayed or preserved but have no direct edit controls in the Todo task-property editors. Priority only appears in the currently unreachable macOS bulk bar.
- ProjectPalettePicker filters out .none, so a user can change to a named palette but cannot restore the explicit .none/default palette from this control.

TOTAL CHECKLIST ROWS: 87

## 2. Calendar and scheduling

CALENDAR / SCHEDULING OWNERSHIP REPORT
======================================

Scope inspected
---------------
- Next/Next/Features/Schedule/ScheduleView.swift
- Next/Next/Features/Schedule/MacScheduleView.swift
- Next/Next/Features/Schedule/Components/{ScheduleTimelineGrid,ScheduleBlockView,ScheduleGridContainer,StagingPoolDrawer,BottomSheet,PhysicsStagingCard,EditScheduleItemView,WeekPlanPreviewSheet,AvailabilitySettingsSheet}.swift
- Next/Next/Features/Schedule/Models/{ScheduleModels,TimelineLayoutEngine}.swift
- Parent/mobile presentation wiring in Next/Next/Features/Workspace/WorkspaceTabContainerView.swift
- Schedule-related menu wiring in Next/Next/App/NextMacCommands.swift
- Handler/service/model tracing in Next/Next/Core/{WorkspaceStore.swift,Vault/SystemCalendarService.swift,Workspace/AvailabilityModel.swift,Workspace/VaultAvailabilitySettingsStore.swift,Workspace/WeekPlanProposal.swift,Intents/BatchScheduleTasksIntent.swift}

Terminology used in setup:
- POPULATED_VAULT = linked vault with at least one scheduled, incomplete task.
- STAGING_TASKS = linked vault with at least one unscheduled/backlog task eligible for scheduling.
- OVERLAPPING_EVENTS = two or more scheduled blocks whose time intervals overlap on the same date.
- AI/SHORTCUT_WEEK_PLAN_REQUEST = invoke “Plan My Week” App Shortcut/Intent or another surface that calls the week-plan preview request.
- CALENDAR_GRANTED / CALENDAR_DENIED = macOS Calendar full-access permission state.

Important static-inspection cautions
------------------------------------
- iOS ScheduleView creates `days = ScheduleDay.upcoming()` with the default count of 3, then implements the “7” span by taking a prefix of that array. The 7-day control therefore has at most three dates, not seven (`ScheduleView.swift:16,19-21`; `ScheduleModels.swift:26,107-139`).
- The iOS bottom-sheet model defines collapsed/expanded/super-expanded detents and resolution helpers, but BottomSheet renders a fixed height and contains no drag gesture. In current reachable wiring, the tray button opens at `.expanded` and close returns to `.collapsed`; super-expanded appears unreachable (`ScheduleModels.swift:59-105`; `BottomSheet.swift:25-60`; `ScheduleView.swift:139-147`).
- The iOS timeline is vertically scrollable but not horizontally scrollable. Its day-column width floors at 50 points, so multi-day spans can exceed the available width without an explicit horizontal scroll container (`ScheduleTimelineGrid.swift:130-246`; `ScheduleModels.swift:151-159`).
- iOS editing offers independent start/end pickers with no `end > start` guard. Save always constructs and writes an interval. Verify reversed/equal times carefully (`EditScheduleItemView.swift:114-131`).
- macOS block editor clamps `endHour` to 23 but retains `endMinute` computed from the unclamped total; blocks starting late with long duration may be shortened or become oddly represented (`MacScheduleView.swift:1305-1313`).
- macOS external Calendar blocks are deliberately ghost/read-only and have hit testing disabled (`MacScheduleView.swift:727-780`; `SystemCalendarService.swift:99-107`). They should not offer edit/complete/context actions.
- `PhysicsStagingCard` contains a custom momentum-dismiss drag, but repository-wide call-site search finds no use outside its own declaration. Treat it as an orphaned/unreachable interaction, not a currently reachable feature.
- `hourSectors = Array(9...17)` is passed by iOS ScheduleView but ScheduleTimelineGrid renders 0...24 directly; the parameter is unused. The visible timeline is all-day (`ScheduleView.swift:17,64`; `ScheduleTimelineGrid.swift:136,159`).


I. iOS SCHEDULE SCREEN
======================

- [ ] Open the unscheduled staging pool
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:45-52 — ScheduleView`
  - Steps: Open Schedule tab > tap the tray icon labeled “Open staging pool”.
  - Setup: Any initialized vault; use STAGING_TASKS to see cards.
  - Visibility: Always in the iOS Schedule header.
  - Platform: iOS only
  - Intended observable effect: Present the bottom unscheduled tray and move the grid above its expanded height.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `PaperIconButton` -> `toggleSheetDetent()`.

- [ ] Close/collapse the staging pool from the header tray icon
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:45-52,139-147 — ScheduleView`
  - Steps: Open Schedule > open staging pool > tap the header tray icon labeled “Collapse staging pool”.
  - Setup: Staging pool open.
  - Visibility: Header icon label changes while the pool is open.
  - Platform: iOS only
  - Intended observable effect: Remove the tray and return its state to collapsed.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `toggleSheetDetent()`.

- [ ] Close the staging pool with the tray minus button
  - Location: `Next/Next/Features/Schedule/Components/BottomSheet.swift:41-48 — BottomSheet`; wiring `WorkspaceTabContainerView.swift:55-64`
  - Steps: Open Schedule > open staging pool > tap the minus icon at the tray’s top-right.
  - Setup: Staging pool open.
  - Visibility: Only while tray is open.
  - Platform: iOS only
  - Intended observable effect: Close the tray and reset its detent to collapsed.
  - Priority: High
  - Pre-check: Looks complete; icon has no explicit accessibility label in BottomSheet.
  - Evidence: `Button(action: onClose)`.

- [ ] Resize the staging tray between collapsed, expanded, and super-expanded heights
  - Location: `Next/Next/Features/Schedule/Models/ScheduleModels.swift:59-105 — BottomSheetDetent`; `Components/BottomSheet.swift:25-60 — BottomSheet`
  - Steps: Open Schedule > open staging pool > attempt to drag the tray/handle vertically through each detent.
  - Setup: Staging pool open.
  - Visibility: Detent model exists, but no visible drag handle/gesture is wired.
  - Platform: iOS only
  - Intended observable effect: If intended by the model, resize to collapsed/expanded/super-expanded heights.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — no drag gesture or detent-cycling control reaches `resolvedDetent`, `nextExpandedDetent`, or `previousDetent`; current open/close wiring reaches only expanded/collapsed.
  - Evidence: `BottomSheetDetent`; absence of gesture in `BottomSheet.body`.

- [ ] Select the 1-day schedule span
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:152-180 — ScheduleSpanPicker`
  - Steps: Open Schedule > tap “1” in the span control.
  - Setup: Any initialized vault.
  - Visibility: Always below the iOS Schedule title.
  - Platform: iOS only
  - Intended observable effect: Show one date column beginning today.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button` setting `selection = .oneDay`.

- [ ] Select the 2-day schedule span
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:152-180 — ScheduleSpanPicker`
  - Steps: Open Schedule > tap “2”.
  - Setup: Any initialized vault.
  - Visibility: Always below title.
  - Platform: iOS only
  - Intended observable effect: Show today and tomorrow.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button` setting `selection = .twoDay`.

- [ ] Select the 3-day schedule span
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:152-180 — ScheduleSpanPicker`
  - Steps: Open Schedule > tap “3”.
  - Setup: Any initialized vault.
  - Visibility: Always below title.
  - Platform: iOS only
  - Intended observable effect: Show three upcoming date columns.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button` setting `selection = .threeDay`.

- [ ] Select the 7-day/week schedule span
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:16,19-21,152-180 — ScheduleView/ScheduleSpanPicker`; `Models/ScheduleModels.swift:26,107-139`
  - Steps: Open Schedule > tap “7”.
  - Setup: Any initialized vault; preferably scheduled items across seven consecutive dates.
  - Visibility: Always below title.
  - Platform: iOS only
  - Intended observable effect: Show seven upcoming date columns.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — `ScheduleDay.upcoming()` generates only three days by default, so `.week` cannot receive seven columns; grid also has no horizontal ScrollView.
  - Evidence: `days.prefix(scheduleSpan.columnCount)` where `days.count == 3`.

- [ ] Vertically scroll the all-day timeline
  - Location: `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift:130-255 — ScheduleTimelineGrid`
  - Steps: Open Schedule > swipe vertically inside the grid from the automatically selected time toward midnight/noon/evening.
  - Setup: Any initialized vault.
  - Visibility: Timeline canvas.
  - Platform: iOS only
  - Intended observable effect: Move through 00:00–24:00; first appearance auto-scrolls to one hour before the current hour.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `ScrollView(.vertical)` and `verticalProxy.scrollTo(targetHour)`.

- [ ] Mark a scheduled task complete from its calendar card
  - Location: `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift:142-163 — ScheduleBlockView`; wiring `ScheduleTimelineGrid.swift:179-186`
  - Steps: Open Schedule > find a sufficiently wide/tall scheduled task card > tap its circular completion control.
  - Setup: POPULATED_VAULT; use 1-day span and a block at least roughly 48 minutes tall so full labels render.
  - Visibility: Hidden when card width is under 62 points or rendered height is under 58 points.
  - Platform: iOS only
  - Intended observable effect: Toggle task completion and update strike-through/opacity/checkmark state.
  - Priority: High
  - Pre-check: Looks complete, but the button lacks an explicit accessibility label.
  - Evidence: `Button(action: onToggleCompletion)` -> `workspaceStore.toggleCompletion(for:)`.

- [ ] Reopen a completed task from its calendar card
  - Location: `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift:142-163 — ScheduleBlockView`
  - Steps: Open Schedule > find a completed card with its completion control visible > tap the filled circle/checkmark.
  - Setup: Completed scheduled task; use a wide/tall card.
  - Visibility: Same width/height constraints as completion control.
  - Platform: iOS only
  - Intended observable effect: Toggle the task back to incomplete.
  - Priority: High
  - Pre-check: Looks complete, but accessibility naming is absent.
  - Evidence: same `onToggleCompletion`.

- [ ] Open a scheduled item editor by double-tapping a block
  - Location: `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift:199-205,260-267 — ScheduleTimelineGrid`
  - Steps: Open Schedule > double-tap any editable scheduled task card.
  - Setup: POPULATED_VAULT.
  - Visibility: Scheduled task blocks; external calendar blocks are not present on iOS.
  - Platform: iOS only
  - Intended observable effect: Present the “Edit Item” sheet.
  - Priority: High
  - Pre-check: Couldn't fully trace — the block also owns a high-priority long press, so carefully check double-tap arbitration against that gesture and the embedded completion Button.
  - Evidence: `.highPriorityGesture(TapGesture(count: 2))`.

- [ ] Long-press a scheduled item to enter direct-manipulation mode
  - Location: `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift:301-310 — ScheduleBlockView`; state transition `ScheduleTimelineGrid.swift:289-309`
  - Steps: Open Schedule > press and hold a scheduled card for at least 0.3 seconds.
  - Setup: POPULATED_VAULT.
  - Visibility: Any scheduled block.
  - Platform: iOS only
  - Intended observable effect: Lift/scale the selected card, dim other cards, and reveal top/bottom capsules.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `LongPressGesture(minimumDuration: 0.3)` -> `beginEditing`.

- [ ] Move a lifted scheduled item earlier or later on the same day
  - Location: `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift:270-290 — ScheduleBlockView`; persistence `ScheduleTimelineGrid.swift:271-287`
  - Steps: Open Schedule > long-press a card until lifted > drag the card vertically > release.
  - Setup: POPULATED_VAULT.
  - Visibility: Move gesture is attached only while `isLifted`.
  - Platform: iOS only
  - Intended observable effect: Snap start time to 15-minute increments, preserve duration, clamp within 00:00–24:00, and persist the new time.
  - Priority: High
  - Pre-check: Looks complete; only vertical/same-day movement is implemented.
  - Evidence: `conditionalGesture(DragGesture...)` -> `persistDragUpdate`.

- [ ] Resize a lifted scheduled item from its bottom edge
  - Location: `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift:226-255 — ScheduleBlockView`; persistence `ScheduleTimelineGrid.swift:312-328`
  - Steps: Open Schedule > long-press a card > drag the bottom capsule up/down > release.
  - Setup: POPULATED_VAULT.
  - Visibility: Bottom handle appears only in lifted mode.
  - Platform: iOS only
  - Intended observable effect: Change duration in 15-minute increments, minimum 15 minutes, without passing midnight.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: bottom overlay `DragGesture` -> `persistResizeUpdate`.

- [ ] Resize a lifted scheduled item from its top edge
  - Location: `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift:217-225 — ScheduleBlockView`
  - Steps: Open Schedule > long-press a card > attempt to drag the top capsule.
  - Setup: POPULATED_VAULT.
  - Visibility: Top capsule appears in lifted mode.
  - Platform: iOS only
  - Intended observable effect: A visible top handle conventionally suggests changing the start while preserving the end.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — the top capsule has no `contentShape` or gesture; only the bottom capsule is wired.
  - Evidence: top overlay contains visual Capsule only.

- [ ] Filter the unscheduled staging pool by group/day
  - Location: `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift:17-35 — StagingPoolDrawer`
  - Steps: Open Schedule > open staging pool > open “Unscheduled day” menu > choose All days or a named group.
  - Setup: At least two staging groups.
  - Visibility: Picker appears only when `groups.count > 1`.
  - Platform: iOS only
  - Intended observable effect: Filter tray cards independently of the calendar span.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `Picker(selection: $selectedGroupHeader)`.

- [ ] Vertically scroll unscheduled staging tasks
  - Location: `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift:38-54 — StagingPoolDrawer`
  - Steps: Open Schedule > open staging pool with enough tasks to overflow > swipe vertically in the list.
  - Setup: Many STAGING_TASKS.
  - Visibility: Staging tray.
  - Platform: iOS only
  - Intended observable effect: Reveal additional unscheduled tasks.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `ScrollView`.

- [ ] Drag an unscheduled task from the staging pool onto a date/time
  - Location: `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift:61-83 — StagingTaskTile`; drop `ScheduleTimelineGrid.swift:227-242`; handler `ScheduleView.swift:120-123`
  - Steps: Open Schedule > open staging pool > long-drag a task tile to the desired day column/time > release.
  - Setup: STAGING_TASKS; desired day must be among currently rendered dates.
  - Visibility: A draggable tile for every task in the active staging filter.
  - Platform: iOS only
  - Intended observable effect: Add the selected date/time to the task using the drop-resolved time window and complete the schedule walkthrough step.
  - Priority: High
  - Pre-check: Couldn't fully trace — drop location is in a named coordinate space also applied at multiple nested levels; carefully verify the resolved hour, especially after vertical scrolling.
  - Evidence: `.draggable(task.id)` -> `.dropDestination(for: String.self)` -> `scheduleTask`.

- [ ] Observe empty staging-pool feedback
  - Location: `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift:44-51 — StagingPoolDrawer`
  - Steps: Open Schedule > open staging pool when its active filter contains no schedulable tasks.
  - Setup: EMPTY_VAULT, no staging tasks, or choose an empty group.
  - Visibility: Empty active task list.
  - Platform: iOS only
  - Intended observable effect: Show “No schedulable tasks are available right now.”
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `if tasks.isEmpty`.


II. iOS EDIT-SCHEDULED-ITEM SHEET
=================================

- [ ] Delete scheduling metadata from a scheduled item
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:46-49 — EditScheduleItemView`
  - Steps: Open Schedule > double-tap a block > tap Delete.
  - Setup: POPULATED_VAULT.
  - Visibility: Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Remove the task’s timing and dismiss the sheet; the task itself is not deleted.
  - Priority: High
  - Pre-check: Looks complete, but the destructive action has no confirmation and its label “Delete” may imply full task deletion although it calls `removeTaskTiming`.
  - Evidence: `TaskMutationService.shared.removeTaskTiming(for:)`.

- [ ] Edit scheduled item title
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:55-64 — EditScheduleItemView`
  - Steps: Open Schedule > double-tap a block > edit Task title > tap Save.
  - Setup: POPULATED_VAULT.
  - Visibility: Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Replace the task description/title.
  - Priority: High
  - Pre-check: Couldn't fully trace — there is no empty-title validation in the sheet.
  - Evidence: `TextField("Task title")` -> `updateTaskProperties(newDescription:)`.

- [ ] Change scheduled item date
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:67-75 — EditScheduleItemView`
  - Steps: Open Schedule > double-tap a block > open Date picker > choose another date > Save.
  - Setup: POPULATED_VAULT.
  - Visibility: Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Move the task to the chosen date while retaining edited title/time.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `DatePicker(displayedComponents: .date)` -> `newDate`.

- [ ] Change scheduled item start time
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:80-88 — EditScheduleItemView`
  - Steps: Open Schedule > double-tap a block > change Starts > Save.
  - Setup: POPULATED_VAULT.
  - Visibility: Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Persist the selected start.
  - Priority: High
  - Pre-check: Couldn't fully trace — no validation ensures start precedes end.
  - Evidence: start `DatePicker`.

- [ ] Change scheduled item end time
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:90-97 — EditScheduleItemView`
  - Steps: Open Schedule > double-tap a block > change Ends > Save.
  - Setup: POPULATED_VAULT.
  - Visibility: Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Persist the selected end/duration.
  - Priority: High
  - Pre-check: Couldn't fully trace — no validation ensures end follows start.
  - Evidence: end `DatePicker`.

- [ ] Cancel scheduled-item edits
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:104-112 — EditScheduleItemView`
  - Steps: Change fields in Edit Item > tap Cancel.
  - Setup: Edit sheet open.
  - Visibility: Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Dismiss without executing the explicit mutation call.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button("Cancel") { dismiss() }`.

- [ ] Save scheduled-item edits
  - Location: `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift:114-137 — EditScheduleItemView`
  - Steps: Change any title/date/time field > tap Save.
  - Setup: Edit sheet open.
  - Visibility: Edit Item sheet; always enabled.
  - Platform: iOS only
  - Intended observable effect: Update title, date, and interval together, then dismiss.
  - Priority: High
  - Pre-check: Couldn't fully trace — always enabled, including blank title and equal/reversed time selections.
  - Evidence: `Button("Save")` -> `TaskMutationService.shared.updateTaskProperties`.


III. macOS SCHEDULE NAVIGATION, GRID, AND STAGING
=================================================

- [ ] Go to previous day using the toolbar chevron
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:344-348 — MacScheduleView`
  - Steps: Open Schedule > click left chevron.
  - Setup: Any initialized vault.
  - Visibility: macOS Schedule toolbar.
  - Platform: macOS only
  - Intended observable effect: Move the leading/center date back by one calendar day.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `shiftDays(by: -1)`.

- [ ] Go to previous day with Command-[
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:344-348 — MacScheduleView`
  - Steps: Open Schedule > press Command-[.
  - Setup: Schedule view active.
  - Visibility: Toolbar shortcut.
  - Platform: macOS only
  - Intended observable effect: Move back one day.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.keyboardShortcut("[", modifiers: .command)`.

- [ ] Go to next day using the toolbar chevron
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:357-361 — MacScheduleView`
  - Steps: Open Schedule > click right chevron.
  - Setup: Any initialized vault.
  - Visibility: toolbar.
  - Platform: macOS only
  - Intended observable effect: Move the leading/center date forward one day.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `shiftDays(by: 1)`.

- [ ] Go to next day with Command-]
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:357-361 — MacScheduleView`
  - Steps: Open Schedule > press Command-].
  - Setup: Schedule active.
  - Visibility: Toolbar shortcut.
  - Platform: macOS only
  - Intended observable effect: Move forward one day.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.keyboardShortcut("]", modifiers: .command)`.

- [ ] Jump to today using the toolbar button
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:350-355 — MacScheduleView`
  - Steps: Navigate away from today > click Today.
  - Setup: Current leading date is not today.
  - Visibility: toolbar.
  - Platform: macOS only
  - Intended observable effect: Reset the leading date to today.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `centerDate = today`.

- [ ] Jump to today with Command-T
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:350-355 — MacScheduleView`; menu duplicate `Next/Next/App/NextMacCommands.swift:59-62`
  - Steps: With Schedule visible and navigated elsewhere, press Command-T.
  - Setup: Schedule active.
  - Visibility: Keyboard shortcut and View > Jump to Today.
  - Platform: macOS only
  - Intended observable effect: Reset to today.
  - Priority: Med
  - Pre-check: Looks complete, though both the focused toolbar control and app Commands claim Command-T; check dispatch once.
  - Evidence: `.keyboardShortcut("t")` plus `.macJumpToToday`.

- [ ] Choose 1-day span from the toolbar segmented picker
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:365-372 — MacScheduleView`
  - Steps: Open Schedule > choose “1” in Day span.
  - Setup: Any initialized vault.
  - Visibility: toolbar.
  - Platform: macOS only
  - Intended observable effect: Show one day beginning at centerDate.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Picker(selection: $selectedSpan)`.

- [ ] Choose 2-day span from the toolbar segmented picker
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:365-372 — MacScheduleView`
  - Steps: Open Schedule > choose “2”.
  - Setup: Any initialized vault.
  - Visibility: toolbar.
  - Platform: macOS only
  - Intended observable effect: Show two consecutive days.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: span Picker.

- [ ] Choose 3-day span from the toolbar segmented picker
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:365-372 — MacScheduleView`
  - Steps: Open Schedule > choose “3”.
  - Setup: Any initialized vault.
  - Visibility: toolbar.
  - Platform: macOS only
  - Intended observable effect: Show three consecutive days.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: span Picker.

- [ ] Choose 7-day/week span from the toolbar segmented picker
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:365-372 — MacScheduleView`
  - Steps: Open Schedule > choose “7”.
  - Setup: Any initialized vault.
  - Visibility: toolbar.
  - Platform: macOS only
  - Intended observable effect: Show seven consecutive days.
  - Priority: High
  - Pre-check: Looks complete; columns shrink to fit available width.
  - Evidence: span Picker, `visibleDays` generated from selected count.

- [ ] Change schedule span with Command-1/2/3/4 menu shortcuts
  - Location: `Next/Next/App/NextMacCommands.swift:66-84,151-155 — NextMacCommands`; receiver `MacScheduleView.swift:476-480`
  - Steps: From any app tab, press Command-1, -2, -3, or -4; also test View > Show 1 Day/2 Days/3 Days/Week.
  - Setup: App active.
  - Visibility: View menu; global shortcut.
  - Platform: macOS only
  - Intended observable effect: Switch to Schedule and select the corresponding 1/2/3/7-day span.
  - Priority: Med
  - Pre-check: Looks complete; note Command-1 also coexists with Shift-Command-1 for Go > Schedule.
  - Evidence: `selectScheduleSpan` -> `.macSetScheduleSpan`.

- [ ] Go to previous/next day with Command-Left/Command-Right menu shortcuts
  - Location: `Next/Next/App/NextMacCommands.swift:122-130 — NextMacCommands`; receivers `MacScheduleView.swift:470-475`
  - Steps: Open Schedule > press Command-Left, then Command-Right; also test Go menu items.
  - Setup: Schedule view exists/active.
  - Visibility: Go menu/global keyboard shortcuts.
  - Platform: macOS only
  - Intended observable effect: Shift one day backward/forward.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.macPreviousDay` / `.macNextDay`.

- [ ] Vertically scroll the macOS all-day timeline
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:283-331 — MacScheduleView`
  - Steps: Open Schedule > scroll the grid vertically through morning/day/evening.
  - Setup: Any initialized vault.
  - Visibility: grid.
  - Platform: macOS only
  - Intended observable effect: Navigate the 00:00–24:00 timeline; initial position uses the earlier of 8 AM and the first event hour.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `ScrollView(.vertical)` and `scrollToInitialPosition`.

- [ ] Jump back to the live “now” position
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:306-329 — MacScheduleView`
  - Steps: Show a span containing today > scroll until current-time line is offscreen > click Jump to Now.
  - Setup: Today must be one of visibleDays.
  - Visibility: Button appears only after initial scroll, while today is visible and current-time indicator is outside the visible rect.
  - Platform: macOS only
  - Intended observable effect: Scroll the current hour to the center.
  - Priority: Med
  - Pre-check: Looks complete; verify availability on the deployment OS because it uses `onScrollGeometryChange`.
  - Evidence: conditional `Button` -> `scrollProxy.scrollTo`.

- [ ] Expand the Unscheduled staging ribbon
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:601-655 — MacScheduleView`
  - Steps: Open Schedule > click the Unscheduled disclosure label when collapsed.
  - Setup: Any initialized vault.
  - Visibility: Bottom ribbon; defaults expanded when tasks exist and collapsed when empty unless user has changed it.
  - Platform: macOS only
  - Intended observable effect: Reveal horizontal staging chips and task count content.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `DisclosureGroup(isExpanded: stagingExpansionBinding)`.

- [ ] Collapse the Unscheduled staging ribbon
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:601-655 — MacScheduleView`
  - Steps: Click the expanded Unscheduled disclosure label.
  - Setup: Ribbon expanded.
  - Visibility: Bottom ribbon.
  - Platform: macOS only
  - Intended observable effect: Hide staging chips and reduce tray height.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: same DisclosureGroup binding.

- [ ] Horizontally scroll staging chips
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:603-632 — MacScheduleView`
  - Steps: Expand Unscheduled with enough tasks to overflow > horizontally scroll/trackpad-swipe the chip row.
  - Setup: Many STAGING_TASKS.
  - Visibility: Expanded ribbon.
  - Platform: macOS only
  - Intended observable effect: Reveal additional staging tasks.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `ScrollView(.horizontal)`.

- [ ] Drag a macOS staging chip onto a day/time
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:611-616,727-800 — MacScheduleView`
  - Steps: Expand Unscheduled > drag a chip onto a target day column/hour > release.
  - Setup: STAGING_TASKS.
  - Visibility: Staging chip and timeline.
  - Platform: macOS only
  - Intended observable effect: Schedule the task on that date at a 15-minute-snapped start for a fixed 60-minute duration.
  - Priority: High
  - Pre-check: Couldn't fully trace — `dropStagingTask` floors to snap interval and always assigns 60 minutes, ignoring any task estimate; near-day-end resolution relies on `TimelineLayoutEngine.timeWindow`.
  - Evidence: `.draggable(task.id)` -> `.dropDestination` -> `dropStagingTask`.

- [ ] Observe macOS empty staging feedback
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:605-610 — MacScheduleView`
  - Steps: Open/expand Unscheduled with no eligible staging tasks.
  - Setup: EMPTY_VAULT or no unscheduled tasks.
  - Visibility: Expanded staging ribbon.
  - Platform: macOS only
  - Intended observable effect: Show “No unscheduled tasks” and a zero count.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `if unstagingTasks.isEmpty`.


IV. macOS SCHEDULED-BLOCK INTERACTIONS
======================================

- [ ] Mark a block complete with its circular control
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1203-1225 — MacScheduleBlockView`; wiring `749-766`
  - Steps: Open Schedule > click the circle on an incomplete task block.
  - Setup: POPULATED_VAULT.
  - Visibility: All non-ghost task blocks; layout may compress labels.
  - Platform: macOS only
  - Intended observable effect: Mark complete and update checkmark, strike-through, and opacity.
  - Priority: High
  - Pre-check: Looks complete with an explicit accessibility label.
  - Evidence: `completionButton` -> `workspaceStore.toggleCompletion`.

- [ ] Reopen a block with its circular control
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1203-1225 — MacScheduleBlockView`
  - Steps: Click the completion circle on a completed block.
  - Setup: Completed scheduled task.
  - Visibility: non-ghost task block.
  - Platform: macOS only
  - Intended observable effect: Mark incomplete.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: same completion Button.

- [ ] Open block editor by double-clicking the card
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1169-1171 — MacScheduleBlockView`; presentation `406-412`
  - Steps: Open Schedule > double-click a non-ghost block.
  - Setup: POPULATED_VAULT.
  - Visibility: non-ghost block; ghost blocks disable hit testing.
  - Platform: macOS only
  - Intended observable effect: Open Edit Block popover.
  - Priority: High
  - Pre-check: Couldn't fully trace — the same view also installs an unrestricted move DragGesture, so check click/drag recognition carefully.
  - Evidence: `.onTapGesture(count: 2)`.

- [ ] Open block editor from the hover pencil
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1140-1151 — MacScheduleBlockView`
  - Steps: Hover a block > click the pencil at top-right.
  - Setup: POPULATED_VAULT and pointer hover.
  - Visibility: Only while hovered and not adjusting.
  - Platform: macOS only
  - Intended observable effect: Open Edit Block popover.
  - Priority: Med
  - Pre-check: Looks complete; icon button has no explicit accessibility label/help.
  - Evidence: `Button(action: onDoubleClick)`.

- [ ] Open block editor from context menu
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1172-1178 — MacScheduleBlockView`
  - Steps: Right-click/control-click a block > choose Edit.
  - Setup: POPULATED_VAULT.
  - Visibility: non-ghost block context menu.
  - Platform: macOS only
  - Intended observable effect: Open Edit Block popover.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.contextMenu { Button("Edit") }`.

- [ ] Mark complete/incomplete from block context menu
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1172-1178 — MacScheduleBlockView`
  - Steps: Right-click a task block > choose Mark Complete; repeat on completed block using Mark Incomplete.
  - Setup: Scheduled task in each completion state.
  - Visibility: non-ghost block context menu; label is state-dependent.
  - Platform: macOS only
  - Intended observable effect: Toggle task completion.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: state-labeled Button -> `onComplete`.

- [ ] Unschedule a task from block context menu
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1172-1178 — MacScheduleBlockView`; handler `757-761`
  - Steps: Right-click a task block > choose Unschedule.
  - Setup: POPULATED_VAULT.
  - Visibility: non-ghost block.
  - Platform: macOS only
  - Intended observable effect: Remove scheduled date so the task returns to an unscheduled/staging state.
  - Priority: High
  - Pre-check: Couldn't fully trace — handler clears only scheduled date via `updateTaskScheduledDate(...nil)`; carefully inspect whether time/status tokens are also normalized by the mutation service.
  - Evidence: `Button("Unschedule")`.

- [ ] Delete a task from block context menu
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1172-1178 — MacScheduleBlockView`; handler `762`
  - Steps: Right-click a task block > choose Delete.
  - Setup: POPULATED_VAULT.
  - Visibility: non-ghost block.
  - Platform: macOS only
  - Intended observable effect: Delete the underlying task, not merely its timing.
  - Priority: High
  - Pre-check: Looks complete, but there is no confirmation dialog.
  - Evidence: destructive `Button("Delete")` -> `workspaceStore.deleteTask`.

- [ ] Drag a block vertically to reschedule its time
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1169-1172,1236-1240 — MacScheduleBlockView`; adjustment `1006-1041`
  - Steps: Drag the body of a non-ghost block vertically > release.
  - Setup: POPULATED_VAULT.
  - Visibility: non-ghost scheduled blocks.
  - Platform: macOS only
  - Intended observable effect: Preview movement with original-position outline, snap start to 15 minutes, preserve duration, clamp within the day, then persist.
  - Priority: High
  - Pre-check: Looks complete; movement is vertical only and cannot change the date column.
  - Evidence: `moveGesture` -> `CalendarEventAdjustment.moved`.

- [ ] Resize a block from its top edge
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1153-1165,1242-1246 — MacScheduleBlockView`
  - Steps: Hover a block > drag the top capsule up/down > release.
  - Setup: POPULATED_VAULT; block tall enough to acquire/see handles.
  - Visibility: Handles appear only on hover or during adjustment.
  - Platform: macOS only
  - Intended observable effect: Change start in 15-minute increments while preserving end and minimum 15-minute duration.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `resizeStartGesture` -> `CalendarEventAdjustment.resizedFromStart`.

- [ ] Resize a block from its bottom edge
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1153-1165,1248-1252 — MacScheduleBlockView`
  - Steps: Hover a block > drag the bottom capsule > release.
  - Setup: POPULATED_VAULT.
  - Visibility: hover/adjusting.
  - Platform: macOS only
  - Intended observable effect: Change end in 15-minute increments, minimum 15 minutes, clamped to 24:00.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `resizeEndGesture` -> `CalendarEventAdjustment.resizedFromEnd`.


V. macOS NEW EVENT SHEET
========================

- [ ] Open New Event from toolbar
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:399-425 — MacScheduleView`
  - Steps: Open Schedule > click New Event (+).
  - Setup: Linked vault.
  - Visibility: Schedule toolbar.
  - Platform: macOS only
  - Intended observable effect: Present New Event sheet defaulted to the leading date at 9:00–10:00.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button(action: createNewEvent)`.

- [ ] Open New Event with Command-N
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:399-403`; app command `Next/Next/App/NextMacCommands.swift:12-20`
  - Steps: Press Command-N from Schedule and from another tab; also choose File > New Event.
  - Setup: Linked vault/app active.
  - Visibility: global File command and toolbar shortcut.
  - Platform: macOS only
  - Intended observable effect: Switch to Schedule when needed and present New Event.
  - Priority: High
  - Pre-check: Looks complete, though both the view button and Commands claim Command-N; check single presentation.
  - Evidence: `.keyboardShortcut("n")`, `.macRequestNewScheduleEvent`.

- [ ] Enter an event title
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1407-1409 — MacNewScheduleEventSheet`
  - Steps: Open New Event > type into Event title.
  - Setup: New Event sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Set normalized task description; whitespace-only input keeps Create disabled.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `TextField`, `normalizedTitle`, `isValid`.

- [ ] Choose a project for a new event
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1410-1414 — MacNewScheduleEventSheet`
  - Steps: Open New Event > open Project picker > select General or a project.
  - Setup: Use MULTI_PROJECT to test non-General options.
  - Visibility: New Event form.
  - Platform: macOS only
  - Intended observable effect: Route the created task to General or selected project.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Picker("Project")`; General maps to nil.

- [ ] Choose new-event date
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1416 — MacNewScheduleEventSheet`
  - Steps: Open New Event > change Date.
  - Setup: New Event sheet.
  - Visibility: form.
  - Platform: macOS only
  - Intended observable effect: Set scheduled date.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `DatePicker("Date")`.

- [ ] Choose new-event start time
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1417 — MacNewScheduleEventSheet`
  - Steps: Change Starts.
  - Setup: New Event sheet.
  - Visibility: form.
  - Platform: macOS only
  - Intended observable effect: Set interval start.
  - Priority: High
  - Pre-check: Looks complete; invalid ordering disables Create.
  - Evidence: `DatePicker("Starts")`.

- [ ] Choose new-event end time
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1418 — MacNewScheduleEventSheet`
  - Steps: Change Ends, including equal/before/after start boundary states.
  - Setup: New Event sheet.
  - Visibility: form.
  - Platform: macOS only
  - Intended observable effect: Set interval end; Create is enabled only when end > start.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `DatePicker("Ends")`, `isValid`.

- [ ] Cancel new-event creation
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1425-1427 — MacNewScheduleEventSheet`
  - Steps: Enter data > click Cancel.
  - Setup: New Event sheet.
  - Visibility: footer.
  - Platform: macOS only
  - Intended observable effect: Dismiss without invoking onCreate.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: cancel Button -> dismiss.

- [ ] Create a scheduled event
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1429-1441 — MacNewScheduleEventSheet`; handler `417-424`
  - Steps: Enter valid title/date/start/end/project > click Create.
  - Setup: Linked vault; end later than start.
  - Visibility: Create disabled until valid.
  - Platform: macOS only
  - Intended observable effect: Create scheduled task in selected project/date/time and dismiss.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button("Create")` -> `workspaceStore.createScheduledTask`.

- [ ] Submit New Event with Return/default action
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1429-1441 — MacNewScheduleEventSheet`
  - Steps: Complete valid form > press Return.
  - Setup: Valid New Event sheet.
  - Visibility: Create default action.
  - Platform: macOS only
  - Intended observable effect: Same as clicking Create.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.keyboardShortcut(.defaultAction)`.


VI. macOS EDIT BLOCK POPOVER
============================

- [ ] Edit block title in popover
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1287-1289 — MacScheduleBlockEditorPopover`
  - Steps: Open block editor > change Task title > Save.
  - Setup: POPULATED_VAULT.
  - Visibility: Edit Block popover.
  - Platform: macOS only
  - Intended observable effect: Update description when non-empty and different.
  - Priority: High
  - Pre-check: Looks complete; clearing the title silently retains the original rather than disabling Save.
  - Evidence: `TextField` and conditional `updateTaskDescription`.

- [ ] Adjust block start hour
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1290-1294 — MacScheduleBlockEditorPopover`
  - Steps: Open editor > use Start hour Stepper > Save.
  - Setup: Scheduled block.
  - Visibility: popover.
  - Platform: macOS only
  - Intended observable effect: Change start hour within 0...23.
  - Priority: High
  - Pre-check: Couldn't fully trace — combined duration can exceed midnight and Save’s end clamping is suspicious.
  - Evidence: first Start `Stepper`.

- [ ] Adjust block start minute
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1290-1294 — MacScheduleBlockEditorPopover`
  - Steps: Open editor > use Start minute Stepper > Save.
  - Setup: Scheduled block.
  - Visibility: popover.
  - Platform: macOS only
  - Intended observable effect: Change start minute in 15-minute increments.
  - Priority: High
  - Pre-check: Couldn't fully trace — same after-midnight clamp concern.
  - Evidence: second Start `Stepper`.

- [ ] Adjust block duration
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1296-1299 — MacScheduleBlockEditorPopover`
  - Steps: Open editor > use Duration Stepper > Save.
  - Setup: Scheduled block.
  - Visibility: popover.
  - Platform: macOS only
  - Intended observable effect: Set duration from 15 to 480 minutes in 15-minute increments.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed for late-day intervals — Save clamps end hour to 23 rather than 24 and does not normalize duration/end minute.
  - Evidence: duration Stepper; Save interval lines 1305-1312.

- [ ] Cancel block popover edits
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1301-1304 — MacScheduleBlockEditorPopover`
  - Steps: Change fields > click Cancel.
  - Setup: Editor open.
  - Visibility: popover.
  - Platform: macOS only
  - Intended observable effect: Dismiss without explicit mutation.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: cancel Button.

- [ ] Save block popover edits
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:1305-1321 — MacScheduleBlockEditorPopover`
  - Steps: Change title/start/duration > click Save.
  - Setup: Editor open.
  - Visibility: always enabled.
  - Platform: macOS only
  - Intended observable effect: Persist interval and non-empty changed title.
  - Priority: High
  - Pre-check: Couldn't fully trace — always enabled and late-day end calculation can create unexpected interval values.
  - Evidence: `Button("Save")`.


VII. macOS SYSTEM CALENDAR OVERLAY
==================================

- [ ] Request Calendar access and show busy-time overlays
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:389-397,565-580 — MacScheduleView`; `Next/Next/Core/Vault/SystemCalendarService.swift:31-55`
  - Steps: Open Schedule with Calendar access undecided/denied > click Calendar > respond to system permission prompt.
  - Setup: CALENDAR_DENIED/undetermined; system calendars contain timed events.
  - Visibility: toolbar Calendar button uses `calendar.badge.plus` until access granted.
  - Platform: macOS only
  - Intended observable effect: Request full event access; when granted, overlay non-all-day external events; when denied, show “Calendar access was not granted.”
  - Priority: High
  - Pre-check: Looks complete; no route to System Settings is offered after a prior denial.
  - Evidence: `requestCalendarOverlay()` -> `requestCalendarAccess()`.

- [ ] Refresh Calendar busy-time overlays
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:389-397,575-580 — MacScheduleView`
  - Steps: With access granted, modify an event in Calendar.app > return to Next; also click Calendar.
  - Setup: CALENDAR_GRANTED; timed external event.
  - Visibility: toolbar icon is `calendar.badge.checkmark`.
  - Platform: macOS only
  - Intended observable effect: Refetch visible-date external blocks; EventKit change notifications also trigger refresh.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `refreshCalendarOverlay`, `calendarService.changeToken`.

- [ ] Confirm external Calendar blocks are read-only
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:727-780 — MacScheduleView`; `SystemCalendarService.swift:99-107`
  - Steps: Grant Calendar access > locate a “📅” block > try click, double-click, drag, resize, complete, and context-click.
  - Setup: CALENDAR_GRANTED with timed external event.
  - Visibility: ghost blocks.
  - Platform: macOS only
  - Intended observable effect: Display busy time for layout/auto-plan but expose none of Next task actions.
  - Priority: High
  - Pre-check: Looks complete; `.allowsHitTesting(!block.isGhost)` explicitly disables interaction.
  - Evidence: ghost `ScheduleBlock` and hit-testing condition.


VIII. AVAILABILITY SETTINGS (reachable from macOS Schedule)
===========================================================

- [ ] Open Scheduling Availability
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:382-388,426-430 — MacScheduleView`
  - Steps: Open Schedule > click Availability.
  - Setup: Any initialized vault.
  - Visibility: macOS toolbar only.
  - Platform: macOS only
  - Intended observable effect: Present vault-backed availability settings.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Button -> `isAvailabilitySettingsPresented`.

- [ ] Adjust workday start hour
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:26,122-139 — AvailabilitySettingsSheet/StepperTimePicker`
  - Steps: Open Availability > use Workday start hour stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Choose 0...23 start hour.
  - Priority: High
  - Pre-check: Looks complete; stepper labels are hidden and no replacement accessibility labels are supplied.
  - Evidence: hour `Stepper`.

- [ ] Adjust workday start minute
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:26,136 — AvailabilitySettingsSheet`
  - Steps: Open Availability > use Workday start minute stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Choose 00/15/30/45.
  - Priority: High
  - Pre-check: Looks complete; hidden label/accessibility concern.
  - Evidence: minute Stepper.

- [ ] Adjust workday end hour
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:28,122-139 — AvailabilitySettingsSheet`
  - Steps: Use Workday end hour stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Choose 0...23 end hour.
  - Priority: High
  - Pre-check: Looks complete; Save disables when end <= start.
  - Evidence: end StepperTimePicker hour.

- [ ] Adjust workday end minute
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:28,136 — AvailabilitySettingsSheet`
  - Steps: Use Workday end minute stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Choose 00/15/30/45.
  - Priority: High
  - Pre-check: Looks complete; hidden label/accessibility concern.
  - Evidence: minute Stepper.

- [ ] Adjust lunch start hour
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:32,122-139 — AvailabilitySettingsSheet`
  - Steps: Use Lunch start hour stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Change protected lunch start hour.
  - Priority: Med
  - Pre-check: Looks complete; no constraint keeps lunch inside the workday.
  - Evidence: lunch StepperTimePicker hour.

- [ ] Adjust lunch start minute
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:32,136 — AvailabilitySettingsSheet`
  - Steps: Use Lunch start minute stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Change lunch start minute in 15-minute increments.
  - Priority: Med
  - Pre-check: Looks complete; no workday containment constraint.
  - Evidence: lunch minute Stepper.

- [ ] Adjust lunch duration
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:33 — AvailabilitySettingsSheet`
  - Steps: Use Lunch duration stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Set 0...240 minutes in 15-minute increments for Auto-Plan exclusion.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `Stepper(...lunchDurationMinutes...)`.

- [ ] Adjust scheduling buffer
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:37-38 — AvailabilitySettingsSheet`
  - Steps: Use Buffer stepper.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Add 0...120 minutes in 5-minute increments around protected/scheduled blocks when finding free time.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Stepper(...bufferMinutes...)`; use in `AvailabilityModel.freeTimeWindows`.

- [ ] Toggle Sunday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Sun toggle on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 1 from Auto-Plan.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Toggle Monday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Mon on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 2.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Toggle Tuesday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Tue on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 3.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Toggle Wednesday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Wed on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 4.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Toggle Thursday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Thu on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 5.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Toggle Friday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Fri on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 6.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Toggle Saturday as a working day
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:44-50,93-105 — AvailabilitySettingsSheet`
  - Steps: Click Sat on/off.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Include/exclude weekday index 7.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: weekday Toggle.

- [ ] Add a protected-time window
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:52-59 — AvailabilitySettingsSheet`
  - Steps: Click Add under Protected time.
  - Setup: Availability sheet.
  - Visibility: always.
  - Platform: macOS only
  - Intended observable effect: Append a default 15:00–16:00 protected window.
  - Priority: Med
  - Pre-check: Looks complete; duplicates/overlaps are allowed and later merged by availability calculation.
  - Evidence: `Button("Add")`.

- [ ] Adjust protected-time start
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:60-65,107-111,142-155 — AvailabilitySettingsSheet/ProtectedTimePicker`
  - Steps: Add or locate a protected window > use its first stepper.
  - Setup: At least one protected window.
  - Visibility: one control per window.
  - Platform: macOS only
  - Intended observable effect: Change start in 15-minute increments while keeping it at least 15 minutes before end.
  - Priority: Med
  - Pre-check: Looks complete; labels are hidden with no explicit accessibility replacement.
  - Evidence: `protectedStartBinding`.

- [ ] Adjust protected-time end
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:60-65,114-118,142-155 — AvailabilitySettingsSheet/ProtectedTimePicker`
  - Steps: Use a protected window’s second stepper.
  - Setup: At least one protected window.
  - Visibility: one control per window.
  - Platform: macOS only
  - Intended observable effect: Change end in 15-minute increments while keeping it at least 15 minutes after start, up to 24:00.
  - Priority: Med
  - Pre-check: Looks complete; hidden-label accessibility concern.
  - Evidence: `protectedEndBinding`.

- [ ] Remove a protected-time window
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:67-72 — AvailabilitySettingsSheet`
  - Steps: Click the minus-circle beside a protected window.
  - Setup: At least one protected window.
  - Visibility: one icon per window.
  - Platform: macOS only
  - Intended observable effect: Remove that draft window.
  - Priority: Med
  - Pre-check: Looks complete; icon-only Button has no explicit accessibility label and no confirmation.
  - Evidence: destructive Button -> `remove(at:)`.

- [ ] Cancel availability changes
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:77-79 — AvailabilitySettingsSheet`
  - Steps: Change values > click Cancel.
  - Setup: Availability sheet.
  - Visibility: footer.
  - Platform: macOS only
  - Intended observable effect: Dismiss without calling onSave.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: cancel Button.

- [ ] Save availability settings
  - Location: `Next/Next/Features/Schedule/Components/AvailabilitySettingsSheet.swift:80-86 — AvailabilitySettingsSheet`; persistence `Next/Next/Core/WorkspaceStore.swift:299-326`
  - Steps: Make valid changes > click Save; also test invalid work hours and turning off all days.
  - Setup: Linked vault for successful persistence.
  - Visibility: Save disabled if work end <= start or no weekdays selected.
  - Platform: macOS only
  - Intended observable effect: Conflict-safely write `.next/settings.yaml`, update availability, show saved/conflict/error banner, and dismiss after initiating save.
  - Priority: High
  - Pre-check: Couldn't fully trace — sheet dismisses immediately after queuing asynchronous save, including when no vault is linked or the write later conflicts/fails.
  - Evidence: `Button("Save")` -> `saveAvailabilitySettings`.


IX. AUTO-PLAN AND WEEK-PLAN REVIEW (shared review UI; macOS direct toolbar entry)
=================================================================================

- [ ] Start Auto-Plan from macOS toolbar
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:377-380,525-543 — MacScheduleView`
  - Steps: Open Schedule with eligible staging tasks > click Auto-Plan.
  - Setup: STAGING_TASKS with estimates/priorities that fit active working days/free slots; optionally CALENDAR_GRANTED busy time.
  - Visibility: macOS Schedule toolbar.
  - Platform: macOS only
  - Intended observable effect: Switch to 7-day span and present an in-memory review proposal, or show a no-fit banner without writing.
  - Priority: High
  - Pre-check: Looks complete; proposal uses Monday-based `planningWeekDates` around centerDate, while visibleDays begins exactly at centerDate, so review dates may not match the currently displayed seven-day range.
  - Evidence: `autoPlanWeek()` -> `SchedulingConstraintSolver.proposeWeekPlan`.

- [ ] Open week-plan review from “Plan My Week” App Intent/Shortcut
  - Location: `Next/Next/Core/Intents/BatchScheduleTasksIntent.swift:3-15`; consumers `ScheduleView.swift:107-117`, `MacScheduleView.swift:484-494`
  - Steps: Invoke “Plan My Week” from Shortcuts/Siri/system surface > allow Next to open.
  - Setup: STAGING_TASKS with fit; app shortcut available on device.
  - Visibility: external App Intent entry.
  - Platform: Both
  - Intended observable effect: Open Schedule, select week span, and present editable review without writing yet.
  - Priority: High
  - Pre-check: Couldn't fully trace — NotificationCenter delivery from an AppIntent/open-app transition can be timing-sensitive; handlers exist in WorkspaceStore and both schedule roots.
  - Evidence: `.nextBatchScheduleRequested` -> `isWeekPlanPreviewRequested`.

- [ ] Reject the proposed week plan
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:68 — WeekPlanPreviewSheet`
  - Steps: Open Review Week Plan > click/tap Reject.
  - Setup: Active proposal.
  - Visibility: review footer.
  - Platform: Both
  - Intended observable effect: Dismiss without writing placements.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: cancel Button -> dismiss.

- [ ] Re-plan the week
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:69-72 — WeekPlanPreviewSheet`; mac handler `MacScheduleView.swift:458-460`; iOS handler `ScheduleView.swift:103`
  - Steps: Open review > alter/exclude placements if desired > click/tap Re-plan.
  - Setup: Active proposal and eligible tasks.
  - Visibility: review footer.
  - Platform: Both
  - Intended observable effect: Discard current in-memory edits and generate/present a fresh plan.
  - Priority: High
  - Pre-check: Couldn't fully trace — sheet calls `onReplan()` before `dismiss()`; iOS replaces proposal synchronously while the same presentation is dismissing, whereas macOS clears and dispatches replan asynchronously. Carefully compare platforms.
  - Evidence: `Button("Re-plan")`.

- [ ] Include/exclude an individual proposed placement
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:175-203 — PlacementEditor`
  - Steps: Open review > toggle a placement off/on.
  - Setup: Proposal with at least one placement.
  - Visibility: one Toggle per placement.
  - Platform: Both
  - Intended observable effect: Change selected count; disable that row’s day/time editors; omit excluded request from Apply.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Toggle(isOn: $placement.isIncluded)`.

- [ ] Change a proposed placement day with its Picker
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:190-203,215-219 — PlacementEditor`
  - Steps: Open review > open a selected placement’s Day picker > choose a different week date.
  - Setup: Included placement.
  - Visibility: disabled when excluded.
  - Platform: Both
  - Intended observable effect: Move proposal to selected date and re-run validation.
  - Priority: High
  - Pre-check: Looks complete; labels are hidden, relying on Picker’s original “Day” label for accessibility.
  - Evidence: `Picker("Day", selection: dateBinding)`.

- [ ] Edit a proposed placement time range
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:199-203,222-231 — PlacementEditor`
  - Steps: Open review > edit time text (for example 09:00-10:00) > enter valid and invalid formats.
  - Setup: Included placement.
  - Visibility: disabled when excluded.
  - Platform: Both
  - Intended observable effect: Update proposal only when the normalized text parses exactly; show issue/disable Apply for invalid/conflicting state.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed for invalid text feedback — invalid edits remain only in local `timeWindow` and do not update the placement, so validation can continue to reflect the last valid interval instead of the visible invalid text.
  - Evidence: `TextField` binding setter guards exact `TimeIntervalBlock` normalization.

- [ ] Drag a proposal chip to another day
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:127-172 — WeekPlanDayColumn/PlacementChip`
  - Steps: Open review > drag a chip in the horizontal week overview onto another day column.
  - Setup: Included placement; target date in week.
  - Visibility: only included placements appear as chips.
  - Platform: Both
  - Intended observable effect: Change proposed date while preserving time and re-run validation.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `.draggable(id)` -> day `.dropDestination`.

- [ ] Horizontally scroll the week overview
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:90-110 — WeekPlanPreviewSheet`
  - Steps: Open review > horizontally scroll the seven day columns.
  - Setup: Active proposal.
  - Visibility: top overview.
  - Platform: Both
  - Intended observable effect: Reach all week days/drop targets.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `ScrollView(.horizontal)`.

- [ ] Vertically scroll the placement editor List
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:49-65 — WeekPlanPreviewSheet`
  - Steps: Open a proposal with many placements > scroll the List.
  - Setup: Many eligible STAGING_TASKS.
  - Visibility: central placement list.
  - Platform: Both
  - Intended observable effect: Reach every placement editor.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: SwiftUI `List`.

- [ ] Apply selected week-plan placements
  - Location: `Next/Next/Features/Schedule/Components/WeekPlanPreviewSheet.swift:74-83 — WeekPlanPreviewSheet`; handlers `ScheduleView.swift:90-101`, `MacScheduleView.swift:443-456`
  - Steps: Review/edit selections until valid > click/tap Apply N Placements.
  - Setup: At least one included placement; no validation issues; linked vault.
  - Visibility: disabled at zero selected or any included validation issue.
  - Platform: Both
  - Intended observable effect: Conflict-safely batch-write selected task placements; dismiss only on success; otherwise retain review and show a banner.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Apply Button -> `applyBatchAndWait`.

- [ ] Observe validation for inactive day, invalid time, busy/protected conflict, overlap, and buffer boundaries
  - Location: `Next/Next/Core/Workspace/WeekPlanProposal.swift:41-85 — WeekPlanProposal.validationIssues`; display `WeekPlanPreviewSheet.swift:205-209`
  - Steps: In review, move/edit included placements into each invalid state and then back to a valid boundary.
  - Setup: Configure inactive weekdays, protected/lunch windows, buffer, existing Next blocks, external Calendar blocks on macOS, and multiple proposals competing for a slot.
  - Visibility: orange issue label under affected included row; Apply disabled while any issue exists.
  - Platform: Both (external Calendar busy-time portion macOS only)
  - Intended observable effect: Show one issue per placement and prevent Apply until all included placements fit.
  - Priority: High
  - Pre-check: Looks complete for stored placement values; visible invalid text caveat described above.
  - Evidence: `validationIssues(existingSchedule:availability:)`.


X. NON-INTERACTIVE BUT MANUALLY OBSERVABLE CALENDAR STATES
==========================================================

- [ ] Inspect all-day gridlines, headers, time labels, today badge, and current-time indicator on iOS
  - Location: `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift:91-167,213-218,343-377 — ScheduleTimelineGrid`
  - Steps: Open Schedule in light/dark mode > scroll across midnight/noon/current time; change span.
  - Setup: Any initialized vault; today visible.
  - Visibility: timeline.
  - Platform: iOS only
  - Intended observable effect: Fixed date header, hourly grid/ruler 00:00–24:00, today badge, and 30-second-updated current-time line only in today’s column.
  - Priority: Med
  - Pre-check: Looks complete; passed `hourSectors` 9...17 is unused.
  - Evidence: header/ruler/grid `ForEach(0...24)`, `ScheduleTimelineNowIndicator`.

- [ ] Inspect macOS hourly/half-hour gridlines, date headers, today styling, and current-time indicator
  - Location: `Next/Next/Features/Schedule/MacScheduleView.swift:658-725,680-702,802-833 — MacScheduleView`
  - Steps: Open Schedule in light/dark mode > change spans > scroll through current time.
  - Setup: Any initialized vault.
  - Visibility: timeline; now line only on today.
  - Platform: macOS only
  - Intended observable effect: Hour labels, hour and half-hour rules, today-styled header, and minute-updated current-time line/label.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `timelineGrid`, `dateHeaderBar`, `currentTimeLine`.

- [ ] Inspect overlapping-event layout and interaction targeting
  - Location: `Next/Next/Features/Schedule/Models/TimelineLayoutEngine.swift — TimelineLayoutEngine`; iOS wiring `ScheduleTimelineGrid.swift:149-210`; macOS wiring `MacScheduleView.swift:727-769`
  - Steps: Create OVERLAPPING_EVENTS with partial/full/nested overlaps > inspect widths/order > operate each card independently.
  - Setup: OVERLAPPING_EVENTS, including narrow and short cards.
  - Visibility: same-day column.
  - Platform: Both
  - Intended observable effect: Place overlaps into separate columns without losing individual completion/edit/drag targets.
  - Priority: High
  - Pre-check: Couldn't fully trace — layout engine is wired on both platforms, but iOS hides completion on narrow/short cards and relies on double-tap/long-press gestures.
  - Evidence: `layoutParameters`, `sortedBlocks`, overlap width/index.

- [ ] Inspect midnight and minimum-duration boundaries for direct manipulation
  - Location: iOS `ScheduleBlockView.swift:243-251,280-287`; macOS `MacScheduleView.swift:57-127`
  - Steps: Move/resize blocks near 00:00 and 24:00; shrink to minimum; try movement that would cross midnight.
  - Setup: Scheduled tasks at day boundaries.
  - Visibility: lifted iOS block / hovered macOS block.
  - Platform: Both
  - Intended observable effect: Snap to 15 minutes, preserve legal ordering, minimum 15 minutes, and stay in the same day.
  - Priority: High
  - Pre-check: Looks complete for gesture paths; macOS popover has a separate late-day end-clamp concern.
  - Evidence: clamp calculations in `ScheduleBlockView` and `CalendarEventAdjustment`.


XI. ORPHANED / UNREACHABLE / CROSS-OWNER NOTES
===============================================

- [ ] Momentum-dismiss a staging card by a fast downward flick
  - Location: `Next/Next/Features/Schedule/Components/PhysicsStagingCard.swift:7-74 — PhysicsStagingCard`
  - Steps: No reachable human path found; if a future/cross-branch call site exists, flick the wrapped staging card downward rapidly.
  - Setup: Component must first be wired into a visible surface.
  - Visibility: No repository call site outside its own declaration.
  - Platform: Both (component compiles shared)
  - Intended observable effect: Call `onMomentumDismiss` above 1,200 pt/s; otherwise spring home.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — orphaned component, so interaction is currently unreachable.
  - Evidence: repository-wide `PhysicsStagingCard` search returns definition only.

- [ ] Appearance settings button in iOS Schedule header
  - Location: `Next/Next/Features/Schedule/ScheduleView.swift:54 — ScheduleView`
  - Steps: Open Schedule > activate Appearance icon.
  - Setup: Any initialized vault.
  - Visibility: iOS Schedule header.
  - Platform: iOS only
  - Intended observable effect: Delegated to Settings/Appearance ownership area.
  - Priority: Low
  - Pre-check: Couldn't fully trace in this ownership report — custom component is owned by the settings audit.
  - Evidence: `AppearanceSettingsButton()`.

- [ ] Handoff/deep-link navigation to a schedule date
  - Location: `ScheduleView.swift:112-117`; `MacScheduleView.swift:489-497`; `WorkspaceTabContainerView.swift:131-133`; `ContentView.swift:58-78`
  - Steps: Continue a Schedule Handoff activity on the other platform.
  - Setup: Same app/vault on two devices with Handoff enabled.
  - Visibility: system Handoff surface.
  - Platform: Both
  - Intended observable effect: Switch to Schedule and advertise viewed schedule context.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed for date restoration — request handlers switch tabs, but do not apply a handed-off date to `centerDate`; iOS Schedule always starts from today.
  - Evidence: `.nextHandoffScheduleRequested` only changes active/selected tab.

Count
-----
117 source-backed checklist rows total (canonical count from lines beginning `- [ ]`).

## 3. Settings, onboarding, and AI workspace

AUDIT REPORT — OWNERSHIP AREAS 4, 7, 8, AND RELATED AREA 11

Scope notes
- Static enumeration only. Nothing below is claimed working, tested, passing, or verified.
- “Both” means the shared non-macOS root (iOS/visionOS) and macOS target compile the underlying view unless a narrower platform is stated.
- AvailabilitySettingsSheet is intentionally excluded because it is rooted in MacScheduleView and is schedule-owned under the assignment split.
- Passive banners/alerts are documented with the interaction that produces or dismisses them; TransientBannerView itself has no control.
- Dynamic ForEach controls are one checklist row per repeated control type, with the test step requiring repetition for every visible item/provider.

===============================================================================
4. SETTINGS / PREFERENCES
===============================================================================

- [ ] Open Settings from the To-do screen gear
  - Location: `Next/Next/Shared/Components/AppearanceSettingsButton.swift:7 — AppearanceSettingsButton`; caller `Next/Next/Features/Todo/TodoView.swift:32 — TodoView`
  - Steps: Launch Next > link/restore a vault > open To-do > tap/click the gear button.
  - Setup: POPULATED_VAULT or EMPTY_VAULT, but workspace must be linked.
  - Visibility: To-do header.
  - Platform: Both.
  - Intended observable effect: Present the unified Settings sheet.
  - Priority: Med
  - Pre-check: Looks complete; shared button sets the app-level presentation binding.
  - Evidence: `appearanceController.presentSettings()`; `NextApp` sheets at lines 25 and 69.

- [ ] Open Settings from the Schedule screen gear
  - Location: `Next/Next/Shared/Components/AppearanceSettingsButton.swift:7 — AppearanceSettingsButton`; caller `Next/Next/Features/Schedule/ScheduleView.swift:54 — ScheduleView`
  - Steps: Launch Next > open Schedule > tap/click the gear button.
  - Setup: Linked workspace.
  - Visibility: Shared Schedule header; the macOS schedule has a separate structure and does not call this button.
  - Platform: iOS/visionOS shared Schedule only.
  - Intended observable effect: Present the unified Settings sheet.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `appearanceController.presentSettings()`.

- [ ] Open Settings from the AI Chat toolbar gear
  - Location: `Next/Next/Shared/Components/AppearanceSettingsButton.swift:7 — AppearanceSettingsButton`; caller `Next/Next/Features/AI/AIWorkspaceView.swift:43 — AIWorkspaceView`
  - Steps: Launch Next > open AI Chat > tap/click the gear button in the primary toolbar.
  - Setup: Linked workspace; AI may be configured or unavailable.
  - Visibility: AI Chat toolbar.
  - Platform: Both.
  - Intended observable effect: Present the unified Settings sheet.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `appearanceController.presentSettings()`.

- [ ] Open Settings from first-launch onboarding
  - Location: `Next/Next/Features/Onboarding/OnboardingView.swift:12 — OnboardingView`; implementation `Next/Next/Shared/Components/AppearanceSettingsButton.swift:7`
  - Steps: Launch with no restored workspace > tap/click the gear in the “Welcome to Next” header.
  - Setup: EMPTY/UNLINKED workspace state.
  - Visibility: Only while `workspaceStore.isInitialized == false`.
  - Platform: Both.
  - Intended observable effect: Present Settings before a workspace is linked.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: `AppearanceSettingsButton()` and app-level Settings sheet.

- [ ] Open Settings from the unavailable-AI disclosure banner
  - Location: `Next/Next/Features/AI/AIWorkspaceView.swift:63 — AIWorkspaceView.privacyBanner`
  - Steps: Configure no usable AI source > open AI Chat > tap/click the “Add an API key or enable Apple Intelligence…” banner.
  - Setup: AI_UNCONFIGURED, or Apple Intelligence selected but ineligible.
  - Visibility: Only when `executionMode == .unavailable`.
  - Platform: Both.
  - Intended observable effect: Present Settings at its unified top, where the AI section can be reached by scrolling.
  - Priority: High
  - Pre-check: Looks complete, but it does not deep-link or scroll directly to the AI section.
  - Evidence: `Button(action: appearanceController.presentSettings)` at line 66.

- [ ] Open the native macOS Settings window
  - Location: `Next/Next/NextApp.swift:51 — NextApp Settings scene`
  - Steps: On macOS, choose Next > Settings… from the application menu (normally Command-comma).
  - Setup: None; app running.
  - Visibility: System-provided macOS application menu command.
  - Platform: macOS only.
  - Intended observable effect: Open a dedicated Settings window containing the same SettingsSheet.
  - Priority: Med
  - Pre-check: Looks complete; the scene is declared, though its system-generated shortcut is not explicit in source.
  - Evidence: `Settings { SettingsSheet() }`.

- [ ] Close unified Settings with the explicit close button
  - Location: `Next/Next/Shared/Components/SettingsSheet.swift:64 — SettingsSheet.header`
  - Steps: Open Settings from any in-app gear/banner > tap/click the X (“Close settings”).
  - Setup: Settings presented as a sheet.
  - Visibility: Top-right of Settings content.
  - Platform: Both.
  - Intended observable effect: Dismiss the current Settings presentation.
  - Priority: Low
  - Pre-check: Looks complete for sheet presentation; check carefully in the standalone macOS Settings scene because `dismiss()` semantics can differ for a Settings window.
  - Evidence: `dismiss()` at line 70.

- [ ] Select System appearance in Settings
  - Location: `Next/Next/Shared/Components/SettingsSheet.swift:75 — SettingsSheet.appearanceOption`; mode definition `Next/Next/Core/Appearance/AppearanceController.swift:4`
  - Steps: Open Settings > Appearance > select System.
  - Setup: Any.
  - Visibility: Always.
  - Platform: Both.
  - Intended observable effect: Follow the device/system color scheme and persist `Next.appearanceMode = system`.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `appearanceController.mode = mode`; `preferredColorScheme` returns nil for `.system`.

- [ ] Select Light appearance in Settings
  - Location: `Next/Next/Shared/Components/SettingsSheet.swift:75 — SettingsSheet.appearanceOption`
  - Steps: Open Settings > Appearance > select Light.
  - Setup: Any; use a dark system appearance to make the effect obvious.
  - Visibility: Always.
  - Platform: Both.
  - Intended observable effect: Force the app’s warm light theme and persist it.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.light` maps to `.preferredColorScheme(.light)` in `AppearanceController.swift:27`.

- [ ] Select Dark appearance in Settings
  - Location: `Next/Next/Shared/Components/SettingsSheet.swift:75 — SettingsSheet.appearanceOption`
  - Steps: Open Settings > Appearance > select Dark.
  - Setup: Any; use a light system appearance to make the effect obvious.
  - Visibility: Always.
  - Platform: Both.
  - Intended observable effect: Force the app’s warm dark theme and persist it.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `.dark` maps to `.preferredColorScheme(.dark)` in `AppearanceController.swift:27`.

- [ ] Change appearance from the macOS Appearance menu
  - Location: `Next/Next/App/NextMacCommands.swift:94 — NextMacCommands`
  - Steps: On macOS, open the Appearance menu > choose System, Light, then Dark one at a time.
  - Setup: Any.
  - Visibility: macOS menu bar; three dynamic picker options.
  - Platform: macOS only.
  - Intended observable effect: Apply and persist the chosen appearance without opening Settings.
  - Priority: Med
  - Pre-check: Looks complete; the picker binds directly to the same controller used by the Settings sheet.
  - Evidence: `Picker("Appearance", selection: $appearanceController.mode)`.

- [ ] Replay the getting-started tour
  - Location: `Next/Next/Shared/Components/SettingsSheet.swift:34 — SettingsSheet`
  - Steps: Open Settings > scroll to Walkthrough > choose “Replay getting started tour.”
  - Setup: Linked workspace; tour may already have been completed or skipped.
  - Visibility: Always within Settings.
  - Platform: Both.
  - Intended observable effect: Present the tour welcome sheet again and clear any active coachmark.
  - Priority: Med
  - Pre-check: Looks complete; replay does not clear the persisted completion flag, but explicitly presents the sheet anyway.
  - Evidence: `walkthroughController.replay()` sets `isWelcomePresented = true`, `activeStep = nil`.

- [ ] Choose Apple Intelligence as the AI source
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:115 — AISettingsSheet.sourcePreferenceSection`
  - Steps: Open Settings > AI Model & API Keys > choose “Apple Intelligence (Free).”
  - Setup: Test once on an eligible device and once with Apple Intelligence unavailable.
  - Visibility: Always.
  - Platform: Both, subject to OS/framework support.
  - Intended observable effect: Persist Apple Intelligence as the preferred source; show an Available/Unavailable status card and hide provider key cards.
  - Priority: High
  - Pre-check: Looks complete as a preference selector; selecting it remains allowed when ineligible, which intentionally leaves AI surfaces unavailable.
  - Evidence: `sourcePreferenceRaw = preference.rawValue`; eligibility at `AITierRouter.checkAppleIntelligenceEligibility()`.

- [ ] Choose “My API Key” as the AI source
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:121 — AISettingsSheet.sourcePreferenceSection`
  - Steps: Open Settings > AI Model & API Keys > choose “My API Key.”
  - Setup: Any.
  - Visibility: Always.
  - Platform: Both.
  - Intended observable effect: Persist BYOK mode and reveal active-provider selection plus Anthropic/OpenAI/Gemini credential cards.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `sourcePreferenceRaw = preference.rawValue`; branch at lines 70–79.

- [ ] Select Anthropic as active provider
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:218 — AISettingsSheet.activeProviderSection`
  - Steps: Open Settings > select My API Key > open Active provider > choose Anthropic.
  - Setup: AI source set to My API Key.
  - Visibility: BYOK mode only.
  - Platform: Both.
  - Intended observable effect: Persist Anthropic as the provider used for subsequent AI requests.
  - Priority: High
  - Pre-check: Looks complete; selection does not require a stored key, so AI can become unavailable until a key is supplied.
  - Evidence: binding writes `selectedProviderRaw`; router loads the selected provider in `AITierRouter.swift:118`.

- [ ] Select OpenAI as active provider
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:218 — AISettingsSheet.activeProviderSection`
  - Steps: Open Settings > select My API Key > Active provider > choose OpenAI.
  - Setup: AI source set to My API Key.
  - Visibility: BYOK mode only.
  - Platform: Both.
  - Intended observable effect: Persist OpenAI as the provider used for subsequent AI requests.
  - Priority: High
  - Pre-check: Looks complete; selection does not require a stored key.
  - Evidence: `.tag(provider)` and `selectedProviderRaw`.

- [ ] Select Google Gemini as active provider
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:218 — AISettingsSheet.activeProviderSection`
  - Steps: Open Settings > select My API Key > Active provider > choose Google Gemini.
  - Setup: AI source set to My API Key.
  - Visibility: BYOK mode only.
  - Platform: Both.
  - Intended observable effect: Persist Gemini as the provider used for subsequent AI requests.
  - Priority: High
  - Pre-check: Couldn't fully trace against the live service; code uses a hard-coded `gemini-3.5-flash:generateContent` endpoint in `AIServiceFactory.swift:75`, so check current provider compatibility carefully.
  - Evidence: provider tag plus `AIProvider.endpoint`.

- [ ] Enter or edit an Anthropic API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:299 — AISettingsSheet.keyField`
  - Steps: Open Settings > My API Key > Anthropic > focus API key field > type/paste/edit a key.
  - Setup: BYOK mode.
  - Visibility: Anthropic provider card; secure by default, plain text when revealed.
  - Platform: Both.
  - Intended observable effect: Update the draft and store each edit in Keychain.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or risky: the field persists on every character change, before “Save Key,” and silently swallows persistence failures in `persistKey`.
  - Evidence: binding setter calls `persistKey(for:)` at lines 303–305.

- [ ] Enter or edit an OpenAI API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:299 — AISettingsSheet.keyField`
  - Steps: Open Settings > My API Key > OpenAI > focus API key field > type/paste/edit a key.
  - Setup: BYOK mode.
  - Visibility: OpenAI provider card.
  - Platform: Both.
  - Intended observable effect: Update the draft and store each edit in Keychain.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or risky: persistence happens on every edit and errors are not surfaced from `persistKey`.
  - Evidence: `keyDrafts[provider] = newValue; persistKey(for: provider)`.

- [ ] Enter or edit a Google Gemini API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:299 — AISettingsSheet.keyField`
  - Steps: Open Settings > My API Key > Google Gemini > focus API key field > type/paste/edit a key.
  - Setup: BYOK mode.
  - Visibility: Gemini provider card.
  - Platform: Both.
  - Intended observable effect: Update the draft and store each edit in Keychain.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or risky: persistence happens on every edit and errors are not surfaced from `persistKey`.
  - Evidence: key binding setter at lines 301–306.

- [ ] Reveal/hide the Anthropic API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:251 — AISettingsSheet.providerCard`
  - Steps: Open Settings > My API Key > Anthropic > tap/click eye > tap/click again.
  - Setup: Prefer a non-empty Anthropic draft.
  - Visibility: Anthropic provider card.
  - Platform: Both.
  - Intended observable effect: Swap between SecureField and plain TextField without changing the key.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `toggleVisibility(for:)`; field branch at lines 309–323.

- [ ] Reveal/hide the OpenAI API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:251 — AISettingsSheet.providerCard`
  - Steps: Open Settings > My API Key > OpenAI > tap/click eye twice.
  - Setup: Prefer a non-empty OpenAI draft.
  - Visibility: OpenAI provider card.
  - Platform: Both.
  - Intended observable effect: Swap secure/plain presentation while preserving the draft.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: provider-specific membership in `revealedProviders`.

- [ ] Reveal/hide the Google Gemini API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:251 — AISettingsSheet.providerCard`
  - Steps: Open Settings > My API Key > Google Gemini > tap/click eye twice.
  - Setup: Prefer a non-empty Gemini draft.
  - Visibility: Gemini provider card.
  - Platform: Both.
  - Intended observable effect: Swap secure/plain presentation while preserving the draft.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `toggleVisibility(for:)`.

- [ ] Save the Anthropic API key explicitly
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:265 — AISettingsSheet.providerCard`
  - Steps: Enter an Anthropic key > choose Save Key.
  - Setup: BYOK mode; test non-empty and whitespace/empty drafts.
  - Visibility: Anthropic provider card.
  - Platform: Both.
  - Intended observable effect: Store a non-empty key or delete an empty/whitespace key; update status and emit success sensory feedback.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or misleading: “Connected” is set from key non-emptiness and does not represent network validation; typing already persisted the key before Save.
  - Evidence: `saveKey(for:)` lines 368–384.

- [ ] Save the OpenAI API key explicitly
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:265 — AISettingsSheet.providerCard`
  - Steps: Enter an OpenAI key > choose Save Key.
  - Setup: BYOK mode; test non-empty and whitespace/empty drafts.
  - Visibility: OpenAI provider card.
  - Platform: Both.
  - Intended observable effect: Store/delete the key, update status, and emit feedback.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or misleading for the same reason: status becomes “Connected” based only on non-empty input.
  - Evidence: `connectionStates[provider] = keyValue(...).isEmpty ? .keyRequired : .connected`.

- [ ] Save the Google Gemini API key explicitly
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:265 — AISettingsSheet.providerCard`
  - Steps: Enter a Gemini key > choose Save Key.
  - Setup: BYOK mode; test non-empty and whitespace/empty drafts.
  - Visibility: Gemini provider card.
  - Platform: Both.
  - Intended observable effect: Store/delete the key, update status, and emit feedback.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or misleading because “Connected” is inferred from non-empty text, not validation.
  - Evidence: `saveKey(for:)`.

- [ ] Test the Anthropic connection
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:271 — AISettingsSheet.providerCard`
  - Steps: Enter an Anthropic key > choose Test Connection > observe temporary progress state and result.
  - Setup: Network access; valid and invalid Anthropic keys for separate passes.
  - Visibility: Anthropic provider card; button disabled while that provider is being tested.
  - Platform: Both.
  - Intended observable effect: Save the key, send “Reply with OK.” to the provider, then show Connected or a validation alert.
  - Priority: High
  - Pre-check: Couldn't fully trace externally; code accepts any successful generated response and does not check that it equals “OK.”
  - Evidence: `testConnection(for:)` lines 413–441.

- [ ] Test the OpenAI connection
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:271 — AISettingsSheet.providerCard`
  - Steps: Enter an OpenAI key > choose Test Connection > observe progress and result.
  - Setup: Network access; valid and invalid OpenAI keys.
  - Visibility: OpenAI provider card.
  - Platform: Both.
  - Intended observable effect: Save key, make a small provider request, show Connected or an alert.
  - Priority: High
  - Pre-check: Couldn't fully trace externally; any successfully decoded response counts as connected.
  - Evidence: `HybridAIProvider(provider:)` and `generateResponse`.

- [ ] Test the Google Gemini connection
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:271 — AISettingsSheet.providerCard`
  - Steps: Enter a Gemini key > choose Test Connection > observe progress and result.
  - Setup: Network access; valid and invalid Gemini keys.
  - Visibility: Gemini provider card.
  - Platform: Both.
  - Intended observable effect: Save key, make a provider request, show Connected or validation alert.
  - Priority: High
  - Pre-check: Couldn't fully trace externally; endpoint/model compatibility needs careful manual attention.
  - Evidence: `HybridAIProvider` plus provider endpoint in `AIServiceFactory.swift:68`.

- [ ] Dismiss the “Couldn't validate key” alert
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:53 — AISettingsSheet`
  - Steps: Cause Save Key or Test Connection to fail > in the alert choose OK.
  - Setup: A Keychain failure or invalid/unaccepted API key; network as appropriate.
  - Visibility: Only when `failureMessage != nil`.
  - Platform: Both.
  - Intended observable effect: Clear the failure message and dismiss the alert.
  - Priority: Med
  - Pre-check: Looks complete for failures routed through `saveKey`/`testConnection`; background per-keystroke persistence failures are not surfaced.
  - Evidence: alert binding and `Button("OK", role: .cancel)`.

- [ ] Remove the saved Anthropic API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:286 — AISettingsSheet.providerCard`
  - Steps: Ensure the Anthropic field is non-empty > choose Remove.
  - Setup: Stored or draft Anthropic key.
  - Visibility: Only while `keyValue(for: .anthropic)` is non-empty.
  - Platform: Both.
  - Intended observable effect: Delete the Keychain entry, clear the field, and show Key Required.
  - Priority: High
  - Pre-check: Looks complete; there is no confirmation dialog.
  - Evidence: `removeKey(for:)` lines 387–391.

- [ ] Remove the saved OpenAI API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:286 — AISettingsSheet.providerCard`
  - Steps: Ensure the OpenAI field is non-empty > choose Remove.
  - Setup: Stored or draft OpenAI key.
  - Visibility: Non-empty OpenAI value only.
  - Platform: Both.
  - Intended observable effect: Delete the Keychain entry, clear field, show Key Required.
  - Priority: High
  - Pre-check: Looks complete; no confirmation.
  - Evidence: `KeychainService.delete(for:)`.

- [ ] Remove the saved Google Gemini API key
  - Location: `Next/Next/Features/AI/AISettingsSheet.swift:286 — AISettingsSheet.providerCard`
  - Steps: Ensure the Gemini field is non-empty > choose Remove.
  - Setup: Stored or draft Gemini key.
  - Visibility: Non-empty Gemini value only.
  - Platform: Both.
  - Intended observable effect: Delete the Keychain entry, clear field, show Key Required.
  - Priority: High
  - Pre-check: Looks complete; no confirmation.
  - Evidence: `removeKey(for:)`.

===============================================================================
7. ONBOARDING, WALKTHROUGH, AND EMPTY STATES
===============================================================================

- [ ] Choose a workspace folder from onboarding
  - Location: `Next/Next/Features/Onboarding/OnboardingView.swift:31 — OnboardingView`; presentation `Next/Next/App/AppRootView.swift:33 — AppRootView` and `Next/Next/Features/Workspace/MacAppRootView.swift:156 — MacAppRootView`
  - Steps: Launch with no restorable vault > choose “Choose workspace folder.”
  - Setup: UNLINKED/EMPTY first-launch state.
  - Visibility: Only when `workspaceStore.isInitialized == false`.
  - Platform: Both.
  - Intended observable effect: Open the system folder importer.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: closure sets `isImportingVault = true`.

- [ ] Select a folder in the onboarding system importer
  - Location: `Next/Next/App/AppRootView.swift:33 — AppRootView.fileImporter`; macOS mirror `Next/Next/Features/Workspace/MacAppRootView.swift:156`
  - Steps: From onboarding choose workspace folder > navigate the system panel > select one folder > confirm.
  - Setup: A valid test folder; separately try empty and populated vault folders.
  - Visibility: System importer after the onboarding button.
  - Platform: Both.
  - Intended observable effect: Call `linkWorkspaceFolder(at:)`, initialize the workspace, and move into the main UI.
  - Priority: High
  - Pre-check: Looks complete for successful selection; cancellation and importer failures return silently, so check those carefully.
  - Evidence: success-only result handling at AppRootView lines 37–40 and MacAppRootView lines 160–163.

- [ ] Defer the first-run walkthrough with “Not now”
  - Location: `Next/Next/Features/Onboarding/WalkthroughViews.swift:39 — WalkthroughWelcomeSheet`
  - Steps: Link the first workspace > when “Your workspace is ready” appears, choose Not now.
  - Setup: Fresh walkthrough defaults (`Next.hasCompletedWalkthrough` false).
  - Visibility: First time a workspace becomes ready, or after Replay.
  - Platform: Both.
  - Intended observable effect: Dismiss the welcome sheet and mark the walkthrough completed.
  - Priority: Med
  - Pre-check: Looks complete; “Not now” permanently marks completion until Settings > Replay is used.
  - Evidence: `skip()` calls `finish()` and writes the completion key.

- [ ] Begin the walkthrough with “Take the tour”
  - Location: `Next/Next/Features/Onboarding/WalkthroughViews.swift:46 — WalkthroughWelcomeSheet`
  - Steps: On the “Your workspace is ready” sheet, choose Take the tour.
  - Setup: Fresh or replayed welcome sheet.
  - Visibility: Welcome sheet.
  - Platform: Both.
  - Intended observable effect: Dismiss the welcome sheet, activate Capture step, and navigate to To-do.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `begin()` sets `.capture`; root observes `activeStep` and switches tabs.

- [ ] Dismiss the walkthrough welcome sheet interactively
  - Location: `Next/Next/Features/Workspace/WorkspaceTabContainerView.swift:98 — WorkspaceTabContainerView`; macOS mirror `Next/Next/Features/Workspace/MacAppRootView.swift:84`
  - Steps: When the welcome sheet appears, swipe/drag it down on iOS or close/dismiss it using the system affordance on macOS.
  - Setup: Fresh or replayed welcome sheet.
  - Visibility: Sheet presentation; iOS explicitly shows a drag indicator.
  - Platform: Both.
  - Intended observable effect: Treat external dismissal as Skip and mark the walkthrough completed.
  - Priority: Low
  - Pre-check: Looks complete through the custom presentation binding.
  - Evidence: binding setter calls `walkthroughController.skip()` when presentation becomes false.

- [ ] Skip the walkthrough from any coachmark
  - Location: `Next/Next/Features/Onboarding/WalkthroughViews.swift:88 — WalkthroughCoachmark`
  - Steps: Begin tour > on each of Capture, Schedule, and AI coachmarks, run a separate pass and choose Skip tour.
  - Setup: Active walkthrough at each step.
  - Visibility: Bottom overlay on iOS/shared root; bottom-trailing overlay on macOS.
  - Platform: Both.
  - Intended observable effect: Remove coachmark and persist walkthrough completion.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: `dismiss: walkthroughController.skip`.

- [ ] Advance from Capture with “Show scheduling”
  - Location: `Next/Next/Features/Onboarding/WalkthroughViews.swift:95 — WalkthroughCoachmark`; labels `WalkthroughController.swift:47`
  - Steps: Begin tour > on To-do Capture coachmark choose Show scheduling.
  - Setup: Active step `.capture`.
  - Visibility: Capture coachmark.
  - Platform: Both.
  - Intended observable effect: Advance to Schedule step and switch to Schedule.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `advance()` changes active step; root observes and selects `step.tab`.

- [ ] Advance from Schedule with “Show AI”
  - Location: `Next/Next/Features/Onboarding/WalkthroughViews.swift:95 — WalkthroughCoachmark`
  - Steps: Reach Schedule coachmark > choose Show AI.
  - Setup: Active step `.schedule`.
  - Visibility: Schedule coachmark.
  - Platform: Both.
  - Intended observable effect: Advance to AI step and switch to AI Chat.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `Step.schedule.actionTitle`; `advance()`.

- [ ] Finish the walkthrough from the AI coachmark
  - Location: `Next/Next/Features/Onboarding/WalkthroughViews.swift:95 — WalkthroughCoachmark`
  - Steps: Reach AI coachmark > choose Finish walkthrough.
  - Setup: Active step `.ai`.
  - Visibility: AI coachmark.
  - Platform: Both.
  - Intended observable effect: Remove coachmark and persist completion.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: advancing beyond final enum case calls `finish()`.

- [ ] Dismiss the keyboard by tapping the AI no-conversation empty state
  - Location: `Next/Next/Features/AI/Components/AIConversationEmptyStateView.swift:38 — AIConversationEmptyStateView`
  - Steps: On a regular-width AI layout with no selected conversation > focus the bottom composer > tap blank empty-state content.
  - Setup: AI workspace in regular/non-compact width, no selected conversation.
  - Visibility: Detail-side empty state only; compact layouts show the conversation list instead.
  - Platform: Both where the regular layout is used.
  - Intended observable effect: Clear composer focus and dismiss the software keyboard/focus ring.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: `.onTapGesture { composerFocus.wrappedValue = false }`.

===============================================================================
8. AI WORKSPACE, CONVERSATIONS, PROPOSALS, AND MAC INSPECTOR
===============================================================================

- [ ] Start a new chat from the AI toolbar
  - Location: `Next/Next/Features/AI/AIWorkspaceView.swift:38 — AIWorkspaceView`
  - Steps: Open AI Chat with an existing selected conversation > choose New Chat.
  - Setup: AI_CONFIGURED; optionally have at least one existing conversation selected.
  - Visibility: AI toolbar; disabled when AI is unavailable.
  - Platform: Both.
  - Intended observable effect: Clear selection/draft and focus the empty-conversation composer; no persisted conversation is created until a prompt is sent.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `startNewConversation()` calls `prepareForNewConversation()` and focuses input.

- [ ] Select an existing conversation from the conversation list
  - Location: `Next/Next/Features/AI/Components/AIConversationListView.swift:38 — AIConversationListView`
  - Steps: Open AI Chat > select each conversation row in turn.
  - Setup: At least two persisted conversations.
  - Visibility: Conversation list; compact opens detail, regular updates the adjacent detail.
  - Platform: Both.
  - Intended observable effect: Select and display that conversation; clear the current composer draft via reset seed.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: List selection `onChange` calls `selectConversation`.

- [ ] Delete a conversation by trailing swipe
  - Location: `Next/Next/Features/AI/Components/AIConversationListRow.swift:42 — AIConversationListRow`
  - Steps: Open AI Chat > swipe a conversation row from the trailing edge > choose Delete; separately try a full swipe.
  - Setup: At least two conversations to observe fallback selection.
  - Visibility: Conversation list row; gesture discoverability/platform behavior may vary.
  - Platform: Primarily iOS; shared code also compiles on macOS.
  - Intended observable effect: Permanently remove the conversation from persisted local history and select the first remaining chat if the deleted one was active.
  - Priority: High
  - Pre-check: Looks complete; there is no confirmation or undo.
  - Evidence: `.swipeActions(... allowsFullSwipe: true)` -> `deleteConversation(id:)`.

- [ ] Delete a conversation from its context menu
  - Location: `Next/Next/Features/AI/Components/AIConversationListRow.swift:47 — AIConversationListRow`
  - Steps: Right-click/control-click on macOS or long-press on iOS > choose Delete Chat.
  - Setup: At least one conversation.
  - Visibility: Context menu on each conversation row.
  - Platform: Both.
  - Intended observable effect: Permanently remove the conversation.
  - Priority: High
  - Pre-check: Looks complete; no confirmation/undo.
  - Evidence: `.contextMenu` destructive button.

- [ ] Type a prompt in the AI composer
  - Location: `Next/Next/Features/AI/Components/AIMessageComposer.swift:19 — AIMessageComposer`
  - Steps: Open AI Chat > focus the “Do anything” or “Ask for follow-up changes” field > enter multi-line text.
  - Setup: AI_CONFIGURED.
  - Visibility: Bottom composer; disabled and relabeled when AI unavailable.
  - Platform: Both.
  - Intended observable effect: Hold a local draft up to five displayed lines.
  - Priority: High
  - Pre-check: Looks complete; switching/new/deleting conversations resets and discards this draft.
  - Evidence: `TextField(... axis: .vertical)` and `draftResetSeed`.

- [ ] Send a prompt with the keyboard submit action
  - Location: `Next/Next/Features/AI/Components/AIMessageComposer.swift:26 — AIMessageComposer`
  - Steps: Type a non-whitespace prompt > press Return/Enter.
  - Setup: AI_CONFIGURED; no response already in progress.
  - Visibility: Enabled composer.
  - Platform: Both.
  - Intended observable effect: Normalize whitespace, clear draft, create a new conversation if none is selected or append to the selected conversation, then request a response.
  - Priority: High
  - Pre-check: Looks complete, but manual testing should check whether Return sends versus inserts a newline on each platform because no explicit submit label/modifier policy is provided.
  - Evidence: `.onSubmit(sendCurrentDraft)`.

- [ ] Send a prompt with the send button
  - Location: `Next/Next/Features/AI/Components/AIMessageComposer.swift:29 — AIMessageComposer`
  - Steps: Type a prompt > tap/click the arrow-up button.
  - Setup: AI_CONFIGURED; non-empty normalized draft; not responding.
  - Visibility: Always shown; disabled for empty draft, unavailable AI, or any response in progress for the supplied composer.
  - Platform: Both.
  - Intended observable effect: Send and clear the prompt.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button(action: sendCurrentDraft)` and `isSendDisabled`.

- [ ] Return from a compact conversation detail to chat list
  - Location: `Next/Next/Features/AI/Components/AIConversationDetailView.swift:22 — AIConversationDetailView`
  - Steps: On compact iOS layout > select a conversation > tap Back to chats.
  - Setup: At least one conversation; compact horizontal size class.
  - Visibility: Detail header only when `backAction != nil`.
  - Platform: iOS/compact shared layouts.
  - Intended observable effect: Clear selected conversation and return to the chat list.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: back action calls `closeActiveConversation()` -> `prepareForNewConversation()`.

- [ ] Manually scroll/drag a conversation thread away from latest
  - Location: `Next/Next/Features/AI/Components/AIConversationThreadView.swift:34 — AIConversationThreadView`
  - Steps: Open a long conversation > drag/scroll upward > while away from bottom, cause a new message to arrive.
  - Setup: Long conversation; ideally response in flight.
  - Visibility: Conversation thread.
  - Platform: Both.
  - Intended observable effect: Disable auto-scroll and reveal Jump to latest when a later message is appended.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or coarse: any drag of at least four points disables auto-scroll without checking actual scroll position, so even a downward/bottom drag may trigger the button.
  - Evidence: simultaneous `DragGesture(minimumDistance: 4)` sets `shouldAutoScrollToLatest = false`.

- [ ] Jump to the latest conversation message
  - Location: `Next/Next/Features/AI/Components/AIConversationThreadView.swift:57 — AIConversationThreadView`
  - Steps: Scroll away from latest > receive a new message > choose Jump to latest.
  - Setup: `showJumpToLatest == true`.
  - Visibility: Conditional floating button at bottom-right of thread.
  - Platform: Both.
  - Intended observable effect: Scroll to the latest message and re-enable auto-scroll.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: button sets `shouldAutoScrollToLatest = true` and calls `scrollToBottom`.

- [ ] Copy a chat message from the hover action
  - Location: `Next/Next/Features/AI/Components/AIChatMessageBubble.swift:49 — AIChatMessageBubble`
  - Steps: Hover a user/assistant/system message with a pointer > click Copy message.
  - Setup: Existing conversation message; pointer/hover-capable input.
  - Visibility: Copy icon exists only while `isHovered`.
  - Platform: macOS and hover-capable iPad/shared environments.
  - Intended observable effect: Copy the entire message text to the system pasteboard.
  - Priority: Med
  - Pre-check: Looks complete for pointer platforms; no equivalent always-visible button is provided for touch-only iPhone.
  - Evidence: `AIWorkspacePasteboard.copy(message.text)`.

- [ ] Select text from a chat message
  - Location: `Next/Next/Features/AI/Components/AIChatMessageBubble.swift:64 — AIChatMessageBubble`
  - Steps: Long-press/drag on iOS or click-drag on macOS over message text > use the system selection/copy UI.
  - Setup: Non-empty message.
  - Visibility: Message text.
  - Platform: Both.
  - Intended observable effect: Allow partial text selection and system copy actions.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: `.textSelection(.enabled)`.

- [ ] Horizontally scroll and select text in a surfaced command code block
  - Location: `Next/Next/Features/AI/Components/AICommandCodeBlock.swift:12 — AICommandCodeBlock`
  - Steps: Produce/view an assistant message containing “xcodebuild” or “build passes” > horizontally scroll the command > select/copy text.
  - Setup: A message whose raw text contains either trigger substring.
  - Visibility: Conditional code block below matching messages.
  - Platform: Both.
  - Intended observable effect: Inspect and copy the hard-coded verification command.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or oddly stubbed: the displayed command is hard-coded and the block appears solely via substring matching, not message metadata or actual verification.
  - Evidence: condition in `AIChatMessageBubble.swift:72`; constant in `AIWorkspaceSupport.swift:18`.

- [ ] Include/exclude an individual AI proposal item
  - Location: `Next/Next/Features/AI/Components/AIProposalCard.swift:78 — AIProposalCardView.proposalRow`
  - Steps: Generate a multi-item task or scheduling proposal > toggle each item off and on.
  - Setup: AI_CONFIGURED; response containing two or more proposal items.
  - Visibility: One toggle per proposal item; checkbox on macOS, switch elsewhere.
  - Platform: Both.
  - Intended observable effect: Change which items will be submitted by Approve Selected and update the selected count.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `selectionBinding(for:)`.

- [ ] Approve selected new-task proposal items
  - Location: `Next/Next/Features/AI/Components/AIProposalCard.swift:37 — AIProposalCardView`; handler `Next/Next/Core/AI/AIWorkspaceStore.swift:129`
  - Steps: Ask AI to create one or more tasks > toggle desired items > choose Approve Selected.
  - Setup: AI_CONFIGURED; create-operation proposal; writable linked vault.
  - Visibility: Proposal card; disabled with zero selection.
  - Platform: Both.
  - Intended observable effect: Ensure requested projects exist, write selected tasks, append a system message, and possibly show fallback/error banners.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or risky: approval launches asynchronously but emits success haptic immediately; the proposal card is not marked approved/disabled afterward and may be submitted again.
  - Evidence: `confirmProposal` in `AIWorkspaceView.swift:244`; create path in `AIWorkspaceStore.swift:165–212`.

- [ ] Approve selected schedule-proposal items
  - Location: `Next/Next/Features/AI/Components/AIProposalCard.swift:37 — AIProposalCardView`; handler `Next/Next/Core/AI/AIWorkspaceStore.swift:139`
  - Steps: Ask “plan my week”/“schedule my backlog” > review proposed placements > select items > choose Approve Selected.
  - Setup: SCHEDULED_AND_UNSCHEDULED; stable IDs on all proposed tasks; writable vault.
  - Visibility: Scheduling proposal card; approval disabled when selected stable identities are missing/ambiguous.
  - Platform: Both.
  - Intended observable effect: Apply a batch schedule mutation, append a system message, or show a stale/conflict/failure banner.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or risky: same immediate-success-haptic and repeat-approval issue; invalid-identity disable has no visible explanation in the card.
  - Evidence: `hasInvalidSchedulingIdentity`; batch path at `AIWorkspaceStore.swift:139–163`.

- [ ] Discard an AI proposal card
  - Location: `Next/Next/Features/AI/Components/AIProposalCard.swift:51 — AIProposalCardView`
  - Steps: Generate a proposal > choose Discard > leave/reopen the conversation and relaunch the app.
  - Setup: Any proposal.
  - Visibility: Proposal card.
  - Platform: Both.
  - Intended observable effect: Hide the proposal from the current rendered card.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete: discard is only local `@State`; it does not mutate/persist the conversation, so recreating the view can make the proposal reappear.
  - Evidence: `isDiscarded = true` only.

- [ ] Use a prompt to mark an exact task complete directly
  - Location: `Next/Next/Core/AI/AIWorkspaceStore.swift:232 — AIWorkspaceStore.requestResponse`; routing `Next/Next/Core/AI/IntentRouter.swift:15`
  - Steps: Open AI Chat > enter `complete <exact task title>` or `mark <exact task title> done` > send.
  - Setup: Exactly one current task with the exact case-sensitive displayed title.
  - Visibility: No separate control; reachable through either AI composer.
  - Platform: Both.
  - Intended observable effect: Complete the matching task immediately and append “Marked … complete.” without showing an approval card.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or inconsistent with the walkthrough’s “nothing is written until you approve” claim; this path mutates directly. Matching is exact and case-sensitive after a case-insensitive command regex.
  - Evidence: `intentRouter.resolve` -> `workspaceRouter.completeTask(task)`.

- [ ] Ask AI to batch-plan the backlog
  - Location: `Next/Next/Core/AI/IntentRouter.swift:151 — IntentRouter.isBatchScheduleIntent`; execution `Next/Next/Core/AI/AIWorkspaceStore.swift:247`
  - Steps: In an AI composer, send one of the recognized phrases such as “plan my week,” “auto schedule,” or “schedule my backlog.”
  - Setup: SCHEDULED_AND_UNSCHEDULED and availability data; stable task IDs.
  - Visibility: Prompt-driven behavior, no dedicated AI screen button.
  - Platform: Both.
  - Intended observable effect: Produce a proposed week schedule, or an explanatory assistant message if nothing fits/IDs are unsafe.
  - Priority: High
  - Pre-check: Looks complete for the exact phrase list; natural variants outside six substring phrases may route differently.
  - Evidence: phrase list lines 151–160 and proposal construction lines 247–297.

- [ ] Open the macOS AI Inspector
  - Location: `Next/Next/Features/Workspace/MacAppRootView.swift:239 — MacAppRootView toolbar`; menu mirror `Next/Next/App/NextMacCommands.swift:47`
  - Steps: On macOS, click Toggle Inspector in the toolbar; repeat using View > Toggle AI Inspector and Option-Command-I.
  - Setup: Linked workspace.
  - Visibility: Main window toolbar and View menu.
  - Platform: macOS only.
  - Intended observable effect: Show/hide the trailing AI Inspector pane.
  - Priority: High
  - Pre-check: Looks complete; toolbar and menu post/toggle the same state via different paths.
  - Evidence: `uiInspectorCollapsed.toggle()` and `.macToggleInspector`.

- [ ] Choose an existing conversation in the macOS Inspector menu
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:85 — MacAIInspectorView.inspectorHeader`
  - Steps: Open Inspector > open the conversation bubble menu > choose each existing conversation.
  - Setup: At least two AI conversations.
  - Visibility: Inspector header menu.
  - Platform: macOS only.
  - Intended observable effect: Display the last six messages from the chosen conversation in the Inspector.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: dynamic `Button(convo.title)` -> `selectConversation`.

- [ ] Prepare a new conversation from the macOS Inspector menu
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:96 — MacAIInspectorView.inspectorHeader`
  - Steps: Open Inspector > conversation menu > choose New Conversation.
  - Setup: AI may be configured or unavailable.
  - Visibility: Always in Inspector conversation menu.
  - Platform: macOS only.
  - Intended observable effect: Clear selected conversation; the persistent Inspector composer then starts a new conversation when sent.
  - Priority: High
  - Pre-check: Looks complete, though unlike AIWorkspaceView’s New Chat this item is not disabled when AI is unavailable.
  - Evidence: `prepareForNewConversation()`.

- [ ] Expand/collapse the macOS Inspector Context Engine disclosure
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:113 — MacAIInspectorView.contextEngineLog`
  - Steps: Open Inspector > click CONTEXT ENGINE disclosure > click again.
  - Setup: Linked workspace; optionally compare idle/responding state.
  - Visibility: Inspector.
  - Platform: macOS only.
  - Intended observable effect: Show/hide vault-file count, task count, and responding/idle status.
  - Priority: Med
  - Pre-check: Looks complete; initial collapsed state is reset from an immutable input on each view appearance.
  - Evidence: `DisclosureGroup` binding inverts `uiStatusLogCollapsed`.

- [ ] Scroll the macOS Inspector activity list
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:179 — MacAIInspectorView.inspectorActivity`
  - Steps: Select a conversation with more than six messages > scroll the activity area.
  - Setup: Selected conversation with six messages containing enough text to overflow.
  - Visibility: Inspector when conversation selected.
  - Platform: macOS only.
  - Intended observable effect: Browse the six most recent compact activity rows.
  - Priority: Low
  - Pre-check: Looks complete, but older messages beyond the latest six are intentionally not available here.
  - Evidence: `ScrollView` over `conversation.messages.suffix(6)`.

- [ ] Select text from a macOS Inspector activity row
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:246 — AIInspectorActivityRow`
  - Steps: Select a conversation > click-drag over visible activity message text > copy using system actions.
  - Setup: Non-empty message in the last six.
  - Visibility: Inspector activity.
  - Platform: macOS only.
  - Intended observable effect: Allow partial message text selection.
  - Priority: Low
  - Pre-check: Looks complete; the row truncates to one or two lines, so full long-message text may not be selectable here.
  - Evidence: `.textSelection(.enabled)` plus `.lineLimit`.

- [ ] Type a multi-line prompt in the macOS Inspector composer
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:320 — MacAIComposerView`
  - Steps: Open Inspector > click Ask the Inspector field > type text; use Shift-Return for a newline.
  - Setup: AI_CONFIGURED.
  - Visibility: Persistent Inspector composer; disabled when AI unavailable.
  - Platform: macOS only.
  - Intended observable effect: Edit a 28–60 point high multi-line draft; Shift-Return inserts newline.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `TextEditor`, `onKeyPress(.return)` shift branch returns `.ignored`.

- [ ] Send an Inspector prompt with Return
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:327 — MacAIComposerView`
  - Steps: Type a non-empty prompt in Inspector > press Return without Shift.
  - Setup: AI_CONFIGURED.
  - Visibility: Enabled Inspector composer.
  - Platform: macOS only.
  - Intended observable effect: Clear and send the prompt to the selected conversation, or create a new one when none selected.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: Return handler calls `onSend()` and returns `.handled`.

- [ ] Send an Inspector prompt with the send button
  - Location: `Next/Next/Features/AI/MacAIInspectorView.swift:345 — MacAIComposerView`
  - Steps: Type a non-empty prompt > click arrow-up.
  - Setup: AI_CONFIGURED; not currently responding.
  - Visibility: Button is replaced by a progress indicator while any conversation is responding; disabled for empty/unavailable.
  - Platform: macOS only.
  - Intended observable effect: Clear and send the prompt.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button(action: onSend)` and disabled predicate.

- [ ] Start a new AI conversation from the macOS AI menu
  - Location: `Next/Next/App/NextMacCommands.swift:135 — NextMacCommands`; receiver `Next/Next/Features/Workspace/MacAppRootView.swift:215`
  - Steps: On macOS choose AI > New Conversation.
  - Setup: Linked workspace.
  - Visibility: macOS AI menu.
  - Platform: macOS only.
  - Intended observable effect: Clear selected conversation and switch the main content to AI Chat.
  - Priority: High
  - Pre-check: Looks complete, but menu item is not disabled when AI is unavailable.
  - Evidence: `.macNewAIConversation` notification receiver.

- [ ] Ask about today’s tasks from the macOS AI menu
  - Location: `Next/Next/App/NextMacCommands.swift:139 — NextMacCommands`; receiver `Next/Next/Features/Workspace/MacAppRootView.swift:219`
  - Steps: On macOS choose AI > Ask About Today’s Tasks.
  - Setup: Linked workspace; AI_CONFIGURED; preferably tasks scheduled today.
  - Visibility: macOS AI menu.
  - Platform: macOS only.
  - Intended observable effect: Switch to AI Chat and send the fixed prompt “What tasks do I have scheduled today?”
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or silent when unavailable: menu remains enabled, store rejects the request, and no error/banner is emitted.
  - Evidence: receiver calls `sendMessage`; `canSubmitAIRequest()` returns false without UI feedback.

- [ ] Open the AI Context Engine Inspector sheet from the misleading “Clear” menu item
  - Location: `Next/Next/App/NextMacCommands.swift:145 — NextMacCommands`; receiver `Next/Next/Features/Workspace/MacAppRootView.swift:212`; destination `Next/Next/Features/AI/AIWorkspaceView.swift:256 — ContextEngineLogSheet`
  - Steps: On macOS choose AI > Clear Context Engine Log.
  - Setup: Linked workspace.
  - Visibility: macOS AI menu.
  - Platform: macOS only.
  - Intended observable effect: Present a read-only AI Context Engine Inspector sheet with task/project counts and heuristic disclosure.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or mislabeled: nothing is cleared; the notification only presents a read-only sheet.
  - Evidence: `.macClearContextLog` sets `isContextLogPresented = true`.

- [ ] Close the AI Context Engine Inspector sheet
  - Location: `Next/Next/Features/AI/AIWorkspaceView.swift:270 — ContextEngineLogSheet`
  - Steps: Open AI > Clear Context Engine Log > choose Close.
  - Setup: macOS context sheet presented.
  - Visibility: Sheet header.
  - Platform: macOS only.
  - Intended observable effect: Dismiss the sheet.
  - Priority: Low
  - Pre-check: Looks complete.
  - Evidence: `Button("Close") { dismiss() }`.

===============================================================================
11. RELATED TRANSIENT UI / STATE OUTCOMES (NO EXTRA CONTROLS)
===============================================================================

The following are observable states tied to controls above, not standalone
checkboxes because their views expose no human-triggerable action:

- `TransientBannerView` (`Next/Next/Shared/Components/TransientBannerView.swift:3`) is passive and auto-lifecycle is controlled by WorkspaceStore. AI proposal approval may emit:
  - “Create and scheduling proposals must be approved separately”
  - “Schedule changed — regenerate the week plan before approving”
  - “Schedule changed outside Next — nothing was written”
  - “Unable to apply schedule — nothing was written”
  - “Unable to inject tasks”
  - “Some tasks were added to General because their project could not be created.”
  These branches are at `Next/Next/Core/AI/AIWorkspaceStore.swift:133–204`.
- AI generation/provider errors during normal chat are collapsed into the generic assistant message “I couldn't complete that request. Please try again.” (`AIWorkspaceStore.swift:314–319`); there is no retry button or detailed alert.
- The Settings validation alert is separately enumerated above because it has an OK control.
- The Apple Intelligence availability card and provider status pills are passive status surfaces. Provider status initially reports “Connected” for any non-empty stored key (`AISettingsSheet.swift:326–333, 348–357`), independent of a test request.
- Mac Inspector proposal cards are explicitly read-only and instruct the user to approve in Chat (`MacAIInspectorView.swift:264–294`).

===============================================================================
UNCERTAINTIES / RECONCILIATION NOTES
===============================================================================

1. External provider connectivity and current API/model compatibility cannot be established statically. In particular, Gemini’s hard-coded `gemini-3.5-flash` endpoint deserves careful manual attention.
2. `FoundationModels` is imported unconditionally in AI routing/provider source. The actual deployment-target compatibility should be checked in the build/target audit.
3. `AISettingsSheet` contains a non-embedded header/close mode, but repository call sites only instantiate `AISettingsSheet(isEmbedded: true)` inside SettingsSheet. Its standalone close button at lines 98–105 is therefore not separately reachable in current production source.
4. `AppearanceSettingsView` is a compatibility wrapper with no current call sites found; it adds no independent interaction.
5. Availability settings were excluded as schedule-owned.
6. The walkthrough can also auto-advance when real feature surfaces call `walkthroughController.complete(step)`. Those feature controls belong to their respective To-do/Schedule inventories. AI approval calls `complete(.ai)` in addition to the explicit Finish walkthrough button.
7. Conversation selection is a `List(selection:)` rather than an explicit Button/NavigationLink. It is nevertheless a direct row activation and is included.
8. Text selection, scrolling, and system sheet dismissal are included because they are human interactions even though they are not all in the original primitive list.

TOTAL CHECKLIST ROWS IN THIS REPORT: 75

## 4. Navigation, search, and platform entry points

AUDIT REPORT — OWNERSHIP AREAS 3, 5, 9, AND 10

Static inventory only. No item is claimed working, tested, passing, or verified.
Dynamic rows must be repeated for every visible tab/project/task/configuration.

===============================================================================
3 + 5. SIDEBAR, TABS, DOCKS, WINDOWS, NAVIGATION, SEARCH/FILTERING
===============================================================================

- [ ] Switch to To-do from the bottom dock
  - Location: `Next/Next/Features/Workspace/Components/GlitchFreeDock.swift:16 — GlitchFreeDock`
  - Steps: On iOS/visionOS main workspace > tap To-do.
  - Setup: Linked workspace; currently on Schedule or AI Chat.
  - Visibility: Bottom dock; hidden while Schedule’s unscheduled sheet is open or AI input is focused.
  - Platform: iOS/visionOS.
  - Intended observable effect: Select To-do and dismiss keyboard/other-tab schedule sheet state.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: button writes `activeTab = tab`; container cleanup at lines 107–119.

- [ ] Switch to Schedule from the bottom dock
  - Location: `Next/Next/Features/Workspace/Components/GlitchFreeDock.swift:16 — GlitchFreeDock`
  - Steps: Tap Schedule in the bottom dock.
  - Setup: Linked workspace; dock visible.
  - Visibility: Bottom dock.
  - Platform: iOS/visionOS.
  - Intended observable effect: Select Schedule.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `activeTab = .schedule`.

- [ ] Switch to AI Chat from the bottom dock
  - Location: `Next/Next/Features/Workspace/Components/GlitchFreeDock.swift:16 — GlitchFreeDock`
  - Steps: Tap AI Chat in the bottom dock.
  - Setup: Linked workspace; dock visible.
  - Visibility: Bottom dock.
  - Platform: iOS/visionOS.
  - Intended observable effect: Select AI Chat.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: dynamic dock button over `WorkspaceTab.allCases`.

- [ ] Swipe horizontally between workspace tabs
  - Location: `Next/Next/Features/Workspace/WorkspaceTabContainerView.swift:26 — WorkspaceTabContainerView`
  - Steps: On iOS/visionOS, swipe the main page horizontally To-do → Schedule → AI and back.
  - Setup: Linked workspace; avoid beginning the gesture on an inner horizontal/drag control.
  - Visibility: Full main content because TabView uses page style with hidden index.
  - Platform: iOS/visionOS.
  - Intended observable effect: Change active workspace tab and keep dock selection synchronized.
  - Priority: High
  - Pre-check: Looks complete, but gesture competition with task/schedule drag surfaces needs careful manual attention.
  - Evidence: `.tabViewStyle(.page(indexDisplayMode: .never))`.

- [ ] Select To-do from the macOS sidebar
  - Location: `Next/Next/Features/Workspace/MacSidebarView.swift:49 — MacSidebarView`
  - Steps: On macOS > sidebar Shortcuts > click To-do.
  - Setup: Linked workspace; sidebar visible.
  - Visibility: Shortcuts section.
  - Platform: macOS only.
  - Intended observable effect: Show MacTodoView.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `.tag(.tab(.todo))`; selection handler writes active tab.

- [ ] Select Schedule from the macOS sidebar
  - Location: `Next/Next/Features/Workspace/MacSidebarView.swift:49 — MacSidebarView`
  - Steps: Sidebar Shortcuts > click Schedule.
  - Setup: Linked workspace.
  - Visibility: Sidebar visible.
  - Platform: macOS only.
  - Intended observable effect: Show MacScheduleView.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: tab selection branch at lines 82–85.

- [ ] Select AI Chat from the macOS sidebar
  - Location: `Next/Next/Features/Workspace/MacSidebarView.swift:49 — MacSidebarView`
  - Steps: Sidebar Shortcuts > click AI Chat.
  - Setup: Linked workspace.
  - Visibility: Sidebar visible.
  - Platform: macOS only.
  - Intended observable effect: Show AIWorkspaceView.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `.tag(.tab(.ai))`.

- [ ] Select General or a project row in the macOS sidebar
  - Location: `Next/Next/Features/Workspace/MacSidebarView.swift:57 — MacSidebarView`
  - Steps: Sidebar Projects > click General, then every listed project.
  - Setup: MULTI_PROJECT.
  - Visibility: Projects section; rows filtered by search.
  - Platform: macOS only.
  - Intended observable effect: A project row visibly becomes selected; intended downstream filtering/navigation is not implemented.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed: `onChange(of: sidebarSelection)` handles only `.tab`; `.project` selection is ignored.
  - Evidence: guard at lines 82–84 excludes project cases.

- [ ] Search/filter macOS sidebar projects
  - Location: `Next/Next/Features/Workspace/MacSidebarView.swift:73 — MacSidebarView`
  - Steps: Click Search projects > type full/partial project text with mixed case > erase/clear it.
  - Setup: MULTI_PROJECT including a no-match query.
  - Visibility: Sidebar search field.
  - Platform: macOS only.
  - Intended observable effect: Case-insensitively filter only project rows and show “No matching projects” when empty; Shortcuts remain.
  - Priority: Med
  - Pre-check: Looks complete for project-title filtering; it does not search tasks/content despite global-sounding Command-F.
  - Evidence: `filteredProjectTitles` lines 41–45.

- [ ] Focus sidebar search with Command-F
  - Location: `Next/Next/App/NextMacCommands.swift:88 — NextMacCommands`; receiver `MacSidebarView.swift:90`
  - Steps: On macOS choose View > Focus Search or press Command-F.
  - Setup: Main window with linked workspace.
  - Visibility: View menu/shortcut.
  - Platform: macOS only.
  - Intended observable effect: Present/focus the sidebar Search projects field.
  - Priority: Med
  - Pre-check: Looks complete; scope is projects only.
  - Evidence: `.macFocusSearch` sets `isSearchPresented = true`.

- [ ] Collapse/expand the macOS sidebar
  - Location: `Next/Next/App/NextMacCommands.swift:42 — NextMacCommands`; structure `Next/Next/Features/Workspace/MacAppRootView.swift:98`
  - Steps: Choose View > Toggle Sidebar or press Option-Command-S; repeat.
  - Setup: Main window.
  - Visibility: View menu/keyboard.
  - Platform: macOS only.
  - Intended observable effect: Hide/show NavigationSplitView sidebar.
  - Priority: Med
  - Pre-check: Couldn't fully trace state synchronization: command sends the system split-view action while root also owns `uiSidebarCollapsed`; verify menu action and binding remain aligned.
  - Evidence: `NSApp.sendAction(toggleSidebar:)`; `computedColumnVisibility`.

- [ ] Resize the macOS sidebar divider
  - Location: `Next/Next/Features/Workspace/MacAppRootView.swift:98 — MacAppRootView`
  - Steps: Drag the divider between sidebar and detail narrower/wider.
  - Setup: Sidebar visible.
  - Visibility: NavigationSplitView divider.
  - Platform: macOS only.
  - Intended observable effect: Resize within 200–320 points.
  - Priority: Low
  - Pre-check: Looks complete through system NavigationSplitView sizing.
  - Evidence: `.navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)`.

- [ ] Toggle the macOS AI Inspector from toolbar
  - Location: `Next/Next/Features/Workspace/MacAppRootView.swift:238 — MacAppRootView`
  - Steps: Click Toggle Inspector in toolbar; repeat; also press Option-Command-I.
  - Setup: Main window.
  - Visibility: Primary toolbar.
  - Platform: macOS only.
  - Intended observable effect: Show/hide trailing Inspector.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `uiInspectorCollapsed.toggle()`.

- [ ] Resize the macOS Inspector divider
  - Location: `Next/Next/Features/Workspace/MacAppRootView.swift:128 — MacAppRootView`
  - Steps: Show Inspector > drag its divider narrower/wider.
  - Setup: Inspector visible.
  - Visibility: Inspector divider.
  - Platform: macOS only.
  - Intended observable effect: Resize within 280–480 points.
  - Priority: Low
  - Pre-check: Looks complete through system Inspector sizing.
  - Evidence: `.inspectorColumnWidth(min: 280, ideal: 340, max: 480)`.

- [ ] Resize the main macOS window
  - Location: `Next/Next/NextApp.swift:20 — NextApp WindowGroup`
  - Steps: Drag window edges/corners through narrow and wide layouts.
  - Setup: macOS main window.
  - Visibility: Standard window frame.
  - Platform: macOS only.
  - Intended observable effect: Resize no smaller than content minimums; sidebar/inspector constraints adapt.
  - Priority: Med
  - Pre-check: Looks complete; exact content minimum comes from composed views, not a single explicit size.
  - Evidence: `.windowResizability(.contentMinSize)`.

===============================================================================
10. MACOS COMMANDS AND MENU-BAR EXTRA
===============================================================================

- [ ] Create a new schedule event from File > New Event / Command-N
  - Location: `Next/Next/App/NextMacCommands.swift:13 — NextMacCommands`
  - Steps: Choose File > New Event or Command-N.
  - Setup: Linked writable vault.
  - Visibility: Replaces standard New menu item.
  - Platform: macOS only.
  - Intended observable effect: Navigate to Schedule and open new-event UI.
  - Priority: High
  - Pre-check: Looks complete; dispatch is asynchronous to let Schedule mount.
  - Evidence: selects `.schedule`, posts `.macRequestNewScheduleEvent`; receiver at `MacScheduleView.swift:483`.

- [ ] Create a new task from File > New Task / Shift-Command-N
  - Location: `Next/Next/App/NextMacCommands.swift:21 — NextMacCommands`
  - Steps: Choose File > New Task or Shift-Command-N.
  - Setup: Linked workspace.
  - Visibility: File menu.
  - Platform: macOS only.
  - Intended observable effect: Focus MacTodoView’s quick-add field.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete across tabs: command does not select To-do; if MacTodoView is not mounted, its notification receiver may miss the event.
  - Evidence: posts `.macFocusQuickAdd` only.

- [ ] Open/relink a vault from File > Open Vault…
  - Location: `Next/Next/App/NextMacCommands.swift:29 — NextMacCommands`; receiver `MacAppRootView.swift:206`
  - Steps: Choose File > Open Vault… > select a folder.
  - Setup: Any app state.
  - Visibility: File menu.
  - Platform: macOS only.
  - Intended observable effect: Present folder importer and link selected vault.
  - Priority: High
  - Pre-check: Looks complete; importer cancel/failure is silent.
  - Evidence: `.macOpenVault` -> `isImportingVault = true`.

- [ ] Reveal linked vault in Finder
  - Location: `Next/Next/App/NextMacCommands.swift:32 — NextMacCommands`
  - Steps: Choose File > Reveal Vault in Finder.
  - Setup: Linked vault with `currentRootFolderURL`.
  - Visibility: Disabled when no current root.
  - Platform: macOS only.
  - Intended observable effect: Activate Finder selecting the vault URL.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `NSWorkspace.shared.activateFileViewerSelecting`.

- [ ] Toggle AI Inspector from View menu / Option-Command-I
  - Location: `Next/Next/App/NextMacCommands.swift:47 — NextMacCommands`
  - Steps: Choose View > Toggle AI Inspector or press Option-Command-I.
  - Setup: Main window.
  - Visibility: View menu.
  - Platform: macOS only.
  - Intended observable effect: Show/hide Inspector.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `.macToggleInspector` receiver at MacAppRootView lines 203–205.

- [ ] Start Review Mode from View menu / Command-R
  - Location: `Next/Next/App/NextMacCommands.swift:54 — NextMacCommands`
  - Steps: Choose View > Start Review Mode or press Command-R.
  - Setup: Linked vault; tasks useful.
  - Visibility: View menu; duplicate toolbar Review path.
  - Platform: macOS only.
  - Intended observable effect: Present ReviewModeView sheet.
  - Priority: High
  - Pre-check: Looks complete, but Command-R replaces conventional refresh behavior.
  - Evidence: `.macStartReviewMode` -> `isReviewModePresented = true`.

- [ ] Start Review Mode from toolbar Review
  - Location: `Next/Next/Features/Workspace/MacAppRootView.swift:230 — MacAppRootView`
  - Steps: Click Review in toolbar.
  - Setup: Linked vault.
  - Visibility: Primary toolbar.
  - Platform: macOS only.
  - Intended observable effect: Present ReviewModeView.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: button sets `isReviewModePresented = true`.

- [ ] Jump schedule to today from View menu / Command-T
  - Location: `Next/Next/App/NextMacCommands.swift:59 — NextMacCommands`
  - Steps: Move Schedule away from today > choose View > Jump to Today or Command-T.
  - Setup: Schedule view mounted.
  - Visibility: View menu.
  - Platform: macOS only.
  - Intended observable effect: Recenter schedule on today.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete across tabs: command does not select Schedule, and receiver exists only in mounted MacScheduleView.
  - Evidence: posts `.macJumpToToday`.

- [ ] Set schedule to 1 day with View menu / Command-1
  - Location: `Next/Next/App/NextMacCommands.swift:66 — NextMacCommands`
  - Steps: Choose View > Show 1 Day or Command-1.
  - Setup: Linked workspace.
  - Visibility: View menu.
  - Platform: macOS only.
  - Intended observable effect: Select Schedule and show one day.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `selectScheduleSpan(.oneDay)` selects tab then posts span asynchronously.

- [ ] Set schedule to 2 days with View menu / Command-2
  - Location: `Next/Next/App/NextMacCommands.swift:71 — NextMacCommands`
  - Steps: Choose View > Show 2 Days or Command-2.
  - Setup: Linked workspace.
  - Visibility: View menu.
  - Platform: macOS only.
  - Intended observable effect: Select Schedule and show two days.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `selectScheduleSpan(.twoDay)`.

- [ ] Set schedule to 3 days with View menu / Command-3
  - Location: `Next/Next/App/NextMacCommands.swift:76 — NextMacCommands`
  - Steps: Choose View > Show 3 Days or Command-3.
  - Setup: Linked workspace.
  - Visibility: View menu.
  - Platform: macOS only.
  - Intended observable effect: Select Schedule and show three days.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `selectScheduleSpan(.threeDay)`.

- [ ] Set schedule to week with View menu / Command-4
  - Location: `Next/Next/App/NextMacCommands.swift:81 — NextMacCommands`
  - Steps: Choose View > Show Week (7 Days) or Command-4.
  - Setup: Linked workspace.
  - Visibility: View menu.
  - Platform: macOS only.
  - Intended observable effect: Select Schedule and show seven days.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `selectScheduleSpan(.week)`.

- [ ] Change appearance from macOS Appearance menu
  - Location: `Next/Next/App/NextMacCommands.swift:94 — NextMacCommands`
  - Steps: Open Appearance > choose System, Light, and Dark in separate passes.
  - Setup: Any.
  - Visibility: Top-level Appearance command menu.
  - Platform: macOS only.
  - Intended observable effect: Apply/persist chosen color scheme.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: Picker binds `$appearanceController.mode`.

- [ ] Navigate with Go > Schedule / Shift-Command-1
  - Location: `Next/Next/App/NextMacCommands.swift:105 — NextMacCommands`
  - Steps: Choose Go > Schedule or Shift-Command-1.
  - Setup: Linked workspace.
  - Visibility: Go menu.
  - Platform: macOS only.
  - Intended observable effect: Select Schedule.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `selectedTab = .schedule`.

- [ ] Navigate with Go > To-do / Shift-Command-2
  - Location: `Next/Next/App/NextMacCommands.swift:110 — NextMacCommands`
  - Steps: Choose Go > To-do or Shift-Command-2.
  - Setup: Linked workspace.
  - Visibility: Go menu.
  - Platform: macOS only.
  - Intended observable effect: Select To-do.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `selectedTab = .todo`.

- [ ] Navigate with Go > AI Chat / Shift-Command-3
  - Location: `Next/Next/App/NextMacCommands.swift:115 — NextMacCommands`
  - Steps: Choose Go > AI Chat or Shift-Command-3.
  - Setup: Linked workspace.
  - Visibility: Go menu.
  - Platform: macOS only.
  - Intended observable effect: Select AI Chat.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `selectedTab = .ai`.

- [ ] Navigate to previous day with Go menu / Command-Left
  - Location: `Next/Next/App/NextMacCommands.swift:122 — NextMacCommands`
  - Steps: While Schedule is visible, choose Go > Previous Day or Command-Left.
  - Setup: Schedule mounted.
  - Visibility: Go menu.
  - Platform: macOS only.
  - Intended observable effect: Shift schedule backward one day.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete across tabs: does not select Schedule, so notification can be lost when its receiver is unmounted.
  - Evidence: posts `.macPreviousDay`.

- [ ] Navigate to next day with Go menu / Command-Right
  - Location: `Next/Next/App/NextMacCommands.swift:127 — NextMacCommands`
  - Steps: While Schedule is visible, choose Go > Next Day or Command-Right.
  - Setup: Schedule mounted.
  - Visibility: Go menu.
  - Platform: macOS only.
  - Intended observable effect: Shift schedule forward one day.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete across tabs for the same receiver-lifetime reason.
  - Evidence: posts `.macNextDay`.

- [ ] Prepare New Conversation from macOS AI menu
  - Location: `Next/Next/App/NextMacCommands.swift:135 — NextMacCommands`
  - Steps: Choose AI > New Conversation.
  - Setup: Linked workspace.
  - Visibility: AI menu.
  - Platform: macOS only.
  - Intended observable effect: Clear conversation selection and navigate to AI Chat.
  - Priority: High
  - Pre-check: Looks complete; menu remains enabled if AI unavailable.
  - Evidence: `.macNewAIConversation` receiver at MacAppRootView lines 215–218.

- [ ] Ask about today’s tasks from macOS AI menu
  - Location: `Next/Next/App/NextMacCommands.swift:139 — NextMacCommands`
  - Steps: Choose AI > Ask About Today’s Tasks.
  - Setup: AI_CONFIGURED; linked vault.
  - Visibility: AI menu.
  - Platform: macOS only.
  - Intended observable effect: Navigate to AI Chat and send a fixed question.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete when AI unavailable: action is silently rejected with no user-facing error.
  - Evidence: receiver at MacAppRootView lines 219–223.

- [ ] Invoke AI > Clear Context Engine Log
  - Location: `Next/Next/App/NextMacCommands.swift:145 — NextMacCommands`
  - Steps: Choose AI > Clear Context Engine Log.
  - Setup: Linked workspace.
  - Visibility: AI menu.
  - Platform: macOS only.
  - Intended observable effect: Present the read-only Context Engine Inspector sheet.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/mislabeled: it clears nothing.
  - Evidence: `.macClearContextLog` only sets `isContextLogPresented = true`.

- [ ] Type a task in the menu-bar extra quick-add field
  - Location: `Next/Next/Features/Workspace/MenuBarExtraContentView.swift:58 — MenuBarExtraContentView`
  - Steps: Click Next menu-bar icon > focus Quick add task > type text.
  - Setup: Linked writable workspace.
  - Visibility: macOS MenuBarExtra window.
  - Platform: macOS only.
  - Intended observable effect: Hold a local unscheduled General-task draft.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `TextField("Quick add task", text: $quickAddTitle)`.

- [ ] Submit menu-bar quick add with Return
  - Location: `Next/Next/Features/Workspace/MenuBarExtraContentView.swift:60 — MenuBarExtraContentView`
  - Steps: Type a non-empty title > press Return.
  - Setup: Linked writable workspace.
  - Visibility: Menu-bar quick-add field.
  - Platform: macOS only.
  - Intended observable effect: Create an unscheduled task in default/General and clear draft.
  - Priority: High
  - Pre-check: Looks complete; no explicit error UI in this view.
  - Evidence: `.onSubmit(addTask)`.

- [ ] Submit menu-bar quick add with plus button
  - Location: `Next/Next/Features/Workspace/MenuBarExtraContentView.swift:61 — MenuBarExtraContentView`
  - Steps: Type a non-empty title > click plus.
  - Setup: Linked writable workspace.
  - Visibility: Plus disabled for whitespace-only input.
  - Platform: macOS only.
  - Intended observable effect: Create default unscheduled task and clear draft.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `Button(action: addTask)`.

- [ ] Bring the main app forward from menu-bar extra
  - Location: `Next/Next/Features/Workspace/MenuBarExtraContentView.swift:69 — MenuBarExtraContentView`
  - Steps: Click menu-bar icon > Open Next.
  - Setup: Main window exists; test minimized/behind/closed-window states.
  - Visibility: Bottom of MenuBarExtra.
  - Platform: macOS only.
  - Intended observable effect: Activate app and order first existing window front.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete for a fully closed window: it only targets `windows.first` and does not open a new WindowGroup window.
  - Evidence: `NSApplication.shared.windows.first?.makeKeyAndOrderFront`.

===============================================================================
10. APP INTENTS, SHORTCUTS, FOCUS FILTER, AND SPOTLIGHT
===============================================================================

- [ ] Configure Create Task intent Title
  - Location: `Next/Next/Core/Intents/CreateTaskIntent.swift:10 — CreateTaskIntent`
  - Steps: In Shortcuts/Siri action configuration, add Next “Create Task” > enter Title.
  - Setup: Next installed and discoverable; linked vault.
  - Visibility: Required intent parameter.
  - Platform: Apple platforms supported by app target.
  - Intended observable effect: Supply task title; empty/whitespace throws an error.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `@Parameter(title: "Title")`.

- [ ] Configure optional Project for Create Task intent
  - Location: `Next/Next/Core/Intents/CreateTaskIntent.swift:13 — CreateTaskIntent`
  - Steps: Configure Create Task > enter Project, then test omitted/General/new project text.
  - Setup: Linked vault.
  - Visibility: Optional parameter.
  - Platform: Apple platforms.
  - Intended observable effect: Target General or `<vault>/01_Projects/<text>.tasks.md`.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/risky: raw project text is interpolated into a path without visible filename/path-component validation.
  - Evidence: target URL construction lines 58–67.

- [ ] Configure optional Scheduled Date for Create Task intent
  - Location: `Next/Next/Core/Intents/CreateTaskIntent.swift:16 — CreateTaskIntent`
  - Steps: Configure Create Task > enter date; run valid, malformed, and omitted values.
  - Setup: Linked vault.
  - Visibility: Optional free-form String parameter.
  - Platform: Apple platforms.
  - Intended observable effect: Add `[date: value] [status: scheduled]`.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete: no date parser/format validation is performed.
  - Evidence: trims and appends raw string at lines 72–80.

- [ ] Configure optional Scheduled Time for Create Task intent
  - Location: `Next/Next/Core/Intents/CreateTaskIntent.swift:19 — CreateTaskIntent`
  - Steps: Configure Create Task > enter time range; run valid, malformed, date-less, and omitted values.
  - Setup: Linked vault.
  - Visibility: Optional free-form String parameter.
  - Platform: Apple platforms.
  - Intended observable effect: Add `[time: value]`.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete: no format validation, and time may be added without a date while status remains active.
  - Evidence: raw append at lines 82–84.

- [ ] Run Create Task via Shortcuts/Siri App Shortcut
  - Location: `Next/Next/Core/Intents/NextAppShortcuts.swift:5 — NextAppShortcuts`; handler `CreateTaskIntent.swift:42`
  - Steps: Invoke “Add a task to Next” / “Create a task in Next,” or run configured action.
  - Setup: Linked accessible vault; parameters configured.
  - Visibility: Shortcuts/Siri/App Shortcuts.
  - Platform: Apple platforms.
  - Intended observable effect: Append conflict-safe task line, return TaskEntity, index it in Spotlight, reload widgets.
  - Priority: High
  - Pre-check: Looks complete for basic write; external UI error presentation and parameter parsing require care.
  - Evidence: `perform()` lines 42–112.

- [ ] Select a task entity for Toggle Task
  - Location: `Next/Next/Core/Intents/ToggleTaskIntent.swift:10 — ToggleTaskIntent`; query `TaskEntity.swift:69`
  - Steps: Configure Toggle Task > search/select a task by title or project.
  - Setup: Linked vault with stable-ID tasks.
  - Visibility: Optional Task parameter/entity picker.
  - Platform: Apple platforms.
  - Intended observable effect: Resolve selected stable ID from current vault state.
  - Priority: High
  - Pre-check: Looks complete; tasks lacking stable ID are omitted, and no bookmark returns an empty picker rather than explicit error at query time.
  - Evidence: `TaskEntityQuery.entities(matching:)`.

- [ ] Set Completed value and run Toggle Task
  - Location: `Next/Next/Core/Intents/ToggleTaskIntent.swift:13 — ToggleTaskIntent`
  - Steps: Configure selected task > run with Completed on, then off; also run with no task selected.
  - Setup: Active and completed tasks.
  - Visibility: Boolean SetValueIntent parameter; App Shortcut phrases “Mark … done” / “Toggle …”.
  - Platform: Apple platforms.
  - Intended observable effect: Complete/reopen selected current task, update Spotlight, reload widgets; no-task path targets first incomplete task or first task.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/semantically surprising: `shouldComplete = value || !currentCompleted`, so requesting false on an incomplete task completes it rather than keeping/setting false; omitted task silently targets a task.
  - Evidence: line 56.

- [ ] Query today’s tasks via App Shortcut
  - Location: `Next/Next/Core/Intents/GetTasksForTodayIntent.swift:35 — GetTasksForTodayIntent`; shortcut `NextAppShortcuts.swift:23`
  - Steps: Invoke “What’s on my Next schedule today” / “Show my Next schedule”; separately configure target Date.
  - Setup: Linked vault with active and dated tasks.
  - Visibility: Shortcuts/Siri; optional free-form Date parameter.
  - Platform: Apple platforms.
  - Intended observable effect: Return stable-ID tasks scheduled on target date plus all incomplete active tasks.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/ambiguous: “today” includes every active unscheduled task, and custom date is an unvalidated String.
  - Evidence: matching logic lines 45–59.

- [ ] Run Plan My Week App Shortcut
  - Location: `Next/Next/Core/Intents/BatchScheduleTasksIntent.swift:3 — BatchScheduleTasksIntent`; shortcut `NextAppShortcuts.swift:32`
  - Steps: Invoke “Plan my week in Next” / “Batch schedule in Next.”
  - Setup: Linked vault with unscheduled tasks.
  - Visibility: Shortcuts/Siri.
  - Platform: Apple platforms.
  - Intended observable effect: Open app, navigate Schedule, present approval-gated week-plan preview.
  - Priority: High
  - Pre-check: Looks complete; actual preview receiver exists in WorkspaceStore and both roots.
  - Evidence: `openAppWhenRun = true`; `.nextBatchScheduleRequested`.

- [ ] Configure a Focus Filter project
  - Location: `Next/Next/Core/Intents/NextFocusFilterIntent.swift:3 — NextFocusFilterIntent`
  - Steps: In system Focus settings > add Next filter > enter Project Title or leave All Projects > enable/disable Focus.
  - Setup: Device/OS supporting Focus filters; projects available for manual text entry.
  - Visibility: System Focus configuration.
  - Platform: Apple platforms where SetFocusFilterIntent is exposed.
  - Intended observable effect: Notify app to filter task views to target project.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/stubbed: repository search found no observer for `.nextFocusFilterDidChange`; activating it changes no app state.
  - Evidence: intent posts notification at lines 17–23; only declaration match exists.

- [ ] Search for an indexed task in Spotlight
  - Location: `Next/Next/Core/Intents/TaskEntity.swift:5 — TaskEntity`; indexing call `CreateTaskIntent.swift:104`
  - Steps: Create a task via Create Task intent > search Spotlight by task title/project > select result.
  - Setup: Stable-ID task created/toggled through intent; allow indexing delay.
  - Visibility: System Spotlight.
  - Platform: iOS/macOS.
  - Intended observable effect: Surface TaskEntity metadata; system selection should route through AppEntity behavior.
  - Priority: Med
  - Pre-check: Couldn't fully trace selection/deep-link: entities are indexed only after Create/Toggle intents, no full-vault reindex was found, and no explicit OpenIntent/URL destination exists.
  - Evidence: `IndexedEntity`, `attributeSet`, `indexAppEntities`.

===============================================================================
10. WIDGETS, CONTROL WIDGETS, LIVE ACTIVITY, HANDOFF
===============================================================================

- [ ] Configure the standard widget’s Favorite Emoji
  - Location: `Next/nextWidget/AppIntent.swift:11 — ConfigurationAppIntent`
  - Steps: Add/edit the Next widget > change Favorite Emoji > save.
  - Setup: Widget extension installed.
  - Visibility: Widget configuration UI.
  - Platform: Target declares iOS/macOS/visionOS.
  - Intended observable effect: Display selected emoji with current timeline time.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/template: description says “example widget,” and content is only time + emoji, unrelated to Next tasks.
  - Evidence: parameter line 16; template view `nextWidget.swift:44–53`.

- [ ] Tap the standard Next widget
  - Location: `Next/nextWidget/nextWidget.swift:56 — nextWidget`
  - Steps: Add widget > tap its body.
  - Setup: Widget installed.
  - Visibility: Home/desktop widget.
  - Platform: iOS/macOS/visionOS target.
  - Intended observable effect: Default system behavior may launch Next.
  - Priority: Low
  - Pre-check: Couldn't fully trace: there is no `widgetURL`, Link, Button, or task-specific navigation.
  - Evidence: `AppIntentConfiguration` content has only Text.

- [ ] Trigger Quick Add Task control widget
  - Location: `Next/nextWidget/QuickAddControlWidget.swift:9 — QuickAddControlWidget`; intent `QuickAddTaskIntent.swift:4`
  - Steps: Add the control widget > tap Quick Add Task.
  - Setup: iOS 18+/macOS 15+ per source availability; linked vault.
  - Visibility: Control Center/control widget surfaces.
  - Platform: iOS/macOS target.
  - Intended observable effect: Open Next and present QuickAddCaptureSheetView.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/placeholder metadata: configuration kind is `com.yourdomain.Next.QuickAddControl`; notification delivery timing after app launch should be checked carefully.
  - Evidence: `ControlWidgetButton(action: QuickAddTaskIntent())`; ContentView receiver lines 44–49.

- [ ] Toggle top active task from control widget
  - Location: `Next/nextWidget/TaskCompletionControlWidget.swift:9 — TaskCompletionControlWidget`
  - Steps: Add Complete Task control > invoke it repeatedly with multiple active/completed tasks.
  - Setup: iOS 18+/macOS 15+; linked vault with several tasks.
  - Visibility: Control Center/control widget.
  - Platform: iOS/macOS target.
  - Intended observable effect: Complete the first incomplete vault task when no task entity is supplied.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete/stubbed: `isOn` is hard-coded false, kind uses `com.yourdomain`, and ToggleTaskIntent’s false/value semantics are surprising.
  - Evidence: `isOn: false`, `action: ToggleTaskIntent()`, no task parameter.

- [ ] Observe current scheduled task Live Activity
  - Location: `Next/nextWidget/NextLiveActivityWidget.swift:6 — NextLiveActivity`; controller `CurrentTaskLiveActivityController.swift:10`
  - Steps: On iPhone, schedule an incomplete task spanning current time > cause workspace projection refresh > inspect Lock Screen and Dynamic Island; then complete/end task.
  - Setup: iOS with Live Activities allowed; current time inside scheduled block.
  - Visibility: Lock Screen/banner/Dynamic Island; no explicit buttons.
  - Platform: iOS only.
  - Intended observable effect: Show title, project, countdown; update as projection changes; dismiss immediately when no current task.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or configuration-risky: project build settings/plists contain no `NSSupportsLiveActivities` key; request failures are swallowed.
  - Evidence: `Activity.request` lines 43–53; widget ActivityConfiguration.

- [ ] Tap/expand the Live Activity
  - Location: `Next/nextWidget/NextLiveActivityWidget.swift:8 — NextLiveActivity`
  - Steps: With activity active, tap compact/Lock Screen presentation and long-press Dynamic Island to expand.
  - Setup: Active Live Activity on supported iPhone.
  - Visibility: System activity surfaces.
  - Platform: iOS only.
  - Intended observable effect: System expands Dynamic Island; tapping may launch app.
  - Priority: Med
  - Pre-check: Couldn't fully trace app routing: no Link, widgetURL, Activity deep link, or task-specific destination is declared.
  - Evidence: Activity configuration contains display-only views.

- [ ] Continue a viewed task with Handoff
  - Location: `Next/Next/Core/Workspace/HandoffController.swift:18 — HandoffController`; trigger `TaskRowView.swift:325`; continuation `NextApp.swift:35/81`
  - Steps: Begin editing/viewing a task on device A > choose Next’s Handoff suggestion on device B.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT, Handoff enabled, same accessible task stable ID.
  - Visibility: System Handoff surface after `beginEditing`.
  - Platform: iOS ↔ macOS.
  - Intended observable effect: Open To-do and emit “Opened task from Handoff” or missing-task banner.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete: continuation selects To-do but does not navigate/select/scroll to the specific task; activity is advertised only when inline editing begins.
  - Evidence: task ID notification; ContentView lines 62–73.

- [ ] Continue a viewed schedule date with Handoff
  - Location: `Next/Next/Core/Workspace/HandoffController.swift:32 — HandoffController`; triggers `ScheduleView.swift:113`, `MacScheduleView.swift:490`
  - Steps: View a schedule date on device A > choose Handoff suggestion on device B.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT, Handoff enabled.
  - Visibility: System Handoff surface.
  - Platform: iOS ↔ macOS.
  - Intended observable effect: Open/switch to Schedule.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete: continuation carries date but both roots only switch tabs; they do not apply the transferred date.
  - Evidence: date posted in `.nextHandoffScheduleRequested`; receivers ignore object.

===============================================================================
PLATFORM/TARGET MANIFEST AND ABSENCES
===============================================================================

- Xcode native targets found at `Next/Next.xcodeproj/project.pbxproj:240–311`:
  1. `Next` application
  2. `NextTests` unit-test bundle
  3. `nextWidgetExtension` WidgetKit app extension
- Main app and widget extension declare `iphoneos iphonesimulator macosx xros xrsimulator` in project settings (app lines 572/623; widget lines 725/768).
- Widget bundle includes the template standard widget, two control widgets (availability-gated), and iOS-only Live Activity (`nextWidgetBundle.swift:5–14`).
- No share-extension native target, Share Extension NSExtensionPointIdentifier, or share-extension source surface was found. “Share extension” should be recorded as absent, not as a test item. Export/share-sheet behavior in Todo is app-owned, not an incoming share extension.
- No notification-action buttons or notification content/service extension were found.
- Focus Filter intent exists but is orphaned from app state (no notification observer).
- Spotlight indexing is incremental only at CreateTaskIntent/ToggleTaskIntent call sites; no full-vault index/reconciliation entry point was found.

TOTAL CHECKLIST ROWS: 59

## 5. Vault, files, sync, conflicts, and Handoff

VAULT / FILES / SYNC / CONFLICT / HANDOFF — SOURCE-BACKED MANUAL INVENTORY

Scope note: Static enumeration only. These are manual checks, including setup-triggered visible states. No row claims behavior is working, tested, passing, or verified. “Looks complete” means only that source contains a connected trigger/state path.

LINKING, RELINKING, BOOKMARKS, AND SYSTEM PANELS

- [ ] Choose the first workspace folder on iOS
  - Location: Next/Next/Features/Onboarding/OnboardingView.swift:31 — OnboardingView; Next/Next/App/AppRootView.swift:33-40 — AppRootView
  - Steps: Clear the saved vault bookmark/install fresh > launch on iOS > tap Choose workspace folder > select a folder in the system picker.
  - Setup: EMPTY/UNLINKED_VAULT; prepare both an empty folder and a populated Markdown vault.
  - Visibility: Onboarding is shown only while workspaceStore.isInitialized is false.
  - Platform: iOS only in this root path.
  - Intended observable effect: Persist access to the selected folder, create required vault structure, parse it, and replace onboarding with the workspace.
  - Priority: High
  - Pre-check: Looks complete; link preparation is asynchronous and the onboarding card has no explicit progress state.
  - Evidence: Onboarding action sets isImportingVault; fileImporter success calls workspaceStore.linkWorkspaceFolder.

- [ ] Choose the first workspace folder on macOS
  - Location: Next/Next/Features/Onboarding/OnboardingView.swift:31 — OnboardingView; Next/Next/Features/Workspace/MacAppRootView.swift:156-163 — MacAppRootView
  - Steps: Clear the saved bookmark/install fresh > launch on macOS > click Choose workspace folder > authorize a folder.
  - Setup: EMPTY/UNLINKED_VAULT; empty and populated folders.
  - Visibility: Onboarding is shown only while store.isInitialized is false.
  - Platform: macOS only.
  - Intended observable effect: Save a security-scoped bookmark, prepare/load the vault, and show the workspace.
  - Priority: High
  - Pre-check: Looks complete; no progress or explicit success UI appears before asynchronous load completes.
  - Evidence: fileImporter success calls store.linkWorkspaceFolder.

- [ ] Cancel the workspace folder picker
  - Location: Next/Next/App/AppRootView.swift:33-40 — AppRootView; Next/Next/Features/Workspace/MacAppRootView.swift:156-163 — MacAppRootView
  - Steps: From onboarding or Open Vault… > open the folder picker > cancel it.
  - Setup: Run both uninitialized onboarding and initialized macOS relink cases.
  - Visibility: System picker is presented after an in-app/menu trigger.
  - Platform: Both.
  - Intended observable effect: Keep the current/unlinked vault state unchanged.
  - Priority: Med
  - Pre-check: Looks complete but silent — non-success fileImporter results, including cancellation and errors, are discarded with no banner.
  - Evidence: callback guards only case .success and otherwise returns.

- [ ] Handle failure while linking a selected folder
  - Location: Next/Next/Core/Workspace/BookmarkStorageService.swift:88-101 — BookmarkStorageService
  - Steps: Choose a folder that becomes inaccessible/read-only, revoke access during setup, or induce bookmark/structure creation failure.
  - Setup: Permission-denied, removed, read-only, or otherwise inaccessible folder.
  - Visibility: Triggered after folder selection.
  - Platform: Both.
  - Intended observable effect: Show “Unable to link selected folder” in the transient banner.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — startAccessingSecurityScopedResource’s Boolean result is ignored, and applyLinkedVault occurs before bookmark persistence/preparation; failure can leave rootFolderURL set while UI remains uninitialized.
  - Evidence: startAccessingVault ignores return value and calls state.applyLinkedVault; catch emits banner.

- [ ] Switch/relink the active vault from the macOS File menu
  - Location: Next/Next/App/NextMacCommands.swift:29-31 — NextMacCommands; Next/Next/Features/Workspace/MacAppRootView.swift:206-208 — MacAppRootView
  - Steps: With an initialized vault open > File > Open Vault… > select a different folder.
  - Setup: Two distinguishable vaults, both writable.
  - Visibility: File menu command is always enabled on macOS.
  - Platform: macOS only.
  - Intended observable effect: Stop presenting/accessing the prior vault, save the new bookmark, load the new task set, and redirect later writes to the new vault.
  - Priority: High
  - Pre-check: Couldn't fully trace clean transition — rootFolderURL changes before the new async load finishes, but previous tasks remain visible until the new snapshot arrives; test rapid edits during the switch.
  - Evidence: macOpenVault opens fileImporter; applyLinkedVault stops presenters only when URL changes but does not clear current tasks.

- [ ] Restore a valid linked vault automatically on relaunch
  - Location: Next/Next/App/AppRootView.swift:42 — AppRootView; Next/Next/Features/Workspace/MacAppRootView.swift:164-166 — MacAppRootView; Next/Next/Core/Workspace/BookmarkStorageService.swift:28-59 — BookmarkStorageService
  - Steps: Link a vault > quit completely > relaunch.
  - Setup: Valid persisted bookmark; test local and iCloud folders.
  - Visibility: Automatic setup-triggered path.
  - Platform: Both.
  - Intended observable effect: Resolve the saved bookmark, re-enter security scope, load the same vault, and bypass onboarding.
  - Priority: High
  - Pre-check: Looks complete; a brief onboarding flash is possible because restore runs in a view .task after initial render.
  - Evidence: root .task calls restoreBookmarkedVaultIfAvailable; successful resolution calls prepareVaultAndReload.

- [ ] Recover from a stale vault bookmark on iOS
  - Location: Next/Next/Core/Workspace/BookmarkStorageService.swift:43-50 — BookmarkStorageService; Next/Next/App/AppRootView.swift:21-24 — AppRootView
  - Steps: Create a stale bookmark condition (move/revoke the folder outside Next) > relaunch on iOS.
  - Setup: VAULT_REAUTH_REQUIRED.
  - Visibility: Automatic restore path; no native reauthentication alert on iOS.
  - Platform: iOS only.
  - Intended observable effect: Remove the stale bookmark, show “Vault access expired. Please link the folder again.” briefly, and leave/show onboarding so the user can choose the folder again.
  - Priority: High
  - Pre-check: Looks complete; the banner lasts 2.5 seconds and may overlap onboarding, with no persistent explanation after it vanishes.
  - Evidence: stale guard removes defaults key, emits banner; presentReauthenticationAlert compiles only on macOS.

- [ ] Re-authenticate a stale vault bookmark from the macOS alert
  - Location: Next/Next/Core/Workspace/BookmarkStorageService.swift:62-84 — BookmarkStorageService
  - Steps: Make the stored bookmark stale > launch on macOS > in “Vault Access Expired,” click Re-authenticate > select/authorize the vault again.
  - Setup: VAULT_REAUTH_REQUIRED.
  - Visibility: Native NSAlert appears during restore failure on macOS.
  - Platform: macOS only.
  - Intended observable effect: Post macOpenVault, present folder picker, persist a fresh bookmark, and reload.
  - Priority: High
  - Pre-check: Looks complete; alert.runModal is synchronous and should be checked for launch/window-order behavior.
  - Evidence: first NSAlert button posts next.mac.openVault; MacAppRootView receives it.

- [ ] Cancel macOS vault re-authentication
  - Location: Next/Next/Core/Workspace/BookmarkStorageService.swift:73-84 — BookmarkStorageService
  - Steps: Trigger stale/corrupt bookmark alert > click Cancel.
  - Setup: VAULT_REAUTH_REQUIRED or corrupt bookmark.
  - Visibility: Second button of the native alert.
  - Platform: macOS only.
  - Intended observable effect: Leave vault unlinked and show onboarding.
  - Priority: Med
  - Pre-check: Looks complete; after the transient banner disappears there is no retained reason beyond onboarding.
  - Evidence: only firstButtonReturn posts openVault; stale/catch path removes bookmark.

- [ ] Recover from a corrupt/unresolvable bookmark
  - Location: Next/Next/Core/Workspace/BookmarkStorageService.swift:52-58 — BookmarkStorageService
  - Steps: Inject corrupt bookmark data or revoke its target > launch.
  - Setup: Invalid persisted Next.vaultBookmarkData.
  - Visibility: Automatic restore; macOS also shows “Unable to Restore Vault” alert, iOS only banner/onboarding.
  - Platform: Both.
  - Intended observable effect: Remove the bad bookmark, display “Unable to restore linked vault,” and request manual relinking through the available platform flow.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: catch removes storageKey, emits banner, calls presentReauthenticationAlert.

- [ ] Migrate an older standard-defaults bookmark to the app group
  - Location: Next/Next/NextApp.swift:13 — NextApp; Next/Next/Core/Vault/AppGroupBookmarkMigration.swift:3-16 — AppGroupBookmarkMigration
  - Steps: Install/launch an upgrade build with bookmark data only in UserDefaults.standard > observe vault restoration and extension access.
  - Setup: Upgrade fixture with legacy Next.vaultBookmarkData and no app-group copy; also test both stores already populated.
  - Visibility: Automatic, before scene construction.
  - Platform: Both.
  - Intended observable effect: Copy the legacy bookmark to group.com.yourdomain.Next when absent, then remove the standard-defaults copy.
  - Priority: High
  - Pre-check: Looks complete; when both copies exist the standard copy is deleted and the existing app-group copy wins without validation.
  - Evidence: NextApp.init calls migrateIfNeeded.

- [ ] Reveal the linked vault in Finder
  - Location: Next/Next/App/NextMacCommands.swift:32-37 — NextMacCommands
  - Steps: Link a vault > File > Reveal Vault in Finder.
  - Setup: Initialized macOS vault.
  - Visibility: Menu item is disabled when currentRootFolderURL is nil.
  - Platform: macOS only.
  - Intended observable effect: Activate Finder and select the linked root folder.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: NSWorkspace.shared.activateFileViewerSelecting([url]).

EXTERNAL FILE CHANGE / SHARED-VAULT RECONCILIATION

- [ ] Reflect an externally edited task ledger
  - Location: Next/Next/Core/Vault/VaultFilePresenter.swift:82-84 — VaultFilePresenter; Next/Next/Core/WorkspaceStore.swift:430-447 — WorkspaceStore
  - Steps: Keep Next open > edit an already loaded General or project .tasks.md file in another editor/device > save.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT or local external editor; include add/edit/complete/delete and stable-ID lines.
  - Visibility: Setup-triggered; updated task rows are the user-visible result.
  - Platform: Both.
  - Intended observable effect: Re-read only the changed ledger, preserve in-memory IDs by stable identity, rebuild projections, and set availability to available.
  - Priority: High
  - Pre-check: Looks complete; successful refresh gives no “synced” feedback, and externally introduced new ledger files are not presented until a full reload discovers them.
  - Evidence: presentedItemDidChange -> .changed -> refreshExternallyChangedLedger -> applyExternalLedgerTasks.

- [ ] Reflect an externally moved/renamed loaded task ledger
  - Location: Next/Next/Core/Vault/VaultFilePresenter.swift:86-90 — VaultFilePresenter; Next/Next/Core/WorkspaceStore.swift:466-481 — WorkspaceStore
  - Steps: Keep Next open > rename/move an already loaded .tasks.md ledger in Finder/iCloud > return to Next.
  - Setup: Populated project/general ledger; external editor/Finder.
  - Visibility: Setup-triggered.
  - Platform: Both.
  - Intended observable effect: Rewrite task source URLs and route/general URL, re-register presenters, and refresh the moved file.
  - Priority: High
  - Pre-check: Couldn't fully trace semantic routing — projectTitle remains the old route title after a filename rename, and a move outside the expected vault hierarchy may still be adopted as the ledger URL.
  - Evidence: presentedItemDidMove -> applyExternalLedgerMove.

- [ ] Handle external deletion of the General task ledger
  - Location: Next/Next/Core/WorkspaceStore.swift:483-493 — WorkspaceStore
  - Steps: Keep Next open > delete the loaded General tasks file outside Next.
  - Setup: General ledger with disposable tasks.
  - Visibility: Setup-triggered.
  - Platform: Both.
  - Intended observable effect: Remove its tasks, clear generalTasksURL, set deletedExternally state, and show “Vault file was deleted outside Next: <file>”.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — isInitialized remains true and most task-creation methods later guard on a missing generalTasksURL and silently do nothing; there is no recovery/recreate control.
  - Evidence: applyExternalLedgerDeletion sets generalTasksURL = nil but does not clear/reload vault.

- [ ] Handle external deletion of a project task ledger
  - Location: Next/Next/Core/WorkspaceStore.swift:483-493 — WorkspaceStore
  - Steps: Keep Next open > delete one project’s .tasks.md file externally.
  - Setup: MULTI_PROJECT with disposable project ledger.
  - Visibility: Setup-triggered.
  - Platform: Both.
  - Intended observable effect: Remove those tasks, retain the route with tasksURL nil, set deletedExternally state, and show deletion banner.
  - Priority: High
  - Pre-check: Looks complete as a warning path; no explicit restore/recreate affordance is shown.
  - Evidence: route is replaced with tasksURL: nil; banner emitted.

- [ ] Surface failure to read an externally changed ledger
  - Location: Next/Next/Core/WorkspaceStore.swift:430-446 — WorkspaceStore
  - Steps: Keep Next open > change a ledger and make it unreadable/remove access before refresh.
  - Setup: External permission or availability failure on a presented file.
  - Visibility: Setup-triggered.
  - Platform: Both.
  - Intended observable effect: Keep prior in-memory tasks and show “Unable to refresh externally changed file: <file>”.
  - Priority: High
  - Pre-check: Looks complete; vaultAvailabilityState is not updated to unavailable for this catch.
  - Evidence: refreshExternallyChangedLedger catch emits banner only.

- [ ] Observe same-vault edits arriving from a second device
  - Location: Next/Next/Core/Vault/VaultFilePresenter.swift:67-101 — VaultFilePresenter; Next/Next/Core/WorkspaceStore.swift:416-447 — WorkspaceStore
  - Steps: Link the same iCloud/shared vault on two devices > keep Next open on device A > edit/complete/add in Next or a file editor on device B > wait for iCloud propagation.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT with both devices authorized.
  - Visibility: User sees task/schedule projection change; no dedicated sync UI.
  - Platform: Both.
  - Intended observable effect: File-presenter event updates device A without relaunch.
  - Priority: High
  - Pre-check: Couldn't fully trace end-to-end iCloud event delivery; only existing loaded ledger URLs are registered, and there is no persistent sync status/history.
  - Evidence: NSFilePresenter registration per loaded ledger and changed-event reconciliation.

ICLOUD AVAILABILITY AND SYNC STATE

- [ ] Download a not-yet-local iCloud vault file during reload
  - Location: Next/Next/Core/Vault/BackgroundVaultWorker.swift:82-121 — ensureUbiquitousItemIsAvailable; Next/Next/Core/WorkspaceStore.swift:154-186 — reloadVaultContents
  - Steps: Evict a vault ledger from local storage while it remains in iCloud > launch/reload with network available.
  - Setup: iCloud Drive vault containing a notDownloaded ledger.
  - Visibility: Setup-triggered; no explicit progress control.
  - Platform: Both.
  - Intended observable effect: Start downloading, poll until current (up to 30 seconds), then load snapshot and set availability available.
  - Priority: High
  - Pre-check: Looks complete in code; the worker blocks its coordination queue in 250 ms sleeps and the published isSyncing state is not rendered.
  - Evidence: startDownloading(at:), polling loop, reload success sets vaultAvailabilityState = .available.

- [ ] Show iCloud download-timeout warning
  - Location: Next/Next/Core/Vault/BackgroundVaultWorker.swift:102-121 — ensureUbiquitousItemIsAvailable; Next/Next/Core/WorkspaceStore.swift:191-193 — WorkspaceStore
  - Steps: Use an evicted iCloud ledger > disable/throttle network so download remains pending beyond 30 seconds > launch/reload.
  - Setup: VAULT_UNAVAILABLE / iCloud notDownloaded or downloading.
  - Visibility: Transient banner after timeout.
  - Platform: Both.
  - Intended observable effect: Set downloading(fileName:) and show “Vault file is still downloading from iCloud: <file>”.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — there is no retry button, persistent downloading indicator, or automatic retry after the timeout.
  - Evidence: downloadTimedOut catch sets state and emits banner.

- [ ] Show iCloud unavailable warning
  - Location: Next/Next/Core/Vault/BackgroundVaultWorker.swift:89-113 — ensureUbiquitousItemIsAvailable; Next/Next/Core/WorkspaceStore.swift:194-196 — WorkspaceStore
  - Steps: Make an iCloud ledger report unavailable or make startDownloading fail > launch/reload.
  - Setup: VAULT_UNAVAILABLE.
  - Visibility: Transient banner.
  - Platform: Both.
  - Intended observable effect: Set unavailable(fileName:) and show “Vault file is unavailable from iCloud: <file>”.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — no recovery action/persistent status, and previous task data may remain visible after a failed reload.
  - Evidence: unavailable catch sets state and emits banner.

- [ ] Show generic vault-refresh failure
  - Location: Next/Next/Core/WorkspaceStore.swift:198-200 — WorkspaceStore
  - Steps: Cause parse, security-scope, transaction-recovery, coordination, or other non-availability error during reload.
  - Setup: Malformed recovery journal, denied security scope, or unreadable vault structure.
  - Visibility: Transient banner.
  - Platform: Both.
  - Intended observable effect: Show “Unable to refresh vault”.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — distinct actionable errors (including recovery journal external-change/malformed cases) collapse into one generic message, and availability state is unchanged.
  - Evidence: final reload catch emits generic banner.

- [ ] Inspect sync/download/deleted state visibility
  - Location: Next/Next/Core/WorkspaceStore.swift:10-25 — WorkspaceStore
  - Steps: Exercise active reload, iCloud timeout, unavailable file, and external deletion while navigating all visible app surfaces.
  - Setup: Each vaultAvailabilityState case and isSyncing true.
  - Visibility: Published state exists in store but no view reads it.
  - Platform: Both.
  - Intended observable effect: Intended to communicate synchronization/availability state.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — repository-wide search finds no UI consumer of isSyncing or vaultAvailabilityState; only transient banners expose some failures.
  - Evidence: state declarations/writes exist only in WorkspaceStore; no SwiftUI read outside it.

CONFLICT-SAFE WRITE AND ROLLBACK FEEDBACK

- [ ] Handle a normal task-line write conflict
  - Location: Next/Next/Core/Workspace/TaskMutationService.swift:708-723 — handleWriteResult
  - Steps: On two devices/editors, change the same task line between Next’s read and a description/date/completion write.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT; conflicting same-line edits.
  - Visibility: Optimistic row change followed by transient banner/reload.
  - Platform: Both.
  - Intended observable effect: Revert the optimistic mutation, reload canonical disk content, and show “File updated via iCloud — layout refreshed”.
  - Priority: High
  - Pre-check: Looks complete; wording does not say the attempted change was rejected.
  - Evidence: .conflict branch emits banner, reverts transaction, reloads.

- [ ] Handle a move-task source conflict
  - Location: Next/Next/Core/Workspace/TaskMutationService.swift:327-339 — moveTask
  - Steps: Open task move UI > modify source task/subtree externally before choosing destination.
  - Setup: MULTI_PROJECT and concurrent source edit.
  - Visibility: Transient banner after move attempt.
  - Platform: Both through platform-specific task controls.
  - Intended observable effect: Leave vault unchanged and show either source-changed or generic move failure.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: applyTaskTransaction conflict emits “Unable to move task — source changed outside Next”; catch emits “vault was not changed”.

- [ ] Handle a batch-update conflict
  - Location: Next/Next/Core/Workspace/TaskMutationService.swift:583-593 — applyBatch
  - Steps: Start a batch schedule/review/proposal update while externally editing one included line.
  - Setup: Multi-task batch plus concurrent edit.
  - Visibility: Transient banner.
  - Platform: Both where batch workflows are exposed.
  - Intended observable effect: Reject atomically, reload/revert, and show “Batch update conflict detected — vault was not changed”.
  - Priority: High
  - Pre-check: Looks complete; callers often dismiss before asynchronous batch result arrives.
  - Evidence: applyBatchAndWait .conflict branch banner.

- [ ] Handle project-color frontmatter conflict
  - Location: Next/Next/Core/Workspace/TaskMutationService.swift:814-838 — updateProjectColor
  - Steps: Open project color picker > externally edit the matching project note frontmatter > choose a color.
  - Setup: Project note exists and can be edited concurrently.
  - Visibility: Optimistic color may appear, followed by banner/reload on conflict.
  - Platform: Both.
  - Intended observable effect: Preserve external note content and show “Project note changed outside Next — color update was not applied”.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — palette is optimistically updated before persistence, but conflict path reloadVaultContents reads mapping later; watch for a temporary or stuck color.
  - Evidence: catalog updated before async overwrite; conflict emits banner and reloads.

- [ ] Handle task reorder conflict
  - Location: Next/Next/Core/Workspace/TaskMutationService.swift:970-994 — reorderTasks
  - Steps: On macOS drag-reorder while another editor changes the same ledger.
  - Setup: At least two tasks plus external concurrent edit.
  - Visibility: Transient banner after drag.
  - Platform: macOS only (current reorder UI).
  - Intended observable effect: Reject reorder, roll back, reload, and show “Reorder conflict detected — reloading...”.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: atomic write .conflict branch emits banner and reverts.

- [ ] Handle recurring-task completion conflict
  - Location: Next/Next/Core/Workspace/TaskMutationService.swift:1103-1136 — completeRecurringTask
  - Steps: Complete a recurring task while another device edits its line.
  - Setup: RECURRING_TASKS plus concurrent edit.
  - Visibility: Transient banner after completion affordance.
  - Platform: Both.
  - Intended observable effect: Avoid archiving/appending partial occurrences, revert, reload, and show “Recurring task changed outside Next — nothing was written”.
  - Priority: High
  - Pre-check: Looks complete; confirm the optimistic tactile state returns to canonical state after reload.
  - Evidence: applyTaskTransaction conflict/catch branches.

- [ ] Show friendly filesystem rollback errors
  - Location: Next/Next/Core/WorkspaceStore.swift:520-555 — revertLatestTransaction/friendlyErrorMessage
  - Steps: During an optimistic task mutation, respectively move/delete the file, fill the disk, make the volume read-only, and cause an unknown write error.
  - Setup: Disposable vault copies for file-not-found, out-of-space, read-only, generic failure.
  - Visibility: Transient banner after optimistic UI reverts.
  - Platform: Both.
  - Intended observable effect: Restore previous task state and show the matching friendly message.
  - Priority: High
  - Pre-check: Looks complete; many lower layers substitute their own generic failureMessage and may not route the original CocoaError into this mapping.
  - Evidence: CocoaError cases map to three messages; default says changes were reverted.

- [ ] Observe transient banner timing and replacement
  - Location: Next/Next/App/AppRootView.swift:26-31 — AppRootView; Next/Next/Features/Workspace/MacAppRootView.swift:148-153 — MacAppRootView; Next/Next/Core/WorkspaceStore.swift:557-565 — emitBanner
  - Steps: Trigger one banner; trigger a second within 2.5 seconds; wait; test VoiceOver and long filenames/messages.
  - Setup: Any two error/success banner triggers.
  - Visibility: Top overlay whenever bannerMessage is nonnil.
  - Platform: Both.
  - Intended observable effect: Show newest message and remove it 2.5 seconds after its own emission.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — banner has no dismiss action, no explicit accessibility live-region trait, no queue/history, and fixed timeout may make long/actionable messages easy to miss.
  - Evidence: TransientBannerView is Text-only; emitBanner sleeps 2.5 seconds and clears only matching message.

HANDOFF / CONTINUITY ACROSS DEVICES

- [ ] Advertise a task for Handoff
  - Location: Next/Next/Features/Todo/TaskRowView.swift:327-331 — TaskRowView; Next/Next/ContentView.swift:50-57 — ContentView; Next/Next/Core/Workspace/HandoffController.swift:18-30 — HandoffController
  - Steps: On iOS, open To-do > tap a task title to begin inline editing > inspect Handoff availability on a nearby signed-in device.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT, same Apple ID, Handoff enabled, task with stable ID.
  - Visibility: Trigger is the iOS inline-title tap; no explicit Handoff UI in Next.
  - Platform: Both as sender/receiver, but current task-advertisement trigger is only in TaskRowView’s iOS route.
  - Intended observable effect: Publish an eligible NSUserActivity titled with task name and containing task/project identifiers.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — macOS MacTaskEditorPopover/double-click path never posts nextHandoffTaskViewed, so macOS cannot advertise task viewing through its reachable task screen.
  - Evidence: only TaskRowView.beginEditing posts the viewed notification.

- [ ] Continue a valid task Handoff
  - Location: Next/Next/NextApp.swift:35-37,81-83 — NextApp; Next/Next/Core/Workspace/HandoffController.swift:46-51 — HandoffController; Next/Next/ContentView.swift:62-73 — ContentView
  - Steps: Advertise a task on device A > accept the Handoff icon/activity on device B with the same vault and task present.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT with stable IDs synchronized.
  - Visibility: System Handoff entry point.
  - Platform: Both.
  - Intended observable effect: Switch to To-do on macOS/iOS and show “Opened task from Handoff”.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — handler verifies existence and emits a banner but does not select, scroll to, expand, highlight, or open the requested task; on iOS it only changes active tab via a separate notification listener.
  - Evidence: ContentView checks allTasks then emits banner; no task ID is stored for navigation.

- [ ] Continue a task Handoff whose task is missing in the receiving vault
  - Location: Next/Next/ContentView.swift:62-71 — ContentView
  - Steps: Advertise on device A > delete the task or link a different vault on device B > accept Handoff.
  - Setup: Missing task ID / different shared-vault state.
  - Visibility: System Handoff entry point.
  - Platform: Both.
  - Intended observable effect: Navigate toward To-do and show “The Handoff task is no longer in this vault”.
  - Priority: High
  - Pre-check: Looks complete as a warning; it cannot distinguish sync delay from deletion/wrong vault and offers no retry.
  - Evidence: guard searches stableID/id; failure emits banner.

- [ ] Advertise the currently viewed schedule date for Handoff
  - Location: Next/Next/Features/Schedule/ScheduleView.swift:113-115 — ScheduleView; Next/Next/Features/Schedule/MacScheduleView.swift:490,496 — MacScheduleView; Next/Next/Core/Workspace/HandoffController.swift:32-42 — HandoffController
  - Steps: Open/change the schedule date on one device > inspect Handoff on another.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT; Handoff enabled.
  - Visibility: Setup-triggered when schedule views post viewed-date notifications.
  - Platform: Both.
  - Intended observable effect: Publish NSUserActivity containing dateString.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: nextHandoffScheduleViewed is consumed by ContentView and advertised.

- [ ] Continue a schedule Handoff
  - Location: Next/Next/NextApp.swift:38-40,84-86 — NextApp; Next/Next/Core/Workspace/HandoffController.swift:52-54 — HandoffController; Next/Next/ContentView.swift:74-78 — ContentView
  - Steps: Advertise a non-default date on device A > accept Handoff on device B.
  - Setup: SECOND_DEVICE_OR_SHARED_VAULT and identifiable date.
  - Visibility: System Handoff entry point.
  - Platform: Both.
  - Intended observable effect: Open the Schedule tab at the advertised date.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — the receiving handlers switch tabs but discard/ignore the date payload, so the schedule does not navigate to the handed-off date.
  - Evidence: continueActivity posts date as object; ContentView/WorkspaceTabContainer handlers ignore the object.

NOTIFICATION / PERMISSION SURFACES

- [ ] Request local notification permission
  - Location: Next/Next/Core/Vault/LocalNotificationService.swift:7-9 — LocalNotificationService
  - Steps: Intended path: invoke notification enablement on a fresh install > respond Allow/Don’t Allow to the system prompt.
  - Setup: Reset notification authorization.
  - Visibility: No human trigger was found in current source.
  - Platform: Both where UserNotifications is available.
  - Intended observable effect: Request alert, sound, and badge authorization.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — requestAuthorization has no call site, discards granted/error results, and no settings/control surfaces permission state.
  - Evidence: repository search finds only the method definition.

- [ ] Receive a scheduled task notification
  - Location: Next/Next/Core/Vault/LocalNotificationService.swift:11-49 — LocalNotificationService
  - Steps: Intended path: schedule a dated/timed task > wait until its date/time > tap notification.
  - Setup: Notification permission granted and future scheduled task.
  - Visibility: No scheduling call site or notification-response/deep-link handler was found.
  - Platform: Both.
  - Intended observable effect: Deliver task title/body at its start time or 9:00 AM.
  - Priority: Med
  - Pre-check: Looks incomplete or stubbed — scheduleNotification/removeNotification have no call sites; there is no response handler to open the task, and task.id may not be stable across reloads when stable metadata is absent.
  - Evidence: LocalNotificationService is never referenced outside its own file.

ADDITIONAL VAULT-SURFACE GAPS / RECONCILIATION

- [ ] Use menu-bar quick add while the vault is unlinked/unavailable
  - Location: Next/Next/Features/Workspace/MenuBarExtraContentView.swift:58-66,89-96 — MenuBarExtraContentView; Next/Next/Core/Workspace/TaskMutationService.swift:362-365 — createTask
  - Steps: On macOS, open the menu-bar extra with no initialized vault or after General ledger deletion > type a task > press Return/click plus.
  - Setup: UNLINKED_VAULT and externally deleted General ledger.
  - Visibility: MenuBarExtra exists independently of main-window initialization.
  - Platform: macOS only.
  - Intended observable effect: Ideally explain that a vault must be linked/repaired.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — input remains available; createTask guards missing currentGeneralTasksURL and silently returns, then MenuBarExtra clears quickAddTitle as though captured.
  - Evidence: addTask always clears title after workspaceStore.createTask; mutation service early guard has no banner/result.

- [ ] Read vault identity/location from the UI
  - Location: Next/Next/Core/WorkspaceStore.swift:72-74 — currentRootFolderURL; repository-wide UI search
  - Steps: Link one of two similarly populated vaults > inspect To-do, Schedule, sidebar, Settings, and menu-bar extra for the active folder name/path.
  - Setup: Two vaults with similar content.
  - Visibility: No active-vault identity UI was found; Finder reveal is the only indirect path on macOS.
  - Platform: Both.
  - Intended observable effect: Let a human confirm which shared/local vault is active before testing or editing.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — currentRootFolderURL is not displayed by any view, and iOS has no Reveal equivalent.
  - Evidence: repository search finds no SwiftUI Text/Label bound to currentRootFolderURL.

TOTAL CHECKLIST ROWS: 40

## 6. Liquid-glass migration branch review

LIQUID-GLASS BRANCH / MIGRATION-SURFACE AUDIT
=============================================

Repository topology
-------------------
- Compared refs without switching the shared worktree:
  - current: `main` at `55b0a2e`
  - requested branch: `feature/liquid-glass-migration` at `09f1ba3`
  - merge base: `09f1ba3`
- `git rev-list --left-right --count main...feature/liquid-glass-migration` returns `22 0`.
- Therefore the named feature branch has zero unique commits, is 22 commits behind main, and is a direct ancestor of main.
- The branch tip is also `master` and its tip commit is titled `Implement Phase 3 paper-native refinements`.
- There are no branch-only interactions to merge into main and no true branch-vs-main conflict. Main contains the complete branch snapshot plus 22 later commits.
- The accumulated branch-to-main diff spans 145 files (14,348 insertions, 1,813 deletions). That diff includes many unrelated later features—App Intents, widgets, Live Activity, availability/Auto-Plan, review mode, notifications, AI configuration, and vault infrastructure—so it must not be described as “the Liquid Glass migration diff.”

What “migration” actually means in this branch
-----------------------------------------------
- Repository-wide source search at the feature-branch tip found no `glassEffect`, `GlassEffect`, `.buttonStyle(.glass...)`, or material-background usage.
- The tip commit adds and propagates paper-native design primitives:
  - `PaperAccessibilityPolicy`
  - `paperSurface`
  - `paperControlBorder`
  - semantic theme colors
  - `PaperMotion` with Reduce Motion handling
  - paper-styled dock/sidebar/calendar/task/AI surfaces
- The tip commit changes 30 files with 664 insertions and 531 deletions. This is the bounded migration-specific change set.
- Static conclusion: the branch name is stale or misleading. It represents a paper-design refinement snapshot, not a partially implemented Apple Liquid Glass API migration.

Manual-test fixture
-------------------
- Build the branch in a separate worktree or archived checkout; do not switch the active shared checkout.
- Compare the exact same fixture vault, appearance mode, window/device size, Dynamic Type setting, and accessibility settings against current main.
- Use both light/dark appearance, Reduce Motion on/off, Reduce Transparency on/off, Increase Contrast on/off, and Differentiate Without Color on/off.
- Treat all rows below as visual/interaction comparisons. Do not infer working/passing status from this audit.


MIGRATION-SPECIFIC MANUAL CHECKS
================================

- [ ] Confirm the branch renders a paper-native design rather than Liquid Glass
  - Location: `feature/liquid-glass-migration:Next/Next/DesignSystem/Theme/PaperTheme.swift:1-210 — PaperTheme`; representative use `Features/Workspace/Components/FloatingPaperDock.swift:3-34`
  - Steps: Launch the isolated branch build > inspect To-do, Schedule, AI, sidebar/dock, sheets, and cards in light/dark mode.
  - Setup: Branch build plus populated vault.
  - Visibility: All primary screens.
  - Platform: Both
  - Intended observable effect: Surfaces use solid semantic paper colors, strokes, rounded cards, and small shadows; no translucent glass/refraction treatment should be expected from source.
  - Priority: High
  - Pre-check: Looks complete as a paper-native refinement; looks incomplete if the actual product requirement was Apple Liquid Glass, because no Liquid Glass API exists in the branch.
  - Evidence: `paperSurface`, `paperControlBorder`; zero source matches for Liquid Glass/material APIs.

- [ ] Compare paper surfaces with Reduce Transparency enabled
  - Location: `feature/liquid-glass-migration:Next/Next/DesignSystem/Theme/PaperTheme.swift:116-163 — PaperAccessibilityPolicy/PaperSurfaceModifier`
  - Steps: Open several paper cards/sheets > enable Reduce Transparency in system accessibility settings > revisit each surface.
  - Setup: Branch build; light and dark appearance.
  - Visibility: Every view using `paperSurface`.
  - Platform: Both
  - Intended observable effect: Add a solid canvas backing and strengthen border separation rather than relying on transparency.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `usesSolidBacking`, `background(policy.usesSolidBacking ? PaperTheme.canvas : Color.clear)`.

- [ ] Compare paper borders with Increase Contrast enabled
  - Location: `feature/liquid-glass-migration:Next/Next/DesignSystem/Theme/PaperTheme.swift:116-184 — PaperAccessibilityPolicy/PaperSurfaceModifier/PaperControlBorderModifier`
  - Steps: Inspect the same cards and icon controls with Increase Contrast off/on.
  - Setup: Branch build.
  - Visibility: All `paperSurface` and `paperControlBorder` consumers.
  - Platform: Both
  - Intended observable effect: Use emphasis-line color and increase thin borders from 0.5 points to at least 0.9 points.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `strengthensSeparation`, `borderWidth(base:)`.

- [ ] Compare selection affordances with Differentiate Without Color enabled
  - Location: policy `feature/liquid-glass-migration:Next/Next/DesignSystem/Theme/PaperTheme.swift:116-184`; dock `Features/Workspace/Components/FloatingPaperDock.swift:3-34`; palette `Shared/Components/ProjectPalettePicker.swift:3-47`
  - Steps: Enable Differentiate Without Color > select each dock tab and project palette color > inspect selected/nonselected controls.
  - Setup: Branch build; multiple projects.
  - Visibility: dock and palette picker; all paper controls also receive stronger borders.
  - Platform: Both
  - Intended observable effect: Selected dock tab gets explicit selection trait and stronger separation; selected palette has a visible ring and selected accessibility trait.
  - Priority: High
  - Pre-check: Looks complete.
  - Evidence: `showBorders`, `.accessibilityAddTraits(.isSelected)`, `paperControlBorder`.

- [ ] Compare screen transitions and direct-manipulation feedback with Reduce Motion enabled
  - Location: `feature/liquid-glass-migration:Next/Next/DesignSystem/Theme/PaperMotion.swift:1-41 — PaperMotion`; consumers include `TodoView.swift:8,140-206`, `ScheduleView.swift:8,99-145`, `MacScheduleView.swift:9,115-207`, `WorkspaceTabContainerView.swift:14`, `MacAppRootView.swift:16`, AI thread/list/inspector
  - Steps: With Reduce Motion off, switch tabs, expand/collapse quick-add, move dates, open/close staging, select AI conversations, and manipulate schedule cards > repeat with Reduce Motion on.
  - Setup: Branch build with tasks, staged tasks, and AI conversations.
  - Visibility: Named transitions and spring-based actions.
  - Platform: Both
  - Intended observable effect: Preserve state changes while suppressing/reducing spring transitions under Reduce Motion.
  - Priority: High
  - Pre-check: Looks complete for the migrated consumers; couldn't fully trace every remaining raw animation outside the tip commit.
  - Evidence: `PaperMotion.perform(... reduceMotion:)` and `PaperMotion.transition`.

- [ ] Compare mobile dock tab styling and selected state against current main
  - Location: branch `feature/liquid-glass-migration:Next/Next/Features/Workspace/Components/FloatingPaperDock.swift:3-34 — FloatingPaperDock`; main `Next/Next/Features/Workspace/Components/FloatingPaperDock.swift:3-9` and `GlitchFreeDock.swift:3-74`
  - Steps: In branch and main, cycle To-do/Schedule/AI by tapping each dock item; test light/dark, large Dynamic Type, and Differentiate Without Color.
  - Setup: iOS branch and main builds.
  - Visibility: bottom dock when not hidden by staging/keyboard focus.
  - Platform: iOS only
  - Intended observable effect: Branch uses three separately raised paper cards inside a paper tray; main delegates to `GlitchFreeDock`, which uses a shared surface and animated selection capsule.
  - Priority: High
  - Pre-check: Couldn't fully trace design intent — main deliberately replaced the branch implementation, but retained `FloatingPaperDock` as a one-line legacy wrapper, which is evidence of a transitional component seam.
  - Evidence: branch `ForEach` Buttons with `paperSurface`; main `GlitchFreeDock`.

- [ ] Compare macOS sidebar paper styling and native List behavior
  - Location: `feature/liquid-glass-migration:Next/Next/Features/Workspace/MacSidebarView.swift:26-106 — MacSidebarView`
  - Steps: Launch branch on macOS > select every shortcut, inspect vault card and project list, scroll, resize/collapse sidebar, enable contrast/accessibility variants.
  - Setup: Populated multi-project vault.
  - Visibility: macOS sidebar.
  - Platform: macOS only
  - Intended observable effect: Paper-styled vault/shortcut rows coexist with native `.listStyle(.sidebar)` scrolling and selection behavior.
  - Priority: High
  - Pre-check: Couldn't fully trace whether the native sidebar List inside a paper-styled canvas is intentional or a half-migrated visual seam; source mixes both systems in the same view.
  - Evidence: `paperSurface` at branch lines 50/73 and `.listStyle(.sidebar)` at line 104.

- [ ] Compare macOS Schedule toolbar, staging ribbon, chips, and blocks
  - Location: `feature/liquid-glass-migration:Next/Next/Features/Schedule/MacScheduleView.swift:145-193,210-243,414-539 — MacScheduleView/MacStagingChip/MacScheduleBlockView`
  - Steps: Navigate days, change span, drag a staging task, hover/double-click/context-click schedule blocks, and inspect light/dark/contrast/reduced-motion states in branch and main.
  - Setup: Scheduled and unscheduled tasks, including completed and overlapping blocks.
  - Visibility: macOS Schedule.
  - Platform: macOS only
  - Intended observable effect: Branch migration replaces ad-hoc backgrounds/corners with semantic canvas/surface colors, 10-point continuous corners, paperSurface wrappers, hover-emphasis borders, and paper shadows.
  - Priority: High
  - Pre-check: Looks complete within the branch’s older Schedule implementation; main subsequently rewrote much of MacScheduleView, so use this as a visual regression comparison, not feature-parity comparison.
  - Evidence: tip commit `09f1ba3` MacScheduleView diff.

- [ ] Compare mobile Schedule grid, staging sheet, blocks, and Edit Item sheet
  - Location: `feature/liquid-glass-migration:Next/Next/Features/Schedule/ScheduleView.swift:1-145`; `Components/{BottomSheet.swift:1-61,ScheduleTimelineGrid.swift:1-341,ScheduleBlockView.swift:1-323,EditScheduleItemView.swift:39-143}`
  - Steps: Change day span, open staging, drag a task into the grid, complete/edit/move/resize a block, and inspect Edit Item in both appearance modes and accessibility variants.
  - Setup: iOS branch build with staged and scheduled tasks.
  - Visibility: iOS Schedule and Edit Item sheet.
  - Platform: iOS only
  - Intended observable effect: Consistent paper grid/card/sheet surfaces with semantic ink colors and accessibility-aware motion/borders.
  - Priority: High
  - Pre-check: Couldn't fully trace migration completeness — the screen is consistently paper-styled, but several controls remain native DatePickers and plain Buttons by design; branch also predates current Auto-Plan and walkthrough behavior.
  - Evidence: `paperSurface`, `PaperIconButton`, `PaperMotion`.

- [ ] Compare mobile To-do task cards and quick-add composer
  - Location: `feature/liquid-glass-migration:Next/Next/Features/Todo/TodoView.swift:1-467`; `TaskRowView.swift:1-541`
  - Steps: Expand/collapse quick add, choose project/date, create a task, expand/edit a task, use palette editing, complete/delete, and repeat with Reduce Motion/contrast settings.
  - Setup: iOS branch build with multiple projects and tasks.
  - Visibility: To-do screen and task editors.
  - Platform: iOS only
  - Intended observable effect: Task/composer/editor controls use semantic paper fills, borders, shadows, and reduce-motion-aware transitions.
  - Priority: High
  - Pre-check: Looks complete for the branch snapshot; main later adds hierarchy/subtask visuals and other behavior, so screenshots will not be feature-identical.
  - Evidence: branch `paperSurface` uses in TodoView and TaskRowView; `PaperMotion` substitutions in tip commit.

- [ ] Compare the shared project palette picker across iOS and macOS
  - Location: `feature/liquid-glass-migration:Next/Next/Shared/Components/ProjectPalettePicker.swift:3-47 — ProjectPalettePicker`; consumers `TodoView.swift:432`, `MacTodoView.swift:303`
  - Steps: Open project-color editing on iOS and macOS > select every palette option > inspect selected ring, accessibility label/value/trait, and light/dark colors.
  - Setup: MULTI_PROJECT branch build.
  - Visibility: Project color editor.
  - Platform: Both
  - Intended observable effect: Reuse one accessible palette control instead of platform-specific duplicated circles.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: shared picker introduced by `09f1ba3`, `.accessibilityAddTraits(.isSelected)`.

- [ ] Compare AI list, conversation thread, composer, message, and proposal paper surfaces
  - Location: branch `feature/liquid-glass-migration:Next/Next/Features/AI/Components/{AIConversationListView.swift,AIConversationThreadView.swift,AIMessageComposer.swift,AIChatMessageBubble.swift,AIProposalCard.swift}`
  - Steps: Open/create/select AI conversations, scroll messages, send a message, copy content, and interact with a proposal; repeat compact/regular layouts, light/dark, Reduce Motion, and contrast variants.
  - Setup: Branch build with AI configured and conversations/proposals.
  - Visibility: AI workspace.
  - Platform: Both
  - Intended observable effect: Conversation list/thread use safe-area composers and paper surfaces; send/copy controls use shared paper borders; proposals use semantic editor/success surfaces.
  - Priority: High
  - Pre-check: Looks complete for the branch snapshot; main later changes AI interaction and configuration substantially.
  - Evidence: `paperSurface`, `paperControlBorder`, `safeAreaInset`, `PaperMotion`.

- [ ] Compare macOS AI inspector migration
  - Location: `feature/liquid-glass-migration:Next/Next/Features/AI/MacAIInspectorView.swift:1-267 — MacAIInspectorView`
  - Steps: Open AI inspector > select/new conversations > send prompt > inspect context/status cards and resize inspector in both appearances.
  - Setup: macOS branch build with AI configured.
  - Visibility: macOS inspector.
  - Platform: macOS only
  - Intended observable effect: Simplified paper-native inspector sections with semantic surfaces and Reduce Motion-aware transitions.
  - Priority: Med
  - Pre-check: Couldn't fully trace feature equivalence — the migration commit removes a large amount of prior inspector code while adding fewer replacement lines, and main later expands the inspector again.
  - Evidence: `09f1ba3` changes MacAIInspectorView by 206 lines with substantial deletion; branch paper surfaces at lines 97,132,244.

- [ ] Compare Appearance control border and appearance-state indicator
  - Location: `feature/liquid-glass-migration:Next/Next/Shared/Components/AppearanceSettingsButton.swift:1-39 — AppearanceSettingsButton`; `PaperIconButton.swift:1-23`
  - Steps: Open appearance settings > select each appearance mode > inspect header icon border/indicator in normal, Reduce Transparency, Increase Contrast, and Differentiate Without Color states.
  - Setup: Branch build.
  - Visibility: screen headers containing AppearanceSettingsButton.
  - Platform: Both
  - Intended observable effect: Use shared accessibility-aware circular paper border and expose current appearance value.
  - Priority: Med
  - Pre-check: Looks complete.
  - Evidence: `paperControlBorder`, accessibility label/value.

- [ ] Compare onboarding paper card and action styling
  - Location: `feature/liquid-glass-migration:Next/Next/Features/Onboarding/OnboardingView.swift:1-47 — OnboardingView`
  - Steps: Launch with no linked vault > inspect explanation card > choose/select vault and cancel/retry as applicable in light/dark and contrast modes.
  - Setup: First launch/no vault linked.
  - Visibility: onboarding.
  - Platform: Both
  - Intended observable effect: Onboarding content uses the same paper surface/border language as the rest of the app.
  - Priority: High
  - Pre-check: Looks complete for the branch’s older onboarding; main later adds walkthrough surfaces not present here.
  - Evidence: `.paperSurface(stroke: PaperTheme.emphasisLine)`.


MIXED / TRANSITIONAL DESIGN FINDINGS
====================================

- [ ] Inspect native prominent buttons embedded inside paper-native surfaces
  - Location: branch `feature/liquid-glass-migration:Next/Next/Features/Schedule/MacScheduleView.swift:651`; `Features/Todo/MacTodoView.swift:520`; main additionally uses native bordered styles in `AISettingsSheet.swift:268-290`, `WeekPlanPreviewSheet.swift:82`, `AvailabilitySettingsSheet.swift:85`, `MacScheduleView.swift:325,363,1321`, `MacTodoView.swift:668`
  - Steps: Open each destination and compare native bordered/prominent actions with adjacent custom paper Buttons in light/dark, tint changes, hover/pressed, and increased-contrast states.
  - Setup: Branch/main builds with relevant sheets populated.
  - Visibility: create/edit forms, review/settings/availability and calendar actions.
  - Platform: Both
  - Intended observable effect: Confirm whether native control chrome harmonizes with paper surfaces or appears as a separate legacy/current system.
  - Priority: Med
  - Pre-check: Couldn't fully trace design intent — code deliberately mixes native `.bordered/.borderedProminent` with custom `.plain + paperSurface`; this is the strongest concrete “half-migrated” visual candidate, but not proof of a defect.
  - Evidence: exact style call sites above.

- [ ] Inspect native Form/List/segmented/toggle styles inside paper-themed screens
  - Location: branch `MacSidebarView.swift:104` (`.listStyle(.sidebar)`); main `MacScheduleView.swift:371,1420`, `QuickAddCaptureSheetView.swift:37`, `AvailabilitySettingsSheet.swift:48`
  - Steps: Compare sidebar List, segmented day span, grouped forms, button-style weekday toggles, and surrounding custom paper cards.
  - Setup: Main build plus branch for sidebar comparison.
  - Visibility: sidebar, Schedule toolbar/New Event, quick add, Availability.
  - Platform: Both
  - Intended observable effect: Determine whether native container/control styling reads as intentional platform adaptation or unfinished migration.
  - Priority: Med
  - Pre-check: Couldn't fully trace — mixed style systems are present, but the code contains no migration marker or TODO identifying them as unfinished.
  - Evidence: native style modifiers alongside `paperSurface` consumers.

- [ ] Inspect old and new selection-accent naming
  - Location: main `Next/Next/DesignSystem/Theme/PaperTheme.swift:16,85-90`; current legacy uses `AIChatMessageBubble.swift:26`, `AIConversationListRow.swift:11`, `AIMessageComposer.swift:32`, `AppearanceSettingsButton.swift:45`; new uses include `ScheduleView.swift:167`, `GlitchFreeDock.swift:59`, `SettingsSheet.swift:99-106`
  - Steps: In main, inspect selected dock/settings/schedule states alongside AI avatar/list/composer and appearance indicator in light/dark themes.
  - Setup: Main build with AI content.
  - Visibility: cross-screen accent uses.
  - Platform: Both
  - Intended observable effect: All aliases currently resolve to the same asset, so color should remain consistent.
  - Priority: Low
  - Pre-check: Looks incomplete or stubbed — Static note: Looks incomplete or transitional at the naming layer — `selectionAccent` was introduced as the sole selected-control accent, while `accentPill` remains as an alias and is still used in several interactive AI/appearance surfaces.
  - Evidence: alias comment in PaperTheme and call sites above.

- [ ] Inspect retained wrapper after dock implementation replacement
  - Location: main `Next/Next/Features/Workspace/Components/FloatingPaperDock.swift:3-9`; `GlitchFreeDock.swift:3-74`
  - Steps: Exercise all dock tabs repeatedly, rotate/resize, background/foreground app, and use accessibility settings; compare with branch dock.
  - Setup: Main and branch iOS builds.
  - Visibility: mobile dock.
  - Platform: iOS only
  - Intended observable effect: Main’s wrapper should expose only the new implementation with no flash of branch-era per-tab paper cards.
  - Priority: High
  - Pre-check: Looks complete at runtime, but code structure is transitional: old component name remains solely as a forwarding wrapper to new `GlitchFreeDock`.
  - Evidence: entire `FloatingPaperDock.body` is `GlitchFreeDock(activeTab:)`.


BRANCH-GAP FINDINGS (not migration defects)
===========================================

- The feature branch predates all 22 main commits after `09f1ba3`. It lacks current:
  - widgets, control widgets, Live Activity;
  - App Intents/Shortcuts and week-plan review;
  - Auto-Plan, availability settings, external Calendar overlay;
  - review mode, bulk selection/actions, richer search/filter;
  - walkthrough/coachmarks and Handoff;
  - settings aggregation and expanded AI configuration;
  - later macOS Schedule/To-do rewrites and current dock implementation.
- These absences must not be labeled “half-migrated Liquid Glass.” They are ordinary branch staleness.
- No branch-specific screenshots or runtime build were produced in this static audit. The exact visual comparisons above remain manual checks.
- No source evidence supports calling any surface a partial Apple Liquid Glass implementation. The supportable descriptions are:
  1. “paper-native migration/refinement,”
  2. “mixed native SwiftUI and custom paper styling,” and
  3. “stale ancestor branch.”

Count
-----
19 manual checklist rows.


## 7. Signing and cross-process integration

- [ ] Verify app/widget App Group sharing and bookmark visibility
  - Location: `Next/Next/Next.entitlements:22 — App Group entitlement`; `Next/nextWidget/nextWidget.entitlements:5 — App Group entitlement`; `Next/Next/Core/Workspace/BookmarkStorageService.swift:17 — BookmarkStorageService`; `Next/Next/Core/Vault/UserDefaultsBookmarkResolver.swift:10 — UserDefaultsBookmarkResolver`
  - Steps: Install a signed app and widget build > link a disposable vault in the app > terminate the app > run Create Task, Toggle Task, and Get Today's Tasks from Shortcuts > invoke both control widgets > reopen the app and inspect the same vault.
  - Setup: Signed device build with the app and widget extension installed, provisioned App Group access, `POPULATED_VAULT`, and at least one incomplete task.
  - Visibility: Cross-process app, Shortcuts, and widget entry points.
  - Platform: Both
  - Intended observable effect: The app, Intents, and extension resolve the same security-scoped bookmark and operate on the same disposable vault.
  - Priority: High
  - Pre-check: Looks incomplete or stubbed — the app and widget use the placeholder-looking App Group `group.com.yourdomain.Next` while their bundle IDs use `com.matta.Next`; successful provisioning and cross-process suite access cannot be established from source.
  - Evidence: The literal `group.com.yourdomain.Next` appears in both entitlements and all bookmark-suite constructors.

## Coverage reconciliation and exclusions

- Raw interaction searches were reconciled against the rows above. Passive uses of `contentShape`, `allowsHitTesting`, presentation styling, focus state, and drag-indicator styling were attached to their actual human trigger instead of receiving meaningless standalone rows.
- Repeated `ForEach` controls are represented as a repeated-control row when the handler and behavior are identical. Exercise every visible generated option, project, provider, weekday, task, conversation, and proposal item.
- Purely passive labels, badges, gridlines, background materials, timers, priority chips, recurrence chips, transient banners, and accessibility-only decoration are documented as observations or setup states rather than falsely described as controls.
- Parsed task links render as text in the inspected task row; no reachable `Link`/`openURL` action was found for them.
- The repository contains no share-extension target.
- `LocalNotificationService.requestAuthorization()` has no discovered call site. Notification authorization and delivery therefore remain an orphaned surface rather than a reachable settings control.
- `NextFocusFilterIntent` posts `.nextFocusFilterDidChange`, but no receiver was discovered in the app source. Treat the Focus filter as incomplete until manually demonstrated.
- The conventional `nextWidget` still contains template-style time/favorite-emoji content; it is retained as a low-priority stub check.
- The app project did not expose an explicit Calendar usage-description build setting in the inspected project file, despite a macOS Calendar permission request path. Check the built app configuration carefully before invoking it.
- The inspected project settings did not expose an explicit `NSSupportsLiveActivities` value. Live Activity requests also swallow system errors, so test both allowed and denied states carefully.
- Static inventory cannot establish runtime reachability produced by remote configuration, OS behavior, entitlement provisioning, unavailable SDK features, or vault contents not represented in source.

## Manual result convention

After testing, Harsha may append a result beneath any row. Suggested neutral values are `Observed`, `Not observed`, `Blocked by setup`, and `Needs investigation`; the inventory itself intentionally supplies none.
