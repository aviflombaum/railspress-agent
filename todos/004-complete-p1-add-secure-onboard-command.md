---
status: complete
priority: p1
issue_id: "004"
tags: [railspress, bootstrap, credentials, security, cli, testing]
dependencies: ["003"]
---

# Add secure bootstrap onboarding

## Problem Statement

First-time engine onboarding currently relies on copied shell, manual response
parsing, and a separate token-store process. A one-time bootstrap exchange needs
one trusted, non-retrying CLI workflow with precise partial-failure recovery.

## Findings

- Engine 1.4.5 returns the API token only at `data.api_key.token` and consumes the bootstrap key transactionally.
- Existing token storage safely replaces an existing regular file; onboarding instead requires first-use-only atomic no-replace publication.
- An ActionDispatch-only fallback would not test the stable CLI, stdin, packaged runtime, or production HTTP seam.
- Failure JSON must expose safe milestones without collapsing storage failure and post-storage prime failure.

## Proposed Solutions

### Option 1: Continue documenting manual exchange and storage

**Pros:** No new CLI behavior.

**Cons:** Leaves the most sensitive and failure-prone workflow duplicated in prose.

**Effort:** Low

**Risk:** High

### Option 2: Add a first-time-only onboard workflow on the prime foundation

**Pros:** Enforces trust, preflight, one POST, no-replace persistence, reread, and verification in one tested boundary.

**Cons:** Requires careful partial-failure and compatibility behavior.

**Effort:** High

**Risk:** Medium

## Recommended Action

Implement Option 2 according to `plans/2026-08-22-feat-cli-onboard-command-plan.md`.
Use no-replace only when `require_missing: true`, retain the legacy token-store
replacement contract, emit explicit milestone fields in JSON failures, and keep
a process-level CLI loopback test mandatory.

## Technical Details

Add bootstrap token input, response parsing, workflow orchestration, safe
first-time persistence, CLI presentation, partial-failure classifications, and
unit/subprocess/integration/package coverage.

## Resources

- `plans/2026-08-22-feat-cli-onboard-command-plan.md`
- `scripts/store-token`
- `docs/bootstrap.md`
- `../railspress-engine/railspress/app/controllers/railspress/api/v1/agent_key_exchanges_controller.rb`

## Acceptance Criteria

- [x] Trusted stdin-only `onboard [--start DIR] [--json]` command implemented.
- [x] Existing destinations are rejected before stdin read or network activity.
- [x] Exchange performs at most one POST and never follows redirects or retries.
- [x] API token parsing, no-replace persistence, reread, and prime verification pass.
- [x] Legacy `store-token` replacement behavior remains compatible.
- [x] Partial failures emit token-free, milestone-aware recovery data.
- [x] Process-level CLI loopback and engine contract coverage pass.
- [x] Documentation, adapters, and release inventory include onboarding.
- [x] Full applicable test suite passes.

## Work Log

### 2026-08-22 - Approved implementation start

**By:** Codex

**Actions:**
- Reviewed the onboarding plan against the existing store-token and engine exchange implementation.
- Recorded the no-replace compatibility boundary and mandatory process-level integration seam.

**Learnings:**
- Onboarding and legacy token storage require intentionally different replacement policies.
- Safe recovery depends on exposing precise workflow milestones without exposing either token.

### 2026-08-22 - Implementation completed

**By:** Codex

**Actions:**
- Added bootstrap response parsing, first-time onboarding orchestration, no-replace publication, milestone-aware failures, and CLI presentation.
- Replaced the opt-in internal engine seam with a real Rails/Puma server and real CLI processes.
- Preserved legacy token-store replacement behavior and passed all security/failure tests.

**Learnings:**
- Bootstrap references must be cleared in an ensure path after both successful and failed HTTP operations.
- The process-level engine test is stable on the current macOS/Ruby matrix and catches integration gaps that injected ActionDispatch cannot.
