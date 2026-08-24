# Manual RailsPress Agent Protocol (No CLI)

Use this advanced fallback only when RailsPress Agent cannot be installed. The
normal path uses `railspress-agent connect` because it centralizes project
trust, one-time exchange, credential storage, redirect refusal, response
validation, and `/prime` verification.

## Required inputs

Obtain the following from RailsPress admin-generated instructions:

- the public `host`;
- the mounted v1 `api_base`;
- the exact external token-file path;
- the bootstrap exchange endpoint; and
- either a one-time Agent Setup Key (`rpb_...`) or, for a direct integration, a
  reusable API key (`rp_...`).

Never guess the mount or token filename, scan other credential files, or place
a key in `RAILSPRESS.md` or another repository file. Require HTTPS except for
an explicit loopback development host.

## Establish project intent and trust

Read the nearest `RAILSPRESS.md` and validate its `host`, `api_base`, and
`token_file` as described in [Project configuration](project-configuration.md).
Show the normalized values and obtain explicit user approval before accessing
or sending a credential. If previously approved values changed, stop and ask
for separate approval; never silently replace the binding.

## Exchange an Agent Setup Key

Keep the `rpb_...` value transient. Send it once as bearer authentication to
the exact exchange endpoint. Disable redirects and retries. Require `201`
JSON with a complete `data.api_key.token`, immediately discard the setup key,
and persist only the returned `rp_...` API key in the exact external token
file with owner-only directory (`0700`) and file (`0600`) permissions.

If the request times out, resets, receives `429`/`5xx`, or produces an
unreadable response after it begins, the outcome is unknown. Do not retry.
Have an administrator inspect or revoke any exchanged key and issue a new
Agent Setup Key. If exchange succeeds but storage fails, retry only storage
while the API key remains privately available in the current process; if it is
lost, revoke it.

## Prime before writes

Before every create, update, import, publish, or delete, call
`${api_base}/prime` with the API key. Do not follow redirects. Require JSON,
compatible `data.version`, active key state, and the required capability. Use
the server-advertised endpoint inventory, resolved against the approved host.

Create drafts by default. Publishing and destructive deletion require explicit
user authority. Capability-gate media, imports, contexts, categories, and tags.
Treat import creation as non-idempotent and inspect unknown outcomes before any
retry.

The complete behavior and error distinctions remain canonical in
[Agent protocol](agent-protocol.md), [Credentials](credentials.md),
[Bootstrap onboarding](bootstrap.md), and
[API compatibility](api-compatibility.md).
