# Subtask Report — Correction lane, round 2 (regressions from the focused re-review of `58732e6`)

## Mandatory header

```yaml
RESULT: CORRECTION_COMPLETE
TASK_ID: GH7-LANE-PARKING
TASK_TYPE: correct
FEATURE: Fix REGRESSION-1 (boundary matcher) and REGRESSION-2 (ledger-dependent convergence) introduced by the round-1 correction
WORKTREE: /Users/alkebut/air-aef-wt/parking
BRANCH: fix/lane-parking-deadlock
BASE_SHA: 58732e6
HEAD_SHA: f3a2b77
COMMITTED: YES
CORRECTED_FROM_HEAD: 58732e658abe3afdcd06b8bee65f982012a359f8
READY_FOR_FOCUSED_REVIEW: YES
```

---

## 1. Provenance — verified before writing anything, not taken on trust

```text
$ git -C /Users/alkebut/air-aef-wt/parking rev-parse --abbrev-ref HEAD
fix/lane-parking-deadlock                          == required BRANCH    OK

$ git -C /Users/alkebut/air-aef-wt/parking rev-parse HEAD
58732e658abe3afdcd06b8bee65f982012a359f8          == required BASE_SHA  OK

$ git -C /Users/alkebut/air-aef-wt/parking status --porcelain=v1
?? re-review.md
?? report-correction.md
?? report-prose.md
?? report.md
?? review.md                                       (pre-existing, Manager-supplied; untracked)
```

Isolation pre-flight passed on both required assertions, so the lane proceeded. Nothing under
`58732e6` or below it was amended, rebased or rewritten — the correction is two new commits on top:

```text
$ git log --oneline -4
f3a2b77 chore(cli): register 471f92e brick hash and embedded revision
471f92e fix(brick): correct the boundary matcher and make convergence fail-safe
58732e6 chore(cli): register dbcde7b brick hash and embedded revision     <- reviewed HEAD, untouched
dbcde7b fix(brick): correct falsified stop-guard claim in subtask-prompt Terminal step
```

Git-derived diffstat for the correction (`58732e6..f3a2b77`):

```text
 cli/lib/src/commands.dart                                    |   2 +
 cli/lib/src/version.dart                                     |   2 +-
 cli/test/task_state_adapter_test.dart                        | 605 ++++++++++++++++++--
 framework/templates/__brick__/scripts/aef/README.md           | 130 ++++++----
 framework/templates/__brick__/scripts/aef/check-task-state.sh | 259 +++++++++++-----
 framework/templates/__brick__/scripts/aef/load-task-state.sh  |  75 ++++--
 framework/templates/__brick__/scripts/aef/save-task-state.sh  |  22 ++
 7 files changed, 1095 insertions(+), 76 deletions(-)

$ git diff --diff-filter=D --name-only 58732e6..f3a2b77   ->  (empty; no file deleted)
```

### Ownership

Every path written is inside the declared `OWNED_PATHS`. No generated tree was hand-edited;
`framework/templates/__brick__/.agents/**` was not touched at all this round (it was already
corrected at `dbcde7b`), and `docs/engineering/dispatch/**` was not touched.

---

## 2. What changed and why

### REGRESSION-1 — the boundary matcher never matched a term at the start or end of the text

**Root cause confirmed by direct reproduction against the shipped code.** `"" in "-_."` is `True`
in Python, so the `""` sentinel used for "there is no adjacent character" was classified as a
*component character*, `not extends("")` was `False`, and every term anchored at offset 0 or at
end of text was rejected.

Matcher-level probe against the code extracted from `58732e6` (`lane = .../wt/parking`):

```text
### check-task-state.sh @ 58732e6
  IN   This lane (worktree .../wt/parking)
  OUT  Worktree: .../wt/parking                  <- should be IN  (ends with the lane path)
  OUT  .../wt/parking                            <- should be IN  (content IS the path)
  OUT  Rewrite the adapters | Worktree: .../wt/parking
  OUT  parking CI                                <- should be IN  (basename at offset 0)
  OUT  parking (lane)                            <- should be IN  (basename at offset 0)
  IN   .../wt/parking/nested
  IN   .../wt/parking/sub/dir
  OUT  Sibling (worktree .../wt/parking-2)
  OUT  parking2
  OUT  .../wt/parking_old
  OUT  Fix lane-parking deadlock for GH-7
  OUT  An unassigned Manager task
```

**Fix.** Test for the missing neighbour instead of passing a sentinel, in both adapters:

```python
ok_before = idx == 0 or not extends(text[idx - 1])
ok_after = end >= len(text) or not extends(text[end])
if ok_before and ok_after:
    return True
```

