---
status: complete
priority: p2
issue_id: "003"
tags: [installer, cli, security, developer-experience]
dependencies: []
---

# Add Interactive Installer Setup

## Problem Statement

Source and release installs correctly refuse an existing RailsPress directory
with unsafe permissions, but the error is not actionable and there is no
consent-driven repair path. The installer also reports a missing PATH entry
without offering an opt-in, safe profile update. Finally, the installed CLI
supports `version` but not the conventional `--version` spelling.

## Findings

- `RailspressAgent::Paths` enforces the correct `0700` invariant but combines
  ownership, type, and mode failures into one message.
- Release and source installs converge through the Ruby CLI, making it the right
  place for shared setup behavior.
- Installer standard input may contain the piped script, so prompts must use a
  controlling terminal.
- Bash and zsh load different interactive startup files; automatic support
  should stay narrow and allow an explicit profile override.

## Proposed Solutions

### Option 1: Print Commands Only

**Approach:** Improve errors and keep all fixes manual.

**Pros:** Smallest change and lowest mutation risk.

**Cons:** Does not provide the requested guided setup.

**Effort:** Low

**Risk:** Low

### Option 2: Shared Opt-In Setup Component

**Approach:** Add interactive and explicit setup options to the shared Ruby CLI,
forwarded by release and source installers.

**Pros:** Consistent behavior, testable safety rules, automation remains stable.

**Cons:** Requires careful terminal and profile-file handling.

**Effort:** Medium

**Risk:** Medium

### Option 3: Shell-Only Bootstrap Prompts

**Approach:** Implement prompts only in `install.sh`.

**Pros:** Keeps the packaged CLI smaller.

**Cons:** Source installs diverge and security logic is duplicated.

**Effort:** Medium

**Risk:** Medium

## Recommended Action

Implement Option 2 following the approved plan in
`docs/plans/2026-08-22-feat-interactive-installer-setup-plan.md`.

## Technical Details

Affected components include `install.sh`, `RailspressAgent::CLI`,
`RailspressAgent::Paths`, source wrapper scripts, packaged adapter skills,
documentation, and installer/CLI tests. No database or remote API changes.

## Resources

- `docs/brainstorms/2026-08-22-installer-consent-and-shell-setup-brainstorm.md`
- `docs/plans/2026-08-22-feat-interactive-installer-setup-plan.md`
- https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
- https://zsh.sourceforge.io/Intro/intro_3.html

## Acceptance Criteria

- [x] Default installs remain noninteractive and non-mutating outside managed
      install paths.
- [x] Interactive and explicit permission/profile setup paths are safe and
      tested.
- [x] Source and release install entry points share the behavior.
- [x] Permission errors are actionable without weakening validation.
- [x] `version` and `--version` both work.
- [x] Documentation and packaged skills are current.
- [x] Focused and full test suites pass.

## Work Log

### 2026-08-22 - Planning and Research

**By:** Codex

**Actions:**
- Reproduced the existing permission and private-release failures.
- Added and tested the local release-directory override.
- Researched CLI, lifecycle, path, wrapper, and archive patterns.
- Reviewed official Bash and zsh startup-file documentation.
- Captured the approved design and implementation plan.

**Learnings:**
- A shared Ruby component avoids diverging source and release safety behavior.
- Prompt input must not depend on standard input in a piped installer.

### 2026-08-22 - Implementation Complete

**By:** Codex

**Actions:**
- Implemented shared consent, permission repair, and shell profile setup.
- Forwarded setup options through local, source, and release installers.
- Added the CLI version alias and actionable path errors.
- Updated packaged skills and public documentation.
- Hardened local release copying against path-swap races.
- Ran syntax checks, focused tests, the complete suite, and an isolated
  real-release smoke install.

**Learnings:**
- Descriptor-based validation is necessary for both profile writes and local
  release copies to keep pathname races outside the trust boundary.
- The local `mise` shim depends on the developer HOME; isolated smoke tests must
  use the resolved Ruby binary rather than the shim.

## Notes

Do not commit, push, or create a pull request unless separately requested.
