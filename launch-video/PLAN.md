# Next Launch Video: Complete Plan ($0, AI-automated)

Save this file as `launch-video/PLAN.md` in your repo. Everything you need is here: goal, model choices, storyboard, data contracts, every prompt, gates, troubleshooting.

---

## 1. Goal and constraints

- **Output:** 40s master at 1920×1080, 60fps. Then 9:16 and 1:1 cuts. Optional 15s iOS cut (Phase 10).
- **Approach:** record clean footage from the real app, driven by script, plus a log of every event. Generate all polish (cursor, zoom, blur, text, sound) in code from that log.
- **Budget:** $0. Free tools only. Remotion is free for individuals and companies of up to 3 people (verify at remotion.dev/docs/license if your situation changes).
- **Style:** plain, stripped-down copy. No voiceover. Music, sound effects, and on-screen text.
- **Toolchain:** Xcode + command line tools, Swift, Node 20+, ffmpeg (`brew install ffmpeg`), Python 3 with numpy and scipy, Remotion, VS Code (free, for the raw Markdown reveal), Codex.

---

## 2. Which model, and when to swap

Check `/model` in Codex to see what your plan offers. If Astra isn't available, use Sol High instead.

| Use | For |
|---|---|
| **Sol Medium** (default) | Most implementation: bug fixes, Remotion work, scene scripts |
| **Astra Light** (Medium if it struggles) | Work spanning app code + clock + calendar + mock AI (Phase 2), the driver design (Phase 3), final frame review (Phase 8) |
| **Luna High** | Templated or fully specified work: environment checks, audio scripts, variants, ffmpeg tasks |

**Swap rules**
- Sol fails the same problem twice, or the bug crosses 3+ files → escalate to Astra for that problem only, then go back to Sol.
- Extending a pattern that already works (new scene, new variant) → Luna High.
- Higher efforts burn allowance faster. Stay on the lowest effort that works.

**Session rules**
1. One phase per Codex session. First message: `Read launch-video/AGENTS.md and PLAN.md, then do Phase N only.`
2. For app-code changes, make the agent report findings before editing. Read the diff yourself. Don't trust the summary.
3. Commit at each gate, then tick the checkbox in Section 5.
4. Astra may pause to ask questions. AGENTS.md (below) tells it to state assumptions and keep going on minor points.

---

## 3. Storyboard (40s) and demo data

| Time | Scene file | Shot | Overlay |
|---|---|---|---|
| 0:00–0:04 | `01_quick_capture` | Type `Launch storyboard @today 2pm` into Quick Add, press Return, row drops into Launch Planning | **Capture it.** |
| 0:04–0:14 | `02_drag_to_schedule` | Open Schedule, open staging pool, drag "Design Review" to the 2:00 PM slot (spring landing), drag bottom handle to 3:30 PM (badge reads 1 hr 30 min) | **Schedule it.** |
| 0:14–0:28 | `03_ai_plan` | Open AI inspector, type prompt (speed-ramped), proposal card appears with 3 tasks, toggle one off, click Apply Placements, blocks cascade into the grid (60ms stagger) | **AI proposes. You approve.** Sub: *Nothing touches your files until you say so.* |
| 0:28–0:36 | `04_markdown_reveal` | Next window on the right, VS Code on the left showing `Launch Planning.tasks.md`. Complete a task in Next; `- [ ]` flips to `- [x]` in the file | **Plain Markdown. Yours.** |
| 0:36–0:40 | end card | App icon, title, tagline, badges | see `copy.json` |

Optional 2s B-roll if you have room: span toggle 1-Day → 3-Day → 7-Day. Cut it first if the video runs long.

### Demo data (used by demo mode and by every prompt)

