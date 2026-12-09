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
Introduces a lightweight, cache-aware context hygiene policy (`keep` silent default vs. `/compact` vs. `/clear` / new conversation) for `ask-control`, specialists, and GitHub Copilot Sequential Persona Mode. To avoid unstable heuristic guessing (token counts or speculative "bloat" judgments), `Context Hint:` recommendations are emitted **only when recommending a model switch**, choosing `/compact` vs. `/clear` based on the **next expected step**:
1. **Eliminate Unstable Speculative Hints**: Remain silent (`keep`) on all normal turns where no model switch is recommended—never guess unobservable token counts (`272k`) or emit standalone `keep`/`compact`/`clear` banners mid-flow.
2. **Preserve KV-Cache & Align Context on Model Switches**: When a model switch is explicitly recommended (e.g., Quota Protection Gate, Concept Planning/Implementation transition, Complexity-Overflow Gate, `FEAT-*.md` boundary, or `HANDOVER` reset), pair it with a deterministic 1-line `Context Hint:` matching the next expected step.

---

## 2. User Story
> **As an** AI developer or orchestrator working across multi-turn sessions,  
> **I want** `Context Hint:` recommendations (`compact` vs. `clear`) emitted strictly alongside recommended model switches based on the next expected step,  
> **so that** normal turns remain silent and cache-warm without inconsistent heuristic noise, while model transitions use the right context strategy.

---

## 3. Decision Matrix & Dual-Client Mapping

| Signal / Situation | Recommended Model Switch? | Next Expected Step | Recommended Action | Antigravity (AGY) | GitHub Copilot CLI / IDE | Rationale |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Normal turn, Profile 0/A, active in-flight flow, or ready for `git commit` / `git push` | **No** | Same session / commit / push | **`keep` (Silent)** | No hint emitted | No hint emitted | Avoids unstable heuristic guessing and preserves warm KV-cache |
| Model switch recommended (e.g., tier/effort change within same task or `Complexity-Overflow` continuation) | **Yes** | **Continues the same active task** | **`compact` (1-line hint)** | `Context Hint: /compact` (`agy conversations compact` offline) | `Context Hint: /compact` | Retains compacted task state without raw noise (never before `commit`/`push`) |
| Model switch recommended (e.g., Concept -> Impl, `FEAT-*.md` boundary, model-family change, or `HANDOVER` after 2 failed cycles) | **Yes** | **New phase / task / boundary / `HANDOVER` reset** | **`clear` (1-line hint)** | `Context Hint: /clear (new conversation in AGY)` | `Context Hint: /clear` (or new thread) | Drops stale context and avoids cold-cache re-ingestion on the new model |

---

## 4. Acceptance Criteria (Given-When-Then)
- [x] **AC-1 (Silent Default Without Model Switch)**: **Given** any normal turn without a recommended model switch (Profile 0/A/B/C, active `Developer` -> `Verifikation` -> `CommitManager` flows), **When** concluding the turn, **Then** the agent defaults silently to `keep` and emits **no** `Context Hint:` banner.
- [x] **AC-2 (Anti-Pattern Guardrail Before Final Lifecycle Step)**: **Given** an approved or verified implementation whose next logical operation is a final small Git step (e.g., `git commit` or `git push`), **When** concluding the turn, **Then** `/compact` is **not** recommended so the warm KV-cache and exact diff context remain intact.
- [x] **AC-3 (Targeted `/compact` on Model Switch for Same-Task Continuation)**: **Given** a recommended model switch where the next expected step continues the **same** active task/thread, **When** presenting the switch recommendation, **Then** the agent outputs a single concise `Context Hint: /compact — <reason>` line (noting `agy conversations compact` offline in AGY).
- [x] **AC-4 (Targeted `/clear` / New Session on Model Switch for New Phase or `HANDOVER`)**: **Given** a recommended model switch where the next expected step starts a new phase/task/`FEAT-*.md` boundary, switches model families (e.g., Concept/Planning -> Implementation), or triggers a `HANDOVER` reset after 2 failed cycles, **When** presenting the switch recommendation, **Then** the agent outputs a single concise `Context Hint: /clear (new conversation in AGY) — <reason>` line.
- [x] **AC-5 (Prompt Budget & SSOT Synchronization)**: **Given** updates to [../../rules/model-tiers.json](../../rules/model-tiers.json), [../../AGENTS.md](../../AGENTS.md), [../../rules/subagents.md](../../rules/subagents.md), [../../skills/ask-control/SKILL.md](../../skills/ask-control/SKILL.md), [../../skills/ask-contract-specialist/SKILL.md](../../skills/ask-contract-specialist/SKILL.md), [../../.github/instructions/concepts.instructions.md](../../.github/instructions/concepts.instructions.md), and [../../.github/copilot-instructions.md](../../.github/copilot-instructions.md), **When** running validation checks, **Then** all files remain SSOT-consistent, `AGENTS.md` stays within the `<= 18.5 KB` sweet spot, and AGY aggregate rules remain within the 20,000-token budget.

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
| 2026-12-09 | `IMPLEMENTED` | Removed unstable standalone heuristic hints; scoped `Context Hint:` strictly to recommended model switches (`/compact` vs. `/clear` by next expected step) | User / Control |
