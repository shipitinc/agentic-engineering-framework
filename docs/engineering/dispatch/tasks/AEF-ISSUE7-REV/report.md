# Subtask Report — Independent engineering review of GitHub issue #7

## Mandatory header

```yaml
RESULT: DO_NOT_MERGE
TASK_ID: GH7-LANE-PARKING
TASK_TYPE: review
FEATURE: Independent review of the lane-parking deadlock fix (brick task-state adapters + first tests)
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: c784629
HEAD_SHA: 6c002a3
COMMITTED: NO            # reviewer lanes are read-only and never commit
REVIEWED_HEAD: 6c002a3
CORRECTION_REQUIRED: YES
HUMAN_DECISION_REQUIRED: NO
```

## Provenance — verified independently, not taken on trust

```text
$ git -C /Users/alkebut/air-aef-wt/parking rev-parse HEAD
6c002a37314da5431047ace9dd98e4d6957463cf          # == claimed REVIEWED_HEAD 6c002a3  OK

$ git rev-parse --abbrev-ref HEAD
fix/lane-parking-deadlock                          OK

$ git merge-base c784629 6c002a3
c7846290d9d3fb060a2e579ab721f9da577a6822          # base is the direct merge-base  OK

$ git log --oneline -n 4
6c002a3 ci(cli): register task_state_adapter_test.dart in format and test allow-lists
bb8e766 chore(cli): register 9e466d7 brick hash and embedded revision
9e466d7 fix(brick): stop lane parking deadlock and cross-repo task contamination
c784629 Merge pull request #6 from shipitinc/feat/aef-task-metrics-journey
```

