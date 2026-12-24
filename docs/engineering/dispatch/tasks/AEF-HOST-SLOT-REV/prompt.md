```yaml
MANAGER: host-memory-recovery
TASK_ID: AEF-HOST-SLOT-REV
TASK_TYPE: review
FEATURE: Optional shared validation slots and editor cleanup
AREA: framework orchestrator
WORKTREE: /Users/alkebut/air-aef-wt/host-validation-slot
BRANCH: candidate/host-validation-slot
BASE_SHA: ccd4787eee7c1d6fa355407a3f7dc5cab2ab98a8
OWNED_PATHS: [docs/engineering/dispatch/tasks/AEF-HOST-SLOT-REV/report.md]
READ_ONLY_PATHS: [AGENTS.md, framework, .agents, .claude, .junie, .opencode, cli, docs/engineering]
PROHIBITED_PATHS: [credentials, other worktrees, all writes except report.md]
ACCEPTANCE_CRITERIA: Independent assessment of optional coordination, lifecycle compatibility, generated parity, validation and provenance.
VALIDATION_COMMANDS:
  - git branch --show-current
  - git rev-parse HEAD
  - git status --short
  - git diff --binary HEAD | shasum -a 256
  - git diff --check HEAD
  - git diff HEAD
  - cd cli && /Users/alkebut/.cache/aef-dart-3.13.5.Or34pd/dart-sdk/bin/dart tool/generate_platform_adapters.dart --check
ROUTING_CLASS: PRECISION
```

## Isolation pre-flight

First cd to WORKTREE and verify branch, HEAD and full tracked diff hash
`bccd24464069bada0cc28890eb019050e18215615dab7ff90d538c4f9deb5a2b`.
This is an uncommitted candidate, not a clean commit. Stop on drift. The
untracked review task directory is manager bookkeeping, outside the diff.

## Original request (verbatim)

"Dispatch reviewer" in response to "Would you like me to dispatch an independent,
read-only engineering reviewer for the isolated framework candidate?"

## Context and acceptance

Use AGENTS.md, docs/engineering/{WORKFLOW,LEARNING_POLICY,STRUCTURED_RESULTS}.md,
.agents/skills/aef-independent-review and the report template. This is a
workflow proposal, not an implementation of a host lock. No UI, QA baselines,
production, integration, publishing, design or other lanes in scope.
Check optional hosts, timeout and cleanup safety, command provenance, authority,
generated adapter consistency and remaining release prerequisites. Independently
inspect the complete diff and verify manager evidence in cli/build/{adapters,
analyze,tests}.log and framework_cli. No application/browser gate applies.
Distinguish unverified checks from verified results. Do not change any source,
commit, integrate, launch agents or change worktrees. Leave the candidate intact.

## Report

Recheck diff hash before reporting. Persist the report only at the owned path
using .agents/skills/aef-orchestrator/templates/subtask-report.md with validation,
findings by severity, file references, unresolved issues and exact provenance.
No processes left running. End with exactly one RESULT line and no more calls.