The rule now covers three term kinds, and the code says why in the comment above the block:

| Term | Left edge | Right edge |
|---|---|---|
| full worktree path (+ `realpath`) | not a path char, **or start of text** | not a path char, **or end of text** |
| bare worktree basename | **must be `/` or `\`** | not a component char, or end of text |
| `AEF_TASK_ID` | not a component char, or start of text | not a component char, or end of text |

**The basename restriction was not in the original brief — it was forced by the fix, and it is
reported here rather than buried.** Once the boundary defect was corrected, a worktree called
`lane` claimed the Manager task `PartnerHub CI lane`, which is issue #7's loop all over again.
I hit this immediately because the *existing, re-review-endorsed* test
`an in_progress task belonging to the Manager does NOT block this lane`
(`cli/test/task_state_adapter_test.dart:413-447`) uses `dir('lane')` as the lane worktree. The
basename term's only job is bridging `/var/wt/parking` against `/private/var/wt/parking`, and in
that job it always sits behind a separator, so the restriction costs nothing real and keeps that
test green. It is pinned by a new test and killed by mutation M2.

**Parity.** The matcher block in each adapter is now delimited by identical
`# BEGIN lane-scope matcher - byte-identical in every task-state adapter` /
`# END lane-scope matcher` markers:

```text
lane-scope matcher region sha256 (check): f201f09214f5972c ... (recomputed at HEAD, see §6)
lane-scope matcher region sha256 (load) : same
BYTE-IDENTICAL: True
```

`load-task-state.sh` additionally strips the trailing status marker before matching
(`task_content()`), because `check-task-state.sh` has always matched the task *content* with that
marker removed — the structural cause of the 3-of-9 divergence the re-review measured.

**Reproduction, before and after, end to end through the adapters** (task text ends with the lane
worktree path, plus a `pending` item ending with it):

```text
================ REGRESSION-1 BEFORE (58732e6) ===============
  check  bytes=0    decision=SILENT - NOT GUARDED
  load   Rewrite the adapters     -> in-scope
  load   Finish the pending item  -> OUT OF SCOPE (Manager-owned, do not act)

================ REGRESSION-1 AFTER  (f3a2b77) ===============
  check  bytes=1056 decision=block
  load   Rewrite the adapters     -> in-scope
  load   Finish the pending item  -> in-scope
```

The `pending` bucket is back to what `6c002a3` produced, i.e. the regression against `6c002a3` the
re-review measured is undone.

**Boundary semantics at HEAD — all 12 shapes, both adapters, 0 mismatches:**

```text
--- check-task-state.sh ---
 IN   ok   parenthesised - the shape the suite uses        This lane (worktree .../wt/parking)
 IN   ok   ENDS with the lane path (REGRESSION-1)           Worktree: .../wt/parking
 IN   ok   content IS the lane path (REGRESSION-1)          .../wt/parking
 IN   ok   sentence ending in the path (REGRESSION-1)       Rewrite the adapters | Worktree: .../wt/parking
 IN   ok   nested subpath still in scope                   .../wt/parking/nested
 IN   ok   deeper nested subpath still in scope            .../wt/parking/sub/dir
 IN   ok   basename bridges a differently spelled path     Fix /other/wt/parking CI
 OUT  ok   dash sibling                                    Sibling lane, Worktree: .../wt/parking-2
 OUT  ok   glued sibling                                   Sibling lane, Worktree: .../wt/parking2
 OUT  ok   underscore sibling                              Sibling lane, Worktree: .../wt/parking_old
 OUT  ok   prose lane-parking                              Fix lane-parking deadlock for GH-7
 OUT  ok   plain Manager task                              An unassigned Manager task
--- load-task-state.sh ---
 (identical, all 12)
  MISMATCHES: 0
```

HIGH-1 is not reopened: `parking-2`, `parking2`, `parking_old` and the prose `lane-parking` are all
still out, and nested subpaths are still in.

### REGRESSION-2 — convergence depended on a writable scratch file at a world-predictable `/tmp` path

**Fix, per the approved human decision.** The ledger moves to the Manager state directory, written
hook-side, reusing the `STATE_DIR` resolution the other two adapters already use:

```sh
GUARD_DIR="${AEF_GUARD_STATE_DIR:-$STATE_DIR/aef-task-guard}"
```

The rationale is encoded in a code comment at the site, because the previous rationale was a
misreading rather than a preference: the rule "a lane must not mutate Manager-owned task state"
binds the **lane agent**, not a **host hook**; `check-task-state.sh` is Manager-side infrastructure
invoked by the host, so writing convergence state under `STATE_DIR` is not a worktree-isolation or
`PROHIBITED_PATHS` violation. The same reasoning also settles *where inside* the project: the
project state directory is deterministic per project, writable by construction (the hook has just
read `task-state.md` from it), and is neither world-predictable nor shared between users.

