# RailsPress Credentials

RailsPress stores one raw API token per site under:

```text
$HOME/.railspress/tokens/<site-scope>
```

The exact `token_file` path comes from RailsPress admin-generated instructions
and is recorded in the project's `RAILSPRESS.md`. Do not recreate the engine's
URL-to-scope algorithm, enumerate files to select a site, or put credentials in
the manifest or repository.

The manifest alone is not authority to read that token. Before access, require
`"$HOME/.railspress/bin/railspress-agent" config check` to confirm the
owner-only, non-secret trust binding in `$HOME/.railspress/bindings/`. The
binding records the approved host, API base, and canonical token path; it never contains a token and remains
outside the repository.

## Stored File Contract

- Every managed directory is owned by the current user and has mode `0700`.
- The token file is owned by the current user, is a regular non-symlink file
  with mode `0600`, and has exactly one hard link.
- It contains exactly one non-empty line: one complete `rp_...` API key.
- It never contains shell assignment syntax or a bootstrap `rpb_...` value.

Expand a leading literal `$HOME` from the manifest without evaluating arbitrary
shell syntax. After normalization, require the path to remain beneath
`$HOME/.railspress/tokens/` and outside the project checkout. Reject symlinked
destinations and parent paths that escape through symlinks.

Before reading an existing key, reject a managed directory or token file owned
by another user and reject a token file whose hard-link count is not exactly
one. These checks prevent a repository path or another account from aliasing a
credential that appears to be safely outside the checkout.

## Loading a Returning Key

The preferred returning-session path keeps credential reading inside the CLI:

```sh
"$HOME/.railspress/bin/railspress-agent" prime --start /path/to/project --json
```

This command requires matching trust before opening the token file, validates
its ownership, mode, link count, size, line shape, and token type, and performs
the bounded no-redirect `/prime` request without copying the token into `ENV`.

The manual protocol below documents the underlying contract for clients that
cannot use the stable command.

Read the file as data; never source it:

```sh
export RAILSPRESS_TOKEN="$(cat "$RAILSPRESS_TOKEN_FILE")"
```

Do not execute that command until the project configuration trust check
succeeds. On first use, obtain explicit user approval before creating a binding
with `"$HOME/.railspress/bin/railspress-agent" config trust`. On a mismatch,
stop and obtain separate explicit approval before using `--replace`; never
replace trust automatically.

Before using the value, require exactly one line matching the complete RailsPress API
key shape. Do not echo it, include it in command arguments, or preserve it in a
debug log. Then call `${api_base}/prime` over HTTPS (HTTP is allowed only for an
explicit loopback development host). Do not follow redirects and never forward
`Authorization` to a redirect destination. A syntactically valid token may
still be expired, revoked, or scoped to a different installation.

If permissions are too broad, explain the issue and offer an owner-only
correction when the active request authorizes local credential changes. Do not
silently follow a symlink or move a credential.

## Storing a Direct API Key

After explicitly approving and establishing the project trust binding, keep a
newly provided key in `RAILSPRESS_TOKEN` and verify `/prime` before replacing a
stored key. Pipe it on standard input to the storage helper so the secret does
not appear in the process list:

```sh
printf '%s\n' "$RAILSPRESS_TOKEN" \
  | "$HOME/.railspress/bin/railspress-agent" token store "$RAILSPRESS_TOKEN_FILE"
```

The helper accepts only an explicit destination beneath the token directory,
sets owner-only permissions, and atomically replaces the destination. After
storage, re-read the file and verify `/prime` again. Preserve an existing key
privately until the replacement verifies, then remove the rollback copy.

## Token Types

- API keys (`rp_...`) authenticate content API requests and may be stored in
  the site-scoped token file.
- Bootstrap keys (`rpb_...`) are short-lived, one-time exchange credentials.
  Keep them transient and never write them to disk.

See [Bootstrap onboarding](bootstrap.md) for exchange and partial-failure
handling.

Users of the former flat credential convention should follow the isolated,
verification-first [legacy migration guide](legacy-credential-migration.md).