- **Vault:** `dev-vault-fixtures/app-store-demo` (projects: Launch Planning, Growth Studio, Client Experience). Never edit the fixture. Each scene runs on a fresh copy.
- **Fixed "now":** Tuesday 9:00 AM local, frozen (pick any real Tuesday date and keep it fixed).
- **Calendar meetings (fake provider):** Standup 9:30–10:00, Client sync 12:00–1:00 PM, Team retro 4:30–5:00 PM.
- **Unscheduled Launch Planning tasks:** "Draft launch post", "Prep demo assets", "Reply to beta feedback". "Design Review" sits in the staging pool.
- **Scene 3 starting state:** "Design Review" already scheduled 2:00–3:30 PM.
- **AI prompt typed in Scene 3:** `Schedule my unscheduled launch tasks around my meetings.`
- **Mock AI proposal (after a fixed 1.2s delay):** Draft launch post 10:30–11:30 AM · Prep demo assets 1:00–1:45 PM · Reply to beta feedback 3:45–4:15 PM.
- **Scene 3 action:** toggle "Reply to beta feedback" off, then Apply. Two blocks land.

### Accessibility identifiers the driver needs

`quick_add_field`, `task_row_<slug>`, `project_swatch_launch_planning`, `tab_schedule`, `staging_pool_toggle`, `staging_task_design_review`, `schedule_slot_<HHmm>` (e.g. `schedule_slot_1400`), `event_block_<slug>`, `event_resize_handle_<slug>`, `span_1d`, `span_3d`, `span_7d`, `ai_inspector_button`, `ai_prompt_field`, `ai_proposal_card`, `ai_proposal_toggle_<n>`, `apply_placements_button`, `task_checkbox_<slug>`.

### Confirm before you build (your call, not the AI's)

- [ ] Every feature in the storyboard ships in the current build. Menu bar extra, Live Activity, and iPad are intentionally **not** in the core cut. Add them only if real.
- [ ] Every claim on screen is true: "Nothing touches your files until you say so", "No account required", "Local Markdown vault".
- [ ] The three known UI bugs are fixed (Phase 1). They appear in Scenes 2 and 3.
- [ ] The raw `.tasks.md` file shows trailing HTML-comment task IDs. Check how it looks in VS Code. Use a theme where comments render faint, at 18–20pt font. If it's still distracting, decide whether to keep it (it does show "plain text") or tidy the demo file.

---

## 4. Contracts (every phase follows these)

### Repo layout

```
launch-video/
  AGENTS.md
  PLAN.md
  driver/            # Swift package: drives app + records
  scenes/            # 01_quick_capture.json ... driver scripts
  capture/           # scene_NN.mov + scene_NN.events.json (gitignored if large)
  remotion/          # video project
  sfx/               # synthesized WAVs
  music/             # chosen track + LICENSE.txt (screenshot of license)
  copy.json
  out/               # renders
  notes/
```

### `capture/scene_NN.events.json`

```json
{
  "scene": "03_ai_plan",
  "platform": "macos",
  "video": { "file": "scene_03.mov", "width": 2800, "height": 1800, "fps": 60, "scale": 2 },
  "window": { "x": 0, "y": 0, "w": 1400, "h": 900 },
  "recorder": "screencapturekit",
  "events": [
    { "t": 1.234, "type": "move", "x": 640, "y": 88 },
    { "t": 1.900, "type": "click", "x": 640, "y": 88, "target": "quick_add_field", "rect": { "x": 300, "y": 70, "w": 800, "h": 40 } },
    { "t": 2.100, "type": "type_start", "text": "Launch storyboard @today 2pm", "target": "quick_add_field" },
    { "t": 4.000, "type": "type_end" },
    { "t": 4.200, "type": "key", "key": "return" },
    { "t": 6.000, "type": "drag_start", "x": 900, "y": 300, "target": "staging_task_design_review" },
    { "t": 6.900, "type": "drop", "x": 500, "y": 620, "target": "schedule_slot_1400" }
  ]
}
```

Rules:
- `t` is seconds from the first captured video frame (video t=0).
- Coordinates are points, relative to the window's top-left. Moves are logged at 60Hz or faster while the cursor is moving.
- Types: `move, click, drag_start, drag_move, drop, type_start, type_end, key, scroll, marker`.

