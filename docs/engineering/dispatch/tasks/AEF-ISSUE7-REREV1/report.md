# Subtask Report — Focused re-review of corrections for GitHub issue #7

## Mandatory header

```yaml
RESULT: DO_NOT_APPROVE_CORRECTIONS
TASK_ID: GH7-LANE-PARKING
TASK_TYPE: re-review
FEATURE: Focused re-review of BLOCKER-1 (stop-guard deadlock) and HIGH-1 (scope matching) corrections, plus the later prose correction
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: 6c002a3
HEAD_SHA: 58732e6
COMMITTED: NO            # re-review lanes are read-only and never commit
REVIEWED_HEAD: 58732e6
REGRESSIONS: found
CORRECTION_REQUIRED: YES
HUMAN_DECISION_REQUIRED: NO
```

## Provenance — verified independently, not taken on trust

```text
$ git -C /Users/alkebut/air-aef-wt/parking rev-parse HEAD
58732e658abe3afdcd06b8bee65f982012a359f8          # == claimed REVIEWED_HEAD 58732e6  OK

$ git rev-parse --abbrev-ref HEAD
fix/lane-parking-deadlock                          OK

$ git log --oneline -n 5
58732e6 chore(cli): register dbcde7b brick hash and embedded revision
dbcde7b fix(brick): correct falsified stop-guard claim in subtask-prompt Terminal step
e375381 chore(cli): register cc362d7 brick hash and embedded revision
cc362d7 fix(brick): make the stop guard lane-scoped and convergent; boundary-safe scope
6c002a3 ci(cli): register task_state_adapter_test.dart in format and test allow-lists   # == CORRECTED_FROM  OK
```

`git status --porcelain=v1` at review time: `report.md`, `report-correction.md`, `report-prose.md`,
`review.md` (untracked, pre-existing) plus this report. No tracked modification, nothing staged.

### Git-derived diffstat (`6c002a3..58732e6`)

```text
 .agents/skills/aef-orchestrator/templates/subtask-prompt.md   |  11 +-
 cli/lib/src/commands.dart                                    |   4 +
 cli/lib/src/version.dart                                     |   2 +-
 cli/test/task_state_adapter_test.dart                        | 601 ++++++++++++++++++++-
 framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md |  11 +-
 framework/templates/__brick__/scripts/aef/README.md           |  51 +-
 framework/templates/__brick__/scripts/aef/check-task-state.sh | 269 ++++++++-
 framework/templates/__brick__/scripts/aef/load-task-state.sh  |  64 ++-
 framework/templates/__brick__/scripts/aef/save-task-state.sh  |  41 +-
 9 files changed, 994 insertions(+), 60 deletions(-)
```

`git diff --diff-filter=D --name-only 6c002a3..58732e6` -> **empty**. No file deleted.

## Files touched

`/Users/alkebut/air-aef-wt/parking/re-review.md` only. This lane is read-only w.r.t. production code;
no commit, no push, no edit to any reviewed file.

---

# PART 1 — Handed-in findings: are they closed?

## BLOCKER-1 — "the deadlock is not actually eliminated" — **CLOSED**

The correction changed the **predicate**, not the message. Verified by independent reproduction, not
by reading the claim.

### A1 — the reported loop, with an UNCHANGING state file and NO lane action at all

State file held constant across all 12 invocations (`md5` identical before and after — the lane never
mutated Manager-owned state):

```text
# Pending Tasks

- [~] Await Human Decision HD-42 before proceeding **(in progress)**
- [~] PartnerHub CI lane **(in progress)**
  #1  exit=0 stdout=0B  decision=(non-json -> silent)
  #2..#12  exit=0 stdout=0B  decision=(non-json -> silent)      # 12/12 silent
state file md5 before=b3a942cf595e101ee442e29556694e82 after=b3a942cf595e101ee442e29556694e82  -> lane mutated Manager state? NO
```

The exact reviewer scenario from `review.md` (canonical 3-status vocabulary, human-gated item reported
as `in_progress`) is now **silent from the first attempt**. Lane scoping on the stop path
(`check-task-state.sh:51-54, 113-150, 155-170`) is the mechanism, and it is genuine: an item naming
neither this lane's worktree nor `AEF_TASK_ID` is not this lane's block.

### A2 — residual worst case: in-scope, genuinely in-flight, lane still cannot finish it

```text
  #1   exit=0 bytes=1081  sha=940d5bb0944f decision=block      | You have in-progress task(s) scoped to THIS lane that have not been completed:
  #2   exit=0 bytes=663   sha=65e9135c1974 decision=block      | Stop reminder 2 of 3 - these in-progress task(s) scoped to THIS lane are byte-
  #3   exit=0 bytes=583   sha=61646552e338 decision=block      | Final blocking stop reminder - these in-progress task(s) scoped to THIS lane a
  #4   exit=0 bytes=686   sha=175835206bbc decision=(none - ADVISORY) | TASK-STATE ADVISORY (this guard is no longer blocking).
  #5..#12  ... decision=(none - ADVISORY)
state md5 unchanged after 12 lane-less invocations? YES
distinct emission hashes: 12 of 12
ledger: lane-5099983c54efc917  ->  "f34b7d9ae4a27cf6 12"
stderr across all 12: (empty)
```

