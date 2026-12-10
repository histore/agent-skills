# Feature Specification: `AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Capabilities and Live Model Catalog Alignment`

```yaml
---
id: FEAT-CLI-003
title: "AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Capabilities and Live Model Catalog Alignment"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.10.0"
scope: "CLI" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: ["FEAT-CLI-001", "FEAT-CLI-002", "FEAT-EFF-002"]
---
```

> **Specification Path**: `docs/features/FEAT-CLI-003-agy-1-5-28-app-2-39-copilot-cli-1-0-124-capabilities-and-live-model-catalog-alignment.md`  
> **Parent Hub / Index**: [../ROADMAP.md](../ROADMAP.md)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Aligns the `agent-skills` Single Source of Truth ([../../rules/model-tiers.json](../../rules/model-tiers.json)), model detection scripts (`detect-models.ps1/.sh`), Copilot custom agent profiles, and compact governance docs with the live capabilities of **Antigravity CLI `1.5.28` / App `2.39.0` / SDK `0.1.24`** and **GitHub Copilot CLI `1.0.124`**. Fixes three verified defects (`[K1]`–`[K3]`) in AGY model matching and Copilot catalog coverage while integrating high-ROI native platform features (`[V1]`–`[V2]`) within the `14–18.5 KB` Frozen Prefix budget and `1 + 5` V2 architecture.

---

## 2. User Story
> **As a** developer using `agent-skills` across Google Antigravity and GitHub Copilot CLI/IDE,  
> **I want** accurate live model family detection, complete GA catalog coverage, and native integration of current CLI orchestration, effort, budget, and worktree capabilities,  
> **so that** Eco/Quality routing picks the right live models without quota waste or obsolete fallbacks.

---

## 3. Acceptance Criteria (Given-When-Then)

- [x] **AC-1 (`[K1]` `detect-models` Token-Boundary Regex Fix)**: **Given** `scripts/detect-models.ps1` and `scripts/detect-models.sh`, **When** probing live `agy models` output containing both `gemini-4-neon-low` and `gemini-4-hydrogen-low`, **Then** the `mini` matcher uses a token boundary (`(^|[-_])mini`) instead of bare `mini`, so `active_model_mapping.tier_4_deterministic` resolves to `gemini-4-hydrogen-low` rather than matching the `mini` substring inside `gemini-4-neon-low`.
- [x] **AC-2 (`[K2]` Universal `gemini-4-hydrogen` AGY Eco Prioritization)**: **Given** [../../rules/model-tiers.json](../../rules/model-tiers.json) and `scripts/detect-models.ps1/.sh`, **When** resolving AGY Eco models (both live `agy models` and offline fallback), **Then** `gemini-4-hydrogen-low` (`profile_a`) and `gemini-4-hydrogen-medium` (`profile_b`) take precedence over Enterprise-only `gemini-3.8-flash-*` (keeping `3.8-flash` as Enterprise fallback), eliminating generic `"flash"` fallbacks on live Pro/Ultra AGY sessions.
- [x] **AC-3 (`[K3]` Copilot `model_catalog` Live GA Alignment)**: **Given** [../../rules/model-tiers.json](../../rules/model-tiers.json) (`platform_preferences.copilot.model_catalog`), **When** evaluating GA models from `docs.github.com/en/copilot/reference/ai-models/supported-models`, **Then** `claude-fable-5.2` (verified `$8.00` input / `$0.20` cached / `$40.00` output, 30-day retention note) and `grok-4.7` (including Copilot Pro availability annotation and verified/flagged rate metadata) are registered in `model_catalog` without re-introducing retired models.
- [x] **AC-4 (`[V1]` Copilot CLI `1.0.124` Native Capabilities & Agent Effort)**: **Given** [../../rules/model-tiers.json](../../rules/model-tiers.json), `.github/agents/*.agent.md`, [../../AGENTS.md](../../AGENTS.md), [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md), and [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), **When** operating in Copilot CLI `1.0.124+`, **Then** Auto-Tiers (`--auto-tier efficiency|balance|intelligence`), Copilot Fusion (`--model fusion --fusion-tier standard|high|max`), CLI flags (`--reasoning-effort`, `--max-ai-credits` / `/limits`, `--usage-output-file`), native worktree/rewind commands (`/worktree`, `/fork worktree`, `/rewind`), built-in reviews (`/review`, `/security-review`, `/rubber-duck`), and `reasoning-effort:` frontmatter on specialist `.agent.md` profiles are integrated without splitting the `1 + 5` V2 roles.
- [x] **AC-5 (`[V2]` AGY `1.5.28` / App `2.39.0` Native Capabilities & Dual-Client Skill Precedence)**: **Given** [../../rules/model-tiers.json](../../rules/model-tiers.json), [../../AGENTS.md](../../AGENTS.md), [../../rules/subagents.md](../../rules/subagents.md), [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), and [../../COMMON_WORKFLOWS.md](../../COMMON_WORKFLOWS.md), **When** operating in AGY `1.5.28+` / App `2.39.0+`, **Then** 4-tier AGY orchestration (`invoke_subagent`, `/boost`, `/swarm`, `/teamwork`), `update_steps` live checklist, `/fork` / worktree forking, `--mode` (`accept-edits|auto|plan`), `--json-schema`, `usageIndicators`, BYOK personal Gemini API keys, `Orchestrator` Planner+Executor selection, and the AGY `v1.5.16+` `~/.agents/skills` discovery precedence note (`~/.gemini` wins on collision) are accurately documented.
- [x] **AC-6 (Frozen Prefix Byte-Budget, Cross-OS Parity & Audit Ratchet)**: **Given** updated governance files, `scripts/test-skills.ps1/.sh`, and `evals/eval-cases.json`, **When** running `test-skills`, `run-evals`, and `lint-docs`, **Then** `AGENTS.md` and `rules/subagents.md` remain within `<= 18.5 KB` (`< 24,000 B`), `run-evals` passes 100%, and `test-skills.ps1/.sh` deterministically verifies all `[K1]`–`[K3]` and `[V1]`–`[V2]` invariants on Windows and Linux.

