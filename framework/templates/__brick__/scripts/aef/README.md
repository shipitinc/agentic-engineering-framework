# scripts/aef/ — optional host adapters

These scripts are **optional reference adapters** shipped with the framework
brick. Canonical AEF policy (`AGENTS.md`, `docs/engineering/WORKFLOW.md`,
`.agents/skills/aef-orchestrator`) requires **no** host hooks and persists all
Manager state as plain files under `DISPATCH_STATE_DIR`. Nothing in the
framework depends on these adapters existing or being wired.

| Script | Purpose |
|--------|---------|
| `validate-report.sh` | Mechanical admission check for a lane `report.md` before the Manager acts on it. **The one script here that is part of the shipped policy**: the orchestrator skill calls it (or its equivalent checks) before consuming a lane result. Fails closed: non-zero exit plus a named `VIOLATION:` per defect. |
| `task-metrics.py` | Optional offline task/run events and JSON/Markdown duration, rework, and QA summaries. Python 3.9+ standard library; no lifecycle authority. See [TASK_METRICS.md](../../docs/engineering/TASK_METRICS.md). |
| `save-task-state.sh` | Reads a Devin-shaped `todo_write` hook JSON event from stdin and persists it to `$AEF_STATE_DIR/task-state.md` (`# Pending Tasks` / `# Parked Tasks` / `# Cancelled Tasks` / `# Completed Tasks`), preserving `active-worktrees.md` when present. Always exits 0. |
| `load-task-state.sh` | Session-start adapter: emits the persisted task state back as hook context so a lane can pick up **its own** work after crash/compaction. Always exits 0. |
| `check-task-state.sh` | Stop-style adapter: reports unreconciled **in-progress tasks scoped to the current lane** so the task list is accurate before the session ends. Scope-aware and self-limiting — see below. Always exits 0. |
| `launch-preflight-check.sh` | Parameterizable pre-flight check for a subagent lane: required tools on PATH, worktree exists and is registered, expected branch checked out, HEAD recorded, and the worktree is **not** inside OS temporary space. |

## Task-state markers

`save-task-state.sh` maps a host todo status to a distinct file marker, so the
distinction survives the round-trip through `task-state.md`:

| Host status | Marker | Meaning |
|---|---|---|
| `in_progress` | `- [~] … **(in progress)**` | Unfinished, agent-doable work |
| `pending` | `- [ ] …` | Not started |
| `blocked`, `parked`, `waiting_for_human`, … | `- [!] … **(blocked — awaiting human)**` | Parked on a Human Decision — a **legal terminal state** |
| `cancelled`, `canceled`, `dropped`, … | `- [-] … **(cancelled)**` | Will never be resumed |
| `completed` | `- [x] …` | Done |

Two consequences the markers exist to prevent:

- **`blocked` must not collapse into `in_progress`.** A lane has no legal remedy
  for an in-progress item it cannot finish (only the Manager may advance
  lifecycle state), so a stop-guard keyed on `- [~]` deadlocks such a lane into
  re-emitting its block message until the session is cut.
- **`blocked` must not collapse into `pending` either**, or the next session is
  told to go and finish it.

The canonical `todo_write` vocabulary is `pending | in_progress | completed` and
has **no** "parked" status, so a lane holding a human-gated item has nothing to
report it with except `in_progress`. `save-task-state.sh` therefore also treats
an `in_progress` item whose own text declares a human gate (`awaiting human`,
`awaiting human decision`, `blocked on human`, `needs a human`, `human-gated`,
`[parked]`, …) as parked. Detection never depends on a host status vocabulary
the framework does not control, detect, or require.

`load-task-state.sh` reads the same file but re-buckets it against a determinable
lane scope (this lane's worktree path, and optionally `AEF_TASK_ID`). Items that
are not scoped to the lane are emitted under an explicit *out of scope — Manager-owned,
do not act* heading, because `AEF_PROJECT_DIR` / `AEF_STATE_DIR` are inherited
from the Manager and the appended worktree map routinely lists lanes in **other
repositories**. Re-dispatching, re-queuing, or re-ordering a task is stated there
as a Manager-only action; a lane records it and reports.

Scope matching is **path-component boundary** based, never raw substring:
`…/wt/parking` matches `…/wt/parking` and `…/wt/parking/…` but never
`…/wt/parking-2`, `…/wt/parking2` or the prose `lane-parking`. Substring
matching let a sibling lane's task be bucketed as this lane's own — the exact
contamination the bucketing exists to prevent, reintroduced through it.

Legacy `task-state.md` files written before the parked/cancelled sections existed
still parse: sections are keyed by heading, so a missing heading simply yields an
empty bucket.

## Why the stop guard cannot deadlock

`check-task-state.sh` blocks a stop, so a blocked agent needs a remedy it can
legally take. On its own it had none: the state file is Manager-owned and
inherited, a lane may not edit it, and a human-gated item is `in_progress` — so
the guard re-prompted byte-for-byte identically until the session was cut
(GitHub issue #7). Three properties make it both non-toothless and terminal:

1. **Only this lane's own in-progress tasks can block.** An item naming neither
   this lane's worktree nor its `AEF_TASK_ID` belongs to the Manager or to
   another lane, and reconciling it is what produced the loop. Both adapters use
   the same scope rule, so a task is never "mine" to one and "not mine" to the
   other.
2. **A parked item never blocks** — whether it got there via a host status or via
   content-derived parking.
3. **Identical repeats escalate, then yield.** A lane-scoped ledger in
   `$AEF_GUARD_STATE_DIR` (default `${TMPDIR:-/tmp}/aef-task-guard`, deliberately
   outside both the repository and the Manager state directory) records the last
   blocked-on set. Each repeat emits materially different text; after
   `AEF_GUARD_MAX_BLOCKS` (default 3) the guard emits a final **advisory** with
   no `decision: block`, so the session can end. Any change to the in-progress
   set resets the count, so genuine mid-flight work is always re-asserted at full
   strength.

Result: for an unchanging state file the emission sequence is strictly changing
and then non-blocking, so no sequence of legal lane actions — including none at
all — produces unbounded repeated identical blocks.

## Wiring

Hook wiring is **product-side**, and these adapters are written for the
**Devin hook family** in particular: the stdin event shape (`tool_input.todos`,
`hookSpecificOutput`, `decision: block`) and the default state directory
(`.devin/`) are Devin's. They are reference implementations — a different host
needs its event parsing adapted to its own hook payloads; override points
`AEF_PROJECT_DIR` and `AEF_STATE_DIR` cover the paths. A `.devin/hooks`
configuration may register `save-task-state.sh` as a post-tool observer,
`load-task-state.sh` at session start / post-compaction, and
`check-task-state.sh` at stop time. A host with no hook facility loses
nothing: the framework's durability guarantees come from the on-disk dispatch
state, not from these scripts.

Run any script with `sh scripts/aef/<name>.sh` — no executable bit or build
step is required.

Run metrics with `python3 scripts/aef/task-metrics.py --help`; the `sh` invocation above applies only to `.sh` adapters.