### `copy.json`

```json
{
  "overlays": [
    { "id": "o1", "scene": "01_quick_capture", "text": "Capture it.", "sub": null, "start": 0.4, "duration": 2.4 },
    { "id": "o2", "scene": "02_drag_to_schedule", "text": "Schedule it.", "sub": null, "start": 0.6, "duration": 2.4 },
    { "id": "o3", "scene": "03_ai_plan", "text": "AI proposes. You approve.", "sub": "Nothing touches your files until you say so.", "start": 8.0, "duration": 4.0 },
    { "id": "o4", "scene": "04_markdown_reveal", "text": "Plain Markdown. Yours.", "sub": null, "start": 3.0, "duration": 3.0 }
  ],
  "endcard": {
    "title": "Next",
    "tagline": "Your tasks, scheduled.",
    "line": "Local Markdown vault · No account required",
    "cta": "Now on the App Store",
    "duration": 4.0
  }
}
```

`start` is seconds within the scene, after speed ramps. Every overlay holds at least 1.5s.

### `timeMap`

One function `timeMap(t_source) → t_output` per scene (built from speed-ramp segments). Video, cursor, camera, click ripples, overlays, and sound effects all go through it so nothing drifts out of sync.

### AGENTS.md (copy into `launch-video/AGENTS.md`)

```
# Rules for all sessions
- Read PLAN.md before starting. Do only the phase I name.
- Investigate before editing. For app code, state your findings and a short plan first, then implement.
- Show diffs. Do not rely on your own summary; I will read the changes.
- State assumptions instead of stalling on minor questions. Ask only when a decision is consequential or irreversible.
- Free tools only. No paid services, APIs, or packages.
- Never change production app behavior outside --demo-mode.
- Keep state in the repo. When a phase is done, update the checkbox in PLAN.md Section 5 and write a short note in notes/.
- Follow the Contracts in PLAN.md Section 4 exactly (events.json, copy.json, timeMap, repo layout).
- Do not commit large videos; gitignore capture/ and out/.
```

---

## 5. The phases

Progress:

- [ ] Phase 0: Setup
- [ ] Phase 1: Fix on-camera bugs
- [ ] Phase 2: Deterministic demo mode
- [ ] Phase 3: Driver + recorder, Scene 1 capture
- [ ] Phase 4: Remotion pipeline on Scene 1
- [ ] Phase 5: Scenes 2–4
- [ ] Phase 6: Master assembly and copy
- [ ] Phase 7: Audio
- [ ] Phase 8: QA and variants
- [ ] Phase 9: Ship
- [ ] Phase 10 (optional): iOS cut

---

### Phase 0: Setup (Luna High)

**Manual:** create `launch-video/`, save this file as `PLAN.md`, save the AGENTS.md block above as `AGENTS.md`, `git init`, commit.

**Prompt:**
```
Read launch-video/AGENTS.md and PLAN.md. Do Phase 0 only.
Verify and report (do not install anything without listing it first): Xcode and command line tools version, Swift version, Node version (need 20+), ffmpeg and ffprobe, Python 3 with numpy and scipy, and whether Remotion can be scaffolded with no paid options (npx create-video).
Create the folder layout from PLAN.md Section 4 with placeholder READMEs and a .gitignore for capture/ and out/.
Tell me which macOS permissions (Accessibility, Screen Recording) will be needed, for which app (the terminal or Codex app that will run the driver), and exactly how to grant them.
Do not write any app or driver code yet.
```
**Gate:** report is clean, permissions granted (System Settings → Privacy & Security).

---

### Phase 1: Fix on-camera bugs (Sol Medium)

