# Feature Specification: `Goal-Driven Review Criteria Catalog and Review Profiles`

```yaml
---
id: FEAT-GOV-004
title: "Goal-Driven Review Criteria Catalog and Review Profiles"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.19.0"
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: ["FEAT-GOV-002", "FEAT-GOV-003", "FEAT-ROLE-001"]
---
```

> **Specification Path**: `docs/features/FEAT-GOV-004-goal-driven-review-criteria-catalog-and-review-profiles.md`  
> **Parent Hub / Index**: [ROADMAP.md](../ROADMAP.md)  
> **Source Concept**: [CONCEPT-GOV-003-goal-driven-review-criteria-catalog-and-review-profiles.md](../concepts/archive/CONCEPT-GOV-003-goal-driven-review-criteria-catalog-and-review-profiles.md)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Replaces ambiguous review requests (such as `"mache ein Review"`) with a structured **Review Criteria Catalog** (5 verifiable engineering dimensions) and **6 Review Profiles** (`Quick-Diff`, `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`) across `Control`, `Troubleshooter`, and Copilot routing. Enforces concise scoping clarification when intent or scope is missing, automatic shift-left deterministic baseline checks (`run-fast-gate` / `scan-guardrails` / `lint-clean-architecture`) when code changes exist, and evidence-gated `[K]`/`[V]` findings terminating in `REVIEW STATUS: CONVERGED` or `BLOCKED`.

---

## 2. User Story
> **As a** project maintainer and engineer working with `agent-skills` (Antigravity & GitHub Copilot),  
> **I want** vague review prompts to trigger structured profile/scope clarification, shift-left deterministic checks, and a clear 5-dimension criteria catalog across 6 review profiles,  
> **so that** every review focuses on verifiable defects, architecture, security, or performance without stylistic churn or budget bloat.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (Vague Review Scoping Clarification)**: **Given** an underspecified review request lacking explicit target scope or review goal (e.g. `"mache ein Review"`), **When** `Control` (`ask-control`) classifies the request, **Then** it pauses with 1 concise scoping question (`ask_question` in AGY or structured prompt in Copilot) offering `Quick-Diff (Recommended)` and the remaining Review Profiles (`Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`) plus scope before inspecting code.
- [x] **AC-2 (6 Review Profiles & 5-Dimension Criteria Catalog)**: **Given** a selected Review Profile (`Quick-Diff`, `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, or `Performance`), **When** `Troubleshooter` (`ask-troubleshooter` / `.github/agents/ask-troubleshooter.agent.md`) executes the review, **Then** it evaluates the profile's mapped criteria from the 5 canonical dimensions (*Spec & Contract Fidelity*, *Correctness & Edge Cases*, *Concurrency & State*, *Security & Boundaries*, *Test Effectiveness* plus *Architecture* / *Performance* depth where selected).
- [x] **AC-3 (Automatic Shift-Left Deterministic Pre-Check)**: **Given** a review targeting modified executable code in the working tree (including `Quick-Diff`), **When** the review starts, **Then** deterministic scripts (`run-fast-gate` / `scan-guardrails` / `lint-clean-architecture` / `lint-docs`) run first in read-only mode so LLM analysis focuses strictly on semantics, contracts, and logic (zero test execution for pure read-only Q&A without code edits).
- [x] **AC-4 (Evidence-Only Findings & Convergent Output)**: **Given** any semantic review output, **When** findings are reported, **Then** every finding cites `file:line`, maps to a criteria dimension, classifies as `[K]` (Defect/Contract/Security) or `[V]` (Measurable Improvement) with a concrete failure scenario (`Input/State -> Broken Invariant`), rejects stylistic churn, and terminates with a structured risk summary plus `REVIEW STATUS: CONVERGED` or `BLOCKED`.
- [x] **AC-5 (Existing Routing Only & Frozen Prefix Byte Budget)**: **Given** updated [ask-troubleshooter/SKILL.md](../../skills/ask-troubleshooter/SKILL.md), [ask-troubleshooter.agent.md](../../.github/agents/ask-troubleshooter.agent.md), [ask-control/SKILL.md](../../skills/ask-control/SKILL.md), and [copilot-instructions.md](../../.github/copilot-instructions.md), **When** `scripts/test-skills.ps1/.sh`, `scripts/run-evals.ps1/.sh`, and `scripts/lint-docs.ps1` run, **Then** no new `.github/instructions/*.instructions.md` file is created, `AGENTS.md` and `rules/subagents.md` remain strictly `<= 18,500` bytes, and 100% of eval and parity checks pass.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Creating a new `.github/instructions/*.instructions.md` file (explicitly excluded per `CONCEPT-GOV-003` Q-4; routing stays in existing files).
- Introducing a 7th dedicated review specialist role outside the saturated `1 + 5` V2 architecture.
- Auto-editing production code during a read-only review unless the user explicitly requests fixes afterward.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Skill & Agent Routing (`skills/ask-troubleshooter/SKILL.md`, `.github/agents/ask-troubleshooter.agent.md`, `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`), Evals (`evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`), and Validation (`scripts/test-skills.ps1/.sh`).
- **Clean Architecture Boundaries**: Deterministic checks execute via existing `scripts/*.ps1/.sh`; semantic review criteria remain declarative and stack-agnostic.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. No host files are mutated during read-only reviews.
- **Data Model & Contracts**:
  - **6 Review Profiles**: `Quick-Diff` (Default), `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`.
  - **5 Criteria Dimensions**: `Spec & Contract Fidelity`, `Correctness & Edge Cases`, `Concurrency & State`, `Security & Boundaries`, `Test Effectiveness`.
  - **Model Routing**: Unverified semantic reviews route to `Gemini 4 Hydrogen (High)` per [model-tiers.json](../../rules/model-tiers.json).

---

## 6. Implementation & Phasing Details
- **Phase**: `1` (Dynamic Project Extension)
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: `FEAT-GOV-002`, `FEAT-GOV-003`, `FEAT-ROLE-001`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/run-evals.ps1`, `scripts/run-evals.sh`, `scripts/lint-docs.ps1`
- **Test Types**: Cross-file governance & routing assertions, eval-harness behavioral invariants (`EVAL-REV-001`, `EVAL-REV-002`), Frozen Prefix byte-budget checks (`<= 18,500 B`)
- **Associated Commits / PRs**: `<Filled upon implementation>`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-17 | `PROPOSED` | Distilled from approved `CONCEPT-GOV-003` (`Q-1..Q-4` resolved: `ask_question` scoping, 6 profiles, automatic shift-left pre-check, no new `.github/instructions/` file) | User / Agent |
| 2026-12-17 | `IMPLEMENTED` | Implemented 5-Dimension Review Criteria Catalog, 6 Review Profiles, vague-review `ask_question` scoping, shift-left pre-check routing, `EVAL-REV-001..002`, and `test-skills` Section 67 | User / Agent |
