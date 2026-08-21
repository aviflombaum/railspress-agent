---
title: "feat: initial RailsPress agent kit"
type: feat
date: 2026-04-29
---

# Initial RailsPress Agent Kit

## Goal

Create the first version of `aviflombaum/railspress-agent`: a cross-agent package that lets AI coding assistants understand RailsPress, load persisted RailsPress credentials, verify access through `/prime`, and safely draft or publish content through the RailsPress API.

## Context

RailsPress admin can generate one-time bootstrap tokens and API keys. The missing durable layer is agent knowledge: a future session must know that RailsPress integrations store named tokens in `~/.railspress_token`, how to load the correct token for a host, and how to verify capabilities before taking publishing actions.

This repo should be vendor-neutral at the top level, with thin adapters for Codex and Claude-style skills.

Relevant RailsPress docs:

- `docs/api/authentication.md`
- `docs/api/prime.md`

## Scope Boundaries

In scope:

- Canonical cross-agent instructions
- Credential file convention for multiple RailsPress sites
- Codex adapter skill
- Claude adapter skill
- Installer scripts for Codex and Claude
- A simple credential upsert helper script for bootstrap instructions
- README with install and usage guidance

Out of scope:

- Full API client implementation
- OAuth or browser-based authentication
- Publishing automation beyond documented `curl` patterns
- Marketplace publishing metadata beyond repository structure
- Silent auto-install from RailsPress admin

## Key Technical Decisions

- Use `~/.railspress_token` as a shell-compatible env file with one assignment per RailsPress site, for example `RAILSPRESS_KARENHOA_TOKEN=rp_...`.
- Keep bootstrap tokens out of persistent storage by default; only persist exchanged API keys.
- Treat `/railspress/api/v1/prime` as the first runtime handshake for every integration.
- Default to draft creation; publish only when the user explicitly asks for published status.
- Make installation explicit. RailsPress bootstrap instructions can recommend installer commands, but should not silently install persistent agent behavior.
- Keep adapter skills lean and point them to canonical references in the installed repo.

## Plan

1. Add top-level docs:
   - `README.md`
   - `AGENTS.md`
   - `docs/agent-protocol.md`
   - `docs/credentials.md`
   - `docs/bootstrap.md`
2. Add adapter skills:
   - `adapters/codex/railspress/SKILL.md`
   - `adapters/claude/railspress/SKILL.md`
3. Add scripts:
   - `scripts/install-codex`
   - `scripts/install-claude`
   - `scripts/install-all`
   - `scripts/upsert-token`
4. Make shell scripts executable and POSIX-friendly where practical.
5. Verify:
   - shell syntax checks for scripts
   - expected file layout
   - no accidental token material or host-specific secret values

## Open Questions

- Whether to add Cursor/Windsurf adapters in a follow-up.
- Whether RailsPress admin should eventually render install commands for this repo directly.

## Conventions

- RailsPress `docs/conventions/operations/bin_scripts_and_tasks.md`
- RailsPress `docs/conventions/integrations/ai.md`
