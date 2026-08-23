# RailsPress Agent Protocol

This is the canonical runtime behavior for agents using RailsPress. Stable
safety rules live here; the server's `/prime` response supplies current
capabilities and mounted endpoint paths.

## 1. Discover Project Configuration

Find and validate the nearest `RAILSPRESS.md` as described in
[Project configuration](project-configuration.md). If none is available, ask
where the Rails application that hosts RailsPress is located. Never guess a
host, infer a token filename, scan arbitrary credentials, or write a manifest
without authorization.

Run `"$HOME/.railspress/bin/railspress-agent" config check` before reading any
credential. It requires
an owner-only, non-secret binding under `$HOME/.railspress/bindings/` that pins
the token path to the normalized host and API base. On first use, show those
values and obtain explicit approval before running
`"$HOME/.railspress/bin/railspress-agent" config trust`.
On a mismatch, stop; never automatically invoke `--replace`. A changed binding
may be approved and replaced only through a separate explicit user decision.

Only after the trust check succeeds, use `railspress-agent prime --json` to
read and validate the manifest's site-scoped token through the CLI. Keep all
API and bootstrap tokens outside the repository and out of logs, command
arguments, and responses. The manual `RAILSPRESS_TOKEN` protocol remains a
fallback for clients without the stable command.

Require HTTPS except for an explicit loopback development host. Disable
automatic redirects on every authenticated request. A redirect is an
interception or configuration failure: never resend or forward `Authorization`
to its target, including a same-origin target.

## 2. Prime Before Writing

Before creating, updating, importing, publishing, or deleting, call:

```sh
"$HOME/.railspress/bin/railspress-agent" prime --start DIR --json
```

This is the preferred operation. It implements the authenticated request below
and returns validated server data plus same-origin resolved endpoints:

```text
GET ${api_base}/prime
```

using bearer authentication. Require a JSON success response with
`data.version`. HTML, a redirect, or a login page is not API success even when
the HTTP status is `200`. Do not follow a redirect to discover what lies behind
it.

For `v1`:

- read `data.defaults.post_status` and
  `data.defaults.publish_with_explicit_status`;
- inspect `data.capabilities` before optional operations;
- use the CLI's top-level `resolved_endpoints` values for requests; retain
  `data.endpoints` only as the server's raw advertised inventory;
- inspect `data.key.status` and `expires_at`; `last_used_at` does not prove
  future validity; and
- keep the response in memory rather than persisting integration metadata that
  can become stale.

Missing additive fields on an older v1 server do not invalidate baseline post
operations. Use the documented v1 baseline and treat absent optional
capabilities as unavailable. Stop if the version is incompatible.

## 3. Apply Content Safety

Post creation defaults to `draft`. Omit `post.status` unless the user explicitly
asks to publish. Only an explicit request or explicit
`post.status = "published"` authorizes publishing; an ambiguous request such as
“post this” remains a draft.

Require explicit user authority before deleting posts, categories, tags,
header images, gallery attachments, or context overrides unless the active
request already clearly authorizes that deletion.

## 4. Choose a Content Format

Check `capabilities.posts.content_formats`, then send an explicit
`post.content_format` when the source format matters:

| Format | Use |
| --- | --- |
| `html` | Canonical Action Text-compatible HTML and attachment markup. |
| `markdown` | Render Markdown before assigning sanitized Action Text HTML. |
| `plain` | Escape literal text while preserving paragraphs and line breaks. |
| `auto` | Ask RailsPress to detect input; use only when the user wants server detection. |

The JSON field takes precedence over `X-Railspress-Content-Format`; use the
header only when payload constraints make it useful. Reads always return
canonical HTML with `content_format: "html"`. Original Markdown or plain text
is not retained for lossless round-tripping. An unsupported-format `422` is a
request correction, not an authentication problem.

## 5. Use Capability-Gated Features

### Inline assets

When `capabilities.post_media.inline_images` is true:

1. Use `endpoints.post_assets` to upload one JPEG, PNG, GIF, or WebP as
   multipart `image`, or resolve an existing `signed_blob_id`.
2. Take the response's `attachment_html` unchanged.
3. Insert it into an HTML post body and submit with
   `post.content_format = "html"`.

Never construct Action Text attachment tags from untrusted SGIDs. Uploads that
are never embedded remain unattached blobs and rely on the host's cleanup
policy.

### Header images, galleries, focal points, and contexts

- Require `post_media.header_image` or `gallery_images` before using those
  surfaces.
- Require post images plus `post_media.focal_points` or `context_overrides`
  before the corresponding nested operations.
- Treat disabled capabilities as intentional `404` responses.
- Delete a gallery resource by attachment `id`, never `blob_id`.
- Accept additive signed-blob metadata in responses.
- Use mounted paths from `/prime` where advertised. Otherwise derive nested v1
  routes only from the advertised posts relationship, not from a fixed engine
  mount.

Crop regions use normalized `0..1` numeric `x`, `y`, `width`, and `height`;
width and height must be positive and the region must remain within the source
image. Refer to the matching engine API release for complete media payloads.

### Imports

Check `capabilities.post_imports` and its advertised formats. Current v1 accepts
one `md`, `markdown`, `txt`, or `zip` file/signed blob per request, returns
`202 Accepted`, and exposes an import resource to poll through `pending`,
`processing`, `completed`, or `failed`.

Import creation is asynchronous and non-idempotent. A timeout or partial
failure has an unknown outcome and may already have created posts. Never retry
automatically; inspect the import and created posts before asking the user to
authorize another attempt.

### Taxonomies

Check `capabilities.taxonomies.categories` and `.tags`. v1 resource lookup uses
numeric IDs. Category deletion can return `422` when posts remain attached;
that is a domain constraint, not a transient error.

## Diagnostics

| Observation | Meaning | Response |
| --- | --- | --- |
| JSON `401` from `/prime` | API token is missing, malformed, expired, or revoked | Stop writes and obtain a replacement or run bootstrap onboarding. |
| JSON `404` from `/prime` | API is disabled or the manifest mount is wrong | Validate the manifest and host configuration. |
| HTML `200`, redirect, or login page | Outer browser authentication intercepted the API, or the manifest is stale | Do not follow it or forward `Authorization`; diagnose the mount/auth boundary. |
| JSON `404` from optional media route | Feature is disabled, context is unknown, or resource is missing | Compare `/prime` capability and the target resource. |
| JSON `422` | Payload, format, attachment, blob, or model validation failed | Correct the request; do not rotate credentials. |
| Timeout creating an import | Outcome is unknown | Inspect imports and posts before any retry. |
| Bootstrap exchange `401` | Bootstrap key is invalid, expired, revoked, or used | Do not repeatedly replay it; request a new key. |

When the Rails app location is known and the active request includes setup or
diagnosis, `bin/rails railspress:doctor` is the canonical read-only integration
diagnostic. Do not run host-app diagnostics during ordinary publishing.