**Prompt:**
```
Read AGENTS.md and PLAN.md. Do Phase 1 only.
Investigate first: reproduce each of these three bugs in the app, find the root cause in the code, and report findings before changing anything:
1. iOS schedule event cards drop their time labels when events overlap.
2. macOS shows duplicate Approve controls.
3. Raw AI prompt text is saved verbatim as a task title.
Then fix each bug in its own commit, with a before/after screenshot. Do not refactor beyond the fix. Do not change behavior for anything else.
```
**Gate:** you read all three diffs and see the screenshots.

---

### Phase 2: Deterministic demo mode (Astra Light)

**Prompt:**
```
Read AGENTS.md and PLAN.md (Sections 3 and 4). Do Phase 2 only.
Investigate first and report briefly: how the app (a) loads vaults, (b) gets the current date and time, (c) reads calendar events, (d) calls the AI provider, (e) shows onboarding, permission prompts, and debug UI. State a plan in about 10 lines, then implement:
1. Launch flag --demo-mode (also honor env LAUNCH_DEMO=1 for the simulator). Production behavior must be unchanged when the flag is absent.
2. Vault: with --demo-vault <path>, load a fresh copy of dev-vault-fixtures/app-store-demo into that path on each launch. Never modify the fixture.
3. Clock: inject a date provider. In demo mode "now" is fixed to the Tuesday 9:00 AM local time in PLAN.md Section 3 and never advances.
4. Calendar: inject a fake calendar provider returning the three meetings in Section 3, with no calendar permission prompt. Only if the architecture forces real EventKit, seed a dedicated "Demo" calendar instead and tell me.
5. AI: inject a mock provider that returns the fixed proposal in Section 3 after a fixed 1.2s delay. The typed prompt still displays as typed. Make no network calls.
6. UI: skip onboarding and permission dialogs, hide debug UI, default to light appearance with --demo-appearance dark available, and set the macOS window to 1400x900 (via --demo-window 1400x900 or, if more reliable, leave it to the driver and tell me).
7. Add the accessibility identifiers listed in Section 3 to every element the driver must target. They may stay in production builds.
8. Add --demo-scene N to set initial state per Section 3 (scene 3: "Design Review" pre-scheduled 2:00-3:30 PM; scene 4: Launch Planning visible and the on-disk path of Launch Planning.tasks.md printed to stdout).
9. Add scripts/verify-demo.sh: launch the app 3 times per scene, screenshot the main window each time, and compare pixel diffs. It must report zero differences.
Deliver: a diff summary, the list of identifiers, and how to run everything.
```
**Gate:** `verify-demo.sh` passes with zero diffs, and you've read the diff.

---

### Phase 3: Driver, recorder, Scene 1 capture (Astra Light for design, Sol Medium to iterate)

**Prompt:**
```
Read AGENTS.md and PLAN.md (Sections 3 and 4). Do Phase 3 only.
Build launch-video/driver as a Swift package with no third-party dependencies.
- CLI: `driver run scenes/01_quick_capture.json --out capture/`
- Scene JSON is a list of actions: launch(app, args), wait, wait_for(target, timeout), move_to(target or x,y, duration, ease), click, drag(from, to, duration, ease, hold_before, hold_after), type(text, chars_per_sec, jitter), key(name), marker(name).
- Resolve targets by accessibilityIdentifier via AXUIElement; log the resolved rect.
- Send real input with CGEvent, interpolated at 120Hz with easing (ease_in_out_cubic by default, plus the curve cubic-bezier(0.16,1,0.3,1)) and a very slight curved path on long moves.
- Fix the app window position and size (1400x900 at a fixed origin) via AX before recording. Raise the app.
- Record with ScreenCaptureKit (SCStream + AVAssetWriter) capturing only the app window, cursor hidden, 60fps, H.264 at high bitrate, .mov. Timestamp every event using the same host clock as the sample-buffer timestamps so t=0 is the first captured frame. If ScreenCaptureKit is impractical, fall back to `screencapture -v` without -C plus a demo-mode sync flash and ffmpeg offset detection, and tell me which you used.
- If the window's rounded corners come out black, note it (Remotion will mask them).
- Reset the vault and relaunch the app before every scene.
- Fail with a clear message when Accessibility or Screen Recording permission is missing.
- Write scene_NN.mov and scene_NN.events.json per the Contract.
Implement Scene 01 per the storyboard (click Quick Add, type the task at ~14 chars/sec, Return, wait 1.5s for the row insertion, then click the project swatch and wait 1s). Run it twice and show me the timing difference between the two events.json files (should be within one frame).
Deliver: how to run it, and the permission steps.
```
**Gate:** two captures of Scene 1 look identical and match in timing.

