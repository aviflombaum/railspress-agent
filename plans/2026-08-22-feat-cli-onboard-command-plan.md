---
title: "feat: add secure bootstrap onboarding to the RailsPress Agent CLI"
type: feat
status: completed
date: 2026-08-22
depends_on:
  - 2026-08-22-feat-cli-prime-command-plan.md
source_audit: ../railspress-engine/railspress/docs/research/railspress-agent-intergration.md
engine_version: 1.4.5
engine_commit: fb637571bd3a17d937c229d4ffa6fe752b92cc98
---

# Add Secure Bootstrap `onboard` to the RailsPress Agent CLI

## Goal

Add one safe command for first-time, one-time bootstrap onboarding:

```text
printf '%s\n' "$RAILSPRESS_BOOTSTRAP_TOKEN" \
  | railspress-agent onboard [--start DIR] [--json]
```

The command validates a pre-approved project manifest/trust binding, reads one
bootstrap token from standard input, exchanges it exactly once without
redirects, atomically persists only the returned API key to the manifest's
site-scoped token path, re-reads it through the production credential reader,
and verifies the integration through the planned `PrimeClient`.

It replaces the most security-sensitive copied shell sequence in the current
engine/agent documentation while preserving the rule that trust approval is a
separate human decision.

## Dependency

Implement and release the foundation in
`2026-08-22-feat-cli-prime-command-plan.md` first:

- runtime project configuration/trust facade;
- safe `CredentialReader`;
- no-redirect bounded `HttpClient`;
- `PrimeResponse`; and
- `PrimeClient#call_with_token` / stored-token verification.

`onboard` must reuse these boundaries. It must not create a second HTTP client,
prime parser, manifest loader, endpoint resolver, or error taxonomy.

## Benefits

- A bootstrap secret never needs to appear in a CLI argument, generated file,
  shell history assignment, or hand-built `curl` command.
- The CLI can enforce the one-time/no-retry contract rather than relying on an
  agent to interpret prose correctly.
- Exchange status, JSON parsing, token-shape validation, secure persistence,
  and `/prime` verification become one cohesive, tested workflow.
- The engine Agents & API page can eventually offer one short preferred command
  and keep raw `curl` only as an explicit manual fallback.
- The cross-repository live test can exercise the actual public CLI boundary
  rather than internal engine sessions and `scripts/store-token`.
- First-time onboarding cannot silently overwrite an existing working site
  credential.

## Current State and Gaps

Current onboarding is distributed across prose and scripts:

- `docs/bootstrap.md` describes exchange, storage, and partial failure.
- `adapters/codex/railspress/SKILL.md` and the Claude adapter instruct the agent
  to construct the exchange itself.
- `scripts/store-token` provides hardened storage, but
  `CLI#token` uses `exec`, replacing the CLI process and preventing it from
  continuing to `/prime`.
- `test/fixtures/api/bootstrap_exchange_201.json` models token extraction but
  no production parser uses it.
- `test/integration/live_engine_flow_test.rb` performs the exchange in an
  ActionDispatch session and calls `scripts/store-token` directly.
- Engine admin controllers currently generate raw `curl`, JSON parsing, and
  direct file-write snippets.

The source engine exchange contract is defined by:

- `../railspress-engine/railspress/app/controllers/railspress/api/v1/agent_key_exchanges_controller.rb`;
- `../railspress-engine/railspress/app/models/railspress/agent_bootstrap_key.rb`;
- `../railspress-engine/railspress/app/models/railspress/api_key.rb`;
- `../railspress-engine/railspress/spec/requests/railspress/api/v1/agent_key_exchanges_spec.rb`; and
- `../railspress-engine/railspress/docs/api/agent_bootstrap_keys.md`.

At engine 1.4.5, a successful exchange:

- accepts a bootstrap bearer token at
  `${api_base}/agent_keys/exchange`;