Convergence holds over many iterations for an unchanging file, no repeated identical block, no lane
mutation, always `exit=0`. The three-emission invariant from the prior review is gone.

### A3 — the guard is NOT toothless (verified, including re-arm)

```text
  unchanged-set #1 -> block
  unchanged-set #2 -> block
  unchanged-set #3 -> block
  unchanged-set #4 -> ADVISORY(no decision key)
  after Manager replaces the in-progress set -> block      # re-armed at full strength
  and again (new set, now at its own escalation 2) -> block
```

The `reconciling the task list re-arms the guard` property is real. Genuine in-scope in-flight work
blocks three times with escalating specificity.

### A4 — "parked" no longer depends on a host status that does not exist

`save-task-state.sh:79-101, 121-127`. Content-derived parking. False-positive probe on 12 realistic
in-flight task strings — only the literal `[parked] wheel` matched:

```text
- [~] Rewrite the parking shell adapters / - [~] Fix lane-parking deadlock for GH-7
- [~] Add human-readable error messages to the CLI / - [~] Wait for the build to finish before merging
- [~] The human decision gate is documented; implement the renderer
- [~] Blocked on the flaky integration test, not a human
- [~] Implement the awaiting-users feature / - [~] Add a /needs-human flag to the parser
- [~] Investigate whether the parser awaits human input / - [~] Refactor the decision module
- [~] Review blocked PR #412
# Parked Tasks
- [!] [parked] wheel **(blocked — awaiting human)**        # only this one
```

The marker list is genuinely narrow; "parking"/"lane-parking" are correctly not signals.

**Verdict on BLOCKER-1: genuinely resolved.** Converges under the worst realistic conditions, stays
armed where it should, no Manager-state mutation, always exits 0.

## HIGH-1 — `in_scope()` substring matching had no path boundary — **CLOSED**

Boundary matcher at `check-task-state.sh:123-150` and `load-task-state.sh:117-144`.

```text
  probe                            check NEW  load NEW  load OLD(6c002a3)   verdict
  This lane (worktree .../parking)      IN         IN           IN            ok
  Dash sibling (worktree .../parking-2) OUT        OUT          IN            FIXED
  Glued sibling (worktree .../parking2) OUT        OUT          IN            FIXED
  Underscore sibling (.../parking_old)  OUT        OUT          IN            FIXED
  prose "Fix lane-parking deadlock..."   OUT        OUT          IN            FIXED
  nested subpath (.../parking/nested)   IN         IN           IN            ok
  genuinely different worktree         OUT        OUT          OUT            ok
  unassigned Manager task              OUT        OUT          OUT            ok
```

`…/wt/parking` no longer captures `…/wt/parking-2`, `…/wt/parking2`, `…/wt/parking_old` or the prose
`lane-parking`. A nested subpath is still in scope. Cross-platform: the matcher is pure Python string
logic, identical on both path-resolution forms.

**Verdict on HIGH-1: genuinely resolved** — with one under-match defect recorded as REGRESSION-1 below.

---

# PART 2 — Regressions introduced by the corrections

## REGRESSION-1 (BLOCKER) — the boundary matcher never matches a term that ends the task text

`REACHES_IMPLEMENTATION`.

**Root cause** — `check-task-state.sh:131-142`, mirrored verbatim at `load-task-state.sh:125-136`:

```python
def _term_matches(text, term, extends):
    ...
    before = text[idx - 1] if idx > 0 else ""     # line 137  (load: 131)
    after  = text[end] if end < len(text) else ""  # line 138  (load: 132)
    if not extends(before) and not extends(after):# line 139  (load: 133)
        return True
```

with `check-task-state.sh:123-128` / `load-task-state.sh:117-122`:

```python
def _component_char(ch): return ch.isalnum() or ch in "-_."
def _path_char(ch):      return ch.isalnum() or ch in "-_. /\\"
```

In Python `"" in "-_."` is **True**, so `_component_char("")` and `_path_char("")` are both True. The
sentinel `""` used for "start of text" and "end of text" is therefore classified as a *component
character*, and `not extends("")` is False — so any term whose match is anchored at offset 0 or runs to
the end of the string is rejected. The guard is in effect **anchored-interior-only**.

Two consequences, both behavioral, both shipped to every product repo.

### (a) The stop guard silently stops guarding the lane's own in-flight work

`check-task-state.sh:153` strips the `**(in progress)**` suffix before matching, so the task text ends
where the content ends. Any task whose content ends with this lane's worktree path is classified OUT of
scope and produces no block:

