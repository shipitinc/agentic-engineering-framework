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

# The trailing status marker `save-task-state.sh` appends is NOT part of the
# task content, and check-task-state.sh matches scope against the content with
# the marker removed. The same removal is done here so the two adapters cannot
# diverge on where the text ends: leaving the marker on made a task whose
# content ended in the lane path match here but not there.
STATUS_MARKERS = (
    "**(in progress)**",
    "**(blocked — awaiting human)**",
    "**(cancelled)**",
)


def task_content(text):
    for marker in STATUS_MARKERS:
        if text.endswith(marker):
            return text[: -len(marker)].strip()
    return text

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

# --- lane scope ---------------------------------------------------------------
# A task line belongs to this lane only when it names this lane, by worktree path
# or by task id. With no scope signal at all, nothing is in scope.
# Both sides are compared through realpath because `git rev-parse --show-toplevel`
# resolves symlinks (/var -> /private/var on macOS) while a path recorded by the
# Manager may not be; the bare worktree basename is the last-resort signal.
#
# A term matches only on a path-component boundary. Bare substring matching is
# wrong: `.../wt/parking` is a substring of `.../wt/parking-2`, so a sibling
# lane task was bucketed as this lane own and was pulled *out* of the
# "Manager-owned, do not act" bucket - the same contamination class this
# bucketing exists to prevent, reintroduced through the bucketing itself.
#
# A full path is additionally delimited by `/` on both sides, so it can never be
# a suffix of a longer path (`foo/var/tmp/wt/parking`). A bare basename is
# delimited by non-component characters instead, because it normally appears
# *between* separators (`/wt/parking`) yet must never be part of a longer
# component (`parking-2`, `parking2`, `lane-parking`).
#
# A term that starts the text or ends it has no neighbour on that side, so that
# side is a satisfied boundary by definition. This must be tested for rather than
# inferred from a sentinel: `"" in "-_."` is True in Python, so an empty-string
# sentinel for "no neighbour" is classified as a component character and
# `not extends("")` is False - which silently rejected every term anchored at
# offset 0 or at end of text. The realistic `Worktree: <path>` annotation, and a
# task whose content simply *is* the path, ended there - so this adapter filed
# the own work of this lane under "Manager-owned, do not act".
#
# A bare worktree basename is further restricted to path-component position: it
# must be immediately preceded by `/` or `\`. Worktrees are routinely named
# after ordinary English (`lane`, `main`, `review`), and a word-level match
# claimed the Manager task "PartnerHub CI lane" for a worktree called `lane` -
# re-creating the very loop this scoping was fixed for. The basename term exists
# to bridge a differently-spelled path (`/var/wt/parking` vs `/private/var/wt/
# parking`), and in that job it always sits behind a separator. A full path is
# unambiguous and keeps ordinary boundary matching; an `AEF_TASK_ID` is a word,
# not a path component, so it also keeps ordinary boundary matching.
#
# This block is kept byte-identical to the one in check-task-state.sh: a task that
# is "mine" to one adapter and "not mine" to the other is a defect.
# BEGIN lane-scope matcher - byte-identical in every task-state adapter
terms = []
lane = lane_dir.strip().rstrip("/")
if lane:
    terms.append((lane, "path"))
    terms.append((os.path.realpath(lane).rstrip("/"), "path"))
    terms.append((os.path.basename(lane), "basename"))
if lane_task_id.strip():
    terms.append((lane_task_id.strip(), "id"))


def _component_char(ch):
    return ch.isalnum() or ch in "-_."


def _path_char(ch):
    return ch.isalnum() or ch in "-_./\\"


def _is_separator(ch):
    return ch in "/\\"


def _term_matches(text, term, extends, component_only=False):
    if not term:
        return False
    idx = text.find(term)
    while idx != -1:
        end = idx + len(term)
        # No neighbour on that side means no boundary violation on that side.
        # (`before`/`after` are never "" here, so `_component_char("")` can never
        # be mistaken for a component character.)
        ok_before = idx == 0 or not extends(text[idx - 1])
        ok_after = end >= len(text) or not extends(text[end])
        if component_only and (idx == 0 or not _is_separator(text[idx - 1])):
            ok_before = False
        if ok_before and ok_after:
            return True
        idx = text.find(term, idx + 1)
    return False


def in_scope(text):
    for term, kind in terms:
        if kind == "path":
            if _term_matches(text, term, _path_char):
                return True
        elif kind == "basename":
            if _term_matches(text, term, _component_char, True):
                return True
        elif _term_matches(text, term, _component_char):
            return True
    return False
# END lane-scope matcher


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
        elif in_scope(task_content(text)):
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
