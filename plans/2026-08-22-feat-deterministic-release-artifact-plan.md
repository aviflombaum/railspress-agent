---
title: "feat: build deterministic release artifacts"
type: feat
status: completed
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-distribution-contract-plan.md
  - 2026-08-22-feat-lifecycle-cli-plan.md
---

# Build Deterministic Release Artifacts

## Goal

Produce a prepared, allowlisted archive that can be installed without Git or
Bundler, is byte-reproducible from the same source commit, and can be validated
before any contained code is executed.

## Outputs

```text
dist/
├── railspress-agent.tar.gz
├── SHA256SUMS
└── release.json
```

The archive has one root, `railspress-agent-X.Y.Z/`, and includes its own
`release.json`. GitHub's automatically generated source archives are not the
installable artifact because they do not enforce the package allowlist or the
prepared metadata contract.

## Release Manifest

Record at least:

- schema version;
- RailsPress Agent version and `vX.Y.Z` tag;
- full Git commit SHA;
- minimum Ruby version and supported OS families;
- canonical repository coordinate;
- every packaged path with type, normalized mode, byte size, and SHA-256;
- the allowed executable entrypoints.

The manifest contains no timestamps that vary between identical builds unless
they are derived from a reproducible source such as `SOURCE_DATE_EPOCH`.

## Package Allowlist

Include only runtime and public-reference material:

- `bin/`, `lib/`, runtime `scripts/`, `adapters/`, required `docs/`,
  `templates/`, `LICENSE`, and version/release metadata.

Explicitly reject:

- `.git`, `.github`, plans, todos, tests, `Gemfile*`, `.bundle`, vendored gems;
- `RAILSPRESS.md`, `.railspress*`, tokens, bindings, authorization data;
- sockets, devices, FIFOs, unexpected symlinks, editor/OS files, and temporary
  build output.

## Builder Design

- Add `scripts/build-release`, backed by standard-library Ruby where useful.
- Require a clean tracked checkout for release mode.
- Require the exact tag to match the authoritative version.
- Permit an explicit test/dev mode to build an unpublished artifact from a
  commit, clearly marked non-release.
- Normalize path order, uid/gid names, modes, mtimes, tar headers, and gzip
  metadata so two builds from the same commit are byte-identical.
- Create output through a private staging directory and atomically publish a
  complete `dist/` set.
- Compute SHA-256 after the final archive is complete.

## Defensive Validator

Before extraction, validate the archive table without trusting path names:

- exactly one expected top-level directory;
- no absolute, empty, duplicate, `.`/`..`, backslash-confused, control-character,
  or Unicode-normalization-colliding paths;
- no device, socket, or FIFO entries;
- no hard links and no symlink whose resolved target escapes the archive root;
- no file absent from the release manifest and no manifest entry absent from the archive;
- every content hash, size, type, and executable mode matches.

Extraction occurs only after the outer archive checksum and member-table checks
succeed. Post-extraction validation runs before activation.

## Implementation Steps

1. Add the allowlist and release-manifest schema.
2. Implement deterministic staging and tar/gzip production.
3. Implement portable SHA256SUMS generation.
4. Implement pre-extraction table validation and post-extraction manifest validation.
5. Add a packaged CLI smoke test that runs with Bundler variables unset.
6. Build twice and compare archive bytes in CI.
7. Verify executable modes and docs/skill parity inside the artifact.

## Acceptance Criteria

- [x] Exact version/tag/commit alignment is required for a release build.
- [x] Two builds of one commit produce the same archive SHA-256.
- [x] The archive uses one expected root and only allowlisted files.
- [x] Packaged execution requires Ruby standard library but not Bundler or Git.
- [x] SHA256SUMS contains one normalized, unambiguous archive entry.
- [x] Traversal, absolute path, duplicate, link escape, special-file, and manifest mismatch fixtures fail closed.
- [x] Credentials, bindings, project manifests, test files, and local build state cannot enter the artifact.
- [x] macOS `bsdtar` and Linux GNU tar can extract the validated archive.
- [x] Failed builds leave no partial release asset in `dist/`.

## Risks

- Tar implementations encode metadata differently; reproducibility must be
  proven on the selected build environment, not assumed across every host.
- An allowlist that is too broad can package secrets; one that is too narrow can
  produce a release that passes source tests but lacks runtime docs or helpers.
- Checking a checksum after extraction is too late.

## References

- [GitHub release assets](https://docs.github.com/en/rest/releases/assets?apiVersion=2026-03-10)
- [GNU tar archive extraction considerations](https://www.gnu.org/software/tar/manual/html_node/extract.html)
- [GitHub release integrity verification](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity)
