# RailsPress API Compatibility

This agent kit was audited on 2026-09-02 against the neighboring RailsPress
engine source:

- RailsPress version: `1.5.0`
- engine commit: `e4d16fd52d04aba5b14763d83d60aeb99fc567c7`
- API major: `v1`

## Minimum v1 Baseline

A compatible server provides authenticated `/prime`, draft-safe post CRUD,
bearer authentication, and mount-aware endpoint paths. The agent requires a
JSON success payload with `data.version = "v1"` before writing.

Newer `/prime` fields are additive. When optional content-format, import,
media, or taxonomy capability fields are absent, the agent treats those
features as unavailable while retaining baseline operations. It tolerates
unknown response fields. A removed/renamed required baseline field or a
different API major is incompatible and must stop writes.

This baseline now ships in `RailspressAgent::PrimeResponse` and is exposed by
`railspress-agent prime --json`. Required defaults, capability flags, and
baseline endpoints are type-checked; `posts.create: false` is compatible but
marks creation unavailable. Unknown additive server data is preserved.

## Audited v1 Additions

At the recorded engine revision, `/prime` advertises:

- explicit `html`, `markdown`, `plain`, and `auto` post formats, with canonical
  HTML reads;
- asynchronous `md`, `markdown`, `txt`, and `zip` imports;
- inline asset uploads;
- feature-gated header images, galleries, focal points, and context overrides;
- categories and tags; and
- mounted endpoints for prime, posts, imports, assets, gallery images,
  categories, and tags.

The engine's API documentation remains authoritative for complete payload and
serialization details. This repository defines safe agent behavior, not a
duplicate client SDK.

## Release Checklist

For each RailsPress release:

1. Read `CHANGELOG.md` from the recorded revision through current main.
2. Diff `config/routes.rb`, the prime and API base/exchange controllers, and
   `docs/api/`.
3. Diff request specs for behavior not represented in prose.
4. Classify changes as additive or breaking and update the protocol.
5. Record the audited version and commit here.
6. Review test fixtures before accepting snapshot changes.
7. Run the fast agent-kit suite and the optional local-engine compatibility
   suite.

Use `bundle exec rake test:contract` for the fast contract suite and
`bundle exec rake test:all` before release. Follow [Testing](testing.md) for the
explicit engine path and opt-in live bootstrap-to-`/prime` flow.
