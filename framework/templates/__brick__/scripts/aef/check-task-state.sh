#!/bin/sh
# check-task-state.sh — OPTIONAL host adapter: report persisted task state.
#
# Stop-style adapter: inspects `$AEF_STATE_DIR/task-state.md` (default `.devin/`) and, when this
# lane still has in-progress work of its own, emits a hook event that asks the agent to reconcile
# the task list before stopping, so a crash cannot silently lose in-flight work.
# Always exits 0 — advisory only.
#
# ## Why this guard is scope-aware and self-limiting
#
# A stop guard that blocks is only sound if the blocked agent has a remedy it can
# legally take. This one has none by default, and that is the whole of GitHub
# issue #7:
#
#   * `$AEF_STATE_DIR/task-state.md` is written by the **Manager** and inherited by
#     every lane; a lane may not advance lifecycle state or edit that file, and
#   * the canonical `todo_write` status vocabulary is `pending | in_progress |
#     completed` — there is no `blocked` — so a human-gated item is reported as
#     `in_progress`, persisted as `- [~] … **(in progress)**`, and re-prompted on
#     every single stop attempt, byte for byte, until the session is cut.
#
# Adding a third remedy to the message cannot fix that, because every remedy
# available to a lane leaves the predicate the guard reads unchanged. Three
# properties together make it both useful and terminal:
#
#   1. **Only this lane's own in-progress tasks can block.** An item that names
#      neither this lane's worktree nor its `AEF_TASK_ID` is Manager-owned or
#      another lane's; reconciling it is precisely what produced the loop. The
#      scope rule is the one `load-task-state.sh` uses — component-boundary
#      matched, so `…/wt/parking` never matches `…/wt/parking-2`.
#   2. **A parked item never blocks.** `- [!] … **(blocked — awaiting human)**` is
#      a legal terminal state, and so is an `in_progress` item whose content
#      declares a human gate (`save-task-state.sh` persists the latter as parked
#      precisely because the host status vocabulary has no "parked").
#   3. **Identical repeats escalate, then yield.** A lane-scoped ledger records
#      what was last blocked on. Each repeat emits materially different text, and
#      after `AEF_GUARD_MAX_BLOCKS` repeats the guard stops blocking and emits a
#      final advisory instead. Any change to the in-progress set resets the
#      count, so genuine mid-flight work is always re-asserted at full strength.
#
# Convergence: for an unchanging state file the sequence is strictly changing and
# then non-blocking, so no sequence of legal lane actions — including none at
# all — yields unbounded repeated identical blocks.

set -u

PROJECT_DIR="${AEF_PROJECT_DIR:-${DEVIN_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}}"
STATE_DIR="${AEF_STATE_DIR:-$PROJECT_DIR/.devin}"
STATE_FILE="$STATE_DIR/task-state.md"

# The lane scope signal is the worktree this session runs in, deliberately NOT
# AEF_PROJECT_DIR: that names the Manager project and is inherited by every
# lane, so it cannot scope anything.
LANE_DIR="${AEF_LANE_WORKTREE:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}"

# The repetition ledger is lane-scoped scratch state. It is deliberately kept out
# of the repository *and* out of the Manager-owned state directory: a guard must
# never mutate Manager state, and an untracked file in a product repo would be
# noise in `git status`. Override with AEF_GUARD_STATE_DIR.
GUARD_DIR="${AEF_GUARD_STATE_DIR:-${TMPDIR:-/tmp}/aef-task-guard}"
MAX_BLOCKS="${AEF_GUARD_MAX_BLOCKS:-3}"

[ -f "$STATE_FILE" ] || exit 0

