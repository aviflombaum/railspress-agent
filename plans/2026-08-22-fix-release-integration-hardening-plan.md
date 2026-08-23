---
title: "fix: harden RailsPress Agent release integration"
type: fix
status: complete
date: 2026-08-22
depends_on:
  - ../railspress-engine/railspress/plans/2026-08-22-railspress-agent-release-integration-hardening.md
source_reviews:
  - plans/2026-08-22-feat-cli-prime-command-plan.md
  - plans/2026-08-22-feat-cli-onboard-command-plan.md
  - ../railspress-engine/railspress/docs/research/railspress-agent-intergration.md
target_release: 0.2.0
---

# Harden RailsPress Agent for the Engine Integration Release

## Goal

Close every release-readiness issue found after implementing `prime` and
`onboard`: make all post-exchange failures milestone-aware, validate hostile
response shapes without raw exceptions, serialize onboarding per credential
destination, make storage failures truthful, make `--json` a stable automation
contract, reconcile agent instructions with CLI credential ownership, exercise
the packaged commands, and ship the new public surface under a new minor
version.

## Context

The existing implementation passes its fast, contract, and explicit live
engine suites. The happy path is compatible with RailsPress Engine 1.4.5 at the
audited commit. Review uncovered gaps concentrated in malformed-response,
concurrency, cleanup, presentation, packaging, and release-documentation paths.

The most important invariant is that any error after a one-time exchange POST
begins must never imply that retrying is safe unless the server definitively
rejected the bootstrap credential. The CLI must preserve enough response state
to distinguish a known `201`, a known rejection, and an unknown outcome without
ever printing either credential.

## Benefits

- Agents receive accurate recovery instructions after ambiguous exchanges.
- Two local onboarding processes cannot both consume bootstrap keys for one
  destination.
- Malformed server data always becomes a typed, token-free CLI error.
- JSON mode becomes reliable for automation, including option errors.
- Credential storage reports whether publication actually occurred.
- Installed adapters clearly identify which operations the CLI owns.
- Release CI tests the real engine and the exact packaged command surface.
- The new commands are never confused with the already-published `0.1.2`.

## Scope Boundaries

### In scope

- HTTP response/status preservation across malformed JSON and protocol errors.
- `BootstrapResponse` structural validation.
- Accurate onboarding milestones and recovery codes.
- Destination-scoped onboarding workflow locking.
- Scoped umask and no-raise temporary cleanup.
- Published-token recovery after late storage failure.
- Universal JSON envelopes for `prime`/`onboard` option failures.
- Secret/control-character-safe prime presentation.
- Command-specific help and public machine-contract documentation.
- Adapter/protocol wording corrections.
- HTTP edge-case, packaged artifact, and live engine coverage.
- Release and scheduled CI updates.
- Version bump and installation pin updates for the next minor release.

### Out of scope

- Post/import/media/taxonomy mutation commands.
- Automatic credential rotation or overwrite during onboarding.
- Proxy support, redirects, retries, or insecure TLS switches.
- Publishing a release, pushing commits, or creating a Git tag.
- Persisting or displaying a bootstrap/API token for recovery.

## Key Technical Decisions

1. **Preserve response metadata before interpreting JSON.** `HttpClient`
   returns status/media/redirect information with a parse-state marker rather
   than throwing away the response. Callers classify status first and then
   require valid JSON where appropriate.
2. **Conservative post-start semantics.** A known `201` marks exchange success
   before token parsing and becomes `onboarding_incomplete` if the body is
   unusable. A `429`, `5xx`, timeout, reset, or protocol failure after request
   start becomes `exchange_outcome_unknown`. A definite `401` remains
   `bootstrap_rejected`.
3. **Lock the whole local workflow.** Use an owner-only lock derived from the
   canonical token destination and hold it from preflight through exchange,
   storage, reread, and prime verification. A waiter rechecks destination state
   after acquiring the lock and fails before reading stdin/network.
4. **Keep atomic no-replace publication.** The workflow lock does not replace
   `File.link` publication; each protects a different race boundary.
5. **Report publication truthfully.** If a failure occurs after the final token
   file is published, verify it through `CredentialReader`, mark `stored: true`,
   and return recovery guidance rather than claiming no file exists.
6. **Restore process-global state.** Scope `umask(077)` and make best-effort
   cleanup incapable of replacing the primary typed error.
7. **Sanitize only presentation.** Preserve validated additive v1 response data
   internally, but recursively redact API/bootstrap/Bearer-shaped values in
   serialized output and strip terminal control characters from human labels.
