# Subtask Report — Focused re-review, round 2, of corrections addressing GitHub issue #7

## Mandatory header

```yaml
RESULT: APPROVE_CORRECTIONS
TASK_ID: GH7-LANE-PARKING
TASK_TYPE: re-review
FEATURE: Focused re-review of round-2 corrections to REGRESSION-1 (boundary matcher) and REGRESSION-2 (ledger-dependent convergence), regression risk from those corrections, and confirmation that the earlier-closed findings are still closed
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: 58732e6
HEAD_SHA: f3a2b77
COMMITTED: NO            # re-review lanes are read-only and never commit
REVIEWED_HEAD: f3a2b77
REGRESSIONS: none
CORRECTION_REQUIRED: NO
HUMAN_DECISION_REQUIRED: NO
```

---

## Provenance — verified independently, not taken on trust

```text
$ git -C /Users/alkebut/air-aef-wt/parking rev-parse HEAD
f3a2b77a22fa96d7b96fbe31e997b23a6f57268c          # == claimed REVIEWED_HEAD f3a2b77   OK

$ git -C /Users/alkebut/air-aef-wt/parking rev-parse --abbrev-ref HEAD
fix/lane-parking-deadlock                          OK

$ git -C /Users/alkebut/air-aef-wt/parking log --oneline -n 3
f3a2b77 chore(cli): register 471f92e brick hash and embedded revision
471f92e fix(brick): correct the boundary matcher and make convergence fail-safe
58732e6 chore(cli): register dbcde7b brick hash and embedded revision     <- CORRECTED_FROM, untouched
```

`git status --porcelain` at review time: `re-review.md`, `report-correction.md`,
`report-correction2.md`, `report-prose.md`, `report.md`, `review.md` (untracked, pre-existing) plus
this report. No tracked modification, nothing staged.

### Git-derived diffstat (`58732e6..f3a2b77`)

```text
 cli/lib/src/commands.dart                                    |   2 +
 cli/lib/src/version.dart                                     |   2 +-
 cli/test/task_state_adapter_test.dart                        | 605 ++++++++++++++++++--
 framework/templates/__brick__/scripts/aef/README.md           | 130 ++++++----
 framework/templates/__brick__/scripts/aef/check-task-state.sh | 259 ++++++++++++---
 framework/templates/__brick__/scripts/aef/load-task-state.sh  |  75 ++++--
 framework/templates/__brick__/scripts/aef/save-task-state.sh  |  22 ++
 7 files changed, 1017 insertions(+), 78 deletions(-)
```

`git diff --diff-filter=D --name-only 58732e6..f3a2b77` -> **empty**. No file or test deleted.

---

# PART 1 — Handed-in findings: are they closed?

## REGRESSION-1 (BLOCKER, `REACHES_IMPLEMENTATION`) — the boundary matcher never matched at a text edge — **CLOSED**

Fix at `check-task-state.sh:208-209` and `load-task-state.sh:176-177` (byte-identical matcher region,
`# BEGIN`/`# END lane-scope matcher`):

```python
ok_before = idx == 0 or not extends(text[idx - 1])
ok_after = end >= len(text) or not extends(text[end])
if component_only and (idx == 0 or not _is_separator(text[idx - 1])):
    ok_before = False
if ok_before and ok_after:
    return True
```

### (a) The reported failure: lane's OWN task ending with its worktree path

State line `- [~] Rewrite the adapters | Worktree: <lane-path> **(in progress)**`:

```text
=== 58732e6 (round-1 reviewed HEAD) ===
  check: exit=0 bytes=0                              -> SILENT - NOT GUARDED
  load : "- [ ] Finish the pending item <lane-path>"
          -> rendered under "#### OUT OF SCOPE - Manager-owned, do not act"

=== f3a2b77 (this correction) ===
  check: exit=0 decision=block                       -> guarded
  load : "- [~] Rewrite the adapters | Worktree: ..." -> "#### Scoped to THIS lane"
         "- [ ] Finish the pending item <lane-path>"  -> "#### Scoped to THIS lane"
```

Reproduced end-to-end through the **installed product-repo adapters** (real `bootstrap` at `f3a2b77`,
byte-identical to the brick): `decision=block`, and `load` places the lane's own items under
`#### Scoped to THIS lane`. The regression against `6c002a3` is undone.

### (b) Check/load parity corpus — round-1 measured 3 of 9 divergent; now 0 of 16

Own harness, both real adapters, lane = `<scratch>/wt/parking`:

```text
shape                                            check      load       parity
A. content IS the lane worktree path             IN         IN         ok
B. sentence ending in the lane path              IN         IN         ok
C. 'Worktree: <path>' annotation                 IN         IN         ok
D. parenthesised (shape the suite uses)          IN         IN         ok
E. path then nested subpath                      IN         IN         ok
F. text STARTS with the basename                 SILENT     OUT        ok
G. basename mid-sentence                         SILENT     OUT        ok
H. sibling worktree parking-2                    SILENT     OUT        ok
I. plain Manager task                            SILENT     OUT        ok
J. glued sibling parking2                        SILENT     OUT        ok
K. underscore sibling parking_old                SILENT     OUT        ok
L. prose lane-parking                            SILENT     OUT        ok
M. bare basename alone at end of text            SILENT     OUT        ok
N. lane path at very start of text               IN         IN         ok
O. content is ONLY the bare basename             SILENT     OUT        ok
P. longer path ending with the lane path         IN         IN         ok
--------------------------------------------------------------------
divergences: 0 of 16
```

