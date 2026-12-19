# Feature Specification: `Doc-Parity Review Profile and Historical Documentation Gap Audit`

```yaml
---
id: FEAT-GOV-006
title: "Doc-Parity Review Profile and Historical Documentation Gap Audit"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.21.0"
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: [FEAT-GOV-003, FEAT-GOV-004]
source_concept: "../concepts/archive/CONCEPT-GOV-005-doc-parity-review-profile-and-historical-documentation-gap-audit.md"
---
```

> **Specification Path**: `docs/features/FEAT-GOV-006-doc-parity-review-profile-and-historical-documentation-gap-audit.md`  
> **Parent Hub / Index**: `docs/ROADMAP.md` (or `REQUIREMENTS.md`)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Introduce a dedicated, opt-in **`Doc-Parity`** review profile (7th review profile) to audit historical documentation gaps left by features implemented before strict Spec-First enforcement (`SpecFirstGate` / `DocSyncRequired`), without adding noise to everyday `Quick-Diff` reviews. Combine deterministic zero-token parity checks (`src/` ↔ `docs/architecture/modules/*.md`, plus `docs/ROADMAP.md` existence and `FEAT-*.md` registration) with strictly read-only semantic review findings and an explicit, user-triggered remediation handoff to `ask-contract-specialist` creating `PROPOSED` drafts. Additionally, ensure `inspect-feature-specs.ps1`/`.sh -New` initializes a missing `docs/ROADMAP.md` from `docs/templates/ROADMAP_TEMPLATE.md` instead of silently skipping registration.

---

## 2. User Story
> **As a** developer or reviewer auditing an existing codebase for documentation debt,  
> **I want** a dedicated read-only **`Doc-Parity`** review profile backed by deterministic module and roadmap parity checks, plus automatic `docs/ROADMAP.md` initialization when scaffolding new feature specs,  
> **so that** historical documentation gaps that risk regressions are surfaced cleanly, routine `Quick-Diff` reviews stay noise-free, and remediations are created safely as `PROPOSED` drafts requiring human confirmation.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (Dedicated `Doc-Parity` Profile & Read-Only Audit)**: **Given** an explicit `Doc-Parity` review request or review-scoping selection targeting a repository or module, **When** `ask-control` routes the request to `ask-troubleshooter` (`Doc-Parity`), **Then** deterministic parity checks run read-only (`lint-docs` `-CheckParity` / `--check-parity`), gaps are reported with exact paths / `file:line` references and risk classification (`[K]` for missing contracts/invariants in critical/active modules, `[V]` for uncritical helpers), the review ends with `REVIEW STATUS: CONVERGED` or `REVIEW STATUS: BLOCKED`, and zero host files are modified.
- [x] **AC-2 (Routine `Quick-Diff` Isolation)**: **Given** a routine `Quick-Diff` review on a small bugfix or PR diff, **When** the review executes, **Then** historical undocumented legacy modules outside the diff are NOT flagged as `Quick-Diff` blockers.
- [x] **AC-3 (Safe Remediation Handoff — No Auto-Edit or Auto-Approval)**: **Given** a `Doc-Parity` review reporting open `[K]` or `[V]` documentation gaps, **When** the review completes, **Then** it explicitly offers a user-triggered handoff to `ask-contract-specialist` (never mutating files automatically during review), and when invoked, `ask-contract-specialist` creates missing `docs/architecture/modules/<module>.md` or `docs/features/FEAT-<SCOPE>-XXX-<slug>.md` drafts with status `PROPOSED` and logs ambiguous or suspicious behavior as `[ ] Q-x` instead of auto-approving.
- [x] **AC-4 (Deterministic Roadmap Parity Check in `lint-docs`)**: **Given** a repository with `docs/features/FEAT-*.md` files, **When** `lint-docs.ps1 -CheckParity` (`lint-docs.sh --check-parity`) executes, **Then** it deterministically reports (a) missing `docs/ROADMAP.md` and (b) any `FEAT-*.md` file not registered/linked in `docs/ROADMAP.md` alongside existing `src/` ↔ `docs/architecture/modules/*.md` parity checks (including structured fields under `-JsonOutput` / `--json`), with zero regex-based code-to-feature heuristics. When zero `FEAT-*.md` files exist, a missing `docs/ROADMAP.md` is not reported as an error.
- [x] **AC-5 (Roadmap Auto-Initialization in `inspect-feature-specs -New`)**: **Given** a host repository that does not yet have `docs/ROADMAP.md`, **When** `inspect-feature-specs.ps1 -New` (`inspect-feature-specs.sh --new`) scaffolds a new `FEAT-*.md` specification, **Then** `docs/ROADMAP.md` is initialized from `docs/templates/ROADMAP_TEMPLATE.md` (or a minimal valid registry table if the template is unavailable) and the new feature row is appended immediately (`roadmap_updated: true`).
- [x] **AC-6 (Strictness & Graceful Degradation)**: **Given** a repository configured with `Legacy` or `Prototype` strictness or missing `src/` / `docs/architecture/modules/` directories, **When** `lint-docs -CheckParity` or `Doc-Parity` review runs, **Then** missing directories degrade gracefully without unhandled errors and `Legacy`/`Prototype` gaps surface as informational warnings rather than blocking `[K]` failures.
- [x] **AC-7 (Cross-Platform Script Parity)**: **Given** the deterministic script enhancements in `scripts/lint-docs.ps1` and `scripts/inspect-feature-specs.ps1`, **When** compared against `scripts/lint-docs.sh` and `scripts/inspect-feature-specs.sh`, **Then** both Windows PowerShell and POSIX Bash implementations expose identical flags, behavior, and JSON output fields.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Modifying `SpecFirstGate` (`scripts/run-fast-gate.ps1`/`.sh`) or `DocSyncRequired` (`scripts/prepare-commit.ps1`/`.sh`) behavior for new/working-tree changes.
- Injecting historical documentation gap warnings into `Quick-Diff` reviews.
- Heuristic regex matching between arbitrary source files and `FEAT-*.md` / `REQ-*` IDs inside `lint-docs` (semantic code-to-spec mapping remains in the `Doc-Parity` review).
- Automatic editing or auto-approval (`APPROVED`) of specs during a review pass.
- Splitting or restructuring the `1 + 5` core skill architecture.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**:
  - Deterministic scripts: `scripts/lint-docs.ps1`, `scripts/lint-docs.sh`, `scripts/inspect-feature-specs.ps1`, `scripts/inspect-feature-specs.sh`
  - Role & governance docs: `skills/ask-troubleshooter/SKILL.md`, `skills/ask-control/SKILL.md`, `skills/ask-contract-specialist/SKILL.md`, `AGENTS.md`, `GEMINI.md`
  - Validation & evals: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `evals/eval-cases.json`
