---
title: "audit: align RailsPress agent kit with RailsPress 1.4.5 and current main"
type: audit
status: completed
date: 2026-08-21
engine_version: 1.4.5
engine_commit: fb637571bd3a17d937c229d4ffa6fe752b92cc98
---

# RailsPress Agent / Engine Compatibility Audit

## Executive Summary

`railspress-agent` reflects the original April 2026 API onboarding design, but it no longer matches the local `railspress-engine/railspress` source. The most consequential mismatch is credential discovery: the agent kit sources a shared `~/.railspress_token` file containing site-specific environment assignments, while RailsPress 1.4.5 emits a generic `RAILSPRESS_TOKEN` backed by one URL-scoped file under `$HOME/.railspress/tokens/<scope>`.

The agent kit should be refactored around three boundaries:

1. `RAILSPRESS.md` is committed, project-specific, and contains only non-secret connection metadata.
2. `$HOME/.railspress/tokens/<scope>` is uncommitted, site-scoped, and contains only the long-lived `rp_...` API token.
3. The installed skills are generic and capability-driven. They contain no real site, token variable, or token path and use `/prime` rather than a frozen endpoint inventory whenever possible.

The repository also needs an executable contract test suite. At present there is no automated check for installer behavior, credential permissions, secret leakage, adapter parity, stale API documentation, or compatibility with the engine-generated instructions.

## Audit Scope and Authority

The audit compares the current agent repository with the neighboring engine source at:

- Engine: `../railspress-engine/railspress`
- Reported version: `../railspress-engine/railspress/lib/railspress/version.rb:2` (`1.4.5`)
- Audited commit: `fb637571bd3a17d937c229d4ffa6fe752b92cc98`
- Current API change summary: `../railspress-engine/railspress/CHANGELOG.md:8-38`
- RailsPress 1.4.5 integration changes: `../railspress-engine/railspress/CHANGELOG.md:40-63`

The engine implementation and request specs are treated as authoritative when the agent kit and prose documentation disagree.

## Findings

### Critical: credential storage convention is obsolete

The agent kit repeatedly directs agents to source all RailsPress credentials from one shell-compatible file:

- `AGENTS.md:7-42`
- `README.md:36-57`
- `docs/agent-protocol.md:65-87`
- `docs/credentials.md:3-45`
- both adapter skills at lines `24-62`
- `scripts/upsert-token:4-49`

The engine instead emits one raw-token file per resolved site under `$HOME/.railspress/tokens`:

- token path generation: `../railspress-engine/railspress/app/controllers/railspress/admin/base_controller.rb:77-99`
- direct API-key instructions: `../railspress-engine/railspress/app/controllers/railspress/admin/api_keys_controller.rb:82-116`
- bootstrap instructions: `../railspress-engine/railspress/app/controllers/railspress/admin/agent_bootstrap_keys_controller.rb:73-110`
- documented convention: `../railspress-engine/railspress/docs/api/authentication.md:23-29,98-108`
- regression coverage: `../railspress-engine/railspress/spec/requests/railspress/admin/api_keys_spec.rb:49-132,135-150`

Impact:

- the current agent kit ignores the engine-generated token path;
- it requires agents to infer a site-to-variable mapping that the engine does not use;
- sourcing a shell file executes its contents, which is unnecessary for a file that should contain only a token;
- all sites are exposed whenever any one site credential is loaded;
- hostnames, custom ports, and custom base paths can collide under hand-invented variable names.

Required direction: remove the flat-file convention and use an explicit `token_file` value from `RAILSPRESS.md`. Load the raw token with a file read into the transient `RAILSPRESS_TOKEN` variable.

### Critical: the installed skills contain real site configuration

Both skills hard-code `karenhoa.ai`, `RAILSPRESS_KARENHOA_TOKEN`, and a fixed `/railspress` mount in executable examples:

- `adapters/codex/railspress/SKILL.md:24-86`
- `adapters/claude/railspress/SKILL.md:24-86`

The engine supports host, port, path, and mount differences. Its `/prime` response returns mounted endpoint paths specifically so clients do not hard-code them (`../railspress-engine/railspress/docs/api/prime.md:92-94`).

Impact: installing the skill leaks one project’s configuration into every future RailsPress task and teaches agents to use values that can be wrong for custom mounts or other sites.

Required direction: make both installed skills generic. All concrete connection values must come from a discovered `RAILSPRESS.md`, RailsPress admin bootstrap instructions, or an explicit user response.

### High: there is no project configuration contract

No current file defines `RAILSPRESS.md` discovery, schema, precedence, validation, or fallback behavior. The existing workflow guesses host-to-variable mappings (`docs/agent-protocol.md:75-87`).

Required direction: define `RAILSPRESS.md` as a non-secret project manifest with at least:

- canonical host URL;
- complete v1 API base, including the engine mount;
- exact engine-generated token file path.

When it is not discoverable from the working directory, the skill must ask for the Rails application location. It should then look for `<rails-app>/RAILSPRESS.md`; it must not guess a production host from repository names.

### High: token persistence helper has the wrong interface and weak secret handling

`scripts/upsert-token` defaults to the obsolete flat file, takes the token as a command-line argument, and stores shell assignment syntax (`scripts/upsert-token:4-49`). A secret passed as an argument can be exposed to process inspection and shell history. Its `rp_*` validation is only a prefix check and permits malformed or multiline values. Its predictable `TOKEN_FILE.$$` temporary path and missing cleanup trap are weaker than an owner-only `mktemp` workflow.

Required direction: replace it with a site-file writer that:

- requires an explicit destination derived from `RAILSPRESS.md`;
- reads the token from standard input rather than argv;
- validates the complete engine token shape;
- rejects bootstrap tokens;
- uses `umask 077`, a private parent directory, an atomic temporary file, and cleanup traps;
- refuses repository-local destinations and unsafe symlink targets;
- never prints the token.

### High: API guidance is stale relative to current main

The kit still covers only the original handshake, HTML post creation, imports, categories, and tags at a high level. It omits the current API capabilities added on engine main:

- HTML, Markdown, plain-text, and automatic write formats, plus `X-Railspress-Content-Format`: `../railspress-engine/railspress/docs/api/posts.md:75-111`
- canonical HTML-only reads and `content_format`: `../railspress-engine/railspress/docs/api/posts.md:9-59,109`
- inline post assets and returned Action Text attachment markup: `../railspress-engine/railspress/docs/api/post_assets.md:1-66`
- gallery image endpoints and signed blob metadata: `../railspress-engine/railspress/docs/api/post_media.md:84-138`
- expanded media and taxonomy capability flags: `../railspress-engine/railspress/app/controllers/railspress/api/v1/prime_controller.rb:37-67`
- new endpoint keys in `/prime`: `../railspress-engine/railspress/app/controllers/railspress/api/v1/prime_controller.rb:70-79`
- asynchronous, non-idempotent import retry behavior: `../railspress-engine/railspress/docs/api/post_imports.md:69-85`
- standardized `401`, `404`, and `422` behavior: `../railspress-engine/railspress/docs/api/errors.md:28-46`

Required direction: update the canonical protocol and adapter guidance to inspect `/prime`, branch on advertised capability flags, use endpoint values returned by the server, and document destructive/non-idempotent operations explicitly.

### High: missing diagnostic behavior for host integration failures

The current protocol treats a failed `/prime` almost entirely as a bad credential (`docs/agent-protocol.md:65-73`). Current RailsPress separates browser and API controller stacks, and host-level route constraints can intercept API requests before bearer authentication:

- controller boundary: `../railspress-engine/railspress/docs/api/authentication.md:31-46`
- `railspress:doctor` guidance: `../railspress-engine/railspress/docs/MAINTENANCE.md:17-36`

Required direction:

- `401` JSON means missing, invalid, revoked, or expired API credentials;
- `404` can mean API disabled, wrong mount, an outer route constraint, or a capability-gated endpoint;
- an HTML login response indicates the request did not reach the isolated API stack;
- when the Rails app path is known, recommend or run the read-only `bin/rails railspress:doctor` only within the authority of the active user request.

### High: no automated tests or CI

There is no `test/`, dependency manifest, task runner, or CI workflow. The only verification in `plans/initial-agent-kit.md:70-73` is a manual checklist.

Impact: the exact credential regression now being fixed could recur undetected, adapters can drift, install scripts can overwrite the wrong target, and examples can silently diverge from the engine.

Required direction: implement the layered suite in `plans/2026-08-21-test-agent-kit-contract-suite-plan.md`.

### Medium: duplicated adapter instructions can drift

The Codex and Claude skills duplicate the full protocol; only their frontmatter differs. Every behavioral change must currently be made twice.

Required direction: keep a canonical generic protocol and limit adapter differences to frontmatter/runtime-specific discovery wording. Add a parity test over all required behavioral rules even if the two installed files remain separate for packaging compatibility.

### Medium: migration and rollback are unspecified

Existing users may already have API keys in `~/.railspress_token`. Simply deleting support risks credential loss; continuing to source the file preserves the unsafe design indefinitely.

Required direction: document a one-time, explicit migration that copies a selected `rp_...` value to the destination named by `RAILSPRESS.md`, verifies `/prime`, and only then tells the user they may remove the legacy assignment. Never migrate all assignments automatically and never copy bootstrap tokens.

### Medium: repository hygiene and release checks are incomplete

