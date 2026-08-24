# RailsPress Bootstrap Onboarding

A RailsPress bootstrap key is a short-lived, one-time credential used only to
mint an API key. It is not a content API credential and must never be persisted.

## Preconditions

Before exchange, obtain all of the following from a valid `RAILSPRESS.md` or
the copied RailsPress admin instructions:

- the public host;
- the exact API base or exchange endpoint;
- the exact engine-generated token-file path.

Do not infer a token filename. If a manifest is absent, ask for the Rails app
location and follow [project discovery](project-configuration.md#discovery).
Stop when any connection value is ambiguous.

Before sending the bootstrap bearer credential, run
`"$HOME/.railspress/bin/railspress-agent" config check`. A returning project
must match its owner-only, non-secret binding under
`$HOME/.railspress/bindings/`. On first use, display the host, API base, and
token path and obtain explicit approval before running
`"$HOME/.railspress/bin/railspress-agent" config trust`. If a binding differs,
stop and obtain separate
explicit approval before `--replace`; never replace it automatically. The
binding contains no token and remains outside the repository.

Require HTTPS except for an explicit loopback development host. Disable
redirect following for the exchange: any redirect is a failure, and the
bootstrap `Authorization` header must never be forwarded to its target.

## One-Time Exchange

The preferred first-time flow composes trust approval and onboarding:

```sh
printf '%s\n' "$RAILSPRESS_BOOTSTRAP_TOKEN" \
  | "$HOME/.railspress/bin/railspress-agent" connect --start /path/to/project --json
```

`connect` displays the normalized project connection on the controlling
terminal and asks for explicit approval when trust is missing. It never
replaces a changed trust binding or an existing API credential.

For an already trusted project, the lower-level command remains available:

```sh
printf '%s\n' "$RAILSPRESS_BOOTSTRAP_TOKEN" \
  | "$HOME/.railspress/bin/railspress-agent" onboard --start /path/to/project --json
```

It requires an already matching trust binding, preflights the canonical token
destination before reading stdin, sends at most one exchange request without
redirects or retries, atomically stores only the returned API key, re-reads it
through the production credential checks, and verifies `/prime`. It refuses an
existing destination before consuming the bootstrap key; credential rotation
is a separate administrator-authorized operation.

The protocol below is retained for compatibility reasoning and manual recovery,
not as the preferred agent action when `onboard` is available.

1. Keep the provided value only in `RAILSPRESS_BOOTSTRAP_TOKEN`.
2. After the project trust check succeeds, `POST` it as a bearer credential to
   the configured exchange endpoint without following redirects.
3. Require `201 Created` and a complete API key at `data.api_key.token`.
4. Parse the response without printing or logging the token.
5. Immediately unset `RAILSPRESS_BOOTSTRAP_TOKEN` after the response is parsed,
   whether the exchange succeeds or fails.

For current v1 servers the exchange endpoint is advertised by
`data.authentication.agent_bootstrap_exchange_endpoint` from `/prime`, but a
new client cannot call authenticated `/prime` until it has an API key. Use the
endpoint in the admin instructions or the v1 endpoint under the manifest's API
base for initial onboarding.

An exchange `401` means the bootstrap key is malformed, expired, revoked, or
already used. Do not replay it repeatedly; request a new bootstrap key.

## Persist Only the API Key

Keep the returned key in `RAILSPRESS_TOKEN` and send it to the storage helper
over standard input:

```sh
printf '%s\n' "$RAILSPRESS_TOKEN" \
  | "$HOME/.railspress/bin/railspress-agent" token store "$RAILSPRESS_TOKEN_FILE"
```

The destination must be the manifest/admin-provided path under
`$HOME/.railspress/tokens/`. Re-read the stored value and call
`${api_base}/prime`. A valid response completes onboarding; future sessions can
load the site file described by `RAILSPRESS.md`.

## Partial-Failure Recovery

The exchange is not retryable after RailsPress returns an API key: the
bootstrap credential has been consumed.

For a manual/no-agent exchange, if persistence fails after a successful exchange:

- do not repeat the exchange;
- keep the minted API key only in the current process;
- report the destination and exact storage failure without revealing the key;
- correct the storage problem and retry only the storage step; and
- if the key is lost, have an administrator revoke/rotate it and issue a new
  bootstrap key.

The `onboard` command never prints or returns the minted API key. If its
milestones show `exchange_succeeded: true` and `stored: false`, the key cannot
be recovered from the completed CLI process; have an administrator inspect and
revoke it before issuing a new bootstrap key. If `stored: true`, diagnose the
persisted credential with `prime` and do not repeat the exchange.

If persistence succeeds but verification fails, `onboard` leaves the newly
minted token at the canonical path. Diagnose with `railspress-agent prime
--json`; do not replay the bootstrap exchange or log the bootstrap value.

An `exchange_outcome_unknown` result means a timeout, reset, `429`, or server
error occurred after the one-time POST began. Inspect or revoke the bootstrap
and any exchanged key in RailsPress admin before issuing another bootstrap key.