Shapes A/B/C were exactly round-1's three divergences. Structural cause also removed:
`load-task-state.sh:63-74,224` now strips the trailing status marker before matching
(`task_content()`), the same thing `check-task-state.sh:231` has always done.

### (c) HIGH-1 is NOT reintroduced — boundary correctness and path-boundary correctness are not in tension

Before/after table against `58732e6`, same probes, same lane:

```text
probe                                      NEW        OLD(58732e6)
HIGH-1 sibling  .../parking-2              SILENT     SILENT
HIGH-1 glued    .../parking2               SILENT     SILENT
HIGH-1 under    .../parking_old            SILENT     SILENT
HIGH-1 prose    lane-parking               SILENT     SILENT
nested subpath  .../parking/nested         IN         IN
deeper nested   .../parking/sub/dir        IN         IN
realpath bridge /private<lane>             IN         SILENT   <== fixed by the boundary fix
plain Manager task                         SILENT     SILENT
```

The edge rule and the boundary rule coexist: every term still has to clear the opposite edge, so
adding "no neighbour on that side" did not weaken the other side. Prose false-positive probe with
ordinary-English worktree names (`wt/lane`, `wt/parking`) against `PartnerHub CI lane`,
`Release the main lane`, `review the parking lot` -> all `SILENT`.

### (d) HIGH-1's residual: same-basename, different parent

One behavioural change follows directly from the boundary fix, reported for completeness: a term
ending the text is now accepted, so `foo/<lane-path>` matches this lane where `58732e6` rejected it.
It matches through the **basename** term (`parking` preceded by `/`), not the full-path term. Measured
impact is a bounded false positive: it can only occur when a *different* worktree shares this lane's
basename, and the consequence is 3 escalating blocks then an advisory — the same bounded shape as
every other in-scope match. The code comment at `check-task-state.sh:167-175` states the rule
explicitly. Not a finding; recorded as an accepted consequence of the approved fix.

### (e) `README.md`

Every claim round-1 falsified is now true: `:56-58`, `:74-87`, `:89-94`, `:120-131`, `:141-144`,
`:157-166`, `:176-182` all check out against the code. One cell is wrong — see **NB-1**.

**Verdict on REGRESSION-1: genuinely resolved.**

---

## REGRESSION-2 (BLOCKER, `REACHES_IMPLEMENTATION`) — convergence depended on a writable scratch file — **CLOSED**

Evaluated against the approved HUMAN DECISION, not re-litigated.

### (a) Ledger resolves under `$AEF_STATE_DIR`, not `/tmp`

`check-task-state.sh:81`: `GUARD_DIR="${AEF_GUARD_STATE_DIR:-$STATE_DIR/aef-task-guard}"`.
With no override, on a real bootstrapped product repo:

```text
<product>/.devin
<product>/.devin/aef-task-guard
<product>/.devin/aef-task-guard/guard.key          -rw-------
<product>/.devin/aef-task-guard/lane-0d431b0a0d91de93
<product>/.devin/task-state.md
```

Deterministic per project. `AEF_GUARD_STATE_DIR` still overrides (`AEF_GUARD_STATE_DIR=` empty string
correctly falls through to `$STATE_DIR`, exit 0).

### (b) Ownership: the write is performed by the hook, never by the lane agent — **contract holds**

```text
$ grep -rn "aef-task-guard|guard.key|AEF_GUARD_STATE_DIR" framework/templates/__brick__/
  .../scripts/aef/check-task-state.sh   <- the ONLY writer (GUARD_DIR, key mint, ledger write)
  .../scripts/aef/README.md             <- documentation
  (save-task-state.sh and load-task-state.sh: zero references)
```

No code path exists in which a lane process writes the ledger. `save-task-state.sh` — the only
adapter a lane can cause to run with lane-supplied input — does not touch it. **No contract violation
to flag.**

### (c) FAIL-SAFE — the most important proof this round — **holds on every unwritable shape**

All six rows below are *new* code paths (`check-task-state.sh:347-373`).