- returns `201 Created`;
- returns the minted API token only at `data.api_key.token`;
- marks the bootstrap key used in the same database transaction;
- rejects replay with `401`; and
- creates a normal full-access API key whose token matches the `rp_...` shape.

## Command Contract

### Syntax

```text
railspress-agent onboard [--start DIR] [--json]
```

- `--start DIR` uses the same nearest-manifest discovery as `config check` and
  `prime`; default is current directory.
- `--json` returns a stable, token-free result envelope for agents/automation.
- Standard input is the only bootstrap-token source.
- The command accepts no token argument, token option, token environment
  fallback, host/API URL override, `--replace`, `--force`, redirect option, or
  insecure-TLS flag.

The initial command is intentionally **first-time only**. If the canonical
token destination already exists or is a symlink, `onboard` refuses before
reading standard input or sending the bootstrap credential. API-key rotation
or credential replacement should be designed as a separate command with an
explicit rollback/revocation contract.

This restriction is important: consuming a one-time bootstrap token should not
also imply authority to replace an existing working credential.

### Ordered workflow

The implementation must preserve this exact order:

1. Parse options and reject unexpected arguments.
2. Validate/discover the manifest.
3. Require the existing trust binding to match.
4. Derive the canonical exchange URI from trusted `api_base`.
5. Preflight the token destination and refuse any existing target.
6. Prepare/validate the private token parent and prove that an atomic temporary
   file can be created there without creating the final token file.
7. Only now read and validate one bootstrap token from stdin.
8. Send exactly one exchange request.
9. Require `201` JSON and extract/validate only `data.api_key.token`.
10. Atomically persist the minted API token to the canonical manifest path.
11. Drop workflow and HTTP-client references to the bootstrap string as soon as
    the exchange request/response operation returns; do not claim guaranteed
    memory erasure in Ruby.
12. Re-read the stored API token through `CredentialReader`.
13. Verify authenticated `/prime` through `PrimeClient`.
14. Emit token-free success metadata.

No network request may occur before manifest trust and filesystem preflight.
No automatic retry may occur after the exchange request begins.

### Trust contract

`onboard` requires an existing matching trust binding. It never runs
`config trust`, never creates a binding, and never passes `--replace`.

When trust is missing, output the normalized host, API base, and token path from
the non-secret validation payload and tell the user to review them before
running:

```text
railspress-agent config trust --start DIR
```

The CLI must stop without reading stdin or contacting the server. This keeps
user approval observable and separate from credential disclosure.

### Bootstrap-input contract

Read stdin in binary mode with the same bounded discipline as token storage:

- maximum 4,096 bytes plus one byte to detect overflow;
- exactly one non-empty line;
- optional single final LF only;
- no CR, embedded LF, NUL, or trailing data; and
- exact `rpb_[a-z0-9_]+_[a-f0-9]{12}_[a-f0-9]{64}` shape.

Reject an `rp_...` API key with a focused message explaining that `onboard`
accepts only a one-time bootstrap key. Do not print either the supplied value
or `String#inspect` output.

Do not read `RAILSPRESS_BOOTSTRAP_TOKEN` from the environment. Documentation
may show a shell variable piped to stdin, but the CLI process should receive
the value only as stdin data.

### Destination preflight

Extract the reusable writer logic from `scripts/store-token` into
`RailspressAgent::TokenStore`; leave the script and `token store` CLI as thin
compatibility frontends.

Suggested interfaces:

```ruby
store = TokenStore.new(destination:, home:, uid: Process.uid)
store.preflight!(require_missing: true)
store.write(api_token, require_missing: true)
```

Preflight may create or secure RailsPress-owned parent directories using the
existing `0700` contract. It must:

- reject symlinks and path escapes;
- require current-user ownership;
- require the final path beneath `$HOME/.railspress/tokens/`;
- reject an existing final file of any type for this first-time command;
- create and remove an owner-only probe temporary in the final directory so
  common write failures happen before exchange; and
- never create the final token file or write the bootstrap value.

