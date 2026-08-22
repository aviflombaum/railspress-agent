---
title: "feat: publish the public bootstrap installer"
type: feat
status: in_progress
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-distribution-contract-plan.md
  - 2026-08-22-feat-lifecycle-cli-plan.md
  - 2026-08-22-feat-deterministic-release-artifact-plan.md
  - 2026-08-22-feat-versioned-install-lifecycle-plan.md
---

# Publish the Public Bootstrap Installer

## Goal

Provide a small, auditable POSIX bootstrapper at
`https://agents.railspress.org/install.sh` that resolves an exact immutable
release, verifies it, and delegates durable installation to the packaged
lifecycle CLI.

The bootstrapper is a delivery shim, not the RailsPress Agent implementation.
It contains no project, site, API, token, or trust-binding configuration.

## Public Entry Points

Convenience form:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  https://agents.railspress.org/install.sh | sh
```

Flags with a pipeline:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  https://agents.railspress.org/install.sh | \
  sh -s -- --version 1.0.0 --codex
```

Auditable/reliable form, documented immediately beside it:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  -o railspress-install.sh \
  https://agents.railspress.org/install.sh
less railspress-install.sh
sh railspress-install.sh --version 1.0.0 --codex
```

Explain that a POSIX pipeline can report the final shell's status even if the
download side fails; the inspect-then-run form is the strongest documented
operational path.

## Bootstrap Command Contract

```text
install.sh [--version X.Y.Z] [--codex|--claude|--all]
           [--dry-run] [--help]