Default location verified:

```text
<stateDir>
<stateDir>/aef-task-guard
<stateDir>/aef-task-guard/lane-b17bb5a1ec2125de
<stateDir>/aef-task-guard/guard.key
<stateDir>/task-state.md
```

Three further properties, each pinned by a test:

**(a) Fail-safe.** If the ledger cannot be written for any reason the guard emits **no `decision`
key at all** — a non-blocking advisory that still names the findings and carries a visible note —
instead of repeating an identical block forever. This is the invariant that makes the original
defect unrepresentable. `ledger_note` is appended on every emission path including `emission == 1`.

```text
================ REGRESSION-2 BEFORE (58732e6) — ledger dir chmod 555 ================
  #1 exit=0 bytes=1057 sha=c782b981f940 decision=block                  note_emitted=0
  #2 exit=0 bytes=1057 sha=c782b981f940 decision=block                  note_emitted=0
  #3 exit=0 bytes=1057 sha=c782b981f940 decision=block                  note_emitted=0
  #4 exit=0 bytes=1057 sha=c782b981f940 decision=block                  note_emitted=0
  #5 exit=0 bytes=1057 sha=c782b981f940 decision=block                  note_emitted=0
  #6 exit=0 bytes=1057 sha=c782b981f940 decision=block                  note_emitted=0

================ REGRESSION-2 AFTER  (f3a2b77) — ledger dir chmod 555 ================
  #1 exit=0 bytes=891  sha=94965d1edea0 decision=(none - NOT BLOCKING) note_emitted=1
  #2 exit=0 bytes=891  sha=94965d1edea0 decision=(none - NOT BLOCKING) note_emitted=1
  #3 exit=0 bytes=891  sha=94965d1edea0 decision=(none - NOT BLOCKING) note_emitted=1
  #4 exit=0 bytes=891  sha=94965d1edea0 decision=(none - NOT BLOCKING) note_emitted=1
  #5 exit=0 bytes=891  sha=94965d1edea0 decision=(none - NOT BLOCKING) note_emitted=1
  #6 exit=0 bytes=891  sha=94965d1edea0 decision=(none - NOT BLOCKING) note_emitted=1
```

The actual emitted payload on attempt #6, unwritable ledger:

```text
decision key present: False
TASK-STATE ADVISORY (this guard is NOT blocking).

These in-progress task(s) are scoped to THIS lane and are not completed:
- Rewrite the adapters (worktree .../lane)

Normally this guard asks you to reconcile them, escalates with different wording, and then stops
blocking. It cannot record that escalation, so it will not block at all - see the note below.
Nothing is being asked of you that the task list forbids.
Note: this guard cannot record its repetition state (no writable .../ro), so it cannot safely limit
how often it repeats. Rather than risk an identical block loop with no way to converge, it does not
block at all. Make that directory writable, or point AEF_GUARD_STATE_DIR somewhere writable, to
restore blocking.
```

The repeated payload is byte-identical, and that is deliberate and harmless: it carries no
`decision` key, so the host never re-prompts the lane to stop. Only a `decision: block` can loop.

**(b) Session scoping.** The ledger key is `(lane worktree, state file, session)` and the session is
`AEF_GUARD_SESSION_ID` → else `AEF_TASK_ID` → else `shared`. `$PPID` is deliberately *not* used and
the reason is in the code: a host that runs hooks through a transient `sh -c` would hand out a fresh
id per invocation, which pins the emission at 1 and reproduces the identical-block loop this design
exists to prevent.

```text
  session-1 stop #1 -> block
  session-1 stop #2 -> block
  session-1 stop #3 -> block
  session-1 stop #4 -> (none - ADVISORY)
  --- Manager re-dispatches the SAME worktree, SAME unfinished task, fresh session ---
  session-2 stop #1 -> block   <-- must NOT be pre-suppressed
  session-2 stop #2 -> block
  --- new dispatch id (AEF_TASK_ID) ---
  TASK-2 stop #1    -> block
  --- session-1 continues its own sequence (already yielded) ---
  session-1 stop #5 -> (none - ADVISORY)
  ledger records (one per session): 3  + guard.key
  guard.key mode: -rw-------
```

**(c) Integrity.** The record is `<magic> <fingerprint> <count> <session> <HMAC-SHA256>` signed with
a `0600` key minted beside it (`O_EXCL`, `os.urandom(32)`). A record that does not verify is
treated as absent — full strength — and the emitted note says so.

