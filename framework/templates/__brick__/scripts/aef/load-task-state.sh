#!/bin/sh
# load-task-state.sh — OPTIONAL host adapter: restore persisted task state.
#
# SessionStart / post-compaction adapter: reads `$AEF_STATE_DIR/task-state.md` (default `.devin/`) and, when
# in-flight work is present, emits a host hook event carrying the saved state so
# the agent can pick up its own lane after a crash or compaction. Always exits 0
# — advisory only.
#
# Lane scoping. The state file is written by the **Manager** and is routinely
# read by every lane: `AEF_PROJECT_DIR` / `AEF_STATE_DIR` are inherited, and
# `active-worktrees.md` (appended to the same file) lists worktrees across
# repositories. Injected verbatim, it told every lane to "resume that task
# first" and "re-dispatch it" — i.e. instructed subagents to take over other
# lanes, including other products. So this adapter now re-buckets the state
# against a determinable lane scope (this lane worktree path, and optionally
# `AEF_TASK_ID`) and states plainly that anything not in scope belongs to the
# Manager. Absence of scope information therefore degrades to "do not act",
# never to "assume it is yours".
#
# Backward compatible: a legacy state file written before parked/cancelled
# sections existed still parses (blocks are keyed by heading, missing headings
# simply yield no block).

set -u

PROJECT_DIR="${AEF_PROJECT_DIR:-${DEVIN_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}}"
STATE_DIR="${AEF_STATE_DIR:-$PROJECT_DIR/.devin}"
STATE_FILE="$STATE_DIR/task-state.md"

# The lane scope signal is the worktree this session is actually running in. It
# is deliberately NOT derived from AEF_PROJECT_DIR: that variable names the
# Manager project and is inherited by every lane, so it cannot scope anything.
LANE_DIR="${AEF_LANE_WORKTREE:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}"

[ -f "$STATE_FILE" ] || exit 0

CONTENT=$(cat "$STATE_FILE")

# Nothing in flight? Stay silent.
if ! printf '%s' "$CONTENT" | grep -qE '\[~\]|\[ \]|\[!\]|WT_MAP_START'; then
  exit 0
fi

if command -v python3 >/dev/null 2>&1; then
  printf '%s' "$CONTENT" | python3 -c '
import json, os, re, sys

state_file = sys.argv[1]
project_dir = sys.argv[2]
lane_dir = sys.argv[3]
lane_task_id = os.environ.get("AEF_TASK_ID", "").strip()

content = sys.stdin.read()

HEADING = re.compile(r"^#\s+(.*)$")
TASK_LINE = re.compile(r"^-\s*\[(.)\]\s*(.*)$")

KNOWN = {
    "pending tasks": "open",
    "parked tasks": "parked",
    "cancelled tasks": "cancelled",
    "completed tasks": "completed",
    "worktree map": "map",
}

# save-task-state.sh appends active-worktrees.md with a marker but no heading,
# so the marker - not just `# ` - starts a block. Content before the first block
# is the document preamble ("# Task State", the timestamp) and is dropped.
blocks = []
heading = None
body = []
for raw in content.splitlines():
    match = HEADING.match(raw)
    if raw.startswith("WT_MAP_START"):
        blocks.append((heading, body))
        heading = "worktree map"
        body = [raw[len("WT_MAP_START"):].strip()]
    elif match:
        blocks.append((heading, body))
        heading = match.group(1).strip()
        body = []
    else:
        body.append(raw)
blocks.append((heading, body))

# A task line belongs to this lane only when it names this lane, by worktree
# path or by task id. With no scope signal at all, nothing is in scope.
# Both sides are compared through realpath because `git rev-parse --show-toplevel`
# resolves symlinks (/var -> /private/var on macOS) while a path recorded by the
# Manager may not be; the bare worktree basename is the last-resort signal.
terms = []
for value in (lane_dir.strip(), lane_task_id):
    if not value:
        continue
    terms.append(value)
    terms.append(os.path.realpath(value))
if lane_dir.strip():
    terms.append(os.path.basename(lane_dir.rstrip("/")))


def in_scope(text):
    return bool(terms) and any(term and term in text for term in terms)


mine, theirs, closed, other = [], [], [], []
# Everything ahead of the first modelled section is document preamble.
started = False
for head, lines in blocks:
    if head is None:
        continue
    kind = KNOWN.get(head.lower(), "other")
    if kind != "other":
        started = True
    elif not started:
        continue
    for raw in lines:
        stripped = raw.strip()
        if not stripped:
            continue
        if kind in ("map", "other"):
            # An appended worktree map, or a heading this adapter does not
            # model. Reference material, never a task to act on.
            other.append(stripped)
            continue
        match = TASK_LINE.match(stripped)
        text = stripped if match is None else match.group(2)
        if kind == "completed":
            closed.append(stripped)
        elif in_scope(text):
            mine.append(stripped)
        else:
            theirs.append(stripped)


def block(title, items, empty):
    body = "\n".join(items) if items else empty
    return "#### " + title + "\n\n" + body


context = "\n".join([
    "## Task Recovery - Manager-owned state (read-only for a lane)",
    "",
    "The block below is the **Manager** task state persisted from a previous session",
    "(possibly due to a crash or compaction). It is the Managers single source of",
    "lifecycle truth and it may list tasks and worktrees for lanes you were NOT",
    "dispatched, including lanes in other repositories.",
    "",
    "- This lane: worktree `" + lane_dir + "`" + (", TASK_ID `" + lane_task_id + "`" if lane_task_id else ""),
    "- State file read: `" + state_file + "` (project dir `" + project_dir + "`)",
    "",
    block("Scoped to THIS lane", mine,
          "_No task in this file is scoped to your dispatch. Treat the whole file as Manager-owned context._"),
    "",
    block("OUT OF SCOPE - Manager-owned, do not act", theirs, "_None._"),
    "",
    block("Manager worktree map - reference only, do not modify", other, "_None._"),
    "",
    block("Closed work (history, do not redo)", closed, "_None._"),
    "",
    "### Recovery rules",
    "",
    "1. Your work item is exactly the mandatory header (TASK_ID, OWNED_PATHS, ACCEPTANCE_CRITERIA) of your own dispatch prompt. Every task above that is not scoped to your lane belongs to the Manager: ignore it, and if it blocks you record it under **Unresolved issues** in your report rather than acting on it.",
    "2. Never re-dispatch, re-queue, revive, or re-order a task - not your own, and not anyone elses. Creating and revoking a dispatch is a Manager-only action. A lane that finds work unfinished has evidence to report, not a dispatch to create.",
    "3. A task marked **blocked - awaiting human** is parked on a Human Decision. That is a legal terminal state, not your unfinished work: leave it untouched and do not try to unblock it.",
    "4. A task marked **cancelled** will never be resumed. Do not pick it up.",
    "5. Do not re-do work in a worktree that already has commits. You may READ a listed worktree (`git -C <path> status --short`, `git -C <path> log --oneline <base>..<branch>`) to describe it in your report, but do not modify it.",
    "6. Do not modify this state file. It is Manager-owned; only the Manager writes it.",
    "7. Manager-only reference: before launching ANY new lane the Manager runs scripts/aef/launch-preflight-check.sh to verify worktree isolation and required tooling.",
])

print(json.dumps({
    "hookSpecificOutput": {
        "hookEventName": "SessionStart",
        "additionalContext": context,
    }
}))
' "$STATE_FILE" "$PROJECT_DIR" "$LANE_DIR"
else
  printf '%s\n' "$CONTENT"
fi

exit 0