```text
  BEFORE (58732e6), ledger dir chmod 555:
    #1 exit=0 bytes=1064 sha=b04d88b07b22 decision=block
    #2 exit=0 bytes=1064 sha=b04d88b07b22 decision=block
    #3 exit=0 bytes=1064 sha=b04d88b07b22 decision=block
    #4 exit=0 bytes=1064 sha=b04d88b07b22 decision=block
    #5 exit=0 bytes=1064 sha=b04d88b07b22 decision=block
    -> 5/5 byte-identical block forever = issue #7 verbatim

  AFTER (f3a2b77), same unwritable ledger:
    #1 exit=0 bytes=895 decision=(none) note=1
    #2 exit=0 bytes=895 decision=(none) note=1
    #3 exit=0 bytes=895 decision=(none) note=1
    #4 exit=0 bytes=895 decision=(none) note=1
    #5 exit=0 bytes=895 decision=(none) note=1

  Other unwritable shapes, all degrade non-blocking with the note visible:
    guard dir parent is a FILE (/dev/null/nope)        exit=0 decision=(none) note=1
    guard dir path is a FILE                           exit=0 decision=(none) note=1
    guard dir writable but guard.key is a DIRECTORY    exit=0 decision=(none) note=1
    guard.key exists but is EMPTY                      exit=0 decision=(none) note=1
  Healthy control (writable dir):                      exit=0 decision=block  note=0
```

Verbatim payload emitted on the unwritable path:

```text
TASK-STATE ADVISORY (this guard is NOT blocking).

These in-progress task(s) are scoped to THIS lane and are not completed:
- Rewrite the adapters (worktree <lane>)

Normally this guard asks you to reconcile them, escalates with different wording, and then stops
blocking. It cannot record that escalation, so it will not block at all - see the note below.
Nothing is being asked of you that the task list forbids.
Note: this guard cannot record its repetition state (no writable <dir>), so it cannot safely limit
how often it repeats. Rather than risk an identical block loop with no way to converge, it does not
block at all. Make that directory writable, or point AEF_GUARD_STATE_DIR somewhere writable, to
restore blocking.
```

The repeated payload is byte-identical, and that is correct: only `decision: block` can re-prompt the
lane. The identical-block loop is now structurally unrepresentable — confirmed with the installed
product-repo adapter too (5/5 `decision=(none)`, note present).

### (d) `ledger_note` is reachable on EVERY emission path, including `emission == 1`

`check-task-state.sh` line-by-line: `:370` fail-safe, `:387` yield, `:406` `emission == 1`,
`:417` `emission == 2`, `:426` final blocking — all five concatenate `+ ledger_note`. Round-1's exact
complaint (note absent from `emission == 1`, where an unwritable ledger pins the emission at 1) is
structurally impossible now: the `not ledger_ok` branch always assigns `ledger_note` at `:354` and
returns at `:362-373` before any emission branch is reached.

Empirically, by seeding a record that fails verification and walking the whole sequence:

```text
  attempt #1 -> BLOCK      ledger_note present: 0   (no record existed yet — first ever run)
  attempt #2 -> BLOCK      ledger_note present: 1
  attempt #3 -> BLOCK      ledger_note present: 1
  attempt #4 -> BLOCK      ledger_note present: 1
  attempt #5 -> BLOCK      ledger_note present: 1

  Note emitted on emission == 1 (the branch round-1 called unreachable):
    "Note: a previous repetition record for this lane was present but did not verify against this
     lane, session and in-progress set, so this guard restarted its escalation at full strength."
```

Attempt #1 carrying no note is correct: there was no record, so there is nothing to explain.

### (e) Session scoping — a re-dispatched lane's FIRST stop is NOT pre-suppressed

```text
  session-1 stop #1 -> block          session-2 stop #1 -> block     <== re-dispatch, fresh session
  session-1 stop #2 -> block          session-2 stop #2 -> block
  session-1 stop #3 -> block          session-2 stop #3 -> block
  session-1 stop #4 -> (none)         session-2 stop #4 -> (none)
  session-1 stop #5 -> (none)
  --- new dispatch id (AEF_TASK_ID), no AEF_GUARD_SESSION_ID ---
  TASK-2   stop #1 -> block
  --- session-1 continues its own, already-yielded sequence ---
  session-1 stop #6 -> (none)         session-1 stop #7 -> (none)
  --- session-3 gets its own full sequence ---
  session-3 #1,#2,#3 -> block ; #4,#5 -> (none)

  ledger (one file per session, all HMAC-valid):
    lane-19a9e1dd10edf307: AEFGUARD2 c6da7a75947deb61 4 736573732d32 <hmac>
    lane-92885df302ce7723: AEFGUARD2 c6da7a75947deb61 7 736573732d31 <hmac>
    lane-94e44daf857ee033: AEFGUARD2 c6da7a75947deb61 5 736573732d33 <hmac>
    lane-fb62e1bdc5f8f02b: AEFGUARD2 c6da7a75947deb61 1 5441534b2d32 <hmac>
```

### (f) Pre-seeding — the counter is integrity-checked

```text
  real record : AEFGUARD2 c6da7a75947deb61 1 7070 8cc29b466d97b6a62407233a95f85a08
  pre-seeded  : AEFGUARD2 c6da7a75947deb61 9999 7070 deadbeefdeadbeefdeadbeefdeadbeef
  next stop   -> decision=block
  rejection note visible: True

  attacker-supplied guard.key + record (wrong filename) -> decision=block
```

