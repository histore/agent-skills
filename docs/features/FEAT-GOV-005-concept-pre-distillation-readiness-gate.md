# Feature Specification: `Concept Pre-Distillation Readiness Gate`

```yaml
---
id: FEAT-GOV-005
title: "Concept Pre-Distillation Readiness Gate"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.20.0"
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: ["FEAT-GOV-003", "FEAT-GOV-004", "FEAT-SPEC-001"]
---
```

> **Specification Path**: `docs/features/FEAT-GOV-005-concept-pre-distillation-readiness-gate.md`  
> **Parent Hub / Index**: [ROADMAP.md](../ROADMAP.md)  
> **Source Concept**: [CONCEPT-GOV-004-concept-pre-distillation-readiness-gate.md](../concepts/archive/CONCEPT-GOV-004-concept-pre-distillation-readiness-gate.md)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Enforces a dual semantic and deterministic **Pre-Distillation Readiness Check (`Vorprüfung`)** before distilling any concept draft (`CONCEPT-*.md`) into a feature specification (`FEAT-*.md`) or direct implementation (`Track B`). Ensures all 7 `FEATURE_SPEC_TEMPLATE.md` readiness dimensions (Actors/User Story, Non-Goals, Contracts/Interfaces, Error/Boundary/State rules, Dependencies/Phasing, Testable Preview ACs & Test Strategy, zero placeholders/open questions) are resolved in the concept without guessing, supported by a Conditional Refinement Gate and strict Frozen Prefix byte-budget compliance.

---

