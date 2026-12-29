# Concept & RFC Draft: `<Concept Title>`

```yaml
---
id: CONCEPT-<SCOPE>-XXX
title: "<Concept Title>"
status: DRAFT # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "<SCOPE>" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-<SCOPE>-XXX"
author: "<Author>"
created: "<YYYY-MM-DD>"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-<SCOPE>-XXX-<slug>.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-<SCOPE>-XXX.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: `<What problem does this solve? What is the current limitation or business need?>`
- **Actors & User Value**: `<Who are the target actors/consumers, and what measurable outcome does this deliver?>`
- **Desired Outcome**: `<What does success look like once this concept is realized?>`

### Non-Goals / Out of Scope
Explicitly bound the concept scope so distillation does not guess or over-scope:
- `<Explicitly excluded functionality or boundary>`
- `<Deferred integration or out-of-scope phase>`

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: `<Summary of primary approach>`
- **Pros**:
  - `<Advantage 1>`
  - `<Advantage 2>`
- **Cons / Risks**:
  - `<Trade-off or complexity factor>`

### Approach B (Alternative)
- **Description**: `<Summary of alternative approach>`
- **Pros / Cons**: `<Why was this deferred or rejected in favor of A?>`

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer / Module**: `<Domain Core | Application Contracts | Adapters | Infrastructure — target module(s)>`
- **Clean Architecture Invariants**: Core logic remains independent of external frameworks and drivers.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden.
- **Data / API / CLI Contracts & Interfaces**: `<Key schemas, flags, DTOs, endpoints, or data contracts>`
- **Error, Boundary, Concurrency & State Rules**: `<Failure modes, RFC 7807 / exit codes, edge cases, locking/async or state transitions>`
- **Dependencies & Phasing Constraints**: `<Prerequisites, depended-on FEAT/REQ IDs, or external constraints>`

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: Foundation & Core Contracts (MVP)
- **Scope & Deliverables**: `<Domain entities, contracts/interfaces, core business logic, initial unit tests>`
- **Target Feature(s)**: `FEAT-<SCOPE>-001`
- **Exit Criteria / DoD**: `<Core unit tests passing 100%, fast-gate clean>`

### Phase 2: Feature Integration & Adapters
- **Scope & Deliverables**: `<Adapters, external drivers, UI/CLI integration, integration tests>`
- **Target Feature(s)**: `FEAT-<SCOPE>-002`
- **Exit Criteria / DoD**: `<Integration tests green, end-to-end data flow verified>`

### Phase 3: Rollout, Migration & Hardening
- **Scope & Deliverables**: `<Migrations, telemetry, performance optimization, documentation, release tagging>`
- **Target Feature(s)**: `FEAT-<SCOPE>-003`
- **Exit Criteria / DoD**: `<Full regression passed, zero broken links/docs, user sign-off>`

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Blocking items (`[P1-BLOCKER]` and `[P2-DECISION]`) requiring user clarification or design decision before distillation (no round limit — convergence is gated strictly by priority):
- [ ] **Q-1 `[P1|P2]`**: `<Open question regarding ambiguous business logic or boundary condition — Recommended: ...>`
- [ ] **Q-2 `[P1|P2]`**: `<Trade-off decision requiring user confirmation — Recommended: ...>`
- [ ] **Q-3 `[P1|P2]`**: `<Integration point or dependency constraint — Recommended: ...>`

### Deferred Decisions & Safe Defaults (Non-Blocking)
Low-priority `[P3-LOW / DEFERRED]` items (internal naming, formatting, logging wording, micro-edge cases with an obvious safe default, or speculative out-of-scope nuances) recorded as plain bullets without `[ ]` checkboxes so they **never** block distillation:
- **`[P3]` `<Topic>`** — *Default*: `<Safe default applied>` | *Rationale*: `<Why non-blocking / low-priority>`

### Pre-Distillation Readiness Checklist
All 7 dimensions must be checked (`[x]`) before Track A (`FEAT-*.md`) distillation or Track B implementation (multi-feature split fields optional for Track B):
- [ ] **1. Actors & User Story**: Concrete actors/consumers, problem context, and desired outcome are defined.
- [ ] **2. Non-Goals / Out of Scope**: Explicit scope boundaries and exclusions are documented.
- [ ] **3. Data / API / CLI Contracts**: Schemas, interfaces, flags, payloads, and DTOs are concrete without guessing.
- [ ] **4. Error, Boundary, Concurrency & State Rules**: Failure handling, edge cases, exit/HTTP codes, and state transitions are specified.
- [ ] **5. Dependencies, Phasing & Target Module**: Prerequisites, target layer/module, and phased execution plan are resolved.
- [ ] **6. Testable Preview ACs & Verification Strategy**: Given-When-Then preview ACs (happy path + error/boundary) and target test/eval suites are concrete.
- [ ] **7. Zero Open Questions & Zero Placeholders**: All `[ ] Q-*` are resolved (`[x]`) and zero `TBD` or `<placeholder>` tokens remain outside code spans.

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-<SCOPE>-XXX.md`:
- **Preview AC-1 (Happy Path)**: Given `<precondition>`, When `<trigger>`, Then `<result>`.
- **Preview AC-2 (Boundary / Error Case)**: Given `<invalid input>`, When `<action>`, Then `<graceful error>`.
- **Target Verification Strategy**: `<Target test suite, deterministic gates, and test types (unit / integration / eval)>`

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `<Profile A | Profile B | Profile C (prefer splitting into Profile B phases)>`
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High) — or Gemini 4 Carbon (Medium) via manual escalation for fact-sensitive research`
- **Implementation & Verification (with local verifier)**: `Eco (safe, longer duration/phased): <Profile A: GPT-6.1 Terra (Low) | Profile B: GPT-6.1 Terra (Medium) | Profile C: Split into Profile B phases> | Quality (safe, faster first-pass): <Profile A/B: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium) | Unsplit Profile C: GPT-6.2 Sol (High) <=272k or Gemini 4 Neon (High) >272k>`

---

## 7. Revision & Discussion History
Track review rounds here (no new YAML frontmatter field needed):
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| <YYYY-MM-DD> | `DRAFT` | Initial concept outline | User / Agent |