8. **Machine mode owns all failures.** Detect a requested `--json` mode before
   option parsing and route usage errors through the same one-object presenter.
9. **Release artifact is the test subject.** Build/extract the real allowlisted
   archive and run `help`, failure envelopes, `onboard`, and `prime` from its
   packaged executable.
10. **Release remains pinned; canary moves.** Required release compatibility
    uses an immutable engine revision and enables the live suite. Scheduled
    compatibility may test engine main as an advisory drift detector.

## Granular Implementation Plan

### Phase 1: Baseline and failure reproductions

- [x] Run fast and contract baselines from the clean agent branch.
- [x] Record the explicit live result against the current sibling engine.
- [x] Add failing tests for scalar/array/null bootstrap response nesting.
- [x] Add failing tests for malformed JSON at `201`, `401`, `429`, and `503`.
- [x] Add a failing JSON-mode invalid-option test.
- [x] Add a failing two-onboarders/one-destination workflow test.

### Phase 2: Typed response and onboarding semantics

- [x] Validate `data` and `api_key` objects before extracting `token`.
- [x] Preserve HTTP status, JSON media type, redirect state, and JSON parse
      validity in `HttpResponse` without retaining/logging a raw secret body.
- [x] Make `PrimeClient` reject malformed successful JSON with its existing
      typed `invalid_response` contract.
- [x] Classify onboarding status before parsing the body.
- [x] Mark `exchange_succeeded` for a known `201` before response extraction.
- [x] Convert malformed `201` token responses to `onboarding_incomplete` with
      accurate milestones and inspect/revoke guidance.
- [x] Convert ambiguous post-start transport/protocol and `429`/`5xx` failures
      to `exchange_outcome_unknown` with `request_started: true`.
- [x] Preserve definite `401` rejection semantics.
- [x] Ensure every exception remains token-free in message, inspect, JSON,
      stdout, and stderr.

### Phase 3: Workflow locking and storage correctness

- [x] Add an owner-only per-destination workflow lock beneath the managed
      RailsPress directory.
- [x] Validate lock directory/file ownership, type, mode, and no symlink use.
- [x] Hold the lock across preflight, stdin read, request, publication, reread,
      and prime verification.
- [x] Confirm the losing/waiting process fails before consuming stdin or
      sending an exchange.
- [x] Scope and restore `File.umask(0o077)` in all storage operations.
- [x] Replace raw ensure-block unlink calls with a no-raise cleanup helper.
- [x] Preserve the original typed storage error when cleanup also fails.
- [x] Track whether final publication occurred before directory durability.
- [x] On late failure, securely reread and compare the destination so
      `stored` reflects filesystem reality.
- [x] Add focused tests for lock serialization, cleanup masking, umask
      restoration, and post-publication failure milestones.

### Phase 4: CLI and output contracts

- [x] Route `prime --json` and `onboard --json` option errors through one JSON
      object on stdout with no duplicate stderr.
- [x] Keep human usage errors on stderr with exit 64.
- [x] Add command-specific `help prime` and `help onboard` text covering
      syntax, trust, stdin, JSON, stable codes, and recovery.
- [x] Reject unknown help commands rather than silently printing global usage.
- [x] Recursively redact credential/Bearer-shaped strings from prime JSON.
- [x] Strip control characters from server-controlled human key names and
      capability labels.
- [x] Add the optional-capability summary promised by the prime plan.
- [x] Improve untrusted human output with normalized host/API/token values and
      the explicit `config trust --start DIR` recovery command.
- [x] Add tests for all output channels and token/control-character safety.

### Phase 5: Agent instructions and public documentation

- [x] Remove the adapter contradiction between manually loading the token and
      CLI-owned `prime` credential access.
- [x] State precisely that the CLI owns onboarding and prime, while content
      requests remain direct API operations until publishing commands exist.
- [x] Make adapters consume `resolved_endpoints`, not re-resolve raw endpoint
      fields.
- [x] Keep Codex and Claude adapters byte-identical.
- [x] Publish prime JSON schema, stable exit/code table, milestone meanings,
      and recovery actions outside `plans/`.
- [x] Label manual bootstrap recovery instructions as manual/no-agent only.
- [x] Document the destination workflow lock and no-automatic-retry rule.
- [x] Update documentation/instruction contract tests.

### Phase 6: Package and CI gates

- [x] Expand HTTP tests across all redirect statuses, streamed oversize bodies,
      invalid Content-Length, malformed JSON, and transport failures.
