---
title: "test: add a layered contract suite for the RailsPress agent kit"
type: test
status: completed
date: 2026-08-21
---

# Add a Layered Contract Test Suite

## Goal

Create a fast, reproducible suite that tests what this repository actually ships: generic instruction contracts, safe credential scripts, installer behavior, documentation integrity, and compatibility with the current RailsPress engine.

The suite should not pretend that Markdown prose is application code. It should place executable logic behind deterministic helpers where appropriate, use focused semantic assertions for instruction files, and reserve live-engine tests for the boundary the agent kit cannot simulate locally.

## Recommended Stack

Use Ruby with Minitest, Rake, and standard-library process/filesystem tools:

- aligns with the RailsPress ecosystem;
- provides portable temporary directories, subprocess execution, YAML parsing, JSON parsing, and HTTP test helpers;
- avoids adding a shell-test framework solely for four POSIX scripts;
- keeps the suite understandable to Rails contributors.

Add:

- `Gemfile` with explicit supported Ruby, `minitest`, `rake`, and development-only lint dependencies as needed;
- `Rakefile` with `test`, `test:fast`, `test:contract`, and `test:all` tasks;
- `test/test_helper.rb` with subprocess, temporary HOME, file-mode, and redaction helpers;
- `test/fixtures/` containing placeholder-only manifests and JSON responses that cannot match real token patterns.

Do not use real `rp_...` or `rpb_...` secrets in fixtures. Construct syntactically valid test tokens at runtime from repeated deterministic characters and ensure failure output is redacted.

## Test Layers

### Layer 1: manifest contract tests

File: `test/project_configuration_test.rb`

Cover:

- valid production-like HTTPS manifest;
- local host with non-default port;
- custom engine mount/base path;
- missing `host`, `api_base`, or `token_file`;
- malformed YAML frontmatter;
- non-HTTP host or API base;
- relative token path;
- token path outside `$HOME/.railspress/tokens`;
- token path inside repository;
- manifest containing `rp_...`, `rpb_...`, `Authorization: Bearer`, or a token-looking value;
- unknown keys are tolerated;
- nearest manifest wins during upward discovery;
- absent manifest returns a structured “Rails app location required” result rather than guessing.

If manifest parsing remains agent-only prose, implement a small read-only `scripts/check-project-config` helper so schema and security rules are executable and testable. Keep it a validator, not a secret loader.

### Layer 2: token persistence tests

File: `test/store_token_test.rb`

Execute `scripts/store-token` in a temporary HOME and assert:

- valid API token is stored as one raw line;
- parent directory is `0700` and file is `0600`;
- existing token is replaced atomically;
- an interrupted/failed write leaves the previous token intact;
- token does not appear in stdout, stderr, or process arguments;
- blank, malformed, multiline, and trailing-data values fail;
- `rpb_...` bootstrap values fail;
- missing destination fails;
- destination outside `$HOME/.railspress/tokens` fails;
- repository-local destination fails;
- symlink destination and symlink parent escape fail;
- separate site destinations remain isolated;
- temporary files are cleaned after success and failure.

Add a regression assertion that no production script defaults to `~/.railspress_token`.

### Layer 3: installer tests

Files:

- `test/install_codex_test.rb`
- `test/install_claude_test.rb`
- `test/install_all_test.rb`

Use temporary `CODEX_HOME` and `CLAUDE_HOME` roots to verify:

- missing skill directories are created;
- target symlink points to the correct adapter;
- re-running replaces only the repository-owned symlink safely;
- an existing non-symlink target is refused and preserved;
- paths containing spaces work;
- a broken existing symlink is handled intentionally;
- install-all propagates a child failure and does not claim full success;
- success messages contain paths but no credential material;
- installed `SKILL.md` and referenced canonical documents are readable.

Decide and document whether installers may replace any symlink or only a symlink already pointing into this checkout. The safer acceptance rule is the latter; test the chosen policy.

