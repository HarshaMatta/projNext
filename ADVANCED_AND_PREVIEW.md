# Advanced and Preview Features

Do not start here. Use this only after the core daily workflow and AI story have been tested.

These checks are valuable for investor ambition, employer engineering depth, and collaborator roadmap conversations. Several are known from static inspection to be incomplete, configuration-sensitive, or difficult to demonstrate reliably. A failed check can still become a clearly labeled “In progress” slide.

## Highest-value optional demonstrations

### External Calendar busy-time overlay

- Test: On macOS, request Calendar access and display external events as read-only busy blocks.
- Why it matters: Shows planning against real-world constraints.
- Current caution: The project did not expose an explicit Calendar usage-description build setting during static inspection.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip
- [ ] Capture obtained

### Scheduling availability model

- Test: Configure workday hours, lunch, buffer, weekdays, and protected time; then regenerate a plan.
- Why it matters: Demonstrates that Auto-Plan is constraint-aware rather than random.
- Current caution: Use a disposable vault because settings are persisted into the workspace.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip
- [ ] Capture obtained

### Editable week-plan review

- Test: Re-plan, exclude placements, change days/times, drag proposals between days, and apply selected placements.
- Why it matters: Strongest evidence of human-supervised AI automation.
- Current caution: Invalid time input can leave the previous valid proposal state visible; check carefully before presenting.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip
- [ ] Capture obtained

### Conflict-safe shared-vault writes

- Test: Modify the same disposable task externally while editing it in Next, then attempt the Next write.
- Why it matters: Shows engineering depth behind a shared Markdown vault.
- Current caution: This is difficult to communicate visually; use a diagram or code/architecture slide if the UI result is merely a banner.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip
- [ ] Capture obtained

### iCloud downloading and unavailable states

- Test: Exercise a not-yet-local iCloud file and an unavailable file.
- Why it matters: Demonstrates awareness of real distributed-file behavior.
- Current caution: Sync state is published but not rendered persistently; warnings may only appear as transient banners.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip
- [ ] Capture obtained

## AI depth and configuration

### Apple Intelligence eligibility

- Test: Choose Apple Intelligence on eligible and ineligible devices.
- Why it matters: Supports an on-device/private intelligence story.
- Current caution: Selecting it remains possible when unavailable; the user may land in an unavailable state.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Bring-your-own-key provider choice

- Test: Compare Anthropic, OpenAI, and Gemini provider selection without exposing credentials.
- Why it matters: Avoids lock-in and demonstrates flexible architecture.
- Current caution: A non-empty key can appear “Connected” without a validated request.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Provider connection validation

- Test: Use disposable valid and invalid keys for each provider.
- Why it matters: Shows production-minded credential configuration.
- Current caution: Gemini’s hard-coded endpoint requires careful current-service validation.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Conversation management

- Test: Create, select, scroll, copy, and delete AI conversations.
- Why it matters: AI work persists as a usable workspace rather than isolated prompts.
- Current caution: Deletion has no confirmation or undo.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### AI Context Engine Inspector

- Test: Open the macOS context-engine sheet and inspect routed context activity.
- Why it matters: Excellent employer/collaborator slide showing explainability and implementation effort.
- Current caution: The menu says “Clear Context Engine Log,” but the action opens a read-only sheet and clears nothing.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### AI proposal replay behavior

- Test: Approve or discard a proposal, navigate away, and return.
- Why it matters: Validates whether proposal state is presentation-ready.
- Current caution: Discard is view-local, and approval can remain repeatable.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

## Apple ecosystem integrations

### Spotlight task discovery

- Test: Create a task through the Intent path, then search for it in Spotlight.
- Why it matters: Makes the workspace discoverable outside the app.
- Current caution: Indexing appears incremental; no full-vault reindex or explicit task-opening route was found.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Focus Filter by project

- Test: Configure a Focus mode to select a Next project and activate it.
- Why it matters: Strong vision for context-sensitive workspaces.
- Current caution: No receiver for the Focus-filter notification was found; expect this to be a roadmap slide unless runtime behavior proves otherwise.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Standard widget

- Test: Add and configure the standard widget.
- Why it matters: Shows extension-target infrastructure.
- Current caution: The visible widget still contains template time/favorite-emoji content and should not be presented as a finished product feature.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### App Group sharing

