---
title: "feat: add the RailsPress Agent lifecycle CLI"
type: feat
status: completed
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-distribution-contract-plan.md
---

# Add the RailsPress Agent Lifecycle CLI

## Goal

Create one stable command boundary for users, installed skills, source
checkouts, and future packaged runtimes. Eliminate the need for instructions to
guess a checkout path such as `scripts/check-project-config`.

## Command Contract

```text
railspress-agent version
railspress-agent help [COMMAND]
railspress-agent install codex|claude|all [--source PATH]
railspress-agent migrate-source-install codex|claude|all
railspress-agent doctor [--start DIR] [--json]
railspress-agent update [--version VERSION]
railspress-agent rollback [VERSION]
railspress-agent uninstall [codex|claude|all]
railspress-agent config check [--start DIR]
railspress-agent config trust [--start DIR] [--replace]
railspress-agent token store TOKEN_FILE
```

Mutating package commands support `--dry-run`; dry-run may inspect and validate
temporary inputs but performs no durable filesystem change.

This plan implements command dispatch, version/help, adapter installation,
doctor, configuration/trust/token routing, and compatibility wrappers. Network
update, rollback, and release uninstall behavior are completed by the versioned
lifecycle plan, but their public syntax and unsupported-state errors are fixed
here.

`install <adapter>` manages adapters for an already available core. Bare
`uninstall` removes the owned release application and every owned adapter;
`uninstall <adapter>` removes only that managed adapter link. The bootstrapper
owns first acquisition of the core release.

## Architecture

- Add `bin/railspress-agent` as a thin executable dispatcher.
- Extract reusable standard-library Ruby code under `lib/railspress_agent/`.
- Convert current executables into thin compatibility wrappers so existing
  automation continues to work.
- Preserve the exact JSON payloads and exit statuses of config/trust helpers.
- Preserve stdin-only token storage; a token is never accepted as an argument,
  option, config value, or environment-derived default.
- Installed skills use `railspress-agent ...` or the stable absolute shim path,
  not repository-relative scripts.
- Release adapter creation preserves the literal source path through `current`.
  The existing installer resolves sources with `File.realpath`, so it cannot be
  reused unchanged for release mode or it would pin the adapter to one version.

## Adapter Installation Modes

### Release mode

Adapters point only to RailsPress-owned stable paths derived from `current`.
Updates must not require replacing an otherwise valid adapter target.

### Source mode

`install --source /absolute/checkout` intentionally links adapters to that
checkout for contributors. The checkout must contain the expected adapter and
version inventory. It is recorded as source-owned and is never treated as a
deletable release version.

Legacy direct-script source installs create no release-version state and are
recognized conservatively from their exact checkout link and inventory.

### Conflict behavior

- Exact RailsPress-owned target: idempotent success.
- Different RailsPress source/release target: explain explicit migration path.
- Unknown symlink, directory, or file: refuse and preserve it.
- Target created concurrently: refuse or recognize exact idempotent ownership;
  never overwrite.

`migrate-source-install` changes only a positively identified RailsPress source
adapter link after a complete release core is installed. It never moves or
deletes the checkout.

## Doctor Contract

`doctor` is local and read-only. It reports:

- agent version, Ruby version, installation mode, root, and active release;
- CLI shim and `current`/`previous` link validity;
- installed Codex/Claude adapter targets and ownership;
- application directory ownership/modes and release-manifest consistency;
- whether the current directory has a discoverable manifest and whether its
  non-secret trust binding validates, when `--start` is supplied.

It never reads a token file, contacts RailsPress, prints trust-record contents
unnecessarily, changes permissions, or conflates itself with
`bin/rails railspress:doctor` in a host Rails app.

Define stable nonzero categories for broken activation, corrupt release,
adapter conflict, unsupported runtime, and unsafe ownership, with optional
machine-readable JSON.

## Implementation Steps

1. Add command parser/dispatcher and consistent usage/error helpers.
2. Extract adapter installation logic while preserving atomic no-replace behavior.
3. Wrap config validation/trust and token storage behind library calls without
   weakening their security contracts.
4. Implement version/help and read-only doctor.
5. Add source-install detection and metadata.
6. Replace installed skill and canonical doc command references with the stable
   command interface while keeping direct wrappers documented for compatibility.
7. Add tests for each command, output mode, exit status, and ownership state.

## Compatibility Rules

- `scripts/install-codex`, `install-claude`, and `install-all` continue to work.
- `scripts/check-project-config`, `trust-project-config`, and `store-token`
  continue to work with their current interfaces.
- Compatibility wrappers contain no duplicated security/business logic.
- Removal of wrappers requires a future major-version decision, not this work.

## Acceptance Criteria

- [x] The complete command tree has deterministic help and usage errors.
- [x] `version` matches the authoritative release version.
- [x] Release and source adapter installs are idempotent and never overwrite unknown targets.
- [x] Config/trust exit codes and JSON outputs remain compatible.
- [x] `token store` reads only stdin and never emits a token.
- [x] `doctor` is read-only, offline, secret-free, and distinguishes install modes.
- [x] Dry-run leaves a before/after filesystem snapshot unchanged.
- [x] Installed skills no longer depend on an unspecified checkout-relative script path.
- [x] Existing script entrypoints pass their original contract tests.
- [x] Command tests cover paths with spaces, missing HOME/Ruby state, concurrent installs, and malformed options.

## Risks

- A broad CLI could accidentally mix package management and credential behavior;
  keep subcommands isolated and preserve the existing trust boundary.
- A release updater written before ownership metadata exists could delete source
  files or user targets.
- A stable command on `PATH` must not depend on shell startup-file mutation.

## References

- `scripts/install-skill:29-73`
- `scripts/lib/project_config.rb`
- `scripts/store-token`
- `test/support/installer_contract.rb`
