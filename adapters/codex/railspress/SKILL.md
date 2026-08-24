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

Before every write, run `"$HOME/.railspress/bin/railspress-agent" prime --json`.
The CLI exclusively owns credential loading for onboarding and prime; do not
read the token file or hand-roll an authenticated prime request. Use the
returned `resolved_endpoints`, validated defaults, and capabilities, and stop
on an incompatible API major. Treat absent newer fields on v1 as unavailable
optional features, not a failure of baseline post operations.

The current CLI does not yet own content writes. Only after a successful prime,
when performing a capability-approved content request, require the managed
token directories and file to be current-user-owned and the file to be regular,
non-symlink, owner-only, and single-linked. Read its one raw API key as data into
transient `RAILSPRESS_TOKEN`; never source the file or print, log, or pass the
token as a command-line argument. Use only the CLI-returned resolved endpoint
for the request.
Never print or log a token.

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

Keep a bootstrap key only in transient `RAILSPRESS_BOOTSTRAP_TOKEN`. After the
manifest is present, prefer piping it on stdin to
`"$HOME/.railspress/bin/railspress-agent" connect --json`. On first use the
command displays the normalized host, API base, and token path on the
controlling terminal and asks for explicit trust approval. It then exchanges
once without redirects or retries, must persist only the API key, and verifies
`/prime`. It refuses trust mismatches and existing credentials.

In headless automation, show the values and obtain approval before running
`config trust`, then use the lower-level
`"$HOME/.railspress/bin/railspress-agent" onboard --json` command. Never add
replacement flags or hand-roll exchange/storage when the stable command is available.

If onboarding reports `exchange_outcome_unknown`, do not exchange again; have
an administrator inspect or revoke any server-side key before issuing another.
If it reports `onboarding_incomplete`, follow its token-free milestone details.
A successful exchange token is never printed for manual recovery, so revoke a
lost/unrecoverable server-side key rather than asking the CLI to reveal it.

Canonical details live in `docs/project-configuration.md`,
`docs/agent-protocol.md`, `docs/credentials.md`, and `docs/bootstrap.md` in the
RailsPress Agent installation.