```text
  real record: AEFGUARD2 d12a805012c2942a 1 736861726564 41bc924d7cf68b92feec3e8acad59d11
  pre-seeded : AEFGUARD2 d12a805012c2942a 9999 736861726564 41bc924d7cf68b92feec3e8acad59d11
  first stop attempt -> decision=block
  rejected-record note visible: True
```

At `58732e6` the same seeding produced `decision=ADVISORY (suppressed on the FIRST attempt)`.

### LOW-4(b) — re-assessed, and **fixed** (it matters more now)

I fixed it. The Manager's reasoning for urgency is correct and the fix is three lines: the state
file *is* the control structure the other two adapters parse, so an unescaped newline in one title
could forge whole extra lines — including an `- [~] … **(in progress)**` line — and drive a lane
through its entire escalation window. `save-task-state.sh` now folds line breaks and control
characters to a space at the single point where task content is read, so every section is
structurally unforgeable. Ordinary titles are byte-identical.

```text
  payload: "harmless heading\n- [~] Forged lane work **(in progress)**"  (status in_progress)
  payload: "first part\r\n# Completed Tasks\r\n- [x] forged done"        (status pending)

BEFORE (58732e6 save-task-state.sh):
  in-progress task lines: ['- [~] harmless heading', '- [~] Forged lane work **(in progress)** **(in progress)**']
  '# Completed Tasks' headings: 2

AFTER (f3a2b77):
  in-progress task lines in the whole file: 1
    -> ['- [~] harmless heading - [~] Forged lane work **(in progress)** **(in progress)**']
  lines equal to a forged '- [~] Forged lane work **(in progress)**': 0
  '# Completed Tasks' headings in the file: 1
```

Also removed a dead variable (`count = str(len(mine))`, never read) in the block I rewrote.
Deliberately **not** done: LOW-4(a) (unrecognised host status falling through to actionable
`- [ ]`) and "pending items are not content-gated" — both are outside this round's findings and
changing them would be scope creep.

### No other behaviour was changed

`git diff` touches five brick files and two CLI files. The three pre-existing fixtures the previous
round bent are **byte-identical to the reviewed HEAD** — verified by extracting each test's own
`test(...)` body with balanced-paren matching:

```text
  fixture bodies, reviewed HEAD 58732e6 vs this round's HEAD:
    an in_progress task DOES still trigger the guard           BYTE-IDENTICAL (untouched this round)
    a legacy in_progress task still trips the guard            BYTE-IDENTICAL (untouched this round)
    the guard names checkpoint-and-stop as a third legal remedy BYTE-IDENTICAL (untouched this round)
```

(Test count 30 → 44; **no test deleted, skipped, `@Skip`ped or weakened.** The `6c002a3..58732e6`
fixture change was the previous round's disclosed and re-review-verified change; this round did not
touch it, and the three assertion sets remain exactly what the re-review certified.)

---

## 3. Re-verification of the fixes the re-review CONFIRMED working

All re-run at `f3a2b77`.

**V1 — the issue-#7 scenario: 12 stops, unchanging state file, no lane action, no Manager-state
mutation.**

```text
  #1  exit=0 bytes=0     decision=SILENT
  #2  exit=0 bytes=0     decision=SILENT
  ...                                    (12 of 12)
  #12 exit=0 bytes=0     decision=SILENT
  state md5 before=b3a942cf595e101ee442e29556694e82 after=b3a942cf595e101ee442e29556694e82
  -> lane mutated Manager state? NO
```

**V2 — residual worst case: genuinely in-scope, in-flight, losable work, 12 stops.**

```text
  distinct emission hashes: 12 of 12   (no two consecutive emissions byte-identical)
```

**V3 — not toothless: a changed in-progress set re-arms the guard at full strength.**

```text
  after Manager replaced the set -> decision=block
```

**V4 — boundary negatives and nested subpaths:** see the 12-shape table in §2. Zero mismatches.

**Always-exit-0 matrix (16 cases), re-run after the rewrite:**

```text
  baseline (fresh ledger)                     exit=0
  AEF_GUARD_MAX_BLOCKS=not-a-number           exit=0
  AEF_GUARD_MAX_BLOCKS=0                      exit=0
  AEF_GUARD_MAX_BLOCKS=-5                     exit=0
  AEF_GUARD_MAX_BLOCKS=1e9                    exit=0
  ledger dir UNWRITABLE (parent is a file)   exit=0
  ledger dir path is a FILE                   exit=0
  AEF_GUARD_STATE_DIR empty (-> STATE_DIR)    exit=0
  malformed state file                        exit=0
  missing state file                          exit=0
  cwd NOT a git repo                          exit=0
  LANE_DIR unset, cwd not git                 exit=0
  python3 ABSENT (absolute /bin/sh, no PATH)  exit=0
  load: cwd NOT a git repo                    exit=0
  save: malformed stdin                       exit=0
  save: non-string status / empty todos       exit=0
```

