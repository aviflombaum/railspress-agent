---
date: 2026-08-22
topic: installer-consent-and-shell-setup
---

# Installer Consent and Shell Setup

## What We're Building

RailsPress source and release installations will share an opt-in setup
experience. Interactive mode may ask to tighten an existing, current-user-owned
`~/.railspress` directory to mode `0700` and may offer to add
`$HOME/.railspress/bin` to the user's shell startup file. Noninteractive mode
will retain today's conservative behavior and print actionable instructions.

The installed CLI will also accept the conventional `--version` spelling, while
retaining the `version` subcommand used by skills and documentation.

## Why This Approach

An explicit `--interactive` mode keeps `curl | sh`, CI, and scripted installs
deterministic. Explicit `--fix-permissions` and `--add-to-path` flags provide the
same operations without prompts. Centralizing the setup behavior in the Ruby
CLI lets release installs and source wrappers use the same validation and
consent rules.

## Key Decisions

- Default installs remain noninteractive and never edit shell startup files.
- Questions use the controlling terminal so a reviewed `curl | sh` pipeline can
  still receive user input.
- EOF, an unavailable terminal, or any response other than `y`/`yes` declines a
  proposed mutation.
- Automatic permission repair is limited to a non-symlink directory owned by
  the current user. Ownership, type, and symlink failures remain hard errors.
- Shell setup initially supports zsh, bash, and POSIX sh startup files, with an
  explicit profile override for custom layouts.
- Profile writes are owner-scoped, non-symlink, non-group/world-writable,
  locked, append-only, and idempotent.
- Dry-run reports proposed setup changes without prompting or writing.
- Skills verify CLI access with `railspress-agent version`; `--version` is a
  compatibility alias for people and generic tooling.

## Open Questions

None. Unsupported shells will receive a precise manual command and can use an
explicit profile path rather than guessing shell-specific syntax.

## Next Steps

Implement and test the plan in
`docs/plans/2026-08-22-feat-interactive-installer-setup-plan.md`.