`write` must preserve the current store-token guarantees: exact API token,
`0600`, exclusive temporary creation, `fsync`, atomic publication, directory
`fsync` where supported, cleanup, and no token output.

Use a no-replace primitive (`File.link` publication or equivalent ownership-
checked strategy) so a concurrently created destination cannot be overwritten
between preflight and commit. Do not use an ordinary `rename` that replaces a
file created by another process after preflight.

This no-replace behavior applies when `require_missing: true`, which onboarding
always passes. The released `scripts/store-token` and `token store` compatibility
frontends currently replace an existing safe, current-user-owned regular file;
their default mode must retain that behavior and its existing output/status
contract. Removing replacement behavior would be a separate compatibility
change.

### Exchange request contract

Derive the endpoint by appending `/agent_keys/exchange` to the trusted
canonical `api_base`. A new client cannot call authenticated `/prime` to
discover the exchange endpoint before it owns an API key.

Send exactly one request:

```text
POST ${api_base}/agent_keys/exchange
Accept: application/json
Authorization: Bearer <bootstrap token>
Content-Length: 0
User-Agent: railspress-agent/<version>
```

Use the planned `HttpClient` with the same TLS verification, HTTPS/loopback
rule, timeout, response-size limit, JSON media-type handling, and absolute
redirect refusal as `prime`.

Never retry a POST automatically—not on timeout, connection reset, `429`, or
`5xx`. Once bytes may have reached the server, the outcome may be unknown and
the bootstrap key may already be consumed.

### Exchange response contract

Success requires:

- exact HTTP `201`;
- JSON media type;
- a top-level object with `data.api_key.token`;
- an API token matching the full `rp_...` shape; and
- no reliance on alternative `data.token`, top-level `token`, or token-like
  fields.

Unknown additive response fields are tolerated but not persisted. The CLI
must never emit the raw exchange response because it contains the API token.

### Persistence and verification contract

Persist immediately after validating the trusted `201` response. For the
first-time command, the destination was proven absent and no old credential is
at risk.

After write:

1. Re-read via `CredentialReader` to verify the on-disk security contract.
2. Compare the reread token to the minted token without placing either in an
   assertion/error message.
3. Call `PrimeClient#call_with_token` using the reread token.
4. Require compatible v1 and successful capability parsing.

If `/prime` fails after persistence, leave the minted API token at the canonical
path and return `onboarding_incomplete`. This preserves the only recoverable
copy for diagnosis and allows the user to rerun `railspress-agent prime` without
replaying bootstrap exchange.

Do not delete the stored API key automatically merely because the manifest
mount, host integration, or `/prime` response is wrong. The key may be valid and
the integration may be repairable.

### Output contract

Successful human output:

```text
RailsPress onboarding completed.
Project: /project/RAILSPRESS.md
Host: https://blog.example.test
API token stored securely.
Prime: RailsPress API v1 (key active)
```

Do not print the complete token path by default if the message can identify the
project without it. A safe destination path may be included in a focused
storage error because it contains no credential.

Successful `--json` output:

```json
{
  "status": "ok",
  "manifest_path": "/project/RAILSPRESS.md",
  "host": "https://blog.example.test",
  "api_base": "https://blog.example.test/railspress/api/v1",
  "stored": true,
  "prime": {
    "version": "v1",
    "key_status": "active"
  }
}
```

The `prime.key_status` member is optional because compatible minimal-v1
responses may omit key metadata. Do not infer `"active"`; omit the member when
the server did not return it.

Never include the bootstrap token, minted API token, `Authorization`, raw
exchange response, or an error body that could reflect request material.

### Failure states and exits

Reuse the prime plan's project, credential, network, API, and compatibility
statuses. Add onboarding-specific states:

| Exit | Code | Stored? | Meaning/recovery |
| --- | --- | --- | --- |
| `2` | `invalid_bootstrap_input` | no | Correct stdin; no request occurred. |
| `5` | existing `untrusted` | no | Review values and run `config trust`; stdin was not read. |
| `5` | `token_exists` | existing | Use `prime` or a future explicit rotation flow; bootstrap was not consumed. |
| `8` | `bootstrap_rejected` | no | JSON `401`; request a new key, do not replay repeatedly. |
| `10` | `onboarding_incomplete` | maybe/yes | Exchange may have minted a key but persistence or prime verification failed; follow safe details. |
| `11` | `exchange_outcome_unknown` | no new local token | Timeout/reset/`429`/`5xx` after request began; inspect/revoke in admin before any new exchange. |
| `64` | `usage` | no | Invalid options/arguments. |

The command should track milestones internally (`request_started`,
`exchange_succeeded`, `stored`, `prime_verified`) so its JSON error can state
safe recovery facts without guessing.

Every JSON-mode failure emits exactly one object on stdout with `status:
"error"`, the stable `code`, a safe `message`, and all four boolean milestones.
Expected JSON-mode failures do not also emit human stderr. A storage failure
after a valid `201` therefore reports `exchange_succeeded: true, stored: false`;
a prime failure after persistence reports `stored: true, prime_verified: false`.

Important partial-failure behavior:

- Validation/trust/preflight failure: no exchange; safe to correct and rerun
  with an unconsumed bootstrap key.
- Definitive `401`: no API key returned; request a new bootstrap key.
- Network/`429`/`5xx` after POST begins: outcome unknown; never retry
  automatically.
- Valid `201`, storage failure: an API key exists server-side but the only local
  copy will be lost when the process exits; clearly instruct the administrator
  to revoke the exchanged API key and issue a new bootstrap key. Never reveal
  the token as a recovery shortcut.
- Storage success, prime failure: retain the stored API token and rerun only
  `prime` after diagnosing host/mount/auth configuration.

## Architecture

### 1. Add `RailspressAgent::TokenInput`

Centralize bounded one-line secret parsing with explicit token type:

```ruby
TokenInput.read(io, type: :bootstrap)
TokenInput.validate(value, type: :api)
```

Use shared shape constants without broad token logging. `scripts/store-token`
and `CredentialReader` should reuse validation where doing so does not weaken
their independent filesystem boundaries.

### 2. Extract `RailspressAgent::TokenStore`

Move the tested write/preflight behavior from `scripts/store-token` into a
library class. Keep:

- `scripts/store-token` as a thin executable wrapper;
- `railspress-agent token store TOKEN_FILE` as a compatibility command; and
- all current exit statuses/messages unless a deliberate documented change is
  required.

Change `CLI#token` away from terminal `exec` only if necessary for reuse; the
wrapper can call `TokenStore` directly and exit with the same status. Do not
route onboard through an external child process merely to reuse the script.

### 3. Add `RailspressAgent::BootstrapResponse`

Validate exact `201` response data and expose only safe metadata plus the
in-memory API token to the orchestrator. It must have no generic `to_h` or
inspection path that includes the token in logs. Consider overriding `inspect`
to redact the secret-bearing field.

### 4. Add `RailspressAgent::Onboarding`

Suggested dependency-injected interface:

```ruby
Onboarding.new(
  context:,
  input:,
  token_store:,
  credential_reader:,
  http:,
  prime_client:
).call
```

It owns workflow ordering and milestones. It does not parse CLI options, print
output, create trust, or know adapter/install state.

### 5. Keep `CLI` as presenter/orchestrator

`CLI#onboard` validates syntax, obtains the trusted context, constructs the
service, and emits human/JSON output. It must not contain the exchange request,
token parser, file writer, or prime schema.

## File-by-File Plan

### Runtime and compatibility wrappers

- `lib/railspress_agent.rb`
  - require token input/store, bootstrap response, and onboarding before CLI.
- `lib/railspress_agent/token_input.rb`
  - bounded exact API/bootstrap token validation.
- `lib/railspress_agent/token_store.rb`
  - reusable destination preflight and atomic no-replace write.
- `lib/railspress_agent/bootstrap_response.rb`
  - exact exchange response validation and secret-safe representation.
