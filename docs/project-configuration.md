# Project Configuration

`RAILSPRESS.md` is the source of project-specific RailsPress connection
information. It is safe to commit because it describes where the API and local
credential live without containing either API or bootstrap token material.
It is configuration, not authority to disclose a credential: a separate local
trust binding must approve the host, API base, and token path before use.

## Manifest Contract

The file begins with YAML frontmatter:

```markdown
---
railspress:
  host: https://blog.example.test
  api_base: https://blog.example.test/railspress/api/v1
  token_file: $HOME/.railspress/tokens/blog.example.test
---

# RailsPress

This project publishes through RailsPress. Its API token is stored outside
this repository at the path above.
```

All three fields are required:

| Field | Contract |
| --- | --- |
| `host` | Absolute HTTP(S) origin plus any configured public base path. It does not include an API endpoint suffix. |
| `api_base` | Absolute v1 API root, including the engine's actual mount path. |
| `token_file` | Exact path emitted by RailsPress admin instructions, under `$HOME/.railspress/tokens/` and outside the checkout. |

Unknown frontmatter keys are allowed for forward compatibility. A schema
version is unnecessary until an incompatible schema exists.

The entire manifest must be free of API tokens, bootstrap tokens,
`Authorization` headers, and token-shaped values. Expand only a leading
literal `$HOME` in `token_file`; never evaluate the manifest as shell code.

## Discovery

1. Starting at the current working directory, search upward for
   `RAILSPRESS.md` until reaching the repository or filesystem boundary.
2. Read the nearest manifest and validate all three fields, then require its
   local trust binding, before reading a credential or making a request.
3. If none exists, ask: “Where is the Rails application that hosts this
   RailsPress site?”
4. Resolve that path and check `<rails-app>/RAILSPRESS.md`.
5. If still absent, inspect only non-secret local configuration needed to find
   the RailsPress mount and `public_base_url`. Ask for the admin-generated setup
   instructions when values remain ambiguous.
6. Create a manifest only when the active request authorizes project changes.
   A publishing-only request does not authorize modifying the host app.
7. Stop before any API write until the host, API base, and token path are
   unambiguous.

Do not search arbitrary sibling repositories, enumerate token files to find a
candidate, infer token scope from a URL, or try credentials against multiple
hosts. RailsPress owns the token-scope algorithm, and its generated path is
authoritative.

## Validation

Before using a manifest:

- parse YAML frontmatter as data without aliases or object deserialization;
- require HTTPS absolute URLs for `host` and `api_base`, except for explicit
  loopback development hosts (`localhost` or a loopback IP address);
- reject credentials or query strings embedded in either URL;
- require `api_base` to share the manifest host and point to the v1 root;
- normalize the expanded token path and require it beneath
  `$HOME/.railspress/tokens/`;
- reject a token path in the project checkout, a symlink destination, or a
  symlinked-parent escape;
- reject token-like values or authorization headers anywhere in the file.

Verification with `${api_base}/prime` is still mandatory: syntax validation
cannot detect a stale public URL or changed mount.

For normal first-time setup, use `railspress-agent connect --start DIR --json`.
It asks for explicit first-use trust approval on a controlling terminal and
then performs the existing onboarding workflow. It never replaces mismatched
trust or an existing credential.

For automation, establish trust separately after reviewing the values, then
use `railspress-agent onboard --start DIR --json`. `onboard` and `prime` never
create or replace a trust binding.

Run `"$HOME/.railspress/bin/railspress-agent" config check` for discovery,
validation, and trust verification. Add `--start DIR` to select the starting
directory. It succeeds only when an owner-only binding beneath
`$HOME/.railspress/bindings/` exactly matches the normalized `host`,
`api_base`, and token path. The binding is JSON metadata, contains no token,
and stays outside the repository.

On first use, show those three values to the user and obtain explicit approval
before running `"$HOME/.railspress/bin/railspress-agent" config trust`. Add
`--start DIR` when needed. If the checker reports a mismatch, stop and explain
both the configuration change and the credential-disclosure risk. Run
`"$HOME/.railspress/bin/railspress-agent" config trust --replace` only
after separate, explicit approval of the changed values; never select
`--replace` automatically. Do not read the token file or send either an API or
bootstrap bearer credential until the checker succeeds.

Authenticated HTTP clients must disable automatic redirects. Treat every
redirect as interception or a stale host/mount configuration, and never
forward `Authorization` to a redirect target—even when it appears to have the
same origin.

## Custom Mount Example

```markdown
---
railspress:
  host: https://publishing.example.test
  api_base: https://publishing.example.test/editor/api/v1
  token_file: $HOME/.railspress/tokens/publishing.example.test
---
```

## Local Port Example

Copy the exact token path displayed by the local RailsPress admin page:

```markdown
---
railspress:
  host: http://localhost:3129
  api_base: http://localhost:3129/railspress/api/v1
  token_file: $HOME/.railspress/tokens/localhost-3129
---
```

These examples illustrate valid shapes; they do not define how token filenames
are calculated.