---

## 4. Mutation probes — kill status of every new behaviour

The previous round shipped a test that passed with its target deleted. Each new behaviour was
therefore mutated in an isolated copy of the tree and the suite re-run there. Baseline of the copy
first: `00:13 +44: All tests passed!`.

| Probe | Target deleted / broken | Kill status |
|---|---|---|
| **M1** | boundary fix, reverted to the `""` sentinel, **both** adapters | **KILLED** — 4 tests (`a term anchored at offset 0 or at end of text is in scope`, `a pending task ending in the lane path stays this lane own`, `a bare worktree basename is only a match behind a separator`, `check and load classify a shared corpus identically`) |
| **M2** | basename `component_only` separator rule, both adapters | **KILLED** — 2 tests (the new basename test **and** the pre-existing `an in_progress task belonging to the Manager does NOT block this lane`) |
| **M3** | the `if not ledger_ok` non-blocking degradation | **KILLED** — 2 tests (`an unwritable ledger degrades to a non-blocking advisory`, `an unwritable ledger never returns the guard to blocking`) |
| **M4** | session scoping removed from **all** layers (filename key + record field + HMAC binding) | **KILLED** — `a re-dispatched lane starts at full strength, not pre-suppressed` |
| **M4a** | session scoping removed from the record field only | **SURVIVED** — see note below |
| **M4b** | session scoping removed from the filename key only | **SURVIVED** — see note below |
| **M5** | HMAC signature verification | **KILLED** — `a pre-seeded repetition record cannot suppress the guard` |
| **M6** | `one_line()` content folding in `save-task-state.sh` | **KILLED** — 2 tests (newline forging, carriage-return forging) |
| **M7** | byte-identity of the matcher: one character differs in `load-task-state.sh` | **KILLED** — `the lane-scope matcher is byte-identical in every adapter` |
| **M8** | `task_content()` status-marker stripping in `load-task-state.sh` | **SURVIVED** — reported honestly, see note below |
| **M9** | `AEF_TASK_ID` used as the session fallback | **KILLED** — `a re-dispatched lane starts at full strength, not pre-suppressed` |

Two probes survived and both are reported rather than hidden:

* **M4a / M4b — session scoping is enforced redundantly, on purpose.** The session appears in the
  ledger *filename*, in the *record field*, and inside the *HMAC payload*. Removing any single one
  leaves the other two enforcing it, so behaviour is unchanged and the suite correctly stays
  green. That is defence in depth, not an unpinned behaviour: **M4**, which removes all three, is
  killed. I verified by hand that under M4/M4a/M4b session-2 genuinely still reaches emission 1 for
  a real reason (the remaining layer rejects the record) rather than because the test is inert.
* **M8 — `task_content()` is behaviourally redundant after the boundary fix.** With the correct
  boundary rule, leaving `**(in progress)**` attached cannot change any classification, because
  `*`, `(`, `)` and space are neither path nor component characters. No corpus entry can kill it.
  I kept it deliberately: it makes check/load parity *structural* rather than an accident of
  boundary semantics, and it is what would stop a future widening of `_component_char`/`_path_char`
  (e.g. adding `*`) from silently reintroducing the 3-of-9 divergence. It is documented as such in
  `README.md`. If the focused reviewer prefers zero unpinned code, deleting it is behaviour-neutral.

---

## 5. Validation results

All run at `HEAD_SHA = f3a2b77` unless noted. Verbatim output, not paraphrase.

