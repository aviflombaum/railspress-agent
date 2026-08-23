---
title: "feat: add a trusted RailsPress prime CLI command"
type: feat
status: completed
date: 2026-08-22
source_audit: ../railspress-engine/railspress/docs/research/railspress-agent-intergration.md
engine_version: 1.4.5
engine_commit: fb637571bd3a17d937c229d4ffa6fe752b92cc98
---

# Add a Trusted RailsPress `prime` CLI Command

## Goal

Add a stable, manifest-aware command that securely loads the project's stored
API key, calls the engine's authenticated `/prime` endpoint, validates the v1
contract, and returns machine-readable capability data:

```text
railspress-agent prime [--start DIR] [--json]
```

This is the first network-facing command in RailsPress Agent. It establishes
the credential-reading, authenticated HTTP, response-classification, and API
compatibility boundaries that later publishing commands and `onboard` will
reuse.

## Benefits

- Agents no longer need to compose a security-sensitive authenticated `curl`
  request merely to discover server capabilities.
- The CLI, rather than duplicated skill prose, enforces trust-before-token,
  HTTPS/loopback rules, redirect refusal, response limits, and API-major checks.
- The command creates one testable source of truth for classifying invalid
  credentials, stale mounts, browser-auth interception, malformed JSON, and
  incompatible API versions.
- Future post, import, media, and taxonomy commands can consume one validated
  `PrimeResponse` rather than rebuilding endpoint and capability logic.
- Engine documentation can recommend a real CLI verification step without
  implying that the current lifecycle-only CLI already calls the API.

## Current State and Gaps

The current public CLI in `lib/railspress_agent/cli.rb` supports lifecycle,
configuration/trust, token storage, and local doctor commands. It has no
authenticated API transport.

Relevant existing boundaries:

- `scripts/lib/project_config.rb` discovers and validates `RAILSPRESS.md` and
  checks the local trust binding.
- `scripts/store-token` securely writes an API key but there is no corresponding
  executable credential reader.
- `test/api_contract_test.rb` contains useful prototype logic for required
  `/prime` paths, minimal-v1 fallback, endpoint resolution, and error
  classification, but that logic does not ship in production.
- `test/fixtures/api/prime_current.json` and
  `test/fixtures/api/prime_minimal_v1.json` already model current and additive
  compatibility cases.
- `docs/agent-protocol.md` requires `/prime` before writes but leaves the HTTP
  operation to the installed agent.
- `test/integration/live_engine_flow_test.rb` calls `/prime` through an
  in-process Rails integration session rather than the stable CLI.

The source engine contract is defined by:

- `../railspress-engine/railspress/app/controllers/railspress/api/v1/prime_controller.rb`;
- `../railspress-engine/railspress/app/controllers/railspress/api/v1/base_controller.rb`;
- `../railspress-engine/railspress/spec/requests/railspress/api/v1/prime_spec.rb`;
- `../railspress-engine/railspress/docs/api/prime.md`; and
- `../railspress-engine/railspress/docs/api/errors.md`.

## Command Contract

### Syntax

```text
railspress-agent prime [--start DIR] [--json]
```

- `--start DIR` uses the same upward manifest discovery semantics as
  `config check`; default is the current directory.
- `--json` emits a stable CLI envelope containing the validated server data and
  resolved endpoint URLs.
- The default output is a concise human summary containing no bearer token and
  no authorization header.
- The command accepts no token option, token argument, token environment
  fallback, arbitrary URL, redirect flag, or insecure-TLS flag.

### Preconditions

The command must complete these steps before reading a credential:

1. Validate and discover the nearest `RAILSPRESS.md`.
2. Require `RailsPressProjectConfig.check_trust` to return `status: "ok"`.
3. Use only the trusted context's canonical `api_base` and token path.
4. Refuse missing, mismatched, invalid, unsafe, or untrusted configuration with
   the existing project-config exit status and safe JSON/error details.

`prime` never creates or replaces a trust binding. The user or calling agent
must separately review values and run `config trust`. It must never imply
approval or invoke `config trust --replace`.

### Credential-read contract

Add a production credential reader for the canonical token path. It must:

- validate every existing managed parent beneath `$HOME/.railspress` as a
  current-user-owned, non-symlink directory with owner-only permissions;
- require a current-user-owned regular non-symlink token file with mode `0600`
  and exactly one hard link;
- open without following a final symlink where the platform supports
  `O_NOFOLLOW`, then compare `lstat` and `fstat` device/inode values to close
  the check/open race on all supported platforms;
