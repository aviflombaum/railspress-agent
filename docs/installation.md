# Installation and Lifecycle

RailsPress Agent has separate release and source installation modes. Choose
release mode for normal use. Choose source mode when developing this project.

## Requirements

The baseline release supports current macOS and Linux systems. It requires:

- an absolute, existing, current-user-owned `HOME`;
- POSIX `sh`, curl 8.4 or newer, and `tar`;
- Ruby 3.3 or newer with its standard library;
- Codex, Claude, or both for adapter activation.

Do not run installation commands with `sudo` or as root. Native Windows is not
supported by this release. Bundler and Git are not packaged runtime requirements.

## Public Release Installation

Install the latest published stable release:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  https://agents.railspress.org/install.sh | sh
```

The installer is noninteractive. It selects every detected supported runtime.
If no runtime is detected, it installs the core command and prints follow-up
adapter commands.

A failed pipeline can sometimes report only the final shell's status. Use the
inspect-first form for the clearest download and execution boundary:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  -o railspress-install.sh \
  https://agents.railspress.org/install.sh
less railspress-install.sh
sh railspress-install.sh
```

Install an exact release:

```sh
sh railspress-install.sh --version 0.1.0 --all
```

Use this pipeline form when flags are required without a local installer file:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  https://agents.railspress.org/install.sh | \
  sh -s -- --version 0.1.0 --claude
```

Use `--no-adapters` to install only the release core. This option supports an
explicit migration from managed source adapter links.

Preview download, validation, and adapter selection without durable writes:

```sh
sh railspress-install.sh --version 0.1.0 --all --dry-run
```

An exact version never falls back to another release. Automatic update remains
within the installed major version. Cross-major updates require `--version`.

## Installed Paths

Release installation owns only application paths:

```text
$HOME/.railspress/
├── agent/
│   ├── versions/<version>/
│   ├── current -> versions/<version>
│   ├── previous -> versions/<version>
│   └── install.json
├── agent.lock
└── bin/
    └── railspress-agent -> ../agent/current/bin/railspress-agent
```

Adapters resolve through `agent/current`. Updating the pointer updates managed
release adapters atomically.

`agent.lock` is an owner-only, non-secret mutex shared by every release
lifecycle command. It may remain after uninstall so a concurrent reinstall and
uninstall cannot enter different locks; it contains no installation or user
data.

These user-data paths are outside lifecycle ownership:

```text
$HOME/.railspress/tokens/
$HOME/.railspress/bindings/
<project>/RAILSPRESS.md
```

Install, update, rollback, and uninstall never read or modify those paths.
They also never edit shell startup files.

Add the stable command directory to the current shell when necessary:

```sh
export PATH="$HOME/.railspress/bin:$PATH"
```

## Lifecycle Commands

Inspect local installation state without contacting RailsPress:

```sh
railspress-agent doctor
railspress-agent doctor --json
```

Install a missing managed adapter:

```sh
railspress-agent install codex
railspress-agent install claude
railspress-agent install all
```

Preview or apply an update:

```sh
railspress-agent update --dry-run
railspress-agent update
railspress-agent update --version 0.1.0
```

Roll back without network access:

```sh
railspress-agent rollback --dry-run
railspress-agent rollback
railspress-agent rollback 0.1.0
```

Remove one adapter or the complete managed application:

```sh
railspress-agent uninstall codex --dry-run
railspress-agent uninstall codex
railspress-agent uninstall --dry-run
railspress-agent uninstall
```

Uninstall refuses changed or unknown targets. Complete uninstall preserves
tokens, bindings, manifests, and source checkouts.

## Source Installation

Clone into a source-oriented path, not the release root:

```sh
git clone https://github.com/aviflombaum/railspress-agent.git \
  "$HOME/src/railspress-agent"
cd "$HOME/src/railspress-agent"
scripts/install-all
```

The compatibility scripts delegate to the stable lifecycle CLI:

```sh
scripts/install-codex
scripts/install-claude
scripts/install-all
```

Source adapters intentionally resolve to that checkout. Pulling or editing the
checkout changes the installed skill immediately. Moving the checkout breaks
those links.

The explicit CLI form is:

```sh
bin/railspress-agent install all --source "$PWD"
```

## Source and Release Migration

Ordinary release installation never replaces source-installed or unrelated
adapter links. It stops and reports the conflict.

Install the release core while preserving recognized source links and its
source command shim:

```sh
curl --proto '=https' --tlsv1.2 -fsS \
  https://agents.railspress.org/install.sh | \
  sh -s -- --no-adapters
```

The core-only step creates release metadata and an active version. It leaves
the managed source adapters and command shim unchanged. Preview their explicit
migration using that source-backed stable command:

```sh
$HOME/.railspress/bin/railspress-agent \
  migrate-source-install all --dry-run
```

Apply the migration only after reviewing every target:

```sh
$HOME/.railspress/bin/railspress-agent migrate-source-install all
```

Migration changes only recognized RailsPress Agent adapter links. It never
moves or deletes the source checkout.

Older documentation placed a Git checkout at `$HOME/.railspress/agent`. That
path now belongs to release installations. A public installer refuses to modify
such a checkout. Convert a current checkout into a managed source install,
preview its removal, and remove only its managed links:

```sh
cd "$HOME/.railspress/agent"
scripts/install-all
bin/railspress-agent uninstall --dry-run
bin/railspress-agent uninstall
```

Then move the checkout to a source path and run the public installer:

```sh
mkdir -p "$HOME/src"
mv "$HOME/.railspress/agent" "$HOME/src/railspress-agent"
curl --proto '=https' --tlsv1.2 -fsS \
  https://agents.railspress.org/install.sh | sh
```

The lifecycle uninstall leaves the checkout untouched. Verify that the move
target does not already exist before running `mv`.

## Verify a Release

The installer downloads `railspress-agent.tar.gz` and `SHA256SUMS` from one
exact GitHub Release. It checks the digest before archive extraction.

Checksums detect corruption but share the release channel's trust boundary.
GitHub release and artifact attestations additionally identify the publishing
repository and workflow.

Download an exact asset before verifying it:

```sh
gh release download v0.1.0 \
  --repo aviflombaum/railspress-agent \
  --pattern railspress-agent.tar.gz
```

Verify the immutable release and downloaded asset:

```sh
gh release verify v0.1.0 \
  --repo aviflombaum/railspress-agent
gh release verify-asset v0.1.0 railspress-agent.tar.gz \
  --repo aviflombaum/railspress-agent
gh attestation verify railspress-agent.tar.gz \
  --repo aviflombaum/railspress-agent \
  --signer-workflow aviflombaum/railspress-agent/.github/workflows/release.yml
```

Attestations prove origin and build identity. They do not prove vulnerability
absence or replace review of the downloaded installer.

## Conflict Recovery

Never delete an unexpected path to make installation pass. Read each reported
target and determine its owner first.

- An exact managed target produces idempotent success.
- A recognized source target requires explicit migration or source uninstall.
- An unknown symlink, file, or directory remains untouched.
- A failed update leaves the prior active version available.
- An offline rollback uses only an already installed, validated version.

Run `railspress-agent doctor --json` when reporting an installation problem.
Doctor reports paths and state, but never reads token contents or contacts a
RailsPress site.