Working tree at review time: `?? report.md` only (the implementer's untracked report). No tracked
modification; nothing staged. Every gate below was re-run by me at `6c002a3`.

### Git-derived diffstat (`c784629..6c002a3`)

```text
 .agents/skills/aef-orchestrator/templates/subtask-prompt.md        |  17 +
 .github/workflows/ci.yml                                           |   4 +-
 cli/lib/src/commands.dart                                          |   2 +
 cli/lib/src/version.dart                                           |   2 +-
 cli/test/task_state_adapter_test.dart                              | 686 +++++++++++++++++++++
 framework/templates/__brick__/.agents/.../templates/subtask-prompt.md |  17 +
 framework/templates/__brick__/scripts/aef/README.md                |  43 +-
 framework/templates/__brick__/scripts/aef/check-task-state.sh      |  10 +-
 framework/templates/__brick__/scripts/aef/load-task-state.sh       | 163 ++++-
 framework/templates/__brick__/scripts/aef/save-task-state.sh       |  64 +-
 10 files changed, 980 insertions(+), 28 deletions(-)
```

`git diff --diff-filter=D --name-only c784629..6c002a3` → **empty**. No file was deleted.

## Files touched

None. Reviewer lane is read-only w.r.t. production code; this report is the only artifact written.

## What changed and why

Not an implementation. This lane independently re-derived the facts:

- **Key repository fact 1 — brick is source of truth, root `.agents/` is generated: CONFIRMED.**
  `subtask-prompt.md` was edited in the **brick** (`framework/templates/__brick__/.agents/…/subtask-prompt.md`)
  and the root mirror is a generated artifact, not an independent hand-edit:
  - `diff -r framework/templates/__brick__/.agents .agents` → no output (`ALL_IDENTICAL`).
  - The mirror's diff is byte-for-byte the brick's diff (`MIRROR DIFF == BRICK DIFF`).
  - No file under `.claude/`, `.junie/`, `.opencode/` appears anywhere in `c784629..6c002a3`.
- **Key fact 2 — generator drift: CONFIRMED** (`PLATFORM_ADAPTERS_IN_SYNC: 138`, exit 0).
- **Key fact 3 — the three adapters are live code**: confirmed at
  `cli/test/bootstrap_integration_test.dart:272-276`; additionally confirmed end-to-end by a real
  bootstrap (below) which installed all three into a throwaway product repo.
- **Key fact 4 — brick hash registration: CONFIRMED, ADD not replace.** All four prior `knownHashes`
  entries are intact (`cli/lib/src/commands.dart:983-995`); the new entry was appended immediately
  before the `// Add future revision hashes here` comment, matching precedent `b625ee7`
  (`git show b625ee7 --stat` → the same 2-line shape in the same two files).
  Computed hash at `6c002a3` is `9baa0ad8428bfc2e8ac5a1151c2ca633c6f7201af12676c7873dd3546c287e27`,
  identical to the registered value, and a **real bootstrap with integrity validation active passes**.

## Validation results

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart analyze` (in `cli/`) | pass | `Analyzing cli...` / `No issues found!` |
| `dart test` (in `cli/`, full suite) | pass | `03:37 +190: All tests passed!` (exit 0) |
| `dart run tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138` (exit 0) |
| `dart format --output=none --set-exit-if-changed bin lib test/task_state_adapter_test.dart` | pass | `Formatted 21 files (0 changed)` (exit 0) |
| `dart run tool/compute_brick_hash.dart` | pass | hash `9baa0ad8…` / `Revision: 6c002a37314da…` |
| Real `bootstrap --target <path>` with `FRAMEWORK_BRICK_PATH` set (integrity validation active) | pass | `[OK] bootstrap: BOOTSTRAP_COMPLETE` / `Revision: 9e466d7d315b552aeb54e760d75f1bd36fe32fa6` / `Manifest written with 101 artifacts` |
| Post-bootstrap: installed adapters vs brick | pass | all three `IDENTICAL`; remedy-3 text present (`grep -c` = 1) |
| Manual exercise: parked-only state file | pass | guard silent, exit 0, empty stdout+stderr |
| Manual exercise: `in_progress`-only state file | pass | guard fires, `decision=block`, remedies 1/2/3 present |
| Manual exercise: pending-only state file | pass | guard silent |
| Manual exercise: legacy file, no parked section | pass | `check` still blocks on `[~]`; `load` parses and emits all three legacy lines |
| Manual exercise: mixed parked + Manager `[~]` | **FAIL — see BLOCKER-1** | guard fires on the Manager item; remedy 3 does not change it |
| Manual exercise: `blocked`-reporting host vs canonical 3-status host | **FAIL — see BLOCKER-1** | loop reproduced and shown invariant |
| All three adapters always exit 0 (malformed JSON, empty stdin, missing file, no python3, non-git cwd) | pass | every case `exit=0` |
| Test-defect proof: new tests vs pre-fix `c784629` scripts | pass (claim verified) | `+6 -12: Some tests failed.` — **12 of 18 fail on unfixed code** |
| Mutation probe: realpath normalization removed | **see MEDIUM-1** | `+18: All tests passed!` |
| Mutation probe: basename fallback removed (macOS paths) | pass | `+17 -1: Some tests failed.` (1 failure) |
| Mutation probe: basename fallback removed + `TMPDIR` on a real non-symlink path (Linux-like) | pass | `+18: All tests passed!` |
| Linux CI execution of the suite | NOT_RUN | no Linux host available; Linux behaviour above is *simulated* via `TMPDIR` on a non-symlink path, which is an equivalent path-resolution condition |

### Verbatim command output (excerpts, copied not paraphrased)

```
$ dart analyze
Analyzing cli...
No issues found!

$ dart test          # tail
03:37 +190: All tests passed!

$ dart run tool/generate_platform_adapters.dart --check
PLATFORM_ADAPTERS_IN_SYNC: 138

$ dart format --output=none --set-exit-if-changed bin lib test/task_state_adapter_test.dart
Formatted 21 files (0 changed) in 0.14 seconds.

$ dart run tool/compute_brick_hash.dart
Brick content hash: 9baa0ad8428bfc2e8ac5a1151c2ca633c6f7201af126c7873dd3546c287e27
Revision: 6c002a37314da5431047ace9dd98e4d6957463cf

$ FRAMEWORK_REPO_PATH=<pre-fix c784629 scripts> dart test test/task_state_adapter_test.dart
00:02 +6 -12: Some tests failed.

$ FRAMEWORK_REPO_PATH=<new scripts, realpath line deleted> dart test test/task_state_adapter_test.dart
00:01 +18: All tests passed!

$ TMPDIR=<real non-symlink path> FRAMEWORK_REPO_PATH=<new scripts, basename fallback deleted> dart test …
00:01 +18: All tests passed!

$ dart run bin/framework.dart bootstrap --target <throwaway product repo>
[OK] bootstrap: BOOTSTRAP_COMPLETE
Bootstrap COMPLETE — real Mason render + authoritative manifest.
Revision: 9e466d7d315b552aeb54e760d75f1bd36fe32fa6
Manifest written with 101 artifacts (hashes + provenance).
```

## Challenge of implementer claims

| Claim | Verdict |
|---|---|
| format/analyze/tests/build/runtime all pass | **CONFIRMED** by my own runs at `6c002a3`. |
| `dart test` +190 (base +172) | **CONFIRMED**: `+190: All tests passed!`. |
| "12 of 18 new cases fail against the pre-fix scripts" | **CONFIRMED verbatim**: `+6 -12: Some tests failed.` |
| "My first implementation had two bugs the tests caught (realpath/`/var`; `WT_MAP_START` with no heading)" | **PARTIALLY REJECTED.** The `WT_MAP_START` fix is real and correctly described. The macOS realpath fix is **not** what the tests caught — see MEDIUM-1: with the realpath normalization deleted the suite is still `+18` green. |
| "'blocked does NOT block' passes on the OLD code too — it is a preservation guard, not the deadlock catcher" | **CONFIRMED and correctly disclosed.** The genuine catcher is the third-remedy test. Honest reporting. |
| "Analyzer 1755 → 0 was cache warm-up; `upgrade_merge_test.dart` byte-identical" | **CONFIRMED**: `git diff --stat c784629..6c002a3 -- cli/test/upgrade_merge_test.dart` → empty. |
| Unresolved issue #1: "the new test file is not in CI; `.github/workflows/` is not in `OWNED_PATHS`" | **SUPERSEDED** by `6c002a3`, which adds `test/task_state_adapter_test.dart` to **both** the `dart format` line and the `dart test --timeout=120s` line. Verified in the `ci.yml` diff. The report still lists it as outstanding Manager work — see LOW-3. |

## Findings

### BLOCKER-1 — the reported deadlock is not eliminated; only conditionally fixed, and the shipped artifacts assert otherwise

`REACHES_IMPLEMENTATION`. Every product repo receives these three scripts
(`bootstrap_integration_test.dart:272-276`; confirmed by a real bootstrap).

**Files / lines**

- `framework/templates/__brick__/scripts/aef/check-task-state.sh:23` — the guard predicate
  `grep -qE '\[~\].*in progress' "$STATE_FILE"` is **unchanged** from `c784629`.
- `framework/templates/__brick__/scripts/aef/check-task-state.sh:31` — remedy 3 ends
  `"…emit the RESULT: line and stop - that fully satisfies this guard…"`.
- `framework/templates/__brick__/scripts/aef/check-task-state.sh:9-13` — header comment presents the
  parked marker as the thing that ends the deadlock.
- `framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md:150-155`
  — `"Emitting the report and stopping is correct and fully satisfies the guard."`
- `framework/templates/__brick__/scripts/aef/save-task-state.sh:89-90` — `in_progress` still persists
  as `- [~] … **(in progress)**`.

**Why it is still broken.** The guard is a pure function of `task-state.md` on disk; it is re-evaluated
on every stop attempt. Remedy 3 explicitly forbids the only action that could change that predicate
("do NOT edit the task list at all"), so following the prescribed remedy *provably* cannot terminate
the loop. Issue #7's own description — "the stop-guard fired on the **orchestrator's** session-level
todo list which subagents inherited" — is a Manager-owned `- [~]` item, and lane scoping was added to
`load-task-state.sh` (session-start) but **never** to `check-task-state.sh` (stop), which is where the
loop actually lives.

**The fix does work for one host shape.** Observed: a parked-only state file (blocked or cancelled)
produces guard exit 0 with empty stdout and stderr. That path is genuinely fixed.

**Failing scenario.** The adapter's own header (`save-task-state.sh:4`) says it reads a
`` `todo_write`-style `` event. The canonical `todo_write` vocabulary is
`pending | in_progress | completed` — there is no `blocked`. A lane holding a human-gated item has no
way to express that except `in_progress`, which is persisted as `- [~]` and trips the guard exactly as
before. The fix's benefit is therefore conditional on a host status vocabulary the framework does not
control, does not detect, and does not document a requirement for.

**Reproduction (verbatim, observed at `6c002a3`).** Feeding the adapter the canonical 3-status
vocabulary with the human-gated item as `in_progress`:

```
$ printf '{"tool_input":{"todos":[
    {"content":"Await Human Decision HD-42 before proceeding","status":"in_progress"},
    {"content":"Write the report","status":"pending"}]}}' | AEF_STATE_DIR=$T/hv/.devin sh save-task-state.sh