- `lib/railspress_agent/onboarding.rb`
  - ordered one-time workflow and milestone-aware failure result.
- `lib/railspress_agent/http_client.rb`
  - add safe `POST` support using the prime plan's transport invariants.
- `lib/railspress_agent/error.rb`
  - add invalid-bootstrap, token-exists, onboarding-incomplete, and
    outcome-unknown typed errors.
- `lib/railspress_agent/cli.rb`
  - add dispatch, command help, start/JSON parsing, output, and exit mapping.
- `scripts/store-token`
  - become a thin compatibility wrapper around `TokenStore` while retaining
    stdin-only behavior and current status contract.

All new `lib/**/*` files are already covered by the archive package pattern.
Distribution tests must prove they are in both dev and release artifacts.

### Unit and command tests

- `test/token_input_test.rb`
  - exact API/bootstrap shapes, wrong type, blank, CR/LF, NUL, oversized input,
    trailing data, and no secret output.
- `test/token_store_test.rb` or migrated `test/store_token_test.rb`
  - preserve every current script contract;
  - add preflight, require-missing, atomic no-replace race, temp cleanup, and
    `fsync`-unsupported behavior;
  - prove compatibility mode still safely replaces an existing owned regular
    token file;
  - prove preflight never creates the final target.
- `test/bootstrap_response_test.rb`
  - exact success path only, missing/wrong token paths, malformed token,
    additive fields, and redacted inspection.
- `test/onboarding_test.rb`
  - ordering assertions for config -> trust -> preflight -> stdin -> POST ->
    store -> reread -> prime;
  - no stdin read/network on untrusted config or existing target;
  - exactly one POST on every outcome;
  - no retry for timeout, reset, `429`, or `5xx`;
  - storage success/failure milestone reporting;
  - prime failure retains stored token;
  - correct custom mount exchange URI; and
  - no secret in result/error/output/inspection.
- `test/cli_test.rb`
  - syntax/default/explicit start and JSON;
  - stdin-only bootstrap behavior;
  - stable exits/codes;
  - one JSON error object with accurate milestones for every partial failure;
  - trust is never auto-created/replaced;
  - existing target refusal before stdin consumption;
  - human/JSON success contains no token.
- `test/api_contract_test.rb`
  - exercise production `BootstrapResponse` using the sanitized runtime token
    substitution fixture.
- `test/instruction_contract_test.rb` and
  `test/support/instruction_rules.rb`
  - require both adapters to prefer `railspress-agent onboard` and
    `railspress-agent prime --json`;
  - forbid bearer tokens in argv and manual storage as the preferred path.
- `test/archive_test.rb`
  - include all onboarding runtime files in artifact inventory.

### Live engine integration

Replace the internal-only seam in `test/integration/live_engine_flow_test.rb`
with a real stable-CLI flow:

```text
temporary HOME/project/RAILSPRESS.md
  -> CLI config trust
  -> loopback engine server
  -> engine-issued bootstrap token written to a private test pipe/file
  -> CLI onboard (bootstrap on stdin)
  -> CLI prime --json
  -> assert token file mode/content digest and prime capabilities
```

Requirements:

- bind only to `127.0.0.1` on an ephemeral port;
- use the temporary SQLite database/schema already used by the harness;
- never place a token in argv, environment dumps, server logs, test names, or
  failure output;
- suppress/filter Rails request logs containing Authorization;
- communicate the bootstrap value through a private in-memory pipe where
  practical, or a `0600` temporary file in the isolated HOME with guaranteed
  cleanup;
- wait for readiness with unauthenticated `/prime` expecting JSON `401`;
- terminate and reap the server on every outcome;
- assert the engine checkout's Git-visible state is unchanged; and
- retain the fast in-process source contract so ordinary tests do not require a
  live server.

