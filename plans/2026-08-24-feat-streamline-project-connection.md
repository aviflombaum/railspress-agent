---
title: "feat: streamline RailsPress project connection"
type: feat
status: completed
date: 2026-08-24
source_research: ../railspress-engine/railspress/docs/research/v1-railspress-agent-cli-api.md
---

# Streamline RailsPress Project Connection

## Goal

Add one high-level `railspress-agent connect` command for the normal first-time
journey while preserving the existing lower-level security primitives. Clarify
that RailsPress Agent distributes both a CLI and Codex/Claude skills, improve
human installation/diagnostic output, and collect the supported manual/no-CLI
protocol in one fallback guide.

## Context

Today users must separately run `config check`, review values, run `config
trust`, pipe a bootstrap key to `onboard`, and interpret `/prime`. The pieces
are secure and well-tested, but the composition is exposed as product UX. The
engine plan updates its generated instructions to call the new command.

## Scope Boundaries

### In scope

- `connect [--start DIR] [--json]` for an existing `RAILSPRESS.md`.
- Interactive trust approval using a controlling terminal, separate from
  bootstrap stdin, followed by the existing onboarding workflow.
- Idempotent behavior for an already trusted project and a clear refusal when
  an API token already exists.
- Token-free structured results and existing onboarding milestone errors.
- Clear installation success output and human-readable adapter reporting.
- README/help/skill wording that identifies the CLI/skill boundary.
- A consolidated manual/no-CLI fallback protocol.
- Minitest unit/integration/documentation coverage.

### Out of scope

- Content CRUD, media, import, or taxonomy CLI commands.
- Automatic trust replacement or a `connect --replace` option.
- Creating `RAILSPRESS.md` from guessed values.
- Native Windows support or changing installer security validation.
- Release publication, tags, or remote deployment.

## Key Technical Decisions

1. `connect` discovers and validates the nearest existing manifest. Manifest
   creation remains an explicit project change driven by engine-generated
   content; the command never guesses host or token paths.
2. When trust is missing, display normalized values and ask approval on
   `/dev/tty`, leaving stdin exclusively for the bootstrap key. JSON output
   remains token-free.
3. A trust mismatch is never approved inside `connect`; users must separately
   inspect and explicitly run `config trust --replace`.
4. Reuse `ProjectConfig`, `TokenStore`, `Onboarding`, `PrimeClient`, and the
   existing error taxonomy. Do not duplicate security-sensitive logic.
5. Keep the installed skill as the content-protocol owner in v1 and state that
   boundary explicitly.
6. Treat the manual/no-CLI workflow as a supported advanced fallback, not a
   second package or deprecated skill.

## Plan

### 1. High-level connect orchestration

- [x] Add CLI dispatch/help/options for `connect`.
- [x] Add a focused connection orchestrator that validates the manifest,
      checks trust, requests first-use approval, creates trust, and delegates
      exchange/storage/prime to the existing onboarding components.
- [x] Keep bootstrap input on stdin and trust confirmation on a controlling
      terminal or injected test terminal.
- [x] Preserve onboarding milestone JSON and stable exit behavior.
- [x] Refuse trust mismatches and existing credentials without mutation.

### 2. Human installation and diagnostics

- [x] Make install success output summarize installed CLI and adapter skills.
- [x] Ensure `doctor` human output lists adapter status and gives project state
      when `--start` is supplied.
- [x] Retain current machine-readable adapter details in `doctor --json`.

### 3. Skills and documentation

- [x] Explain CLI-owned setup versus skill-owned content API calls in README,
      help, and both adapters.
- [x] Make `connect` the preferred first-time workflow.
- [x] Add a consolidated `docs/manual-no-cli.md` fallback protocol.
- [x] Preserve detailed low-level config, credentials, bootstrap, and agent
      protocol references.

### 4. Tests and verification

- [x] Add unit tests for missing trust approval, trusted setup, declined trust,
      trust mismatch, existing token, JSON success, and token-free failures.
- [x] Update CLI, installer, documentation, and packaged-release contracts.
- [x] Run focused tests and `bundle exec rake test:all`.
- [x] Run the live engine seam if local dependencies permit.

## Acceptance Criteria

- A user with a generated manifest can run one `connect` command, approve the
  displayed connection, provide a setup key on stdin, and finish at verified
  `/prime`.
- `connect` never guesses project values or replaces trust/credentials.
- No token appears in output, arguments, trust bindings, docs examples, or
  errors.
- Installation and doctor output identify installed CLI/skills clearly.
- Docs provide both recommended CLI-assisted and manual/no-CLI paths.
- The full agent test suite and cross-repository contract pass.

## Open Questions

- A future command may create `RAILSPRESS.md` from a signed/non-secret setup
  descriptor. This plan intentionally requires the engine-generated manifest
  so v1 does not invent another transport or weaken project-change authority.

## Conventions

- Repository `AGENTS.md` security and publishing rules.
- Standard-library-only installed runtime.
- Existing CLI error, JSON, token input, no-redirect, and project trust
  contracts in `docs/cli-api.md`, `docs/project-configuration.md`,
  `docs/credentials.md`, and `docs/bootstrap.md`.

## References

- `lib/railspress_agent/cli.rb`
- `lib/railspress_agent/onboarding.rb`
- `lib/railspress_agent/project_config.rb`
- `lib/railspress_agent/install_setup.rb`
- `lib/railspress_agent/lifecycle.rb`
- `adapters/codex/railspress/SKILL.md`
- `adapters/claude/railspress/SKILL.md`

## Implementation Outcome

Completed on 2026-08-24.

- Fast suite: 217 runs, 2,589 assertions, 0 failures.
- Distribution suite: 100 runs, 814 assertions, 0 failures.
- Real engine `connect`/prime flow: 1 run, 33 assertions, 0 failures.
- `test:all` retains one pre-existing local engine audit-pin failure because
  the checkout commit differs from `engine_contract.json`; the feature and
  distribution suites are green and the pin was not falsified for an
  uncommitted working tree.