```text
########## probes on check-task-state.sh, lane = .../wt/parking ##########
  exact worktree path, nothing after      text=...940000gq/T/opencode/.../wt/parking  -> SILENT (NO BLOCK)
  worktree path at end of a sentence      text=...wt/parking                            -> SILENT (NO BLOCK)
  bare basename alone at end              text=parking                                 -> SILENT (NO BLOCK)
  bare basename then a word               text=parking CI                              -> SILENT (NO BLOCK)
  bare basename then '('                  text=parking (lane)                          -> SILENT (NO BLOCK)
  worktree path then a nested subpath     text=...wt/parking/sub                       -> block
  path inside parens (the shape tests use)                                        -> block
```

Realistic Manager annotation shape `Rewrite the adapters | Worktree: /x/wt/parking` -> **no guard**.
This defeats exactly the property the correction claims and that this re-review was asked to confirm:
"genuinely in-scope, in-flight, losable work must still block — it exists so a crash cannot silently
lose work."

### (b) `load-task-state.sh` re-classifies the lane's own work as "Manager-owned, do not act"

A `pending` item is persisted by `save-task-state.sh` with **no** suffix, so its text is terminal
whenever the content ends in the worktree path — and `load-task-state.sh`'s bucketing then mislabels it:

```text
state line: - [ ] Rewrite the adapters /.../wt/parking
  load OLD 6c002a3 : IN-SCOPE
  load NEW 58732e6 : OUT-OF-SCOPE        -> rendered under "#### OUT OF SCOPE - Manager-owned, do not act"
```

That is the same contamination class HIGH-1 was raised to stop, inverted: the lane is now explicitly
told **not to act on its own pending work**. Measured delta between `6c002a3` and `58732e6` on this
line: IN-SCOPE -> OUT-OF-SCOPE.

### (c) The check/load parity invariant the correction states is violated

```text
  shape                                      check    load     parity
  A. content IS the worktree path            OUT      IN       *** DIVERGENT ***
  B. sentence ending in the worktree path    OUT      IN       *** DIVERGENT ***
  C. 'Worktree: <path>' annotation           OUT      IN       *** DIVERGENT ***
  D. parenthesised (the shape the tests use) IN       IN       ok
  E. path then nested subpath                IN       IN       ok
  F. task text starts with the basename      OUT      OUT      ok
  G. basename mid-sentence                   IN       IN       ok
  H. sibling worktree parking-2              OUT      OUT      ok
  I. plain Manager task                      OUT      OUT      ok
  divergences: 3 of 9
```

`report-correction.md:125-126` asserts "a task that is 'mine' to one adapter and 'not mine' to the
other is a defect", and the parity test `check and load classify the same task identically`
(`cli/test/task_state_adapter_test.dart:1205-1252`) only exercises the parenthesised shape D, so the
suite is green while the invariant is broken. The divergence exists because `load-task-state.sh`'s
`TASK_LINE` regex (`load-task-state.sh:56`, `:168`) keeps the `**(in progress)**` suffix in the matched
text while `check-task-state.sh:153` strips it.

### (d) Shipped documentation is falsified by the code beside it

`framework/templates/__brick__/scripts/aef/README.md:56-58`:

> `…/wt/parking` matches `…/wt/parking` and `…/wt/parking/…` but never `…/wt/parking-2` …

