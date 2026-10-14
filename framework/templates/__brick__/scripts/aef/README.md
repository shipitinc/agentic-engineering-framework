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
| `save-task-state.sh` | Reads a Devin-shaped `todo_write` hook JSON event from stdin and persists it to `$AEF_STATE_DIR/task-state.md` (`# Pending Tasks` / `# Parked Tasks` / `# Cancelled Tasks` / `# Completed Tasks`), preserving `active-worktrees.md` when present. Task content is folded to a single line, so a newline inside one title cannot forge extra lines of the file. Always exits 0. |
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
contamination the bucketing exists to prevent, reintroduced through it. The full
rules, including the start/end-of-text and bare-basename cases, are in
[How scope is matched](#how-scope-is-matched) below.

Task content is folded to a single line before it is written, because this file
*is* the control structure the other two adapters parse: an unescaped newline in
one title could otherwise forge whole extra lines — including an
`- [~] … **(in progress)**` line that the stop guard would treat as real
in-flight work and drive the lane through its whole escalation window.

Legacy `task-state.md` files written before the parked/cancelled sections existed
still parse: sections are keyed by heading, so a missing heading simply yields an
empty bucket.

### How scope is matched

A task line belongs to a lane when it names that lane — by worktree path or by
`AEF_TASK_ID`. A term matches only when **both** of its edges are satisfied:

| Term | Left edge | Right edge |
|---|---|---|
| full worktree path (and its `realpath` form) | not a path character — *or nothing there, i.e. start of text* | not a path character — *or nothing there, i.e. end of text* |
| bare worktree basename | **must be `/` or `\`** (a path component), or start of text | not a component character, or end of text |
| `AEF_TASK_ID` | not a component character, or start of text | not a component character, or end of text |

So `…/wt/parking` matches `…/wt/parking`, matches `Worktree: …/wt/parking` and
`…/wt/parking/nested`, and never matches `…/wt/parking-2`, `…/wt/parking2`,
`…/wt/parking_old` or the prose `lane-parking`.

A term anchored at the start or the end of the text **matches**: there is no
adjacent character there, so there is no boundary to violate. That case is
handled by testing for the missing neighbour, never by passing an empty string —
in Python `"" in "-_."` is `True`, so an empty-string sentinel is classified as a
component character and every term at either edge is silently rejected. Getting
this wrong hid the lane's own work from both adapters.

The **bare basename is matched only in path-component position**. Worktrees are
routinely named after ordinary English (`lane`, `main`, `review`), and a
word-level match claims the Manager task `PartnerHub CI lane` for a worktree
called `lane` — the cross-lane contamination the bucketing exists to prevent,
reintroduced through it. The basename term exists to bridge `/var/wt/parking`
against `/private/var/wt/parking`, and in that job it always sits behind a
separator.

The rule is duplicated into both adapters because each must stand alone as a
hook entry point, so the block between its `BEGIN`/`END lane-scope matcher`
markers is asserted byte-identical, and a shared corpus of realistic and
adversarial task lines is run through **both** adapters asserting they classify
every line the same way. `load-task-state.sh` also strips the trailing status
marker before matching, because `check-task-state.sh` matches the task *content*
with that marker removed.

## Why the stop guard cannot deadlock

`check-task-state.sh` blocks a stop, so a blocked agent needs a remedy it can
legally take. On its own it had none: the state file is Manager-owned and
inherited, a lane may not edit it, and a human-gated item is `in_progress` — so
the guard re-prompted byte-for-byte identically until the session was cut
(GitHub issue #7). Three properties make it both non-toothless and terminal:

1. **Only this lane's own in-progress tasks can block.** An item naming neither
   this lane's worktree nor its `AEF_TASK_ID` belongs to the Manager or to
   another lane, and reconciling it is what produced the loop.
2. **A parked item never blocks** — whether it got there via a host status or via
   content-derived parking.
3. **Identical repeats escalate, then yield.** A lane-scoped, session-scoped,
   signed ledger under `$AEF_STATE_DIR/aef-task-guard` records what was last
   blocked on. Each repeat emits materially different text; after
   `AEF_GUARD_MAX_BLOCKS` (default 3) the guard emits a final **advisory** with
   no `decision: block`, so the session can end. Any change to the in-progress
   set resets the count, so genuine mid-flight work is always re-asserted at full
   strength.

Result: for an unchanging state file the emission sequence is strictly changing
and then non-blocking, so no sequence of legal lane actions — including none at
all — produces unbounded repeated identical blocks.

### The convergence ledger

| | |
|---|---|
| Location | `$AEF_GUARD_STATE_DIR`, default `$AEF_STATE_DIR/aef-task-guard` |
| Key | `(lane worktree, state file, session)` |
| Content | `<magic> <in-progress fingerprint> <count> <session> <HMAC-SHA256>` |
| Key material | `guard.key` in the same directory, `0600`, minted on first use |

*Why the Manager state directory.* The rule "a lane must not mutate Manager-owned
task state" binds the **lane agent**, not a **host hook**. `check-task-state.sh`
is Manager-side infrastructure invoked by the host — the lane never reads or
writes it and is never told to — so writing convergence state under
`$AEF_STATE_DIR` is legitimate and is not a worktree-isolation or
`PROHIBITED_PATHS` violation. The same reasoning settles *where inside* the
project: the project state directory is deterministic per project (two projects
never share an escalation count), is writable by construction (the hook has just
read `task-state.md` from it), and is not world-predictable or shared between
users — none of which a fixed `${TMPDIR:-/tmp}/aef-task-guard` was.

*Why session-scoped.* A re-dispatched lane must not inherit the previous
session's yield. The session is `AEF_GUARD_SESSION_ID` if set, else
`AEF_TASK_ID` (a re-dispatch is a new dispatch id), else `shared`. With `shared`
the guard still converges per (lane, state file) but a re-dispatch of the
*identical* unfinished task inherits the previous session's yield; that is
weaker than the other two and is the reason a host that can identify its own
session should set `AEF_GUARD_SESSION_ID`. `$PPID` is deliberately **not** used:
a host that runs hooks through a transient `sh -c` would mint a fresh id per
invocation, which would pin the emission at 1 and reproduce the identical-block
loop this design exists to prevent.

*Why signed.* Anyone who can write the ledger directory must not be able to
disable the guard with a single file. The count is covered by an HMAC keyed on a
`0600` file beside it, so a pre-seeded or garbled record is ignored and the guard
restarts at full strength, saying so in the emitted note. This raises the bar
from "write one file" to "write a file and read a `0600` key in a project-private
directory"; it is not a defence against an attacker who already has write access
to the project's state directory.

*Failure is always safe.* If the ledger location is unwritable for any reason,
the guard **does not block at all** — it emits a non-blocking advisory carrying
the in-progress findings and a visible note saying why. This is the invariant
that makes the original defect unrepresentable: a guard that cannot record its
repetition state could otherwise only ever repeat one identical block forever,
which is issue #7 through a different door. The diagnostic note is appended on
**every** emission path, including the first one a stuck lane sees.

## Wiring

Hook wiring is **product-side**, and these adapters are written for the
**Devin hook family** in particular: the stdin event shape (`tool_input.todos`,
`hookSpecificOutput`, `decision: block`) and the default state directory
(`.devin/`) are Devin's. They are reference implementations — a different host
needs its event parsing adapted to its own hook payloads. A host with no hook
facility loses nothing: the framework's durability guarantees come from the
on-disk dispatch state, not from these scripts.

### Environment overrides

| Variable | Used by | Meaning |
|---|---|---|
| `AEF_PROJECT_DIR` / `DEVIN_PROJECT_DIR` | all three | Project root; `AEF_STATE_DIR` defaults to `$AEF_PROJECT_DIR/.devin`. |
| `AEF_STATE_DIR` | all three | Where `task-state.md`, `active-worktrees.md` and the guard ledger live. |
| `AEF_LANE_WORKTREE` | `check`, `load` | The worktree that scopes this lane. Defaults to `git rev-parse --show-toplevel`, **never** to `AEF_PROJECT_DIR`, which every lane inherits. |
| `AEF_TASK_ID` | `check`, `load` | An additional scope term, and — when `AEF_GUARD_SESSION_ID` is unset — the guard ledger's session key. |
| `AEF_GUARD_STATE_DIR` | `check` | Guard ledger directory. Default `$AEF_STATE_DIR/aef-task-guard`. |
| `AEF_GUARD_SESSION_ID` | `check` | Session key for the ledger. Default: `AEF_TASK_ID`, else `shared`. |
| `AEF_GUARD_MAX_BLOCKS` | `check` | Blocking reminders before the guard yields. Default 3, floored at 1; a non-numeric value falls back to 3. |

Run any script with `sh scripts/aef/<name>.sh` — no executable bit or build
step is required.

Run metrics with `python3 scripts/aef/task-metrics.py --help`; the `sh` invocation above applies only to `.sh` adapters.