---

### Phase 4: Remotion pipeline on Scene 1 (Sol Medium)

**Prompt:**
```
Read AGENTS.md and PLAN.md (Sections 3 and 4). Do Phase 4 only: a Remotion project in launch-video/remotion that renders Scene 01 only.
1. Inputs: scene video, events.json, copy.json, and an optional per-scene camera.json ({ ramps: [{from, to, rate}], focus_overrides: [...] }). Composition 1920x1080 at 60fps; use calculateMetadata for duration.
2. Stage: gradient background #F4EFEA to #E9E2D8. The window is cropped to the captured window, rounded (measure the corner radius from a real frame and mask if corners are black), shadow blur 40 at 15% opacity, sized at about 72-78% of frame width by default.
3. Camera: a virtual camera (scale and translate on the whole stage) driven by events. Zoom to the target rect on click, drop, and type_start, choosing a scale of 1.6-2.2 so the target is about 45-60% of frame width. Use a spring ease equivalent to cubic-bezier(0.16,1,0.3,1). Hold until the event ends plus 0.4s, then ease back to wide. Add an always-on 1.5% push-in across the scene. Clamp so the camera never shows outside the stage. Smooth the path (critically damped) so it doesn't jitter.
4. Cursor: draw a synthetic arrow that follows the logged move path, smoothed (Catmull-Rom or one-euro filter). Scale down slightly on click, add a click ripple (expanding ring, 400ms), and show a grabbing state while dragging.
5. Blur: apply @remotion/motion-blur to camera moves only (low samples for preview, higher for final). Depth of field: while zoomed on a target, show a blurred duplicate of the window layer underneath and a sharp copy clipped to the target rect plus padding. Do not use backdrop-filter.
6. Speed ramps: typing segments play at 300% via a single timeMap(t_source -> t_output) used for video, cursor, camera, ripples, and overlays. Ease the ramp edges. Ramps come from camera.json.
7. Overlays from copy.json: text enters from below with a spring, holds at least 1.5s, then exits. Font Inter via @remotion/google-fonts. Headline at least 64px at 1080p.
8. Scripts: `npm run preview`, `npm run render -- --scene 01` (h264, crf 16, yuv420p, 60fps, to out/scene_01.mp4), and `npm run still -- --scene 01 --frame N`.
9. All tunable values (zoom scale, hold, push-in, ripple size, blur radius, shadow) in one config file.
No paid packages. Render Scene 01 and show me 5 stills.
```
**Gate (taste checkpoint):** the 4-second Scene 1 render is something you'd post. If cursor or zoom feels off, fix the math here. Every later scene inherits it.

---

### Phase 5: Scenes 2–4 (Luna High; escalate to Sol for the fiddly parts)

Work one scene at a time. Use Sol for the drag-and-stretch and the AI cascade.