At `58732e6` the same seeding produced `decision=ADVISORY (suppressed on the FIRST attempt)`. The
record is `<magic> <fingerprint> <count> <session> <HMAC-SHA256>` signed with a `0600` key minted
beside it via `O_EXCL` + `os.urandom(32)` (`check-task-state.sh:267-305`). Trustworthiness is honest,
not overstated: an attacker who already has write access to the project's state directory can mint
their own key and suppress the guard. `README.md:172-174` says exactly this and claims nothing more.

### (g) Ledger growth, poisoning, cleanup

Growth measured (one file per `(lane, state_file, session)`):

```text
  start: 0 entries
  after 40 distinct sessions: 41 entries, 164 KiB on disk (40 ledger files + 1 key)
  cleanup logic in the shipped adapter: 0 occurrences of remove/unlink/rmtree
```

Poisoning is covered by §(f) and by the fingerprint/session/HMAC triple. Cleanup: nothing is ever
pruned, and moving from `/tmp` (OS-reaped) to the project directory makes this persist rather than
self-clean. Recorded as **NB-2**; it cannot change what the guard does, so it is non-blocking.

**Verdict on REGRESSION-2: genuinely resolved**, against the approved decision, without smuggling the
old invariant back in.

---

# PART 2 — Previously-closed findings: still closed at `f3a2b77`

## Convergence with no lane action and no Manager-state mutation — **still holds**

```text
  C1: 12 stops, UNCHANGING state file, NO lane action, NO Manager-state mutation
    #1..#12  exit=0 bytes=0  decision=SILENT   (12 of 12)
    state md5 before=f746af50835d6f6b25893fa48bcb2ce7 after=f746af50835d6f6b25893fa48bcb2ce7
    -> lane mutated Manager state? NO

  C2: residual worst case, genuinely in-scope in-flight work, 12 stops
    #1 block  #2 block  #3 block  #4..#12 (none - advisory)
    distinct emission hashes: 12 of 12
```

The issue-#7 scenario is silent from the first attempt with no lane action at all.

## The guard is still NOT toothless — **still holds, including re-arm**

```text
  C3: unchanged-set stop #1..#4 -> (none - ADVISORY)      # already yielded
      after Manager REPLACES the in-progress set -> block   <== RE-ARMED at full strength
```

Genuine in-scope, in-flight, losable work blocks three times with escalating specificity, then
yields; changing the in-progress set resets it. Convergence never requires the lane to mutate
Manager-owned task state — proven by the unchanged `md5` in C1.

## Test fixtures — scrutinized hard; **clean**

Extracted every `test(...)` body by balanced-paren matching at all three revisions:

```text
=== 58732e6 (round-1 reviewed) -> f3a2b77 (this correction) ===
  tests: 30 -> 44
  *** TESTS REMOVED: none
  tests ADDED: 14
  bodies CHANGED: 0                 <== this round bent nothing
  @Skip / skip: NONE

=== 6c002a3 (pre-loop baseline) -> f3a2b77 ===
  tests: 18 -> 44
  *** TESTS REMOVED: none
  bodies CHANGED: 4                 (all from round 1, already certified)
```

The four bodies changed since `6c002a3` were diffed individually. **Not one `expect(...)` was
altered, added or removed** — only fixture *data*:

```text
  an in_progress task DOES still trigger the guard
    content: 'Rewrite the parking shell adapters'  ->  '... (worktree ${laneDir.path})'
    + laneWorktree: laneDir.path                    (+3 explanatory comment lines)
  a legacy in_progress task still trips the guard
    writeState(stateDir, legacy)  ->  writeState(stateDir, legacy(laneDir.path)); + laneWorktree
  the guard names checkpoint-and-stop as a third legal remedy
    '$_inProgressMarker'  ->  explicit '- [~] ... (worktree ${laneDir.path}) **(in progress)**'; + laneWorktree
  a legacy state file with no parked section still parses
    cwd: dir('laneA')  ->  cwd: laneDir
```

Those are the disclosed round-1 changes the round-1 re-review already certified as semantically
necessary (a task naming no lane belongs to the Manager). The complementary negative tests were added,
not swapped. Net coverage 18 -> 44; nothing deleted, skipped or weakened.

---

# PART 3 — Robustness re-check on the new code paths

## Always exits 0 — 22 cases, including every new path

```text
  baseline (fresh ledger)                        exit=0
  AEF_GUARD_MAX_BLOCKS=not-a-number              exit=0
  AEF_GUARD_MAX_BLOCKS=0 (floor to 1)            exit=0
  AEF_GUARD_MAX_BLOCKS=-5                        exit=0
  AEF_GUARD_MAX_BLOCKS=1e9                       exit=0
  AEF_GUARD_SESSION_ID empty (-> shared)         exit=0
  AEF_GUARD_STATE_DIR empty (-> STATE_DIR)       exit=0
  ledger dir UNWRITABLE (parent is a file)       exit=0
  ledger dir path is a FILE                      exit=0
  malformed state file                           exit=0 bytes=0
  missing state file                             exit=0 bytes=0
  cwd NOT a git repo                             exit=0
  LANE_DIR unset, no git                         exit=0 bytes=0
  python3 ABSENT (absolute /bin/sh, no PATH)     exit=0
  STATE_DIR unset entirely                       exit=0
  LANE_DIR contains quotes/$()/backticks         exit=0
  load: cwd NOT a git repo                       exit=0
  load: LANE_DIR with shell metachars            exit=0
  save: malformed stdin / empty stdin / non-string status / empty todos   exit=0 x4
  stderr on the normal blocking path             0 bytes
```