The first half is false: `…/wt/parking` on its own does **not** match. `README.md:74-78` ("Both
adapters use the same scope rule, so a task is never 'mine' to one and 'not mine' to the other") is
falsified by (c).

### Confirmed against the installed product-repo adapters

Real bootstrap at `58732e6`, then the installed `scripts/aef/check-task-state.sh` on the lane's own
task ending with its worktree path:

```text
  [finding 1 repro] guard on the lane's OWN task, text ends with its worktree path:
    -> decision=SILENT - NOT GUARDED
```

**Why it matters / suggested fix.** Two lines, both adapters: treat the boundary as satisfied when the
neighbour does not exist, e.g.

```python
ok_before = (idx == 0) or (not extends(before))
ok_after  = (end >= len(text)) or (not extends(after))
if ok_before and ok_after:
    return True
```

plus a regression test on a `Worktree: <path>` line and on a bare `- [ ] <path>` line. Blast radius is
`REACHES_IMPLEMENTATION` — it changes what shipped code does in a product repo, so it is a blocker,
not hygiene.

## REGRESSION-2 (BLOCKER) — the new guard ledger is load-bearing, and its failure mode is the OLD deadlock, silently

`REACHES_IMPLEMENTATION`.

**Where it lives.** `check-task-state.sh:60`:

```sh
GUARD_DIR="${AEF_GUARD_STATE_DIR:-${TMPDIR:-/tmp}/aef-task-guard}"
MAX_BLOCKS="${AEF_GUARD_MAX_BLOCKS:-3}"
```

Ledger file `lane-<sha256(lane \0 state_file)[:16]>` (`check-task-state.sh:172-190`), content
`<fingerprint> <count>`, ~20 bytes, overwritten not appended.

**Determinism.** Deterministic *per host and user*, not across hosts: on macOS `TMPDIR` is a per-user
`/var/folders/...` root, on Linux it is the world-shared `/tmp`. The path segment `aef-task-guard` is
**fixed and predictable**, with no per-user or per-repo namespacing.

**Is it cleaned up?** No. Nothing removes it. The shipped script never deletes; only the correction lane's
own scratch ledgers were deleted by that lane. It also sits in exactly the ephemeral root this framework
classifies as unsafe for durable lane state — `launch-preflight-check.sh:9-10, 113-125` rejects a
worktree "inside OS temporary space (TMPDIR / /var/folders / /tmp) — ephemeral roots get reaped
mid-lane".

### (a) When the ledger cannot be written, the guard reverts to byte-identical infinite blocking — and says nothing

```text
  AEF_GUARD_STATE_DIR=/dev/null/nope  (dir not creatable)
    #1..#6  decision=block  sha=94a62d3b2e   (all six identical)

  AEF_GUARD_STATE_DIR=<existing dir, chmod 555>   (the shared-/tmp shape)
    #1 exit=0 decision=block sha=87c97dc5e8  note_emitted=0
    #2 exit=0 decision=block sha=87c97dc5e8  note_emitted=0
    #3 exit=0 decision=block sha=87c97dc5e8  note_emitted=0
    #4 exit=0 decision=block sha=87c97dc5e8  note_emitted=0
    #5 exit=0 decision=block sha=87c97dc5e8  note_emitted=0
```

Distinct hashes over 8 attempts: `3c2c38d2ea21` — **one**. This is the issue-#7 symptom verbatim:
the lane cannot reconcile, cannot mutate the state, and is blocked with a byte-identical message
forever.

The code appears to handle it — `check-task-state.sh:192-196` builds a diagnostic — but
`ledger_note` is appended **only** at `:220`, `:250` and `:259`, i.e. only in the `emission >= 2` and
advisory branches. When the ledger cannot be written, `emission` is pinned at 1 forever
(`:177-184`), so the branch taken is `:225` (`if emission == 1`), which does **not** include
`ledger_note`. The message "this guard cannot record its repetition state … set AEF_GUARD_STATE_DIR" is
therefore **dead text, unreachable in exactly the case it exists for** — confirmed by `note_emitted=0`
across all attempts. The failure is completely silent.

**Reachability.** On `ubuntu-latest` (in the CI matrix, `.github/workflows/ci.yml:15`) `/tmp` is shared:
if another user creates `/tmp/aef-task-guard` first (default umask -> `0755`), the second user's
`os.makedirs(..., exist_ok=True)` succeeds and `open(ledger, "w")` raises `PermissionError` — the
`chmod 555` case above, reproduced. Also reachable on a read-only `/tmp` and in any host sandbox that
restricts writes outside the worktree, which is the isolation model this framework is built on.

### (b) The ledger outlives the session it belongs to

```text
  session-1 stop attempt #1 -> block
  session-1 stop attempt #2 -> block
  session-1 stop attempt #3 -> block
  session-1 stop attempt #4 -> ADVISORY (no block)
  --- Manager re-dispatches the SAME lane worktree with the SAME unfinished task, fresh session ---
  session-2 stop attempt #1 -> ADVISORY (no block)
  session-2 stop attempt #2 -> ADVISORY (no block)
```

`report-correction.md:103` claims "Any change to the in-progress set resets the count, so genuine
mid-flight work is always re-asserted at full strength". That holds *within* one escalation cycle. It
does not hold for a re-dispatched lane: the ledger is keyed on `(lane path, state file)` with no
session identity, so the new session's **first** stop attempt is already suppressed. `/tmp` and macOS
`TMPDIR` both outlive a session, so this is the steady state, not a corner case.

### (c) The ledger is suppressible by anyone who can write the directory

Pre-seeding `<fingerprint> 9999` and making one stop attempt:

```text
  seeded ledger lane-889a8ce2e2eb9802 with fingerprint=fdf555a8a765663b count=9999
  first stop attempt -> decision=ADVISORY (suppressed on the FIRST attempt)
```

At a fixed, world-predictable path this is a one-file suppression of the guard. Low severity on its own
(local write access plus knowledge of the lane path), but it is the same primitive as (a): the
convergence guarantee is entirely delegated to a file the lane does not own.

### (d) Does this violate the lane's `PROHIBITED_PATHS` / worktree-isolation contract?

**No formal violation.** `PROHIBITED_PATHS` enumerates repository paths and `AGENTS.md` states no rule
against a shipped hook writing scratch state outside the worktree; the placement rationale (not Manager
state, not `git status` noise) is sound. I record it as evidence for the placement, not as a separate
contract finding. But it is not free: `launch-preflight-check.sh:9-10` already rejects ephemeral roots for
durable lane state, and the ledger inherits that hazard (see "Is it cleaned up?" above).

**Why it matters / suggested fix.** The convergence property must not depend on a writable scratch file.
Minimal options, in preference order: (i) include `ledger_note` in the `emission == 1` branch so the
failure is at least visible; (ii) namespace the default directory per user and per repo (e.g.
`${TMPDIR:-/tmp}/aef-task-guard-$(id -u)/<hash-of-repo>`) and `chmod 0700`; (iii) fall back to an
in-process counter plus a randomised-but-stable message nonce when the ledger is unwritable, so the
emission sequence still changes; (iv) key the ledger on a session identifier rather than only
`(lane, state_file)`. Blast radius `REACHES_IMPLEMENTATION` — it decides whether shipped guard code
blocks or yields.

---

# PART 3 — Scrutiny of the correction's other claims

## Did the two changed test fixtures get bent to fit new behaviour? — **NO, verified clean**

`report-correction.md:292-308` discloses changing two pre-existing fixtures. I diffed them at
`6c002a3` and `58732e6`.

**`an in_progress task DOES still trigger the guard`** — assertion set **byte-identical**:
`expect(event['decision'], 'block')`, `expect(reason, contains('Rewrite the parking shell adapters'))`,
`expect(reason, contains('1.'))`, `expect(reason, contains('2.'))`, plus `exitCode == 0` with reason
"the adapter is advisory: always 0". Only the *fixture* changed: the content gained
`(worktree ${laneDir.path})` and the run gained `laneWorktree: laneDir.path`.

**`a legacy in_progress task still trips the guard`** — assertions **byte-identical**: `decision ==
'block'`, `reason` contains `Legacy lane still running`. Only the legacy string became a function of the
lane path.

**The semantic change is genuinely correct, not a rationalisation.** "A task line naming no lane is
another lane's task" is the reviewer-endorsed scope semantics that HIGH-1 required; a fixture that
asserted the opposite would have been asserting the bug. And the complementary property is *added*, not
dropped: `an in_progress task belonging to the Manager does NOT block this lane`
(`cli/test/task_state_adapter_test.dart:417-450`) asserts empty stdout **and** empty stderr with the
reason "an item naming no lane of this lane is the Manager own; blocking on it is the deadlock, not
protection". Net coverage went **18 -> 30** tests; no test deleted, skipped, `@Skip`ped or weakened.
`git diff --diff-filter=D 6c002a3..58732e6` empty.

**`the guard names checkpoint-and-stop as a third legal remedy`** keeps every original assertion
(`3.`, `report.md`, `RESULT:`, `do NOT edit the task list`) and the remedy text in
`check-task-state.sh:235-238` preserves those phrases verbatim rather than rewording the test. Correct
choice.

## Is path normalisation genuinely pinned now (mutation M1)? — **YES, independently killed**

```text
  M1  realpath normalisation removed from BOTH adapters:
  $ FRAMEWORK_REPO_PATH=<tree with terms.append((os.path.realpath(lane).rstrip("/"), "path")) deleted> dart test test/task_state_adapter_test.dart
  00:02 +28 -2: Some tests failed.
  Failing tests:
    … path normalisation is exercised on both path forms a resolved path matches an unresolved alias of the same worktree
    … path normalisation is exercised on both path forms the stop guard normalises the same way load does
```

Baseline unmutated is `+30: All tests passed!`. The prior review's finding (suite green with the
`realpath` line deleted) is genuinely closed: the deliberately differently-named symlink alias
(`lane-parking-link`) means no basename term can rescue the assertion. MEDIUM-1 and MEDIUM-2 resolved.