- [x] Eliminate the live-test free-port race or add bounded startup retry.
- [x] Build/extract the real archive in tests and run packaged command help and
      JSON failure envelopes.
- [x] Run packaged `onboard` then `prime` against deterministic loopback HTTP.
- [x] Ensure the archive inventory explicitly covers every new runtime file.
- [x] Enable `RAILSPRESS_LIVE_ENGINE=1` in required release CI against the
      pinned engine checkout.
- [x] Run the live suite in the scheduled compatibility workflow and clearly
      distinguish pinned release verification from an engine-main canary.
- [x] Extend release smoke to exercise packaged `help prime`/`help onboard` and
      machine-mode failure behavior after installation.

### Phase 7: Version and final verification

- [x] Change the agent version from the published `0.1.2` to `0.2.0`.
- [x] Update README/install examples and version-specific documentation.
- [x] Update expected version assertions without weakening tag/version checks.
- [x] Run the complete fast, contract, archive, documentation, and workflow
      tests on supported local Ruby.
- [x] Run the explicit live engine suite against the finalized sibling engine
      working tree.
- [x] Run syntax/lint checks and `git diff --check`.
- [x] Repeat focused/full/live tests after every fix until both repositories
      and their integration seam are green.
- [x] Mark this plan complete only when no required item remains.

## Acceptance Criteria

- No hostile bootstrap response shape raises an untyped Ruby exception.
- Every post-start exchange failure carries accurate milestones.
- No ambiguous outcome suggests automatic retry.
- Two local onboarders for one destination cannot both send an exchange.
- A late storage failure reports whether the final credential exists.
- TokenStore restores umask and cleanup cannot mask a typed error.
- Every valid `--json` invocation emits exactly one JSON object on failure.
- Prime human/JSON output cannot emit token-shaped or terminal-control data.
- Adapter instructions have one unambiguous credential-ownership story.
- Public docs include schemas, stable codes, milestones, and CLI recovery.
- The extracted release artifact executes `onboard` and `prime` successfully.
- Required release CI runs the real pinned-engine live flow.
- `VERSION` and installation pins identify the new minor release.
- Fast, contract, packaged, and live cross-repository suites all pass.

## Open Questions Resolved During Implementation

- **Should malformed `201` be “unknown” or “incomplete”?** Treat a received
  `201` as exchange success and report incomplete token recovery; transport
  failure before a trustworthy status remains unknown.
- **Should arbitrary additive v1 data be discarded?** No. Preserve it for
  compatibility internally, but redact dangerous strings at presentation.
- **Should the lock replace atomic publication?** No. Retain both protections.
- **Should this overwrite existing credentials?** No. Rotation remains a
  separate future workflow.
- **Should `0.1.2` be edited in place?** No. These new public commands require
  a new immutable version, selected here as `0.2.0`.

## References

- `lib/railspress_agent/http_client.rb`
- `lib/railspress_agent/bootstrap_response.rb`
- `lib/railspress_agent/onboarding.rb`
- `lib/railspress_agent/token_store.rb`
- `lib/railspress_agent/cli.rb`
- `lib/railspress_agent/prime_response.rb`
- `test/http_client_test.rb`
- `test/bootstrap_response_test.rb`
- `test/onboarding_test.rb`
- `test/token_store_test.rb`
- `test/cli_test.rb`
- `test/integration/cli_api_flow_test.rb`
- `test/integration/live_engine_flow_test.rb`
- `.github/workflows/release.yml`
- `.github/workflows/test.yml`
- `docs/agent-protocol.md`
- `docs/bootstrap.md`
- `docs/testing.md`
- `adapters/codex/railspress/SKILL.md`
- `adapters/claude/railspress/SKILL.md`
- `../railspress-engine/railspress/app/models/railspress/agent_bootstrap_key.rb`
- `../railspress-engine/railspress/docs/research/railspress-agent-intergration.md`

## Implementation Outcome

Completed on 2026-08-22.

- Fast suite: 210 runs and 2,470 assertions with no failures.
- Coordinated contract/live suite: 7 runs and 134 assertions with no failures.
- Distribution suite: 95 runs and 751 assertions with no failures.
- Source and extracted-package onboarding/prime loopback flows both pass.
- A development 0.2.0 archive, checksum set, and release manifest build successfully.
- Required release CI remains pinned to an immutable engine revision and now
  runs the live flow; scheduled compatibility tests engine main in semantic mode.
- The fixture SHA remains unchanged until the completed engine work is
  committed and can be referenced immutably.