$ cat $T/hv/.devin/task-state.md
# Pending Tasks

- [~] Await Human Decision HD-42 before proceeding **(in progress)**
- [ ] Write the report
```

Then the lane obeys remedy 3 **verbatim** — writes `report.md`, emits `RESULT: IMPLEMENTED`, does not
touch the task list — and the guard is invoked again:

```
--- guard invocation #1 --- exit=0   (decision=block)
--- lane obeys remedy 3: writes report.md, emits RESULT:, does NOT touch task list ---
--- guard invocation #2 (after the lane took remedy 3 verbatim) --- exit=0
--- guard invocation #3 --- exit=0
byte-identical outputs after remedy 3? YES - guard output invariant; the loop is unchanged
```

`cmp -s g1.json g2.json && cmp -s g2.json g3.json` succeeds: three consecutive guard emissions with
the prescribed remedy applied in between are byte-identical. The loop in issue #7 is unchanged on this
path. The same shape occurs in the mixed case the review brief asked me to construct — state file with
a human-parked item **plus** a Manager `[~]` item:

```
########## S6: MIXED parked + in_progress Manager item ##########
decision= block
reason: You have in-progress tasks that have not been completed:
PartnerHub CI lane
```

The parked item is correctly excluded from the block message, but the guard fires on the Manager's
item and no remedy available to a lane ends it.

**Not a toothless guard.** Explicitly verified, because a toothless guard would be its own regression:
`in_progress`-only, legacy-`[~]`, and mixed all still emit `decision= block`. The guard's protective
value over genuine in-flight work is intact.

**Concrete correction options** (correction lane's call; all are code, none are a human gate):

1. Apply the same lane-scoping already present in `load-task-state.sh` to `check-task-state.sh`, so the
   guard only fires on `- [~]` items that name this lane's worktree / `AEF_TASK_ID`. This directly
   addresses "the guard fired on the orchestrator's session-level todo list which subagents inherited"
   and makes the remedy unnecessary for the inherited-todo case.
2. Normalise host statuses at the `save` boundary: any status the adapter does not recognise, and any
   `in_progress` item annotated as awaiting a Human Decision, persists as `- [!]`.
3. Failing both, the shipped text must stop claiming the loop is resolved — "fully satisfies this
   guard" is false against the code that ships beside it, and that text is what every product repo
   inherits.

### HIGH-1 — `in_scope()` substring matching has no path boundary, so another lane's task is labelled as this lane's

`REACHES_IMPLEMENTATION`.

**File / lines** — `framework/templates/__brick__/scripts/aef/load-task-state.sh:91-102`:

```python
if lane_dir.strip():
    terms.append(os.path.basename(lane_dir.rstrip("/")))