## Robustness — always exits 0: **CONFIRMED** (matrix re-run independently)

```text
  check: baseline (fresh ledger)                     exit=0
  check: AEF_GUARD_MAX_BLOCKS=not-a-number           exit=0
  check: AEF_GUARD_MAX_BLOCKS=0 (floor to 1)         exit=0
  check: AEF_GUARD_MAX_BLOCKS=-5                     exit=0
  check: AEF_GUARD_MAX_BLOCKS=1e9                    exit=0
  check: ledger dir UNWRITABLE (/dev/null/nope)      exit=0
  check: ledger dir path is a FILE                   exit=0
  check: malformed state file                        exit=0  out=0B
  check: missing state file                          exit=0  out=0B
  check: cwd NOT a git repo                          exit=0
  check: LANE_DIR unset, cwd not git                 exit=0  out=0B
  check: python3 ABSENT (absolute /bin/sh, no PATH)  exit=0   (advisory on stderr; sed not found -> harmless noise)
  save: malformed stdin                              exit=0
  save: empty stdin                                  exit=0
  save: non-string status                            exit=0
  save: empty todos                                  exit=0
  load: cwd NOT a git repo                           exit=0
```

No case blocks the tool it observes. `AEF_GUARD_MAX_BLOCKS` is clamped by `max(1, int(...))` with an
`except` fallback to 3 (`:88-91`).

