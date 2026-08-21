---
title: "feat: align agent protocol with current RailsPress API capabilities"
type: feat
status: completed
date: 2026-08-21
---

# Align the Agent Protocol with the Current RailsPress API

## Goal

Bring the canonical protocol, installed skills, and examples up to the RailsPress 1.4.5/current-main API contract while keeping runtime behavior forward-compatible through `/prime` capability discovery.

This plan does not add a full API client. It defines the behavior an agent must follow when composing API requests.

## Source Contract

Use these engine sources as the baseline:

- authentication and mount boundaries: `../railspress-engine/railspress/docs/api/authentication.md`
- handshake response: `../railspress-engine/railspress/app/controllers/railspress/api/v1/prime_controller.rb`
- bootstrap exchange: `../railspress-engine/railspress/app/controllers/railspress/api/v1/agent_key_exchanges_controller.rb`
- route inventory: `../railspress-engine/railspress/config/routes.rb:82-104`
- post formats and serialization: `../railspress-engine/railspress/docs/api/posts.md`
- inline images: `../railspress-engine/railspress/docs/api/post_assets.md`
- media capabilities: `../railspress-engine/railspress/docs/api/post_media.md`
- import semantics: `../railspress-engine/railspress/docs/api/post_imports.md`
- status/error behavior: `../railspress-engine/railspress/docs/api/errors.md`

## Protocol Architecture

Separate stable safety policy from server-advertised details.

Stable client policy:

- obtain project configuration from `RAILSPRESS.md`;
- use bearer authentication without logging the token;
- call `/prime` before any write;
- draft by default and publish only on explicit user instruction;
- ask before destructive deletes unless the active request already authorizes them;
- never blindly retry non-idempotent imports;
- keep bootstrap tokens transient.

Dynamic server contract:

- API version and authentication metadata;
- default post status;
- supported post content formats;
- enabled media and taxonomy capabilities;
- mounted endpoint paths;
- current key metadata.

If `/prime` lacks a newer additive field, degrade to the documented v1 baseline rather than failing the whole integration. If it reports an incompatible API version, stop and explain the mismatch.

## Required API Updates

### Prime handshake

Update `docs/agent-protocol.md` and both skills to:

1. call `${api_base}/prime` with the stored API token;
2. require a JSON success response with `data.version`;
3. read `data.defaults.post_status` and `publish_with_explicit_status`;
4. read `data.capabilities` before optional operations;
5. use `data.endpoints` exactly as returned, resolving relative paths against `host`;
6. inspect `data.key.status` and `expires_at` without treating `last_used_at` as proof of future validity;
7. avoid persisting the whole response because it includes integration metadata that can become stale.

### Post content formats

Document current write choices:

- `html` for canonical Action Text-compatible HTML and embedded attachment markup;
- `markdown` for Markdown rendering before Action Text storage;
- `plain` for escaped literal text with preserved paragraphs/line breaks;
- `auto` only when the user explicitly wants server detection.

Behavioral rules:

- prefer explicit `post.content_format` over the request header;
- use `X-Railspress-Content-Format` only when payload constraints make it useful;
- remember that reads always return canonical HTML and `content_format: "html"`;
- do not promise round-tripping of original Markdown/plain source;
- treat unsupported format `422` as a request correction, not a credential failure.

### Inline assets

Document the two-step flow:

1. Check `capabilities.post_media.inline_images` and obtain `endpoints.post_assets`.
2. Upload JPEG, PNG, GIF, or WebP using multipart `image`, or resolve an existing `signed_blob_id`.
3. Take the returned `attachment_html` unchanged.
4. Insert it into an HTML post body and submit with `content_format: "html"`.

Warn that unattached uploads require the host’s normal cleanup policy and that untrusted attachment SGIDs must not be constructed manually.

### Header images, galleries, focal points, and contexts

Add capability-first guidance:

- `header_image` and `gallery_images` require post images to be enabled;
- `focal_points` and `context_overrides` require both post images and focal points;
- disabled capabilities intentionally answer `404`;
- gallery deletion uses the attachment `id`, not `blob_id`;
- signed blob metadata is returned additively and should be tolerated;
- custom context mounts/paths should come from `/prime` when advertised and otherwise from the v1 route relationship.

The agent kit need not reproduce every crop schema inline; link to the engine API contract and state the normalized `0..1` bounds and required `x/y/width/height` fields.

### Imports

Update the protocol to cover:

- one file/signed blob per API request;
- supported `md`, `markdown`, `txt`, and `zip` formats from `/prime`;
- `202 Accepted` and polling the returned import resource;
- status values `pending`, `processing`, `completed`, and `failed`;
- no automatic retry after a timeout or partial failure because import creation is not idempotent;
- inspect status and created posts before the user authorizes a retry.

### Taxonomies and destructive operations

- Use capability flags for categories and tags.
- Preserve numeric-ID lookup semantics for v1.
- Treat category deletion with attached posts as `422`, not a transient failure.
- Require explicit user authority for post/category/tag/media deletes.

## Error and Diagnostic Matrix

| Observation | Likely meaning | Agent behavior |
| --- | --- | --- |
| JSON `401` from `/prime` | missing, malformed, revoked, or expired API token | stop writes; request a replacement or bootstrap flow |
| JSON `404` from `/prime` | API disabled or wrong mounted path | verify `RAILSPRESS.md`; use Rails app/doctor diagnostics when available |
| HTML `200`, redirect, or login page from API URL | outer host authentication intercepted the API | do not parse as API success; diagnose mount/auth boundary |
| JSON `404` on optional media endpoint | feature disabled, unknown context, or missing resource | compare `/prime` capability and request target |
| JSON `422` | invalid payload, unsupported format/type, missing attachment, or invalid blob | correct request; do not rotate credential |
| network timeout before import response | outcome unknown | inspect imports/posts before retrying |
| bootstrap exchange `401` | expired, used, revoked, or malformed bootstrap token | never replay repeatedly; request a new bootstrap key |

When the Rails app location is available, reference `bin/rails railspress:doctor` as the canonical read-only integration diagnostic. Running it is appropriate only when the user’s request includes diagnosis or setup of that app.

## Documentation Changes

- Rewrite `docs/agent-protocol.md` as the canonical capability-driven flow.
- Update `docs/bootstrap.md` for current exchange, persistence, and failure recovery.
- Add `docs/api-compatibility.md` containing the audited engine version/commit, the minimum v1 baseline, additive-field policy, and a checklist for future engine releases.
- Update `README.md` with supported API areas without duplicating full endpoint documentation.
- Update both adapter skills with the stable safety policy and links to canonical docs.
- Keep site-specific examples in `templates/RAILSPRESS.md`, never in installed skills.

## Engine Release Audit Procedure

For each future engine release:

1. Read `CHANGELOG.md` from the last recorded version through current main.
2. Diff `config/routes.rb`, `PrimeController`, API base/exchange controllers, and `docs/api/`.
3. Diff request specs to catch behavior absent from prose.
4. Update the compatibility document’s audited version and commit.
5. Update fixtures/snapshots only after reviewing additive versus breaking changes.
6. Run fast agent-kit tests and optional local-engine compatibility tests.

## Spec-Flow Acceptance Scenarios

- [x] Returning user with a valid token gets `/prime` and creates a draft without an explicit status.
- [x] Explicit publish request sends `published`; an ambiguous “post this” request remains draft.
- [x] Markdown input is sent as Markdown only when the capability advertises it.
- [x] Markdown/plain reads are described as canonical HTML, not original source.
- [x] Inline asset upload uses returned `attachment_html` with an HTML post write.
- [x] Gallery operations are skipped when disabled and use attachment IDs for deletion.
- [x] Import timeout does not trigger an automatic duplicate-producing retry.
- [x] `401`, API-level `404`, feature-level `404`, HTML interception, and `422` lead to different recovery paths.
- [x] Custom engine mount works because endpoints come from the manifest and `/prime`.
- [x] Older v1 `/prime` without additive media fields still supports baseline post operations.

## Out of Scope

- Building a persistent API client library.
- Duplicating all engine API reference pages in this repository.
- Changing engine routes or response payloads.
- Automatically running host-app diagnostics during ordinary content publishing.
- Resolving the upstream bootstrap-token re-display inconsistency noted in the audit.

## Definition of Done

- [x] Agent protocol covers all current `/prime` capabilities and endpoint keys.
- [x] Content-format, inline-asset, gallery, and import semantics match engine request specs.
- [x] Error handling distinguishes authentication, mount, capability, validation, and unknown-outcome cases.
- [x] Installed skills remain generic and compact.
- [x] Compatibility metadata names RailsPress 1.4.5 and the audited engine commit.
- [x] Contract tests detect removal or renaming of required v1 fields.
