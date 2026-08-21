---
status: complete
priority: p1
issue_id: "001"
tags: [security, credentials, testing, documentation]
dependencies: []
---

# Complete RailsPress Agent Security and Validation

## Problem Statement

The project-scoped credential and API refactor is implemented, but independent
review found remaining trust-binding, transport, symlink, installer-race, and CI
supply-chain issues that must be resolved before the work is complete.

## Findings

- A repository manifest must not be able to bind an existing site token to a new origin.
- Bearer credentials require HTTPS except for literal loopback development hosts.
- Validator path checks must reject symlink-parent escapes.
- Installer writes must not overwrite a target created after validation.
- CI actions should use reviewed immutable revisions.
- The optional live engine flow and living plans still need final verification.

## Proposed Solutions

### Option 1: Complete all remediations now

**Approach:** Add an owner-only local trust binding, harden URL/path validation,
make installation no-replace, pin CI dependencies, update protocol guidance, and
run fast, contract, live-optional, lint, and security checks.

**Pros:** Closes every finding before release and provides regression coverage.

**Cons:** Expands the first release’s configuration workflow.

**Effort:** One implementation session.

**Risk:** Low after automated verification.

### Option 2: Defer trust binding

**Approach:** Ship the manifest-only design and document repository trust.

**Pros:** Smaller initial implementation.

**Cons:** Leaves a bearer-token exfiltration path in untrusted repositories.

**Effort:** Minimal.

**Risk:** High.

## Recommended Action

Implement Option 1. The user explicitly approved the complete plan and requested
parallel execution; security findings are release blockers.

## Technical Details

Affected areas include `scripts/`, adapter skills, canonical docs, Minitest
contracts, GitHub Actions, and the three active implementation plans.

## Resources

- `plans/2026-08-21-refactor-project-scoped-agent-configuration-plan.md`
- `plans/2026-08-21-feat-engine-api-contract-parity-plan.md`
- `plans/2026-08-21-test-agent-kit-contract-suite-plan.md`

## Acceptance Criteria

- [x] Origin/token trust binding is enforced and tested.
- [x] Remote plaintext HTTP and authorization redirects are forbidden.
- [x] Symlink-parent token paths are rejected.
- [x] Installer cannot overwrite a raced target.
- [x] CI actions and tooling are pinned appropriately.
- [x] Fast and engine contract suites pass.
- [x] Optional live engine flow is implemented or has a documented safe blocker.
- [x] Security re-review has no unresolved critical or high findings.
- [x] Living plans reflect the completed work accurately.

## Work Log

### 2026-08-21 - Implementation and independent review

**By:** Codex and parallel subagents

**Actions:**

- Implemented project manifest, generic skills, site-scoped storage, API parity,
  installers, tests, and CI.
- Ran 45 fast tests (745 assertions) and 4 engine contract tests (54 assertions).
- Performed an independent security review and assigned remediation streams.
- Added user-local origin/token trust bindings, HTTPS and redirect rules,
  canonical path checks, ownership/hard-link checks, and bounded safe parsing.
- Closed the installer race, pinned CI actions/tooling, and regenerated the
  minimal agent lockfile for Ruby and Linux platforms.
- Added and passed an opt-in live engine flow from one-time bootstrap exchange
  through stdin-only token persistence and authenticated `/prime`.
- Completed a second independent security review with no Critical, High, or
  Medium findings remaining.

**Learnings:**

- Repository-safe configuration still needs a user-local binding before a bearer
  token can safely be sent to a repository-selected origin.
- Edge-case tests caught a repository-local token path before release.
- Nested live-engine execution must clear the outer Bundler environment and use
  the Bundler version recorded by the engine lockfile.

### 2026-08-21 - Final verification

**By:** Codex

**Results:**

- Ruby 4.0: 58 fast tests / 997 assertions; 5 contract tests / 54 assertions
  with the intentionally gated live test skipped.
- Ruby 3.3: 58 fast tests / 997 assertions.
- Opt-in local engine: 1 test / 14 assertions, including bootstrap exchange,
  site-scoped persistence, and `/prime`.
- Ruby syntax, POSIX shell syntax, workflow YAML parsing, and `git diff --check`
  passed.

## Notes

No production endpoint or external credential store is modified by this work.