---

## 4. Non-Goals / Out of Scope
- Splitting the saturated `1 + 5` V2 capability pack structure (`ask-control` + 5 specialists) for `/boost`, `/teamwork`, `/fleet`, or `/review`.
- Removing deliberate Zero-Reload parallel rules between [../../AGENTS.md](../../AGENTS.md) and [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md).
- Re-expanding compact reference tables into verbose prose that pushes Frozen Prefix files above `18.5 KB`.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Governance SSOT ([../../rules/model-tiers.json](../../rules/model-tiers.json)), zero-token scripts (`scripts/detect-models.*`, `scripts/test-skills.*`), and Copilot custom agents (`.github/agents/*.agent.md`).
- **Clean Architecture & Two-Zone Cache Boundaries**: Keep Zone 1 Frozen Prefix files byte-stable and compact (`<= 18.5 KB` target, `< 24,000 B` AGY per-file cap, `< 20,000` tokens aggregate AGY rules budget).
- **Cross-OS & PowerShell 5.1 Parity**: Identical CLI/JSON behavior across `.ps1` (PS 5.1 + `pwsh`) and `.sh` (`bash`); all PowerShell examples enforce `-NoProfile`.
- **Relative Paths & Line Endings**: Strictly relative links in `*.md` and OS-native line endings (`CRLF` on Windows, `LF` on Linux/macOS).

---

## 6. Implementation & Phasing Details
- **Phase**: `1`
- **Estimated Complexity**: `Profile B (Standard)` (Eco: `gpt-6.1-terra-medium` / `gemini-4-hydrogen-low`; Quality: `gpt-6.2-sol-medium` / `gemini-4-neon-medium` with local `test-skills` & `run-evals` verifiers)
- **Prerequisites / Dependencies**: `FEAT-CLI-001`, `FEAT-CLI-002`, `FEAT-EFF-002`
- **Implementation Plan**:
  1. Update [../../rules/model-tiers.json](../../rules/model-tiers.json) (`[K2]`, `[K3]`, `[V1]`, `[V2]`).
  2. Patch `scripts/detect-models.ps1` & `scripts/detect-models.sh` (`[K1]`, `[K2]`).
  3. Update `.github/agents/*.agent.md` (`reasoning-effort:`) and compactly sync [../../AGENTS.md](../../AGENTS.md), [../../rules/subagents.md](../../rules/subagents.md), [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md), [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), and [../../COMMON_WORKFLOWS.md](../../COMMON_WORKFLOWS.md) within `<= 18.5 KB`.
  4. Add Audit Ratchet assertions and eval coverage in `scripts/test-skills.ps1/.sh` and `evals/eval-cases.json`, then verify with `run-fast-gate` / `test-skills` / `run-evals`.

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/run-evals.ps1`, `scripts/run-evals.sh`, `scripts/lint-docs.ps1`
- **Test Types**: Deterministic script parity, regex boundary unit assertions, byte-budget assertions, and eval invariants
- **Associated Commits / PRs**: Pending implementation

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-10 | `PROPOSED` | Initial feature specification authored from `ask-skill-auditor` Rules A1–A10 + Section 5 evolution audit | User / SkillAuditor |
| 2026-12-10 | `IMPLEMENTED` | Implemented AC-1..AC-6 across `rules/model-tiers.json`, `scripts/detect-models.ps1/.sh`, `.github/agents/*.agent.md`, governance docs, `evals/eval-cases.json`, and `scripts/test-skills.ps1/.sh` | Control |
