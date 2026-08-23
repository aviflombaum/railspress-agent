# Testing RailsPress Agent

The test suite isolates filesystem state and avoids production network calls.
Install development dependencies before running it:

```sh
bundle install
```

## Fast Suite

Run unit, credential, lifecycle, archive, installer, documentation, and hygiene
tests:

```sh
bundle exec rake test:fast
```

Run the normal complete suite:

```sh
bundle exec rake test:all
```

The ordinary contract flow skips its live engine case unless explicitly
enabled. CI runs supported Ruby versions on fixed Ubuntu and macOS runners.

`test/integration/cli_api_flow_test.rb` exercises both the source CLI and the
executable extracted from the real allowlisted release archive against a
deterministic loopback API: command help, config trust, stdin-only onboarding,
secure persistence, onboarding prime verification, and a returning-session
`prime --json`. It uses no real credentials or external network service.

## Local Engine Source Contract

The default sibling layout is:

```text
RailsPress/
├── railspress-agent/
└── railspress-engine/
    └── railspress/
```

Run the pinned source contract from `railspress-agent`:

```sh
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
  bundle exec rake test:contract
```

The contract verifies the audited engine commit, routes, `/prime` capabilities,
endpoint inventory, and import behavior. An engine commit change requires an
intentional compatibility audit before updating `test/fixtures/engine_contract.json`.

During coordinated development against an intentionally changed sibling
working tree, retain all semantic checks while bypassing only the immutable
revision assertion:

```sh
RAILSPRESS_ENGINE_ALLOW_UNPINNED=1 \
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
  bundle exec rake test:contract
```

Release CI never enables this override. It checks out the fixture's exact
engine revision. The scheduled compatibility canary tests engine `main`, enables
semantic unpinned mode, and runs the live flow so drift becomes visible before
the next release audit.

## Live Local Engine Flow

Opt into the real engine integration:

```sh
RAILSPRESS_LIVE_ENGINE=1 \
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
bundle exec rake test:live
```

By default the live flow invokes the CLI from this checkout. To validate an
installed release against the same real Engine flow, set
`RAILSPRESS_LIVE_COMMAND` to its executable:

```sh
RAILSPRESS_LIVE_ENGINE=1 \
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
RAILSPRESS_LIVE_COMMAND="$HOME/.railspress/bin/railspress-agent" \
bundle exec rake test:live
```

This flow exercises:

```text
bootstrap issuance
  -> API-key exchange
  -> stdin-only token persistence
  -> authenticated GET /prime
```

The test creates a temporary `HOME` and SQLite database. It never reads or
writes real tokens, bindings, or the engine database. It also verifies that
the engine checkout's Git-visible state remains unchanged.

## Distribution Checks

Run the focused distribution contract suite:

```sh
bundle exec rake test:distribution
```

Build an unpublished deterministic artifact without requiring a release tag:

```sh
scripts/build-release --dev --output /tmp/railspress-agent-dist
```

The output contains:

```text
railspress-agent.tar.gz
SHA256SUMS
release.json
```

Run shell and repository checks locally:

```sh
sh -n install.sh
sh -n scripts/install-all
sh -n scripts/install-codex
sh -n scripts/install-claude
sh -n scripts/stage-domain-installer
git diff --check
```

Test and dry-build the Cloudflare installer Worker after staging a verified
installer artifact:

```sh
scripts/stage-domain-installer /absolute/path/to/domain-installer
npm ci --prefix deploy/installer
npm test --prefix deploy/installer
npm run check --prefix deploy/installer
```

Installer setup tests use isolated homes and injected terminal streams. They
cover affirmative consent, decline/EOF, missing terminals, explicit setup
flags, unsafe permission targets, shell profile safety and idempotence, failed
install ordering, dry-run nonmutation, wrapper forwarding, and environment
scrubbing. They never edit the developer's real startup files.

Release builds require a clean checkout whose exact tag matches `VERSION`.
They package only the runtime allowlist and canonical public documentation.

## External Channel Probes

Ordinary tests never contact GitHub Releases or `agent.railspress.org`.
Enable external probes only after both channels are public.

Set the repository variable `RAILSPRESS_PUBLIC_DISTRIBUTION_ENABLED=true` to
make scheduled and manually dispatched CI runs execute the required public
channel checks. The local equivalent is:

```sh
RAILSPRESS_PUBLIC_PROBE=1 scripts/check-public-installer
```

The domain probe must verify:

- direct HTTPS `200` for `/install.sh`;
- `text/plain` content and the expected POSIX shebang;
- HSTS and documented cache behavior;
- byte parity with the reviewed repository installer;
- a non-HTML failure response for missing script paths.

Release probes must download one exact tag, verify checksums and attestations,
and confirm the packaged CLI version. A public release workflow must never
silently skip its required engine or published-asset checks.

## Release Checklist

Run this minimum local gate before tagging:

```sh
bundle exec rake test:all
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
  bundle exec rake test:contract
```

Then follow the complete [release runbook](releasing.md).
