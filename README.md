# RailsPress Agent

RailsPress Agent is a cross-agent instruction kit for assistants that publish
through the RailsPress API. It provides a generic installed skill while keeping
each site's configuration and credentials outside that skill.

## Configuration Model

RailsPress uses two locations with different responsibilities:

- A project's commit-safe `RAILSPRESS.md` identifies its public `host`, exact
  mounted `api_base`, and engine-generated `token_file` path.
- `$HOME/.railspress/tokens/<scope>` contains one raw API token for that site.
  It is outside the repository and readable only by its owner.
- `$HOME/.railspress/bindings/` contains owner-only, non-secret trust records
  that bind each token path to its approved host and API base.

The manifest never contains a bearer token, bootstrap token, or authorization
header. The installed skill never contains a hostname or individual-site
configuration. See [Project configuration](docs/project-configuration.md) and
[Credentials](docs/credentials.md).

## Install

Clone the repository:

```sh
git clone git@github.com:aviflombaum/railspress-agent.git "$HOME/.railspress/agent"
```

Install the adapter for the agent runtime you use:

```sh
"$HOME/.railspress/agent/scripts/install-codex"
"$HOME/.railspress/agent/scripts/install-claude"
```

Or install all supported adapters:

```sh
"$HOME/.railspress/agent/scripts/install-all"
```

The installers create symlinks from this checkout into the local agent skill
directory.

## Configure a Project

Copy [the manifest template](templates/RAILSPRESS.md) into the project that
will publish through RailsPress. Fill its fields from the RailsPress admin
instructions; in particular, do not derive the token filename yourself.

When an agent starts in that project, it discovers `RAILSPRESS.md` and runs
`scripts/check-project-config`. Before the token is read or any bearer
credential is sent, the manifest must match its local trust binding. First use
or changed values require explicit user approval through
`scripts/trust-project-config`; replacement is never automatic. The agent then
reads the site-scoped token as data and calls `${api_base}/prime`. If no
manifest is available, the skill asks for the Rails app location instead of
guessing a site or trying unrelated credentials.

Remote API URLs must use HTTPS. Explicit loopback development URLs may use
HTTP. Authenticated requests never follow redirects or forward
`Authorization` to a redirected destination.

For a new integration, either store an admin-issued API key or exchange a
one-time bootstrap key. Bootstrap values remain transient; only the resulting
API key is stored. See [Bootstrap onboarding](docs/bootstrap.md).

## API Coverage

The protocol is capability-driven and currently covers:

- post list/read/create/update/delete with draft-safe publishing
- explicit HTML, Markdown, plain text, and server-detected content formats
- inline Action Text assets
- feature-gated header images, galleries, focal points, and image contexts
- asynchronous Markdown, text, and ZIP imports
- categories and tags
- authentication, validation, mount, and unknown-outcome diagnostics

Agents call `/prime` before writes and use its mount-aware endpoint paths.
Optional fields are additive, so an older compatible v1 server can still
support baseline post operations. The canonical behavior is in
[Agent protocol](docs/agent-protocol.md).

## Legacy Credential Migration

Existing users of the former flat token file should follow the manual,
verification-first [legacy credential migration](docs/legacy-credential-migration.md).
The agent never sources or bulk-converts the old file.

## Repository Layout

- `AGENTS.md` is the vendor-neutral instruction entrypoint.
- `docs/` contains the canonical configuration, credential, and API protocol.
- `templates/RAILSPRESS.md` is the secret-free project manifest template.
- `adapters/codex/railspress/SKILL.md` is the generic Codex skill source.
- `adapters/claude/railspress/SKILL.md` is the generic Claude skill source.
- `scripts/store-token` atomically stores one site-scoped API token.
- `scripts/check-project-config` discovers, validates, and checks local trust
  for `RAILSPRESS.md`.
- `scripts/trust-project-config` creates or explicitly replaces the non-secret
  owner-only local trust binding.
- Other `scripts/` entries install the adapters.
