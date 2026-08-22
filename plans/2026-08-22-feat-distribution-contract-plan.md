---
title: "feat: define the public distribution contract"
type: feat
status: completed
date: 2026-08-22
depends_on: []
---

# Define the Public Distribution Contract

## Goal

Establish the stable version, filesystem, ownership, platform, and release
interfaces that every later installer and lifecycle command must honor.

## Current Problem

The README currently directs users to clone into `$HOME/.railspress/agent`, and
the adapter installers link directly into that checkout. There is no agent-kit
version source, installed-release metadata, application/data ownership model,
or canonical distribution URL. Implementing a downloader before defining these
contracts would make migration and rollback behavior accidental.

## Decisions to Encode

### Authoritative version and coordinates

- Add one SemVer value, proposed as `RailspressAgent::VERSION` in
  `lib/railspress_agent/version.rb`.
- Store the version without a leading `v`; release tags use `vX.Y.Z`.
- Centralize canonical repository coordinates, release-download base, public
  installer URL, and default installation root. Do not scatter the temporary
  `aviflombaum/railspress-agent` coordinate through scripts and docs.
- Treat a prerelease identifier according to SemVer; `latest stable` must not
  resolve to a prerelease.

### Release installation layout

```text
$HOME/.railspress/
├── agent/
│   ├── versions/<version>/
│   ├── current -> versions/<version>
│   ├── previous -> versions/<version>     # optional rollback pointer
│   └── install.json                       # non-secret ownership metadata
├── agent.lock                             # persistent cross-lifecycle mutex
├── bin/
│   └── railspress-agent                   # stable shim into agent/current
├── tokens/                                # existing user data
└── bindings/                              # existing user data
```

- `install.json` records install mode, active/previous version, managed adapter
  targets, canonical repository, and schema version; it contains no credential
  or project configuration.
- Application directories and metadata are current-user-owned and private.
- Tokens and bindings are sibling user-data roots and are outside the
  installer's ownership graph.
- Temporary downloads/staging use a private `mktemp` directory and are not
  retained inside `tokens/` or `bindings/`.
- Keep v1's public installation root fixed. Tests isolate through temporary
  `HOME`; a custom prefix is a future contract, not an unchecked arbitrary-path
  option in the first installer.

### Source installation layout

- Continue supporting an arbitrary developer checkout.
- Change public examples to clone under a source-oriented path such as
  `$HOME/src/railspress-agent`, not the release installation root.
- Record source mode explicitly when managed by the lifecycle CLI.
- Detect a Git checkout already occupying `$HOME/.railspress/agent` and refuse
  release installation until the user chooses an explicit migration path.

### Prepared release asset contract

- Exact tag URL: `/releases/download/vX.Y.Z/railspress-agent.tar.gz`.
- Stable checksum asset: `SHA256SUMS`, containing exactly one normalized entry
  for the prepared archive.
- Archive contains one top-level directory named
  `railspress-agent-X.Y.Z/` and an internal `release.json` manifest.
- The allowlisted payload includes runtime `bin/`, `lib/`, `scripts/`, adapters,
  canonical docs, templates, `LICENSE`, and version/release metadata.
- It excludes `.git`, CI, plans, todos, tests, Bundler state, local manifests,
  tokens, bindings, editor files, and generated output.

### Initial platform support

- macOS and Linux.
- POSIX `sh`, `curl` with required security options, `tar`, and one supported
  SHA-256 implementation.
- Ruby `>= 3.3` plus standard library only for the initial runtime.
- Native Windows is explicitly unsupported until it has its own installation
  and filesystem contract.

## Implementation Steps

1. Add the version and centralized distribution configuration modules.
2. Add a machine-readable install/release metadata schema with strict required
   fields and tolerant additive fields.
3. Document application ownership versus user-data ownership.
4. Add helpers that compute paths from validated `HOME`
   without evaluating shell content or following unsafe symlink ancestors.
5. Define source, release, and unmanaged installation states.
6. Add fixture metadata for each state and invalid schema/version cases.
7. Add contract tests that every later plan can reuse.

## Security Requirements

- Reject relative, root, nonexistent-home, repository-local user-data, and
  symlink-escaping installation roots.
- Metadata cannot name arbitrary deletion targets; managed paths must be
  derived from the installation root and known adapter roots.
- Repository/download configuration is release-owned, not read from an
  untrusted project checkout.
- No installer metadata may contain token-shaped values or authorization
  headers.

## Acceptance Criteria

- [x] One code-defined SemVer value drives CLI, archive, tag, and documentation checks.
- [x] Release and source installation states are machine-detectable.
- [x] The application/data ownership boundary is documented and tested.
- [x] Archive names, top-level root, checksum file, and manifest schema are fixed.
- [x] Repository/domain coordinates have one authoritative source.
- [x] Ruby, OS, shell, curl, tar, and checksum prerequisites are explicit.
- [x] Existing `$HOME/.railspress/agent` Git checkouts are detected without mutation.
- [x] Package management never accepts metadata-controlled arbitrary deletion paths.
- [x] Invalid paths, unsafe metadata, and token-shaped metadata are rejected.
- [x] No implementation in this phase downloads or publishes anything.

## Risks

- Changing the layout later would complicate every update and uninstall path.
- Reusing the current clone destination without migration could overwrite a
  contributor checkout.
- A configurable prefix can become an arbitrary-file deletion primitive unless
  all owned paths remain strictly derived and validated.

## References

- `README.md:23-45`
- `scripts/install-skill:29-73`
- `scripts/install-codex:4-12`
- [SemVer](https://semver.org/)
