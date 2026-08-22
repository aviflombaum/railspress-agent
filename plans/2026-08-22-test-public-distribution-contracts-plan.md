---
title: "test: validate public distribution and documentation"
type: test
status: in_progress
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-distribution-contract-plan.md
  - 2026-08-22-feat-lifecycle-cli-plan.md
  - 2026-08-22-feat-deterministic-release-artifact-plan.md
  - 2026-08-22-feat-versioned-install-lifecycle-plan.md
  - 2026-08-22-feat-public-bootstrap-installer-plan.md
  - 2026-08-22-feat-release-automation-provenance-plan.md
---

# Validate Public Distribution and Documentation

## Goal

Build a layered distribution test matrix and documentation set that proves the
public install, update, rollback, migration, and uninstall contracts without
contacting production or modifying a developer's real home directory.

Each implementation plan adds focused tests alongside its code. This plan owns
the cross-component matrix, failure injection, platform coverage, public
documentation, maintainer runbook, and opt-in deployed-channel probes.

## Test Layers

### Fast unit and contract tests

- SemVer/tag parsing and prerelease ordering.
- Distribution coordinate and absolute-path validation.
- Install/release metadata schemas and additive-field handling.
- Ownership derivation; no arbitrary delete targets from metadata.
- Archive member/type/path and file-manifest verification.
- CLI command routing, usage, JSON output, exit categories, and redaction.
- Adapter release-link versus source-link policy.
- Bootstrap flag parsing and exact URL construction.

### Temporary-home lifecycle integration

Exercise in isolated homes:

- fresh release install and exact reinstall;
- Codex-only, Claude-only, both, and no detected runtime;
- source install and explicit source-to-release migration;
- update to newer stable, exact pinned install, explicit downgrade policy;
- failure before/after every durable write and pointer swap;
- concurrent identical/different installs and update/uninstall races;
- offline rollback to previous and explicit installed version;
- dry-run with a before/after filesystem snapshot;
- uninstall, interrupted uninstall/resumption, and reinstall;
- unknown target, changed managed target, unsafe ancestor, path with spaces,
  missing/old Ruby, root/sudo ambiguity, and corrupt installed release.

Every flow places sentinel files in tokens, bindings, project manifests,
unrelated skill targets, shell profiles, and a source checkout, then asserts
they remain byte-for-byte unchanged unless the exact source adapter migration
was explicitly selected.

### Network and hostile-input simulation

- Stub curl using a test-controlled `PATH`; no ordinary test contacts GitHub or
  `agents.railspress.org`.
- Simulate 404/500, timeout, redirect loop, HTTP downgrade, unexpected host,
  truncated asset, latest changing during a run, malformed checksum, checksum
  mismatch, and interrupted download.
- Feed hostile archives with traversal, absolute paths, duplicate/colliding
  names, unexpected root, hard/symlink escape, device/FIFO entries, excessive
  member count/size, invalid mode, and manifest/content mismatch.
- All failures must occur before activation and leave no runnable partial version.

### Platform matrix

- Fixed GA Ubuntu and macOS runners, not moving `-latest` labels.
- Ruby minimum (3.3) and current supported Ruby.
- POSIX `/bin/sh`; run `dash` explicitly on Linux where available.
- ShellCheck in `sh` mode with a pinned package/tool version.
- Smoke extraction with Linux GNU tar and macOS bsdtar.
- Architectures are documented separately from OS support; add arm64 execution
  only when the chosen CI runner actually provides it.

### Release and deployed-channel tests

- Build twice and compare archive digests.
- Install the exact CI-built artifact, never a rebuild.
- After publication, opt-in smoke downloads exact tag assets, verifies checksum,
  GitHub release integrity, and CLI version.
- External domain probe validates direct `200`, TLS, HSTS, MIME, shebang, cache
  policy, byte parity, and no HTML fallback.
- These external probes are skipped with explicit reasons until the repository
  and domain are public; release publication cannot silently skip them once enabled.

## Public Documentation

Rewrite the install section in this order:

1. convenience curl command;
2. inspect/download-then-run alternative;
3. pinned version and adapter selection, including `sh -s --` syntax;
4. supported OS/Ruby/tools and no-Bundler runtime promise;
5. installed paths and PATH guidance without shell-profile mutation;
6. doctor, update, rollback, and uninstall;
7. integrity versus provenance verification;
8. source/development clone-and-symlink workflow;
9. source-to-release migration and conflict recovery;
10. exact statement that uninstall preserves tokens, bindings, and manifests.

Update `AGENTS.md`, both installed skills, and canonical docs to use the stable
CLI commands while retaining compatibility-wrapper references only where they
help source contributors. The two installed skills must preserve semantic or
byte parity and remain free of site configuration.

## Maintainer Runbook

Document:

- version/changelog update and release-candidate review;
- tag creation and protected release workflow;
- immutable-release repository setting and permissions audit;
- draft asset/attestation verification and publication approval;
- post-publication GitHub/domain smoke tests;
- bad-release response: installed rollback plus new patch release, never asset/tag replacement;
- site bootstrap byte-parity deployment procedure;
- action/toolchain pin review and RailsPress Engine compatibility audit.

## Security Review

Threat-model at minimum:

- compromised public domain or CDN;
- compromised GitHub account/repository/workflow/action;
- same-channel checksum limitation;
- malicious archive and decompression/resource exhaustion;
- local symlink/hard-link/ownership/TOCTOU attacks;
- downgrade/prerelease/latest-race behavior;
- source-install takeover and unrelated skill overwrite;
- interrupted/concurrent activation;
- uninstall data loss or credential disclosure;
- debug, doctor, CI, and failure-output secret leakage.

## Acceptance Criteria

- [x] Fast tests cover version, metadata, archive, CLI, link, URL, and docs contracts.
- [x] Fault injection proves old or new complete state, never partial active state.
- [x] Concurrent mutations serialize and converge safely.
- [x] Dry-run performs zero durable writes.
- [x] Every negative network/archive case fails closed before activation.
- [ ] Ubuntu and macOS artifact installations pass from the same archive.
- [x] Ruby 3.3 and current Ruby tests pass; installed artifact needs no Bundler.
- [x] Public docs cover convenience, inspect-first, pinned, lifecycle, verification, source, and migration flows.
- [x] Documentation examples are executable contract fixtures where practical.
- [x] Token/binding/manifest/source/shell-profile sentinels remain byte-identical.
- [x] Release and external probes cannot silently skip once public distribution is enabled.
- [x] Independent security review has no unresolved Critical or High findings.
- [x] Release runbook includes immutable bad-release recovery.

## References

- `test/test_helper.rb:33-69`
- `test/support/installer_contract.rb`
- `.github/workflows/test.yml`
- [Secure use of GitHub Actions](https://docs.github.com/en/actions/reference/security/secure-use)