- Test: Link the vault, terminate the app, and run Intents/control widgets against the same vault.
- Why it matters: Proves real cross-process integration.
- Current caution: Entitlements use `group.com.yourdomain.Next` while product bundle IDs use `com.matta.Next`; verify signed provisioning before claiming this.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Local task notifications

- Test: Attempt to enable and schedule task notifications.
- Why it matters: Natural extension of scheduled work.
- Current caution: Authorization and scheduling services have no discovered production call sites.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Live Activity routing

- Test: Tap an active task Live Activity and inspect where the app opens.
- Why it matters: Could create a powerful current-task continuation story.
- Current caution: No task-specific URL/deep-link route was found, and the explicit support plist key was not found.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Precise task Handoff

- Test: Advertise a task on one device and continue it on the other.
- Why it matters: Cross-device continuity is central to the integrated-product pitch.
- Current caution: The receiving app switches to To-do but does not locate or scroll to the specific task.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Precise schedule Handoff

- Test: Hand off a non-today schedule date.
- Why it matters: Shows date-level continuity.
- Current caution: The receiving app switches tabs but discards the handed-off date.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

## Power-user and review features

### Multi-select and bulk actions

- Test: Select several macOS tasks and use Complete, Today, P1, and Clear Selection.
- Why it matters: Demonstrates scale and desktop productivity.
- Current caution: Static tracing found no reachable path that populates the selection set, making the bulk bar likely unreachable.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Past-due review and queued rescheduling

- Test: Open Review Mode, queue past-due work for today, and finish the review.
- Why it matters: Turns maintenance into a deliberate workflow.
- Current caution: Verify queued state and final feedback carefully.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Review-to-Auto-Plan transition

- Test: Launch Auto-Plan from Review Mode and return to the week proposal.
- Why it matters: Connects reflection directly to action.
- Current caution: Trace the visible transition and feedback before presenting.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Vault export

- Test: Export the task workspace and inspect the Markdown in Quick Look and another editor.
- Why it matters: Reinforces portability and user ownership.
- Current caution: The iOS Quick Look modifier appears orphaned; prefer macOS for the current deck.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Vault identity

- Test: Try to confirm which linked vault is active from each platform.
- Why it matters: Important trust and safety detail for shared-vault users.
- Current caution: The active vault path/name is not displayed; macOS Finder reveal is the only indirect confirmation.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

## Design and implementation-depth slides

### Accessibility adaptations

- Test: Compare Reduce Motion, Increase Contrast, Differentiate Without Color, and Reduce Transparency.
- Why it matters: Strong employer/collaborator evidence of thoughtful product engineering.
- Current caution: Treat this as a focused design-system slide, not four separate user features.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Custom timeline interaction engine

- Test: Demonstrate snapping, overlap layout, minimum durations, and day-boundary clamping.
- Why it matters: Shows substantial original engineering beyond stock SwiftUI lists.
- Current caution: Check late-day and reversed-time edge cases before recording.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Paper-native cross-platform design system

- Test: Compare tasks, schedule, AI, dock, sidebar, settings, and project palette on both platforms.
- Why it matters: Communicates a coherent product identity across a large surface area.
- Current caution: The branch named `feature/liquid-glass-migration` actually contains paper-native refinements and is 22 commits behind current `main`; do not call it an Apple Liquid Glass implementation.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

### Native and custom control coexistence

- Test: Inspect Forms, Lists, segmented pickers, toggles, and prominent buttons inside paper-styled surfaces.
- Why it matters: Useful collaborator discussion about future design-system consolidation.
- Current caution: Some screens visibly mix native and custom styling.
- Result: [ ] Showcase [ ] Preview [ ] Fix first [ ] Skip

## What not to spend time testing for this deck

- Every duplicate keyboard/menu/context-menu path.
- Every individual weekday or time-stepper control.
- Every conflict variation.
- Orphaned `PhysicsStagingCard`.
- Orphaned iOS Quick Look modifier.
- Passive banners and cosmetic labels as independent features.
- The stale feature branch as though it were a separate current product.
- Destructive edge cases against a non-disposable vault.

Use `TEST_CHECKLIST.md` only when a curated item behaves unexpectedly and you need the exact source-backed variants.
