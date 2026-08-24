# Release Runbook

This runbook publishes prepared RailsPress Agent assets. GitHub-generated source
archives remain source downloads and are not installable runtime artifacts.

## One-Time Repository Setup

Before the first public release:

1. Make `aviflombaum/railspress-agent` public.
2. Enable GitHub Immutable Releases.
3. Protect release tags matching `v*`.
4. Create protected `release` and `installer-production` environments with
   required reviewers.
5. Set `CLOUDFLARE_ACCOUNT_ID` as an `installer-production` environment
   variable.
6. Store a purpose-built `CLOUDFLARE_API_TOKEN` as an
   `installer-production` environment secret. Restrict it to this account's
   Worker scripts and the `railspress.org` Worker route/custom domain.
7. Keep workflow Actions restricted to reviewed, full-SHA pins.
8. Make the audited RailsPress Engine commit publicly fetchable.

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
git tag -s v0.3.0
git push origin v0.3.0
```

The pinned release workflow then:

1. validates tag, version, and source commit alignment;
2. runs tests and the required engine contract;
3. builds the prepared artifact twice and compares digests;
4. smoke-tests one exact artifact on Ubuntu and macOS;
5. creates GitHub artifact attestations;
6. uploads a complete draft release;
7. downloads and verifies every draft asset;
8. publishes the draft without replacing any existing release;
9. deploys the exact attested installer to the Cloudflare Worker;
10. probes the production hostname for byte, header, and failure parity.

The immutable asset set is:

```text
railspress-agent.tar.gz
SHA256SUMS
release.json
install.sh
install.sh.sha256
```

Never upload a rebuilt artifact during a downstream job. Every job must consume
the artifact produced by the unprivileged build job.

## Verify Publication

Verify the published release and archive:

```sh
gh release verify v0.3.0 \
  --repo aviflombaum/railspress-agent
gh release download v0.3.0 \
  --repo aviflombaum/railspress-agent \
  --pattern railspress-agent.tar.gz
gh release verify-asset v0.3.0 railspress-agent.tar.gz \
  --repo aviflombaum/railspress-agent
gh attestation verify railspress-agent.tar.gz \
  --repo aviflombaum/railspress-agent \
  --signer-workflow aviflombaum/railspress-agent/.github/workflows/release.yml
```

Run a clean-home installation from the exact published version. Check
`version`, `doctor`, selected adapters, rollback retention, uninstall, and
user-data sentinels.

## Publish the Domain Installer

The release workflow downloads its own `domain-installer` artifact, verifies
`install.sh.sha256`, and deploys `install.sh` byte-for-byte to:

```text
https://agent.railspress.org/install.sh
```

Require a direct HTTPS `200`, `text/plain`, HSTS, short cache revalidation, and
the expected shebang. Never serve marketing HTML with status `200` for an
installer failure.

Deployment runs only after the GitHub release passes published-asset
verification. The generated `deploy/installer/public/install.sh` staging file
is intentionally ignored; the Worker source, Wrangler configuration, lockfile,
tests, and staging script are committed.

For a reviewed local dry run, download the `domain-installer` workflow artifact
to a private directory, then run:

```sh
scripts/stage-domain-installer /absolute/path/to/domain-installer
npm ci --prefix deploy/installer
npm test --prefix deploy/installer
npm run check --prefix deploy/installer
```

Production deploys should go through the protected GitHub environment. If a
manual recovery deploy is unavoidable, inject the same narrowly scoped token
through the process environment and run `npm run deploy --prefix
deploy/installer`; never store the token in `.dev.vars` or a shell profile.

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