if ! command -v python3 >/dev/null 2>&1; then
  # No parser available — degrade to advisory text on stderr rather than block.
  IN_PROGRESS=$(grep -E '\[~\].*in progress' "$STATE_FILE" 2>/dev/null | sed 's/\*\*(in progress)\*\*//' | sed 's/^- \[~\] //')
  if [ -n "$IN_PROGRESS" ]; then
    echo "TASK-STATE ADVISORY (not blocking; this adapter never blocks a stop without python3):" >&2
    printf '%s\n' "$IN_PROGRESS" >&2
  fi
  exit 0
fi

python3 -c '
import hashlib
import json
import os
import re
import sys

state_file = sys.argv[1]
lane_dir = sys.argv[2]
guard_dir = sys.argv[3]
max_blocks_raw = sys.argv[4]
lane_task_id = os.environ.get("AEF_TASK_ID", "").strip()

try:
    max_blocks = max(1, int(max_blocks_raw))
except Exception:
    max_blocks = 3

try:
    with open(state_file, encoding="utf-8", errors="replace") as handle:
        content = handle.read()
except Exception:
    sys.exit(0)

# --- lane scope ---------------------------------------------------------------
# Identical rule to load-task-state.sh, and for the same reason: a task that is
# "mine" to one adapter and "not mine" to the other is a defect.
#
# A term matches only on a path-component boundary. Bare substring matching is
# wrong: `.../wt/parking` is a substring of `.../wt/parking-2`, so a sibling
# lane task was classified as this lane own and pulled out of the
# "Manager-owned, do not act" bucket.
#
# A full path is additionally delimited by `/` on both sides, so it can never be
# a suffix of a longer path (`foo/var/tmp/wt/parking`). A bare basename is
# delimited by non-component characters instead, because it normally appears
# *between* separators (`/wt/parking`) yet must never be part of a longer
# component (`parking-2`, `parking2`, `lane-parking`).
terms = []
lane = lane_dir.strip().rstrip("/")
if lane:
    terms.append((lane, "path"))
    terms.append((os.path.realpath(lane).rstrip("/"), "path"))
    terms.append((os.path.basename(lane), "name"))
if lane_task_id.strip():
    terms.append((lane_task_id.strip(), "name"))


def _component_char(ch):
    return ch.isalnum() or ch in "-_."


def _path_char(ch):
    return ch.isalnum() or ch in "-_./\\"


def _term_matches(text, term, extends):
    if not term:
        return False
    idx = text.find(term)
    while idx != -1:
        end = idx + len(term)
        before = text[idx - 1] if idx > 0 else ""
        after = text[end] if end < len(text) else ""
        if not extends(before) and not extends(after):
            return True
        idx = text.find(term, idx + 1)
    return False


def in_scope(text):
    for term, kind in terms:
        boundary = _path_char if kind == "path" else _component_char
        if _term_matches(text, term, boundary):
            return True
    return False


IN_PROGRESS = re.compile(r"^-\s*\[~\]\s*(.+?)\s*\*\*\(in progress\)\*\*\s*$")

mine, others = [], []
for raw in content.splitlines():
    match = IN_PROGRESS.match(raw.strip())
    if match is None:
        continue
    text = match.group(1).strip()
    if in_scope(text):
        mine.append(text)
    else:
        others.append(text)

# Nothing in this lane scope is in flight. In-progress items that belong to the
# Manager or to another lane are surfaced at session start by
# load-task-state.sh; blocking on them here is exactly the deadlock.
if not mine:
    sys.exit(0)

fingerprint = hashlib.sha256("\n".join(sorted(mine)).encode("utf-8")).hexdigest()[:16]
ledger = os.path.join(
    guard_dir, "lane-" + hashlib.sha256((lane + "\0" + state_file).encode("utf-8")).hexdigest()[:16]
)

emission = 1
try:
    with open(ledger, encoding="utf-8") as handle:
        parts = handle.read().split()
    if len(parts) == 2 and parts[0] == fingerprint:
        emission = int(parts[1]) + 1
except Exception:
    emission = 1