The fail-safe branch (`check-task-state.sh:362-373`) is the only new exit and it ends in `sys.exit(0)`;
every failure of the new ledger code is wrapped in `except Exception` (`:347`).

## Shell-quoting / injection safety — no new surface

```text
  newline forging an - [~] line         check exit=0 decision=block      load exit=0 marker=none
  CR forging a heading                  check exit=0 decision=SILENT     load exit=0 marker=none
  backtick + $(id) + semicolon          check exit=0 decision=block      load exit=0 marker=none
  ANSI escape                           check exit=0 decision=block      load exit=0 marker=none
  pipe into a shell-looking term        check exit=0 decision=block      load exit=0 marker=none
  ' ; touch /tmp/AEF_PWNED_MARKER ; echo '  check exit=0 decision=block  load exit=0 marker=none

  marker file created? NO
```

`STATE_FILE`, `LANE_DIR`, `GUARD_DIR`, `MAX_BLOCKS`, session are passed to `python3 -c` as `argv`, and
the program body is single-quoted; `AEF_TASK_ID` is read from the environment only. The ledger
filename is `sha256(...).hexdigest()` and the key is `os.urandom(32).hex()`, so no attacker-controlled
string reaches a path. `STATE_FILE`/`GUARD_DIR` reach the filesystem only as whole argv elements.
`_term_matches`/`_component_char`/`_path_char` are pure string functions.

## LOW-4(b) re-assessed — **FIXED, not deferred**

The correction folded content to one line at the single point where it is read
(`save-task-state.sh:112-122,136`). Before/after through the real script:

```text
  payload "harmless heading\n- [~] Forged lane work (worktree <lane>) **(in progress)**" (in_progress)
    58732e6: '- [~]' lines in the file: 2 ; lines equal to a forged '- [~] Forged lane work ...': 1
    f3a2b77 : '- [~]' lines in the file: 1 ; lines equal to a forged '- [~] Forged lane work ...': 0

  payload "first part\r\n# Completed Tasks\r\n- [x] forged done" (pending)
    58732e6: '# Completed Tasks' headings: 2   (forged a second section)
    f3a2b77 : '# Completed Tasks' headings: 1   (unforgeable)

  Ordinary titles (in_progress / human-gated / pending / completed round-trip):
    diff old vs new -> IDENTICAL (folding does not alter any ordinary title)
```

The justification I was asked to judge on merit is stronger than the one offered: the fix is real,
structural, and the only cost is that an embedded newline becomes a space in a title. Judge: good fix.

---

# PART 4 — Mutation testing of the correction's own new logic

Isolated copy of the tree at `f3a2b77`, each new behaviour broken, suite re-run there. Baseline of the
copy first: `00:07 +44: All tests passed!`. Twelve probes — nine of the implementer's plus three of
mine chosen to attack the properties this round actually turned on.

```text
  probe  target broken                                                             kill status
  -----  ------------------------------------------------------------------------  -----------
  M1     boundary fix reverted to the "" sentinel (BOTH adapters)                 KILLED (4 tests)
  M2     basename component_only separator rule removed (BOTH adapters)           KILLED (2 tests)
  M3     fail-safe removed (ledger_ok = True on write failure)                     KILLED (2 tests)
  M4     session scoping removed (filename key + HMAC payload + record field)      KILLED
  M5     HMAC signature verification removed                                       KILLED
  M6     one_line() content folding removed from save                              KILLED (2 tests)
  M7     one character differs in load's matcher region                            KILLED
  M8     task_content() status-marker stripping removed from load                  SURVIVED
  M9     AEF_TASK_ID session fallback removed                                      KILLED
  M10    ledger default reverted to ${TMPDIR:-/tmp}/aef-task-guard                 KILLED
  M11    ledger_note removed from the emission == 1 branch                          KILLED
  M12    yield branch disabled (guard would block forever)                         KILLED (2 tests)
```

No test shipped that passes with its target deleted. **M8 is the only survivor**, exactly as the
implementer disclosed — and I did not take that on trust. I built a 403-entry adversarial corpus
(6 base strings x 21 templates x 4 status markers, including sibling prefixes, `/private` forms,
backticks, `$(id)`, embedded newlines, `.bak` suffixes) and ran the pristine and M8-mutated
`load-task-state.sh` over every entry:

```text
  corpus size: 403   parse errors: 0   in-scope: 120   out-of-scope: 283
  divergences pristine vs M8-mutated: 0
```

