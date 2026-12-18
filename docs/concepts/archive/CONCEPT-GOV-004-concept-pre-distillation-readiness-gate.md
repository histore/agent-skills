# Concept & RFC Draft: `Concept Pre-Distillation Readiness Gate`

```yaml
---
id: CONCEPT-GOV-004
title: "Concept Pre-Distillation Readiness Gate"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-GOV-005"
author: "User / Agent"
created: "2026-12-18"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-GOV-004-concept-pre-distillation-readiness-gate.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-GOV-005.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: Currently, a concept draft (`CONCEPT-*.md`) can appear "ready" (`## 5. Open Questions` has zero unchecked `[ ]` items) and pass straight into `FEAT-*.md` distillation, yet when the generated feature specification is subsequently refined, multiple new open questions emerge. This happens because `CONCEPT_TEMPLATE.md` only prompts for high-level architecture and 2 generic preview ACs, while `FEATURE_SPEC_TEMPLATE.md` requires concrete User Stories, verifiable Given-When-Then ACs (happy path, error/boundary/RFC 7807, concurrency/state), explicit Non-Goals/Out-of-Scope, concrete Data Models/Contracts, Dependencies/Phasing, and Target Test Strategy. Without a mandatory **Pre-Distillation Readiness Check (Vorprüfung)** before generating `FEAT-*.md`, the distilling agent silently fills gaps with guesses or defers them until refinement.
- **Desired Outcome**: Enforce a deterministic and semantic **Pre-Distillation Readiness Check (Vorprüfung)** before any `FEAT-*.md` is created from a concept. Every open assumption, missing Non-Goal, underspecified boundary/error behavior, or unclear contract must surface inside the Concept Draft (`## 5. Open Questions`) and be resolved with the user **before** `FEAT-*.md` distillation begins, so feature generation works without guessing.

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: Upgrade the Concept-to-Feature workflow with a two-part **Pre-Distillation Readiness Gate (Vorprüfung)**:
  1. **Tighten `CONCEPT_TEMPLATE.md` & `.github/instructions/concepts.instructions.md`**: Add explicit readiness criteria covering all `FEATURE_SPEC_TEMPLATE.md` inputs (Non-Goals/Out-of-Scope, Data/API/CLI Contracts, Error & Edge-Case Semantics, State/Concurrency & Dependencies, Target Test Strategy, and zero `TBD`/placeholder/unstated assumptions) plus a `Pre-Distillation Readiness Checklist` before Section 6.
  2. **Mandatory Pre-Distillation Gate in `ask-contract-specialist`, `.github/agents/ask-contract-specialist.agent.md`, `ask-control`, and `.github/copilot-instructions.md`**: Before creating or scaffolding `FEAT-*.md` from a concept, the agent MUST run a structured readiness audit against all `FEATURE_SPEC_TEMPLATE.md` sections. If ANY ambiguity, unstated assumption, or missing boundary is found, distillation **HALTS**, appends the discovered items as `[ ] Q-x` in the concept's `## 5. Open Questions`, keeps the concept in `DRAFT`/`UNDER_REVIEW`, and asks the user to resolve them.
  3. *(Deterministic reinforcement)*: Add a zero-token readiness check in `scripts/inspect-feature-specs.ps1` / `.sh` (`-CheckConceptReadiness` / `--check-concept-readiness` with `-ConceptId`, plus automatic check when `-New` / `--new` is invoked with `-ConceptId`) validating frontmatter, required sections (`Non-Goals`, `Pre-Distillation Readiness Checklist`), zero unchecked `[ ] Q-*` / readiness items, and zero `TBD`/`<...>` placeholders outside code spans.
- **Pros**:
  - Eliminates silent guessing during `CONCEPT-*.md -> FEAT-*.md` distillation.
  - Preserves the `<= 18,500 B` Frozen Prefix cap on `AGENTS.md` (`18,352 B`) and `rules/subagents.md` (`16,102 B`) and keeps `.github/instructions/` at 5 files (`FEAT-GOV-004 AC-5`).
  - Reuses existing `CONCEPT_TEMPLATE.md`, `concepts.instructions.md`, `ask-contract-specialist`, and `inspect-feature-specs`.