- **Clean Architecture Boundaries**: Deterministic parity checks remain filesystem- and framework-agnostic. Read-only reviews never mutate host files or write `.spec-state.json` / `.arch-sync.json`.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. No build/test execution during pure documentation audits.
- **Data Model & Contracts**:
  - `lint-docs -CheckParity -JsonOutput`: reports missing module docs, missing `docs/ROADMAP.md` (only when `FEAT-*.md` files exist), and unregistered `FEAT-*.md` paths.
  - `inspect-feature-specs -New`: initializes missing `docs/ROADMAP.md` from `docs/templates/ROADMAP_TEMPLATE.md` before appending the new row.
  - `Doc-Parity` review profile: 7th profile in `ask-troubleshooter` and `ask-control` scoping prompt; evidence-only `[K]`/`[V]` findings; explicit handoff to `ask-contract-specialist` (`PROPOSED`).

---

## 6. Implementation & Phasing Details
- **Phase**: `1`
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: `FEAT-GOV-003` (Strict Spec-First Enforcement), `FEAT-GOV-004` (Goal-Driven Review Criteria Catalog and Review Profiles)
- **Recommended Models (`rules/model-tiers.json`)**: `Eco: GPT-6.1 Terra (Medium)` | `Quality: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1` / `scripts/test-skills.sh`, `scripts/lint-docs.ps1` / `scripts/lint-docs.sh`, `scripts/run-evals.ps1` / `scripts/run-evals.sh`
- **Test Types**: Deterministic script tests (temp repo fixtures for missing/unregistered `docs/ROADMAP.md` and auto-init), skill contract assertions, eval cases
- **Associated Commits / PRs**: `29699e1`, `86b40d7`, `43ea42c`, `4352cd8`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-19 | `PROPOSED` | Distilled from `CONCEPT-GOV-005` (`READY`, 0 open questions) | User / Agent |
| 2026-12-19 | `IMPLEMENTED` | Added `Doc-Parity` profile, `lint-docs` roadmap parity, `inspect-feature-specs -New` auto-init, skill tests & `EVAL-REV-003` | User / Agent |
