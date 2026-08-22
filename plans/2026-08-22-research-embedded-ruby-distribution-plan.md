---
title: "research: evaluate self-contained Ruby distribution"
type: research
status: deferred
date: 2026-08-22
depends_on:
  - 2026-08-22-test-public-distribution-contracts-plan.md
---

# Evaluate Self-Contained Ruby Distribution

## Goal

After the baseline public installer and lifecycle are complete, determine
whether RailsPress Agent should keep requiring system Ruby, ship an embedded
Ruby runtime, compile/package the Ruby application, or replace the runtime CLI
with a native implementation.

This plan deliberately does not select or research a package today. Tool
maintenance, supported Ruby versions, platform coverage, and security posture
must be checked at execution time. The stable command, archive, installation,
update, rollback, and provenance contracts should exist before runtime
packaging changes are evaluated.

## Entry Criteria

- Plans 1–7 in the public distribution rollout are complete.
- The Ruby 3.3+ release artifact installs and passes lifecycle tests on macOS and Linux.
- Runtime code has no Bundler dependency and its standard-library/native needs are inventoried.
- Artifact size, startup time, install failures, and support burden have baseline measurements.
- The final public repository, supported OS/architecture matrix, and signing/provenance channel are known.

## Research Questions

### Runtime inventory

- Which Ruby features and standard libraries are actually used: YAML/Psych,
  JSON, URI, IPAddr, Digest, OpenSSL, filesystem modes/links/locks, subprocesses?
- Does any command require a native extension now or in the likely roadmap?
- Can code remain unchanged under each candidate, or does it require restricted
  syntax/runtime APIs?
- What is the minimum Ruby security patch level rather than only minor version?

### Target matrix

- macOS arm64 and x86_64.
- Linux glibc x86_64 and arm64.
- Whether Linux musl is required.
- Minimum macOS and glibc versions.
- Rosetta behavior, macOS quarantine, code signing, and notarization.
- Windows/WSL remains out of scope unless separately approved.

### Candidate categories

Research current maintained options in each category without assuming one wins:

- embedded/prebuilt relocatable Ruby runtime plus application tree;
- Ruby application packager or single-executable compiler;
- container-like filesystem/application packager;
- mruby or another reduced Ruby runtime, including compatibility cost;
- native rewrite of only the lifecycle/security CLI in Go, Rust, or another
  suitable implementation while keeping skill/docs content unchanged;
- platform package managers delivering Ruby as a dependency;
- retaining system Ruby with improved prerequisite installation guidance.

At execution time, identify concrete current projects, perform primary-source
deprecation/maintenance checks, and exclude abandoned or security-lagging options.

## Evaluation Matrix

Score every viable candidate on:

- supported Ruby language/stdlib behavior and required code changes;
- target OS/architecture coverage and cross-build reproducibility;
- release cadence, maintainer activity, Ruby/CVE patch lag, and ownership of updates;
- output model: one file, app bundle, or runtime tree;
- compressed/installed size and cold/warm startup time;
- native extension, TLS/CA store, filesystem, encoding, and process behavior;
- deterministic build support, SBOM, license obligations, and dependency inventory;
- signing, notarization, quarantine, and GitHub attestation integration;
- updater impact: asset naming, OS/arch detection, fallback, rollback, and delta/full downloads;
- debugging/crash reporting and contributor build complexity;
- long-term maintenance cost versus the real frequency of missing-Ruby installs.

Use a weighted matrix with weights agreed before prototypes are measured.

## Prototype Requirements

For each candidate that passes paper review:

1. Build on a clean, pinned CI environment from a reviewed commit.
2. Produce artifacts for every claimed target rather than extrapolating.
3. Run `version`, `doctor`, config check/trust, stdin-only token storage,
   adapter install, update simulation, offline rollback, and uninstall tests.
4. Run existing secret, path, symlink, ownership, permission, concurrency, and
   hostile-archive tests unchanged where possible.
5. Measure compressed size, installed size, cold/warm startup, and build time.
6. Generate dependency/license/SBOM output and scan for known vulnerabilities.
7. Sign/attest the artifact through the same release pipeline.
8. Verify fallback to the last Ruby-required release remains possible.

## Decision Outcomes

Produce an ADR selecting one of:

1. keep system Ruby and improve prerequisite guidance;
2. bundle a relocatable Ruby runtime with the existing application;
3. package/compile the Ruby application into platform artifacts;
4. rewrite the small runtime CLI natively while retaining the public contracts;
5. defer the change until missing Ruby is demonstrated to be a material problem.

The ADR must name rejected alternatives and evidence, not merely preference.

## Acceptance Criteria

- [ ] Current primary documentation, releases, maintenance, and deprecation status are checked for every candidate.
- [ ] Exact runtime/stdlib/native requirements are documented.
- [ ] Target OS/architecture and minimum-version support are explicit.
- [ ] At least two viable approaches are prototyped, unless paper review proves only one viable option.
- [ ] Security patch/CVE ownership and release-lag risk are quantified.
- [ ] Size, startup, build reproducibility, signing, and lifecycle behavior are measured.
- [ ] Existing trust/token/install security contracts pass or every required divergence is reviewed.
- [ ] Licensing and redistribution obligations are documented.
- [ ] The chosen design has an updater, rollback, SBOM, signing, and emergency security-update story.
- [ ] The ADR includes a recommendation, migration sequence, fallback, and explicit no-change option.
- [ ] No embedded runtime ships solely because a packaging tool exists.

## Risks

- Shipping a runtime transfers responsibility for Ruby security updates from the
  user's package manager to RailsPress.
- “Single executable” tools may still unpack to temporary storage or omit
  standard-library/native behavior the security helpers rely on.
- Per-platform binaries multiply release, signing, testing, and rollback paths.
- An embedded runtime can improve installation success while increasing artifact
  size and vulnerability response burden.

## Deliverables

- `docs/research/embedded-ruby-candidates.md`
- reproducible prototype build definitions and measurements
- `docs/decisions/embedded-ruby-distribution.md` ADR
- implementation plan only after the ADR is approved