def in_scope(text):
    return bool(terms) and any(term and term in text for term in terms)
```

A task is "in scope" when any term is a bare **substring** of the line. `/var/tmp/wt/parking` is a
substring of `/var/tmp/wt/parking-2`, and the basename `parking` is a substring of `…/parking-2` and of
ordinary English task text.

**Failing scenario.** Two sibling lanes `parking` and `parking-2`; a Manager task annotated with the
`parking-2` worktree. Running from `parking`, that task is placed under **"Scoped to THIS lane"** and
removed from **"OUT OF SCOPE - Manager-owned, do not act"** — the exact label the change exists to
apply, applied to the wrong lane. This is the same defect class the change targets (a lane handed
another lane's task, including across repositories), reintroduced through bucketing instead of
injection.

**Reproduction (verbatim, observed at `6c002a3`).**

```
###### lane = .../parking ; which lines land in 'Scoped to THIS lane'? ######
#### Scoped to THIS lane

- [~] PartnerHub CI lane (/var/.../gh7rev/parking-2) **(in progress)**
- [~] Fix lane-parking deadlock for GH-7 **(in progress)**

#### OUT OF SCOPE - Manager-owned, do not act

- [ ] Unrelated adoption guide
```

Minimal mechanism:

```text
terms: ['/var/tmp/wt/parking', '/private/var/tmp/wt/parking', 'parking']
full-path term matches sibling lane text? True
basename term matches sibling lane text?   True
```

**Platform: not macOS-specific.** Re-running with `AEF_LANE_WORKTREE` forced to the canonical
(non-`/private`) form — the Linux condition — produced the identical mis-bucketing. On Linux it is the
full-path term that matches (`/var/tmp/wt/parking` ⊂ `/var/tmp/wt/parking-2`); on macOS both terms
match. So this is a cross-platform defect, which also answers the review brief's portability question:
the `/private/var` handling is a macOS-only rescue that does **not** break Linux CI, but the
path-boundary bug is present on both.

This repo's own naming makes it easy to hit: the reviewed worktree is `…/air-aef-wt/parking`, and
"Fix lane-parking deadlock for GH-7" contains the basename `parking`.

**Bounding factor (why HIGH and not BLOCKER).** Recovery rule 1 still says *"Your work item is exactly
the mandatory header … of your own dispatch prompt"*, and rule 2 forbids re-dispatching, so a
compliant lane is still gated. The consequence is a wrong label plus removal of the "do not act"
warning, not an outright instruction to act.

**Concrete correction.** Require a path-component boundary before a full-path term matches
(e.g. `text == term` or `term + os.sep` at the match position, or extract candidate paths from the
line and compare `os.path.realpath` of each). Either drop the bare-basename term or apply it only when
the term is delimited by a non-path character on both sides.

### MEDIUM-1 — the macOS `/var` → `/private/var` realpath handling is not pinned by any test, and the report's claim that the tests caught it is not supported

`EVIDENCE_HYGIENE`.

The implementer reports (report.md:50): *"(a) macOS `git rev-parse --show-toplevel` resolves `/var` →
`/private/var`, so substring scope-matching failed; fixed with `realpath` + basename fallback in the
adapter"* — attributed to the tests catching a real bug. I reproduced the suite against a scratch copy
of the brick with only the `terms.append(os.path.realpath(value))` line removed:

```text
$ FRAMEWORK_REPO_PATH=<new scripts, realpath line deleted> dart test test/task_state_adapter_test.dart
00:01 +18: All tests passed!
```

The suite is fully green without it. The realpath normalisation is therefore **unpinned dead code with
respect to the test suite**; the macOS behaviour the report attributes to it is actually supplied by the
basename fallback, which was added in the same change. No behavioral reach — but the report's "evidence
the tests are real" narrative should not be relied on for this item.

### MEDIUM-2 — the scope test passes on macOS and on Linux by different mechanisms, so CI pins neither

`EVIDENCE_HYGIENE`.

Observed facts:

- macOS + basename fallback removed → `+17 -1` (one failure: *"buckets a task into this lane only when
  it names this lane"*). The macOS suite depends on the basename fallback.
- `TMPDIR` pointed at a real, non-symlink path (the Linux path-resolution condition) + basename
  fallback removed → `+18: All tests passed!`. Under Linux conditions the full-path term matches
  directly and the fallback is unnecessary.
- macOS + realpath removed → `+18` (MEDIUM-1).

Consequence: on CI (Linux) neither normalisation mechanism is exercised, and no test would fail if
either were deleted or broken. The suite's green result on both platforms therefore says nothing about
the path-normalisation code. A regression test that pins realpath normalisation (or that pins the
Linux condition explicitly) would close this.

**Linux execution is `NOT_RUN`** — no Linux host was available. The Linux result above is a
*simulation* of Linux path resolution via `TMPDIR`, which reproduces the relevant condition
(`getcwd()` already canonical, no `/var` → `/private/var` indirection), but is not a Linux CI run.

### LOW

- **LOW-1 — `EVIDENCE_HYGIENE`. `framework/templates/__brick__/scripts/aef/README.md`** — the new
  `## Task-state markers` section was inserted *inside* the script table, orphaning the
  `| launch-preflight-check.sh | … |` row at README.md:55 so it renders after the prose with no header
  row. Move the section below the complete table.
