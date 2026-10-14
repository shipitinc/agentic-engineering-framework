# Subtask Report — Correction of the GitHub issue #7 lane-parking deadlock

## Mandatory header

```yaml
RESULT: CORRECTION_COMPLETE
TASK_ID: GH7-LANE-PARKING
TASK_TYPE: correct
FEATURE: Correct BLOCKER-1 (stop guard still deadlocks) and HIGH-1 (scope matching has no path boundary)
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: 6c002a3
HEAD_SHA: e375381
COMMITTED: YES            # authorized; NOT pushed
CORRECTED_FROM_HEAD: 6c002a37314da5431047ace9dd98e4d6957463cf
HUMAN_DECISION_REQUIRED: NO
```

## Provenance — verified before writing anything

```text
$ git -C /Users/alkebut/air-aef-wt/parking branch --show-current
fix/lane-parking-deadlock                       # == required branch  OK

$ git rev-parse HEAD          # at lane entry, before any edit
6c002a37314da5431047ace9dd98e4d6957463cf        # == reviewed HEAD 6c002a3  OK

$ git log --oneline -6        # at lane entry
6c002a3 ci(cli): register task_state_adapter_test.dart in format and test allow-lists
bb8e766 chore(cli): register 9e466d7 brick hash and embedded revision
9e466d7 fix(brick): stop lane parking deadlock and cross-repo task contamination
c784629 Merge pull request #6 from shipitinc/feat/aef-task-metrics-journey
```

Isolation pre-flight passed, so the lane proceeded. The reviewed revision was **not** rewritten,
amended or rebased; both new commits sit on top of `6c002a3`:

```text
$ git log --oneline -4        # at lane exit
e375381 chore(cli): register cc362d7 brick hash and embedded revision
cc362d7 fix(brick): make the stop guard lane-scoped and convergent; boundary-safe scope
6c002a3 ci(cli): register task_state_adapter_test.dart in format and test allow-lists
bb8e766 chore(cli): register 9e466d7 brick hash and embedded revision
```

`git diff --diff-filter=D --name-only 6c002a3..HEAD` → empty. No file deleted, no test skipped,
no test deleted, no check weakened.

## Files touched

```text
framework/templates/__brick__/scripts/aef/check-task-state.sh
framework/templates/__brick__/scripts/aef/load-task-state.sh
framework/templates/__brick__/scripts/aef/save-task-state.sh
framework/templates/__brick__/scripts/aef/README.md
cli/test/task_state_adapter_test.dart
cli/lib/src/commands.dart            # knownHashes entry only, appended
cli/lib/src/version.dart             # frameworkEmbeddedRevision only
```

All seven are inside the declared `OWNED_PATHS`. The two commits are the same two-commit shape the
precedent uses (`9e466d7` then `bb8e766`; `b625ee7`): brick + tests first, hash registration second,
keyed by the brick-changing revision `cc362d7`.

Nothing outside `OWNED_PATHS` was modified. `cli/tool/generate_platform_adapters.dart`,
`cli/tool/compute_brick_hash.dart`, `.github/workflows/ci.yml` and `docs/engineering/dispatch/**`
were read only. No generated tree (`.agents/`, `.claude/`, `.junie/`, `.opencode/`) was hand-edited;
`PLATFORM_ADAPTERS_IN_SYNC` is green.

## What changed and why

### BLOCKER-1 — the deadlock was not eliminated; the predicate was never changed

The reviewer was right: adding remedy text while leaving the predicate untouched cannot work, and I
confirmed that by reproducing it before touching anything. The reviewer also named the two defects
exactly right — the guard fires on state the lane may not mutate, and detection depended on a host
todo status (`blocked`) that the canonical `todo_write` vocabulary does not provide.

Rewording `reason` would have been the wrong fix. The predicate had to change, so I changed what the
guard is a predicate **over**. Three independent properties now make it non-toothless and terminal
together — no one of them is sufficient alone:

**1. Lane scoping on the stop path (fixes the reported loop directly).** `check-task-state.sh` now
evaluates only `- [~]` items that name *this* lane — its worktree path or its `AEF_TASK_ID` — using
the identical scope rule `load-task-state.sh` already used. Issue #7 is precisely "the guard fired on
the **orchestrator's** session-level todo list which subagents inherited"; scoping was added to session
start but never to stop, which is where the loop lived. An inherited Manager item is now not this
lane's to reconcile, so it cannot block this lane.

