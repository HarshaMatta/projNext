> **V2 planning update (2026-11-03):** For the structured-storage and assistant-integration rebuild, start at [the Next V2 delivery hub](planning/next-v2/README.md). This document is retained as historical context; its checkboxes are not the live V2 progress tracker.

# Start Here: Next’s 2–3 Hour Test-and-Capture Session

This is the working document. Do not begin with `TEST_CHECKLIST.md`; that file is the exhaustive reference.

Your goal is to build a truthful feature deck while testing a realistic day in Next:

**Capture → organize → schedule → execute → review → continue across devices → accelerate with AI**

If a feature works, mark it `Showcase` and capture it. If it is promising but incomplete, mark it `Preview`. If it undermines the story, mark it `Fix first` and keep it out of the current deck.

## Result legend

Use one result per feature:

- `Showcase`: coherent enough to present as current functionality.
- `Preview`: valuable direction, but visibly label it “In progress” in the deck.
- `Fix first`: important, but the current behavior would weaken the pitch.
- `Skip`: not relevant to this deck.

The detailed feature and screenshot instructions are in `SHOWCASE_CHECKLIST.md`.

## Before the clock starts

### Devices

- iPhone or iOS simulator with Next installed.
- Mac build of Next.
- Both pointed at the same disposable demo vault when testing shared-vault behavior.
- Handoff enabled if both devices support it.
- Screen-recording and screenshot shortcuts ready on both platforms.

### Create a presentation-safe demo vault

Do not use private personal data. Create realistic content that makes the product immediately understandable.

Suggested projects:

- `Product Launch`
- `Investor Outreach`
- `Design System`
- `Personal`

Suggested unscheduled tasks:

- Finalize launch narrative
- Review onboarding feedback
- Prepare investor demo
- Refine calendar interactions
- Send collaborator update
- Plan tomorrow’s deep-work block

Suggested scheduled tasks:

- 9:00–9:30 — Daily planning
- 10:00–11:30 — Product launch work
- 13:00–13:30 — Investor follow-ups
- 15:00–16:00 — Design review

Also prepare:

- One completed task.
- One recurring task.
- Two overlapping scheduled blocks.
- At least one task in every project.
- At least three unscheduled tasks for Auto-Plan.

### Capture discipline

- Capture clean screens without debug windows or personal notifications.
- Prefer one clear feature per screenshot.
- Use the same demo data on iOS and macOS so the deck feels like one product.
- For gestures, capture a short screen recording or the clearest resulting state.
- Name captures with the showcase ID, such as `S03-ios-quick-add.png`.
- Do not spend more than three minutes troubleshooting one feature. Mark it and continue.

## Phase 1 — Prove the daily workflow

Time budget: 75–90 minutes.

Complete these in order. This is the minimum viable product story.

- [ ] `S01` Link the same disposable vault on iOS and macOS.
- [ ] `S02` Show the first-run experience or walkthrough.
- [ ] `S03` Create a task quickly on iOS.
- [ ] `S04` Create a task quickly on macOS.
- [ ] `S05` Organize tasks into projects.
- [ ] `S06` Edit a task inline.
- [ ] `S07` Open and use the full task editor.
- [ ] `S08` Complete and reopen a task.
- [ ] `S09` Complete a recurring task and inspect the next occurrence.
- [ ] `S10` Customize a project color.
- [ ] `S11` Use a macOS task context action.
- [ ] `S12` Reorder or move a task.
- [ ] `S13` Open the Schedule and show its timeline.
- [ ] `S14` Change the visible day span.
- [ ] `S15` Open the unscheduled staging area.
- [ ] `S16` Drag an unscheduled task onto the iOS calendar.
- [ ] `S17` Drag an unscheduled task onto the macOS calendar.
- [ ] `S18` Complete a task directly from the calendar.
- [ ] `S19` Move a scheduled block.
- [ ] `S20` Resize a scheduled block.
- [ ] `S21` Edit a scheduled item’s title, date, and time.
- [ ] `S22` Create a new calendar event on macOS.
- [ ] `S23` Show overlapping events, gridlines, and the current-time indicator.
- [ ] `S24` Quit and relaunch both apps; confirm the demo vault remains coherent.

Checkpoint: if most of `S01–S24` are `Showcase`, the app already has a credible daily-use story.

## Phase 2 — Prove the AI advantage

Time budget: 40–50 minutes.

AI is the differentiator, but present it as an accelerator built on top of the trustworthy task/calendar foundation.

- [ ] `S25` Configure or select an AI source.
- [ ] `S26` Start a new AI conversation.
- [ ] `S27` Ask AI about today’s tasks.
- [ ] `S28` Ask AI to create useful tasks.
- [ ] `S29` Select individual items in an AI proposal.
- [ ] `S30` Approve an AI task proposal and show the resulting tasks.
- [ ] `S31` Ask AI to schedule work.
- [ ] `S32` Review and edit the proposed schedule.
- [ ] `S33` Approve the schedule and show it on the calendar.
- [ ] `S34` Ask AI to complete an exact task.
- [ ] `S35` Ask AI to plan the backlog or week.
- [ ] `S36` Show the macOS AI Inspector alongside the current workspace.
- [ ] `S37` Ask AI about a specific task or project from its context menu.

Checkpoint: the ideal AI story is “proposes with context, lets me choose, then writes into the same task and calendar system.”

## Phase 3 — Prove ecosystem integration

Time budget: 30–40 minutes.

Prioritize integrations that reinforce daily usefulness. Do not let setup-heavy integrations consume the session.

- [ ] `S38` Show the same vault content on iOS and macOS.
- [ ] `S39` Edit the Markdown vault externally and observe the app update.
- [ ] `S40` Quick-add a task from the macOS menu-bar extra.
- [ ] `S41` Run Create Task from Shortcuts or Siri.
- [ ] `S42` Run Get Today’s Tasks from Shortcuts or Siri.
- [ ] `S43` Run Plan My Week from Shortcuts.
- [ ] `S44` Trigger the Quick Add control widget.
- [ ] `S45` Trigger the task-completion control widget.
- [ ] `S46` Observe the current-task Live Activity.
- [ ] `S47` Continue a task or schedule through Handoff.
- [ ] `S48` Use macOS Review Mode.
- [ ] `S49` Export and preview the task vault.
- [ ] `S50` Show keyboard-driven macOS navigation and commands.

## Phase 4 — Optional preview material

Time budget: whatever remains, maximum 30 minutes.

Open `ADVANCED_AND_PREVIEW.md`. Only attempt items that support the story you already captured. These are good “roadmap” or “engineering depth” slides even when the visible workflow is incomplete.

## End-of-session deck triage

Count the feature outcomes:

- Showcase: ___
- Preview: ___
- Fix first: ___
- Skip: ___
- Screenshots or recordings captured: ___

Then create the first deck draft in this order:

1. The problem: tasks, calendar, files, and AI are normally fragmented.
2. The promise: one markdown-backed daily workspace.
3. Capture and organize.
4. Schedule and execute.
5. AI understands and accelerates the workspace.
6. iOS and macOS work as one product.
7. Apple ecosystem integrations.
8. Technical depth and transparent preview roadmap.

Do not wait for every feature to work before drafting. Build the deck from `Showcase` items and use carefully labeled `Preview` items to communicate ambition.

