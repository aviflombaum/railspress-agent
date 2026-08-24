# CLI API Commands

RailsPress Agent owns the security-sensitive setup and capability-discovery
boundary for RailsPress integrations. These commands read credentials only from
stdin or the trusted manifest's managed token path; they never accept a token
argument, follow an authenticated redirect, retry automatically, or print a
credential.

## `connect`

```text
printf '%s\n' "$RAILSPRESS_BOOTSTRAP_TOKEN" \
  | railspress-agent connect [--start DIR] [--json]
```

`connect` is the preferred first-time command. It discovers and validates an
existing engine-generated `RAILSPRESS.md`. When the project has no trust
binding, it displays the normalized host, API base, and token path on the
controlling terminal and asks for explicit approval. It then delegates the
one-time exchange, no-replace token storage, and `/prime` verification to the
same components used by `onboard`.

Standard input is reserved for the Agent Setup Key; trust confirmation is read
from the controlling terminal. A trust mismatch is never replaced by
`connect`, and an existing token destination is never overwritten. In a
headless environment, establish first-use trust separately with `config trust`
after reviewing its values, then run `connect` or the lower-level `onboard`.

Successful JSON extends the token-free onboarding envelope with the trust
action:

```json
{
  "status": "ok",
  "manifest_path": "/project/RAILSPRESS.md",
  "host": "https://blog.example.com",
  "api_base": "https://blog.example.com/railspress/api/v1",
  "stored": true,
  "prime": { "version": "v1", "key_status": "active" },
  "trust": "created"
}
```

`onboard` remains the lower-level command for an already trusted project.

## `prime`

```text
railspress-agent prime [--start DIR] [--json]
```

The command discovers and validates `RAILSPRESS.md`, requires its local trust
binding, securely reads the site-scoped API token, performs one authenticated
`GET ${api_base}/prime`, validates the v1 baseline, and resolves every endpoint
against the manifest host without allowing an origin change.

Successful JSON has this stable envelope:

```json
{
  "status": "ok",
  "manifest_path": "/project/RAILSPRESS.md",
  "host": "https://blog.example.com",
  "api_base": "https://blog.example.com/railspress/api/v1",
  "data": {
    "version": "v1",
    "defaults": {},
    "capabilities": {},
    "endpoints": {}
  },
  "resolved_endpoints": {
    "prime": "https://blog.example.com/railspress/api/v1/prime",
    "posts": "https://blog.example.com/railspress/api/v1/posts"
  }
}
```

Unknown additive server fields remain available under `data`. Presentation
recursively redacts API/bootstrap/Bearer-shaped values. Agents must use
`resolved_endpoints`, not resolve or concatenate the raw endpoint inventory.

## `onboard`

```text
printf '%s\n' "$RAILSPRESS_BOOTSTRAP_TOKEN" \
  | railspress-agent onboard [--start DIR] [--json]
```

The command requires trust and a missing destination, obtains a private
destination-scoped workflow lock, preflights storage, then reads exactly one
bootstrap token from stdin. It makes one no-redirect/no-retry exchange request,
stores only the returned API key with atomic no-replace publication, rereads it,
and verifies `/prime` before success.

Successful JSON is token-free:

```json
{
  "status": "ok",
  "manifest_path": "/project/RAILSPRESS.md",
  "host": "https://blog.example.com",
  "api_base": "https://blog.example.com/railspress/api/v1",
  "stored": true,
  "prime": { "version": "v1", "key_status": "active" }
}
```

Every JSON-mode onboarding failure contains all milestones:

```json
{
  "status": "error",
  "code": "exchange_outcome_unknown",
  "message": "authenticated request failed",
  "milestones": {
    "request_started": true,
    "exchange_succeeded": false,
    "stored": false,
    "prime_verified": false
  }
}
```

Milestones describe confirmed observations, not guesses:

| Milestone | Meaning when `true` |
| --- | --- |
| `request_started` | The one-time authenticated POST began. |
| `exchange_succeeded` | A trustworthy `201 Created` was received. |
| `stored` | The final token path was securely reread and matched the minted key. |
| `prime_verified` | The stored key completed the validated `/prime` handshake. |

## Stable Errors and Recovery

| Exit | Code | Meaning and response |
| ---: | --- | --- |
| 2 | `invalid_response` | Invalid local/server structure outside a confirmed exchange; diagnose configuration/server output. |
| 3 | `unsafe_token_path` | Ownership, symlink, type, link-count, or containment check failed; repair safely before retrying. |
| 4 | `token_write_failed` | Local storage failed. Use milestones to determine whether a final token exists. |
| 5 | `untrusted` / `approval_required` / `approval_declined` / `token_exists` | Review and establish trust in a terminal, or stop because first-time onboarding will not overwrite a credential. |
| 6 | `trust_mismatch` | Host/API/token binding changed; inspect it and approve replacement separately. |
| 8 | `bootstrap_rejected` / `api_error` | A definite API rejection occurred; correct it or request a new bootstrap key. |
| 9 | `incompatible_api` | Server major/baseline is incompatible; stop writes. |
| 10 | `onboarding_incomplete` | Exchange succeeded but storage/verification did not fully complete; follow milestones and inspect/revoke the server key. |
| 11 | `exchange_outcome_unknown` | Timeout, reset, `429`, `5xx`, or an unreadable post-start response; never retry automatically. |
| 12 | `network_error` | A returning-session network request failed; bootstrap onboarding translates ambiguous post-start failures to exit 11. |
| 64 | `usage` | Command/options are invalid. With `--json`, the failure is one JSON object on stdout. |

After `exchange_outcome_unknown`, an administrator must inspect/revoke the
bootstrap and any exchanged API key before creating a new bootstrap token. A
confirmed minted key is never exposed by CLI error output for manual recovery.

## Credential Ownership Boundary

The CLI exclusively loads credentials for `onboard` and `prime`. Current
content publishing remains a direct RailsPress API operation: after a successful
prime, installed adapters may securely read the same managed token for a
capability-approved request to a CLI-returned resolved endpoint. Future domain
commands can move that remaining request boundary into the CLI without changing
the onboarding or prime contracts.
