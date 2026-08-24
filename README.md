# RailsPress Agent

RailsPress Agent gives coding agents safe access to the RailsPress API.

It installs generic Codex and Claude skills. Project configuration and secrets
stay outside those skills.

## Installation

RailsPress Agent supports macOS and Linux. The first release requires Ruby
3.3 or newer, curl 8.4 or newer, and `tar`. Installed commands need only Ruby's standard
library. Bundler is not required after installation.

Install the latest stable release. The installer checks Ruby, curl, tar,
platform support, and release integrity itself:

```sh
curl -fsSL https://agent.railspress.org/install.sh | sh
```

Prefer reviewing remote scripts first? Download and inspect the installer:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  -o railspress-install.sh \
  https://agent.railspress.org/install.sh
less railspress-install.sh
sh railspress-install.sh
```

Pin a release and select one adapter:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  https://agent.railspress.org/install.sh | \
  sh -s -- --version 0.2.3 --codex
```

Use `--claude` or `--all` for other adapter selections. Use `--no-adapters`
for a core-only migration. Without a selector, the installer activates every
detected supported runtime.

To install from locally built or previously downloaded release assets, set an
absolute release directory and pin its version:

```sh
RAILSPRESS_RELEASE_DIR=/absolute/path/to/dist \
  sh install.sh --version 0.2.3 --all
```

The directory must contain `railspress-agent.tar.gz` and `SHA256SUMS`; the
installer retains its normal checksum and archive safety checks.

The installer never uses `sudo`. When a controlling terminal is available and
`CI` is not enabled, it automatically asks before tightening an existing
RailsPress directory or updating your shell startup file. A plain install is
therefore guided when it can be and noninteractive in automation:

```sh
sh railspress-install.sh
```

Use `--non-interactive` to suppress prompts or `--interactive` to require them.
For explicit unattended setup changes, use `--fix-permissions` and
`--add-to-path`.
The installer detects zsh, bash, and POSIX sh startup files. Use an absolute,
HOME-scoped override for a custom layout:

```sh
sh railspress-install.sh --fix-permissions --add-to-path \
  --profile "$HOME/.config/zsh/.zshrc"
```

Without those options, add the stable command directory to your current shell
when needed:

```sh
export PATH="$HOME/.railspress/bin:$PATH"
```

See [Installation and lifecycle](docs/installation.md) for paths, migration,
verification, rollback, and uninstall behavior.

## Quick Start

The default installer activates the RailsPress skill for every detected Codex
or Claude runtime. The CLI manages setup and credentials; the installed skill
teaches the coding agent how to publish through the RailsPress API.

Check the installation when diagnosing setup:

```sh
railspress-agent version
railspress-agent --version
railspress-agent doctor
```

Copy [the manifest template](templates/RAILSPRESS.md) into your publishing
project. Fill its values from RailsPress admin instructions.

For first-time setup, run the high-level connection command from the publishing
project. It displays the manifest's normalized connection values, asks for
explicit local trust approval when needed, exchanges the one-time Agent Setup
Key from stdin, stores only the resulting API key, and verifies `/prime`:

```sh
printf '%s\n' "$RAILSPRESS_BOOTSTRAP_TOKEN" \
  | railspress-agent connect --start /path/to/project --json
```

Trust mismatches and existing credentials are never replaced. The lower-level
`config check`, `config trust`, and `onboard` commands remain available for
automation and diagnosis. Never automate `config trust --replace`; approve a
changed host, API base, and token path separately.

Returning sessions can verify configuration, credential, and API compatibility with:

```sh
railspress-agent prime --start /path/to/project --json
```

## Configuration Model

RailsPress separates commit-safe configuration, trust, and credentials:

- `RAILSPRESS.md` defines the public host, API base, and token path.
- `$HOME/.railspress/tokens/<scope>` stores one raw site API token.
- `$HOME/.railspress/bindings/` stores owner-only, non-secret trust records.