**2. "Parked" is representable without a host status that does not exist.** `save-task-state.sh` now
treats an `in_progress` item whose own **content** declares a human gate (`awaiting human`, `awaiting
human decision`, `blocked on human`, `needs a human`, `human-gated`, `[parked]`, …) as parked and
persists it as `- [!] … **(blocked — awaiting human)**`. Detection therefore no longer depends on a
host status vocabulary the framework does not control, detect, or require. The marker list is
deliberately narrow and is pinned by a negative test, because a false positive would silently hide
real work from the guard.

**3. A deterministic convergence property.** Convergence cannot be delegated to the lane, because the
lane has no legal state mutation available — that is the whole defect. So the guard converges itself:
a lane-scoped ledger (fingerprint of the in-progress set + repetition count) makes each repeat emit
materially different text, and after `AEF_GUARD_MAX_BLOCKS` (default 3) it emits a final **advisory**
with no `decision: block`, so the session can end. Any change to the in-progress set resets the
count, so genuine mid-flight work is always re-asserted at full strength. The ledger lives in
`${AEF_GUARD_STATE_DIR:-${TMPDIR:-/tmp}/aef-task-guard}` — deliberately **outside** the repository and
**outside** the Manager-owned state directory, because a guard must never mutate Manager state and an
untracked file in every product repo would be noise in `git status`.

The guard is **not** toothless: in-scope in-progress work still blocks, three times, with increasing
specificity, and only an unchanged set yields. A mutation that makes the guard silently pass is killed
by three tests (probe M8 below).

### HIGH-1 — scope matching had no path-component boundary

`in_scope()` matched raw substrings, so `…/wt/parking` matched `…/wt/parking-2`, `…/wt/parking2`, and
the prose `lane-parking`; a sibling lane's task was labelled "Scoped to THIS lane" and pulled *out* of
the "Manager-owned, do not act" bucket. Matching is now boundary-aware, and the two term kinds need
different boundaries:

- a **full path** is additionally delimited by `/` on both sides, so it can never be a suffix of a
  longer path (`foo/var/tmp/wt/parking`);
- a **bare basename** is delimited by *non-component* characters, because it normally appears *between*
  separators (`/wt/parking`) yet must never be part of a longer component (`parking-2`, `parking2`,
  `lane-parking`).

The same matcher is in `load-task-state.sh` and `check-task-state.sh`, and a parity test asserts they
classify identically — a task that is "mine" to one adapter and "not mine" to the other is a defect.

I also corrected a latent flaw while in the same block: `os.path.realpath()` was being applied to
`AEF_TASK_ID` as well as the lane path, which resolved a bare task id against the cwd. The id is now a
task-id term, not a path.

### Non-blocking findings also addressed

- **Test-coverage honesty (MEDIUM-1 / MEDIUM-2).** I assessed the reviewer's finding rather than
  assuming it away: it was correct, and my first attempt to fix it was *also* wrong. My initial
  normalisation test passed with the `realpath` call deleted, because the basename term rescued it —
  the same trap the reviewer hit. The corrected test builds a symlink whose **alias name differs from
  the real basename**, so no other term can match and the test pins `realpath` itself. Verified by
  mutation M1. A companion test pins the basename term (M7), which is the mechanism macOS actually
  depends on. Both create their own symlink and spell both path forms explicitly, so they exercise
  normalisation on every platform instead of inheriting host behaviour — which was the reason CI pinned
  neither mechanism.
- **Report provenance drift (LOW-3).** `report.md` is pinned to `bb8e766` and still lists the
  CI-registration gap that `6c002a3` already fixed. I did **not** edit it: it is the previous lane's
  untracked artifact, and rewriting another lane's report would destroy its provenance. It is
  **superseded** by this report. See Unresolved issues 2.
- **LOW-1 (broken README table row).** The `## Task-state markers` section was splitting the script
  table, orphaning the `launch-preflight-check.sh` row. Moved the row back into the table.
- **LOW-2 (dropped trailing newlines).** Restored on all three scripts.
- **LOW-4** (unrecognised host status falls through to `- [ ]`; newline in task `content` can inject a
  forged `- [~]` line). Pre-existing, not regressions, and **not** fixed here — see Unresolved issues 3.

