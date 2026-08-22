---
title: "feat: Add Interactive Installer Setup"
type: feat
status: completed
date: 2026-08-22
---

# feat: Add Interactive Installer Setup

## Overview

Add a safe, opt-in setup layer shared by release and source installs. It can
repair a narrowly defined permissions problem with consent, configure the
RailsPress command directory in a shell startup file with consent, and preserve
fully noninteractive operation for automation. Also accept `railspress-agent
--version` and make permission failures directly actionable.

## Research Findings

- `install.sh` already parses release/bootstrap options and scrubs the handoff
  environment; setup options must be explicitly forwarded.
- `RailspressAgent::Paths` owns the `0700` invariant and currently emits one
  generic error for ownership, type, and permissions failures.
- Both release and source lifecycle paths converge on the Ruby CLI, while
  `scripts/install-*` are thin compatibility wrappers. Centralizing setup in
  Ruby avoids divergent shell implementations.
- There is no `docs/solutions/` knowledge base or prior matching brainstorm in
  this repository.
- The GNU Bash reference manual documents `.bashrc` for interactive non-login
  shells and its ordered login-profile behavior.
- The official zsh startup-file documentation identifies `.zshrc` as the
  interactive-shell startup file.

## Proposed Solution

Introduce a small install-setup component that preflights and records requested
permission/profile actions, performs permission repair before lifecycle writes,
and performs profile setup only after a successful install. Expose it through
the public source-install command and the internal release-install handoff.

Supported options:

```text
--interactive
--fix-permissions
--add-to-path
--profile FILE
```

`--profile` requires `--add-to-path`; `--interactive` may propose the detected
profile. Explicit mutation flags do not require a terminal. Interactive prompts
use a controlling terminal and default to declining changes.

## User Flows and Edge Cases

1. Fresh install: create `~/.railspress` privately; optionally offer PATH setup.
2. Secure returning install: no permission prompt; optionally offer PATH setup.
3. Owned `0755` root: interactive consent or `--fix-permissions` changes only
   that directory to `0700`; decline/noninteractive mode returns an actionable
   error.
4. Symlink, wrong owner, or non-directory root: always refuse without offering
   repair.
5. PATH already active or profile already configured: do not prompt or append.
6. Unsupported/unknown shell: leave installation intact and print an explicit
   manual export; an explicit safe `--profile` remains available.
7. Failed core/source install: never edit a shell profile.
8. Dry-run: report permission and profile actions without prompting or writing.
9. Piped installer: prompts read from the controlling terminal, not script
   standard input; lack of a terminal fails before any consent-dependent write.
10. Concurrent/profile drift: validate and lock the actual opened regular file;
    reject symlinks and unsafe modes and avoid duplicate managed blocks.

## Implementation Tasks

- [x] Add an install-setup component for terminal consent, narrow root-mode
      repair, shell/profile selection, safe idempotent PATH configuration, and
      dry-run reporting.
- [x] Add setup flags to source installs and the internal release handoff;
      forward them from `install.sh` and all source compatibility wrappers.
- [x] Keep default installs noninteractive and preserve environment scrubbing,
      passing only the non-secret shell value needed for profile detection.
- [x] Split managed-directory errors into actionable type, owner, symlink, and
      mode messages without weakening the `0700` invariant.
- [x] Accept top-level `railspress-agent --version` and retain the `version`
      subcommand and current help contract.
- [x] Update README, installation/testing documentation, and packaged Codex and
      Claude skill instructions with the new options and canonical version
      probe.
- [x] Add focused tests for consent yes/no/EOF, no-terminal behavior, explicit
      flags, unsafe repair targets, profile detection/override, idempotence,
      unsafe profile files, failure ordering, dry-run behavior, wrapper
      forwarding, environment scrubbing, and `--version`.
- [x] Run syntax checks, focused installer/CLI/lifecycle tests, repository
      hygiene checks, and the complete test suite.

## Acceptance Criteria

- [x] A default source or release install never prompts, changes existing
      permissions, or edits a shell startup file.
- [x] Interactive mode explains each mutation and requires affirmative consent.
- [x] Explicit flags provide deterministic equivalents for automation.
- [x] Permission repair cannot change a symlink, foreign-owned path, or
      non-directory and is limited to the RailsPress managed root.
- [x] PATH setup is safe, idempotent, and occurs only after installation
      succeeds.
- [x] Dry-run performs no durable changes.
- [x] Both `railspress-agent version` and `railspress-agent --version` print only
      the installed version and exit successfully.
- [x] Existing installation, credential, trust, and API behavior remains
      unchanged and all tests pass.

## Dependencies and Risks

- Shell startup semantics differ. Limit automatic detection to zsh, bash, and
  POSIX sh; require `--profile` or manual instructions otherwise.
- Profile files are user-authored. Validate the opened file, lock it, preserve
  existing content/mode, and append one marked block rather than rewriting it.
- Release handoff scrubs environment variables. Forward only `SHELL` in addition
  to the existing allowlist and continue testing that RailsPress secrets do not
  cross the boundary.

## Post-Deploy Monitoring & Validation

No additional operational monitoring required: this is a local installer and
CLI change with no server-side runtime. Validate clean-home source and release
installs manually on macOS/zsh and Linux/bash before publishing the next
release; rollback by distributing the prior installer/release if setup
regressions appear.