- read at most 4,097 bytes and require exactly one non-empty line;
- require the complete API token shape already enforced by `scripts/store-token`;
- reject bootstrap tokens, CR/LF trailing data, NUL bytes, and oversized input;
- return the token only to the in-process API client; and
- never include the token or an inspected token string in an exception,
  stdout, stderr, JSON, or test failure.

Do not source the file and do not copy the token into `ENV`.

### Request contract

Build the prime URI by appending `/prime` to the validated canonical
`api_base`, not from a hard-coded engine mount and not from an unauthenticated
server response.

Send exactly one request:

```text
GET ${api_base}/prime
Accept: application/json
Authorization: Bearer <stored API token>
User-Agent: railspress-agent/<version>
```

Transport requirements:

- use Ruby standard-library `Net::HTTP` and OpenSSL;
- require HTTPS except for the literal loopback cases already accepted by the
  manifest validator;
- use normal certificate and hostname verification with no disable switch;
- set bounded open and read timeouts, initially 10 and 30 seconds;
- do not use proxy environment variables for authenticated requests in the
  first release; proxy support requires a separate credential-forwarding
  threat-model review;
- never follow `301`, `302`, `303`, `307`, or `308`, including same-origin
  redirects;
- do not retry automatically; and
- cap the response body at 1 MiB, rejecting a larger declared or streamed body.

The engine updates API-key `last_used_at` and `last_used_ip` during
authentication (`ApiKey.authenticate` calls `touch_usage!`). Documentation
must therefore call `prime` non-mutating for local files/content, but not claim
that it causes no server-side metadata update.

### Response contract

Success requires:

- HTTP `200`;
- a JSON media type (`application/json` or an `application/*+json` subtype);
- a JSON object with a `data` object;
- `data.version == "v1"`;
- the current minimum-v1 paths already represented by
  `test/api_contract_test.rb`: defaults/post status, post-create capability,
  and prime/posts endpoints; and
- endpoint values that can be resolved safely against the manifest host
  without changing origin.

Required values are type-checked, not merely present:

- `data.defaults.post_status` is a non-empty string;
- `data.capabilities.posts.create` is exactly `true` or `false`; and
- baseline endpoint values are non-empty strings.

`posts.create: false` is a compatible v1 response whose post-create operation
is unavailable; it is not an incompatible API. Future write commands must
refuse the operation. A missing or wrongly typed `posts.create` field is an
incompatible baseline response.

Unknown fields are preserved. Missing additive capability groups are normalized
to unavailable defaults in the internal `PrimeResponse`, matching the current
minimal-v1 fixture. Absence of an optional feature must not make baseline post
operations incompatible.

Safety defaults when older v1 responses omit newer fields:

- publishing is still treated as explicit-only;
- optional media, import, and taxonomy capabilities are false/unavailable;
- no endpoint is invented except the baseline prime URI used for this request;
  and
- future commands must refuse an operation whose capability or endpoint is
  absent.

Endpoint normalization must reject:

- userinfo, query, or fragment components;
- protocol-relative values such as `//other.example/path`;
- absolute values on a different origin;
- non-HTTP(S) schemes; and
- malformed URL/path values.

Return both the original additive server data and a separate
`resolved_endpoints` map. Do not rewrite the original response in a way that
would hide compatibility drift.

### Output contract

Default human output should be deterministic and compact, for example:

```text
RailsPress API v1
Host: https://blog.example.test
Key: active (Agent fixture)
Default post status: draft
Publishing requires explicit status: yes
Posts: create, read, update, delete
Optional capabilities: imports, inline images, categories, tags
```

Omit a line when the corresponding optional field is absent. In particular,
the accepted minimal-v1 response has no `data.key`, so output must not infer a
key name or status merely because authentication succeeded. Never print the
token, authorization header, complete raw response on failure, or token-file
contents.

`--json` should emit one compact object:

```json
{
  "status": "ok",
  "manifest_path": "/project/RAILSPRESS.md",
  "host": "https://blog.example.test",
  "api_base": "https://blog.example.test/railspress/api/v1",
  "data": {"version": "v1"},
  "resolved_endpoints": {
    "prime": "https://blog.example.test/railspress/api/v1/prime"
  }
}
```

The shown `data` is abbreviated; the implementation preserves all validated
server fields. Local token path and binding path are not needed in successful
prime output. Error JSON should have `status`, a stable `code`, and safe
diagnostic text, never an arbitrary response body. In `--json` mode, success or
failure emits exactly one JSON object on stdout. Expected command failures do
not also emit the global human error prefix on stderr. Typed errors carry only
safe structured details; they must never retain a response body or bearer
token.

### Failure classification and exit statuses

