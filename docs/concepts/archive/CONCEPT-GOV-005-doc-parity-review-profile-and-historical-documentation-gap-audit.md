# Concept & RFC Draft: `Doc-Parity Review Profile and Historical Documentation Gap Audit`

```yaml
---
id: CONCEPT-GOV-005
title: "Doc-Parity Review Profile and Historical Documentation Gap Audit"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-GOV-006"
author: "User / Agent"
created: "2026-12-19"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-GOV-005-doc-parity-review-profile-and-historical-documentation-gap-audit.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-GOV-006.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: Before strict Spec-First enforcement (`SpecFirstGate` in `scripts/run-fast-gate.ps1` and `DocSyncRequired` in `scripts/prepare-commit.ps1`), features could be implemented without creating matching specifications (`docs/features/FEAT-*.md`, `REQUIREMENTS.md` / `docs/requirements/modules/*.md`, or `docs/architecture/modules/*.md`). While *new* changes are now gated deterministically, *historical* documentation gaps remain undetected by routine reviews and can lead to silent regressions, misunderstood invariants, and broken contracts during future changes.
- **Actors & User Value**:
  - Developers and reviewers running targeted documentation-debt audits without polluting everyday `Quick-Diff` reviews with legacy noise.
  - `ask-troubleshooter` (read-only audit & evidence-backed gap findings) and `ask-contract-specialist` (explicit follow-up remediation creating `PROPOSED` docs).
  - Measurable outcome: Clear, deterministic visibility into undocumented modules/features and a safe human-confirmed backfill workflow that avoids codifying existing bugs as intended specs.
- **Desired Outcome**: A dedicated, opt-in **`Doc-Parity`** review profile (7th review profile) backed by deterministic parity checks in `scripts/lint-docs.ps1`/`.sh`, cleanly separated from everyday change-prevention gates and strictly read-only during review.

### Non-Goals / Out of Scope
Explicitly bound the concept scope so distillation does not guess or over-scope:
- Modifying `SpecFirstGate` or `DocSyncRequired` behavior for new/working-tree changes (already covered by existing gates).
- Injecting historical documentation gap warnings into `Quick-Diff` reviews (prevents noise and unnecessary token usage on routine PRs/fixes).
- Automatic mutation or auto-approval of specs (`APPROVED`) during a review pass; remediations must go through a separate `ask-contract-specialist` step and create `PROPOSED` drafts requiring user sign-off.
- Rewriting or splitting the `1 + 5` core skill structure.

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended): Dedicated `Doc-Parity` Review Profile + Read-Only Parity Check + Separate Remediation Handoff
- **Description**: Add **`Doc-Parity`** as a dedicated 7th review profile in `skills/ask-troubleshooter/SKILL.md` and offer it in `skills/ask-control/SKILL.md` review scoping. Reuse and optionally extend `scripts/lint-docs.ps1`/`.sh` `-CheckParity` (`--check-parity`) to deterministically detect undocumented modules/features before semantic review. Keep the review strictly read-only and emit structured gap findings (`[K]` / `[V]` with `file:line` and concrete regression risk), handing off approved backfill items explicitly to `ask-contract-specialist` as `PROPOSED` specs.
- **Pros**:
  - Clear separation of concerns: prevention (existing gates for new diffs) vs. remediation audit (opt-in `Doc-Parity` for legacy codebase).
  - Zero noise and zero extra tokens in routine `Quick-Diff` reviews.
  - Prevents silently documenting existing bugs as `APPROVED` specifications.
- **Cons / Risks**:
  - Adds one additional option to review scoping prompts and requires maintaining parity rules across both `.ps1` and `.sh` scripts.

### Approach B (Alternative): Embed Historical Gap Checks Into Existing `Deep-Module`, `Architecture-Only`, and `Release-Readiness` Profiles
- **Description**: Expand existing profiles to always check for missing legacy `FEAT-*.md`, `REQ-*`, and module architecture docs without introducing a dedicated profile.
- **Pros / Cons**: Avoids adding a 7th profile, but mixes unrelated goals, creates noisy recurring findings on repositories with known legacy debt, and makes intentional backfill audits harder to scope and trigger. Rejected in favor of Approach A.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer / Module**:
  - Deterministic tooling: `scripts/lint-docs.ps1` and `scripts/lint-docs.sh` (parity detection, read-only).
  - Governance & role instructions: `skills/ask-troubleshooter/SKILL.md` (new `Doc-Parity` review profile) and `skills/ask-control/SKILL.md` (review scoping prompt option).
  - Cross-skill handoff contract: `skills/ask-contract-specialist/SKILL.md` (backfill specs from `Doc-Parity` findings strictly as `PROPOSED`).
  - Verification & evals: `scripts/test-skills.ps1`/`.sh` and `evals/eval-cases.json`.
- **Clean Architecture Invariants**: Zero coupling between review scripts and project-specific source frameworks; parity detection remains filesystem- and manifest-agnostic (same convention as existing `lint-docs.ps1 -CheckParity`).
- **Safety Invariants**: Read-only execution during review (no host file mutations). In Rust codebases, `unsafe` blocks are strictly forbidden.
- **Data / API / CLI Contracts & Interfaces**:
  - `scripts/lint-docs.ps1` / `lint-docs.sh`:
    - Existing: `-CheckParity` (`--check-parity`) checks `src/` subdirectories against `docs/architecture/modules/*.md`.
    - Added (Q-1 decision): Under `-CheckParity` (`--check-parity`), deterministically check that (a) `docs/ROADMAP.md` exists whenever `docs/features/FEAT-*.md` files exist, and (b) every `docs/features/FEAT-*.md` file is linked/registered in `docs/ROADMAP.md`. No regex-based code-to-feature heuristics in the script.
    - JSON output (`-JsonOutput` / `--json`) reports missing architecture module docs, missing `docs/ROADMAP.md`, and unregistered `FEAT-*.md` files.
  - `scripts/inspect-feature-specs.ps1` / `inspect-feature-specs.sh`:
    - When `-New` (`--new`) creates a `FEAT-*.md` file and `docs/ROADMAP.md` does not yet exist in the host repository, initialize `docs/ROADMAP.md` from `docs/templates/ROADMAP_TEMPLATE.md` (if present, otherwise a minimal valid registry table) before appending the new feature row instead of silently skipping (`$roadmapUpdated = $false`).
  - `Doc-Parity` Review Output Contract:
    - Evidence-only findings citing exact `file:line` or module paths.
    - Classification (Q-2 decision): `[K]` when missing contract/invariant creates a concrete regression risk in critical/active code; `[V]` for documentation coverage improvements on uncritical helpers/code.
    - Explicit termination line: `REVIEW STATUS: CONVERGED` (zero actionable `[K]`/`[V]` gaps in target scope) or `REVIEW STATUS: BLOCKED` (actionable gaps listed with recommended `ask-contract-specialist` follow-up).
  - Remediation Handoff Contract (Q-3 decision — separate step, outside review):
    - At the end of a `Doc-Parity` review with open gaps, offer an explicit user choice to hand off selected gaps to `ask-contract-specialist` (never auto-edit during review).
    - `ask-contract-specialist` creates missing `docs/architecture/modules/<module>.md` or `docs/features/FEAT-<SCOPE>-XXX-<slug>.md` with status **`PROPOSED`** and flags ambiguous/suspicious behavior as `[ ] Q-x` instead of silently approving the current implementation.
- **Error, Boundary, Concurrency & State Rules**:
  - Non-existent `src/` or `docs/architecture/modules/` directories must degrade gracefully (report structured empty/missing result, never crash with unhandled errors).
  - Missing `docs/ROADMAP.md` with zero `FEAT-*.md` files is NOT reported as an error; missing `docs/ROADMAP.md` when one or more `FEAT-*.md` files exist IS reported under `-CheckParity`.
  - Pure read-only audit: must not trigger build/test execution or write `.spec-state.json` / `.arch-sync.json`.
  - Repositories with `Legacy` or `Prototype` strictness surface gaps as informational warnings rather than blocking `[K]` failures (Q-2 decision).
- **Dependencies & Phasing Constraints**:
  - Builds on `FEAT-GOV-003` (Strict Spec-First Enforcement) and `FEAT-GOV-004` (Goal-Driven Review Criteria Catalog and Review Profiles).
  - Script parity invariant: any change to `lint-docs.ps1` / `inspect-feature-specs.ps1` must be mirrored identically in `lint-docs.sh` / `inspect-feature-specs.sh`.

---

## 4. Phased Implementation Plan
Single cohesive Profile B feature phase (can be kept as one `FEAT-GOV-006` without unnecessary fragmentation):

### Phase 1: `Doc-Parity` Profile, Parity Script Support & Follow-Up Handoff
- **Scope & Deliverables**:
  - Add `Doc-Parity` as the 7th review profile in `skills/ask-troubleshooter/SKILL.md` and `skills/ask-control/SKILL.md` (with explicit read-only invariant and `Quick-Diff` exclusion).
  - Document the separate remediation handoff to `ask-contract-specialist` (`PROPOSED` status, mandatory human review of current code behavior before `APPROVED`).
  - Extend `scripts/lint-docs.ps1` and `scripts/lint-docs.sh` `-CheckParity` (`--check-parity`) with deterministic `docs/ROADMAP.md` existence and `FEAT-*.md` registration checks (no code-to-feature regex heuristics).
  - Extend `scripts/inspect-feature-specs.ps1` and `scripts/inspect-feature-specs.sh` `-New` (`--new`) to initialize a missing `docs/ROADMAP.md` from `docs/templates/ROADMAP_TEMPLATE.md` before appending the new feature row.
  - Update `AGENTS.md` / `GEMINI.md` / `docs/ROADMAP.md` and add targeted validation cases in `scripts/test-skills.ps1` / `evals/eval-cases.json`.
- **Target Feature(s)**: `FEAT-GOV-006`
- **Exit Criteria / DoD**: `test-skills.ps1`, `lint-docs.ps1`, and `run-evals.ps1` pass 100%; script parity verified for `.ps1` and `.sh`.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Items requiring user clarification or design decision before distillation:
- [x] **Q-1**: Scope of deterministic parity checking in `lint-docs.ps1`/`.sh`: **Decided** — keep existing `-CheckParity` (`src/` subdirectories ↔ `docs/architecture/modules/*.md`) and add strictly deterministic `docs/ROADMAP.md` existence + `FEAT-*.md` registration checks; omit heuristic code-to-feature regex checks (semantic matching stays in `Doc-Parity` review).
- [x] **Q-2**: Classification & strictness: **Decided** — missing legacy specs for critical/active modules are `[K]` (blocker in `Doc-Parity` review), uncritical helpers are `[V]`, and `Legacy`/`Prototype` strictness downgrades gaps to informational warnings.
- [x] **Q-3**: Remediation workflow trigger: **Decided** — `Doc-Parity` stays strictly read-only and ends with an explicit user handoff option to `ask-contract-specialist` (creating `PROPOSED` drafts per module/feature; never auto-editing or auto-approving).

### Pre-Distillation Readiness Checklist
All 7 dimensions must be checked (`[x]`) before Track A (`FEAT-*.md`) distillation or Track B implementation (multi-feature split fields optional for Track B):
- [x] **1. Actors & User Story**: Concrete actors/consumers, problem context, and desired outcome are defined.
- [x] **2. Non-Goals / Out of Scope**: Explicit scope boundaries and exclusions are documented.
- [x] **3. Data / API / CLI Contracts**: Schemas, interfaces, flags, payloads, and DTOs are concrete without guessing.
- [x] **4. Error, Boundary, Concurrency & State Rules**: Failure handling, edge cases, exit/HTTP codes, and state transitions are specified.
- [x] **5. Dependencies, Phasing & Target Module**: Prerequisites, target layer/module, and phased execution plan are resolved.
- [x] **6. Testable Preview ACs & Verification Strategy**: Given-When-Then preview ACs (happy path + error/boundary) and target test/eval suites are concrete.
- [x] **7. Zero Open Questions & Zero Placeholders**: All `[ ] Q-*` are resolved (`[x]`) and zero placeholder tokens remain outside code spans.

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-GOV-006.md`:
- **Preview AC-1 (Happy Path — Dedicated Profile & Read-Only Audit)**: Given an underspecified or explicit `Doc-Parity` review request targeting a repository/module, When `ask-control` routes to `ask-troubleshooter` (`Doc-Parity`), Then deterministic parity checks run read-only, undocumented modules/features are reported with evidence (`file:line` or path) and risk class (`[K]`/`[V]`), and zero host files are modified.
- **Preview AC-2 (Boundary — Routine `Quick-Diff` Isolation)**: Given a routine `Quick-Diff` review on a small bugfix or PR diff, When the review runs, Then historical undocumented legacy modules outside the diff are NOT flagged as `Quick-Diff` blockers.
- **Preview AC-3 (Error/Safety — Safe Remediation Handoff)**: Given confirmed gaps from a `Doc-Parity` review, When the user explicitly invokes remediation via `ask-contract-specialist`, Then missing documentation drafts are created with status `PROPOSED` (never auto-`APPROVED`) and suspicious/unclear behavior is logged as `[ ] Q-x` for user confirmation.
- **Preview AC-4 (Roadmap Auto-Init & Parity)**: Given a host repository containing `docs/features/FEAT-*.md` without `docs/ROADMAP.md` (or with unregistered `FEAT-*.md`), When `lint-docs.ps1 -CheckParity` (`--check-parity`) runs, Then the missing/unregistered roadmap state is reported deterministically; and when `inspect-feature-specs.ps1 -New` (`--new`) runs on a repository lacking `docs/ROADMAP.md`, Then `docs/ROADMAP.md` is initialized from `docs/templates/ROADMAP_TEMPLATE.md` before appending the new feature entry.
- **Target Verification Strategy**: Targeted `scripts/test-skills.ps1` / `.sh` assertions, `scripts/lint-docs.ps1` / `.sh`, and `scripts/run-evals.ps1` / `.sh` parity/scoping eval cases.

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B` (single-phase governance + script/eval enhancement)
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco (safe, longer duration/phased): GPT-6.1 Terra (Medium) | Quality (safe, faster first-pass): GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-19 | `DRAFT` | Initial concept draft for dedicated `Doc-Parity` review profile and safe remediation handoff | User / Agent |
| 2026-12-19 | `APPROVED` | Resolved Q-1, Q-2, Q-3; added `docs/ROADMAP.md` auto-init and deterministic parity check; ready for Track A distillation | User / Agent |
