#!/bin/sh
# save-task-state.sh — OPTIONAL host adapter: persist the agent's task list.
#
# Reads a `todo_write`-style hook JSON event from stdin and writes
# `$AEF_STATE_DIR/task-state.md` (default `.devin/`) with `# Pending Tasks` /
# `# Parked Tasks` / `# Cancelled Tasks` / `# Completed Tasks` sections, so
# in-flight work survives a crash or session restart. If
# `$AEF_STATE_DIR/active-worktrees.md` exists its contents are appended so the
# worktree mapping survives alongside the task list.
#
# Status mapping. Every host status that can mean "a human must act" or
# "this will never happen" gets its OWN marker, because collapsing it into
# `pending` loses the distinction on the round-trip and hands the next session
# a task it must neither resume nor re-dispatch:
#
#   completed              -> `- [x] <content>`
#   in_progress            -> `- [~] <content> **(in progress)**`
#   pending (and unknown)  -> `- [ ] <content>`
#   blocked / parked / ... -> `- [!] <content> **(blocked — awaiting human)**`
#   cancelled / canceled   -> `- [-] <content> **(cancelled)**`
#
# Task content is folded to a single line before it is written: this file IS the
# control structure the other two adapters parse, so a newline inside one task
# title would forge arbitrary lines - including an in-progress task line - and a
# single unescaped title could then drive a lane through its whole stop-guard
# escalation window.
#
# A declared human gate in the task CONTENT is also honoured for `in_progress`
# items, because the canonical `todo_write` vocabulary is
# `pending | in_progress | completed` and has no "parked" status at all: a lane
# holding an item gated on a human has nothing to report it with except
# `in_progress`, which is persisted as `- [~]` and trips the stop guard on
# every stop attempt. Deriving "parked" from content removes that dependency on
# a host status vocabulary the framework does not control, detect or require.
#
# This is a reference adapter, not framework policy: wiring it to a host hook
# (e.g. `.devin/hooks`) is product-side. It ALWAYS exits 0 — a hook must never
# block the tool call it observes.

set -u

PROJECT_DIR="${AEF_PROJECT_DIR:-${DEVIN_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}}"
STATE_DIR="${AEF_STATE_DIR:-$PROJECT_DIR/.devin}"
STATE_FILE="$STATE_DIR/task-state.md"
WORKTREE_FILE="$STATE_DIR/active-worktrees.md"

INPUT=$(cat)

if ! command -v python3 >/dev/null 2>&1; then
  # No parser available — degrade to a no-op rather than block the tool.
  exit 0
fi

TODO_MD=$(printf '%s' "$INPUT" | python3 -c '
import sys, json, datetime

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)

todos = data.get("tool_input", {}).get("todos", [])
if not todos:
    sys.exit(0)

now = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")

# A task parked on a human is a legal terminal state for a lane. It must never
# be written as `- [~] **(in progress)**` (the stop-guard fires on that and a
# lane has no legal remedy) nor as `- [ ]` (the session-start adapter then
# tells the next session to go and finish it). Hosts spell this several ways.
PARKED = {
    "blocked", "parked", "on_hold", "on-hold", "onhold", "onhold_human",
    "waiting_for_human", "waiting-on-human", "awaiting_human",
    "needs_human", "needs-human", "human_blocked", "human-blocked",
    "blocked_on_human", "blocked-on-human",
}
# A cancelled task will never be resumed. Writing it as `- [ ]` invents
# outstanding work that no session can ever discharge.
CANCELLED = {
    "cancelled", "canceled", "dropped", "wontfix", "wont_fix", "not-doing",
    "superseded", "obsolete",
}

# An `in_progress` item whose own text declares a human gate is not in-flight
# agent work - it is parked. Writing it as `- [~]` is what made the stop guard
# re-prompt forever (GitHub issue #7): the lane could not finish the item, and
# the task list is Manager-owned so it could not legally move it either. Plain
# substrings, matched case-insensitively; deliberately narrow, because a false
# positive silently hides real work from the guard.
HUMAN_GATE_MARKERS = (
    "await human", "await a human", "await the human",
    "awaiting human", "awaiting a human", "awaiting the human",
    "await human decision", "awaiting human decision", "await a human decision",
    "awaiting a human decision", "awaiting the human decision",
    "awaiting decision", "await decision",
    "wait for human", "wait on human", "wait for a human",
    "waiting for human", "waiting on human", "waiting for a human",
    "blocked on human", "blocked on a human", "blocked-on-human",
    "need human", "needs human", "need a human", "needs a human", "needs the human",
    "human-gated", "human blocked", "human-blocked", "human sign-off",
    "parked on human", "parked on a human",
    "[parked]", "[blocked]",
)


def is_parked_by_content(content):
    lowered = str(content).lower()
    return any(marker in lowered for marker in HUMAN_GATE_MARKERS)


def one_line(content):
    # Task content is written into ONE markdown line. A newline inside it would
    # forge whole extra lines - including a `- [~] ... **(in progress)**` line
    # that the stop guard then treats as real in-flight work and load buckets as
    # a real task. Folding line breaks (and any other control character) to a
    # space makes the structure of the file unforgeable from task content,
    # without altering any ordinary title.
    folded = "".join(
        " " if (ch in "\r\n\t\v\f" or ord(ch) < 0x20) else ch for ch in str(content)
    )
    return folded.strip()


def is_state(status, names, prefixes):
    status = status.strip().lower().replace(" ", "_")
    if status in names:
        return True
    return any(status.startswith(prefix) for prefix in prefixes)


pending, parked, cancelled, completed = [], [], [], []
for t in todos:
    status = str(t.get("status", "pending"))
    # FOLDED HERE, ONCE, so every section below is structurally unforgeable.
    content = one_line(t.get("content", ""))
    if status.strip().lower() == "completed":
        completed.append(content)
    elif is_state(status, PARKED, ("blocked", "parked", "waiting_for_human", "needs_human")):
        parked.append(f"- [!] {content} **(blocked — awaiting human)**")
    elif is_state(status, CANCELLED, ("cancelled", "canceled", "wont_fix", "wontfix")):
        cancelled.append(f"- [-] {content} **(cancelled)**")
    elif status.strip().lower() == "in_progress":
        if is_parked_by_content(content):
            parked.append(f"- [!] {content} **(blocked — awaiting human)**")
        else:
            pending.append(f"- [~] {content} **(in progress)**")
    else:
        pending.append(f"- [ ] {content}")

lines = [
    "# Task State",
    "",
    f"_Last updated: {now}_",
    "",
    "# Pending Tasks",
    "",
]
lines.extend(pending or ["_(none)_"])
lines.extend(["", "# Parked Tasks", ""])
lines.extend(parked or ["_(none)_"])
lines.extend(["", "# Cancelled Tasks", ""])
lines.extend(cancelled or ["_(none)_"])
lines.extend(["", "# Completed Tasks", ""])
lines.extend(f"- [x] {c}" for c in completed)
lines.append("")
print("\n".join(lines))
' 2>/dev/null || true)

if [ -n "$TODO_MD" ]; then
  mkdir -p "$(dirname "$STATE_FILE")"
  if [ -f "$WORKTREE_FILE" ]; then
    printf '%s\n\n%s\n' "$TODO_MD" "$(cat "$WORKTREE_FILE")" > "$STATE_FILE"
  else
    printf '%s\n' "$TODO_MD" > "$STATE_FILE"
  fi
fi

exit 0
