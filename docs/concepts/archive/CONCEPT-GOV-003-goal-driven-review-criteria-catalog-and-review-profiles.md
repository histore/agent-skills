# Concept & RFC Draft: `Goal-Driven Review Criteria Catalog and Review Profiles`

```yaml
---
id: CONCEPT-GOV-003
title: "Goal-Driven Review Criteria Catalog and Review Profiles"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-GOV-004"
author: "User / Agent"
created: "2026-12-17"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-GOV-003-goal-driven-review-criteria-catalog-and-review-profiles.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-GOV-004-goal-driven-review-criteria-catalog-and-review-profiles.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: While `ask-skill-auditor` already defines a deterministic 10-rule catalog (`Rules A1–A10`) for toolkit audits and `ask-troubleshooter` enforces evidence-gated `[K]`/`[R]`/`[V]` and convergence rules (`REVIEW STATUS: CONVERGED`), generic user requests such as `"mache ein Review"` remain underspecified. Without explicit review goals, scope classification, and a shared criteria catalog, reviews risk missing domain-critical defects (security, concurrency, spec drift) or wasting tokens on subjective style churn.
- **Desired Outcome**: Establish a lightweight, deterministic **Review Criteria Catalog** and **Review Profile** routing (`Quick-Diff`, `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`) across `Control` (`ask-control`), `Troubleshooter` (`ask-troubleshooter`), and Copilot `/review` guidance—combining shift-left zero-token script checks, short intent/scope clarification when ambiguous, verifier-aware model routing (`Gemini 4 Hydrogen (High)` for unverified semantic reviews), and convergent `[K]`/`[V]` reporting without bloating the 18.5 KB Frozen Prefix budget (`AGENTS.md` / `rules/subagents.md`).

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: Define a canonical **Review Criteria Catalog** (5 verifiable dimensions: *Spec & Contract Fidelity*, *Correctness & Edge Cases*, *Concurrency & State*, *Security & Boundaries*, *Test Effectiveness*) and **6 Review Profiles** (`Quick-Diff`, `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`) inside `skills/ask-troubleshooter/SKILL.md` (with compact routing in `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`, and `.github/agents/ask-troubleshooter.agent.md`, without adding a new `.github/instructions/` file and without breaching the 18.5 KB cap on `AGENTS.md` and `rules/subagents.md`). When a review request omits scope or goal, `Control` pauses with 1 concise `ask_question` scoping prompt (offering `Quick-Diff (Recommended)` and the other profiles) before running shift-left deterministic checks and semantic review.
- **Pros**:
  - Eliminates vague `"do a review"` ambiguity with concrete, non-stylistic acceptance criteria.
  - Preserves the `<= 18.5 KB` Frozen Prefix cap on `AGENTS.md` (`18,352 B` currently) and `rules/subagents.md` (`16,102 B` currently).
  - Reuses existing `run-fast-gate`, `lint-clean-architecture`, `scan-guardrails`, `[K]/[R]/[V]` taxonomy, and `REVIEW STATUS: CONVERGED` without inventing redundant scripts or roles.
- **Cons / Risks**:
  - Adds a brief scoping prompt (or requires clear default-profile disclosure) when users submit an underspecified review request.
  - Must keep `AGENTS.md` untouched or <= `18,500 B` by placing full catalog details in `ask-troubleshooter/SKILL.md`.

### Approach B (Alternative)
- **Description**: Embed the full multi-dimensional review checklist directly in `AGENTS.md` and `rules/subagents.md`, or introduce a 7th dedicated review specialist skill.
- **Pros / Cons**: Violates the `<= 18.5 KB` rule budget (`AGENTS.md` only has ~`148 B` headroom) and the saturated `1 + 5` V2 agent architecture (Anti-Churn Policy). Deferred in favor of Approach A.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer**: Governance & Orchestration (`skills/ask-control/SKILL.md`, `skills/ask-troubleshooter/SKILL.md`, `.github/copilot-instructions.md`, `.github/agents/ask-troubleshooter.agent.md`), Eval Harness (`evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`), and Validation (`scripts/test-skills.ps1/.sh`).
- **Clean Architecture Invariants**: Review criteria remain decoupled from specific programming languages; deterministic checks (`run-fast-gate`, `lint-clean-architecture`, `scan-guardrails`, `lint-docs`) run first at zero LLM cost before semantic review begins.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. Reviews never weaken tests or invent subjective cosmetic churn on unchanged code.
- **Data Flow & Components**:
  1. **Scope & Goal Resolution (`Control`)**: Classify target (`Working-Tree/PR Diff` vs. `Module` vs. `Release`) and Review Profile (`Quick-Diff` [Default], `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`). If ambiguous, ask 1 concise clarifying question (`ask_question` / prompt) with `Quick-Diff (Recommended)` first.
  2. **Shift-Left Deterministic Pre-Check**: Run relevant zero-token checks (`run-fast-gate` / `lint-clean-architecture` / `scan-guardrails` / `lint-docs` — read-only, no code edits).
  3. **Criteria-Driven Semantic Review (`Troubleshooter` / `Gemini 4 Hydrogen (High)`)**: Evaluate only the criteria enabled by the active Review Profile, citing `file:line`, classification (`[K]`/`[V]`), and a concrete failure scenario (`Input/State -> Broken Invariant`), ending with a structured summary and `REVIEW STATUS: CONVERGED` (or `BLOCKED` with prioritized `[K]` items).

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: Criteria Catalog & Review Profiles Specification
- **Scope & Deliverables**: Define the 5 review criteria dimensions, 6 review profiles (`Quick-Diff`, `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`), vague-prompt scoping rule (`ask_question`), shift-left pre-check rule, and structured review output format in `skills/ask-troubleshooter/SKILL.md`, `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`, and `.github/agents/ask-troubleshooter.agent.md` (no new `.github/instructions/` file; `AGENTS.md` and `rules/subagents.md` <= `18,500 B`).
- **Target Feature(s)**: `FEAT-GOV-004`
- **Exit Criteria / DoD**: Cross-file consistency verified, zero contradictions with `ask-skill-auditor` Rules `A1–A10`, byte budgets respected.

### Phase 2: Eval-Harness & Automated Regression Coverage
- **Scope & Deliverables**: Add behavioral eval cases in `evals/eval-cases.json` (`EVAL-REV-001`, `EVAL-REV-002`) and invariant checks in `scripts/run-evals.ps1/.sh` and `scripts/test-skills.ps1/.sh` verifying review profile routing, shift-left deterministic pre-check, evidence-only `[K]/[V]` criteria, and byte budgets.
- **Target Feature(s)**: `FEAT-GOV-004`
- **Exit Criteria / DoD**: `run-evals.ps1`, `lint-docs.ps1`, `run-fast-gate.ps1`, and `test-skills.ps1/.sh` pass 100%.

### Phase 3: Documentation & Roadmap Sync
- **Scope & Deliverables**: Update `docs/features/FEAT-GOV-004-*.md`, `docs/ROADMAP.md`, `ARCHITECTURE.md` (benchmark count), and `docs/.spec-state.json`.
- **Target Feature(s)**: `FEAT-GOV-004`
- **Exit Criteria / DoD**: `prepare-commit.ps1` reports `status: "ready"` and `doc_sync_status: "pass"`.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Items requiring user clarification or design decision before distillation:
- [x] **Q-1**: When a user issues a vague prompt like `"mache ein Review"` without scope/goal, should the agent **pause with 1 short `ask_question` prompt** (offering `Quick-Diff (Recommended)` and the available profiles) OR **immediately execute `Quick-Diff`**? -> *Decided: Ask 1 concise clarifying question (`ask_question` / prompt) to confirm Review Profile & Scope.*
- [x] **Q-2**: Which Review Profiles should be included in v1? -> *Decided: All 6 profiles (`Quick-Diff`, `Deep-Module`, `Security`, `Release-Readiness`, `Architecture-Only`, `Performance`).*
- [x] **Q-3**: Should `Quick-Diff` (and code-change reviews) automatically execute `run-fast-gate` / `scan-guardrails` as a read-only shift-left baseline when code changes exist in the working tree? -> *Decided: Yes, run deterministic checks first when executable code changes exist.*
- [x] **Q-4**: Should a separate `.github/instructions/` file be created or is routing via `ask-troubleshooter/SKILL.md`, `.github/agents/ask-troubleshooter.agent.md`, `ask-control/SKILL.md`, and `.github/copilot-instructions.md` sufficient? -> *Decided: Existing routing is sufficient; do NOT create a new `.github/instructions/` file.*

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-GOV-004-goal-driven-review-criteria-catalog-and-review-profiles.md`:
- **Preview AC-1 (Vague Review Scoping & Profile Selection)**: **Given** an underspecified review prompt (e.g., `"mache ein Review"`), **When** `Control` classifies the request, **Then** it resolves target scope and selects/confirms a concrete Review Profile (`Quick-Diff`, `Deep-Module`, `Security`, or `Release-Readiness`) with explicit review criteria before inspecting code.
- **Preview AC-2 (5-Dimension Criteria Catalog & Evidence-Only Output)**: **Given** an active code/architecture review in `Troubleshooter` / `Control`, **When** findings are reported, **Then** each finding maps to one of the 5 criteria dimensions, cites `file:line`, proves a concrete failure scenario (`[K]`/`[V]`), avoids stylistic churn, and concludes with a structured summary + `REVIEW STATUS: CONVERGED` or `BLOCKED`.
- **Preview AC-3 (Shift-Left Deterministic Pre-Check & Frozen Prefix Budget)**: **Given** modified code under review, **When** the review executes, **Then** deterministic checks (`run-fast-gate` / `lint-clean-architecture` / `scan-guardrails`) offload syntax/boundary/secret scans before semantic review, and `AGENTS.md` / `rules/subagents.md` remain strictly `<= 18,500` bytes.
- **Preview AC-4 (Eval & Cross-Platform Verification)**: **Given** new eval cases in `evals/eval-cases.json` and tests in `scripts/test-skills.ps1/.sh`, **When** `run-evals` and `test-skills` run, **Then** all assertions pass 100%.

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B (Standard Feature — Governance, Skill Specs, Evals & Tests)`
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco: GPT-6.1 Terra (Medium) / GPT-6.2 Sol (Low) | Quality: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-17 | `DRAFT` | Initial concept outline for Goal-Driven Review Criteria Catalog and Review Profiles (`Q-1..Q-4` open) | User / Agent |
| 2026-12-17 | `APPROVED` | Resolved `Q-1..Q-4` (`ask_question` scoping, 6 profiles, automatic shift-left pre-check, no new `.github/instructions/` file); approved for distillation into `FEAT-GOV-004` | User / Agent |
