# Feature Specification: `Convergent Concept Readiness Gate and Priority Triage`

```yaml
---
id: FEAT-GOV-007
title: "Convergent Concept Readiness Gate and Priority Triage"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.22.0"
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: ["FEAT-GOV-004", "FEAT-GOV-005"]
---
```

> **Specification Path**: `docs/features/FEAT-GOV-007-convergent-concept-readiness-gate-and-priority-triage.md`  
> **Parent Hub / Index**: [ROADMAP.md](../ROADMAP.md)  
> **Source Concept**: [CONCEPT-GOV-006-convergent-concept-readiness-gate-and-priority-triage.md](../concepts/archive/CONCEPT-GOV-006-convergent-concept-readiness-gate-and-priority-triage.md)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Extends the 7-dimension Pre-Distillation Readiness Gate (`FEAT-GOV-005`) into a convergent, priority-aware protocol that surfaces all blocking/material questions in a single Round-1 full sweep, filters out low-priority churn via `[P1-BLOCKER]` / `[P2-DECISION]` / `[P3-LOW / DEFERRED]` triage (no arbitrary round limit — `[P1]` and `[P2]` block; `[P3]` never blocks), scopes Round 2+ passes to Delta-Scope only, isolates `### Deferred Decisions & Safe Defaults (Non-Blocking)` in `inspect-feature-specs.ps1/.sh`, and terminates explicitly in `CONCEPT STATUS: READY FOR DISTILLATION`.

---

