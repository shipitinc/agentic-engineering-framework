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
#      matched, so `…/wt/parking` never matches `…/wt/parking-2` but always
#      matches `…/wt/parking` itself, including at the very start or end of the
#      task text.
#   2. **A parked item never blocks.** `- [!] … **(blocked — awaiting human)**` is
#      a legal terminal state, and so is an `in_progress` item whose content
#      declares a human gate (`save-task-state.sh` persists the latter as parked
#      precisely because the host status vocabulary has no "parked").
#   3. **Identical repeats escalate, then yield.** A lane- and session-scoped
#      ledger records what was last blocked on. Each repeat emits materially
#      different text, and after `AEF_GUARD_MAX_BLOCKS` repeats the guard stops
#      blocking and emits a final advisory instead. Any change to the
#      in-progress set resets the count, so genuine mid-flight work is always
#      re-asserted at full strength.
#
# Convergence: for an unchanging state file the sequence is strictly changing and
# then non-blocking, so no sequence of legal lane actions — including none at
# all — yields unbounded repeated identical blocks. Crucially, **convergence is
# never delegated to the guard's ability to write**: if the ledger cannot be
# written the guard degrades to a non-blocking advisory that says so, instead of
# repeating an identical block forever.

set -u

PROJECT_DIR="${AEF_PROJECT_DIR:-${DEVIN_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}}"
STATE_DIR="${AEF_STATE_DIR:-$PROJECT_DIR/.devin}"
STATE_FILE="$STATE_DIR/task-state.md"

# The lane scope signal is the worktree this session runs in, deliberately NOT
# AEF_PROJECT_DIR: that names the Manager project and is inherited by every
# lane, so it cannot scope anything.
LANE_DIR="${AEF_LANE_WORKTREE:-$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")}"

# --- the convergence ledger --------------------------------------------------
# HUMAN DECISION (approved): the ledger lives under the **Manager state
# directory**, written **hook-side**.
#
# The rule "a lane must not mutate Manager-owned task state" binds the *lane
# agent*, not a *host hook*. This script is Manager-side infrastructure invoked by
# the host; the lane never reads it, never writes it, and is never told to. So
# writing convergence state under STATE_DIR is legitimate and is NOT a
# worktree-isolation or PROHIBITED_PATHS contract violation. The previous
# rationale for `${TMPDIR:-/tmp}/aef-task-guard` ("kept out of the repository
# *and* the Manager state directory") was a misreading of that rule.
#
# That same reasoning also settles *where inside* the project it belongs: the
# project state directory is deterministic per project (two projects can never
# share an escalation count), is writable by construction (this script has just
# read task-state.md from it), and is not world-predictable or shared between
# users — all three of which the fixed, world-shared `${TMPDIR:-/tmp}` path was
# not. AEF_GUARD_STATE_DIR still overrides it (tests, hosts that prefer another
# location).
GUARD_DIR="${AEF_GUARD_STATE_DIR:-$STATE_DIR/aef-task-guard}"
MAX_BLOCKS="${AEF_GUARD_MAX_BLOCKS:-3}"

# Session identity, so a new session starts at full strength instead of
# inheriting a previous session's yield, while repeats inside one session still
# escalate. Resolution order:
#
#   1. `AEF_GUARD_SESSION_ID` — a host that knows its own session identity sets
#      it. This is the only value that is a true per-session id.
#   2. `AEF_TASK_ID` — a re-dispatch is a new dispatch id, and a new dispatch
#      must never inherit suppression from the dispatch it replaced.
#   3. `"shared"` — neither is available. The guard then converges per (lane,
#      state file), so a re-dispatch of the identical unfinished task inherits
#      the previous session's yield. That is weaker than (1) and (2) but strictly
#      bounded: a yield is not a deadlock, and it is documented in README.md.
#
# Deliberately *not* used: `$PPID`. A host that runs hooks through a transient
# `sh -c` would hand out a fresh id on every invocation, which would pin the
# emission at 1 and reproduce the identical-block loop this guard exists to
# avoid.
GUARD_SESSION="${AEF_GUARD_SESSION_ID:-${AEF_TASK_ID:-shared}}"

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
import hmac
import json
import os
import re
import sys

state_file = sys.argv[1]
lane_dir = sys.argv[2]
guard_dir = sys.argv[3]
max_blocks_raw = sys.argv[4]
session = sys.argv[5].strip() or "shared"
lane_task_id = os.environ.get("AEF_TASK_ID", "").strip()

RECORD_MAGIC = "AEFGUARD2"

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
#
# A term that starts the text or ends it has no neighbour on that side, so that
# side is a satisfied boundary by definition. This must be tested for rather than
# inferred from a sentinel: `"" in "-_."` is True in Python, so an empty-string
# sentinel for "no neighbour" is classified as a component character and
# `not extends("")` is False - which silently rejected every term anchored at
# offset 0 or at end of text, i.e. the realistic `Worktree: <path>` annotation
# and a task whose content simply *is* the path. Those are exactly the own tasks
# of this lane.
#
# A bare worktree basename is further restricted to path-component position: it
# must be immediately preceded by `/` or `\`. Worktrees are routinely named
# after ordinary English (`lane`, `main`, `review`), and a word-level match
# claimed the Manager task "PartnerHub CI lane" for a worktree called `lane` -
# re-creating the very loop this guard was fixed for. The basename term exists to
# bridge a differently-spelled path (`/var/wt/parking` vs `/private/var/wt/
# parking`), and in that job it always sits behind a separator. A full path is
# unambiguous and keeps ordinary boundary matching; an `AEF_TASK_ID` is a word,
# not a path component, so it also keeps ordinary boundary matching.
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

