```yaml
MANAGER: host-memory-recovery
TASK_ID: AEF-HOST-SLOT-PIN-REV
TASK_TYPE: review
FEATURE: Verify the CLI source pin, registry and local bootstrap evidence
AREA: framework CLI distribution
WORKTREE: /Users/alkebut/air-aef-wt/host-validation-slot
BRANCH: candidate/host-validation-slot
BASE_SHA: 9db2b0a2ec8d0ab98d789a0d90d72b7a685d7c2f
OWNED_PATHS: [docs/engineering/dispatch/tasks/AEF-HOST-SLOT-PIN-REV/report.md]
READ_ONLY_PATHS: [AGENTS.md, framework, cli, .agents, docs/engineering]
PROHIBITED_PATHS: [credentials, other lanes, all tracked writes]
ACCEPTANCE_CRITERIA: Assess c8957c0 relative to c636b6c and verify local distribution provenance. No integration.
VALIDATION_COMMANDS:
  - git branch --show-current
  - git rev-parse HEAD
  - git status --short
  - git diff --check c636b6c HEAD
  - git diff c636b6c c8957c0
  - git diff --exit-code c8957c0 HEAD -- cli framework
  - git diff --binary ccd4787 c636b6c | shasum -a 256
  - shasum -a 256 cli/build/distribution/bin/framework_cli
  - cd cli && /Users/alkebut/.cache/aef-dart-3.13.5.Or34pd/dart-sdk/bin/dart tool/compute_brick_hash.dart
ROUTING_CLASS: PRECISION
```

## Isolation pre-flight and original request

First cd to WORKTREE, verify branch and HEAD above; stop on drift. The untracked
review task directory is expected. User: "Review the pin" in response to
"Dispatch a read-only reviewer for the new CLI revision and hash registration
at c8957c0, including the local distribution evidence?"

## Acceptance and validation

Read AGENTS.md, docs/engineering/WORK_STATE.md (host slot sections), prior
AEF-HOST-SLOT-REV/report.md and .agents/skills/aef-independent-review.
Scope is the exact CLI change and regression risk, not a repeat review of the
source guidance. No UI, baseline change, design or release authorization.
Verify registration, unchanged old hashes and template tree, embedded revision,
and the compiled CLI logs, manifest and gate logs in cli/build/distribution.
The hash tool prints checkout HEAD; compare template contents with c636b6c.
Check real compiled bootstrap with test mode unset in a disposable clean
consumer if possible. Use FRAMEWORK_BRICK_PATH pointing at the packaged
cli/build/distribution/framework/templates under the trusted checkout. No
external publish or service. Only ephemeral private fixtures outside the
checkout, no tracked edits, no commits, no integration. Keep existing
evidence intact. Use ~/.local/bin/devin-heavy for heavy foreground gates.

## Cleanup and report

Leave no processes or fixtures. Verify final HEAD and status. Persist only
the owned report using .agents/skills/aef-orchestrator/templates/subtask-report.md,
with exact checks, results, evidence limitations and severity-ranked findings.
Do not claim unrun gates. Return exactly one terminal RESULT line.
