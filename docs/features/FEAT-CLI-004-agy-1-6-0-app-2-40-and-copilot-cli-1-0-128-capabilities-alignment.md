# Feature Specification: `AGY 1.6.0 / App 2.40 and Copilot CLI 1.0.128 Capabilities Alignment`

```yaml
---
id: FEAT-CLI-004
title: "AGY 1.6.0 / App 2.40 and Copilot CLI 1.0.128 Capabilities Alignment"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.21.0"
scope: "CLI" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: ["FEAT-CLI-003"]
---
```

> **Specification Path**: `docs/features/FEAT-CLI-004-agy-1-6-0-app-2-40-and-copilot-cli-1-0-128-capabilities-alignment.md`  
> **Parent Hub / Index**: [../ROADMAP.md](../ROADMAP.md)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Aligns the `agent-skills` Single Source of Truth ([../../rules/model-tiers.json](../../rules/model-tiers.json)), workflow documentation ([../../COMMON_WORKFLOWS.md](../../COMMON_WORKFLOWS.md)), and byte-neutral version markers in Frozen Prefix files with **Antigravity CLI `1.6.0` / App `2.40`** (`agy agentview`, `agy server`, `/detach`, `--hub`, `agy /changelog --print`) and **GitHub Copilot CLI `1.0.128`** (Agent Plugins 1.1 portable hooks), while preserving the `1 + 5` V2 architecture and `<= 18,500 B` Frozen Prefix budget.

---

## 2. User Story
> **As a** developer using `agent-skills` across Google Antigravity and GitHub Copilot CLI/IDE,  
> **I want** accurate SSOT capability metadata and workflow references for AGY `1.6.0` / App `2.40` and Copilot CLI `1.0.128`,  
> **so that** detached/background CLI sessions and portable plugin hooks are reflected accurately without bloating the Frozen Prefix.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (AGY 1.6.0 / App 2.40 SSOT & Workflow Alignment)**: **Given** [../../rules/model-tiers.json](../../rules/model-tiers.json) (`platform_preferences.antigravity.native_capabilities` / CLI options) and [../../COMMON_WORKFLOWS.md](../../COMMON_WORKFLOWS.md), **When** inspecting AGY capabilities and workflows, **Then** `agy agentview`, `agy server` + `/detach`, `--hub`, `agy /changelog --print`, and `AGY 1.6.0+ / App 2.40+` are registered accurately without modifying model tiers.
- [x] **AC-2 (Copilot CLI 1.0.128 Alignment)**: **Given** [../../rules/model-tiers.json](../../rules/model-tiers.json) (`platform_preferences.copilot.native_capabilities`) and [../../COMMON_WORKFLOWS.md](../../COMMON_WORKFLOWS.md), **When** inspecting Copilot CLI capabilities, **Then** `agent_plugins_1_1` (portable agent hooks) and `Copilot CLI 1.0.128+` are documented alongside existing `.github/hooks/` `PreToolUse` guardrails.
- [x] **AC-3 (Byte-Neutral Frozen Prefix Version Sync & Budget Guard)**: **Given** [../../AGENTS.md](../../AGENTS.md), [../../rules/subagents.md](../../rules/subagents.md), [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md), and [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), **When** updating version markers in-place (`1.5.28+` -> `1.6.0+`, `2.39+` -> `2.40+`, `1.0.124+` -> `1.0.128+`), **Then** net byte growth in `AGENTS.md` is `0` bytes (`<= 18,500 B`) and `rules/subagents.md` remains `<= 18,500 B`.
- [x] **AC-4 (Deterministic Regression Coverage & Relative Links)**: **Given** updated `scripts/test-skills.ps1/.sh` and `evals/eval-cases.json`, **When** running `test-skills`, `run-evals`, `lint-docs`, and `scan-guardrails`, **Then** all checks pass 100% with 0 broken relative links and 0 absolute paths.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Adding Copilot Agent Plugins 1.1 manifest generation/export to `setup-agent-skills.ps1/.sh` (deferred unless requested separately).
- Modifying Gemini 4 (`Neon`, `Carbon`, `Hydrogen`, `Orchestrator`) or Copilot `model_catalog` pricing/tiers.
- Splitting the saturated `1 + 5` V2 capability pack structure (`ask-control` + 5 specialists) or adding prose that pushes `AGENTS.md` above `18,500 B`.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Layer 1 Governance SSOT ([../../rules/model-tiers.json](../../rules/model-tiers.json), [../../COMMON_WORKFLOWS.md](../../COMMON_WORKFLOWS.md), Frozen Prefix version markers), Layer 3 Validation (`scripts/test-skills.ps1/.sh`), Layer 4 Evals (`evals/eval-cases.json`).
- **Clean Architecture Boundaries**: Declarative SSOT (`rules/model-tiers.json`) remains the single source of truth; scripts read capabilities dynamically without hardcoding platform prose.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. Existing `PreToolUse` safety hooks (`hook-pre-tool-guard.ps1/.sh`) remain mandatory.
- **Data Model & Contracts**: `platform_preferences.antigravity.native_capabilities` and `platform_preferences.copilot.native_capabilities` in [../../rules/model-tiers.json](../../rules/model-tiers.json); `AGENTS.md` and `rules/subagents.md` strictly `<= 18,500 B`.

---

## 6. Implementation & Phasing Details
- **Phase**: `1`
- **Estimated Complexity**: `Profile B (Standard)` (Eco: `gpt-6.1-terra-medium` / `gemini-4-hydrogen-medium`; Quality: `gpt-6.2-sol-medium` / `gemini-4-neon-medium`)
- **Prerequisites / Dependencies**: `FEAT-CLI-003`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/run-evals.ps1`, `scripts/run-evals.sh`, `scripts/lint-docs.ps1`, `scripts/scan-guardrails.ps1`
- **Test Types**: Deterministic SSOT assertions, byte-budget assertions (`<= 18,500 B`), relative-link linting, and synthetic eval benchmarks
- **Associated Commits / PRs**: `<Filled upon implementation>`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-19 | `PROPOSED` | Distilled from approved `CONCEPT-CLI-001` | User / Agent |
| 2026-12-19 | `IMPLEMENTED` | Aligned SSOT, COMMON_WORKFLOWS, Frozen Prefix version markers, evals (`EVAL-CLI-004`), and tests (`test-skills` Step 69) | User / Agent |
