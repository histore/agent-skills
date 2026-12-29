# Concept & RFC Draft: `Convergent Concept Readiness Gate and Priority Triage`

```yaml
---
id: CONCEPT-GOV-006
title: "Convergent Concept Readiness Gate and Priority Triage"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-GOV-007"
author: "User / Agent"
created: "2026-12-29"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-GOV-006-convergent-concept-readiness-gate-and-priority-triage.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-GOV-007.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: Under `FEAT-GOV-005`, the Pre-Distillation Readiness Gate instructs agents to **HALT** distillation whenever **"ANY unstated assumption, missing Non-Goal, underspecified error/boundary behavior, or unresolved contract"** is detected. While this stopped silent guessing, it created an unbounded review loop:
  1. **No Priority / Severity Threshold**: Low-priority implementation details, speculative edge cases, and cosmetic nuances are treated as distillation blockers alongside genuine contract gaps.
  2. **No Full-Sweep First-Pass Mandate**: Agents drip-feed a few open questions per turn instead of auditing all 7 dimensions exhaustively in Round 1.
  3. **No Delta-Scope or Convergence Stop Rule (Round >= 2)**: Unlike code reviews (`FEAT-GOV-004` / `ask-troubleshooter`) and toolkit audits (`ask-skill-auditor`), concept readiness checks re-audit the entire document from scratch on every pass, constantly surfacing fresh low-priority questions on unchanged text.
  4. **No Non-Blocking Deferral Channel**: There is no sanctioned section for low-priority items / safe defaults that should be recorded transparently without blocking `FEAT-*.md` creation.
- **Actors & User Value**: Project maintainers and engineers drafting concepts in Antigravity and GitHub Copilot spend fewer iterations finalizing concepts while preserving zero-guess quality on critical architecture, contracts, and invariants.
- **Desired Outcome**: A convergent, priority-aware **Pre-Distillation Readiness Gate** that surfaces all blocking/material questions in Round 1, filters out low-priority churn via `[P1]`/`[P2]`/`[P3]` triage, scopes Round 2+ strictly to open items and changed sections (**Delta-Review**), and terminates deterministically in **`CONCEPT STATUS: READY FOR DISTILLATION`**.

### Non-Goals / Out of Scope
Explicitly bound the concept scope so distillation does not guess or over-scope:
- Modifying `AGENTS.md` (currently `18,395 / 18,500 B` — only `105 B` headroom) or creating a new `.github/instructions/*.instructions.md` file (locked at 5 files per `FEAT-GOV-004 AC-5`).
- Removing the Hard Spec-First Gate or allowing silent guessing on `[P1-BLOCKER]` contracts, data loss/security rules, or core invariants.
- Retroactively rewriting archived concepts in `docs/concepts/archive/`.
- Introducing a new specialist skill outside the saturated `1 + 5` V2 architecture.

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: Extend `FEAT-GOV-005` into a **Convergent Pre-Distillation Readiness Protocol** mirroring the proven anti-oscillation patterns from `FEAT-GOV-004` (`ask-troubleshooter`) and `ask-skill-auditor`:
  1. **Single-Pass Full 7-Dimension Sweep (Round 1)**: Before halting, audit **all 7 dimensions completely** in one turn (with concise failure-mode prompts per dimension) and present **every** material gap grouped in a single table with recommended defaults so the user can batch-resolve them in one reply.
  2. **3-Tier Priority Triage (`[P1-BLOCKER]` / `[P2-DECISION]` / `[P3-LOW/DEFERRED]`)**:
     - **`[P1-BLOCKER]`**: Missing core contract, security/data-loss invariant, direct contradiction, or impossible testability — **MUST HALT** distillation.
     - **`[P2-DECISION]`**: Genuine product/API/UX trade-off with materially different outcomes — **HALT** distillation (with a `(Recommended)` default).
     - **`[P3-LOW / DEFERRED]`**: Internal naming, formatting, logging wording, micro-edge cases with an obvious safe default, or speculative out-of-scope "what-ifs" — **NEVER HALTS** distillation; record under `### Deferred Decisions & Safe Defaults (Non-Blocking)` (or `Non-Goals`).
  3. **Delta-Scope Re-Reviews & Anti-Oscillation Stop Rule (Round >= 2, No Round Limit)**: Follow-up readiness passes inspect **strictly**: (a) resolution & consistency of previously opened `[ ] Q-x` items, and (b) newly modified/added paragraphs. Unchanged text is frozen against new `[P3]` churn; only genuine `[P1-BLOCKER]` or `[P2-DECISION]` items (from edits or concrete contradictions) may halt distillation. There is **no arbitrary round limit** — convergence is gated strictly by priority.
  4. **Deterministic Convergence Output**: Once `0` open `[P1]`/`[P2]` items remain, emit **`CONCEPT STATUS: READY FOR DISTILLATION`** and stop.
  5. **Minimal Script Alignment (`inspect-feature-specs.ps1/.sh`)**: Ensure `Test-ConceptReadiness` recognizes `### Deferred Decisions & Safe Defaults` (resetting `$inOpenQuestions` so deferred bullets are never miscounted as open `[ ] Q-*` blockers).
- **Pros**:
  - Aligns concept readiness with the exact `Delta-Review` + `CONVERGED` discipline already proven in `FEAT-GOV-004` and `ask-skill-auditor`.
  - Eliminates endless low-priority drip-feeding while keeping `[P1]` safety and contract quality intact.
  - Keeps `AGENTS.md` untouched (`18,395 B`), `rules/subagents.md` well under `18,500 B`, and `.github/instructions/` at 5 files.
- **Cons / Risks**:
  - Risk of misclassifying a subtle `[P1]` bug as `[P3]` if agents over-apply deferral; mitigated by concrete `[P1]` criteria (contract breach, data loss, security, un-testable AC, direct contradiction) and visible `Deferred Decisions & Safe Defaults` section so the user can always override any default.

### Approach B (Alternative)
- **Description**: Add a strict hard counter that automatically approves any concept after 1–2 rounds regardless of unresolved questions.
- **Pros / Cons**: Stops endless loops, but risks pushing genuinely broken/contradictory `[P1-BLOCKER]` concepts into `FEAT-*.md` and forcing downstream guessing. Rejected in favor of Approach A's severity-gated convergence.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer / Module**: Governance & Specification Tooling (`docs/templates/CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `skills/ask-contract-specialist/SKILL.md`, `.github/agents/ask-contract-specialist.agent.md`, `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`, `scripts/inspect-feature-specs.ps1/.sh`, `evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`, `scripts/test-skills.ps1/.sh`).
- **Clean Architecture Invariants**: Priority triage and convergence rules remain declarative and stack-agnostic; `AGENTS.md` remains untouched (`<= 18,500 B`), `.github/instructions/` stays at 5 files, and `.ps1`/`.sh` script parity is preserved.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. Zero tests or formatters execute during concept drafting or readiness checks (`Zero-Test Concept Guardrail`).
- **Data / API / CLI Contracts & Interfaces**:
  - **Template Addition (`CONCEPT_TEMPLATE.md`)**: Priority tags (`[P1]`, `[P2]`, `[P3]`) and an optional `### Deferred Decisions & Safe Defaults (Non-Blocking)` subsection (plain bullets without `[ ]` checkboxes, recording `Default` + `Rationale`) right after `## 5. Open Questions`, with review rounds tracked in `## 7. Revision & Discussion History` (no new YAML frontmatter field).
  - **Script Behavior (`inspect-feature-specs.ps1/.sh`)**: In `Test-ConceptReadiness` / `test_concept_readiness`, reset the `inOpenQuestions` flag on `### Deferred|Safe Defaults|Low-Priority|Non-Blocking` headings so non-blocking deferred notes are never falsely counted in `open_questions_count`; keep `[ ] Q-*` strictly for blocking `[P1]`/`[P2]` open items.
  - **Convergence Verdict Tokens**: `CONCEPT STATUS: READY FOR DISTILLATION` (0 open `[P1]`/`[P2]` blockers) vs. `CONCEPT STATUS: NEEDS CLARIFICATION` (1+ open `[P1]`/`[P2]` items listed in one grouped Round-1 batch or Round-2+ delta).
- **Error, Boundary, Concurrency & State Rules**:
  - A concept with `0` open `[ ] Q-*` but a newly discovered `[P1-BLOCKER]` or genuine `[P2-DECISION]` (e.g., contradiction or material ambiguity introduced during user edits) still halts distillation and reopens `[ ] Q-x [P1|P2]`.
  - There is **no round limit** and **no auto-demotion** of unresolved `[P1]`/`[P2]` items to `[P3]`; gating is strictly priority-driven.
  - Unchanged text in Round 2+ is frozen against new `[P3]` low-priority churn.
  - Low-priority `[P3]` items are never silently guessed into hidden behavior; they are recorded transparently as safe defaults in `### Deferred Decisions & Safe Defaults (Non-Blocking)` so the user retains full visibility.
  - Applies uniformly to Track A (`concept > req > impl`), Track B (`concept > impl`), and concept-less `FEAT-*.md` readiness reviews (`Conditional Refinement Gate`).
  - Existing archived concepts (`CONCEPT-GOV-001..005`, `CONCEPT-CLI-001`, `CONCEPT-TOOL-001`) and concepts without the new optional deferred subsection remain 100% backward-compatible.
- **Dependencies & Phasing Constraints**: Builds directly on `FEAT-GOV-004` (convergent review discipline) and `FEAT-GOV-005` (7-dimension Pre-Distillation Readiness Gate).

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: Convergent Readiness Protocol, Priority Triage & Template Update
- **Scope & Deliverables**: Update `docs/templates/CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `skills/ask-contract-specialist/SKILL.md`, `.github/agents/ask-contract-specialist.agent.md`, `skills/ask-control/SKILL.md`, and `.github/copilot-instructions.md` (keeping `AGENTS.md` untouched and `copilot-instructions.md <= 18,500 B`) with the Full Round-1 Sweep, `[P1]/[P2]/[P3]` priority triage (no round limit), Delta-Scope Round 2+ rule, `### Deferred Decisions & Safe Defaults (Non-Blocking)`, and `CONCEPT STATUS: READY FOR DISTILLATION` stop token, applied uniformly across Track A, Track B, and concept-less `FEAT-*.md` reviews.
- **Target Feature(s)**: `FEAT-GOV-007`
- **Exit Criteria / DoD**: Cross-file governance consistency verified across AGY and Copilot surfaces; Frozen Prefix byte budgets pass.

### Phase 2: Deterministic Script Alignment & Parity (`inspect-feature-specs.ps1/.sh`)
- **Scope & Deliverables**: Update `Test-ConceptReadiness` in both `scripts/inspect-feature-specs.ps1` and `scripts/inspect-feature-specs.sh` to isolate `### Deferred Decisions & Safe Defaults (Non-Blocking)` from `open_questions_count` (keeping `[ ] Q-*` strictly for blocking `[P1]`/`[P2]` items).
- **Target Feature(s)**: `FEAT-GOV-007`
- **Exit Criteria / DoD**: `.ps1` and `.sh` produce identical JSON output and exit codes on ready, blocked, and deferred-only fixture concepts.

### Phase 3: Evals, Regression Tests & Living Docs Sync
- **Scope & Deliverables**: Add eval assertions in `evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`, and regression tests in `scripts/test-skills.ps1/.sh` (covering `Deferred Decisions & Safe Defaults` isolation, `[P1]/[P2]/[P3]` triage, Delta-Scope Round 2+, and `CONCEPT STATUS: READY FOR DISTILLATION`); update `docs/ROADMAP.md` and `docs/.spec-state.json`.
- **Target Feature(s)**: `FEAT-GOV-007`
- **Exit Criteria / DoD**: `test-skills.ps1/.sh`, `run-evals.ps1/.sh`, `lint-docs.ps1`, and `run-fast-gate.ps1` pass 100%.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
All material design questions are consolidated here in Round 1 so you can answer them in a single reply:

- [x] **Q-1 `[P2]` (Priority Triage & Blocking Threshold)**: Should **`[P1-BLOCKER]` and `[P2-DECISION]`** halt distillation while **`[P3-LOW / DEFERRED]`** never halts (recorded as transparent safe defaults in `Deferred Decisions & Safe Defaults`)? -> *Decided: Yes (`ok`) — `[P1]` and `[P2]` block; `[P3]` never blocks.*
- [x] **Q-2 `[P2]` (Round Limit & Delta-Scope Rule)**: Should convergence use a round limit (soft cap) plus Delta-Scope? -> *Decided: **No round limit** — gate strictly by priority (`[P1]` and `[P2]` block; `[P3]` does not block). Round 1 runs a single exhaustive full 7-dimension sweep; Round 2+ runs Delta-Scope (open `[ ] Q-x` + newly edited sections; unchanged text frozen against new `[P3]` churn).*
- [x] **Q-3 `[P2]` (Template Representation of Deferred Items & Round Tracking)**: Should `CONCEPT_TEMPLATE.md` include an explicit `### Deferred Decisions & Safe Defaults (Non-Blocking)` subsection (plain bullet list without `[ ]` checkboxes, recording `Default` + `Rationale`) right after `## 5. Open Questions`, and should review rounds be tracked simply in `## 7. Revision & Discussion History` (instead of adding a new YAML frontmatter field)? -> *Decided: Yes (`ok`).*
- [x] **Q-4 `[P2]` (Script Scope in `inspect-feature-specs.ps1/.sh`)**: Should the deterministic script update be kept minimal — only ensuring `### Deferred Decisions & Safe Defaults` never pollutes `open_questions_count` and keeping `[ ] Q-*` strictly for blocking items? -> *Decided: Yes (`ok`) — minimal & clean.*
- [x] **Q-5 `[P2]` (Track B `concept > impl` & Concept-less `FEAT-*.md` Scope)**: Should the exact same Full Round-1 Sweep + `[P1]/[P2]/[P3]` Triage + Delta-Scope Round 2+ protocol also govern **Track B (`concept > impl`)** and concept-less **`FEAT-*.md` readiness reviews** (`Conditional Refinement Gate`)? -> *Decided: Yes (`ja`) — uniform rule across all readiness gates.*

### Pre-Distillation Readiness Checklist
All 7 dimensions must be checked (`[x]`) before Track A (`FEAT-*.md`) distillation or Track B implementation (multi-feature split fields optional for Track B):
- [x] **1. Actors & User Story**: Concrete actors/consumers, problem context, and desired outcome are defined.
- [x] **2. Non-Goals / Out of Scope**: Explicit scope boundaries and exclusions are documented.
- [x] **3. Data / API / CLI Contracts**: Schemas, interfaces, flags, payloads, and DTOs are concrete without guessing (`Q-3`, `Q-4` resolved).
- [x] **4. Error, Boundary, Concurrency & State Rules**: Failure handling, edge cases, exit/HTTP codes, and state transitions are specified (`Q-1`, `Q-2`, `Q-5` resolved).
- [x] **5. Dependencies, Phasing & Target Module**: Prerequisites, target layer/module, and phased execution plan are resolved.
- [x] **6. Testable Preview ACs & Verification Strategy**: Given-When-Then preview ACs (happy path + error/boundary) and target test/eval suites are concrete.
- [x] **7. Zero Open Questions & Zero Placeholders**: All `[ ] Q-*` are resolved (`[x]`) and zero `TBD` or `<placeholder>` tokens remain outside code spans.

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-GOV-007-convergent-concept-readiness-gate-and-priority-triage.md`:
- **Preview AC-1 (Full Round-1 7-Dimension Sweep)**: **Given** an unreviewed concept draft, **When** `ContractSpecialist` or `Control` runs the Pre-Distillation Readiness Check (Round 1), **Then** it audits all 7 dimensions in a single pass and presents all blocking/material findings grouped by dimension with `(Recommended)` defaults instead of drip-feeding items across multiple turns.
- **Preview AC-2 (`[P1]/[P2]/[P3]` Priority Triage & Deferred Safe Defaults)**: **Given** readiness findings during concept review, **When** classified, **Then** `[P1-BLOCKER]` and `[P2-DECISION]` items halt distillation as `[ ] Q-x` (with no round limit or auto-demotion), while `[P3-LOW / DEFERRED]` items never halt and are documented cleanly in `### Deferred Decisions & Safe Defaults (Non-Blocking)`.
- **Preview AC-3 (Delta-Scope Round 2+, Priority-Only Gating & Convergence Stop Rule)**: **Given** a concept re-check in Round >= 2, **When** the agent validates readiness, **Then** it audits strictly open `[ ] Q-x` resolution and newly modified sections (freezing unchanged text against new `[P3]` churn while still halting on genuine `[P1]`/`[P2]` blockers), applies no arbitrary round cap, applies uniformly across Track A, Track B, and concept-less `FEAT-*.md` reviews, and terminates with **`CONCEPT STATUS: READY FOR DISTILLATION`** once zero `[P1]`/`[P2]` blockers remain.
- **Preview AC-4 (Deterministic Script Isolation & Parity)**: **Given** a concept draft containing `### Deferred Decisions & Safe Defaults (Non-Blocking)` with zero open `[ ] Q-*` and all 7 checklist boxes checked, **When** `inspect-feature-specs.ps1/.sh -CheckConceptReadiness` runs, **Then** deferred bullets are excluded from `open_questions_count`, the script returns `status: "ready"` (exit `0`), and `.ps1`/`.sh` JSON outputs stay in parity.
- **Preview AC-5 (Frozen Prefix Compliance & Eval/Test Coverage)**: **Given** updated templates, skills, agent profiles, `copilot-instructions.md`, and eval/regression checks, **When** `test-skills`, `run-evals`, `lint-docs`, and `run-fast-gate` run, **Then** `AGENTS.md` remains untouched (`<= 18,500 B`), `.github/instructions/` stays at 5 files, and 100% of checks pass.
- **Target Verification Strategy**: `scripts/test-skills.ps1/.sh`, `scripts/run-evals.ps1/.sh`, `scripts/lint-docs.ps1`, `scripts/run-fast-gate.ps1` (deterministic `.ps1`/`.sh` readiness fixture tests, cross-file governance assertions, Frozen Prefix byte-budget checks, eval assertions).

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B (Standard Feature — Governance Protocol, Template, Minimal Script Alignment, Evals & Tests)`
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco: GPT-6.1 Terra (Medium) | Quality: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-29 | `DRAFT` | Initial concept draft addressing unbounded concept readiness loops and low-priority churn (`Q-1..Q-5` consolidated in Round 1) | User / Agent |
| 2026-12-29 | `APPROVED` | Resolved `Q-1..Q-5` (`Q-1, Q-3, Q-4, Q-5` approved as proposed; `Q-2` changed to **no round limit**, gating strictly by priority `[P1]`/`[P2]` block vs. `[P3]` non-blocking). Ready for distillation into `FEAT-GOV-007`. | User / Agent |