## Shell-quoting / injection safety on the new content-derived "parked" detection — **NO new surface**

`save-task-state.sh:79-101` compares lower-cased substrings against a fixed tuple; `content` is only
ever `.lower()`-ed and tested, never `eval`'d, never interpolated into a shell command, never used to
build a path. `check-task-state.sh:75-263` is a single-quoted python program with `STATE_FILE`,
`LANE_DIR`, `GUARD_DIR`, `MAX_BLOCKS` passed as `argv`, and `AEF_TASK_ID` read from the environment
only — no `$`, backtick or single quote leaks into the program text. The ledger filename is
`sha256(...).hexdigest()`, so no attacker-controlled string reaches a path. `_component_char` /
`_path_char` / `_term_matches` are pure string functions. **A crafted task line cannot forge guard
state into suppression**: the only lever is the content-marker list (measured above — genuinely narrow),
and the guard's blocking decision is computed from the parsed file, not from the content string.

## Pre-existing newline injection — **correctly NOT escalated to a blocker**

Same payload run against both revisions:

```text
content: "harmless heading\n- [~] Forged lane work (worktree <LANE>) **(in progress)**"

  58732e6 guard:  #1 block / #2 block / #3 block / #4 ADVISORY (no block)   -> converges
  6c002a3 guard:  #1 dfe09de7e6 / #2 dfe09de7e6 / #3 dfe09de7e6             -> identical, forever
```

The injected `task-state.md` is byte-identical at both revisions, so this is pre-existing (LOW-4b), not
introduced. It is now strictly *less* harmful than before, because the guard converges. A forged line
can cost three escalating blocks, then the lane stops — a nuisance, not a deadlock. The correction's
assessment (follow-up, not blocker) is right. Confirmed also that under the corrected scope rule the
forged line must additionally *name the lane* to block at all.

## Prose correction (`dbcde7b` + `58732e6`) — **ACCURATE, MINIMAL, OPERATIVE RULES PRESERVED**

`framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md:148-156`.

Removed (both were false against the corrected guard): "that hook is **misreading** a task you cannot
act on" and "Emitting the report and stopping is correct and **fully satisfies the guard**".

Preserved verbatim: "**No further tool calls** is absolute and includes read-only ones — no re-reading
state, no verification sweep, no commit after the report"; "parked, out-of-scope, and Manager-owned
items are not your unfinished work"; "Do **not** mutate the task list to silence it — task state is
Manager-owned and only the Manager advances it". The terminal signal rule is untouched at `:144-147`
("the report on disk is the durable signal the Manager waits on"). The edit replaces 5 lines with 6,
inside one existing paragraph — no restructuring, no padding, no drift into other sections. The shipped
product-repo copy contains the corrected sentence and **0** occurrences of "fully satisfies the guard".

Two imprecisions, `EVIDENCE_HYGIENE`, not blockers: (i) "escalates and then stops blocking instead of
looping" is unconditional but holds only when the guard ledger is writable (see REGRESSION-2); (ii) the
new "stop anyway" clause now also covers the corrected guard's deliberate case of genuinely in-scope
in-flight work, which is the guard's non-toothless intent. Neither weakens the operative instruction.

## Brick-vs-generated-mirror discipline — **HELD THROUGHOUT**

```text
$ diff -r framework/templates/__brick__/.agents .agents
  (no output — ALL_IDENTICAL)

$ cmp <(git show 58732e6:framework/templates/__brick__/.agents/skills/aef-orchestrator/templates/subtask-prompt.md) \
      <(git show 58732e6:.agents/skills/aef-orchestrator/templates/subtask-prompt.md)
  subtask-prompt.md brick == generated mirror BYTE-IDENTICAL

$ git diff --name-only 6c002a3..58732e6
  .agents/skills/...                 (generated mirror, byte-identical to the brick)
  framework/templates/__brick__/.agents/...   (the source of truth — this is what was edited)
  cli/lib/src/{commands.dart,version.dart}, cli/test/..., framework/templates/__brick__/scripts/aef/*
  — no .claude/, .junie/ or .opencode/ file appears anywhere in the range
```

"Fix the brick, never the copy" (`cli/tool/generate_platform_adapters.dart:4-14`) was honoured: the
brick was edited, the mirror regenerated, and `PLATFORM_ADAPTERS_IN_SYNC: 138` is green.

