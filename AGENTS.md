# RailsPress Agent Instructions

Use these instructions for RailsPress publishing, API integration, credentials,
or bootstrap onboarding.

## Core Rules

- Treat the nearest valid `RAILSPRESS.md` as the only project-specific source
  for `host`, `api_base`, and `token_file`.
- Before reading a token or sending a bearer credential, require a matching
  owner-only trust binding under `$HOME/.railspress/bindings/`. On first use or
  after configuration changes, show the values and obtain explicit user
  approval before running
  `"$HOME/.railspress/bin/railspress-agent" config trust`. Never automatically
  pass `--replace`.
- If no manifest is discoverable, ask where the Rails application that hosts
  RailsPress is located. Do not guess a site or scan credential files.
- Store one raw API token in the manifest's engine-generated, site-scoped
  `$HOME/.railspress/tokens/<scope>` file. Never store tokens in a repository.
- Keep `RAILSPRESS_BOOTSTRAP_TOKEN` transient. Persist only the exchanged API
  token, and never automatically repeat a successful one-time exchange.
- Run `"$HOME/.railspress/bin/railspress-agent" prime --json` before every API
  write and use its capabilities, defaults, and resolved endpoint paths.
- Create drafts by default. Publish only when explicitly requested or when the
  user provides `post.status = "published"`.
- Never print, log, or pass a token as a command-line argument.
- Require HTTPS except for an explicit loopback development host. Never follow
  an authenticated redirect or forward `Authorization` across redirects;
  treat any redirect as interception or configuration failure.

## Runtime Workflow

1. Search upward from the current directory for `RAILSPRESS.md`.
2. Validate its `railspress.host`, `railspress.api_base`, and
   `railspress.token_file` fields. The token path must remain under
   `$HOME/.railspress/tokens/` and outside the checkout.
3. Run `"$HOME/.railspress/bin/railspress-agent" config check`. If trust is
   missing or changed, obtain
   explicit approval for the displayed host, API base, and token path before
   creating or replacing the non-secret local binding.
4. Require the managed token directories and token file to be owned by the
   current user. Require a regular, non-symlink, owner-only token file with
   exactly one hard link.
5. Only after the trust check succeeds, run
   `"$HOME/.railspress/bin/railspress-agent" prime --json`; do not hand-roll
   credential loading or authenticated curl when the command is available.
6. Use its validated `/prime` response without following redirects.
7. Resolve relative endpoint paths returned by `/prime` against `host`, and
   check capability flags before optional operations.
8. Draft by default and require explicit authority for publishing or deletes.

For normal first-time setup, pipe the transient bootstrap key on stdin to
`"$HOME/.railspress/bin/railspress-agent" connect --json`. The command shows
the normalized connection and requests explicit trust approval when needed,
then performs the first-time-only exchange. In headless automation, establish
trust separately and use the lower-level `onboard --json` command. Neither
flow may replace changed trust or an existing token file.

When a manifest is absent, ask for the Rails app location first. If that app
also lacks `RAILSPRESS.md`, use non-secret Rails configuration and admin-generated
setup instructions to identify the public host, actual engine mount, and exact
token path. Stop before writes while any value is ambiguous.

## References

- `docs/project-configuration.md`
- `docs/agent-protocol.md`
- `docs/credentials.md`
- `docs/bootstrap.md`
- `docs/api-compatibility.md`