Preserve existing project-config statuses when a request never starts. Add
stable API-facing categories:

| Exit | Code | Meaning |
| --- | --- | --- |
| `2` | `invalid_credential` or `invalid_response` | Unsafe token file, malformed token, invalid JSON/body, or malformed v1 payload |
| `3` | existing config/path status | Manifest/token path not found or unsafe |
| `5` | existing `untrusted` status | Missing trust binding |
| `8` | `api_error` | JSON API `401`, `404`, `422`, `429`, or `5xx` response |
| `9` | `incompatible_api` | Valid JSON reports a non-v1 major or loses a required baseline field |
| `12` | `network_error` | DNS, connection, TLS, timeout, or response-size failure |
| `64` | `usage` | Invalid CLI syntax |

Exit `6` remains owned by the existing project-config `trust_mismatch` result.
It must not be reused for network failures. Stable JSON `code` values provide
the finer classification within each exit category.

Specific diagnostics:

- JSON `401`: credential missing/invalid/expired/revoked; stop.
- JSON `404`: API disabled or manifest mount wrong.
- HTML `200`, redirect, or login page: browser authentication/mount
  interception; do not disclose the response body.
- JSON `422`: server contract/payload issue, not a reason to rotate a token.
- `429` or `5xx`: report without automatic retry.
- incompatible major: stop before any later API operation.

## Architecture

### 1. Promote project configuration into the runtime library

Move the implementation from `scripts/lib/project_config.rb` to
`lib/railspress_agent/project_config.rb` under the `RailspressAgent` namespace,
or add a namespaced runtime facade that owns it. Keep
`scripts/lib/project_config.rb`, `scripts/check-project-config`, and
`scripts/trust-project-config` as thin compatibility wrappers with unchanged
JSON payloads and exit statuses.

This avoids production API classes depending conceptually on a repository
script path while preserving the released wrapper interface.

### 2. Add `RailspressAgent::CredentialReader`

Suggested public interface:

```ruby
CredentialReader.new(context:, uid: Process.uid).read
```

It owns only safe stored-token validation/read behavior. It does not discover
configuration, make requests, modify permissions, or write tokens.

### 3. Add `RailspressAgent::HttpClient`

Suggested interface:

```ruby
http.get_json(uri, bearer_token: token)
http.post_json(uri, bearer_token: token)
```

The client owns authenticated transport invariants, response size/timeouts,
media-type parsing, and redirect refusal. It must accept an injected transport
or request adapter in tests so error cases do not require production network
access. It must not contain RailsPress domain validation.

`post_json` is included now only if it can share the exact safe transport
boundary without adding onboarding behavior; otherwise add it in the dependent
onboard plan.

### 4. Add `RailspressAgent::PrimeResponse`

Suggested responsibilities:

- validate minimum v1 fields;
- preserve additive fields;
- normalize optional capability fallbacks;
- resolve and validate endpoint paths against the trusted host; and
- build secret-free human and JSON representations.

Move the production-worthy logic currently embedded in
`test/api_contract_test.rb` into this class, then make those tests exercise the
shipping class rather than duplicate it.

### 5. Add `RailspressAgent::PrimeClient`

Suggested interface:

```ruby
PrimeClient.new(context:, credential_reader:, http:).call
PrimeClient.new(context:, http:).call_with_token(token)
```

The second form exists for `onboard`: it verifies a freshly exchanged token
without reading a file. Neither form owns CLI formatting.

### 6. Keep `CLI` as orchestration

`lib/railspress_agent/cli.rb` should parse options, obtain a trusted context,
call `PrimeClient`, select human/JSON presentation, and translate typed errors
to stable exits. Do not place Net::HTTP, file-security, or response-schema logic
inside the command method.

Add one command presenter boundary that knows whether `--json` was selected. It
catches typed command errors before the existing global rescue and emits either
one human diagnostic on stderr or one structured JSON object on stdout, then
returns the same stable exit status. Keep the global rescue behavior for legacy
commands unchanged.

## File-by-File Plan

### Runtime

- `lib/railspress_agent.rb`
  - require the project-config, credential-reader, HTTP, prime-response, and
    prime-client classes before CLI.
- `lib/railspress_agent/project_config.rb`
  - own the promoted validation/trust implementation or namespaced facade.
- `lib/railspress_agent/credential_reader.rb`
  - implement safe, bounded, race-aware API-token reads.
- `lib/railspress_agent/http_client.rb`
  - implement the no-redirect, bounded authenticated transport.
- `lib/railspress_agent/prime_response.rb`
  - implement v1 schema, compatibility fallback, and endpoint validation.