| Command | Status | Evidence / note |
|---------|--------|-----------------|
| `dart analyze cli` | pass | `Analyzing ....` / `No issues found!` |
| `dart test cli` (full suite) | pass | `01:43 +216: All tests passed!` (exit 0; was +202 at `58732e6`, +14 new) |
| `dart test cli` — `test/task_state_adapter_test.dart` only | pass | `00:09 +44: All tests passed!` |
| `dart run cli/tool/generate_platform_adapters.dart --check` | pass | `PLATFORM_ADAPTERS_IN_SYNC: 138`, exit 0 |
| `dart format --output=none --set-exit-if-changed cli/bin cli/lib cli/test/task_state_adapter_test.dart` | pass | `Formatted 21 files (0 changed)`, exit 0 |
| `dart run cli/tool/compute_brick_hash.dart` | pass | `2bfe00afb542be9642c2afbbafc6dc914109c0b553559ee539cb25014a444648` / `Revision: 471f92e…` |
| Brick hash registered (ADD, not replace) | pass | 8 `knownHashes` entries; all 7 historical entries intact, `471f92e` appended immediately before the future-entries comment |
| `frameworkEmbeddedRevision` consistency | pass | `471f92efa5ed11b2d221c01bf2e62f0c92488048`, which **is** a `knownHashes` key |
| Precedent shape `b625ee7` | pass | `git show b625ee7 --stat` → `commands.dart | 2 ++`, `version.dart | 2 +-`; same shape used |
| Real `bootstrap`, `FRAMEWORK_BRICK_PATH` set ⇒ `_validateBrickIntegrity` active | pass | `[OK] bootstrap: BOOTSTRAP_COMPLETE` / `Revision: 471f92e…` / `Manifest written with 101 artifacts` / `exit_category=SUCCESS exit_code=0` |
| Negative control: 1 byte appended to the brick | pass (rejected, as intended) | `[BLOCKED] bootstrap: BOOTSTRAP_BLOCKED` … `Brick integrity validation failed for revision 471f92e…. Expected hash: 2bfe00af…, Actual hash: 6b176517…` — target dir left empty |
| Post-bootstrap installed adapters vs brick | pass | `check/load/save-task-state.sh` + `README.md` all `IDENTICAL` |
| Installed product-repo adapter, REGRESSION-1 shape | pass | `decision=block` (was `SILENT - NOT GUARDED` at `58732e6`) |
| Installed product-repo adapter, unwritable ledger (`chmod 555`) | pass | 5/5 `decision=(none - NOT BLOCKING)`, no `decision` key |
| Boundary matcher: 12 shapes × 2 adapters | pass | 0 mismatches; siblings out, nested in |
| Convergence: 12 stops, unchanged file, no lane action | pass | 12/12 silent; Manager state md5 unchanged |
| Convergence: 12 stops, in-scope in-flight work | pass | 12 distinct hashes |
| Non-toothless + re-arm | pass | changed set → `block` at full strength |
| Session scoping | pass | re-dispatched lane's first stop → `block` |
| Pre-seeding the counter | pass | first stop → `block`, rejection note visible |
| LOW-4(b) forging | pass | 1 forged task line before, 0 after; 2 headings before, 1 after |
| Mutation probes M1–M9 | pass | see §4; 8 KILLED, 3 SURVIVED and explained |
| Fixture bodies byte-identical to `58732e6` | pass | 3/3 `BYTE-IDENTICAL` |
| `git diff --diff-filter=D 58732e6..HEAD` | pass | empty; no test or file deleted |
| Brick-vs-mirror discipline | pass | `diff -r framework/templates/__brick__/.agents .agents` → `ALL_IDENTICAL`; no `.claude/`, `.junie/`, `.opencode/` or root `.agents/` file in the diff |
| Linux execution of the suite | **NOT_RUN** | No Linux host available. The new logic is platform-independent (pure Python string work, `os.urandom`, `hmac`, POSIX `makedirs`); `ubuntu-latest` is in the CI matrix and `test/task_state_adapter_test.dart` is already in both the format and test allow-lists, so the suite runs there. See Unresolved #3. |

---

## 6. Evidence (revision-pinned)

```yaml
EVIDENCE_REVISION: f3a2b77a22fa96d7b96fbe31e997b23a6f57268c
REVIEWED_HEAD (input): 58732e658abe3afdcd06b8bee65f982012a359f8
BRICK_CHANGING_COMMIT: 471f92efa5ed11b2d221c01bf2e62f0c92488048
BUILD_COMMAND: dart test . --timeout=180s   (in cli/)
SERVE_OR_RUN_COMMAND: dart run bin/framework.dart bootstrap --target <dir>   (in cli/)
ENVIRONMENT / BASE_URL: macOS (darwin), zsh; Dart SDK per cli/pubspec; python3 present
ARTIFACTS:
  - framework/templates/__brick__/scripts/aef/check-task-state.sh
  - framework/templates/__brick__/scripts/aef/load-task-state.sh
  - framework/templates/__brick__/scripts/aef/save-task-state.sh
  - framework/templates/__brick__/scripts/aef/README.md
  - cli/test/task_state_adapter_test.dart
  - cli/lib/src/commands.dart
  - cli/lib/src/version.dart
  - report-correction2.md   (this report)
```

Brick-vs-generated discipline at `f3a2b77`:

