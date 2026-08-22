---
title: "feat: automate immutable releases and provenance"
type: feat
status: in_progress
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-distribution-contract-plan.md
  - 2026-08-22-feat-lifecycle-cli-plan.md
  - 2026-08-22-feat-deterministic-release-artifact-plan.md
  - 2026-08-22-feat-versioned-install-lifecycle-plan.md
  - 2026-08-22-feat-public-bootstrap-installer-plan.md
---

# Automate Immutable Releases and Provenance

## Goal

Create a least-privilege release pipeline that tests one prepared artifact on
macOS and Linux, attests that exact artifact, attaches every required asset to a
draft GitHub Release, verifies it, and only then publishes an immutable release.

## Repository Prerequisites

- Finalize the public repository owner/name in the centralized distribution configuration.
- Enable GitHub Immutable Releases before the first public release; the setting
  applies only to future releases.
- Create a protected `release` environment with required reviewer approval and
  SemVer tag restrictions if the selected GitHub plan supports it.
- Ensure the audited RailsPress Engine commit used by the release gate is
  publicly fetchable; unlike scheduled compatibility CI, release CI must not
  silently skip a required engine contract.

## Trigger and Version Gate

- Primary trigger: pushed, reviewed `vX.Y.Z` tag.
- Optional manual dry-run: exact commit/tag with publication disabled.
- Validate tag syntax, authoritative version equality, changelog/release-note
  entry, tag ancestry/policy, and clean dependency lock state.
- Reject moving tags, branch names, prerelease mismatches, and a version already published.
- Never build public artifacts from an arbitrary workflow input branch.

## Pipeline Separation

### Unprivileged build/test job

- Default token permissions read-only or `{}` plus the minimum checkout permission.
- Run Ruby 3.3 and 4.0 fast/contract suites and shell/docs/hygiene checks.
- Build the prepared archive once, twice-build compare it, generate SHA256SUMS,
  and validate the release manifest.
- Upload that exact build output for downstream jobs; downstream jobs do not rebuild it.

### Artifact smoke matrix

- Download the exact build output on fixed GA Ubuntu and macOS runner labels.
- Install into temporary homes using the local bootstrap/artifact path.
- Exercise version, doctor, Codex/Claude/all installation, update simulation,
  offline rollback, uninstall, and user-data preservation.
- Confirm Bundler and Git are not required at packaged runtime.

### Attestation job

- Use current first-party `actions/attest@v4`, resolved and pinned to a reviewed
  full commit SHA during implementation.
- Do not use the superseded `actions/attest-build-provenance` or
  `actions/attest-sbom` wrappers for new work.
- Grant only `contents: read`, `id-token: write`, and `attestations: write`;
  add artifact-metadata permission only if linked artifacts are intentionally used.
- Attest the prepared archive and checksum/manifest set as designed.

### Privileged publication job

- Depend on every test, smoke, and attestation job.
- Grant `contents: write` only in this job.
- Use GitHub CLI with `GH_TOKEN`, not an unpinned third-party release action.
- Create a draft, upload the complete prepared asset set, verify names/digests
  and downloaded contents, then publish once.
- Never use overwrite/clobber behavior on a published asset.
- Use workflow concurrency keyed by release tag.

## Immutable Release Asset Set

- `railspress-agent.tar.gz`
- `SHA256SUMS`
- `release.json`
- generated provenance/release attestation discoverable through GitHub
- release notes naming supported Ruby/platforms and audited RailsPress Engine version

GitHub automatic source ZIP/tarballs remain available for source users but are
not described as installable or verified runtime artifacts.

## Recovery Rules

- A failure before publication leaves at most a draft release; no public partial release.
- A bad immutable release is never edited, retagged, or reused. Publish a new
  patch release and use the installed rollback mechanism.
- Domain/latest documentation changes only after the published release passes a
  post-publication download/verification smoke check.
- Preserve build logs and digest evidence without printing secrets or environment credentials.

## Action Security

- Pin every action, including GitHub first-party actions, to reviewed full SHAs
  and comment the human-readable version.
- Disable persisted checkout credentials when not needed.
- Do not execute pull-request-controlled code in a privileged release context.
- Keep build and publication permissions in different jobs.
- Treat action upgrades as reviewed dependency changes.

## Acceptance Criteria

- [x] Non-SemVer or version-mismatched tags cannot publish.
- [x] Release CI hard-fails if the required engine contract cannot run.
- [x] One exact artifact passes Ubuntu and macOS smoke tests; jobs do not rebuild it.
- [x] Repeated builds from the same commit have the same digest.
- [x] All actions are full-SHA pinned and workflow permissions are least-privilege.
- [ ] Current `actions/attest` provenance is generated and verifiable.
- [x] Draft contains the complete asset set and every digest verifies before publication.
- [ ] Published release is marked immutable and tag/assets cannot be replaced.
- [ ] `gh release verify`, `gh release verify-asset`, and `gh attestation verify`
  instructions work for the published archive.
- [x] Pipeline reruns cannot mutate an existing immutable version.
- [x] A failed pipeline cannot update the public latest installation path.

## Risks

- Full-SHA action pins are safe only when the selected SHA was reviewed and is
  updated intentionally.
- Attestations prove provenance, not that code is vulnerability-free.
- Publishing from a privileged job that rebuilds artifacts breaks the chain
  tested by the unprivileged jobs.
- Release immutability makes recovery discipline mandatory.

## References

- [Immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
- [Using artifact attestations](https://docs.github.com/en/actions/how-tos/secure-your-work/use-artifact-attestations/use-artifact-attestations)
- [GitHub Actions workflow permissions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)
- [`gh release create`](https://cli.github.com/manual/gh_release_create)
- [`gh release verify-asset`](https://cli.github.com/manual/gh_release_verify-asset)
