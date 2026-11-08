# NX-023 — PR2 runtime handoff, 2026-11-08

This note records direct observations before an unexpected loss of temporary artifacts. It is **not a replacement for the missing runner reports, raw xcresults, logs or screenshots**. PR60 remains draft; NX-023 remains unfinished and unaccepted.

- Task/owner: `NX-023`, `HarshaMatta:native-sol-nx023-ui`.
- Requested model: Sol/high. Actual runtime model: **unknown**.
- Worktree/branch: native worktree, `codex/next-v2-task-ui`.
- Final implemented/tested source: `e07468191eac600c69934e99bec93542f7f916fb`, pushed to [PR60](https://github.com/HarshaMatta/projNext/pull/60).
- Previous implementation: `9a7c8e97d688c43b4f22880a497b80ce7435aa15` adds real accessible Clear controls, preserving input IDs/title focus, busy/read-only guards and frozen null/empty semantics.
- Final delta: iOS-only persistent captions for filled fields; two targeted UI cases (independent completion/reopen and layout/pending state); the diagnosed lazy-Form Title reveal; a five-second observable initial-load predicate in one existing legacy interval test; focused Mac selection and official owned-simulator text-size set/query support. No model/storage/protocol change.
- PM relayed independent Sol code approval of exact9a and exacte074, with no new findings. Runtime/evidence approval is separate and remains open.

## Observed results before artifact loss

These counts and statuses were read directly from live runner output/reports before the paths disappeared. No canonical report JSON, screenshots or hashes have been reconstructed from this note.

| Exact source | Observed check | Observed result |
| --- | --- | --- |
| `9a7c8e97d688c43b4f22880a497b80ce7435aa15` | Focused actual Clear/capture case | 1 iOS pass; actual xcodebuild0 and runner0; verifies `estimateSeconds:null`, tags/links `[]` and unchanged sessions |
| `9a7c8e97d688c43b4f22880a497b80ce7435aa15` | Complete15 iOS cases | 14 pass/1 fail, real exit65; sole failure queried an offscreen Title after the failure/error assertion succeeded |
| `9a7c8e97d688c43b4f22880a497b80ce7435aa15` | Mac regression with explicit five foreground-case exclusions | 443 pass/1 initial-load setup fail/2 existing AI opt-in skips, real exit65; **not a complete Mac suite** |
| `9a7c8e97d688c43b4f22880a497b80ce7435aa15` | Generic iOS app/widget/test compilation | Pass; combined independent runner remained failing because of the recorded runtime failures |
| `e07468191eac600c69934e99bec93542f7f916fb` | Targeted capture/fault/completion-reopen iOS cases | 3 pass/0 fail; capture227.616s, completion/reopen116.136s, fault99.647s; actual xcodebuild0 |
| `e07468191eac600c69934e99bec93542f7f916fb` | Focused `MutationTests/testCompletionPreservesIntervalTokens` | 1 pass/0 fail, actual xcodebuild0; original completion/status/interval assertions unchanged |
| `e07468191eac600c69934e99bec93542f7f916fb` | Generic iOS app/widget/test compilation | Pass; targeted combined runner0, completed17:09:26Z; wall677.865s/monotonic677.864s |
| `e07468191eac600c69934e99bec93542f7f916fb` | Actual owned-simulator accessibility text-size layout case | Official `simctl ui <ownedUDID> content_size accessibility-extra-large` set/query both0 and actual category confirmed; case1 pass/0 fail113.197s, actual xcodebuild0/runner0, completed17:21:37Z; wall676.076s/monotonic676.071s; owned shutdown/delete both0 |
| `e07468191eac600c69934e99bec93542f7f916fb` | Native-check tooling unit tests | 2 pass/exit0 |

The targeted fault replacement revealed the actual Title back into the lazy Form before asserting its retained value; all error, untouched-outbox, fresh-unrelated-base and relaunch assertions stayed intact. The completion/reopen case used different already-confirmed records, verified pending guards across relaunch and verified recurring completion stayed disabled without an outbox mutation. No fake acknowledgement unlocked pending records.

The one failed Mac setup used only ten50ms initial-load polls. The approved targeted replacement observes the same loaded task with a bounded five-second XCTest predicate and preserves the original mutation assertions. Its observed pass supersedes only that failed case. The443 other passing cases were not repeated. The14 passing iOS cases were not repeated solely for the static caption delta; there is no claim that all17 current UI cases ran together on the final source.

Observed synthetic screenshots showed readable filled effort/tags/links captions, preserved failed-save draft and completed/pending state after relaunch. Actual accessibility-extra-large screenshots showed wrapping captions/values/session timing, usable Clear/Save/Cancel controls and pending Save disabled in a scrollable Form. The screenshot files are now unavailable; this description does not substitute for reviewable visual artifacts.

## Temporary artifact loss and available proof

At approximately17:22Z, packaging failed because all NX023 paths under `/private/tmp` were no longer visible, including `/private/tmp/next-nx023-pr2-targeted-final`, `/private/tmp/next-nx023-pr2-large-type-runtime` and `/private/tmp/nx023-pr2-final-evidence-staging`. Normal and escalated checks agreed. The cause is **unconfirmed**. PM reports issuing no temporary-directory removal. No artifact deletion was intentionally requested by this worker.

The runner's owned simulator shutdown/delete completed normally. Two post-test `simctl diagnose` children were SIGTERMed only after selected tests had finished, after checking exact parent xcodebuild, output path and owned UDID. Real eventual xcodebuild/runner0 statuses were then observed. These diagnostic truncation receipts, along with the new reports, manifests and screenshots, were also in `/private/tmp` and are now unavailable. No test/app/xcodebuild was terminated to manufacture a pass.

All new copies were solely in the temporary staging/original runner directories. They were not staged into git or copied elsewhere before disappearance. The source commits are safely pushed. The historical evidence committed at `1574b10721b6e753d29c71e0b4aecd955e6236d2` remains intact under [NX-023-PR2-artifacts](NX-023-PR2-artifacts); its compressed reports/logs survive. Its raw `/private/tmp` xcresult paths are also currently unavailable. Do not silently describe any missing bundle as retained/reviewable. Do not reconstruct runner JSON, screenshots or canonical hashes from summaries.

The earlier [partial PR2 evidence](NX-023-PR2.md) is historical and its pending-work language predates this note. This handoff supersedes that language; its authentic committed files are preserved unchanged. The unchanged model/storage package can still be compared directly in git with the accepted hosted39/storage45 source, but missing runtime artifacts remain a material proof limitation.

## Open gate and next action

Five foreground-dependent tests remain in the default Mac suite and were explicitly excluded only from the authorized independent regression run:

- `NextTests/RepositoryTaskWindowTests/testActualWindowArrowReturnEscapeCompletionAndFocus`
- `NextTests/RepositoryTaskWindowTests/testActualWindowQuickCaptureShortcutAndReturnSave`
- `NextTests/RepositoryTaskWindowTests/testActualWindowSiblingReorderConfirmsOnceAndReopensFromSQLite`
- `NextTests/RepositoryTaskWindowTests/testActualWindowDeleteEscapeAndReturnUseExplicitConfirmation`
- `NextTests/RepositoryTaskWindowTests/testLargeTypeLayoutKeepsNativeCaptureFocusAndControlsUsable`

The user is unavailable to provide genuine cooperative foreground focus. No further desktop binding, normal-app launch or unchanged focus retry is authorized. Earlier desktop binding outlived the testhost and reopened an owned temporary Debug app normally, showing a vault-restore authorization alert; no authorization/input was granted and PM terminated only that owned process. Its temporary cleanup receipt is unavailable after this loss. This is not evidence of a synthetic launch-route vault access.

VoiceOver screen-reader execution and actual OS Reduce Motion runtime verification were not performed. XCUI labels/actions were checked and source honors system Reduce Motion, but those facts do not claim screen-reader or OS-motion validation.

No native check remains active; serialized native slot returned. PM investigates authentic artifact recovery before deciding any bounded replacement validation. Preserve all source and existing evidence, keep PR60 draft and task unaccepted, then release the unfinished claim with a durable handoff. Final runtime/evidence/integration review and the five real Mac focus cases remain required. Do not merge or accept this work from this note.