## Validation I re-ran independently

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart analyze .` (in `cli/`) | pass | `Analyzing ....` / `No issues found!` |
| `dart test --timeout=120s` (in `cli/`, **full suite**) | pass | `03:01 +202: All tests passed!` (exit 0) |
| `dart test test/task_state_adapter_test.dart` | pass | `00:12 +30: All tests passed!` |
| `dart run tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138` (exit 0) |
| `dart format --output=none --set-exit-if-changed bin lib test/task_state_adapter_test.dart` | pass | `Formatted 21 files (0 changed)` (exit 0) |
| `dart run tool/compute_brick_hash.dart` | pass | `5c0cf4f316e157577460aeee5e80e5e16b9ec93b3388014379f7cf71298b533a` / `Revision: 58732e6…` |
| Brick hash vs `_getExpectedBrickHash()` (`cli/lib/src/commands.dart:983-999`) | pass | registered for `dbcde7b` is exactly `5c0cf4f3…`; `cc362d7` registered as `14121067…` |
| Prior historical entries preserved (ADD, not replace) | pass | all 5 earlier entries intact; 2 appended immediately before `// Add future revision hashes here` |
| Precedent shape `b625ee7` | pass | `git show b625ee7 --stat` -> `commands.dart | 2 ++`, `version.dart | 2 +-`; same shape |
| `frameworkEmbeddedRevision` consistency (`cli/lib/src/version.dart:14`) | pass | `'dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68'` = the brick-changing commit; that key is in `knownHashes` |
| Real `bootstrap`, `FRAMEWORK_BRICK_PATH` set => `_validateBrickIntegrity` **active** | pass | `[OK] bootstrap: BOOTSTRAP_COMPLETE` / `Revision: dbcde7bee1cae19a4ab75f26bd2b0dd422e96b68` / `Manifest written with 101 artifacts` / `exit_category=SUCCESS exit_code=0` |
| Negative control: tamper 2 bytes in the brick | pass (rejected, as intended) | `[BLOCKED] bootstrap: BOOTSTRAP_BLOCKED` |
| Post-bootstrap installed adapters vs brick | pass | `check/load/save-task-state.sh` all `IDENTICAL` |
| Installed product-repo adapter, issue-#7 scenario, no lane action | pass | 3/3 invocations `exit=0`, 0 B stdout |
| Installed product-repo adapter, in-scope in-flight | pass | `block, block, block, ADVISORY, ADVISORY, ADVISORY` |
| Installed product-repo adapter, unwritable ledger | **FAIL** | 5/5 identical `block`, sha `87c97dc5e8` — REGRESSION-2 |
| Mutation M1 (realpath normalisation removed from both adapters) | pass (killed) | `00:02 +28 -2: Some tests failed.` |
| Always-exit-0 matrix (16 cases) | pass | every case `exit=0` |
| Boundary matcher: `parking` vs `parking-2` vs `parking2` vs `parking_old` vs nested | pass | only the exact lane and nested subpaths match; prose `lane-parking` does not |
| Convergence over 12 lane-less invocations, unchanging file | pass | 12 distinct emissions, 3 blocks then advisory, Manager state md5 unchanged |
| Non-toothless + re-arm | pass | 3 blocks, then advisory; changed set re-blocks at full strength |
| Check/load classification parity | **FAIL** | 3 of 9 realistic shapes diverge — REGRESSION-1(c) |
| Linux CI execution of the suite | NOT_RUN | no Linux host available; see portability note below |

### Linux `NOT_RUN` — assessment

The new logic is platform-independent by construction: `_component_char`, `_path_char`,
`_term_matches` and `in_scope` are pure Python string operations, and REGRESSION-1 reproduces
identically on either path form (verified against the Linux-shaped form by forcing the canonical
non-`/private` spelling). The normalisation tests build their own symlink and spell both path forms
explicitly, so they exercise `realpath` on every platform rather than inheriting host behaviour — which
is what previously left CI pinning neither mechanism. `ubuntu-latest` is in the CI matrix
(`.github/workflows/ci.yml:15`) and `test/task_state_adapter_test.dart` is in both the `dart format` and
`dart test` lines, so the suite will run there. **macOS-only execution is acceptable for this change.**

The one genuinely Linux-shaped risk is REGRESSION-2: the default ledger path is `/tmp/aef-task-guard`,
world-shared and un-namespaced on Linux, and I could not execute a two-user `/tmp` here. That is
recorded inside REGRESSION-2 rather than raised separately.

## Documentation updated

```text
none — re-review lane is read-only w.r.t. production code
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
FRAMEWORK_REVISION: 58732e658abe3afdcd06b8bee65f982012a359f8
```

## What is genuinely good here (preserve it in the correction)

- Lane scoping on the **stop** path is the right fix and it is real. The reported loop is gone from the
  first attempt, with no lane action at all.
- The predicate — not the message — was changed. Convergence is structural (lane scoping + yield) rather
  than delegated to an agent that has no legal move. That is the lesson the prior review was teaching.
- Content-derived parking removes the dependency on a host `blocked` status the framework does not
  control, and the marker list is narrow enough that 12 realistic near-miss strings all stayed
  actionable.
- The two changed fixtures were changed honestly, disclosed unprompted, and kept their assertions
  byte-identical. The complementary negative test was added rather than the old one deleted.