I did **not** implement the follow-ups the earlier lane reported but did not action
(`aef-orchestrator/SKILL.md` prose about task lists; `WT_MAP_START` having no heading), except where
required to land a correct fix. One exception is recorded as Unresolved issue 1.

## Validation results

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart analyze .` (in `cli/`) | pass | `Analyzing ....` / `No issues found!` |
| `dart test` (in `cli/`, full suite) | pass | `07:00 +202: All tests passed!` (base at `6c002a3` was `+190`) |
| `dart run tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138` (exit 0) |
| `dart format --output=none --set-exit-if-changed bin lib test/task_state_adapter_test.dart` | pass | `Formatted 21 files (0 changed)` (exit 0) |
| `dart run tool/compute_brick_hash.dart` | pass | `14121067f2a4d34c71b93f4e128bc135edda69c2e75654f63daa145b4b15f71e` / `Revision: e375381…` (brick content unchanged by the registration commit, so the hash registered for `cc362d7` still matches) |
| Real `bootstrap --target <throwaway product repo>` with integrity validation active | pass | `[OK] bootstrap: BOOTSTRAP_COMPLETE` / `Revision: cc362d7d0a0f4f394cd595099207a2fe1d8de378` / `Manifest written with 101 artifacts` |
| Post-bootstrap: installed adapters vs brick | pass | all three `IDENTICAL`; `do NOT edit the task list` present, `_path_char` present in both, `is_parked_by_content` present in save |
| Brick-hash registration shape | pass | new entry **appended** after `9e466d7…`; all 5 prior historical entries intact; identical 2-line shape to `b625ee7` |
| Mutation probes (9) | pass | all 9 killed — see below |
| New tests vs pre-fix `c784629` scripts | pass | `+10 -20: Some tests failed.` — 20 of 30 die on unfixed code |
| Always-exit-0 matrix | pass | malformed state file, missing state file, empty/malformed stdin, `todos: []`, non-string status, cwd not a git repo, unwritable ledger dir, and **python3 genuinely absent** (minimal PATH) → every case `exit=0` |
| Embedded-python validity | pass | all three single-quoted programs compile; no stray apostrophe |
| Linux CI execution | NOT_RUN | no Linux host available. The normalisation tests build their own symlink and spell both path forms explicitly, so the mechanism under test is platform-independent, but that is an argument, **not** a Linux run. |
| Real browser / visual QA | n/a | no UI in this change |

### BLOCKER-1 reproduction — before and after

Run against the **installed product-repo adapters** from the real bootstrap, not the source tree.

Before (`6c002a3`, reviewed HEAD), the reviewer's scenario — lane obeys remedy 3 verbatim, i.e. writes
`report.md`, emits `RESULT:`, and does not touch the task list:

```text
--- persisted task-state.md ---
# Pending Tasks

- [~] Await Human Decision HD-42 before proceeding **(in progress)**
- [ ] Write the report

--- guard invocation #1 --- exit=0   decision=block
--- lane obeys remedy 3: writes report.md, emits RESULT:, does NOT touch task list ---
--- guard invocation #2 (after the lane took remedy 3 verbatim) --- exit=0
--- guard invocation #3 --- exit=0
RESULT: three consecutive guard emissions are BYTE-IDENTICAL with remedy 3 applied between them -> deadlock NOT eliminated
fingerprint g1=b2a13c1e60ac9f43 g2=b2a13c1e60ac9f43 g3=b2a13c1e60ac9f43
```

After (`e375381`), same input — the canonical 3-status vocabulary, human-gated item as `in_progress`,
lane taking **no action at all** (stronger than the reviewer's scenario):

```text
--- a) lane's host offers only pending | in_progress | completed; item is parked on a human ---
# Pending Tasks

- [ ] Write the report

# Parked Tasks

- [!] Await Human Decision HD-42 before proceeding **(blocked — awaiting human)**

--- b) stop guard, invoked repeatedly; the lane takes NO action and may NOT edit the task list ---
    #1  <silent — no block>
    #2  <silent — no block>
    #3  <silent — no block>
    #4  <silent — no block>
    #5  <silent — no block>
    #6  <silent — no block>
