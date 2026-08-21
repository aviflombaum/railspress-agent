# RailsPress Agent

RailsPress Agent is a cross-agent instruction kit for AI assistants that publish through the RailsPress API.

It gives future agent sessions durable knowledge about:

- what RailsPress is
- how local RailsPress API tokens are stored
- how to load the right token for a site
- how to verify access with `/railspress/api/v1/prime`
- how to create drafts by default and publish only when explicitly requested

## Install

Clone the repository:

```sh
git clone git@github.com:aviflombaum/railspress-agent.git ~/.railspress/agent
```

Install the adapter for the agent runtime you use:

```sh
~/.railspress/agent/scripts/install-codex
~/.railspress/agent/scripts/install-claude
```

Or install all supported adapters:

```sh
~/.railspress/agent/scripts/install-all
```

The installers create symlinks from this checkout into the local agent skill directory.

## Credential File

RailsPress credentials live in `~/.railspress_token` as shell-compatible assignments:

```sh
RAILSPRESS_KARENHOA_TOKEN=rp_production_...
RAILSPRESS_EXAMPLE_TOKEN=rp_production_...
```

Load them in a shell:

```sh
set -a
. ~/.railspress_token
set +a
```

Bootstrap flows should update the file with `scripts/upsert-token` instead of overwriting it:

```sh
scripts/upsert-token RAILSPRESS_KARENHOA_TOKEN "$RAILSPRESS_KARENHOA_TOKEN"
```

## Verify an Integration

Use the site-specific token variable and RailsPress API base:

```sh
curl -H "Authorization: Bearer $RAILSPRESS_KARENHOA_TOKEN" \
  https://karenhoa.ai/railspress/api/v1/prime
```

Agents should call `/prime` before creating or updating content. The response describes available capabilities, endpoint paths, default post status, and key metadata.

## Repository Layout

- `AGENTS.md` is the vendor-neutral instruction entrypoint.
- `docs/agent-protocol.md` defines the runtime workflow.
- `docs/credentials.md` defines the local credential convention.
- `docs/bootstrap.md` defines the bootstrap and persistence flow.
- `adapters/codex/railspress/SKILL.md` installs as a Codex skill.
- `adapters/claude/railspress/SKILL.md` installs as a Claude skill.
- `scripts/` contains installation and credential helper scripts.
