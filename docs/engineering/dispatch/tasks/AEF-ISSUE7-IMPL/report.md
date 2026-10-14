# Subtask Report — GitHub issue #7: lane parking deadlock + cross-repo task contamination

## Mandatory header

```yaml
RESULT: IMPLEMENTED
TASK_ID: GH7-LANE-PARKING
TASK_TYPE: implement
FEATURE: Fix the task-state shell adapters so a lane parked on a human is a legal terminal state, and a lane is never told to resume or re-dispatch another lane's task
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: c784629
HEAD_SHA: bb8e766
COMMITTED: YES
```

Isolation pre-flight (`git branch --show-current` == `fix/lane-parking-deadlock`,
`git rev-parse HEAD` == `c7846290d9d3fb060a2e579ab721f9da577a6822`) passed before any write.
Two commits on top of the base:

- `9e466d7` — `fix(brick): stop lane parking deadlock and cross-repo task contamination`
- `bb8e766` — `chore(cli): register 9e466d7 brick hash and embedded revision` (matches the `b625ee7` precedent exactly: brick change first, hash registration second)

## Files touched

```text
framework/templates/__brick__/scripts/aef/save-task-state.sh
framework/templates/__brick__/scripts/aef/check-task-state.sh
framework/templates/__brick__/scripts/aef/load-task-state.sh
framework/templates/__brick__/scripts/aef/README.md
framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md
.agents/skills/aef-orchestrator/templates/subtask-prompt.md        # GENERATED mirror, written only by the generator
cli/test/task_state_adapter_test.dart                              # NEW
cli/lib/src/commands.dart                                          # knownHashes entry only
cli/lib/src/version.dart                                           # frameworkEmbeddedRevision only
```

`git diff c784629 HEAD --stat` → 9 files changed, 978 insertions(+), 26 deletions(-).
Nothing outside `OWNED_PATHS` was touched. `docs/engineering/dispatch/**` was not written.

## What changed and why