- **LOW-2 — `EVIDENCE_HYGIENE`.** All three shell scripts lost their trailing newline
  (`check-task-state.sh`, `load-task-state.sh`, `save-task-state.sh` now end `\ No newline at end of
  file`; `c784629` did not). No functional impact — I verified every script still parses and exits 0 —
  but it is gratuitous churn in files every product repo receives, and `shfmt`/POSIX tooling will
  flag it.
- **LOW-3 — `EVIDENCE_HYGIENE`. Implementer `report.md` provenance.** The report pins
  `HEAD_SHA: bb8e766` and `EVIDENCE_REVISION: bb8e766d2e9a17f907f37fd94dfc5dfa00975d15`, not the
  reviewed `6c002a3`; and its Unresolved issue #1 ("the new test file is not in CI … this is a
  one-line-per-list change the Manager owns") was already resolved by `6c002a3`. I re-ran every gate
  at `6c002a3` myself, so this does not invalidate the review, but the report should not be quoted as
  revision-pinned evidence for `6c002a3`.
- **LOW-4 — pre-existing, not a regression, recorded for follow-up only.** (a) An unrecognised host
  status still falls through to actionable `- [ ]` — verified with `"status":"quantum_superposition"`.
  (b) A task `content` containing a newline injects arbitrary lines into `task-state.md`, including a
  forged `- [~] … **(in progress)**` that re-trips the guard (verified). I ran the identical payload
  against the `c784629` scripts and got byte-identical output, so neither is introduced by this
  change. Both are already flagged by the implementer.