**Prompt:**
```
Read AGENTS.md and PLAN.md. Do Phase 5 only. For each scene below, in order: write the driver script, capture it twice and confirm the timing matches within a frame, add its camera.json, render it with the Remotion project, then stop and show me 5 stills before starting the next scene. Follow the storyboard in Section 3 and use the accessibility identifiers.
Scene 02_drag_to_schedule: click tab_schedule, open the staging pool, drag staging_task_design_review to schedule_slot_1400 with a 0.9s eased drag and a 0.2s hold before drop (the spring landing is the app's own animation; do not fake it), wait 0.6s, then drag the event_resize_handle from 2:30 PM to 3:30 PM and wait for the "1 hr 30 min" badge. Optional B-roll clip: click span_1d, span_3d, span_7d with 0.7s between.
Scene 03_ai_plan (start state: --demo-scene 3): click ai_inspector_button, click ai_prompt_field, type the prompt at ~20 chars/sec (Remotion ramps it to 300%), wait for ai_proposal_card, hold 1.5s, click ai_proposal_toggle_3 (Reply to beta feedback) off, hold 1s, click apply_placements_button, wait 2.5s to capture the cascading drop. Camera: zoom hard on the proposal card with depth-of-field, then track back to the schedule grid for the cascade.
Scene 04_markdown_reveal (start state: --demo-scene 4): capture both windows. Position VS Code (file open, 18-20pt font, comments faint) on the left and Next on the right. Use a ScreenCaptureKit filter that includes both windows, or a display region, cursor hidden. Click task_checkbox for one Launch Planning task, then wait 2s while the raw file shows - [ ] flip to - [x]. Camera: zoom on the checkbox, then push to the flipped line in the editor. Adapt the Remotion stage to show both windows side by side.
```
**Gate:** each scene passes the same "would post it" test as Scene 1.

---

### Phase 6: Master assembly and copy (Luna High)

**Manual:** finalize `copy.json` (the block in Section 4 is ready to use). Check the wording still matches what's true in the shipped app.

**Prompt:**
```
Read AGENTS.md and PLAN.md. Do Phase 6 only.
Build a Master composition in Remotion: scenes 01, 02, 03, 04 then the end card, at 1920x1080, 60fps, about 40s total. Use 0.25s spring transitions between scenes (push and fade, not wipes). The end card comes from copy.json: title, tagline, line, and CTA on the same gradient stage with the app icon centered (use the app's real icon file; ask me for the path if you can't find it). Overlays come from copy.json and hold at least 1.5s.
Expose per-scene start frames in one exported timeline object so the audio phase can place sounds through each scene's timeMap.
Render out/master_silent.mp4. Print total duration and each scene's start/end time.
```
**Gate:** watch `master_silent.mp4` muted. Pacing feels right and nothing is cut off.

---

### Phase 7: Audio (Luna High)

**Manual:** pick one instrumental track, minimal, ~100–120 BPM, about 45 seconds or loopable. Free sources: Pixabay Music (filter for commercial use), YouTube Audio Library, Free Music Archive. **Check each track's license.** Avoid non-commercial or attribution-required tracks unless you'll credit them. Save the track to `music/` and a screenshot of its license page as `music/LICENSE.png`.

**Prompt:**
```
Read AGENTS.md and PLAN.md. Do Phase 7 only. No external audio samples other than the music track I put in music/.
1. Write sfx/synthesize.py (numpy + scipy) that generates WAVs into sfx/: soft_click, key_tick, paper_pickup, snap_drop (short noise burst + low thump), whoosh (filtered noise sweep), success_tick, ai_shimmer (soft high sine cluster with slow decay). Each 0.05-0.8s, normalized, fade in/out to avoid clicks.
2. In the Remotion Master, schedule SFX from each scene's events.json through that scene's timeMap and the timeline object: click -> soft_click, type_start..type_end -> key_tick every ~70ms with random +/-10% volume and pitch, drag_start -> paper_pickup, drop -> snap_drop, camera zoom-ins -> whoosh at low volume, AI proposal appearing -> ai_shimmer, task completion -> success_tick.
3. Music: fade in over 1s, fade out over 1.5s at the end, duck 6 dB under SFX bursts.
4. Render out/master_mixed.mp4, then normalize loudness with ffmpeg loudnorm to -14 LUFS integrated (true peak -1.5 dBTP) and mux. Show me the ffmpeg command and the measured loudness.
Show me the diff before running renders.
```
**Gate:** listen on laptop speakers and on your phone. Nothing is harsh, and the SFX feel tied to the actions.