```

- No version means latest published stable, never draft/prerelease.
- An explicit version is exact and never falls back to latest.
- With no adapter flag, install every detected supported runtime; when none is
  detected, install the core CLI and print exact follow-up commands.
- The script is noninteractive because piped stdin cannot safely carry prompts.
- Conflicts stop with recovery instructions; they are never resolved by a hidden
  confirmation or force default.
- `--dry-run` may download and validate in private temporary storage but makes
  no durable filesystem changes.

## Prerequisite Phase

Before any durable mutation:

1. Refuse root and ambiguous sudo environments.
2. Require an absolute, existing, current-user-owned `HOME`; the first public
   installer intentionally has no arbitrary prefix option.
3. Detect supported macOS/Linux OS and architecture for diagnostics.
4. Require POSIX `sh`, curl with the needed protocol flags, tar, and Ruby 3.3+.
5. Verify Ruby standard-library modules used by the packaged runtime load.
6. State plainly that this baseline release requires Ruby; do not install a
   partial package when it is missing.

The later embedded-Ruby research plan may change the downloaded artifact
matrix, not these preflight/failure invariants.

## Exact-Version Resolution

- Keep GitHub Releases canonical; the public domain is the friendly bootstrap
  entrypoint.
- For latest, follow only the GitHub release-page HTTPS redirect, capture the
  final URL, validate the exact canonical repository and `vX.Y.Z` tag, then use
  that exact tag for every asset download.
- Never download from a branch archive, raw `main`, an unvalidated redirect
  host, or two separate `latest` URLs that could race across releases.
- Validate user-supplied versions before including them in any URL or path.

## Download and Verification

- Use `umask 077`, `mktemp -d`, and a cleanup trap.
- Bootstrap endpoint itself must return direct HTTPS `200`; do not rely on a
  redirect for the code piped to `sh`.
- GitHub asset downloads may follow a small bounded number of redirects using
  only HTTPS: `--location --proto '=https' --proto-redir '=https'`.
- Never use `--location-trusted`, `--insecure`, credentials, cookies, or auth headers.
- Use bounded connection/overall timeouts and limited retries only for safe GETs.
- Download archive and `SHA256SUMS` as files; never stream an archive into tar.
- Require one exact expected checksum filename and one lowercase 64-hex digest.
- In the Ruby-required phase, compute the digest with Ruby `Digest::SHA256` to
  avoid GNU/BSD checksum-command divergence.
- Checksum succeeds before archive table inspection, extraction, or code execution.
- Perform minimal member-name/type validation before extraction and delegate the
  complete manifest/content validation to the packaged lifecycle CLI.

A checksum from the same release channel detects corruption but is not an
independent publisher trust root. Public docs must distinguish that property
from GitHub immutable-release attestations.

## Durable Installation Handoff

1. Invoke the packaged CLI with the verified archive/version and selected adapters.
2. Pass no credential-related environment variables.
3. Let the CLI acquire the lifecycle lock, stage, validate, activate, and install adapters.
4. On success, print version, installation root, active adapter targets, stable
   command path, PATH guidance, update/rollback/uninstall commands, and the
   user-data locations that were not touched.
5. Do not modify `.zshrc`, `.bashrc`, `.profile`, or other shell startup files.
6. Collect no telemetry; any future analytics require a separate opt-in privacy design.

## Installed Updater Transport

The same plan completes the network side of `railspress-agent update`; the
versioned lifecycle plan owns only verified local-artifact state transitions.

- Implement an explicit standard-library HTTPS release client with bounded
  timeouts and redirect count, exact canonical host validation, and no auth.
- Resolve latest once to an exact tag and download the exact archive/checksum
  pair using the same rules as the bootstrapper.
- Share generated distribution coordinates and contract fixtures so the shell
  bootstrap and Ruby updater cannot silently drift.
- Never use project `RAILSPRESS.md` host/token configuration for software updates.
- An offline or failed update leaves the active installation untouched and
  reports the exact pinned-version retry command.

## `agents.railspress.org` Delivery Contract

- `/install.sh` returns direct `200`, `text/plain`, begins with the expected
  shebang, and is byte-identical to the reviewed repository source.
- Serve only over TLS with HSTS at the domain level.
- Use short cache/revalidation for `/install.sh`; optionally expose immutable
  versioned bootstrap paths such as `/install/v1.sh` with long immutable caching.
- Never return a marketing HTML page with `200` for a missing/error script.
- The site links to inspect-first instructions, exact GitHub Release assets,
  checksum/provenance verification, supported platforms, source installation,
  and uninstall data preservation.
- If the website lives in another repository, this repository exports the
  tested bootstrap asset and its digest; define a separate deployment plan in
  that repository rather than hand-copying it.

## Tests

- Stub curl through a controlled test PATH so ordinary tests never contact the
  real domain or GitHub.
- Cover latest, pinned, prerelease exclusion, every adapter selector, neither
  runtime detected, dry-run, path spaces, and idempotent reinstall.
- Cover 404/500, timeout, truncated body, redirect loop, HTTP downgrade,
  unexpected host, malformed version/checksum, checksum mismatch, hostile
  archive, missing/old Ruby, root/sudo ambiguity, and interrupted handoff.
- Assert every failure before activation leaves no durable installation change.
- Add opt-in external probes only after the domain and public release exist.

## Acceptance Criteria

- [ ] Bootstrap source is POSIX `sh`, ShellCheck-clean, small, and independently auditable.
- [x] Latest resolves once to an exact stable SemVer release.
- [x] Explicit versions never fall back or silently upgrade/downgrade.
- [x] No archive content executes before checksum verification.
- [x] Redirects are bounded, HTTPS-only, unauthenticated, and host-validated.
- [x] Missing prerequisites fail before durable mutation with actionable output.
- [x] Dry-run changes no durable file and prints the exact planned operations.
- [x] Piped execution never prompts on stdin.
- [x] Shell profiles, tokens, bindings, and project manifests remain untouched.
- [ ] Domain endpoint has tested byte parity, status, MIME type, cache, TLS, and non-HTML fallback behavior.
- [x] Source and release installation conflicts receive an explicit migration path.

## Risks

- `curl | sh` is inherently a trust decision about the served domain; preserve
  the inspect-first alternative and keep the bootstrapper tiny.
- A same-channel checksum does not protect against a compromised publisher.
- Unconstrained redirects can convert GitHub hosting into arbitrary code download.
- Portable shell features are narrower than Bash; test with `dash` and macOS `/bin/sh`.

## References

- [curl manual](https://curl.se/docs/manpage.html)
- [GitHub stable release links](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases)
- [Verify release integrity](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity)