The survival claim is independently true: with the corrected boundary rule, `*`, `(`, `)`, space and
`#` are neither path nor component characters, so leaving the status marker attached cannot move any
classification. It is kept as structural parity insurance, documented as such. Non-blocking (**NB-6**).

---

# PART 5 — Validation I re-ran independently at `f3a2b77`

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart analyze cli` | pass | `Analyzing cli...` / `No issues found!` (exit 0) |
| `dart test cli` (**full suite**) | pass | `01:12 +216: All tests passed!` (exit 0) |
| `dart test test/task_state_adapter_test.dart` | pass | `00:07 +44: All tests passed!` |
| `dart run cli/tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138` (exit 0) |
| `dart format --output=none --set-exit-if-changed cli/bin cli/lib cli/test/task_state_adapter_test.dart` | pass | `Formatted 21 files (0 changed)` (exit 0) |
| `dart run cli/tool/compute_brick_hash.dart` | pass | `2bfe00afb542be9642c2afbbafc6dc914109c0b553559ee539cb25014a444648` |
| Brick hash registered for the CURRENT brick | pass | `cli/lib/src/commands.dart:998-999` maps `471f92e…` -> exactly `2bfe00af…` |
| Prior entries preserved (ADD, not replace) | pass | 8 `knownHashes` entries; all 7 earlier intact, `471f92e` appended immediately before the future-entries comment (`:1000`) |
| `frameworkEmbeddedRevision` consistency | pass | `cli/lib/src/version.dart:16` = `471f92efa5ed11b2d221c01bf2e62f0c92488048`, which **is** a `knownHashes` key |
| Brick unchanged by the registration commit | pass | brick tree at `471f92e` vs at `f3a2b77` -> `BRICK IDENTICAL` |
| Precedent shape `b625ee7` | pass | `commands.dart \| 2 ++`, `version.dart \| 2 +-`; same shape |
| Real `bootstrap`, `FRAMEWORK_BRICK_PATH` set => `_validateBrickIntegrity` active | pass | `[OK] bootstrap: BOOTSTRAP_COMPLETE` / `Revision: 471f92e…` / `Manifest written with 101 artifacts` / `exit_category=SUCCESS exit_code=0` |
| Negative control: 1 byte appended to the brick, committed so the dirty-tree gate passes | pass (rejected, as intended) | `BOOTSTRAP_BLOCKED` … `Expected hash: 2bfe00af…, Actual hash: a574fc77…`; target dir left with 0 entries |
| Post-bootstrap installed adapters vs brick | pass | `check/load/save-task-state.sh` + `README.md` all `IDENTICAL` |
| Installed product-repo adapter, REGRESSION-1 shape | pass | `decision=block` (was `SILENT - NOT GUARDED` at `58732e6`) |
| Installed product-repo adapter, unwritable ledger (`chmod 555`) x5 | pass | 5/5 `decision=(none - NOT BLOCKING)`, note present |
| Installed product-repo adapter, issue-#7 scenario x6 | pass | 6/6 `exit=0`, 0 bytes |
| Brick-vs-mirror discipline | pass | `diff -r framework/templates/__brick__/.agents .agents` -> `ALL_IDENTICAL`; **no** `.claude/`, `.junie/`, `.opencode/`, root `.agents/` or brick `.agents/` entry in the correction diff |
| Check/load parity, 16 realistic shapes | pass | 0 divergences (was 3 of 9) |
| HIGH-1 negatives + nested subpaths | pass | siblings out, nested in |
| Fail-safe, 6 unwritable shapes | pass | all non-blocking, note visible, `exit=0` |
| Session scoping / re-dispatch | pass | re-dispatched lane's first stop -> `block` |
| Pre-seeding the counter | pass | first stop -> `block`, rejection note visible |
| LOW-4(b) forging | pass | 1 forged task line before, 0 after; 2 headings before, 1 after |
| Always-exit-0 matrix, 22 cases | pass | every case `exit=0` |
| Injection probes, 6 payloads | pass | no marker file created, all `exit=0` |
| Mutation probes M1-M12 | pass | 11 KILLED, 1 SURVIVED and independently confirmed neutral |
| Fixture bodies `58732e6 -> f3a2b77` | pass | 0 changed, 0 removed, 14 added |
| `git diff --diff-filter=D 58732e6..f3a2b77` | pass | empty |
| Linux execution of the suite | **NOT_RUN** | no Linux host available; see below |

### Linux `NOT_RUN` — assessment

No Linux host exists in this environment, so the suite was not executed on Linux and I report
`NOT_RUN`, not `pass`. The changed logic this round is platform-independent by construction:
`_component_char` / `_path_char` / `_is_separator` / `_term_matches` are pure Python string
operations; the new ledger code uses `os.makedirs`, `os.urandom`, `hmac`, `hashlib` and POSIX file
opens, with no platform-dependent path handling introduced. The prior round's Linux-shaped risk — the
default ledger path being world-shared `/tmp` on Linux — **is exactly what this correction removed**:
the default is now `$AEF_STATE_DIR`, project-private and per-user, which is strictly better on Linux
than on the host I could test. `ubuntu-latest` is in the CI matrix and
`test/task_state_adapter_test.dart` is in both the `dart format` and `dart test` lines. macOS-only
execution is acceptable for this change.

---

# PART 6 — Files touched

`/Users/alkebut/air-aef-wt/parking/re-review2.md` only. This lane is read-only with respect to
production code; no commit, no push, no edit to any reviewed file. The reviewed worktree was never
used as a scratch tree — every reproduction, mutation tree, bootstrap and tamper control ran in a
throwaway tree under `$TMPDIR/opencode/aef-rereview2`.

---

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
FRAMEWORK_REVISION: f3a2b77a22fa96d7b96fbe31e997b23a6f57268c
```