---

### Phase 8: QA and variants (Astra Light)

**Prompt:**
```
Read AGENTS.md and PLAN.md. Do Phase 8 only.
1. Render the master. Extract a frame every 0.5s with ffmpeg and review every frame. Flag: cropped or unreadable text, any visible UI bug (including the three from Phase 1), cursor off-target on a click, inconsistent window position, dead air over 1s, overlays held under 1.5s, banding or compression artifacts, and any on-screen claim not supported by the storyboard. Output a numbered issue list with timestamps. Do not fix anything until I approve the list.
2. After I approve, fix the approved items, re-render, and re-run the same checks until the list is empty.
3. Then render 9:16 (1080x1920) and 1:1 (1080x1080) variants: re-layout the stage and camera for each aspect ratio (larger zoom, overlays reflowed), not just cropped. Re-run the same checks on each.
```
**Gate:** the issue list is empty for all three aspect ratios. Then watch the 16:9 master muted on your phone, then with sound.

---

### Phase 9: Ship (manual)

- [ ] Upload the master to YouTube as unlisted. Add a plain description and the App Store link.
- [ ] Embed it on the projNext page.
- [ ] Post the cuts where they fit: 16:9 for the site and Reddit, 9:16 for short-form, 1:1 for feeds.
- [ ] If you want an App Store preview, check Apple's current preview spec first. As far as I know previews have a short maximum length and rules about using real app footage rather than mockups.
- [ ] Keep `music/LICENSE.png` and the repo. Re-rendering after any UI change is one command.

---

### Phase 10 (optional): iOS cut, ~15s (Sol Medium)

`simctl` has no tap command, so drive iOS with XCUITest and record with `simctl`.

**Prompt:**
```
Read AGENTS.md and PLAN.md. Do Phase 10 only.
Add an iOS capture path: a UI test target that drives the app on the iPhone simulator in --demo-mode (quick add, drag to schedule, AI apply, mark a task done), logging every tap/drag with a timestamp and coordinates to events.json (platform "ios", same Contract). Record with `xcrun simctl io booted recordVideo --codec=h264`, after `xcrun simctl status_bar booted override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3`. Because simulator recordings show no touches, have Remotion draw touch dots from events.json. Handle sync by logging the wall-clock time the recording starts and adding a demo-mode sync flash for offset detection with ffmpeg. Build a 9:16 composition on the same stage style with a simple rounded phone frame drawn in code. Render out/ios_15s.mp4. Show me 5 stills first.
```

---

## 6. Troubleshooting

| Problem | Fix |
|---|---|
| Cursor doesn't move or clicks do nothing | Grant Accessibility to the app running the driver (terminal or Codex), then restart it |
| Recording is empty or fails | Grant Screen Recording to the same app, then restart it |
| Video and cursor drift apart | Confirm events use the host clock and t=0 is the first frame. On the fallback recorder, re-check sync-flash offset detection |
| Zoom jitters | Increase camera smoothing damping in the Remotion config; smooth the cursor path before deriving focus |
| Render is slow | Preview at lower resolution and fewer motion-blur samples; render the final at full quality once |
| Window corners are black | Mask with the measured corner radius in Remotion |
| Different result on each take | Something isn't deterministic: check clock, calendar, AI mock, and vault reset, then re-run `verify-demo.sh` |
| Text hard to read on a phone | Increase overlay type size; verify on your phone, muted, before shipping |

---

## 7. Definition of done

- [ ] `verify-demo.sh` passes with zero diffs.
- [ ] Every scene renders from a clean checkout with one command.
- [ ] 40s master, 9:16 cut, and 1:1 cut all pass Phase 8 with an empty issue list.
- [ ] Loudness measured at -14 LUFS, and music license saved.
- [ ] Every on-screen claim verified true in the shipped app.
- [ ] You watched it muted on your phone and with sound.