## 2. User Story
> **As a** project maintainer and engineer working with `agent-skills` (Antigravity & GitHub Copilot),  
> **I want** every concept draft to undergo a mandatory semantic and deterministic Pre-Distillation Readiness Check (`Vorprüfung`) before `FEAT-*.md` creation,  
> **so that** feature specifications are generated cleanly without silent guessing or post-distillation open-question churn.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (7-Dimension Concept Readiness & Template Upgrade)**: **Given** [CONCEPT_TEMPLATE.md](../../docs/templates/CONCEPT_TEMPLATE.md) and [concepts.instructions.md](../../.github/instructions/concepts.instructions.md), **When** a concept draft is authored or audited for distillation, **Then** it includes an explicit `Non-Goals / Out of Scope` subsection and a `Pre-Distillation Readiness Checklist` covering all 7 readiness dimensions (Actors/User Story, Non-Goals, Data/API/CLI Contracts, Error/Boundary/Concurrency/State rules, Dependencies/Phasing/Target Module, Testable Preview ACs & Verification Strategy, zero open `[ ] Q-*` or `TBD`/placeholder text; multi-feature split optional for Track B).
- [x] **AC-2 (Halt-and-Clarify on Discovered Gaps)**: **Given** a concept draft (even with zero prior unchecked `Q-*`) where the Pre-Distillation Readiness Check detects any unstated assumption, missing Non-Goal, underspecified error/boundary behavior, or unresolved contract, **When** `ContractSpecialist` or `Control` prepares `FEAT-*.md` distillation (or Track B implementation), **Then** distillation **HALTS**, appends the newly discovered items as `[ ] Q-x` in the concept's `## 5. Open Questions`, keeps the concept unarchived (`DRAFT`/`UNDER_REVIEW`), and asks the user to resolve them without guessing.
- [x] **AC-3 (Deterministic Script Readiness Gate)**: **Given** `scripts/inspect-feature-specs.ps1` and `scripts/inspect-feature-specs.sh` invoked with `-CheckConceptReadiness` (`--check-concept-readiness`) and `-ConceptId <ID>` (or `-New` / `--new` alongside `-ConceptId <ID>`), **When** the target concept draft has unchecked `[ ] Q-*` / readiness boxes, missing `Non-Goals` / Readiness Checklist, or `TBD`/placeholder tokens outside code spans, **Then** the script returns `status: "blocked"` (JSON) and exits `1`, while fully resolved concepts return `status: "ready"` and exit `0` (existing `-New` calls without `-ConceptId` remain backward-compatible).
- [x] **AC-4 (Conditional Refinement Gate & Frozen Prefix Compliance)**: **Given** updated [AGENTS.md](../../AGENTS.md) (`<= 50 B` Track A gate reference, staying `<= 18,500 B`), [ask-contract-specialist/SKILL.md](../../skills/ask-contract-specialist/SKILL.md), [ask-contract-specialist.agent.md](../../.github/agents/ask-contract-specialist.agent.md), [ask-control/SKILL.md](../../skills/ask-control/SKILL.md), and [copilot-instructions.md](../../.github/copilot-instructions.md), **When** a `FEAT-*.md` is distilled from a verified concept, **Then** it enters `PROPOSED` directly without a mandatory post-distillation refinement loop, whereas concept-less `FEAT-*.md` specs (`Requirement > Impl`) or review-triggered refinements enforce the 7-dimension check before `APPROVED`, `AGENTS.md` and `rules/subagents.md` remain `<= 18,500 B`, and `.github/instructions/` stays at 5 files.
- [x] **AC-5 (Eval Coverage & Frontmatter YAML Hygiene Regression)**: **Given** updated eval cases in [eval-cases.json](../../evals/eval-cases.json), [run-evals.ps1](../../scripts/run-evals.ps1), [run-evals.sh](../../scripts/run-evals.sh), [test-skills.ps1](../../scripts/test-skills.ps1), and [test-skills.sh](../../scripts/test-skills.sh) (including a frontmatter regression check rejecting unquoted `: ` in scalar `SKILL.md` / `.agent.md` fields), **When** `test-skills`, `run-evals`, `lint-docs`, and `run-fast-gate` execute, **Then** 100% of checks pass.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Creating a new `.github/instructions/*.instructions.md` file (`.github/instructions/` remains locked at 5 files per `FEAT-GOV-004 AC-5`).
- Adding a mandatory post-distillation refinement loop when a concept already passed the 7-dimension Pre-Distillation Readiness Check.
- Retroactively failing or rewriting existing archived concepts in `docs/concepts/archive/`.
- Introducing a new specialist skill outside the saturated `1 + 5` V2 architecture.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Governance & Specification Tooling (`AGENTS.md`, `docs/templates/CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `skills/ask-contract-specialist/SKILL.md`, `.github/agents/ask-contract-specialist.agent.md`, `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`, `scripts/inspect-feature-specs.ps1/.sh`, `evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`, `scripts/test-skills.ps1/.sh`).
- **Clean Architecture Boundaries**: Deterministic script checks remain independent of LLM prompts; `AGENTS.md` receives only a compact `<= 50 B` Track A gate reference (`<= 18,500 B` cap) while detailed checklists live in templates, skills, and `concepts.instructions.md`.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. Zero tests or formatters execute during concept drafting or feature specification (`Zero-Test Concept Guardrail`).
- **Data Model & Contracts**:
  - **CLI Interface (`inspect-feature-specs.ps1` / `.sh`)**: `-CheckConceptReadiness` / `--check-concept-readiness` with `-ConceptId <ID>` / `--concept-id <ID>` (and automatic gate when `-New` / `--new` is passed with `-ConceptId`), returning JSON `{ status: "ready"|"blocked"|"not_found", concept_id, file, open_questions_count, unchecked_readiness_count, placeholder_count, issues: [] }` and exit `0` (`ready`) or `1` (`blocked`/`not_found`).
  - **7 Readiness Dimensions**: (1) Actors & User Story, (2) Non-Goals / Out-of-Scope, (3) Data/API/CLI Contracts, (4) Error/Boundary/Concurrency/State rules, (5) Dependencies/Phasing/Target Module, (6) Testable Preview ACs & Test Strategy, (7) Zero open `[ ] Q-*` or placeholders outside code spans.
  - **Conditional Refinement Gate**: No mandatory post-distillation refinement loop for concept-verified `FEAT-*.md`; mandatory 7-dimension check before `APPROVED` for concept-less specs (`Requirement > Impl`) or review-discovered gaps.

---

## 6. Implementation & Phasing Details
- **Phase**: `1` (Dynamic Project Extension)
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: `FEAT-GOV-003`, `FEAT-GOV-004`, `FEAT-SPEC-001`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/run-evals.ps1`, `scripts/run-evals.sh`, `scripts/lint-docs.ps1`, `scripts/run-fast-gate.ps1`
- **Test Types**: Deterministic CLI readiness tests (`ready` vs `blocked` vs `not_found`, `.ps1`/`.sh` parity), cross-file governance & frontmatter YAML hygiene assertions, eval-harness invariants, Frozen Prefix byte-budget checks (`<= 18,500 B`)
- **Associated Commits / PRs**: `<Filled upon implementation>`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-18 | `PROPOSED` | Distilled from approved [CONCEPT-GOV-004](../concepts/archive/CONCEPT-GOV-004-concept-pre-distillation-readiness-gate.md) (`Q-1..Q-6` resolved: dual semantic + script gate, 7 baseline dimensions, strict halt & write-back, `Non-Goals` + Readiness Checklist + Track B, `<= 50 B` `AGENTS.md` hook, Conditional Refinement Gate) | User / Agent |
| 2026-12-18 | `IMPLEMENTED` | Implemented 7-dimension `CONCEPT_TEMPLATE.md` & `concepts.instructions.md`, Halt-and-Clarify & Conditional Refinement Gate across skills/agents/governance (`AGENTS.md` <= 18.5 KB), `-CheckConceptReadiness` / `--check-concept-readiness` in `inspect-feature-specs.ps1/.sh`, `EVAL-GOV-009..010`, and `test-skills` Section 68 + YAML frontmatter hygiene regression | User / Agent |