listing = "\n".join("- " + item for item in mine)
foreign = ""
if others:
    foreign = (
        "\n\n" + str(len(others)) + " further in-progress item(s) in this file are NOT scoped to this "
        "lane; they belong to the Manager or to another lane, so this guard does not block on them. "
        "They are listed at session start by load-task-state.sh."
    )

fingerprint = hashlib.sha256("\n".join(sorted(mine)).encode("utf-8")).hexdigest()[:16]
session_hex = session.encode("utf-8").hex()
ledger = os.path.join(
    guard_dir,
    "lane-" + hashlib.sha256((lane + "\0" + state_file + "\0" + session).encode("utf-8")).hexdigest()[:16],
)


def _ledger_key():
    """The integrity key for this ledger directory, minted 0600 on first use.

    Signing the record with a key that lives beside it, in a project-private
    directory, is what makes a hand-seeded or garbled count ignorable: without it
    any file that merely *looks* like a ledger suppresses the guard on its first
    attempt. Returns None when no key can be established, in which case no
    record can be trusted and the guard cannot safely escalate at all.
    """
    key_path = os.path.join(guard_dir, "guard.key")
    try:
        with open(key_path, "rb") as handle:
            existing = handle.read().strip()
        if existing:
            return existing
    except FileNotFoundError:
        pass
    except Exception:
        return None
    material = os.urandom(32).hex().encode("ascii")
    try:
        # O_EXCL so two concurrent first runs cannot disagree about the key.
        fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as handle:
            handle.write(material)
        return material
    except FileExistsError:
        try:
            with open(key_path, "rb") as handle:
                return handle.read().strip() or None
        except Exception:
            return None
    except Exception:
        return None


def _sign(key, count):
    payload = "|".join([RECORD_MAGIC, fingerprint, session_hex, count]).encode("utf-8")
    return hmac.new(key, payload, hashlib.sha256).hexdigest()[:32]


emission = 1
ledger_ok = True
ledger_note = ""
try:
    os.makedirs(guard_dir, exist_ok=True)
    key = _ledger_key()
    if key is None:
        raise RuntimeError("no usable integrity key in " + guard_dir)
    try:
        with open(ledger, encoding="utf-8") as handle:
            parts = handle.read().split()
        previous = ""
        if len(parts) == 5 and parts[2].isdigit():
            previous = parts[2]
        if (
            previous
            and parts[0] == RECORD_MAGIC
            and parts[1] == fingerprint
            and parts[3] == session_hex
            and _sign(key, previous) == parts[4]
        ):
            emission = int(previous) + 1
        elif parts:
            # A record is present but did not verify. Treat it as absent — full
            # strength — and say so, because "why am I seeing this?" is exactly
            # what a lane that has been stopped repeatedly needs to know.
            ledger_note = (
                "\nNote: a previous repetition record for this lane was present but did not "
                "verify against this lane, session and in-progress set, so this guard restarted "
                "its escalation at full strength."
            )
    except Exception:
        # Absent or unreadable is the ordinary first run; not worth a note.
        pass
    with open(ledger, "w", encoding="utf-8") as handle:
        handle.write(
            " ".join([RECORD_MAGIC, fingerprint, str(emission), session_hex, _sign(key, str(emission))])
            + "\n"
        )
except Exception:
    # FAIL-SAFE. Convergence must never depend on this script being able to
    # write: if it cannot record its repetition state it could only ever repeat
    # one identical block forever, which is GitHub issue #7 through a different
    # door. So it declines to block and says why. The findings themselves are
    # still emitted, as an advisory, so the lane at least sees them.
    ledger_ok = False
    ledger_note = (
        "\nNote: this guard cannot record its repetition state (no writable "
        + guard_dir
        + "), so it cannot safely limit how often it repeats. Rather than risk an identical block "
        "loop with no way to converge, it does not block at all. Make that directory writable, or "
        "point AEF_GUARD_STATE_DIR somewhere writable, to restore blocking."
    )

if not ledger_ok:
    print(json.dumps({
        "reason": (
            "TASK-STATE ADVISORY (this guard is NOT blocking).\n\n"
            "These in-progress task(s) are scoped to THIS lane and are not completed:\n"
            + listing + foreign + "\n\n"
            "Normally this guard asks you to reconcile them, escalates with different wording, and "
            "then stops blocking. It cannot record that escalation, so it will not block at all - see "
            "the note below. Nothing is being asked of you that the task list forbids." + ledger_note
        ),
    }))
    sys.exit(0)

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
        "This ensures no work is lost if the session crashes." + ledger_note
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
' "$STATE_FILE" "$LANE_DIR" "$GUARD_DIR" "$MAX_BLOCKS" "$GUARD_SESSION"

exit 0