```text
$ git diff --name-only 58732e6..HEAD
  cli/lib/src/commands.dart
  cli/lib/src/version.dart
  cli/test/task_state_adapter_test.dart
  framework/templates/__brick__/scripts/aef/README.md
  framework/templates/__brick__/scripts/aef/check-task-state.sh
  framework/templates/__brick__/scripts/aef/load-task-state.sh
  framework/templates/__brick__/scripts/aef/save-task-state.sh
  — no .claude/, .junie/, .opencode/ or root .agents/ entry

$ diff -r framework/templates/__brick__/.agents .agents
  (no output — ALL_IDENTICAL)
```

"Fix the brick, never the copy" was honoured: every behavioural edit is in
`framework/templates/__brick__/scripts/aef/**`; no generated tree was hand-edited.

---

## 7. Documentation updated

```text
framework/templates/__brick__/scripts/aef/README.md
```

Substantially rewritten rather than patched, because the re-review found the documented boundary
semantics were the *opposite* of the code and I could not assume the rest was current. It now
carries: a `How scope is matched` section with an explicit per-term left/right edge table and the
`"" in "-_."` trap spelled out; the corrected bare-basename rule with its rationale; the statement
that the matcher block is byte-identical across adapters and that a shared corpus asserts parity;
a `The convergence ledger` section with the location, key, record format and key material, and the
three "why" paragraphs (Manager-state-dir placement, session scoping incl. why `$PPID` is not used,
integrity); the fail-safe rule stated as an invariant; the one-line content-folding rule under the
save row; and a new `Environment overrides` table covering `AEF_PROJECT_DIR`/`DEVIN_PROJECT_DIR`,
`AEF_STATE_DIR`, `AEF_LANE_WORKTREE`, `AEF_TASK_ID`, `AEF_GUARD_STATE_DIR`, `AEF_GUARD_SESSION_ID`
and `AEF_GUARD_MAX_BLOCKS`. Every statement in it was checked against the code at `HEAD_SHA`.

---

## 8. Durable discoveries (classified per `docs/engineering/LEARNING_POLICY.md`)

Reported, not persisted beyond my `OWNED_PATHS`, because `WORKFLOW_IMPROVEMENT` authority sits above
a production-writing lane:

1. **`WORKFLOW_IMPROVEMENT` — an empty-string sentinel for "no adjacent character" is a silent
   boundary bug in Python.** `"" in "-_."` is `True`, so `_component_char("")` is `True` and
   `not extends("")` is `False`. Any substring matcher written this way is anchored-interior-only
   and fails on exactly the most realistic shapes (a value at the start or the end of the text)
   while every interior case passes. The generalisable rule: *test for the missing neighbour
   explicitly; never encode absence as a value that the predicate may classify.* Worth carrying
   into any future matcher in this framework. Already executable in
   `cli/test/task_state_adapter_test.dart`, but the lesson is wider than these adapters.
2. **`WORKFLOW_IMPROVEMENT` — fixing a matcher can expose a co-existing over-broad term.** The
   corrected boundary instantly revealed that a word-level basename term was claiming prose. The
   pattern: when a rule is corrected, re-run the *whole* corpus, not just the shapes that were
   reported broken; the previously-suppressed shapes were hiding a second defect.
3. **`WORKFLOW_IMPROVEMENT` — convergence properties must never be delegated to a writable file.**
   Any retry/escalation counter that cannot be written must fail *open to the non-blocking side*
   with a visible diagnostic. Reachable here on a shared `/tmp`, a read-only mount, and any host
   sandbox that restricts writes outside the worktree.
4. **`PROJECT_FACT` — the hook, not the lane, owns the guard state.** "A lane must not mutate
   Manager-owned task state" binds the lane agent; Manager-side hook infrastructure writing into
   `$AEF_STATE_DIR` is legitimate. Resolved by human decision this round; recorded so the next
   lane does not re-derive it or re-litigate the placement.
5. **`AUTOMATION_OPPORTUNITY` — a `task-state.md` round-trip can be checked for structural forgery
   automatically.** Asserting "exactly N `- [~]` lines in the Pending section" after feeding a
   newline-bearing title would have caught LOW-4(b) at any revision. Now implemented in the suite;
   the generalisable form is a cheap invariant on any generated control file.

---

## 9. Unresolved issues and residual risk

1. **`shared` session fallback is weaker than the other two.** When a host sets neither
   `AEF_GUARD_SESSION_ID` nor `AEF_TASK_ID`, the ledger converges per (lane, state file), so a
   re-dispatch of the *identical* unfinished task inherits the previous session's yield. This is
   bounded (a yield is not a deadlock) and is documented in `README.md` and in the code comment, and
   it is the reason a host that knows its session identity should set `AEF_GUARD_SESSION_ID`. I did
   not invent a host-specific env var name for it, because guessing one would be worse than an
   honest, documented fallback.