---

## What is genuinely good here — preserve it in any future round

- The **predicate** was fixed, not the message. Both blockers were root-caused to a specific line
  (`"" in "-_."` being `True`) and a specific missing branch, then fixed at those lines.
- **Convergence was made independent of writeability.** This is the deepest structural change in the
  whole issue-#7 history: `if not ledger_ok` degrades to a non-blocking advisory with a visible
  reason. It makes the original defect unrepresentable rather than merely unlikely, and it degrades
  in the *safe* direction on every path I could break it.
- The ledger move follows the approved decision literally, and the *reasoning* is written into the
  code at the site (`check-task-state.sh:62-80`) so no future lane re-litigates it.
- **Zero existing test bodies were touched this round** while 14 were added. Given that prior rounds
  repeatedly bent fixtures, that is the single most trustworthy signal in this report.
- The two surviving mutation probes (M4a/M4b redundancy, M8 behavioural redundancy) were disclosed
  unprompted rather than hidden. I confirmed M8 independently over 403 corpus entries rather than
  taking the claim.
- The low-urgency `shared`-session fallback was reported by the implementer as a known weakness
  rather than papered over.
- The prose in `README.md` now explains *why* each rule exists, including the `"" in "-_."` trap. A
  future maintainer is far less likely to reintroduce it.

---

## Unresolved issues and blockers

**Blockers: none.** Both handed-in `REACHES_IMPLEMENTATION` findings are closed. No new
`REACHES_IMPLEMENTATION` defect was introduced by this correction.

Non-blocking, recorded for `non_blocking_followups[]`:

1. **NB-1 — `EVIDENCE_HYGIENE` — one cell of the README scope table is contradicted by the code.**
   `framework/templates/__brick__/scripts/aef/README.md:82`, bare-worktree-basename row, left-edge
   cell reads *"**must be `/` or `\`** (a path component), or start of text"*. The code
   (`check-task-state.sh:210-211`, `load-task-state.sh:178-179`) is
   `if component_only and (idx == 0 or not _is_separator(text[idx - 1])): ok_before = False` — i.e.
   **no** start-of-text exception; `idx == 0` is explicitly rejected. Isolated reproduction, left edge
   satisfied on the right:

   ```text
     basename at offset 0  ("parking CI lane", lane = .../wt/parking)  -> OUT
   ```

   Every other row of the table and every other README claim I checked is accurate. The code and the
   code comment (`check-task-state.sh:167-171`) agree with each other and the code is right; this is a
   one-cell documentation defect in the very table whose purpose is to stop exactly this misreading.
   Fix: delete `, or start of text` from that cell.
   *Why not a blocker:* it is a shipped-markdown precision issue; it cannot change what the shipped
   adapters do, and no required gate depends on it.

2. **NB-2 — `EVIDENCE_HYGIENE` — the convergence ledger grows without bound and is never pruned.**
   `check-task-state.sh` creates one `lane-<hash>` file per `(lane worktree, state file, session)` and
   contains zero `remove`/`unlink`/`rmtree` calls. Measured: 40 distinct sessions -> 41 entries,
   164 KiB. This is newly persistent: the old `/tmp` location was OS-reaped. It is a direct and
   accepted consequence of the approved human decision, it is disclosed nowhere as a cleanup
   expectation, and it cannot change what the guard does — the guard reads exactly one file by a name
   derived from its inputs. Suggest either a README note that the directory is machine-local and
   should be gitignored, or opportunistic pruning of records older than N sessions.

3. **NB-3 — `EVIDENCE_HYGIENE` — the ledger adds untracked files, including key material, to a
   product repo that ships no `.gitignore`.** `<product>/.devin/aef-task-guard/guard.key` is `0600`
   and is written by the hook inside the project tree. The directory was already untracked noise
   (`task-state.md` lives there), so this adds two entries to an already-untracked directory, and the
   bootstrapped product repo ships no `.gitignore` at all. A careless `git add -A` could commit the
   key, which would only weaken the local anti-pre-seed property — no deadlock, no correctness
   failure. `README.md` never mentions gitignoring `.devin/`. Suggest one line in the ledger section.

