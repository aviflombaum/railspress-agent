# RailsPress Agent Protocol

This protocol is the canonical behavior for agents using RailsPress.

## What RailsPress Is

RailsPress is a Rails engine for managing and publishing blog content. Host applications mount the engine and can expose a bearer-token API under:

```text
/railspress/api/v1
```

The API supports a handshake endpoint:

```text
GET /railspress/api/v1/prime
```

Agents should treat `/prime` as the source of truth for capabilities and endpoint paths.

## First Action

Before any write operation:

```sh
curl -H "Authorization: Bearer $RAILSPRESS_SITE_TOKEN" \
  "$RAILSPRESS_API_BASE/prime"
```

Replace `RAILSPRESS_SITE_TOKEN` with the site-specific token variable, for example `RAILSPRESS_KARENHOA_TOKEN`.

The `/prime` response may include:

- service identity and API version
- authentication model
- default post behavior
- capabilities
- endpoint paths
- current API key metadata
- server time

## Content Safety

Draft is the default behavior. When creating a post, omit `post.status` unless the user explicitly asks to publish:

```sh
curl -X POST \
  -H "Authorization: Bearer $RAILSPRESS_KARENHOA_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"post":{"title":"Agent draft","content":"<p>Hello</p>"}}' \
  https://karenhoa.ai/railspress/api/v1/posts
```

Publish only when explicitly requested:

```json
{
  "post": {
    "status": "published",
    "published_at": "2026-04-29T12:00:00Z"
  }
}
```

## Missing or Invalid Credentials

If a token variable is missing:

1. Load `~/.railspress_token`.
2. Re-check the expected variable.
3. Ask the user for a bootstrap token or direct API key if the variable is still absent.

If `/prime` returns `401`, do not retry content writes. Ask for a fresh key or bootstrap flow.

## Host to Variable Convention

Use `RAILSPRESS_<SITE>_TOKEN`.

Examples:

| Host | Variable |
| --- | --- |
| `https://karenhoa.ai` | `RAILSPRESS_KARENHOA_TOKEN` |
| `https://blog.example.com` | `RAILSPRESS_EXAMPLE_TOKEN` |
| `https://docs.my-company.com` | `RAILSPRESS_MY_COMPANY_TOKEN` |

When uncertain, inspect `~/.railspress_token` for matching `RAILSPRESS_*_TOKEN` entries and verify candidates with `/prime`.
