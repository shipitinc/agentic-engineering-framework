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
| `check-task-state.sh` | Stop-style adapter: reports unreconciled **in-progress** tasks so the task list is accurate before the session ends. Always exits 0. |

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
  re-emitting its block message until the session is cut. `check-task-state.sh`
  therefore fires only on `- [~]`, and names **three** remedies — the third being
  "write `report.md`, emit your single `RESULT:` line, stop; the task list stays
  Manager-owned".
- **`blocked` must not collapse into `pending` either**, or the next session is
  told to go and finish it.

`load-task-state.sh` reads the same file but re-buckets it against a determinable
lane scope (this lane's worktree path, and optionally `AEF_TASK_ID`). Items that
are not scoped to the lane are emitted under an explicit *out of scope — Manager-owned,
do not act* heading, because `AEF_PROJECT_DIR` / `AEF_STATE_DIR` are inherited
from the Manager and the appended worktree map routinely lists lanes in **other
repositories**. Re-dispatching, re-queuing, or re-ordering a task is stated there
as a Manager-only action; a lane records it and reports.

Legacy `task-state.md` files written before the parked/cancelled sections existed
still parse: sections are keyed by heading, so a missing heading simply yields an
empty bucket.
| `launch-preflight-check.sh` | Parameterizable pre-flight check for a subagent lane: required tools on PATH, worktree exists and is registered, expected branch checked out, HEAD recorded, and the worktree is **not** inside OS temporary space. |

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
