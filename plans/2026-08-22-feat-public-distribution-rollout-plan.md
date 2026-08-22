---
title: "feat: roll out public RailsPress Agent distribution"
type: feat
status: in_progress
date: 2026-08-22
---

# Roll Out Public RailsPress Agent Distribution

## Goal

Turn the current clone-and-symlink developer workflow into a safe public
installation experience while preserving source installs as a first-class
contributor workflow. The public path should begin at
`https://agents.railspress.org/install.sh`, install an exact immutable GitHub
Release, expose a stable lifecycle CLI, and never read, move, or delete API
tokens or trust bindings.

This is an execution index. Each linked plan owns one independently reviewable
slice of the implementation.

## Architectural Boundary

The distribution system owns application code only:

```text
$HOME/.railspress/
├── agent/                  # versioned application installation
├── bin/                    # stable command shim
├── tokens/                 # user data; never managed by install/update/uninstall
└── bindings/               # user data; never managed by install/update/uninstall
```

Release installs and source installs share the same CLI behavior but differ in
ownership:

- a release install uses a verified, versioned copy under `agent/versions/`;
- a source install intentionally links adapters to a developer checkout;
- migration between the modes is explicit and never overwrites an unknown
  skill target or Git checkout.

## Ordered Plan Set

| Order | Plan | Outcome | Depends on |
| --- | --- | --- | --- |
| 1 | [Distribution contract](2026-08-22-feat-distribution-contract-plan.md) | version, layout, ownership, platform, and artifact contracts | none |
| 2 | [Lifecycle CLI](2026-08-22-feat-lifecycle-cli-plan.md) | stable command path and compatibility wrappers | 1 |
| 3 | [Release artifact](2026-08-22-feat-deterministic-release-artifact-plan.md) | deterministic, allowlisted, validated archive | 1–2 |
| 4 | [Install lifecycle](2026-08-22-feat-versioned-install-lifecycle-plan.md) | atomic activation, update, rollback, migration, uninstall | 1–3 |
| 5 | [Public bootstrap and site delivery](2026-08-22-feat-public-bootstrap-installer-plan.md) | auditable curl entrypoint and domain contract | 1–4 |
| 6 | [Release automation](2026-08-22-feat-release-automation-provenance-plan.md) | tested immutable GitHub Releases and provenance | 1–5 |
| 7 | [Distribution tests and documentation](2026-08-22-test-public-distribution-contracts-plan.md) | macOS/Linux matrix and complete public instructions | 1–6 |
| 8 | [Embedded Ruby research](2026-08-22-research-embedded-ruby-distribution-plan.md) | evidence-based runtime packaging ADR | 1–7 complete |

## Milestones

### Milestone A: stable local product boundary

Complete plans 1 and 2. A user or installed skill can invoke one stable command
without knowing where the repository lives. Existing direct scripts remain
compatible wrappers.

### Milestone B: installable versioned product

Complete plans 3 and 4. A prepared local release can be installed, upgraded,
rolled back, and uninstalled without network access and without touching user
data.

### Milestone C: public release channel

Complete plans 5 through 7. The hosted bootstrapper installs exact GitHub
Release assets, CI proves the artifact and installer on macOS and Linux, and
the README presents both public and source workflows.

### Milestone D: runtime packaging decision

Only after the baseline public distribution is working, execute plan 8. That
research may remove the Ruby prerequisite, but it must not delay or distort the
stable CLI, filesystem, release, and lifecycle contracts.

## Global Invariants

- Never install from a mutable branch or execute content from `main`.
- Resolve an exact SemVer release before downloading application code.
- Verify the prepared archive before extraction or execution.
- Never run installation as root or with `sudo`.
- Never read, print, move, chmod, archive, or delete `tokens/` or `bindings/`.
- Never replace an adapter target not demonstrably owned by this installation.
- A failed install or update leaves the previously active version runnable.
- Release artifacts require Ruby standard library only; Bundler remains a
  development/test dependency.
- GitHub repository coordinates and public URLs have one authoritative
  configuration source because repository ownership is not yet final.

## Release-Level Definition of Done

- [ ] All seven baseline implementation plans are complete.
- [ ] A fresh macOS user and a fresh Linux user can install an exact release.
- [x] Latest, pinned-version, Codex-only, Claude-only, and all-adapter flows pass.
- [x] Update and rollback preserve a known-good active version through failure.
- [x] Uninstall preserves every project manifest, API token, and trust binding.
- [x] The public bootstrapper and inspect-first alternative are documented.
- [x] Source contributors retain the clone-and-symlink workflow.
- [ ] GitHub Releases are immutable and the prepared archive has checksums and
  verifiable provenance.
- [x] No unresolved Critical or High installer/supply-chain findings remain.
- [x] Embedded Ruby research begins only after the baseline is released or is
  otherwise demonstrably complete.

## References

- [GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases)
- [Immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
- [Artifact attestations](https://docs.github.com/en/actions/concepts/security/artifact-attestations)
- [curl command-line options](https://curl.se/docs/manpage.html)
