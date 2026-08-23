---
status: complete
priority: p1
issue_id: "003"
tags: [railspress, api, security, cli, testing]
dependencies: []
---

# Add the trusted prime command

## Problem Statement

RailsPress Agent has no production API transport or command that safely reads the
trusted project's stored credential and validates the engine's `/prime` contract.
Agents must currently reproduce security-sensitive HTTP and compatibility logic.

## Findings

- Project discovery and trust live in `scripts/lib/project_config.rb`, outside the runtime namespace.
- `scripts/store-token` has hardened writes but there is no equivalent production credential reader.
- `test/api_contract_test.rb` prototypes minimum-v1 parsing but validates field presence rather than types and operation availability.
- Existing trust mismatch uses exit status 6, so network failures need a distinct public exit.
- The CLI's global rescue emits only human stderr and needs an explicit structured-error path for `--json`.

## Proposed Solutions

### Option 1: Keep protocol operations in adapter prose

**Pros:** Minimal implementation work.

**Cons:** Duplicates credential, HTTP, redirect, compatibility, and error handling in every agent runtime.

**Effort:** Low

**Risk:** High

### Option 2: Add cohesive runtime boundaries and a stable CLI command

**Pros:** One tested implementation, reusable by onboarding and future content commands, stable machine interface.

**Cons:** Adds several small runtime classes and a public exit/error contract.

**Effort:** High

**Risk:** Medium

## Recommended Action

Implement Option 2 according to `plans/2026-08-22-feat-cli-prime-command-plan.md`.
Preserve project-config exits, reserve exit 12 for network failures, validate
minimum-v1 field types and distinguish compatibility from operation availability,
and emit exactly one token-free JSON error object in JSON mode.

## Technical Details

Add runtime project configuration, token input/credential reading, bounded
no-redirect HTTP, typed prime response/client boundaries, CLI presentation, and
focused unit/subprocess/package tests.

## Resources

- `plans/2026-08-22-feat-cli-prime-command-plan.md`
- `test/api_contract_test.rb`
- `scripts/lib/project_config.rb`
- `../railspress-engine/railspress/app/controllers/railspress/api/v1/prime_controller.rb`

## Acceptance Criteria

- [x] Trusted `prime [--start DIR] [--json]` command implemented.
- [x] Credential filesystem checks and redaction tests pass.
- [x] HTTP redirect, timeout, body-limit, media-type, and no-proxy tests pass.
- [x] Minimum/current v1 and hostile endpoint tests pass.
- [x] Existing configuration and CLI compatibility tests pass.
- [x] Structured human and JSON failures have stable codes and distinct exits.
- [x] Documentation, adapters, and release inventory include the command.
- [x] Full applicable test suite passes.

## Work Log

### 2026-08-22 - Approved implementation start

**By:** Codex

**Actions:**
- Reviewed both feature plans against the current CLI, storage script, fixtures, and engine 1.4.5 source.
- Selected the cohesive runtime-command approach and recorded exit/schema/test decisions.

**Learnings:**
- Trust mismatch already owns exit 6.
- JSON failure presentation and minimum-v1 value semantics need explicit implementation contracts.

### 2026-08-22 - Implementation completed

**By:** Codex

**Actions:**
- Added runtime project config, token input/reader, HTTP, prime response/client, and CLI presentation boundaries.
- Added unit, subprocess, package-inventory, documentation, and instruction-contract coverage.
- Passed the full, distribution, pinned engine contract, packaged CLI smoke, and live engine gates.

**Learnings:**
- `Net::HTTP.new(host, port, nil)` is required to prevent proxy-environment credential forwarding.
- HTTP response inspection must redact parsed JSON because bootstrap exchange responses contain the minted API token.
