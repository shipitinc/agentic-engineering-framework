# Subtask Prompt Template

Use this template whenever the Manager dispatches a specialist subagent session. Copy it, fill in
**every** field, persist the filled copy under `<DISPATCH_STATE_DIR>/tasks/<TASK_ID>/prompt.md`
**before** launching, and pass it as the child's prompt. See the `aef-orchestrator` skill for the
dispatch contract and preconditions.

> Conventions (paths, concurrency limit, isolation command, routing classes) come from the project's
> `AGENTS.md` § Orchestration; where it declares none, use the `aef-orchestrator` skill § 3 defaults.

## Mandatory header (YAML — no key may be omitted)

```yaml
MANAGER: <Manager session identifier>
TASK_ID: <work-item id, unique and stable>
TASK_TYPE: design-review | implement | review | correct | re-review | integrate | research | design-produce | qa-contract | qa-execute | deploy
FEATURE: <one-line work-item name>
AREA: <bounded area label>
WORKTREE: <absolute path to the dedicated isolated worktree>
BRANCH: <branch name>
BASE_SHA: <short SHA the worktree was created from>
OWNED_PATHS:
  - <files or directories this child may edit>
READ_ONLY_PATHS:
  - <files this child may read for context but must not modify>
PROHIBITED_PATHS:
  - <generated code, other lanes' source, credentials/secrets>
ACCEPTANCE_CRITERIA: <inline checklist, or path to a durable list>
VALIDATION_COMMANDS:
  - <exact command the child must run and report>
ROUTING_CLASS: CHEAP_READ | STANDARD | PRECISION
```

## Isolation pre-flight (the child runs this first)

```bash
cd <WORKTREE>
git branch --show-current    # must equal BRANCH
git rev-parse HEAD           # must equal BASE_SHA
```

If either check fails, STOP and report `IMPLEMENTATION_BLOCKED` (or the applicable blocked result)
with the observed values. Do not write anything.

## Task metrics context (optional; never an admission gate)

```yaml
METRICS_RUN_ID: <stable delivery/run id, or unknown>
METRICS_TASK_ID: <TASK_ID>
METRICS_STORE: docs/engineering/dispatch/metrics/events/
HARNESS_USED: <actual harness/version, or unknown>
FRAMEWORK_REVISION: <installed framework revision, or unknown>
```

When supported, record `task_start` and `task_stop` using
`python3 scripts/aef/task-metrics.py event --run RUN --task TASK --type TYPE`.
Supply `--outcome` on `task_stop` and other outcome events. Record actual model/harness in
`task_start --metadata` JSON. Record attempts, paired active/wait intervals, reasons, and outcomes; use
[TASK_METRICS.md](../../../../docs/engineering/TASK_METRICS.md) for the event schema and options.
The Manager supplies a shared writable event store or collects lane event files at handoff so
isolated worktrees retain distinct, durable observations. Missing tooling/data is unknown, not a
blocker. Do not derive working time from commit times or fabricate an earlier start timestamp.

## Original request (verbatim)

Paste the request, bug report, or work-item text exactly as received. Do not summarize it away — if
it is ambiguous, do **not** guess: describe the ambiguity under **Unresolved issues** and report your
own blocked `RESULT:` token (`IMPLEMENTATION_BLOCKED`, `CORRECTION_BLOCKED`, or whichever applies to
your lane), adding `HUMAN_DECISION_REQUIRED: YES` only when the clarification is a consequential human
decision.

## Context and authoritative sources

- Product/requirement artifact(s): <paths or ids>
- Architecture / repository rules: <paths, e.g. `AGENTS.md`, architecture doc>
- Design Contract / approved design revision ref: <id or path, or `n/a`>
- QA Contract ref: <id or path, or `n/a`>
- ADRs / recorded decisions that apply: <list>
- Dependencies that must already be merged: <list>
- Other lanes currently running (and their `OWNED_PATHS`): <list, or `none`>
- Work this lane blocks: <list>
- Open Human Decision ids this lane depends on: <list>

## Acceptance criteria

- [ ] <first concrete, verifiable deliverable>
- [ ] <second concrete deliverable>
- [ ] <evidence the Manager will require, e.g. exact gate output, artifact ref, screenshot set>

