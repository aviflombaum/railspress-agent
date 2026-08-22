---
name: railspress
description: >-
  Use this skill for RailsPress publishing, API integration, credentials,
  bootstrap onboarding, or setup. It discovers project configuration, verifies
  capabilities, and applies safe draft and credential defaults.
---

# RailsPress

Use this skill for RailsPress publishing and API integration. It is generic:
never add an individual site's host, token path, or credential to this skill.

## Verify CLI Access

When the user asks only whether RailsPress Agent is installed or accessible,
run `"$HOME/.railspress/bin/railspress-agent" version` and, if command discovery
is requested, `"$HOME/.railspress/bin/railspress-agent" help`. Stop after
reporting the result. Do not discover a manifest, run `config check`, read a
token, or make a network request unless the user asks for configuration or API
work. The canonical probe is the `version` subcommand; `--version` is also
accepted for compatibility with generic tooling.

## Discover Configuration

Search upward from the current directory for the nearest `RAILSPRESS.md`. Read
its YAML frontmatter as data and require:

- `railspress.host`: absolute HTTP(S) public origin/base path;
- `railspress.api_base`: absolute mounted v1 API root; and
- `railspress.token_file`: exact admin-generated path beneath
  `$HOME/.railspress/tokens/` and outside the checkout.

If no manifest is found, ask: “Where is the Rails application that hosts this
RailsPress site?” Then check that app for `RAILSPRESS.md`. If it is also absent,
inspect only non-secret Rails configuration and ask for admin-generated setup
instructions when needed. Do not guess a host, derive a token filename, scan
arbitrary token files, or try credentials against multiple sites. Do not create
a manifest unless the user's request authorizes project changes.

Reject manifests containing token-like values or authorization headers. Expand
only a leading `$HOME`; never source or evaluate the manifest.

## Load and Verify

Run `"$HOME/.railspress/bin/railspress-agent" config check` before reading the
token or sending a bearer credential. It requires an owner-only, non-secret
trust binding beneath
`$HOME/.railspress/bindings/` that matches the normalized host, API base, and
token path. On first use, show those values and obtain explicit user approval
before running `"$HOME/.railspress/bin/railspress-agent" config trust`. On a
mismatch, stop and explain the risk; never automatically pass `--replace`.
Replace a changed binding only after separate explicit approval.

Require the managed token directories and token file to be owned by the current
user. The file must be regular, non-symlink, owner-only, and have exactly one
hard link. Only after trust succeeds, read its single raw API key as data into transient
`RAILSPRESS_TOKEN`; never source the file or print, log, or pass the token as a
command-line argument.

Before every write, call `${api_base}/prime` with bearer authentication. Require
JSON `data.version`, stop on an incompatible API major, and use returned
defaults, capabilities, and endpoint paths. Resolve relative endpoints against
`host`. Treat absent newer fields on v1 as unavailable optional features, not a
failure of baseline post operations.

Require HTTPS except for an explicit loopback development host. Disable
automatic redirects for every authenticated request. Treat any redirect as
interception or configuration failure; never follow it or forward
`Authorization` to its target, even on the same origin.

## Safe API Behavior

- Create drafts by default. Publish only on an explicit request or explicit
  `post.status = "published"`.
- Require explicit authority for destructive deletes.
- Prefer explicit `post.content_format`; current formats are HTML, Markdown,
  plain text, and opt-in server detection. Reads are canonical HTML and do not
  round-trip original Markdown/plain source.
- For inline images, check capability, upload through `post_assets`, insert the
  returned `attachment_html` unchanged, and write the post as HTML.
- Check feature flags before header image, gallery, focal-point, context,
  category, or tag operations. Delete gallery images by attachment `id`, not
  `blob_id`.
- Imports accept one file/signed blob per request and are non-idempotent. Poll
  their status; after a timeout or partial failure, inspect results and never
  retry automatically.
- Distinguish API `401`, mount/API `404`, optional-feature `404`, HTML/login
  interception, and validation `422`; do not rotate a credential for a payload
  error.

## Bootstrap Onboarding

Keep a bootstrap key only in transient `RAILSPRESS_BOOTSTRAP_TOKEN`. Exchange it
once only after the project trust check succeeds, using the explicit
admin/manifest connection details and without following redirects. Require
`201` and a valid `data.api_key.token`, then immediately unset the bootstrap variable.
Persist only the exchanged API key by piping it over standard input to
`"$HOME/.railspress/bin/railspress-agent" token store` with the explicit
manifest token path. Re-read it and verify `/prime`.

If exchange succeeds but storage fails, do not exchange again. Retain the API
key in the current process, report the storage error without the key, and retry
only storage or have an administrator rotate the minted key.

Canonical details live in `docs/project-configuration.md`,
`docs/agent-protocol.md`, `docs/credentials.md`, and `docs/bootstrap.md` in the
RailsPress Agent installation.