```

Two independent mechanisms fire here: the content-derived parking at the save boundary, and the
guard's lane scoping. To prove the guard itself converges even when *neither* saves it — the residual
worst case, where the item is scoped to this lane and the lane still cannot finish it:

```text
###############  BLOCKER-1 residual worst case: scoped to this lane, still cannot finish ###############
    #1  sha=409f1c80925a  decision=block | You have in-progress task(s) scoped to THIS lane that have not been co
    #2  sha=b1106833e577  decision=block | Stop reminder 2 of 3 - these in-progress task(s) scoped to THIS lane a
    #3  sha=c445ff0fa45a  decision=block | Final blocking stop reminder - these in-progress task(s) scoped to THI
    #4  sha=43fd1aa886f7  decision=(none - NOT blocking) | TASK-STATE ADVISORY (this guard is no longer blocking).
    #5  sha=618d3e38d98f  decision=(none - NOT blocking) | TASK-STATE ADVISORY (this guard is no longer blocking).
```

Four materially different emissions (distinct hashes, none repeating), then the guard yields. **No
sequence of legal lane actions — including none at all — produces unbounded repeated identical
blocks.** The guard remains fully armed for the first three attempts.

### HIGH-1 reproduction — before and after

Before (`6c002a3`), siblings `parking-2` and `parking2` were captured:

```text
###### lane = /tmp/aef-high1-Ih8jPW/wt/parking ######
#### Scoped to THIS lane

- [~] Fix lane-parking deadlock for GH-7 (worktree /tmp/aef-high1-Ih8jPW/wt/parking) **(in progress)**
- [~] PartnerHub CI lane (worktree /tmp/aef-high1-Ih8jPW/wt/parking-2) **(in progress)**
- [~] Billing worktree (worktree /tmp/aef-high1-Ih8jPW/wt/parking2) **(in progress)**

#### OUT OF SCOPE - Manager-owned, do not act

- [ ] Unrelated adoption guide
```

After (`e375381`):

```text
###############  HIGH-1  —  sibling worktrees sharing this lane's name prefix ###############
    Scoped to THIS lane:
      - [~] This lane (worktree /tmp/final-high1-elplIw/wt/parking) **(in progress)**
    OUT OF SCOPE - Manager-owned, do not act:
      - [~] Dash sibling (worktree /tmp/final-high1-elplIw/wt/parking-2) **(in progress)**
      - [~] Glued sibling (worktree /tmp/final-high1-elplIw/wt/parking2) **(in progress)**
      - [~] Underscore sibling (worktree /tmp/final-high1-elplIw/wt/parking_old) **(in progress)**
      - [~] Fix lane-parking deadlock for GH-7 **(in progress)**
```

Exactly the lane's own worktree is in scope; every sibling prefix-extension and the prose
`lane-parking` collision stay in the "do not act" bucket. A worktree genuinely *nested beneath* this
one still counts as in scope, and a genuinely different worktree is still excluded.

### Mutation probes — the tests pin the fixes, they do not merely pass beside them

```text
BASELINE (unmutated)                           +30: All tests passed!
--------------------------------------------------------------------------------------------------------
M1  realpath normalisation removed             +28 -2: Some tests failed.    KILLED
M2  scope reverted to bare substring           +22 -8: Some tests failed.    KILLED
M3  stop-guard lane scoping removed            +27 -3: Some tests failed.    KILLED
M4  guard never yields (escalation off)        +29 -1: Some tests failed.    KILLED
M5  escalation emits identical text            +22 -8: Some tests failed.    KILLED
M6  content-derived parked removed             +29 -1: Some tests failed.    KILLED
M7  worktree basename term removed             +27 -3: Some tests failed.    KILLED
M8  guard made toothless                       +27 -3: Some tests failed.    KILLED
M9  original BLOCKER-1 predicate + no yield    +21 -9: Some tests failed.    KILLED
--------------------------------------------------------------------------------------------------------
all mutants killed
```

M1 is the one the previous suite did not pin; M8 and M3 together are the non-toothlessness guarantee;
M5 is the exact original loop shape (escalation present but the emitted text identical).

### Test-coverage honesty note

Test count went 18 → 30. Two pre-existing guard fixtures were **changed**, and I want this on the
record rather than buried:

- `an in_progress task DOES still trigger the guard` and `a legacy in_progress task still trips the
  guard` previously used a task line naming no lane at all. Under the reviewer-endorsed scope-aware
  semantics such a line *is by definition* another lane's task, so the fixtures now name the lane they
  claim to be in. Both tests still assert exactly what they did before (in-progress work, and a legacy
  pre-parked-section file, still block). The assertions were not relaxed; the fixture now expresses the
  documented convention. The complementary property — an unscoped in-progress item does **not** block —
  is covered by a new test.
- `the guard names checkpoint-and-stop as a third legal remedy` keeps all of its original assertions
  (`3.`, `report.md`, `RESULT:`, `do NOT edit the task list`); I kept those phrases verbatim in the new
  remedy text rather than rewording the test.

No existing test was deleted, skipped, `@Skip`ped or weakened to reach green.

## Evidence (revision-pinned)

```yaml
EVIDENCE_REVISION: e375381da60cfc800355b96c35db006c83a8d844
CORRECTED_FROM_HEAD: 6c002a37314da5431047ace9dd98e4d6957463cf
BUILD_COMMAND: n/a — Dart package; no compile step in this lane
SERVE_OR_RUN_COMMAND: sh framework/templates/__brick__/scripts/aef/{save,check,load}-task-state.sh
                      (exercised directly against temp state files, and again against the
                      adapters installed by a real bootstrap), plus
                      dart run bin/framework.dart bootstrap --target <throwaway product repo>
