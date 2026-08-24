# Changelog

All notable RailsPress Agent changes are documented here. Releases follow
[Semantic Versioning](https://semver.org/).

## 0.3.0 - 2026-08-24

- Add `railspress-agent connect` to compose first-use trust approval,
  bootstrap exchange, secure API-key storage, and `/prime` verification.
- Report installed Codex/Claude skills and the next connection action after
  installation, and include adapter/project state in human `doctor` output.
- Clarify the CLI-versus-skill ownership boundary and add a consolidated
  manual/no-CLI fallback protocol.
- Simplify the recommended public installer command while retaining the
  inspect-first and pinned installation options.
- Keep unattended CLI and subprocess tests isolated from the developer's
  controlling terminal while retaining explicit PTY coverage for prompts.

## 0.2.3 - 2026-08-22

- Install Ubuntu 24.04's `libvips42t64` runtime before RailsPress Engine live
  checks so the engine's `ruby-vips` dependency can load in release CI.
- Publish the complete 0.2 release after the immutable 0.2.2 tag stopped during
  Rails boot, before creating a GitHub release or deploying the installer.

## 0.2.2 - 2026-08-22

- Resolve and invoke RailsPress Engine's exact Bundler executable before the
  live test switches to an isolated home, preserving both credential isolation
  and reliable CI gem discovery.
- Publish the complete 0.2 release after the immutable 0.2.1 tag stopped in CI
  before creating a GitHub release or deploying the installer.

## 0.2.1 - 2026-08-22

- Provision RailsPress Engine's locked Bundler and dependencies before live
  compatibility checks in release CI and the moving-main canary.
- Publish the complete onboarding, prime, security, documentation, and testing
  work prepared for 0.2.0; the immutable 0.2.0 tag did not publish a release
  because its CI stopped before the Engine could boot.

## 0.2.0 - 2026-08-22

- Add first-class `onboard` and `prime` CLI workflows for RailsPress Engine.
- Add command-specific help, stable JSON error envelopes, milestone reporting,
  and output sanitization for agent automation.
- Harden bootstrap exchange, token persistence, cross-process locking, file
  permissions, rollback behavior, and malformed-response handling.
- Add Codex and Claude adapter guidance for project trust, one-time bootstrap
  exchange, API discovery, and safe draft-first publishing.
- Add a documented CLI API and expanded installation, onboarding, testing, and
  release documentation.
- Add live RailsPress Engine contract coverage, packaged CLI flows, release
  smoke tests, and a scheduled compatibility canary against Engine `main`.
- Exclude macOS Finder metadata from prepared release archives.
- Require release CI to exercise the real Engine flow before publishing and to
  deploy and probe the reviewed public installer.

## 0.1.2 - 2026-08-22

- Improve installer terminal detection and interaction coverage.
- Correct public release asset verification.

## 0.1.1 - 2026-08-22

- Improve the interactive installer setup flow and Linux CI coverage.

## 0.1.0 - 2026-08-22

- Initial RailsPress Agent release.