The manifest and installed skill never contain bearer or bootstrap tokens.
See [Project configuration](docs/project-configuration.md) and
[Credentials](docs/credentials.md).

Agents run `railspress-agent prime --json` before writes and use its
mount-aware endpoint paths.
Drafts remain the default. Publishing and deletion always require explicit
authority. See the canonical [Agent protocol](docs/agent-protocol.md).

The CLI currently owns installation, trust, onboarding, credential storage,
and capability discovery. Content CRUD, media, imports, and taxonomies remain
skill-driven HTTP API operations after a successful `prime`. Clients that
cannot install the CLI can use the [manual/no-CLI protocol](docs/manual-no-cli.md).

## Lifecycle

Use the stable command for maintenance:

```sh
railspress-agent doctor
railspress-agent update
railspress-agent update --version 0.2.3
railspress-agent rollback
railspress-agent uninstall --dry-run
railspress-agent uninstall
```

Uninstall removes only managed application files and adapter links. It
preserves tokens, bindings, project manifests, and source checkouts.

## Install from Source

Clone outside the release installation root:

```sh
git clone https://github.com/aviflombaum/railspress-agent.git \
  "$HOME/src/railspress-agent"
cd "$HOME/src/railspress-agent"
scripts/install-all
```

Use `scripts/install-codex` or `scripts/install-claude` for one runtime.
Source adapters link directly to the checkout and follow local edits.

The source wrappers accept the same setup options:

```sh
scripts/install-all
scripts/install-all --non-interactive
scripts/install-all --fix-permissions --add-to-path
```

Do not clone into `$HOME/.railspress/agent`. That path belongs to versioned
release installations. See [Source and release migration](docs/installation.md#source-and-release-migration)
before switching installation modes.

## Development

Install test dependencies:

```sh
bundle install
bundle exec rake test:all
```

Run the opt-in live integration against a sibling engine checkout:

```sh
RAILSPRESS_LIVE_ENGINE=1 \
RAILSPRESS_ENGINE_PATH=../railspress-engine/railspress \
  bundle exec rake test:live
```

The live test uses a temporary home and SQLite database. It never reads real
RailsPress credentials. See [Testing](docs/testing.md) for all local and CI
workflows.

## Release Security

Public installation uses prepared GitHub Release assets, not branch archives.
The installer resolves an exact stable version before downloading code. It
verifies `SHA256SUMS` before archive extraction or execution.

Checksums detect corruption from the release channel. GitHub attestations add
publisher provenance for immutable release assets. See
[Release verification](docs/installation.md#verify-a-release) and the
[maintainer release runbook](docs/releasing.md).

## Repository Layout

- `AGENTS.md` provides vendor-neutral RailsPress instructions.
- `docs/agent-protocol.md` defines the API workflow.
- `docs/cli-api.md` defines stable `connect`/`prime`/`onboard` JSON, error, and recovery contracts.
- `docs/project-configuration.md` defines `RAILSPRESS.md` discovery and trust.
- `docs/credentials.md` defines credential storage and permissions.
- `docs/bootstrap.md` defines one-time bootstrap exchange.
- `docs/manual-no-cli.md` collects the advanced agent protocol when the CLI cannot be installed.
- [`CHANGELOG.md`](CHANGELOG.md) records release-level changes.
- `adapters/codex/railspress/SKILL.md` provides the generic Codex skill.
- `adapters/claude/railspress/SKILL.md` provides the generic Claude skill.
- `bin/railspress-agent` provides stable lifecycle, onboarding, and API-prime commands.
- `scripts/store-token` stores a site-scoped API token atomically.
- `scripts/check-project-config` retains the configuration compatibility entrypoint.
- `scripts/trust-project-config` retains the trust compatibility entrypoint.
- `scripts/build-release` builds the prepared release asset set.

## Contributing

Create focused changes and run `bundle exec rake test:all`. Include tests for
behavior changes. Run the local engine contract when API behavior changes.

## License

RailsPress Agent is available under the [MIT License](LICENSE).