ENVIRONMENT / BASE_URL: darwin arm64, Dart SDK 3.12.2, python3 present, sh=/bin/sh
ARTIFACTS:
  - this report (report-correction.md, at the reviewed worktree root)
  - scratch state dirs, scratch guard-ledger dirs, mutation trees, and the throwaway
    bootstrap product repo (all removed; see Cleanup confirmation)
```

## Documentation updated

```text
framework/templates/__brick__/scripts/aef/README.md   # markers section rewritten for the new guard
                                                         # contract; orphaned table row repaired
none under docs/ — Manager-owned, deliberately untouched
```

## Model and reasoning effort

```yaml
ROUTING_CLASS_REQUESTED: not_specified
MODEL_USED: opencode/space-bunny-free
REASONING_EFFORT: n/a
ESCALATED_INSIDE_TASK: NO
ESCALATION_REASON: n/a
```

## Learning (classified per `docs/engineering/LEARNING_POLICY.md`)

| # | Discovery | Category | Authority | Disposition |
|---|---|---|---|---|
| 1 | A blocking hook must have a remedy the blocked agent can legally take. If the agent is forbidden from mutating the state the hook reads, convergence cannot be delegated to the agent — the hook must converge itself. | `WORKFLOW_IMPROVEMENT` | independent review | **Reported, not persisted.** Persisting reusable workflow policy touches `.agents/skills/`, outside `OWNED_PATHS`. |
| 2 | Path-scoping helpers that compare on raw substrings must be boundary-aware from the first line: `…/wt/parking` is a substring of `…/wt/parking-2`, and this repo's own worktree naming makes it trivially reachable. | `WORKFLOW_IMPROVEMENT` | independent review | Encoded as executable knowledge: the boundary matcher plus five pinned regression cases and mutation M2. Prose policy deliberately not edited (finding 1). |
| 3 | A path-normalisation test that uses a same-named alias pins nothing, because a basename fallback term silently rescues it. Symlink the *last* component under a *different* name, or the test is decorative. | `AUTOMATION_OPPORTUNITY` | independent review | Encoded as executable knowledge: the alias in this suite is named `lane-parking-link` and differs from the real basename on purpose. |
| 4 | The canonical `todo_write` status vocabulary is `pending \| in_progress \| completed` — there is no `blocked`. Any adapter or governance text that assumes a "parked" host status is assuming a capability the host does not have. | `PROJECT_FACT` | automatic (evidence-backed) | Fixed in `save-task-state.sh` and documented in the brick README. |
| 5 | The prior lane's `report.md` is pinned to a superseded revision and asserts a CI gap already closed by `6c002a3`. | `CONTRADICTION` | Manager | **Surfaced, not resolved.** Touching another lane's report is not this lane's call; recorded as Unresolved issue 2. |

Discovery 4 contradicts the header comment the prior lane shipped (`save-task-state.sh:4`), which
described the event as `todo_write`-shaped without noting that the vocabulary it relies on does not
exist. The comment is now corrected in the brick.

## Task metrics (optional observability)

```yaml
METRICS_RUN_ID: unknown
METRICS_TASK_ID: GH7-LANE-PARKING
METRICS_EVENTS_REF: unknown
OBSERVED_STARTED_AT: unknown
OBSERVED_ENDED_AT: unknown
HARNESS_USED: opencode
FRAMEWORK_REVISION: e375381da60cfc800355b96c35db006c83a8d844
```

## Cleanup confirmation

- [x] All processes started by this lane are stopped.
- [x] Temporary artifacts removed: scratch state dirs, guard-ledger dirs, eight mutation trees, the
      probe harness, and the throwaway bootstrap product repo. Pre-existing `/tmp` files from other
      lanes were left untouched.
- [x] Nothing generated by hand: `.claude/`, `.junie/`, `.opencode/` and root `.agents/` are unmodified;
      `PLATFORM_ADAPTERS_IN_SYNC: 138`.
- [x] `docs/engineering/dispatch/**`, `cli/tool/**` and `.github/workflows/ci.yml` unmodified.
- [x] No push. Worktree `HEAD` = `e375381`; only the pre-existing untracked `report.md` and
      `review.md` remain, exactly as at lane entry.

## Unresolved issues and blockers

1. **`framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md:150-155`
   still contains a claim this correction falsifies** — *"Emitting the report and stopping is correct
   and fully satisfies this guard."* Under the reviewed code that was false; under the corrected code
   the guard converges, but the text still overstates a single remedy. This file is **not in this
   lane's `OWNED_PATHS`**, so I did not edit it. It needs a lane that owns
   `framework/templates/__brick__/.agents/**`, and it must not be hand-edited — it is brick content and
   regenerating the mirrors is required (`generate_platform_adapters.dart`). Until then a product repo
   ships a sentence that describes the old behaviour.
2. **The stale lane `report.md`** (LOW-3) remains untracked and pinned to `bb8e766`, still listing the
   CI-registration gap closed by `6c002a3`. **Superseded by this report.** I deliberately did not
   rewrite another lane's provenance artifact; if the Manager wants it retained, it should be corrected
   or explicitly retired by the Manager.
3. **LOW-4, pre-existing and not regressions, left alone:** (a) an unrecognised host status still
   falls through to actionable `- [ ]`; (b) a task `content` containing a newline can inject arbitrary
   lines into `task-state.md`, including a forged `- [~] … **(in progress)**` that re-trips the guard.
   (b) is worth revisiting now that the guard is load-bearing for convergence — a forged line could
   drive a lane into its escalation window. It reproduces identically on `c784629`, so it is not a
   regression from this change, and fixing it is a separate, non-trivial sanitisation change outside
   these findings' scope.
4. **`pending` items are not content-gated.** Only `in_progress` items get the human-gate derivation,
   because those are the ones that trip the guard. A `pending` item that declares a human gate is
   still written as actionable `- [ ]`, which tells the next session to go and finish it. Left
   unchanged to keep this correction to the reviewed findings; a natural follow-up.
5. **Linux execution is `NOT_RUN`** (no host). The new normalisation tests are written to be
   platform-independent, but that is an argument and not a Linux CI run.
6. No Human Decision ids. Nothing in this correction required a product, architecture, security,
   infrastructure or deployment decision.

## Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - docs/, learnings, and any product-repository lane — this change is confined to
    framework/templates/__brick__/scripts/aef/, one test file, and two CLI registration lines
  - the subtask-prompt.md correction named in Unresolved issue 1, IF that lane owns
    framework/templates/__brick__/.agents/** AND runs generate_platform_adapters.dart
PROHIBITED_PARALLEL_WORK:
  - any lane hand-editing framework/templates/__brick__/.agents/ or any generated mirror
    (.agents/, .claude/, .junie/, .opencode/) — would race generate_platform_adapters.dart and
    trip PLATFORM_ADAPTERS_IN_SYNC
  - a lane editing cli/lib/src/commands.dart or cli/lib/src/version.dart — same brick-hash
    registration region
  - integration (merge) — BLOCKER-1 and HIGH-1 corrections are complete but NOT yet
    independently re-reviewed
```

## Recommended next action

`FOCUSED_RE_REVIEW` — a fresh focused re-review of `e375381` against the corrected findings plus
regression risk, particularly: the deliberate fixture changes to two pre-existing guard tests, the
scope-vs-no-scope degradation decision (an unannotated in-progress task no longer blocks), and the
`AEF_GUARD_STATE_DIR` ledger as new runtime state in every product repo.

---

RESULT: CORRECTION_COMPLETE