- `lib/railspress_agent/prime_client.rb`
  - compose trusted context, credential read, request, and response validation.
- `lib/railspress_agent/error.rb`
  - add typed credential, API-response, and incompatible-API errors without
    changing existing error behavior.
- `lib/railspress_agent/cli.rb`
  - add dispatch, option parsing, output, error mapping, and command help.
- `scripts/lib/project_config.rb` and existing wrapper scripts
  - delegate to the runtime library and preserve their compatibility contract.

The archive already packages `lib/**/*` and `scripts/lib/**/*` through
`Archive::PACKAGE_PATTERNS`; no broadening should be necessary. Add assertions
that every new runtime file is present in built release artifacts.

### Tests

- `test/credential_reader_test.rb`
  - valid exact-mode token;
  - missing file;
  - symlink file/parent;
  - foreign owner where test platform permits;
  - group/world permissions;
  - multiple hard links;
  - malformed/bootstrap/multiline/NUL/oversized values;
  - lstat/open race simulation; and
  - no secret output on every error.
- `test/http_client_test.rb`
  - success, DNS/connect/TLS/timeout classification;
  - bounded body with and without Content-Length;
  - JSON and `+json` media types;
  - HTML interception;
  - every redirect status refused after exactly one request;
  - no automatic retry; and
  - token absent from errors and captured output.
- `test/prime_response_test.rb`
  - current and minimal v1 fixtures;
  - additive fields preserved;
  - optional fallbacks conservative;
  - each required field removed in turn;
  - wrong types for defaults, capabilities, and endpoints;
  - `posts.create: false` accepted but exposed as unavailable;
  - absent key metadata omitted from human and JSON summaries;
  - v2 rejected;
  - relative/custom-mount endpoint resolution;
  - cross-origin/protocol-relative/query/fragment endpoints rejected.
- `test/prime_client_test.rb`
  - trust is checked before token read;
  - request URI derives from canonical `api_base`;
  - correct bearer method/header without logging it;
  - response classifications map to typed failures.
- `test/cli_test.rb`
  - syntax/default start/explicit start;
  - human and JSON output;
  - usage errors;
  - no trust auto-creation;
  - no credential read on invalid/untrusted config;
  - stable status/code mapping; and
  - exactly one JSON object and no duplicate human stderr for every JSON-mode
    failure category;
  - output redaction.
- `test/api_contract_test.rb`
  - replace duplicate parser helpers with assertions against
    `PrimeResponse` while retaining fixture-level compatibility coverage.
- `test/archive_test.rb`
  - assert new runtime files appear in the deterministic artifact.
- `test/integration/live_engine_flow_test.rb`
  - later invoke the stable `prime --json` command against a loopback engine
    server after onboarding, rather than parsing `/prime` only inside the Rails
    process.

Use an injected fake transport for unit tests. Add a small loopback HTTP server
using Ruby standard-library primitives for transport integration cases; do not
add WebMock, VCR, or production HTTP dependencies merely for this command.

### Documentation and installed instructions

- `README.md`
  - add `railspress-agent prime --json` to Quick Start after trust/token setup.
- `docs/agent-protocol.md`
  - make the CLI command the preferred `/prime` path and retain manual HTTP as
    protocol explanation, not the default agent action.
- `docs/credentials.md`
  - replace shell token loading in the preferred path with CLI-owned reading.
- `docs/api-compatibility.md`
  - record that compatibility parsing now ships in `PrimeResponse`.
- `docs/testing.md`
  - document focused and live command tests.
- `AGENTS.md` and both adapter `SKILL.md` files
  - tell agents to invoke `railspress-agent prime --json` after config trust and
    before writes; prohibit duplicating the call with `curl` when the CLI is
    available.
- `test/support/instruction_rules.rb`
  - require the stable prime command semantically in both adapters.

Engine documentation/UI changes remain out of scope for this repository plan
and should wait until this command is released, as recommended by the source
audit.

## Implementation Phases

### Phase 1: extract stable local boundaries

1. Promote/facade project configuration under `lib/` without behavior changes.
2. Add typed errors and `CredentialReader`.
3. Run all existing project configuration, trust, token, lifecycle, and
   distribution tests to prove compatibility.

Gate: existing commands and wrappers are byte/output compatible where their
contract requires it, and credential failures cannot emit a token.

### Phase 2: add authenticated transport and response model

1. Add `HttpClient` with redirect refusal, limits, timeouts, and safe errors.
2. Add `PrimeResponse` using the current fixtures.
3. Add `PrimeClient` and injected test doubles.

Gate: current/minimal v1 pass, v2 and hostile endpoints fail, and no test uses
production network access.

