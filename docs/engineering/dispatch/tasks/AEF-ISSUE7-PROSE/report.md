# Subtask Report — stop-guard prose correction in shipped brick

```yaml
RESULT: IMPLEMENTED
TASK_ID: fix-lane-parking-deadlock-prose
TASK_TYPE: implement
FEATURE: Correct the falsified stop-guard claim in shipped brick subtask-prompt.md, then regenerate and re-register
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: e375381
HEAD_SHA: 58732e6
COMMITTED: YES
```

Note on `TASK_TYPE`: the dispatch described this as a "correction lane", but the emitting agent is
`implementer`, whose `RESULT:` vocabulary is `IMPLEMENTED | IMPLEMENTATION_BLOCKED`. The Manager's
explicit instruction was to emit `IMPLEMENTED`, and that is this agent's own token, so `TASK_TYPE:
implement` is used for internal consistency. Flagging the mismatch rather than silently resolving it —
if the Manager tracks this work item under the `correct`/`CORRECTION_COMPLETE` lane vocabulary, the
envelope should be normalized on that basis instead.

## Files touched

```text
framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md   (source of truth — hand-edited)
.agents/skills/aef-orchestrator/templates/subtask-prompt.md                                 (GENERATED mirror — written only by the generator)
cli/lib/src/commands.dart                                                                 (knownHashes: one ADDED entry)
cli/lib/src/version.dart                                                                  (frameworkEmbeddedRevision only)
/Users/alkebut/air-aef-wt/parking/report-prose.md                                          (this report; Manager-designated path)
```

No path outside `OWNED_PATHS` was modified. `docs/engineering/dispatch/**` was not touched.
`framework/templates/__brick__/scripts/aef/*.sh` was read only, to confirm the guard's real behavior.

## What changed and why

The prose in **Terminal step** asserted pre-correction guard behavior and was wrong in two ways:

- `that hook is misreading a task you cannot act on` — false. `check-task-state.sh` is lane-scoped:
  only `- [~] … **(in progress)**` items whose content names this lane's worktree or `AEF_TASK_ID` can
  block. Parked, out-of-scope, and Manager-owned items are bucketed into `others` and never block.
- `Emitting the report and stopping is correct and fully satisfies the guard` — was not true under the
  original guard, which re-fired byte-for-byte indefinitely; that was precisely GitHub issue #7. It is
  true only now that convergence moved into the hook (escalating emissions, then yield after
  `AEF_GUARD_MAX_BLOCKS`).

Only the falsified framing was rewritten. The operative rules were deliberately **preserved**:

- **No further tool calls** is absolute, including read-only ones.
- Parked / out-of-scope / Manager-owned items are not the lane's unfinished work.
- Do **not** mutate the task list — task state is Manager-owned, only the Manager advances it.
- The report on disk is the durable terminal signal.

New framing: the framework's adapters are lane-scoped and self-limiting, so a correctly installed one
escalates then stops blocking instead of looping; if a host hook still says keep going, the reason to
stop is that the lane cannot act on the item — not that the hook is misreading it.

- New abstraction / ownership / interface / schema change: `none`. Prose only, plus the mechanical
  brick-hash registration that every brick content change requires.
- Deviation from plan: `none`. Scope was not over-extended; the section was not restructured.

### Before / after (the changed passage)

**Before** (`framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md:149-155`):

```text
**No further tool calls** is absolute and includes read-only ones — no re-reading state, no
verification sweep, no commit after the report. Anything you discover late belongs in the report, not
in a new tool call. If a host hook (for example a stop guard) tells you to keep going because a task
is still open, that hook is misreading a task you cannot act on: parked, out-of-scope, and
Manager-owned items are not your unfinished work. Emitting the report and stopping is correct and
fully satisfies the guard. Do **not** mutate the task list to silence it — task state is Manager-owned
and only the Manager advances it.
```

**After** (`…subtask-prompt.md:149-156`):

```text
**No further tool calls** is absolute and includes read-only ones — no re-reading state, no
verification sweep, no commit after the report. Anything you discover late belongs in the report, not
in a new tool call. The framework's task-state adapters are lane-scoped and self-limiting, so a
correctly installed one escalates and then stops blocking instead of looping. If a host hook still
tells you to keep going because a task is open, stop anyway: parked, out-of-scope, and Manager-owned
items are not your unfinished work, and the state you are held on is not yours to reconcile. Emit the
report and stop. Do **not** mutate the task list to silence it — task state is Manager-owned and only
the Manager advances it.
```

The only removed claims are `that hook is misreading a task you cannot act on` and
`Emitting the report and stopping is correct and fully satisfies the guard`. Lines 149-150 are
byte-identical; the closing rule is byte-identical; the parked/out-of-scope/Manager-owned rule is
preserved verbatim in substance.

## Sweep for other instances of the falsified claim

Ran `rg -i --hidden --no-ignore` over the brick for `misreading`, `fully satisfies the guard`,
`stop guard`, `host hook`.

> Method note worth persisting: the first recursive sweep **missed the file entirely**. The brick's
> skill tree lives under `framework/templates/__brick__/.agents/`, and ripgrep skips dot-directories
> unless `--hidden` is passed. Any prose sweep over this brick must use `--hidden`, or the highest-value
> files (`.agents/**`, the whole `aef-orchestrator` skill) are silently absent from the results.

Result — **exactly one instance existed**, the one corrected above. Every other hit is accurate
post-correction text and was deliberately left unchanged:

| Location | Verdict |
|---|---|
| `framework/templates/__brick__/scripts/aef/README.md:5` | accurate — framework "requires **no** host hooks" |
| `framework/templates/__brick__/scripts/aef/README.md:66` "Why the stop guard cannot deadlock" | accurate — describes lane-scoping, parked-never-blocks, escalate-then-yield |
| `framework/templates/__brick__/scripts/aef/check-task-state.sh:11` | accurate — rationale header |
| `framework/templates/__brick__/scripts/aef/save-task-state.sh:26,30,80` | accurate — explains why `- [~]` on parked items was the deadlock |
| `framework/templates/__brick__/scripts/aef/load-task-state.sh:5` | accurate — host hook event description |

Repo-wide sweep outside the brick found the phrases only in prior-lane artifacts
(`report.md`, `report-correction.md`, `review.md`) and in `cli/test/task_state_adapter_test.dart`,
where they describe the real converged guard. No corrections were needed or made there.

## Regeneration and re-registration

- Edited the **brick only**, then ran `dart run cli/tool/generate_platform_adapters.dart`
  (`PLATFORM_ADAPTERS_GENERATED: 138`). The generator produced exactly the two expected changes —
  the brick file and its root `.agents/` mirror. No generated tree was hand-edited.
- Brick content changed, so the hash was re-registered following commit `b625ee7` precedent, in two
  commits (the same split the precedent uses — content commit, then registration commit):
  - `dbcde7b` — the brick prose fix (+ regenerated mirror).
  - `58732e6` — `chore(cli): register dbcde7b brick hash and embedded revision`.
- `dart run tool/compute_brick_hash.dart` (run from `cli/`) →
  `Brick content hash: 5c0cf4f316e157577460aeee5e80e5e16b9ec93b3388014379f7cf71298b533a`,
  `Revision: dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68`.
- `knownHashes` in `cli/lib/src/commands.dart`: **added**
  `'dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68' → '5c0cf4f3…'`. All six prior historical entries
  (`4c7baa12…`, `930bb7b8…`, `8b06a5d7…`, `a1e082c9…`, `9e466d7d…`, `cc362d7d…`) preserved untouched.
- `frameworkEmbeddedRevision` in `cli/lib/src/version.dart`: `cc362d7d…` → `dbcde7be…` (that field
  only).

## Validation results

All commands run from `/Users/alkebut/air-aef-wt/parking` (or `cli/` where noted) at `HEAD_SHA=58732e6`.

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart run cli/tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138` |
| `cmp brick .agents/…/subtask-prompt.md` | pass | byte-identical, no output |
| `dart analyze cli` | pass | `Analyzing cli... No issues found!` |
| `dart format --output=none --set-exit-if-changed cli/bin cli/lib` | pass | `Formatted 20 files (0 changed) in 0.33 seconds.` exit 0 |
| `dart test` (from `cli/`) | pass | `+202: All tests passed!` — full suite, no skips or exclusions |
| `dart run tool/compute_brick_hash.dart` (from `cli/`) | pass | hash `5c0cf4f3…`, revision `dbcde7be…` |
| real `framework bootstrap` w/ brick-integrity validation | pass | `BOOTSTRAP_COMPLETE`, revision `dbcde7be…`, 101 artifacts |
| negative control: tampered brick | pass (correctly rejected) | integrity check fired on the new hash — see below |

`dart test cli` from the repo root fails with `No pubspec.yaml file found`; the package root is
`cli/`, so the full suite was run as `dart test` from `cli/`. Same suite, correct working directory.

### Real bootstrap with brick-integrity validation

Target was a throwaway git repo (with an `origin` remote, required by preflight) under the tool's temp
dir. `FRAMEWORK_BRICK_PATH` was set, which is the path that forces
`_validateBrickIntegrity()` (`cli/lib/src/commands.dart:955`) to run:

```text
[OK] bootstrap: BOOTSTRAP_COMPLETE
Bootstrap COMPLETE — real Mason render + authoritative manifest.
Revision: dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68
Manifest written with 101 artifacts (hashes + provenance).
```

The corrected prose was confirmed present in the **rendered product** copy, so the fix reaches shipped
product repos and not just the brick.

**Negative control** (so "integrity validation succeeded" is not merely vacuous): a copy of the brick
with one appended byte to `subtask-prompt.md`, placed in a git repo with the canonical
`https://github.com/shipitinc/agentic-engineering-framework.git` origin so the run reaches the
integrity check, was correctly rejected:

```text
[BLOCKED] bootstrap: BOOTSTRAP_BLOCKED
Framework source validation failed
  - Brick integrity validation failed for revision dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68.
    Expected hash: 5c0cf4f316e157577460aeee5e80e5e16b9ec93b3388014379f7cf71298b533a,
    Actual hash:   4666c6880910a0e2dbb4e3e7beff9af85b0fab3dae40014ab54f415b9dec44a7.
```

This proves the newly registered hash is live and content-binding. All temp dirs were removed
afterwards.

## Evidence (revision-pinned)

```yaml
EVIDENCE_REVISION: 58732e658abe3afdcd06b8bee65f982012a359f8
BUILD_COMMAND: dart analyze cli && dart test cli
SERVE_OR_RUN_COMMAND: n/a (documentation/brick-prose lane; no runtime surface)
ENVIRONMENT / BASE_URL: n/a — macOS, Dart SDK; worktree /Users/alkebut/air-aef-wt/parking
ARTIFACTS:
  - commit dbcde7b — brick prose fix + regenerated mirror
  - commit 58732e6 — brick-hash + embedded-revision registration
  - .agents/skills/aef-orchestrator/templates/subtask-prompt.md (generated mirror, byte-identical to brick)
  - cli/lib/src/commands.dart — knownHashes entry for dbcde7b
  - cli/lib/src/version.dart — frameworkEmbeddedRevision = dbcde7b
```

No visual/browser evidence applies; this lane changes no runtime or UI surface.

## Documentation updated

```text
framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md  (the shipped doc; the correction itself)
```

No separate doc change needed — `scripts/aef/README.md` already described the corrected guard
behavior accurately and was left untouched.

## Model and reasoning effort

```yaml
ROUTING_CLASS_REQUESTED: n/a (not supplied in dispatch)
MODEL_USED: opencode/space-bunny-free
REASONING_EFFORT: n/a (not reported by this environment)
ESCALATED_INSIDE_TASK: NO
ESCALATION_REASON: n/a
```

## Task metrics (optional observability)

```yaml
METRICS_RUN_ID: unknown
METRICS_TASK_ID: fix-lane-parking-deadlock-prose
METRICS_EVENTS_REF: unknown
OBSERVED_STARTED_AT: unknown
OBSERVED_ENDED_AT: unknown
HARNESS_USED: unknown
FRAMEWORK_REVISION: dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68
```

No telemetry directory was dispatched to this lane, so these are unknown rather than zero.

## Durable discoveries (per `aef-repository-learning`)

- `PROJECT_FACT` — **`rg` needs `--hidden` to sweep this brick.** The brick's skill tree is under
  `framework/templates/__brick__/.agents/`, a dot-directory that ripgrep skips by default, so a
  recursive prose sweep silently misses every `.agents/**` file — including the file that held the
  defect. This lane's first sweep returned a clean-looking result that was silently incomplete.
  Persisted automatically (operational, evidence-backed: reproduced directly against the brick).
- `WORKFLOW_IMPROVEMENT` (reported, not persisted — beyond this lane's authority) — shipped agent
  prose and the scripts it describes are corrected in separate lanes, so brick prose can assert
  behavior its own adapters no longer have. A check that asserts cross-consistency between
  `scripts/aef/*.sh` behavior and the prose in `.agents/**` templates would catch this class of drift
  at CI time instead of at review time. Recommend the Manager route this to independent review.
- `CONTRADICTION` (non-blocking, resolved in-lane) — the `TASK_TYPE`/`RESULT:` vocabulary table treats
  a correction dispatched to an `implementer` as needing `CORRECTION_COMPLETE`. Left for the Manager;
  does not affect this change's validity.

## Unresolved issues and blockers

- None. No blocker; no Human Decision required.
- Open item for the Manager (not blocking): decide whether this work item is tracked under the
  `correct`/`CORRECTION_COMPLETE` vocabulary or `implement`/`IMPLEMENTED`, per the note in the header.

## Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - independent-engineering-review (this lane is complete and committed; review may start now)
PROHIBITED_PARALLEL_WORK:
  - any lane editing framework/templates/__brick__ — because it would change brick content again and
    invalidate the registered hash 5c0cf4f3… for dbcde7b, requiring a fresh registration commit
  - integration/merge — because this work is not yet independently approved
```

## Cleanup confirmation

- [x] All processes started by this lane are stopped — no server, watcher, or long-lived process was
      started; every `dart` invocation was synchronous and exited.
- [x] Temporary artifacts removed — all bootstrap/tamper/negative-control dirs deleted from the
      tool temp dir.
- [x] `git status --short` clean for tracked files — `git status --porcelain --untracked-files=no`
      returns empty. The only untracked entries are the pre-existing `report.md`, `review.md`,
      `report-correction.md` from prior lanes (not mine, left alone) and this report file.
- [x] No files modified outside `OWNED_PATHS` — the four committed paths plus this Manager-designated
      report path. Generated trees were written only by
      `dart run cli/tool/generate_platform_adapters.dart`, never by hand.

## Recommended next action

```text
INDEPENDENT_ENGINEERING_REVIEW
```