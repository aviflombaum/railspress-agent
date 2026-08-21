# RailsPress Agent Instructions

Use these instructions when a user asks to work with RailsPress, RailsPress API, blog publishing through RailsPress, or a site that provides RailsPress agent/bootstrap instructions.

## Core Rules

- Load local RailsPress credentials from `~/.railspress_token` when present.
- Use site-specific token variables such as `RAILSPRESS_KARENHOA_TOKEN`; do not collapse multiple sites into a single generic token.
- Verify the integration with `GET /railspress/api/v1/prime` before creating, updating, importing, or publishing content.
- Create posts as drafts by default.
- Publish only when the user explicitly asks to publish or provides `post.status = "published"`.
- Never persist one-time bootstrap tokens unless the user explicitly asks. Persist only exchanged API keys.
- Do not print full API tokens in final responses or logs. Refer to token variable names instead.

## Credential Loading

RailsPress credentials are stored in a shell-compatible file:

```sh
~/.railspress_token
```

Expected format:

```sh
RAILSPRESS_KARENHOA_TOKEN=rp_production_...
RAILSPRESS_EXAMPLE_TOKEN=rp_production_...
```

Load credentials in shell commands with:

```sh
set -a
. ~/.railspress_token
set +a
```

## Runtime Workflow

1. Identify the RailsPress host and API base from the user, project instructions, or copied bootstrap instructions.
2. Resolve the expected token variable for that host, for example `https://karenhoa.ai` -> `RAILSPRESS_KARENHOA_TOKEN`.
3. Load `~/.railspress_token` if the variable is not already available.
4. Verify with `/railspress/api/v1/prime`.
5. Use endpoint paths from `/prime` when possible.
6. Draft by default; publish only on explicit instruction.

## References

- `docs/agent-protocol.md`
- `docs/credentials.md`
- `docs/bootstrap.md`