- **Cons / Risks**:
  - Slightly longer concept drafting iterations when edge cases are surfaced early (intentional shift-left trade-off).
  - Existing archived concepts (`CONCEPT-GOV-001..003`, `CONCEPT-TOOL-001`) must remain unaffected by new template checks.

### Approach B (Alternative)
- **Description**: Defer readiness checks until after `FEAT-*.md` is generated, adding a post-distillation "Refine Feature Spec" loop instead.
- **Pros / Cons**: Fails the core goal (forces `FEAT-*.md` to be authored with guesses first and churned afterward) and wastes tokens across two documents instead of resolving questions once in the concept. Rejected in favor of Approach A.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer**: Governance & Specification Tooling (`AGENTS.md`, `docs/templates/CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `skills/ask-contract-specialist/SKILL.md`, `.github/agents/ask-contract-specialist.agent.md`, `skills/ask-control/SKILL.md`, `.github/copilot-instructions.md`, `scripts/inspect-feature-specs.ps1/.sh`, `evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`, `scripts/test-skills.ps1/.sh`).
- **Clean Architecture Invariants**: Concept readiness rules remain stack-agnostic; `AGENTS.md` receives only a compact `<= 50 B` Track A gate reference (`<= 18,500 B` cap), `rules/subagents.md` remains `<= 18,500 B`, and `.github/instructions/` stays at 5 files.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. No executable tests or formatters run during concept drafting (`Zero-Test Concept Guardrail`).
- **Data Flow & Components**:
  1. **Concept Authoring (`CONCEPT_TEMPLATE.md`)**: Captures Scope, Non-Goals, Contracts/Interfaces, Error/Edge-Case behavior, Dependencies, and Test Strategy alongside `## 5. Open Questions`.
  2. **Pre-Distillation Readiness Check (`Vorprüfung`)**: Before `FEAT-*.md` generation (Track A) or direct implementation (Track B), `ContractSpecialist` / `Control` verifies 100% coverage of `FEATURE_SPEC_TEMPLATE.md` fields without guessing.
  3. **Halt-and-Clarify Loop**: Any missing detail or unstated assumption halts `FEAT-*.md` creation, writes `[ ] Q-x` items back into the concept's `## 5. Open Questions`, and solicits user decisions before status becomes `APPROVED`.
  4. **Zero-Guess Distillation**: Once `Vorprüfung` passes with 0 open `[ ] Q-*` and 0 unverified assumptions, `FEAT-*.md` is distilled deterministically and the concept is archived.

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: Concept Schema & Pre-Distillation Readiness Gate Rules
- **Scope & Deliverables**: Update `docs/templates/CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `skills/ask-contract-specialist/SKILL.md`, `.github/agents/ask-contract-specialist.agent.md`, `skills/ask-control/SKILL.md`, and `.github/copilot-instructions.md` with the mandatory Pre-Distillation Readiness Check (`Vorprüfung`) and Halt-and-Clarify rule while respecting `<= 18,500 B` budgets on `AGENTS.md`/`rules/subagents.md` and the 5-file `.github/instructions/` limit.
- **Target Feature(s)**: `FEAT-GOV-005`
- **Exit Criteria / DoD**: Cross-file instruction consistency verified; zero conflicting instructions across AGY and Copilot surfaces.

### Phase 2: Deterministic Tooling & Eval/Test Coverage
- **Scope & Deliverables**: Implement any approved deterministic script checks (`scripts/inspect-feature-specs.ps1/.sh`), add behavioral eval cases in `evals/eval-cases.json`, and add regression assertions in `scripts/run-evals.ps1/.sh` and `scripts/test-skills.ps1/.sh` (including YAML frontmatter unquoted-colon validation for `SKILL.md` / `.agent.md` if desired).
- **Target Feature(s)**: `FEAT-GOV-005`
- **Exit Criteria / DoD**: `test-skills.ps1/.sh`, `run-evals.ps1/.sh`, `lint-docs.ps1`, and `run-fast-gate.ps1` pass 100%.

### Phase 3: Documentation & Roadmap Sync
- **Scope & Deliverables**: Update `docs/features/FEAT-GOV-005-*.md`, `docs/ROADMAP.md`, `ARCHITECTURE.md` (if benchmark count changes), and `docs/.spec-state.json`.
- **Target Feature(s)**: `FEAT-GOV-005`
- **Exit Criteria / DoD**: `prepare-commit.ps1` reports `status: "ready"` and `doc_sync_status: "pass"`.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Items requiring user clarification or design decision before distillation:
- [x] **Q-1**: Should the Pre-Distillation Readiness Check (`Vorprüfung`) be enforced solely as an explicit **semantic gate in instructions/skills** (`CONCEPT_TEMPLATE.md`, `concepts.instructions.md`, `ask-contract-specialist`, `ask-control`), OR additionally via a **deterministic zero-token script check** in `inspect-feature-specs.ps1/.sh` (e.g. `-CheckConceptReadiness` / validating unresolved `[ ] Q-*`, `TBD`/`<...>` placeholders, and required sections before `-New` when `-FromConcept` is supplied)? -> *Decided: Both (`beides`) — semantic gate in templates/skills/instructions AND deterministic zero-token check in `inspect-feature-specs.ps1/.sh`.*
- [x] **Q-2**: Which **mandatory completeness dimensions** must the Vorprüfung verify before a `FEAT-*.md` may be generated without guessing? (Proposed baseline mapped 1:1 to `FEATURE_SPEC_TEMPLATE.md`: (1) Concrete Actors & User Story, (2) Explicit **Non-Goals / Out-of-Scope**, (3) Concrete **Data Models / API / CLI Contracts & Interfaces**, (4) **Error, Boundary, Concurrency & State-Transition Rules**, (5) **Dependencies, Phasing & Target Module**, (6) **Testable Preview ACs & Target Verification Strategy**, (7) Zero open `[ ] Q-*` or `TBD`/placeholder text.) Should any dimension be added, removed, or kept optional for simple Profile A (`Track B`) concepts? -> *Decided: Adopt all 7 dimensions as baseline (`als Einstieg, ja`; multi-feature split fields remain optional for simple Track B concepts).*
- [x] **Q-3**: When the Vorprüfung detects missing details or implicit assumptions during a distillation request (or if a user asks to refine an already-existing `FEAT-*.md`), should the agent **strictly halt `FEAT-*.md` creation** and write the newly discovered `[ ] Q-x` questions back into the Concept Draft first (Recommended), OR allow generating a partial `FEAT-*.md` marked `PROPOSED` with inline open questions? -> *Decided: Strictly halt `FEAT-*.md` creation and write newly discovered `[ ] Q-x` questions back into the Concept Draft first.*
- [x] **Q-4**: Should `CONCEPT_TEMPLATE.md` gain an explicit **`Non-Goals / Out of Scope`** subsection and a **`Pre-Distillation Readiness Checklist`** (checkboxes for the dimensions in Q-2), and should Track B (`concept > impl`) also run the same Vorprüfung (skipping only multi-feature split fields) before implementation? -> *Decided: Yes (`wenn dies sinnvoll ist, ja`) — confirmed as valuable for preventing silent guessing across both Track A and Track B.*
- [x] **Q-5**: Since `AGENTS.md` is at `18,352 / 18,500 B` (only `148 B` headroom) and `.github/instructions/` is capped at `5` files (`FEAT-GOV-004 AC-5`), should we add a compact `<= 50 B` Pre-Distillation Readiness Gate reference in `AGENTS.md` (keeping `AGENTS.md <= 18,500 B` so both AGY and Copilot see the gate in Zone 1) while placing all detailed rules in `CONCEPT_TEMPLATE.md`, `.github/instructions/concepts.instructions.md`, `ask-contract-specialist`, `ask-control`, and `.github/copilot-instructions.md` (**Recommended**), OR leave `AGENTS.md` completely untouched? -> *Decided: Implement as recommended — compact `<= 50 B` reference in `AGENTS.md` (`<= 18,500 B`), full rules in templates, `concepts.instructions.md`, skills, and `copilot-instructions.md`.*
- [x] **Q-6**: Should a separate **Refinement** step be strictly mandated after every `FEAT-*.md` generation, OR should the process avoid a mandatory post-distillation refinement ceremony (since `Vorprüfung` already resolves all 7 dimensions in the concept) and instead define a **Conditional Refinement Gate** (**Recommended**: direct `PROPOSED -> APPROVED` when distilled from a verified concept; mandatory readiness/refinement check before `APPROVED` if a `FEAT-*.md` was authored without a prior concept or if new assumptions surface during review/refinement)? -> *Decided: Implement as recommended — Conditional Refinement Gate (no mandatory post-distillation refinement loop when concept readiness passed; mandatory 7-dimension check before `APPROVED` for concept-less specs or review-discovered gaps).*

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-GOV-005-concept-pre-distillation-readiness-gate.md`:
- **Preview AC-1 (Mandatory Pre-Distillation Readiness Check / Vorprüfung)**: **Given** an approved or seemingly resolved `CONCEPT-*.md` draft (`0` unchecked `Q-*`) before `FEAT-*.md` generation, **When** `ContractSpecialist` or `Control` prepares distillation, **Then** it first executes the Pre-Distillation Readiness Check across all `FEATURE_SPEC_TEMPLATE.md` dimensions (User Story, Non-Goals, Contracts/Interfaces, Error/Boundary/State cases, Dependencies, Test Strategy, zero placeholders) before generating `FEAT-*.md`.
- **Preview AC-2 (Halt-and-Clarify on Discovered Gaps)**: **Given** a concept draft where the Vorprüfung uncovers any unstated assumption, missing Non-Goal, or ambiguous edge case, **When** distillation is requested, **Then** the agent halts `FEAT-*.md` creation, appends the discovered questions as `[ ] Q-x` to the concept's `## 5. Open Questions`, keeps the concept unarchived (`DRAFT`/`UNDER_REVIEW`), and asks the user to resolve them without guessing.
- **Preview AC-3 (Zero-Guess Distillation & Template/Instruction Sync)**: **Given** a concept draft that passes the Vorprüfung with all questions resolved, **When** distilled into `docs/features/FEAT-*.md`, **Then** every section of `FEATURE_SPEC_TEMPLATE.md` is populated strictly from decided concept facts without invented assumptions or post-hoc open questions, while keeping `AGENTS.md`/`rules/subagents.md` `<= 18,500 B` and `.github/instructions/` at 5 files.
- **Preview AC-4 (Conditional Refinement Gate & Track B Readiness)**: **Given** a `FEAT-*.md` authored directly without a prior concept (`Requirement > Impl`) or a review/refinement request that uncovers new assumptions, **When** checked before `APPROVED`, **Then** the agent runs the same 7-dimension readiness check without guessing (resolving new questions with the user before `APPROVED`), whereas Track A concepts verified by the Vorprüfung proceed directly to `PROPOSED` without redundant refinement loops, and Track B (`concept > impl`) runs the same readiness check (minus multi-feature split fields).
- **Preview AC-5 (Deterministic Script Gate, Frontmatter Hygiene & Eval Coverage)**: **Given** `scripts/inspect-feature-specs.ps1/.sh -CheckConceptReadiness`, updated eval cases in `evals/eval-cases.json`, and regression checks in `scripts/run-evals.ps1/.sh` and `scripts/test-skills.ps1/.sh` (including YAML frontmatter unquoted-colon validation), **When** executed, **Then** unready concepts return exit `1` (`status: "blocked"`), ready concepts pass, and 100% of test/eval assertions pass.

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B (Standard Feature — Governance Templates, Skill Specs, Optional Script Check, Evals & Tests)`
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco: GPT-6.1 Terra (Medium) / GPT-6.2 Sol (Low) | Quality: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-18 | `DRAFT` | Initial concept outline for Concept Pre-Distillation Readiness Gate (`Q-1..Q-5` open) | User / Agent |
| 2026-12-18 | `UNDER_REVIEW` | Resolved `Q-1..Q-4` (both semantic + script check, 7 baseline dimensions, strict halt & write-back to concept, `Non-Goals` + Readiness Checklist + Track B); refined `Q-5` recommendation and added `Q-6` (Conditional Refinement Gate) | User / Agent |
| 2026-12-18 | `APPROVED` | Resolved `Q-5` and `Q-6` per recommendation (`<= 50 B` `AGENTS.md` hook + Conditional Refinement Gate); approved for distillation into `FEAT-GOV-005` | User / Agent |
