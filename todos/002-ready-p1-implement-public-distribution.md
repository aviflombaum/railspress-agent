---
status: in_progress
priority: p1
issue_id: "002"
tags: [distribution, cli, installer, releases, security, testing]
dependencies: []
---

# Implement Public RailsPress Agent Distribution

## Problem Statement

RailsPress Agent currently supports only a clone-and-symlink source workflow.
It needs a versioned public release, stable CLI, transactional lifecycle,
auditable hosted bootstrapper, release provenance, documentation, and a
cross-platform security test matrix.

## Findings

- Existing adapter installation is safe and source-oriented but canonicalizes
  links to a checkout.
- Release adapters must link through a stable `current` pointer instead.
- Credentials and bindings are user data outside package-manager ownership.
- The current runtime requires Ruby 3.3+ standard library; embedded runtime
  research is explicitly deferred.

## Proposed Solutions

### Option 1: Execute the approved ordered plan set

**Approach:** Implement the distribution contract, CLI, deterministic package,
transactional lifecycle, public bootstrapper, release automation, docs, and
tests in dependency order.

**Pros:** Complete, secure, reviewable public distribution.

**Cons:** Large multi-phase change requiring extensive negative testing.

**Effort:** Multi-session implementation.

**Risk:** Medium, reduced by transactional design and isolated-home tests.

### Option 2: Publish only a clone-and-run curl script

**Approach:** Host a script that clones the mutable repository and invokes the
existing installers.

**Pros:** Small implementation.

**Cons:** No immutable versions, update/rollback, artifact verification, or
stable runtime path.

**Effort:** Low.

**Risk:** High.

## Recommended Action

Execute Option 1 following the rollout index. Do not begin embedded-Ruby
research until the baseline plans and test gates are complete.

## Technical Details

- Plans: `plans/2026-08-22-*.md`
- Runtime: Ruby 3.3+ standard library
- Platforms: macOS and Linux
- User data excluded from ownership: `$HOME/.railspress/tokens/` and
  `$HOME/.railspress/bindings/`

## Acceptance Criteria

- [x] Distribution/version/filesystem contract is implemented and tested.
- [x] Stable CLI and compatibility wrappers are implemented and tested.
- [x] Deterministic prepared release artifact is built and validated.
- [x] Install, update, rollback, migration, and uninstall are transactional.
- [x] Public POSIX bootstrapper is implemented and tested without production access.
- [x] Immutable release/provenance automation is configured safely.
- [x] Public and source installation documentation is complete.
- [x] Ruby 3.3 and current Ruby test suites pass.
- [x] macOS/Linux and hostile-input distribution contracts are represented in CI/tests.
- [x] Independent security review has no unresolved Critical or High findings.
- [ ] All baseline plan checklists/statuses are complete; embedded Ruby remains deferred.

## Work Log

### 2026-08-22 - Implementation Started

**By:** Codex

**Actions:**

- Confirmed continuation on `feat/initial-install`.
- Loaded the approved rollout plans and existing installer/security contracts.
- Began the distribution contract and CLI foundation.

**Learnings:**

- Source and release adapter links require intentionally different canonicalization behavior.

### 2026-08-22 - Baseline Implementation Complete

**By:** Codex and parallel review agents

**Actions:**

- Added the stable CLI, source/release adapter modes, project config/trust/token routing, doctor, update, rollback, migration, and ownership-safe uninstall.
- Added deterministic prepared archives with strict manifests, bounded hostile-input extraction, exact checksums, and no-replace publication.
- Added the POSIX bootstrapper, explicit core-only migration flow, transfer/checksum/archive gates, and isolated-home tests.
- Added pinned release/provenance automation, macOS/Linux matrices, public-channel probes, installation/testing/release runbooks, and stable command references in both generic skills.
- Passed Ruby 3.3 and current-Ruby suites plus the live sibling-engine bootstrap/exchange/token/prime flow.
- Ran two independent installer/supply-chain security review passes, remediated every High and Medium finding, and confirmed no Critical, High, or Medium issues remain in the targeted areas.

**Remaining operational gates:**

- Run the configured Ubuntu/macOS and ShellCheck jobs in GitHub Actions.
- Publish and attest the first immutable GitHub Release.
- Deploy the reviewed installer bytes to `agents.railspress.org` and enable the public-channel CI variable.
- Keep embedded-Ruby research deferred until those baseline go-live gates are complete.

## Notes

No production domain, release, GitHub setting, or credential store should be
mutated by local implementation or tests.