## Security / robustness — checked, no finding

- **Always exit 0.** All three adapters verified `exit=0` on: malformed JSON on stdin, empty stdin,
  `todos: []`, non-string `status`, missing state file, cwd not a git repo, and **python3 absent**
  (`PATH` shadowed by a stub). A hook never blocks the tool it observes.
- **Shell quoting.** The new `load-task-state.sh` python program is single-quoted
  (`load-task-state.sh:45-177`) with `"$STATE_FILE" "$PROJECT_DIR" "$LANE_DIR"` passed as `argv`
  instead of interpolated — a genuine improvement over the previous double-quoted form. No `$`,
  backtick or single quote leaks into the program text. `save-task-state.sh:111` retains the
  pre-existing `2>/dev/null || true` guard on the parser.
- **No new injection surface.** `AEF_LANE_WORKTREE` is consumed only through `sys.argv`/`os.environ`,
  never evaluated. Task `content` remains written raw — pre-existing (LOW-4).
- **Ownership boundaries.** No product-repo path touched. `docs/engineering/dispatch/**` untouched
  (`git diff --name-only | grep docs/` → none). No prohibited path modified.

## Learning-completeness check

Per `docs/engineering/LEARNING_POLICY.md`: the implementer report carries a six-row classified
learning table with explicit dispositions, correctly separating `WORKFLOW_IMPROVEMENT`,
`PROJECT_FACT`, `RUNTIME_DISCOVERY` and `CONTRADICTION`, and correctly routing framework-prose
decisions to the Manager instead of writing READ_ONLY files. Nothing in `docs/` or
`WORK_STATE.md` was touched — correct, those are Manager-owned. Learning classification itself is
adequate. The durability gap is that the two `RUNTIME_DISCOVERY`/`CONTRADICTION` rows were persisted
only in an untracked `report.md`, not in the authoritative artifact; that is a Manager action, not a
lane defect, and MEDIUM-1/MEDIUM-2 above are additional discoveries a correction lane should persist.

## What is genuinely good here

Recorded so a correction lane preserves it:

- Brick-first discipline and mirror integrity are exactly right (`--check` green, `diff -r` clean,
  mirror diff identical to brick diff, no generated tree hand-edited).
- Brick-hash registration follows the `b625ee7` precedent precisely, with all history preserved, and
  the hash **validates in a real bootstrap** at the reviewed revision.
- The tests are genuinely behavioral — they execute the shipped `sh` scripts and assert on parsed
  output, not on source strings. Only Windows is skipped. `+6 -12` against pre-fix code is real.
- The guard was **not** made toothless: `in_progress` still blocks, including on legacy files.
- `cancelled` no longer invents outstanding work, and unknown statuses remain a deliberate,
  disclosed follow-up rather than a silent behaviour change.