- **`save-task-state.sh` — gave "parked on a human" its own state.** `blocked`/`parked`/`waiting_for_human`/`blocked_on_human` now persist as `- [!] … **(blocked — awaiting human)**` under a new `# Parked Tasks` section; `cancelled`/`canceled`/`dropped` persist as `- [-] … **(cancelled)**` under `# Cancelled Tasks`. Previously both collapsed into the `else` branch, so a parked task became either `- [~] **(in progress)**` (guard fires, no legal lane remedy → the observed loop) or `- [ ]` (next session told to finish it). `cancelled` became `- [ ]`, inventing outstanding work no session can discharge. Legacy files with no parked section still parse.
- **`check-task-state.sh` — stopped the deadlock.** The guard still fires only on `- [~]`, and now offers a **third** legal remedy: write `report.md`, emit exactly one `RESULT:` line, stop — with an explicit "do NOT edit the task list", because task state is Manager-owned and only the Manager advances lifecycle state. Remedies 1 and 2 were both Manager-only actions, which is precisely why the loop was terminal.
- **`load-task-state.sh` — stopped cross-repo contamination.** `AEF_PROJECT_DIR`/`AEF_STATE_DIR` are inherited from the Manager and `active-worktrees.md` lists lanes across repositories, so injecting state verbatim told every lane "resume that task first" and "re-dispatch it". State is now re-bucketed against a determinable lane scope (this lane's worktree path, optionally `AEF_TASK_ID`) into *Scoped to THIS lane* / *OUT OF SCOPE — Manager-owned, do not act* / *Manager worktree map* / *Closed work*. Re-dispatching is stated as Manager-only. Absence of a scope signal degrades to "do not act", never to "assume it is yours".
- **`subtask-prompt.md` (brick) — scope + pre-authorized checkpoint-and-stop.** Added a **Scope** hard rule (the dispatch header is the whole work item; anything else is the Manager's — record under **Unresolved issues**, never act or re-dispatch) and a **Checkpoint and stop** hard rule, so lanes stop improvising this per dispatch. Extended **Terminal step** to say the "no further tool calls" clause includes read-only calls, and that a stop guard complaining about an open task does not license mutating the task list.
- **New state/ownership change:** `- [!]` and `- [-]` are new markers in `task-state.md`. Readers key on `^# ` headings, so a legacy file simply yields empty buckets. `AEF_LANE_WORKTREE` is a new optional override for the lane scope signal; the default is the cwd worktree, deliberately **not** `AEF_PROJECT_DIR` (that names the Manager project and cannot scope anything).
- **Regenerated adapters** with `dart run tool/generate_platform_adapters.dart` (138 files). The root `.agents/` mirror is byte-identical to the brick (`diff` → no output). No generated tree was hand-edited.
- **Re-registered brick hash:** `9e466d7d315b552aeb54e760d75f1bd36fe32fa6` → `9baa0ad8428bfc2e8ac5a1151c2ca633c6f7201af12676c7873dd3546c287e27`, computed with `cli/tool/compute_brick_hash.dart`. All four historical entries in `knownHashes` preserved; the new entry was appended before the `// Add future revision hashes here as they are released` comment, matching `b625ee7`.
- **Deviation from plan:** my first two test cases asserted two things that were false about my own implementation, and the runs caught them — (a) macOS `git rev-parse --show-toplevel` resolves `/var` → `/private/var`, so substring scope-matching failed; fixed with `realpath` + basename fallback in the adapter. (b) `active-worktrees.md` is appended with a `WT_MAP_START` marker but **no heading**, so the map leaked into the *Closed work* bucket; the adapter now treats `WT_MAP_START` as a block separator and drops pre-first-section preamble. Both were adapter bugs found by the tests, not test tuning.

## Validation results

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart analyze cli` | pass | `No issues found!` at `bb8e766` |
| `dart format --output=none --set-exit-if-changed bin/ lib/ test/task_state_adapter_test.dart` | pass | `Formatted 21 files (0 changed)` |
| `cd cli && dart test` | pass | `+190: All tests passed!` (base was `+172`) |
| `cd cli && dart run tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138` |
| Manual exercise of the three adapters (blocked / in_progress / pending / cancelled / legacy) | pass | verbatim output below |
| Real bootstrap with brick-integrity validation | pass | `BOOTSTRAP_COMPLETE`, `Revision: 9e466d7…`, 101 artifacts |
| Tests-actually-catch-the-defect check | pass | 12 of 18 new cases fail against the pre-fix scripts |
| `dart run tool/compute_brick_hash.dart` | pass | hash + revision consumed by the registration commit |
| Runtime / browser | n/a | shell adapters; exercised directly against temp state files |

All gates were re-run **after** the final commit `bb8e766`, so every `pass` above corresponds to the reported `HEAD_SHA`.

**Note on the analyzer baseline.** A pre-change run reported `1755 issues found` (all `inference_failure_on_untyped_parameter` / `unused_element` in `test/upgrade_merge_test.dart`, caused by local SDK 3.12.2 vs CI's 3.13.5). Every subsequent run reports `No issues found!`. `git diff c784629 HEAD -- cli/test/upgrade_merge_test.dart` is empty (byte-identical to base) and I never touched that file, so the 1755→0 delta is analyzer/package-config cache warm-up, not a change of mine. Flagging it so the reviewer is not surprised by the discrepancy.

### Manual exercise — observed output

**S1 — `save-task-state.sh`, statuses `in_progress`/`blocked`/`pending`/`cancelled`/`completed`/`parked`:**

```
# Task State

_Last updated: 2026-10-14 06:27:26_

# Pending Tasks

- [~] Rewrite lane-parking adapters **(in progress)**
- [~] PartnerHub CI lane **(in progress)**
- [ ] Write adoption guide

# Parked Tasks

- [!] Confirm deploy window with engineering **(blocked — awaiting human)**
- [!] Await Human Decision HD-42 **(blocked — awaiting human)**

# Cancelled Tasks

- [-] Prototype metrics dashboard **(cancelled)**
- [-] Old approach **(cancelled)**

# Completed Tasks

- [x] Add launch preflight script
```

**S2 — `check-task-state.sh` on a parked/cancelled-only state file (the deadlock case):**

```
--- check-task-state.sh output: ---
[exit=0] [end of output — empty means NO block]
```

Before the fix this is where a lane looped: the host's parked item sat in the task list, the guard fired, and neither remedy was a legal lane action.

**S3 — `check-task-state.sh` on a state file that still has `[~]` items:**

```json
{
    "decision": "block",
    "reason": "You have in-progress tasks that have not been completed:\nRewrite lane-parking adapters \nPartnerHub CI lane\n\nBefore stopping, either:\n1. Complete the task and update the task list, or\n2. Update the task list to reflect the current state so it can be resumed after a crash, or\n3. If you are a specialist lane that cannot finish these tasks (for example they are parked on a human decision, or they are not yours), do NOT edit the task list at all. Your terminal state is your report.md on disk plus exactly one RESULT: line. Write the report, name the unfinished items under Unresolved issues, emit the RESULT: line and stop - that fully satisfies this guard, and the task list stays Manager-owned.\n\nThis ensures no work is lost if the session crashes."
}
```

**S4 — `load-task-state.sh` run from `laneA` with the Manager's state inherited (`AEF_PROJECT_DIR`/`AEF_STATE_DIR` pointing at the Manager, worktree map spanning two repos):**

```
- This lane: worktree `…/laneA`
- State file read: `…/mgr/.devin/task-state.md` (project dir `…/mgr`)

#### Scoped to THIS lane

_No task in this file is scoped to your dispatch. Treat the whole file as Manager-owned context._

#### OUT OF SCOPE - Manager-owned, do not act

- [~] Rewrite lane-parking adapters **(in progress)**
- [~] PartnerHub CI lane **(in progress)**
- [ ] Write adoption guide
- [!] Confirm deploy window with engineering **(blocked — awaiting human)**
- [!] Await Human Decision HD-42 **(blocked — awaiting human)**
- [-] Prototype metrics dashboard **(cancelled)**
- [-] Old approach **(cancelled)**

#### Manager worktree map - reference only, do not modify

laneA -> …/laneA
laneB -> …/laneB

#### Closed work (history, do not redo)

- [x] Add launch preflight script

### Recovery rules

1. Your work item is exactly the mandatory header (TASK_ID, OWNED_PATHS, ACCEPTANCE_CRITERIA) of your own dispatch prompt. Every task above that is not scoped to your lane belongs to the Manager: ignore it, and if it blocks you record it under **Unresolved issues** in your report rather than acting on it.
2. Never re-dispatch, re-queue, revive, or re-order a task - not your own, and not anyone elses. Creating and revoking a dispatch is a Manager-only action. A lane that finds work unfinished has evidence to report, not a dispatch to create.
3. A task marked **blocked - awaiting human** is parked on a Human Decision. That is a legal terminal state, not your unfinished work: leave it untouched and do not try to unblock it.
4. A task marked **cancelled** will never be resumed. Do not pick it up.
5. Do not re-do work in a worktree that already has commits. You may READ a listed worktree (`git -C <path> status --short`, `git -C <path> log --oneline <base>..<branch>`) to describe it in your report, but do not modify it.
6. Do not modify this state file. It is Manager-owned; only the Manager writes it.
7. Manager-only reference: before launching ANY new lane the Manager runs scripts/aef/launch-preflight-check.sh to verify worktree isolation and required tooling.
```

Note the "Scoped to THIS lane" bucket is empty here **by design**: these task lines carry no worktree path, so nothing is determinably scoped and the adapter degrades to "everything is Manager-owned". A lane with an annotated worktree path gets its own task bucketed in scope (covered by the test suite).

**S5 — legacy `task-state.md` with no parked/cancelled sections:**

```
#### Scoped to THIS lane

_No task in this file is scoped to your dispatch. …_

#### OUT OF SCOPE - Manager-owned, do not act

- [~] Legacy lane still running **(in progress)**
- [ ] Legacy not started

#### Manager worktree map - reference only, do not modify

_None._

#### Closed work (history, do not redo)

- [x] Legacy done
```

`check-task-state.sh` on the same legacy file still blocks, as it must:

```
You have in-progress tasks that have not been completed:
Legacy lane still running
```

### Tests

`cli/test/task_state_adapter_test.dart` — 18 cases, all four required behaviors plus the regression guards:

- human-parked/blocked todo does **not** trigger a stop-guard block (and `cancelled` does not either)
- `in_progress` **does** still trigger it, and the reason now carries remedy `3.` naming `report.md` + `RESULT:` + "do NOT edit the task list"
- `load-task-state.sh` output contains neither `resume that task first` nor `re-dispatch it`, states `Manager-only action`, buckets by lane scope, and scopes everything to the Manager when nothing names a lane
- legacy `task-state.md` with no parked section parses in both `load` and `check`

**Evidence the tests are real:** I extracted the pre-fix scripts from `c784629` into a scratch tree and ran the new file against them via `FRAMEWORK_REPO_PATH`. Result: `+6 -12: Some tests failed` — **12 of 18 fail against the unfixed code**. The 6 that pass are the preservation guards (in-progress still blocks, worktree map preserved, silence when nothing is in flight, cancelled does not block, legacy in-progress still blocks). The defect-catching cases are the third-remedy test and all the save/load mapping tests.

**No existing test was weakened, skipped, or deleted.** `bootstrap_integration_test.dart` was checked as instructed: its `expectedPaths` (with `hasLength(101)`) enumerates artifacts installed *into a product repo by bootstrap*, not this repo's own `cli/test/` files, so a new test file needs no registration there — confirmed by the full suite passing with that assertion intact.

## Evidence (revision-pinned)

```yaml
EVIDENCE_REVISION: bb8e766d2e9a17f907f37fd94dfc5dfa00975d15
BUILD_COMMAND: n/a — Dart package, no compile step in this lane
SERVE_OR_RUN_COMMAND: sh framework/templates/__brick__/scripts/aef/<adapter>.sh  (exercised against temp state dirs)
ENVIRONMENT / BASE_URL: darwin arm64, Dart SDK 3.12.2, python3 present
ARTIFACTS:
  - this report (untracked, at the worktree root; NOT committed — see Cleanup)
  - commit 9e466d7 (fix) and bb8e766 (hash registration) on fix/lane-parking-deadlock
```

## Documentation updated

```text
framework/templates/__brick__/scripts/aef/README.md
framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md
```

`README.md` gained a **Task-state markers** section: the status→marker table and the two consequences the markers exist to prevent, plus the note that `load-task-state.sh` re-buckets by lane scope and that legacy files still parse.

## Model and reasoning effort

```yaml
ROUTING_CLASS_REQUESTED: not_specified   # the dispatch prompt did not carry ROUTING_CLASS
MODEL_USED: opencode/space-bunny-free
REASONING_EFFORT: n/a                     # not exposed by this harness
ESCALATED_INSIDE_TASK: NO
ESCALATION_REASON: n/a
```

## Task metrics (optional observability)

```yaml
METRICS_RUN_ID: unknown
METRICS_TASK_ID: GH7-LANE-PARKING
METRICS_EVENTS_REF: unknown
OBSERVED_STARTED_AT: 2026-10-14T06:11Z (approx; not instrumented)
OBSERVED_ENDED_AT: 2026-10-14T06:35Z (approx; not instrumented)
HARNESS_USED: opencode
FRAMEWORK_REVISION: 9e466d7d315b552aeb54e760d75f1bd36fe32fa6
```

Not instrumented with `scripts/aef/task-metrics.py` — timestamps above are approximations, deliberately labelled as such rather than back-derived from commit times.

## Learning (per `docs/engineering/LEARNING_POLICY.md`)

| Category | Finding | Disposition |
|---|---|---|
| `WORKFLOW_IMPROVEMENT` | The three task-state adapters shipped in the brick with **zero** test coverage despite being instantiated into every product repo and asserted in `bootstrap_integration_test.dart`. Asserting a file *exists* is not asserting a file is *correct*. | Persisted as executable knowledge (`cli/test/task_state_adapter_test.dart`, 18 cases). Independently reviewable; needs a Manager to wire into CI — see below. |
| `WORKFLOW_IMPROVEMENT` | A lifecycle Stop hook that can only be satisfied by a Manager-owned action is a deadlock generator for a lane. Framework prose should state that any hook remedy which mutates Manager-owned state is unavailable to a lane. | Partially landed: the brick's `subtask-prompt.md` now says it. **Not** landed in `.agents/skills/aef-orchestrator/SKILL.md` — READ_ONLY for this lane. Manager decision. |
| `PROJECT_FACT` (framework repo) | `.github/workflows/ci.yml` runs an **explicit allow-list** of test files, so a newly added test file never runs in CI unless registered in two places. | Reported, not changed (out of `OWNED_PATHS`). See Unresolved issues. |
| `PROJECT_FACT` (framework repo) | `active-worktrees.md` is appended to `task-state.md` with a `WT_MAP_START` marker but **no `#` heading**, so any heading-based parser silently attributes the worktree map to the preceding section. | Fixed inside the parser. Worth noting for any future writer of that format. |
| `RUNTIME_DISCOVERY` | On macOS `git rev-parse --show-toplevel` returns the `/private/var` realpath while a path recorded elsewhere may be `/var`; naive substring lane-scope matching fails. | Fixed via `realpath` normalization; pinned by `AEF_LANE_WORKTREE overrides the cwd worktree as the scope signal`. |
| `CONTRADICTION` | `save-task-state.sh` lets every host status that is neither `completed` nor `in_progress` become `- [ ]`. `blocked`/`cancelled` are now handled explicitly, but an unknown status still silently becomes actionable pending work. | Deliberately left as-is (minimal change, same code path). Flagged below as a candidate follow-up. |

No Human Decision is required by this lane; `HUMAN_DECISION_REQUIRED: NO`.

## Unresolved issues and blockers

1. **The new test file is not in CI.** `.github/workflows/ci.yml` hard-codes its format-check and unit-test file lists, and `cli/test/task_state_adapter_test.dart` is in neither. `.github/workflows/` is **not** in this lane's `OWNED_PATHS`, so I did not edit it rather than overreach. This is a one-line-per-list change the Manager owns; the precedent is `test/task_metrics_test.dart`, which *is* registered. Without it, the coverage added here exists locally (`dart test` runs it, `+190`) but would not guard CI. Exact change needed: add `test/task_state_adapter_test.dart` to both the `dart format` line and the `dart test --timeout=120s` line.
2. **Unknown host statuses still become actionable `- [ ]`.** `blocked`, `parked`, `cancelled`, `canceled` and `dropped` are now explicit, but the fallback for a status this adapter does not recognize is unchanged. An unknown-but-meaningful status will still be re-injected as work. Worth a follow-up that decides whether unknown statuses should default to parked rather than pending.
3. **Framework-level prose still does not mention task lists.** Grep over `.agents/` and `docs/` still returns zero hits for task-list ownership. The brick adapter and `subtask-prompt.md` now carry it, but `aef-orchestrator/SKILL.md` and `aef-human-decision/SKILL.md` are READ_ONLY for this lane, so the ownership rule is stated in the child-facing template rather than in the Manager-facing skill. Whether the Manager skill should also state it is a routing decision.
4. **Injected state remains prompt-injection surface.** `task-state.md` content is still placed into the agent's context verbatim (now bucketed and labelled, which narrows but does not remove the surface). Pre-existing behavior, unchanged in kind.
5. **Adapters resolve state through `AEF_PROJECT_DIR`/`DEVIN_PROJECT_DIR`, which a host may set**, so a lane can still *read* the Manager's file. The fix is that reading it no longer implies acting on it — the scope rules are the control, not the path. Changing the precedence would break the Manager's legitimate use of the same variable, so I did not change it. Flagging so the reviewer knows the control is behavioural, not path-based.

No blockers. No Human Decision ids.

## Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - any lane touching product repositories or docs — this change is confined to the brick adapters, its generated mirrors, and two CLI registration lines
  - integration (merge) — gates are green at bb8e766 and the tree is clean
PROHIBITED_PARALLEL_WORK:
  - a lane editing framework/templates/__brick__/.agents/ or the generated mirrors — would race the generator and trip the drift test
  - a lane editing cli/lib/src/commands.dart or cli/lib/src/version.dart — same registration region
```

## Cleanup confirmation

- [x] All processes started by this lane are stopped. None were left running (only `dart analyze` / `dart test` / short-lived `sh` invocations and `git init` inside temp dirs).
- [x] Temporary artifacts removed: the scratch temp tree used for the manual exercise, the e2e product bootstrap, and the extracted pre-fix scripts were all deleted.
- [x] `git status --short` clean for tracked files in the worktree (`bb8e766`, nothing modified, nothing staged).
- [x] No files modified outside `OWNED_PATHS`. The generated mirrors were written **only** by `dart run tool/generate_platform_adapters.dart`.
- [x] **This `report.md` is intentionally left untracked** at the worktree root. `docs/engineering/dispatch/**` is PROHIBITED (Manager-owned) for this lane, and the Manager specified this path, so the report is the lane's evidence artifact rather than a framework source change. Nothing was pushed.

## Recommended next action

`INDEPENDENT_ENGINEERING_REVIEW`