## 2. User Story
> **As a** project maintainer and engineer working with `agent-skills` (Antigravity & GitHub Copilot),  
> **I want** concept readiness checks to run a complete Round-1 sweep, gate strictly by priority (`[P1]`/`[P2]` block vs. `[P3]` non-blocking safe defaults), and apply Delta-Scope on follow-up passes without an arbitrary round cap,  
> **so that** concepts converge predictably without endless low-priority churn while preserving zero-guess quality on critical contracts and decisions.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (Full Round-1 7-Dimension Sweep)**: **Given** an unreviewed concept draft (Track A, Track B, or concept-less `FEAT-*.md` readiness review), **When** `ContractSpecialist` or `Control` executes the Round-1 Pre-Distillation Readiness Check, **Then** it audits all 7 dimensions in a single exhaustive pass and presents all blocking `[P1-BLOCKER]` and `[P2-DECISION]` findings grouped by dimension with `(Recommended)` defaults in one consolidated batch instead of drip-feeding items across multiple turns.
- [x] **AC-2 (`[P1]/[P2]/[P3]` Priority Triage & Non-Blocking Safe Defaults)**: **Given** readiness findings during review, **When** classified, **Then** `[P1-BLOCKER]` (missing core contract, security/data-loss invariant, direct contradiction, untestable AC) and `[P2-DECISION]` (genuine product/API/UX trade-off with materially different outcomes) halt distillation as `[ ] Q-x` items, while `[P3-LOW / DEFERRED]` (internal naming, formatting, logging wording, micro-edge cases with an obvious safe default, or speculative out-of-scope "what-ifs") never halt and are recorded as plain bullets (no `[ ]` checkboxes, with `Default` + `Rationale`) under `### Deferred Decisions & Safe Defaults (Non-Blocking)` right after `## 5. Open Questions`.
- [x] **AC-3 (Delta-Scope Round 2+, No Round Limit & Convergence Stop Rule)**: **Given** a follow-up readiness check (Round >= 2), **When** the agent re-validates the concept or spec, **Then** it inspects strictly (a) resolution & consistency of previously opened `[ ] Q-x` items and (b) newly modified/added sections (freezing unchanged text against new `[P3]` churn while still halting on genuine `[P1]`/`[P2]` blockers), applies **no arbitrary round limit** and **no auto-demotion** of unresolved `[P1]`/`[P2]` items, tracks review rounds in `## 7. Revision & Discussion History` (without adding a new YAML frontmatter field), and outputs **`CONCEPT STATUS: READY FOR DISTILLATION`** once zero `[P1]`/`[P2]` blockers remain (otherwise **`CONCEPT STATUS: NEEDS CLARIFICATION`**).
- [x] **AC-4 (Minimal Deterministic Script Isolation & Parity)**: **Given** a concept draft containing `### Deferred Decisions & Safe Defaults (Non-Blocking)` (or `### Safe Defaults`, `### Low-Priority`, `### Non-Blocking`) with zero open `[ ] Q-*` items and all 7 Pre-Distillation Readiness Checklist boxes checked, **When** `scripts/inspect-feature-specs.ps1` and `scripts/inspect-feature-specs.sh` execute `-CheckConceptReadiness` / `--check-concept-readiness`, **Then** `$inOpenQuestions` / `in_open_questions` resets at that `###` heading so deferred bullets are excluded from `open_questions_count`, `[ ] Q-*` remains strictly for blocking `[P1]`/`[P2]` items, the script returns `status: "ready"` (exit `0`), and `.ps1`/`.sh` JSON outputs stay in parity.
- [x] **AC-5 (Uniform Scope, Frozen Prefix Compliance & Eval/Test Coverage)**: **Given** updated [CONCEPT_TEMPLATE.md](../templates/CONCEPT_TEMPLATE.md), [concepts.instructions.md](../../.github/instructions/concepts.instructions.md), [ask-contract-specialist/SKILL.md](../../skills/ask-contract-specialist/SKILL.md), [ask-contract-specialist.agent.md](../../.github/agents/ask-contract-specialist.agent.md), [ask-control/SKILL.md](../../skills/ask-control/SKILL.md), [copilot-instructions.md](../../.github/copilot-instructions.md), `evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`, and `scripts/test-skills.ps1/.sh`, **When** `test-skills`, `run-evals`, `lint-docs`, and `run-fast-gate` execute, **Then** the protocol applies uniformly across Track A, Track B, and concept-less `FEAT-*.md` reviews (`Conditional Refinement Gate`), `AGENTS.md` remains untouched (`<= 18,500 B`), `.github/instructions/` stays at 5 files, and 100% of checks pass.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Modifying `AGENTS.md` (currently `18,395 / 18,500 B` — only `105 B` headroom) or adding a new `.github/instructions/*.instructions.md` file (locked at 5 files per `FEAT-GOV-004 AC-5`).
- Introducing any arbitrary round limit or auto-demotion of unresolved `[P1]`/`[P2]` blockers to `[P3]`.
- Adding a new YAML frontmatter field (`review_round`) to `CONCEPT_TEMPLATE.md` (rounds are tracked in `## 7. Revision & Discussion History`).
- Adding complex priority-tag parsing/enforcement inside `inspect-feature-specs.ps1/.sh` beyond isolating non-blocking `### Deferred Decisions & Safe Defaults` headings from `open_questions_count`.
- Retroactively rewriting existing archived concepts in `docs/concepts/archive/`.
- Introducing a new specialist skill outside the saturated `1 + 5` V2 architecture.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Governance & Specification Tooling (`docs/templates/CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `skills/ask-contract-specialist/SKILL.md`, `.github/agents/ask-contract-specialist.agent.md`, `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`, `scripts/inspect-feature-specs.ps1/.sh`, `evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`, `scripts/test-skills.ps1/.sh`).
- **Clean Architecture Boundaries**: Priority triage and convergence rules remain declarative and stack-agnostic; `AGENTS.md` stays untouched (`<= 18,500 B`), `rules/subagents.md` and `.github/copilot-instructions.md` stay `<= 18,500 B`, `.github/instructions/` stays at 5 files, and `.ps1`/`.sh` script parity is preserved.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. Zero tests or formatters execute during concept drafting or readiness reviews (`Zero-Test Concept Guardrail`).
- **Data Model & Contracts**:
  - **Priority Tags**: `[P1-BLOCKER]` (halts), `[P2-DECISION]` (halts), `[P3-LOW / DEFERRED]` (non-blocking; recorded as plain bullet with `Default` + `Rationale` under `### Deferred Decisions & Safe Defaults (Non-Blocking)`).
  - **Verdict Tokens**: `CONCEPT STATUS: READY FOR DISTILLATION` (0 open `[P1]`/`[P2]` items) | `CONCEPT STATUS: NEEDS CLARIFICATION` (1+ open `[P1]`/`[P2]` items).
  - **Script Heading Reset (`inspect-feature-specs.ps1/.sh`)**: Reset `inOpenQuestions` on `###` headings matching `(?i)^\s*#{1,4}\s+.*(?:Deferred|Safe Defaults|Low-Priority|Non-Blocking)` so non-blocking bullets are excluded from `open_questions_count`. Keep `[ ] Q-*` strictly for blocking open items; existing JSON keys and exit codes (`0` = `ready`, `1` = `blocked`/`not_found`) remain backward-compatible.

---

## 6. Implementation & Phasing Details
- **Phase**: `1` (Dynamic Project Extension)
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: `FEAT-GOV-004`, `FEAT-GOV-005`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/run-evals.ps1`, `scripts/run-evals.sh`, `scripts/lint-docs.ps1`, `scripts/run-fast-gate.ps1`
- **Test Types**: Deterministic `.ps1`/`.sh` readiness fixture tests (ready with deferred subsection vs. blocked with open `[ ] Q-*`), cross-file governance assertions (`[P1]/[P2]/[P3]`, Delta-Scope Round 2+, no round limit, `CONCEPT STATUS: READY FOR DISTILLATION`), eval-harness invariants, Frozen Prefix byte-budget checks (`<= 18,500 B`)
- **Associated Commits / PRs**: `Pending implementation`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-29 | `PROPOSED` | Distilled from approved [CONCEPT-GOV-006](../concepts/archive/CONCEPT-GOV-006-convergent-concept-readiness-gate-and-priority-triage.md) (`Q-1..Q-5` resolved: `[P1]`/`[P2]` block vs. `[P3]` non-blocking, **no round limit**, Delta-Scope Round 2+, `### Deferred Decisions & Safe Defaults (Non-Blocking)`, minimal script isolation, uniform Track A/B & concept-less `FEAT-*.md` scope) | User / Agent |
| 2026-12-29 | `IMPLEMENTED` | Implemented convergent readiness protocol across `CONCEPT_TEMPLATE.md`, `concepts.instructions.md`, `ask-contract-specialist` skill/agent, `ask-control`, `copilot-instructions.md` (`AGENTS.md` untouched at 18,395 B), deferred-heading reset in `inspect-feature-specs.ps1/.sh`, `EVAL-GOV-011`, and `test-skills` Section 71; updated `ARCHITECTURE.md` benchmark count (43) | User / Agent |