- The normalisation tests now pin what they claim to pin; I killed M1 independently.
- Brick-first discipline, mirror integrity, and ADD-not-replace hash registration are all exactly right.
- The prose correction removed the two false claims without rewriting the section.

---

## Unresolved issues and blockers

1. **REGRESSION-1 (BLOCKER, `REACHES_IMPLEMENTATION`)** — the boundary matcher never matches a term at
   the start or end of the task text, because `"" in "-_."` is `True` in Python and the `""` sentinel is
   classified as a component character. `check-task-state.sh:137-139` / `load-task-state.sh:131-133`.
   Result: the stop guard is silent on the lane's own in-progress task when its text ends with the lane
   worktree path (a realistic `Worktree: <path>` annotation), `load-task-state.sh` files that lane's own
   `pending` task under "OUT OF SCOPE - Manager-owned, do not act" (regression vs `6c002a3`), the two
   adapters disagree on 3 of 9 realistic shapes, and `README.md:56-58` documents the opposite of the
   code. Two-line fix in both adapters plus two regression tests.
2. **REGRESSION-2 (BLOCKER, `REACHES_IMPLEMENTATION`)** — convergence now depends entirely on a writable
   scratch file at a fixed, world-predictable path outside the repo. When it is not writable the guard
   emits byte-identical `decision: block` forever (`sha=87c97dc5e8`, 5/5), i.e. the exact issue-#7
   symptom; and the diagnostic that would explain it, `ledger_note`, is unreachable because it is
   omitted from the `emission == 1` branch (`check-task-state.sh:225-240` carries no `+ ledger_note`).
   Additionally the ledger is not session-scoped, so a re-dispatched lane's **first** stop attempt is
   already suppressed, and a pre-seeded count suppresses the guard outright.
3. **Non-blocking, recorded, not acted on here:** `README.md:74-78` and `:90-92` make the parity and
   convergence claims unconditionally (falsified by REGRESSION-1(c) and REGRESSION-2(a)); the corrected
   `subtask-prompt.md:151-152` inherits the same conditional convergence claim.
4. **Pre-existing, deliberately unchanged by the correction lane, confirmed non-blocking by me:**
   (a) an unrecognised host status still falls through to actionable `- [ ]` (LOW-4a); (b) a newline in
   task `content` can inject arbitrary lines including a forged `- [~]` (LOW-4b) — verified it now
   converges (3 blocks then advisory) and reproduces identically on `c784629`, so it is a follow-up, not
   a blocker; (c) `pending` items are not content-gated (correction Unresolved 4); (d) dead variable
   `count = str(len(mine))` at `check-task-state.sh:199`.
5. **Stale `report.md`** (LOW-3) remains untracked and pinned to `bb8e766`; superseded by
   `report-correction.md`. Correctly not rewritten by the correction lane (rewriting another lane's
   provenance artifact is not its call) — a Manager retirement decision.
6. **Linux execution `NOT_RUN`** — no Linux host. Judged acceptable for this change (platform-independent
   logic; normalisation tests are platform-independent; `ubuntu-latest` is in CI). The one Linux-shaped
   risk sits inside REGRESSION-2 and is recorded there.
7. No Human Decision ids. Nothing found here is a product, architecture, security, infrastructure or
   deployment decision.

## Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - docs/, learnings, and any product-repository lane
  - a correction of REGRESSION-1 / REGRESSION-2 (same file set; serialise against the other)
PROHIBITED_PARALLEL_WORK:
  - a second lane touching framework/templates/__brick__/scripts/aef/** — races REGRESSION-1/2
  - any lane hand-editing framework/templates/__brick__/.agents/ or a generated mirror
    (.agents/, .claude/, .junie/, .opencode/) — races generate_platform_adapters.dart and trips
    PLATFORM_ADAPTERS_IN_SYNC
  - a lane editing cli/lib/src/commands.dart or cli/lib/src/version.dart — same brick-hash
    registration region (both lanes would re-register the same brick)
  - integration (merge) — 2 open REACHES_IMPLEMENTATION regressions
```

## Cleanup confirmation

- [x] All processes started by this lane are stopped (the background `dart test` completed; the throwaway clone was deleted with the scratch tree).
- [x] Temporary artifacts removed: the whole scratch tree under `$TMPDIR/opencode/aef-rereview` (reproduction state dirs, guard ledgers, the mutation tree, the `git clone`, four throwaway product repos, the tampered-brick copy). `ls /tmp/aef-task-guard` -> no such file; every probe redirected `AEF_GUARD_STATE_DIR` into the scratch tree.
- [x] Reviewed worktree unmodified: `git status --porcelain=v1` shows only the four pre-existing untracked lane reports plus this report; `git rev-parse HEAD` still `58732e658abe3afdcd06b8bee65f982012a359f8`.
- [x] No commit, no push, no edit to any production file, no file modified outside `OWNED_PATHS` (this report only).

## Recommended next action

`CORRECTION_LOOP`

---

RESULT: DO_NOT_APPROVE_CORRECTIONS
