---
title: "feat: implement versioned install lifecycle"
type: feat
status: completed
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-distribution-contract-plan.md
  - 2026-08-22-feat-lifecycle-cli-plan.md
  - 2026-08-22-feat-deterministic-release-artifact-plan.md
---

# Implement Versioned Install Lifecycle

## Goal

Install, activate, update, roll back, migrate, and uninstall prepared releases
without breaking a currently working installation or touching RailsPress user
data.

This plan owns state transitions after a verified archive exists. Network
download belongs to the public bootstrap plan.

## State Model

```text
downloaded -> checksum_verified -> archive_validated -> staged
  -> contents_validated -> installed -> active
```

A transition failure before `active` leaves `current`, adapter targets, and the
CLI shim resolving to the former version. An activation is successful only
after post-switch doctor checks pass; otherwise the previous pointer is
restored.

## Stable Link Design

- `agent/current` is the single release activation pointer.
- The command shim resolves `agent/current/bin/railspress-agent` at invocation.
- Release-mode adapter targets point through `agent/current/adapters/...`, so an
  update does not replace each runtime's skill target.
- Release-mode linking must not canonicalize that source with `File.realpath`;
  doing so would pin the installed skill to `versions/X.Y.Z` and defeat atomic
  activation. Source mode continues using a canonical checkout target.
- `agent/previous` records the last known-good release only after a successful
  activation.
- Link swaps use create-new-link plus atomic rename inside the same directory.
- Do not use rename semantics that can overwrite an unexpected foreign target;
  inspect ownership metadata immediately before activation and fail closed on
  mismatch.

## Lifecycle Commands

### Install local artifact

- Accept an already downloaded archive plus expected checksum/version.
- Serialize through an owner-only installation lock.
- Refuse root execution.
- Stage and validate, then move into `versions/X.Y.Z` without overwriting an
  existing version with different contents.
- Activate only after adapter conflicts are resolved explicitly.

### Update

- Resolve an exact version before invoking this lifecycle.
- No-op successfully when exact content is already active.
- Keep the former active version and at least one rollback target.
- Default update stays within the installed major version. Crossing a SemVer
  major requires an explicit version until a future compatibility policy proves
  unattended major upgrades safe.
- Never clean old versions until activation and doctor succeed.
- Retain active plus at least one prior known-good version. Broader cleanup is
  an explicit prune operation, never a pre-activation side effect.

### Rollback

- Default to the recorded previous known-good release.
- Permit an explicit installed version after full manifest validation.
- Refuse an uninstalled, corrupt, or incompatible version.
- Never download implicitly during rollback.

### Uninstall

- Remove only adapter links, command shims, metadata, and version directories
  proven to be owned by this release installation.
- If a managed path changed after installation, stop and preserve it.
- Preserve `$HOME/.railspress/tokens`, `$HOME/.railspress/bindings`, every
  `RAILSPRESS.md`, source checkout, and unknown adapter target.
- Offer no `--purge-data` option in this release.

## Source-to-Release Migration

1. Detect adapter links owned by a valid RailsPress Agent source checkout.
2. Explain that release mode will stop following source changes.
3. Require an explicit migration option or command; never infer consent from
   running the ordinary installer.
4. Install and validate the release before changing source adapter links.
5. Switch only recognized RailsPress-owned links.
6. Do not delete or move the checkout.
7. Provide an explicit command to reinstall source mode later.

If `$HOME/.railspress/agent` itself is a Git checkout, require the user to move
or explicitly select a different release prefix. The installer must not nest
versions inside or modify that checkout.

## Concurrency and Durability

- Use one private lock per installation root with bounded waiting and useful
  owner/PID diagnostics where portable.
- Concurrent identical installs converge on one valid version.
- Concurrent different-version mutations serialize; stale observations never
  authorize replacement.
- Fsync staged files and containing directories where supported before pointer
  swaps; tolerate documented unsupported-filesystem errors only.
- Interrupt tests cover every state boundary.

## Acceptance Criteria

- [x] Fresh local-artifact install produces valid current, shim, metadata, and selected adapters.
- [x] Reinstalling identical content is idempotent.
- [x] A failed update leaves the old CLI and adapters runnable.
- [x] Successful update records a validated rollback target.
- [x] Rollback performs no network access and rejects corrupt versions.
- [x] Concurrent lifecycle operations cannot produce partial or mixed versions.
- [x] Unknown files/symlinks/directories and raced targets are preserved.
- [x] Source-to-release migration is explicit, reversible, and never deletes the checkout.
- [x] Uninstall removes only provably owned application paths.
- [x] Tokens, bindings, manifests, and credentials remain byte-for-byte unchanged across every flow.
- [x] No lifecycle command requires Bundler.

## Risks

- Linking adapters through `current` makes the pointer security-critical;
  ownership and symlink-ancestor validation must precede every mutation.
- File locking differs across filesystems and platforms; correctness must not
  depend on PID text alone.
- Cleaning historical versions too aggressively can destroy the only rollback
  path after a latent compatibility failure.

## References

- `scripts/install-skill:44-73`
- `test/support/installer_contract.rb:24-122`
- `scripts/store-token` for private staging and atomic-write patterns