## Required validation commands

Run each command below and report its exact result. Report `n/a` only with a stated reason.

- [ ] <command> — <what it must prove>
- [ ] <runtime/browser check, when applicable> — evidence must correspond to the exact `HEAD_SHA`

Do not weaken, skip, delete, or ignore a test to reach a green result. If a required command cannot
pass, report the failure with evidence instead of working around it.

If the dispatch specifies a shared slot, acquire it only once for each designated
foreground job. Release it on exit or cancellation. Never use it for persistent
services. If the slot cannot be acquired, report the blocked command and wait
duration under **Unresolved issues**; do not bypass coordination.

## Hard rules for the child

- Write only inside `OWNED_PATHS`; never touch `PROHIBITED_PATHS`.
- **Scope — your work item is exactly the mandatory header above plus the Original request.** Any other
  session-level task, tracker item, or worktree is the Manager's, not yours: it may belong to another
  lane or another repository, and it may be parked on a human. Do not act on it, do not resume it, and
  never re-dispatch, re-queue, or re-order a task — creating and revoking a dispatch is Manager-only.
  If an out-of-scope item blocks you, record it under **Unresolved issues** and report; that is the
  whole of your obligation on it.
- Do not commit or push unless the prompt explicitly instructs it and repository policy authorizes it.
- **Checkpoint and stop.** When no agent-doable leg remains — your work is committed, or the remainder
  depends on a human — write `report.md` and stop. That is a successful lane, not a stall, and it needs
  no improvisation per dispatch. Do not re-read state, re-poll, or hunt for more work to justify the stop.
- Do not approve your own work. Reviewer lanes never modify production code.
- Stop and report rather than resolving a product, architecture, security, infrastructure,
  destructive-operation, or deployment-authority question yourself; it is a
  `HUMAN_DECISION_REQUIRED` blocker.
- Every result carries exact repository/worktree/HEAD provenance.
- **Fail fast on missing capability.** If a required tool, dependency, or declared capability is
  unavailable, STOP and report your lane's blocked `RESULT:` token with the missing capability
  named under **Unresolved issues** — do not improvise a substitute, and do not claim a check
  you could not run.

## Cleanup before returning

- [ ] Stop every server, watcher, or stub process you started; report any port/PID left running.
- [ ] Report editor roots still indexing completed work and any shared processes that
      must remain running. Do not remove worktrees as part of process cleanup.
- [ ] Remove temporary build/download artifacts outside the project's declared evidence directory.
- [ ] Leave the worktree's tracked files clean and committed, matching the reported `HEAD_SHA`.

## Report format

Return a report conforming to `subtask-report.md` (this directory). It must be
parseable without reading conversational prose, and must include the mandatory header, files
touched, validation results, documentation updated, unresolved issues, the model/reasoning effort
actually used, and a recommended next action.

The report's `RESULT:` is **your own agent file's token**, copied verbatim — not an envelope `status`,
and not a value you choose. You never emit an envelope `status`; the Manager normalizes your token into
one using the table in `subtask-report.md` § Result normalization. For review lanes, `CORRECTION_REQUIRED`
and `HUMAN_DECISION_REQUIRED` are likewise your agent's fields, not new tokens. Do not invent tokens,
and do not add a `VERDICT` field — the report template defines none.

## Terminal step

Your lane ends at the report. After writing `report.md` to the path the Manager gave you, emit
**exactly one** `RESULT: <TOKEN>` line and make **no further tool calls** — the report on disk is
the durable signal the Manager waits on; a report returned only as a message but never written, or
a lane that keeps working after reporting, is a contract violation.

**No further tool calls** is absolute and includes read-only ones — no re-reading state, no
verification sweep, no commit after the report. Anything you discover late belongs in the report, not
in a new tool call. The framework's task-state adapters are lane-scoped and self-limiting, so a
correctly installed one escalates and then stops blocking instead of looping. If a host hook still
tells you to keep going because a task is open, stop anyway: parked, out-of-scope, and Manager-owned
items are not your unfinished work, and the state you are held on is not yours to reconcile. Emit the
report and stop. Do **not** mutate the task list to silence it — task state is Manager-owned and only
the Manager advances it.