2. **`task_content()` in `load-task-state.sh` is unpinned** (probe M8 survived) — behaviourally
   redundant after the boundary fix; kept as structural parity insurance. See §4.
3. **Linux suite execution is `NOT_RUN`** (no Linux host). Assessment: the changed logic is pure
   Python string work plus `os.urandom` / `hmac` / POSIX `makedirs`, with no platform-dependent
   path handling introduced this round; the pre-existing normalisation tests build their own symlink
   and spell both path forms explicitly, so they exercise `realpath` on every platform.
   `ubuntu-latest` is in the CI matrix and `test/task_state_adapter_test.dart` is already in both
   allow-lists, so the suite will run there on push.
4. **Not touched, deliberately (out of scope for these findings):** LOW-4(a) (unrecognised host
   status falls through to actionable `- [ ]`), "pending items are not content-gated", and
   `subtask-prompt.md:151-152`'s unconditional "escalates and then stops blocking" phrasing — which
   the re-review correctly noted was falsified by REGRESSION-2(a) and is now true again because
   the fail-safe is in place, but whose wording is in the brick skill tree that this round was
   explicitly told is **not** mine.
5. **Observation, no action taken.** A stale ledger from the *re-review* lane still sits at the old
   default path `$TMPDIR/aef-task-guard/lane-1c976c4806e8ea14` (19 bytes, old `<fingerprint>
   <count>` format, mtime 07:19). I did not delete it — removing another lane's evidence artifact is
   not my call — but it is a nice independent confirmation of the re-review's own point that
   nothing ever cleaned the old default path up. The new default no longer writes there.
6. **Temporary, fully reverted operation, disclosed.** To run the bootstrap gate the five untracked
   Manager-supplied markdown files (`review.md`, `re-review.md`, `report.md`,
   `report-correction.md`, `report-prose.md`) were moved out of the worktree and moved back, because
   the preflight refuses a dirty tree. Checksums were compared before and after: **all five restored
   byte-identically**. The one-byte brick tamper for the integrity negative control was reverted with
   `git checkout --` and the file's blob hash confirmed equal to `HEAD`. Nothing under `.git/` was
   written at any point.
7. No Human Decision ids are needed. The one consequential decision in this round (ledger
   placement) was already approved by the human and was implemented as instructed, not re-litigated.

---

## 10. Safe parallelism

```yaml
SAFE_PARALLEL_WORK:
  - docs/, learnings, and any product-repository lane
  - any lane not touching framework/templates/__brick__/scripts/aef/** or cli/lib/src/{commands,version}.dart
PROHIBITED_PARALLEL_WORK:
  - a second lane touching framework/templates/__brick__/scripts/aef/** — same file set as this correction
  - any lane hand-editing framework/templates/__brick__/.agents/ or a generated mirror
    (.agents/, .claude/, .junie/, .opencode/) — races generate_platform_adapters.dart and trips
    PLATFORM_ADAPTERS_IN_SYNC
  - a lane editing cli/lib/src/commands.dart or cli/lib/src/version.dart — same brick-hash
    registration region; this lane already re-registered the brick at f3a2b77
  - integration (merge) — 2 open REACHES_IMPLEMENTATION regressions were just corrected and are
    awaiting a fresh focused re-review
```

---

## 11. Cleanup confirmation

- [x] All processes started by this lane have finished (every `dart test`/`dart run` completed).
- [x] Temporary artifacts removed: the mutation tree copy, the scratch `git clone` (including its
      local tamper commit), the tampered brick copy, four bootstrap target directories, and the
      held-artifact directory. Every probe redirected `AEF_GUARD_STATE_DIR` into the scratch tree;
      `/tmp/aef-task-guard` does not exist; no `.devin/` was created in the framework worktree.
- [x] Reviewed worktree: `git status --porcelain=v1` shows only the four pre-existing untracked lane
      reports plus this report. `git rev-parse HEAD` = `f3a2b77a22fa96d7b96fbe31e997b23a6f57268c`.
      `58732e6` and everything below it is untouched.
- [x] No push, no force, no amend, no rebase, no rewrite of history. Two new commits only.
- [x] No file modified outside `OWNED_PATHS` (this report is the only addition, and it is untracked).
- [x] `framework/templates/__brick__/.agents/**` not touched this round.

---

## 12. Recommended next action

`FOCUSED_RE_REVIEW` — re-review `f3a2b77` against `58732e6`, covering REGRESSION-1, REGRESSION-2,
the three surviving mutation probes (M4a, M4b, M8), and the residual `shared`-session fallback in
§9.1. **This lane does not approve its own work.**

---

RESULT: CORRECTION_COMPLETE