### Layer 4: instruction semantic tests

File: `test/instruction_contract_test.rb`

Avoid brittle whole-file snapshots. Parse the Markdown as text/frontmatter and assert stable semantics:

- both skills mention `RAILSPRESS.md` discovery;
- both ask for the Rails app location when discovery fails;
- both require `/prime` before writes;
- both default to draft and require explicit publish intent;
- both keep bootstrap tokens transient and persist only API tokens;
- both use `RAILSPRESS_TOKEN` plus a manifest-derived site file;
- neither contains `karenhoa`, a concrete personal domain, per-site token variable names, or the legacy flat path;
- neither prints or asks to log full tokens;
- canonical docs cover `content_formats`, `post_assets`, `gallery_images`, and non-idempotent imports;
- adapter rule sets remain semantically equivalent despite frontmatter differences.

Maintain required/forbidden pattern lists in one test helper so additions are reviewed centrally.

### Layer 5: documentation and repository integrity

Files:

- `test/documentation_test.rb`
- `test/repository_hygiene_test.rb`

Cover:

- internal Markdown links resolve;
- every path mentioned by installers exists;
- required scripts are executable and pass `sh -n`;
- no `.DS_Store`, token file, temporary file, or secret-looking content is tracked;
- no committed file outside a dedicated migration note references `~/.railspress_token`;
- examples use placeholder domains and values;
- `RAILSPRESS.md` templates contain no secret field;
- plan/reference documents can name historical paths without being treated as installable guidance;
- README inventory matches packaged adapters/scripts/docs.

Use a secret-pattern allowlist only for deliberately synthetic test construction. Never blanket-ignore `rp_` prefixes repository-wide.

### Layer 6: API fixture contract tests

File: `test/api_contract_test.rb`

Store sanitized JSON fixtures for:

- current `/prime` success;
- minimal older-v1 `/prime` response;
- bootstrap exchange `201` response;
- standard `401`, `404`, and `422` error shapes;
- post response with canonical HTML, signed blob metadata, and galleries;
- import `202` response and terminal status response.

Assertions should verify the protocol can identify:

- version/defaults/capabilities/endpoints;
- optional additive fields without rejecting the payload;
- absent optional capabilities with safe baseline fallback;
- invalid/missing required v1 fields;
- bootstrap API token extraction only from `data.api_key.token`;
- relative endpoint path resolution against manifest host;
- response classification that distinguishes JSON API errors from HTML interception.

If there is no executable response parser in the final product, implement these as compatibility-document checks rather than inventing dead production code. Prefer testing behavior that ships.

### Layer 7: optional live engine compatibility

Files:

- `test/integration/local_engine_contract_test.rb`
- `scripts/test-engine-contract`

Gate with `RAILSPRESS_ENGINE_PATH`; default to `../railspress-engine/railspress` when present locally, but skip cleanly in standalone clones.

Two useful modes:

1. **Source contract mode (fast):** read the engine version, routes, `PrimeController`, and request specs; assert required v1 contract markers and report additive changes for review.
2. **Live dummy-app mode (slow):** use the engine’s dummy app/test setup to issue a bootstrap key, exchange it, persist the returned API token in a temporary HOME, call `/prime`, create a draft in each advertised content format, and exercise one capability-gated path.

Live-mode requirements:

- use only test-environment tokens and temporary storage;
- never bind publicly;
- isolate database/storage state;
- ensure process cleanup on failure;
- never run destructive tests against a user-provided production URL;
- skip image/media cases cleanly when native dependencies are unavailable, while keeping source contract coverage mandatory.

The engine already owns exhaustive endpoint behavior through RSpec. The agent suite should test the integration seam, not duplicate every engine request spec.

## CI Plan

Add `.github/workflows/test.yml` with:

- supported Ruby matrix (initially the minimum and current versions used by RailsPress);
- `bundle exec rake test:fast` on every push and pull request;
- POSIX shell syntax checks;
- ShellCheck for scripts;
- Markdown/internal-link check;
- repository secret/hygiene test;
- executable-bit assertion.