- The implementer disclosed, unprompted, that the key "blocked does not block" assertion passes on the
  old code too. That is the opposite of the failure mode this repo's issue #5 was about.

## Evidence (revision-pinned)

```yaml
EVIDENCE_REVISION: 6c002a37314da5431047ace9dd98e4d6957463cf
BUILD_COMMAND: n/a — Dart package; no compile step in this lane
SERVE_OR_RUN_COMMAND: sh framework/templates/__brick__/scripts/aef/{save,check,load}-task-state.sh
                      (exercised directly against temp state files), plus
                      dart run bin/framework.dart bootstrap --target <throwaway product repo>
ENVIRONMENT / BASE_URL: darwin arm64, Dart SDK 3.12.2, python3 present, sh=/bin/sh
ARTIFACTS:
  - this report (review.md, at the reviewed worktree root)
  - pre-fix scripts extracted from c784629 into a scratch tree (deleted after use)
  - throwaway bootstrap product repo (deleted after use)
```

## Documentation updated

```text
none — reviewer lane is read-only
```

## Model and reasoning effort

```yaml
ROUTING_CLASS_REQUESTED: not_specified
MODEL_USED: opencode/space-bunny-free
REASONING_EFFORT: n/a
ESCALATED_INSIDE_TASK: NO
ESCALATION_REASON: n/a
```

## Task metrics (optional observability)

```yaml
METRICS_RUN_ID: unknown
METRICS_TASK_ID: GH7-LANE-PARKING
METRICS_EVENTS_REF: unknown
OBSERVED_STARTED_AT: unknown
OBSERVED_ENDED_AT: unknown
HARNESS_USED: opencode
FRAMEWORK_REVISION: 6c002a37314da5431047ace9dd98e4d6957463cf
```

## Cleanup confirmation

- [x] All processes started by this lane are stopped.
- [x] Temporary artifacts removed (scratch script trees, lane/product state dirs, throwaway bootstrap
      repo, and a scratch `TMPDIR` created outside the repo).
- [x] Reviewed worktree unmodified — `git status --porcelain=v1` still shows only the pre-existing
      untracked `report.md`; `git rev-parse HEAD` still `6c002a3…`.
- [x] No files modified outside the review report. No commit, no push. No production code touched.

## Unresolved issues and blockers

1. **BLOCKER-1** — `check-task-state.sh` still fires on Manager-owned `- [~]` items, and remedy 3
   cannot terminate the loop because it forbids the only state mutation that would. Verified: three
   consecutive guard emissions are byte-identical with the prescribed remedy applied between them. The
   shipped code, brick template and README all assert the deadlock is resolved.
2. **HIGH-1** — `load-task-state.sh` `in_scope()` matches bare substrings, so sibling-prefix worktrees
   (`parking` vs `parking-2`) and basename collisions put another lane's task under
   "Scoped to THIS lane" and remove it from the "do not act" bucket. Cross-platform.
3. **MEDIUM-1 / MEDIUM-2** — the `realpath` normalisation is unpinned (suite green without it), and the
   scope test passes on macOS and Linux by different mechanisms, so CI pins neither. Add a regression
   test that pins path normalisation explicitly.
4. **LOW-1 … LOW-4** — broken README table row; dropped trailing newlines; report pinned to `bb8e766`
   with a superseded Unresolved item; two pre-existing (non-regression) robustness gaps.
5. No Human Decision ids.

## Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - docs/, learnings, and any product-repository lane — this change is confined to
    framework/templates/__brick__/scripts/aef/, one brick skill template + its generated mirror,
    one new test file, and two CLI registration lines
PROHIBITED_PARALLEL_WORK:
  - a lane editing framework/templates/__brick__/.agents/ or any generated mirror (.agents/,
    .claude/, .junie/, .opencode/) — would race generate_platform_adapters.dart and trip
    `PLATFORM_ADAPTERS_IN_SYNC`
  - a lane editing cli/lib/src/commands.dart or cli/lib/src/version.dart — same brick-hash
    registration region
  - integration (merge) — BLOCKER-1 and HIGH-1 are open
```

## Recommended next action

`CORRECTION_LOOP`

---

RESULT: DO_NOT_MERGE