The process-level CLI seam is mandatory. If a Rails/Puma subprocess proves
unstable across supported Ruby/macOS and Linux runners, retain the in-process
ActionDispatch engine contract as additional coverage and run the packaged CLI
against a deterministic loopback fixture server. Do not replace the
process-level CLI seam with dependency injection, add a production-only test
backdoor, or weaken the separate Net::HTTP transport tests.

### Documentation and installed instructions

- `README.md`
  - make `onboard` the preferred bootstrap quick start after manifest/trust.
- `docs/bootstrap.md`
  - replace the multi-command exchange/storage sequence with `onboard` as the
    preferred path;
  - retain protocol detail and a labeled manual fallback;
  - document first-time-only target behavior and partial failures.
- `docs/credentials.md`
  - explain that onboarding owns API-token persistence and `prime` owns reads.
- `docs/project-configuration.md`
  - show config check/trust/onboard ordering.
- `docs/agent-protocol.md`
  - direct agents to stable CLI commands; retain the server contract for
    compatibility reasoning.
- `docs/testing.md` and `docs/releasing.md`
  - require focused onboarding tests and the real cross-repo CLI seam.
- `AGENTS.md` and both adapter skills
  - use `onboard` for bootstrap and `prime --json` for verification;
  - stop teaching agents to hand-roll exchange/storage when the command exists.

Do not update RailsPress Engine-generated instructions until the command is
released and its public installation/version is known. That sequencing matches
the user's decision and prevents engine docs from advertising unavailable CLI
behavior.

## Implementation Phases

### Phase 1: reusable secret/storage boundaries

1. Add `TokenInput` and migrate shape validation tests.
2. Extract `TokenStore` with preflight and atomic no-replace publication.
3. Preserve `scripts/store-token` and `token store` compatibility.
4. Prove all old storage tests and release archive tests pass.

Gate: storage behavior is unchanged for existing users, `require_missing` is
race-safe, and no test can leak token-shaped data.

### Phase 2: exchange parsing and workflow

1. Add `HttpClient#post_json` without retry/redirect behavior.
2. Add `BootstrapResponse` with redacted inspection.
3. Add `Onboarding` with milestone tracking and exact order.
4. Exhaust unit failure matrix with injected dependencies.

Gate: every exchange path performs zero or one POST, and partial failures
produce accurate token-free recovery guidance.

### Phase 3: CLI surface

1. Add command syntax/help/output/status mapping.
2. Add isolated-home subprocess tests.
3. Add artifact inventory/packaged command smoke coverage.

Gate: source and packaged CLI accept bootstrap only on stdin, refuse existing
destinations before reading it, store a returned API key, and call prime.

### Phase 4: real engine seam and docs

1. Convert the optional live engine flow to stable CLI commands.
2. Update canonical docs, AGENTS, and both adapters.
3. Run fast, contract, live, distribution, and public-release dry-build gates.

Gate: the complete temporary flow passes on macOS/Linux CI without real
credentials or checkout mutation.

### Phase 5: release before engine integration

1. Choose and publish a version containing both `prime` and `onboard`;
   recommendation: a new minor version while the product is `0.x` because this
   adds the first public API-facing command contract.
2. Verify GitHub assets, attestation, public installer, clean-home install, and
   packaged live engine flow.
3. Only after publication, hand the exact released command/version contract to
   the engine integration work described by
   `../railspress-engine/railspress/docs/research/railspress-agent-intergration.md`.

## Acceptance Criteria

- [x] `railspress-agent onboard [--start DIR] [--json]` is stable and documented.
- [x] The command requires a validated, already trusted manifest.
- [x] Trust is never created/replaced inside onboarding.
- [x] Bootstrap input comes only from stdin and is validated exactly.
- [x] Existing token destinations are refused before stdin is read or a POST is
  sent.
- [x] Exchange URI derives from trusted `api_base`, including custom mounts.
- [x] The CLI sends at most one exchange POST and never follows redirects or
  retries uncertain outcomes.
- [x] Only `data.api_key.token` is accepted and only the API token is persisted.
- [x] Token persistence is atomic, owner-only, no-replace, and race-safe.
- [x] Stored token is re-read through the same credential boundary used by
  `prime`.