Add a scheduled or manually dispatched compatibility job that checks out a pinned/current `railspress-engine` revision and runs `test:contract`. Do not make ordinary agent-kit PRs depend on an unpinned moving branch. Record the audited engine SHA in one configuration file and update it intentionally.

## Test Isolation and Redaction

- Every test receives a temporary HOME and explicit runtime-specific home variables.
- Clear inherited `RAILSPRESS_*`, `CODEX_HOME`, and `CLAUDE_HOME` variables unless the test sets them.
- Centralize subprocess capture and replace token-shaped strings with `[REDACTED]` before assertion failure output.
- Never embed a token in a test name, command argument, environment dump, or golden file.
- Use short-lived child processes and guaranteed cleanup traps.
- Assert the real developer `$HOME/.railspress` and skill directories are unchanged after the suite.

## Implementation Phases

### Phase 1: harness and safety-critical tests

- Add Gemfile, Rakefile, test helper, temporary HOME support, and redaction.
- Add token storage tests first, then implement/refactor `scripts/store-token` until they pass.
- Add manifest validator/discovery tests.
- Add shell syntax and executable-mode checks.

Quality gate: `bundle exec rake test:fast` changes nothing outside its temp directory and emits no token-shaped output.

### Phase 2: installer and instruction contracts

- Add installer subprocess tests.
- Add semantic rule parity tests for both skills.
- Add forbidden site/legacy credential scans.
- Add Markdown link and artifact inventory tests.

Quality gate: deliberately reintroducing `karenhoa.ai`, `~/.railspress_token`, or bootstrap persistence causes a focused failure.

### Phase 3: API fixtures and version tracking

- Add sanitized current and minimal-v1 fixtures.
- Add compatibility metadata file with engine version and SHA.
- Test additive-field tolerance and required-field failures.
- Add the engine release audit task.

Quality gate: removing a required v1 field fails; adding an unknown field passes but can be reported for review.

### Phase 4: optional local-engine integration and CI

- Add source contract mode.
- Add live dummy-app mode if setup cost remains reasonable after a spike.
- Add CI fast jobs and pinned compatibility workflow.
- Document local commands and failure troubleshooting.

Quality gate: fast CI is deterministic; the moving engine branch never silently changes the required contract for ordinary PRs.

## Coverage Matrix

| Risk | Fast test | Contract test | Live test |
| --- | --- | --- | --- |
| Wrong/unsafe token path | manifest + store-token | engine scope markers | bootstrap-to-file flow |
| Bootstrap persisted | forbidden input + docs scan | exchange fixture | temp HOME assertion |
| Token leaked | redacted subprocess assertions | fixture scan | captured process output |
| Adapter contains a site | semantic scan | n/a | n/a |
| Adapter drift | parity assertions | n/a | n/a |
| Installer overwrites user data | temp-home installer tests | n/a | n/a |
| `/prime` fields drift | fixture parser | source contract | live `/prime` |
| Custom mount breaks endpoints | manifest fixture | relative endpoint tests | custom dummy mount if practical |
| New content/media capability missed | docs semantic test | engine source scan | representative request |
| Import duplicated by retry | protocol assertion | import fixtures | no automatic retry harness |

## Definition of Done

- [x] `bundle exec rake test:fast` covers manifests, credential writes, installers, skills, docs, and hygiene.
- [x] Tests use temporary homes and cannot alter real credentials or installed skills.
- [x] No token-shaped value can appear unredacted in failure output.
- [x] CI runs fast tests, shell lint, docs checks, and hygiene checks.
- [x] Engine version/SHA are recorded and contract drift is reviewable.
- [x] Optional local-engine tests exercise bootstrap exchange through `/prime` without contacting production.
- [x] A documented release checklist requires the full suite before publishing the agent kit.