### Phase 3: expose the command

1. Add CLI syntax, help, human output, JSON envelope, and exit mapping.
2. Add CLI subprocess tests in isolated homes.
3. Add release archive inventory assertions.

Gate: a source and packaged CLI can call a loopback `/prime`; redirects,
interception, untrusted manifests, and unsafe credentials all fail without
secret output.

### Phase 4: update guidance and integration seam

1. Update canonical docs, AGENTS, and both adapters.
2. Require semantic adapter parity.
3. Update the live engine flow alongside the dependent onboard implementation
   so one real CLI process performs onboarding and prime.

Gate: `bundle exec rake test:all` passes, the pinned engine contract passes,
and the release artifact contains and executes the new command.

## Acceptance Criteria

- [x] `railspress-agent prime [--start DIR] [--json]` is documented and stable.
- [x] Trust succeeds before any token-file read or network request.
- [x] Tokens are read only from the trusted manifest path and never from ENV or
  argv.
- [x] Token ownership, type, mode, hard-link, size, and shape checks are
  executable rather than prose-only.
- [x] Authenticated redirects are refused and never receive a forwarded header.
- [x] TLS verification, loopback HTTP exception, timeouts, and 1 MiB response
  limits are covered.
- [x] Current and minimal v1 responses pass; incompatible majors and missing
  baseline fields fail.
- [x] Unknown additive fields survive JSON output.
- [x] Resolved endpoints cannot change origin.
- [x] Human/JSON errors distinguish auth, mount, interception, validation,
  network, and compatibility failures without echoing response bodies.
- [x] Existing script compatibility entrypoints remain functional.
- [x] New runtime files are in deterministic release assets.
- [x] Unit, CLI, distribution, instruction, pinned source, and live engine
  tests pass.

## Scope Boundaries

This plan does not:

- create or replace project trust;
- install RailsPress Agent or adapters;
- exchange bootstrap credentials;
- store, rotate, or revoke API keys;
- create/update/publish/delete content;
- follow authenticated redirects;
- add arbitrary URL or insecure-TLS flags;
- add proxy support;
- add third-party runtime dependencies; or
- change RailsPress Engine UI or documentation.

## Implementation Decisions

1. Require exact token-file mode `0600` to match the writer contract.
2. Use a 1 MiB streamed and declared response ceiling.
3. Use exits `8`/`9`/`12`; exit `12` avoids the existing trust-mismatch status
   `6`.
4. Keep human output concise; `--json` is the complete agent/machine interface.

## Post-Deploy Monitoring & Validation

- Run `railspress-agent prime --json` against one trusted staging manifest and
  one custom-mount manifest immediately after installation.
- Search client/support reports for `network_error`, `api_interception`,
  `incompatible_api`, and `trust_mismatch`; no bearer value or Authorization
  header may appear in diagnostics.
- Healthy signal: exit `0`, API `v1`, expected resolved endpoints, and an updated
  server-side API-key `last_used_at`.
- Rollback trigger: credential disclosure, authenticated redirect forwarding,
  widespread false incompatibility, or failure of returning-session token
  reads. Roll back the agent release while preserving token and binding files.
- Validation window: release day plus 24 hours. Owner: RailsPress Agent release
  operator.

## Conventions

The plan follows:

- `AGENTS.md` trust, credential, redirect, draft, and `/prime` rules;
- `docs/project-configuration.md` manifest discovery/validation;
- `docs/credentials.md` stored-token contract;
- `docs/agent-protocol.md` v1 and capability behavior;
- existing standard-library Ruby architecture under `lib/railspress_agent/`;
- existing isolated-home, runtime-token, and redaction helpers in
  `test/test_helper.rb`; and
- the deterministic release package contract in
  `lib/railspress_agent/archive.rb`.

## References

- `../railspress-engine/railspress/docs/research/railspress-agent-intergration.md`
- `lib/railspress_agent/cli.rb`
- `lib/railspress_agent/error.rb`
- `lib/railspress_agent/release_client.rb`
- `scripts/lib/project_config.rb`
- `scripts/store-token`
- `test/api_contract_test.rb`
- `test/fixtures/api/prime_current.json`
- `test/fixtures/api/prime_minimal_v1.json`
- `test/integration/live_engine_flow_test.rb`
- `../railspress-engine/railspress/app/controllers/railspress/api/v1/prime_controller.rb`
- `../railspress-engine/railspress/app/controllers/railspress/api/v1/base_controller.rb`
- `../railspress-engine/railspress/app/models/railspress/api_key.rb`
- `../railspress-engine/railspress/spec/requests/railspress/api/v1/prime_spec.rb`