4. **NB-4 — `EVIDENCE_HYGIENE` — the `shared` session fallback (implementer's own Unresolved #1),
   confirmed real and bounded.** With neither `AEF_GUARD_SESSION_ID` nor `AEF_TASK_ID` set, a
   re-dispatched lane inherits the previous session's yield and its **first** stop is non-blocking:

   ```text
     no session id, stop #1..#3 -> block ; #4,#5 -> (none - ADVISORY)
     Manager re-dispatches the SAME worktree + SAME unfinished task, still no session id
     re-dispatched stop #1 -> (none - ADVISORY)
     re-dispatched stop #2 -> (none - ADVISORY)
   ```

   Nothing in the framework sets either variable — `grep -rn AEF_TASK_ID` finds only the adapters and
   the tests; hook wiring is product-side by design. So this is the realistic default. The consequence
   is a **yield, not a deadlock**: the guard fails open, the findings are still emitted as an
   advisory, and the lane can end its turn. That is the safe direction. It is disclosed in both the
   code comment (`check-task-state.sh:84-100`) and `README.md:157-163`. Non-blocking; correctly
   reported rather than hidden. Worth noting the guard is a *protection* mechanism, so losing it for
   one re-dispatch means the lane may end its turn with unfinished in-scope work — which the Manager's
   task list and the lane's `**Unresolved issues**` section already surface.

5. **NB-5 — `EVIDENCE_HYGIENE`, pre-existing, not introduced this round — `_(none)_` placeholders are
   bucketed as tasks.** When the state file is produced by `save-task-state.sh` with empty sections,
   its literal `_(none)_` lines are not matched by `TASK_LINE`, so `load-task-state.sh:220-227` files
   them under *"OUT OF SCOPE — Manager-owned, do not act"*, rendering two stray `_(none)_` entries.
   Reproduced identically at `58732e6`. Cosmetic, advisory-only, bounded.

6. **NB-6 — `EVIDENCE_HYGIENE` — `task_content()` is unpinned (probe M8 survived).** Independently
   confirmed behaviourally neutral over a 403-entry adversarial corpus (0 divergences). Kept
   deliberately as structural parity insurance and documented as such. Not a defect.

7. **Not touched by this round, confirmed still true:** LOW-4(a) (an unrecognised host status falls
   through to actionable `- [ ]`); pending items are not content-gated;
   `subtask-prompt.md:151-152`'s *"escalates and then stops blocking instead of looping"* is now
   accurate again because the fail-safe guarantees a non-blocking degradation — verified, and that
   file is byte-unchanged by this correction.

8. **Linux suite execution `NOT_RUN`** — no Linux host. Assessed acceptable above; the one
   Linux-shaped risk this branch carried was the thing the correction removed.

9. No Human Decision ids are needed. The one consequential decision in this round (ledger
   placement) was already approved and was implemented as instructed, not re-litigated.

---

## Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - docs/, learnings, and any product-repository lane
  - any lane not touching framework/templates/__brick__/scripts/aef/** or cli/lib/src/{commands,version}.dart
PROHIBITED_PARALLEL_WORK:
  - a second lane touching framework/templates/__brick__/scripts/aef/** — races the NB-1 doc fix
  - any lane hand-editing framework/templates/__brick__/.agents/ or a generated mirror
    (.agents/, .claude/, .junie/, .opencode/) — races generate_platform_adapters.dart and trips
    PLATFORM_ADAPTERS_IN_SYNC
  - a lane editing cli/lib/src/commands.dart or cli/lib/src/version.dart — same brick-hash
    registration region; f3a2b77 has already registered this brick
  - integration (merge) — until this verdict is consumed
```

---

## Cleanup confirmation

- [x] All processes started by this lane have finished (the background `dart test` completed:
      `01:12 +216: All tests passed!`).
- [x] Temporary artifacts removed: the entire scratch tree under
      `$TMPDIR/opencode/aef-rereview2` — reproduction state dirs, guard ledgers, the 403-entry corpus,
      the mutation tree, the pristine/m8 trees, the clean `f3a2b77` snapshot repo, two bootstrapped
      product repos, the tampered-brick commit and its revert. Every probe redirected
      `AEF_GUARD_STATE_DIR` into that tree.
- [x] Reviewed worktree unmodified: `git status --porcelain` shows only the five pre-existing
      untracked lane reports plus this report; `git rev-parse HEAD` is still
      `f3a2b77a22fa96d7b96fbe31e997b23a6f57268c`. The bootstrap and tamper controls ran in a throwaway
      `git archive` copy precisely so that the reviewed worktree never had to be cleaned.
- [x] No commit, no push, no amend, no rebase, no edit to any production file, no file modified
      outside `OWNED_PATHS` (this report only).

---

## Recommended next action

`MERGE` — consume this verdict, carry NB-1 through NB-6 as `non_blocking_followups[]` to merge.
NB-1 is a one-cell README edit and is worth folding into any touch of that file; NB-2/NB-3 are best
handled together as one README note about the ledger directory being machine-local and gitignored.

---

RESULT: APPROVE_CORRECTIONS