- [x] `/prime` verifies the stored token and compatible API major.
- [x] Prime failure retains the minted stored token for diagnosis.
- [x] Every output/result/error/inspection path is token-free.
- [x] Existing script and `token store` contracts remain compatible.
- [x] Unit, CLI, instruction, artifact, pinned engine, and live stable-CLI tests
  pass.
- [x] Engine docs are not changed to recommend the command until its release is
  publicly verified.

## Scope Boundaries

This plan does not:

- generate or edit `RAILSPRESS.md`;
- create or replace a trust binding;
- accept a direct API key for onboarding;
- replace an existing token file;
- rotate/revoke server API keys;
- retry bootstrap exchange;
- print a token for partial-failure recovery;
- add content publishing commands;
- modify RailsPress Engine UI/docs before the CLI release;
- follow authenticated redirects, allow insecure TLS, or support arbitrary
  external hosts; or
- add third-party runtime dependencies.

## Implementation Decisions

1. Keep onboarding first-time-only; replacement/rotation remains a separate
   explicit administrator workflow.
2. Classify `429` as outcome unknown once the one-time POST begins.
3. Permit preflight to create/secure `$HOME/.railspress/tokens` before stdin is
   read.
4. Use a real temporary Rails/Puma process on loopback for the opt-in engine
   test and a deterministic process-level fixture server in the ordinary suite.
5. Ship `prime` and `onboard` together in the next `0.x` minor release. Version
   bump and publication remain release-operator actions.

## Post-Deploy Monitoring & Validation

- Exercise one newly issued staging bootstrap key through `onboard --json`,
  then run a separate `prime --json` process against the stored credential.
- Search support/client output for `bootstrap_rejected`,
  `exchange_outcome_unknown`, `onboarding_incomplete`, and `token_exists`; no
  bootstrap/API token or Authorization header may appear.
- Healthy signal: exactly one exchange request, owner-only token storage,
  successful v1 prime, and successful returning-session prime.
- Rollback trigger: duplicate exchange attempts, replacement of an existing
  token, secret disclosure, or loss of a valid token after successful storage.
  Roll back the agent release without deleting token or binding files and
  inspect/revoke uncertain server-side keys in RailsPress admin.
- Validation window: release day plus 24 hours. Owner: RailsPress Agent release
  operator.

## Conventions

The plan follows:

- `AGENTS.md` manifest, trust, transient bootstrap, no-token-output,
  no-redirect, and draft-safety rules;
- `docs/bootstrap.md` one-time exchange and partial-failure requirements;
- `docs/credentials.md` API-only persistence and site-scoped storage;
- `docs/project-configuration.md` trust-before-credential behavior;
- `docs/agent-protocol.md` prime verification and response classification;
- standard-library Ruby runtime architecture under `lib/railspress_agent/`;
- Minitest isolated-home and redaction patterns in `test/test_helper.rb`; and
- deterministic release packaging in `lib/railspress_agent/archive.rb`.

## References

- `2026-08-22-feat-cli-prime-command-plan.md`
- `../railspress-engine/railspress/docs/research/railspress-agent-intergration.md`
- `lib/railspress_agent/cli.rb`
- `lib/railspress_agent/error.rb`
- `scripts/lib/project_config.rb`
- `scripts/store-token`
- `docs/bootstrap.md`
- `test/store_token_test.rb`
- `test/api_contract_test.rb`
- `test/fixtures/api/bootstrap_exchange_201.json`
- `test/integration/live_engine_flow_test.rb`
- `../railspress-engine/railspress/app/controllers/railspress/api/v1/agent_key_exchanges_controller.rb`
- `../railspress-engine/railspress/app/models/railspress/agent_bootstrap_key.rb`
- `../railspress-engine/railspress/app/models/railspress/api_key.rb`
- `../railspress-engine/railspress/spec/requests/railspress/api/v1/agent_key_exchanges_spec.rb`