The repository currently contains `.DS_Store`, has no ignore policy, and all working files are untracked in the local checkout. Release planning should add `.gitignore`, secret scanning, link checks, executable-mode checks, and an inventory assertion for installable artifacts.

## Current Engine Contract to Preserve

### Authentication and bootstrap

- API token format: `rp_<environment>_<12 hex>_<64 hex>` (`../railspress-engine/railspress/app/models/railspress/api_key.rb:68-82`).
- Bootstrap format: `rpb_<environment>_<12 hex>_<64 hex>` (`../railspress-engine/railspress/app/models/railspress/agent_bootstrap_key.rb:71-85`).
- Bootstrap tokens expire after one hour by default and are one-time use (`../railspress-engine/railspress/app/models/railspress/agent_bootstrap_key.rb:9,110-150`).
- Exchange returns `201` and the API token at `data.api_key.token` (`../railspress-engine/railspress/app/controllers/railspress/api/v1/agent_key_exchanges_controller.rb:12-28`).
- Bootstrap tokens cannot authenticate content endpoints (`../railspress-engine/railspress/spec/requests/railspress/api/v1/posts_spec.rb:302-309`).

### Token-file scope

The engine derives the token filename from the resolved base URL:

- lowercase full hostname;
- non-default port only;
- configured URL base path flattened with hyphens;
- sanitized to lowercase `a-z`, digits, dots, and hyphens;
- fallback `railspress-app` when no valid host exists.

The agent should consume the exact path in `RAILSPRESS.md`, not reimplement this derivation. Engine request specs remain the owner of the derivation algorithm.

### Runtime API behavior

- Authenticate and call `/prime` before writes.
- Treat `defaults.post_status` as authoritative; current default is `draft`.
- Publish only on explicit user instruction.
- Use `endpoints` returned from `/prime` rather than rebuilding mounted paths.
- Check capability flags before media operations.
- Treat post reads as canonical HTML even when writes use another content format.
- Do not blindly retry post imports; they are not idempotent.
- Do not infer that every `404` means a missing record.

## Flow and Edge-Case Audit

| Flow | Expected source of config | Credential behavior | Required recovery |
| --- | --- | --- | --- |
| Returning project | nearest `RAILSPRESS.md` plus matching user-local trust binding | validate binding, then read its site token file and call `/prime` | require explicit approval on first use or binding change; handle API status by response class |
| No project manifest | user-provided Rails app path | search that root for `RAILSPRESS.md` | if still absent, explain required non-secret fields; do not guess |
| Direct API key onboarding | manifest + user/admin key | verify shape and site, then persist API key | retain old file until replacement verifies |
| Bootstrap onboarding | manifest/admin instructions + transient `rpb_...` | exchange once, atomically persist returned `rp_...`, unset bootstrap value, call `/prime` | if persistence fails, do not re-exchange automatically; preserve current-process API token and report recovery |
| Invalid or expired token | manifest exists | `/prime` returns JSON `401` | request rotation or new bootstrap key; no content write |
| Wrong mount/API disabled/outer constraint | manifest or host app is stale | `/prime` returns `404` or HTML | use known Rails app location and doctor guidance; do not rotate a valid key reflexively |
| Capability absent | `/prime` flag false or endpoint absent | skip unsupported call | explain requirement or use supported alternative |
| Multiple sites | distinct manifests and token files | load only selected site token | never scan/source every token |
| Custom host port or mount path | explicit manifest values | no client derivation | correct manifest from engine-generated instructions |

## Upstream Engine Observation

This is not an agent-kit implementation item, but it should be tracked separately in the engine: the UI says bootstrap plaintext “will not be shown again” (`app/views/railspress/admin/agent_bootstrap_keys/reveal.html.erb:8`), while the generic admin instructions reconstruct and display the most recent active bootstrap token (`app/controllers/railspress/admin/api_keys_controller.rb:119-168`). The agent kit should continue treating bootstrap tokens as transient regardless of that upstream behavior.

## Plan Set

1. `plans/2026-08-21-refactor-project-scoped-agent-configuration-plan.md`
2. `plans/2026-08-21-feat-engine-api-contract-parity-plan.md`
3. `plans/2026-08-21-test-agent-kit-contract-suite-plan.md`

Implementation order should be 1, 2, then 3’s engine-compatibility layer. The fast test harness from plan 3 should be introduced alongside plan 1 so each refactor phase lands with regression coverage.

## Resolution

Completed on 2026-08-21. The agent kit now uses generic project manifests,
site-scoped token files, explicit user-local origin/token trust bindings,
capability-driven API guidance, hardened installers, pinned CI dependencies, and
a layered Minitest suite with an opt-in local-engine bootstrap-to-`/prime` flow.
