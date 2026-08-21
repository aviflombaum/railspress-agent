---
name: railspress
description: >-
  Use this skill when working with RailsPress blog publishing, RailsPress API
  credentials, RailsPress bootstrap tokens, or RailsPress agent setup. It loads
  durable RailsPress instructions, local token conventions, and safe publishing
  defaults for Codex sessions.
---

# RailsPress

Use this skill for RailsPress publishing and API integration work.

## What RailsPress Is

RailsPress is a Rails engine for managing and publishing blog content. Host applications can expose a bearer-token API under:

```text
/railspress/api/v1
```

Use `/railspress/api/v1/prime` as the first authenticated handshake. It returns service identity, API version, auth model, defaults, capabilities, endpoint paths, current API key metadata, and server time.

## Credential Convention

Load local RailsPress credentials from:

```text
~/.railspress_token
```

The file is a shell-compatible env file with one token assignment per RailsPress site:

```sh
RAILSPRESS_KARENHOA_TOKEN=rp_production_...
RAILSPRESS_EXAMPLE_TOKEN=rp_production_...
```

Load persisted credentials with:

```sh
set -a
. ~/.railspress_token
set +a
```

Use site-specific token variables. Do not use a single generic `RAILSPRESS_TOKEN` for durable integrations.

## Runtime Workflow

1. Identify the RailsPress host and API base from the user, project instructions, or copied bootstrap instructions.
2. Resolve the expected token variable for that host, for example `https://karenhoa.ai` -> `RAILSPRESS_KARENHOA_TOKEN`.
3. Load `~/.railspress_token` if the token variable is missing.
4. Verify with `/railspress/api/v1/prime` before creating, updating, importing, or publishing content.
5. Use endpoint paths from `/prime` when possible.
6. Create drafts by default.
7. Publish only when the user explicitly asks to publish.

## Required Behavior

- Load credentials from `~/.railspress_token` when a RailsPress token variable is missing.
- Use site-specific variables such as `RAILSPRESS_KARENHOA_TOKEN`.
- Verify with `/railspress/api/v1/prime` before writing content.
- Create drafts by default.
- Publish only when explicitly requested.
- Do not persist one-time bootstrap tokens by default.
- Do not print full API token values in final responses.

## Bootstrap Flow

When the user provides a bootstrap token, exchange it once for an API key:

```sh
export RAILSPRESS_BOOTSTRAP_TOKEN="<YOUR_BOOTSTRAP_TOKEN>"
export RAILSPRESS_KARENHOA_TOKEN="$(
  curl -s -X POST \
    -H "Authorization: Bearer ${RAILSPRESS_BOOTSTRAP_TOKEN}" \
    https://karenhoa.ai/railspress/api/v1/agent_keys/exchange \
    | ruby -rjson -e 'print JSON.parse(STDIN.read).dig("data","api_key","token")'
)"
```

Persist only the exchanged `rp_...` API key:

```sh
~/.railspress/agent/scripts/upsert-token RAILSPRESS_KARENHOA_TOKEN "$RAILSPRESS_KARENHOA_TOKEN"
```
