# Feature Specification: Cache-Aware Context Hygiene & Compaction/Reset Recommendations

```yaml
---
id: FEAT-EFF-002
title: "Cache-Aware Context Hygiene & Compaction/Reset Recommendations"
phase: 1
status: IMPLEMENTED
target_release: "v0.9.0"
scope: "EFFICIENCY"
depends_on: ["FEAT-EFF-001", "FEAT-CLI-002"]
---
```

> **Specification Path**: `docs/features/FEAT-EFF-002-cache-aware-context-hygiene.md`  
> **Parent Hub / Index**: [../ROADMAP.md](../ROADMAP.md)

## 1. Executive Summary & Objective
Introduces a lightweight, cache-aware post-task recommendation policy (`keep` vs. `/compact` vs. `/clear` / new conversation) for `ask-control` and GitHub Copilot Sequential Persona Mode. The policy balances two competing efficiency goals:
1. **Prevent Context Bloat & Poisoning**: Prompt users to compact or reset stale threads when heavy debug logs, superseded searches, or completed tasks would otherwise pollute subsequent turns.
2. **Prevent Unnecessary KV-Cache Rebuilds**: Remain silent (`keep`) during cohesive multi-step workflows and before final small actions (such as `git commit`), because `/compact` rewrites conversation history and forces a dynamic-tail cache rebuild.

---

## 2. User Story
> **As an** AI developer or orchestrator working across multi-turn sessions,  
> **I want** concise, context- and cache-aware recommendations on whether to keep the thread, run `/compact`, or start a fresh session (`/clear` / new conversation),  
> **so that** KV-cache discounts (75–90%) are preserved during active tasks while stale context is pruned cleanly at task boundaries.

---

## 3. Decision Matrix & Dual-Client Mapping

| Signal / Situation | Likely Next Operation | Recommended Action | Antigravity (AGY) | GitHub Copilot CLI / IDE | Rationale |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Clean thread or active in-flight flow (e.g., TDD -> Verification -> Commit) | Same task / immediate next step | **`keep` (Silent)** | No hint emitted | No hint emitted | Preserves warm KV-cache & exact code details |
| Verified change ready for final small Git step | `git commit` / `git push` | **`keep` (Silent)** | No hint emitted | No hint emitted | Avoids destructive cache rebuild right before final step |
| Same task continues, but heavy log/search noise, failed debug loops, or near 272k input gate | Further iterations on same task | **`compact` (1-line hint)** | Suggest `/compact` (`agy conversations compact` offline) | Suggest `/compact` | Amortizes one-time cache rebuild across remaining turns |
| Task completed (e.g., committed/PR merged/analysis done) or severe context poisoning | Unrelated new task / module | **`clear` (1-line hint)** | Suggest starting a new conversation | Suggest `/clear` or new thread | Drops all stale task payload instead of paying to carry it forward |

---

## 4. Acceptance Criteria (Given-When-Then)
- [x] **AC-1 (Silent Default & KV-Cache Preservation)**: **Given** a Profile 0 response, a clean Profile A tweak, or an active in-flight workflow (`Developer` -> `Verifikation` -> `CommitManager`), **When** concluding the turn, **Then** the agent defaults to `keep` and emits **no** compaction/reset banner.
- [x] **AC-2 (Anti-Pattern Guardrail Before Final Lifecycle Step)**: **Given** an approved or verified implementation whose next logical operation is a final small Git step (e.g., `git commit` or `git push`), **When** concluding the turn, **Then** `/compact` is **not** recommended so the warm KV-cache and exact diff context remain intact.
- [x] **AC-3 (Targeted `/compact` Recommendation)**: **Given** continued work on the **same** task after substantial context bloat (multiple failed debug loops, large tool/log outputs, or approaching the 272k input threshold), **When** concluding a milestone, **Then** the agent outputs a single concise `Context Hint:` line recommending `/compact` (or `agy conversations compact` offline in AGY) with a brief trade-off note.
- [x] **AC-4 (Targeted Reset / New Session Recommendation)**: **Given** a completed task lifecycle (e.g., after commit, PR, or standalone analysis) where the likely next operation starts an unrelated topic, or when severe context poisoning occurred, **When** concluding the turn, **Then** the agent outputs a single concise `Context Hint:` line recommending a fresh session (`new conversation` in Antigravity; `/clear` or new thread in Copilot CLI).
- [x] **AC-5 (Prompt Budget & SSOT Synchronization)**: **Given** updates to [../../rules/model-tiers.json](../../rules/model-tiers.json), [../../AGENTS.md](../../AGENTS.md), [../../rules/subagents.md](../../rules/subagents.md), [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), and [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md), **When** running validation checks, **Then** all files remain SSOT-consistent, `AGENTS.md` stays within the `<= 18.5 KB` sweet spot, and AGY aggregate rules remain within the 20,000-token budget.

---

## 5. Non-Goals / Out of Scope
- Mandatory per-turn token-counting scripts or blocking hooks after every response (adds turn latency and tool overhead).
- Autonomous/silent execution of `/compact` or session resets without user intent.
- Splitting the saturated `1 + 5` V2 role architecture (`ask-control` + 5 On-Demand Specialists).

---

## 6. Architecture & Technical Constraints
- **Single Source of Truth**: Declarative `context_hygiene_policy` in [../../rules/model-tiers.json](../../rules/model-tiers.json) under `execution_modes.compound_execution`.
- **Observability Boundary**: LLMs evaluate semantic task boundaries, noise accumulation, and likely next operations heuristically; exact token counts and provider KV-cache TTL expiry remain external unless surfaced by client telemetry.
- **Two-Zone Prompt Cache Alignment**: Policy rules belong in Zone 1 (Static Frozen Prefix) in ultra-compact form; runtime hints appear strictly in Zone 2 output only when triggered.
- **Relative Paths & OS-Native Line Endings**: All markdown links use relative paths; line endings match OS conventions (`CRLF` on Windows, `LF` on Linux/macOS).

---

## 7. Implementation & Phasing Details
- **Phase 1 (Specification)**: Authored `FEAT-EFF-002` spec and registered it in [../ROADMAP.md](../ROADMAP.md).
- **Phase 2 (SSOT & Governance)**: Added `context_hygiene_policy` to [../../rules/model-tiers.json](../../rules/model-tiers.json) and synced rules into [../../AGENTS.md](../../AGENTS.md), [../../rules/subagents.md](../../rules/subagents.md), [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), and [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md).
- **Phase 3 (Optional Telemetry Signals)**: Extended `scripts/record-telemetry.ps1`/`.sh` (`-ContextAction`, `-EstimatedInputTokens`, `-IdleSeconds`) and `scripts/show-telemetry.ps1`/`.sh` (`context_hygiene_summary`).
- **Phase 4 (Verification & Evals)**: Added `EVAL-EFF-005`..`EVAL-EFF-008` in [../../evals/eval-cases.json](../../evals/eval-cases.json), assertions in `scripts/run-evals.ps1`/`.sh` and Section 61 in `scripts/test-skills.ps1`/`.sh`, and synchronized `docs/.spec-state.json`.

---

## 8. Revision & Delta History
| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-04 | `PROPOSED` | Initial Phase 1 specification for cache-aware context hygiene recommendations | User / Control |
| 2026-12-04 | `IMPLEMENTED` | Completed Phases 2–4: SSOT policy, telemetry context-hygiene signals, evals, and parity checks | User / Control |
