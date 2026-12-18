# Concept & RFC Draft: `AGY 1.6.0 / App 2.40 & Copilot CLI 1.0.128 Capabilities Alignment`

```yaml
---
id: CONCEPT-CLI-001
title: "AGY 1.6.0 / App 2.40 & Copilot CLI 1.0.128 Capabilities Alignment"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "CLI" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-CLI-004"
author: "User / Agent"
created: "2026-12-19"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-CLI-001-agy-1-6-0-app-2-40-copilot-cli-1-0-128-capabilities-alignment.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-CLI-004.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: `rules/model-tiers.json`, `COMMON_WORKFLOWS.md`, and client governance docs currently reference `AGY 1.5.28+ / App 2.39+` and `Copilot CLI 1.0.124+`. Since then, **Antigravity CLI 1.6.0** (`agy agentview`, `agy server` + `/detach`, `--hub`, `agy /changelog --print`) / **App 2.40** and **GitHub Copilot CLI 1.0.128** (Agent Plugins 1.1 with portable agent hooks) have launched.
- **Actors & User Value**: Developers running `agent-skills` in AGY or Copilot CLI gain accurate references for headless/detached CLI sessions (`agy server`, `agy agentview`) and portable Copilot Agent Plugins 1.1 hooks without hitting obsolete CLI flags or exceeding the `18.5 KB` Frozen Prefix budget.
- **Desired Outcome**: Synchronize `rules/model-tiers.json` and `COMMON_WORKFLOWS.md` (plus byte-neutral or compact updates where needed) with AGY `1.6.0` / App `2.40` and Copilot CLI `1.0.128` capabilities while preserving the `1 + 5` V2 structure and Frozen Prefix byte caps.

### Non-Goals / Out of Scope
Explicitly bound the concept scope so distillation does not guess or over-scope:
- Splitting the saturated `1 + 5` V2 capability pack structure (`ask-control` + 5 specialists).
- Changing the Gemini 4 (`Neon`, `Carbon`, `Hydrogen`, `Orchestrator`) or Copilot `model_catalog` pricing/tiers (already aligned in `FEAT-CLI-003`).
- Rewriting `AGENTS.md` beyond its `18,500 B` CI budget (currently `18,396 B`, leaving `104 B` headroom).

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: Update [`rules/model-tiers.json`](../../../rules/model-tiers.json) (`platform_preferences.*.native_capabilities` / `native_commands`) and [`COMMON_WORKFLOWS.md`](../../../COMMON_WORKFLOWS.md) with AGY `1.6.0` / App `2.40` (`agy agentview`, `agy server`, `/detach`, `--hub`, `agy /changelog --print`) and Copilot CLI `1.0.128` (Agent Plugins 1.1 portable hooks), keeping `AGENTS.md` / `rules/subagents.md` / `.github/copilot-instructions.md` strictly within `<= 18,500 B` (via version-bump replacement only if needed). Optionally evaluate portable Agent Plugins 1.1 hook packaging in `setup-agent-skills` in a separate decision.
- **Pros**:
  - Zero risk of breaching the `18,500 B` Frozen Prefix ceiling (`AGENTS.md` stays `<= 18,500 B`).
  - Preserves 100% backward compatibility with existing `.github/hooks/` and `.agent/hooks.json` setups.
- **Cons / Risks**:
  - Portable Agent Plugins 1.1 packaging in `setup-agent-skills` would remain documentation-only unless explicitly approved in `Q-1`.

### Approach B (Alternative)
- **Description**: Expand `AGENTS.md`, `rules/subagents.md`, and `skills/ask-control/SKILL.md` with full CLI command cheat sheets for `agy server`, `agy agentview`, and Copilot Agent Plugins 1.1.
- **Pros / Cons**: Rejected because `AGENTS.md` has only `104 B` headroom under the `18,500 B` CI threshold and `COMMON_WORKFLOWS.md` already serves as the dedicated CLI cheat sheet.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer / Module**: Layer 1 Governance SSOT (`rules/model-tiers.json`), Layer 1/Docs (`COMMON_WORKFLOWS.md`, compact Frozen Prefix version tokens if needed), Layer 3 Validation (`scripts/test-skills.ps1/.sh`), and Layer 4 (`evals/eval-cases.json`, `scripts/run-evals.ps1/.sh`).
- **Clean Architecture Invariants**: Declarative SSOT (`rules/model-tiers.json`) remains the single source of truth; scripts read capabilities dynamically without hardcoding platform prose.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. Existing `PreToolUse` safety hooks (`hook-pre-tool-guard.ps1/.sh`) remain mandatory regardless of packaging format.
- **Data / API / CLI Contracts & Interfaces**: `rules/model-tiers.json` keys `platform_preferences.antigravity.native_capabilities`, `platform_preferences.copilot.native_capabilities`, and `COMMON_WORKFLOWS.md` overview table + Section 4 examples.
- **Error, Boundary, Concurrency & State Rules**: Frozen Prefix files (`AGENTS.md`, `rules/subagents.md`) must remain `<= 18,500 B` (`< 24,000 B` hard AGY cap). Markdown links remain strictly relative (`lint-docs.ps1`).
- **Dependencies & Phasing Constraints**: Builds on `FEAT-CLI-003`.

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: SSOT, Workflow Docs & Regression Assertions
- **Scope & Deliverables**: Update `rules/model-tiers.json`, `COMMON_WORKFLOWS.md` (and byte-neutral version tokens in Frozen Prefix docs if approved), plus `test-skills.ps1/.sh` and `evals/eval-cases.json` assertions.
- **Target Feature(s)**: `FEAT-CLI-004`
- **Exit Criteria / DoD**: `test-skills.ps1/.sh`, `run-evals.ps1/.sh` (`100%`), `lint-docs.ps1`, and Frozen Prefix `<= 18,500 B` checks pass.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Items requiring user clarification or design decision before distillation:
- [x] **Q-1**: Keep `FEAT-CLI-004` scoped to `rules/model-tiers.json` + `COMMON_WORKFLOWS.md` capability alignment + `test-skills`/`eval-cases` assertions (`Profile A/B`), deferring Copilot Agent Plugins 1.1 manifest export in `setup-agent-skills.ps1/.sh`. *(Approved by user)*
- [x] **Q-2**: Update version markers (`1.6.0+` / `App 2.40+` / `1.0.128+`) in-place across `AGENTS.md`, `rules/subagents.md`, `.github/copilot-instructions.md`, and `skills/ask-control/SKILL.md` with zero net byte growth, keeping `AGENTS.md` strictly `<= 18,500 B`. *(Approved by user)*

### Pre-Distillation Readiness Checklist
All 7 dimensions must be checked (`[x]`) before Track A (`FEAT-*.md`) distillation or Track B implementation (multi-feature split fields optional for Track B):
- [x] **1. Actors & User Story**: Concrete actors/consumers, problem context, and desired outcome are defined.
- [x] **2. Non-Goals / Out of Scope**: Explicit scope boundaries and exclusions are documented.
- [x] **3. Data / API / CLI Contracts**: Schemas, interfaces, flags, payloads, and DTOs are concrete without guessing.
- [x] **4. Error, Boundary, Concurrency & State Rules**: Failure handling, edge cases, exit/HTTP codes, and state transitions are specified.
- [x] **5. Dependencies, Phasing & Target Module**: Prerequisites, target layer/module, and phased execution plan are resolved.
- [x] **6. Testable Preview ACs & Verification Strategy**: Given-When-Then preview ACs (happy path + error/boundary) and target test/eval suites are concrete.
- [x] **7. Zero Open Questions & Zero Placeholders**: All `[x] Q-*` resolved and zero `TBD` or `<placeholder>` tokens remain outside code spans.

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-CLI-004.md`:
- **Preview AC-1 (AGY 1.6.0 / App 2.40 Alignment)**: Given `rules/model-tiers.json` and `COMMON_WORKFLOWS.md`, When checking `platform_preferences.antigravity.native_capabilities` and AGY workflow docs, Then `agy agentview`, `agy server` + `/detach`, `--hub`, and `agy /changelog --print` are documented accurately.
- **Preview AC-2 (Copilot CLI 1.0.128 Alignment & Byte Budget)**: Given `rules/model-tiers.json`, `COMMON_WORKFLOWS.md`, and Frozen Prefix files, When running `test-skills` and `run-evals`, Then Copilot CLI `1.0.128+` Agent Plugins 1.1 portable hook support is reflected and `AGENTS.md` / `rules/subagents.md` remain `<= 18,500 B`.
- **Target Verification Strategy**: `scripts/test-skills.ps1/.sh`, `scripts/run-evals.ps1/.sh`, `scripts/lint-docs.ps1`, and `scripts/scan-guardrails.ps1`.

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B (Standard)` (or `Profile A` if scoped strictly to SSOT + docs per `Q-1`)
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco: GPT-6.1 Terra (Medium) | Quality: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-19 | `DRAFT` | Initial concept outline from SkillAuditor Step 11 evolution check | User / Agent |
| 2026-12-19 | `APPROVED` | Resolved Q-1 (SSOT + COMMON_WORKFLOWS + tests/evals scope) and Q-2 (byte-neutral version tokens) | User |
