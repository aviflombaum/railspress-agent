# Release Runbook

This runbook publishes prepared RailsPress Agent assets. GitHub-generated source
archives remain source downloads and are not installable runtime artifacts.

## One-Time Repository Setup

Before the first public release:

1. Make `aviflombaum/railspress-agent` public.
2. Enable GitHub Immutable Releases.
3. Protect release tags matching `v*`.
4. Create a protected `release` environment with required reviewers.
5. Keep workflow Actions restricted to reviewed, full-SHA pins.
6. Make the audited RailsPress Engine commit publicly fetchable.
7. Configure `agents.railspress.org` for TLS and HSTS.

The release workflow cannot safely compensate for missing repository-level
immutability or environment protection.

## Prepare a Version

Update `VERSION` using semantic versioning without a leading `v`. Keep
`RailspressAgent::VERSION` synchronized. Release tags include the leading `v`.

Run the local release checklist:

```sh
bundle exec rake test:all
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
  bundle exec rake test:contract
```

Build an unpublished candidate twice outside the checkout. Compare its bytes
and inspect `release.json`:

```sh
first=$(mktemp -d)
second=$(mktemp -d)
scripts/build-release --dev --output "$first"
scripts/build-release --dev --output "$second"
cmp "$first/railspress-agent.tar.gz" \
  "$second/railspress-agent.tar.gz"
```

Review supported Ruby versions, platforms, API compatibility, installer output,
and user-data preservation before tagging.

## Publish

Create and push a reviewed tag matching `VERSION`:

```sh
git tag -s v0.1.0
git push origin v0.1.0
```

The pinned release workflow then:

1. validates tag, version, and source commit alignment;
2. runs tests and the required engine contract;
3. builds the prepared artifact twice and compares digests;
4. smoke-tests one exact artifact on Ubuntu and macOS;
5. creates GitHub artifact attestations;
6. uploads a complete draft release;
7. downloads and verifies every draft asset;
8. publishes the draft without replacing any existing release.

The immutable asset set is:

```text
railspress-agent.tar.gz
SHA256SUMS
release.json
```

Never upload a rebuilt artifact during a downstream job. Every job must consume
the artifact produced by the unprivileged build job.

## Verify Publication

Verify the published release and archive:

```sh
gh release verify v0.1.0 \
  --repo aviflombaum/railspress-agent
gh release download v0.1.0 \
  --repo aviflombaum/railspress-agent \
  --pattern railspress-agent.tar.gz
gh release verify-asset v0.1.0 railspress-agent.tar.gz \
  --repo aviflombaum/railspress-agent
gh attestation verify railspress-agent.tar.gz \
  --repo aviflombaum/railspress-agent \
  --signer-workflow aviflombaum/railspress-agent/.github/workflows/release.yml
```

Run a clean-home installation from the exact published version. Check
`version`, `doctor`, selected adapters, rollback retention, uninstall, and
user-data sentinels.

## Publish the Domain Installer

Download the release workflow's `domain-installer` artifact. Verify its
`install.sh.sha256`, then deploy `install.sh` byte-for-byte to:

```text
https://agents.railspress.org/install.sh
```

Require a direct HTTPS `200`, `text/plain`, HSTS, short cache revalidation, and
the expected shebang. Never serve marketing HTML with status `200` for an
installer failure.

Deploy only after the GitHub release passes published-asset verification.
Compare the deployed bytes against the tagged source, then run the external
probe described in [Testing](testing.md#external-channel-probes).

## Bad Release Recovery

Never move a published tag. Never replace an immutable release asset.

1. Tell installed users to run `railspress-agent rollback`.
2. Diagnose the failure without mutating the published release.
3. Prepare and publish a new patch version.
4. Verify the patch before updating the public latest path.
5. Record the affected versions and recovery steps in release notes.

A failed workflow may leave a draft. Inspect and delete that unpublished draft
only after confirming no public release uses its tag or assets.

## Dependency Maintenance

Review every GitHub Action update before changing its full commit pin. Confirm
the readable version comment matches the pinned commit. Re-run the complete
release matrix after any action, Ruby, runner, archive, or installer change.

Re-audit RailsPress Engine compatibility before changing its pinned commit.
Release CI must hard-fail when that source cannot be fetched or tested.