ledger_note = ""
try:
    os.makedirs(guard_dir, exist_ok=True)
    with open(ledger, "w", encoding="utf-8") as handle:
        handle.write(fingerprint + " " + str(emission) + "\n")
except Exception:
    ledger_note = (
        "\nNote: this guard cannot record its repetition state "
        "(no writable " + guard_dir + "), so it cannot self-limit. "
        "That is a host configuration defect; set AEF_GUARD_STATE_DIR."
    )

listing = "\n".join("- " + item for item in mine)
count = str(len(mine))
foreign = ""
if others:
    foreign = (
        "\n\n" + str(len(others)) + " further in-progress item(s) in this file are NOT scoped to this "
        "lane; they belong to the Manager or to another lane, so this guard does not block on them. "
        "They are listed at session start by load-task-state.sh."
    )

if emission > max_blocks:
    # Yield. No `decision` key, so the host does not block and the lane can end
    # its turn with the unfinished work named in its report.
    print(json.dumps({
        "reason": (
            "TASK-STATE ADVISORY (this guard is no longer blocking).\n\n"
            "Stop reminder " + str(emission - 1) + " of " + str(max_blocks) + " already asked you about these "
            "in-progress task(s) scoped to THIS lane, and they are unchanged:\n"
            + listing + foreign + "\n\n"
            "This guard will not block again for this unchanged set, so the session can end. If any of these "
            "is still agent-doable, finish it and update the task list. If it is not, it must appear under "
            "**Unresolved issues** in your report.md so the Manager can dispatch a follow-up - an in-progress "
            "task that no agent will ever finish is exactly what this guard exists to expose." + ledger_note
        ),
    }))
    sys.exit(0)

if emission == 1:
    reason = (
        "You have in-progress task(s) scoped to THIS lane that have not been completed:\n"
        + listing + foreign + "\n\n"
        "This guard blocks only on work scoped to your own lane (worktree `" + lane + "`"
        + (", task " + lane_task_id if lane_task_id else "") + ")."
        " In-progress items belonging to the Manager or to another lane are never your block.\n\n"
        "Before stopping, either:\n"
        "1. Complete the task and update the task list, or\n"
        "2. Update the task list to reflect the current state so it can be resumed after a crash, or\n"
        "3. If you cannot finish these tasks (for example they are parked on a human decision), do NOT edit "
        "the task list at all - it is Manager-owned and only the Manager may advance lifecycle state. Your "
        "terminal state is report.md on disk plus exactly one RESULT: line: write the report, name the "
        "unfinished items under Unresolved issues, emit the RESULT: line and stop.\n\n"
        "This ensures no work is lost if the session crashes."
    )
elif emission == 2:
    reason = (
        "Stop reminder 2 of " + str(max_blocks) + " - these in-progress task(s) scoped to THIS lane are "
        "byte-for-byte unchanged since the previous reminder:\n"
        + listing + foreign + "\n\n"
        "A further identical reminder would be a loop, so this message differs from the last one. Either:\n"
        "1. Complete the work and update the task list, or\n"
        "2. If you cannot finish it, that is a legitimate terminal state: do NOT edit the task list, name the "
        "item under **Unresolved issues** in your report.md together with why it is unfinished, then emit your "
        "single RESULT: line." + ledger_note
    )
else:
    reason = (
        "Final blocking stop reminder - these in-progress task(s) scoped to THIS lane are still unreconciled:\n"
        + listing + foreign + "\n\n"
        "If you can finish them, do so and update the task list. If you cannot, leave the task list exactly as "
        "it is, name them under **Unresolved issues** in your report.md with why they are unfinished, and emit "
        "your single RESULT: line. The next reminder for this unchanged set is advisory only, so the session "
        "can then end." + ledger_note
    )

print(json.dumps({"decision": "block", "reason": reason}))
' "$STATE_FILE" "$LANE_DIR" "$GUARD_DIR" "$MAX_BLOCKS"

exit 0
