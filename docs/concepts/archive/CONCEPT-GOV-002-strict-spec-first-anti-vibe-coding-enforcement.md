# Concept & RFC Draft: `Strict Spec-First & Anti-Vibe-Coding Enforcement`

```yaml
---
id: CONCEPT-GOV-002
title: "Strict Spec-First & Anti-Vibe-Coding Enforcement"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-GOV-003"
author: "User / Agent"
created: "2026-12-17"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-GOV-002-strict-spec-first-anti-vibe-coding-enforcement.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-GOV-XXX.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: Currently, the toolkit documents two planning tracks (`Concept -> Feature Spec -> Implementation` and `Requirement/Feature -> Implementation`), but neither is strictly enforced. Advisory wording (`"proceeding directly if preferred"`) and an unguarded `Profile A` fast-track allow spontaneous "Vibe Coding" edits without prior specification, without checking existing docs for contradictions, and without updating affected documentation (`FEAT-*.md`, `docs/ROADMAP.md`, `REQUIREMENTS.md`, `ARCHITECTURE.md`) after implementation.
- **Desired Outcome**: Eliminate unspec'd Vibe Coding and documentation drift by combining a **Hard Spec-First Workflow Gate** (requiring an `APPROVED` spec/requirement before production code edits, with a scoped Bugfix-only exception that still enforces a mandatory Doc-Conflict-Check + Bugfix-Trace) with **Deterministic Script Gates** in `run-fast-gate` and `prepare-commit`.

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: Two-layer enforcement combining:
  1. **Hard Workflow Gate (`Control` & Frozen Prefix)**: Remove the `"proceeding directly if preferred"` bypass. Require `APPROVED` `FEAT-*.md` / `REQ-*` (via `Concept -> Feature -> Impl` or `Requirement -> Impl`) before any feature/enhancement code edit. Pure bugfixes may bypass Concept Drafting only after a mandatory **Doc-Conflict-Check** against existing specs/architecture and an explicit **Bugfix-Trace** (RCA + failing test).
  2. **Deterministic Gate Enforcement (`run-fast-gate.ps1/.sh` & `prepare-commit.ps1/.sh`)**:
     - Block executable code changes that lack an active `APPROVED` / `IN_PROGRESS` `FEAT-*.md` (or `REQ-*`) unless explicitly scoped as a verified bugfix (`-Bugfix` / `fix:` trace with doc-conflict check).
     - Enforce **Doc-Sync Completeness** at commit/gate time: if executable code or architectural contracts changed, verify corresponding updates to the active `FEAT-*.md` (status/ACs), `docs/ROADMAP.md`, or `ARCHITECTURE.md` / `docs/architecture/modules/*.md` (no silent doc drift).
- **Pros**:
  - Prevents Vibe Coding and doc contradictions before code is written.
  - Preserves fast turnaround for genuine bugfixes without sacrificing doc consistency.
  - Zero extra `PreToolUse` friction on exploratory/doc edits while locking down `run-fast-gate` and `prepare-commit` deterministically.
- **Cons / Risks**:
  - Adds a mandatory approval pause before spontaneous feature implementation.
  - Requires keeping `AGENTS.md` and `rules/subagents.md` within the 24 KB Antigravity rule cap (target 14–18.5 KB).

### Approach B (Alternative)
- **Description**: Block all `write_file`/`edit_file` calls on source files via `hook-pre-tool-guard` whenever no `IN_PROGRESS` spec exists, including bugfixes.
- **Pros / Cons**: Maximum technical lockdown, but blocks legitimate emergency bugfixes and adds brittle per-editor hook coupling across host projects. Deferred in favor of Approach A.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer**: Governance Rules (`AGENTS.md`, `rules/subagents.md`, `.github/copilot-instructions.md`), Orchestrator Skill (`skills/ask-control/SKILL.md`), Deterministic Gate Scripts (`scripts/run-fast-gate.ps1/.sh`, `scripts/prepare-commit.ps1/.sh`).
- **Clean Architecture Invariants**: Deterministic checks live in OS-parity scripts (`ps1` + `sh`), while workflow state transitions live in `Control` and `ContractSpecialist`.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden.
- **Data Flow & Components**:
  1. **Pre-Implementation Gate (`Control`)**: Classify request -> Scan `docs/features/`, `REQUIREMENTS.md`, `ARCHITECTURE.md` for conflicts -> If Feature/Change without `APPROVED` `FEAT-*.md` / `REQ-*`, **HALT** and route into `Concept -> Feature -> Impl` or `Requirement -> Impl` -> If pure Bugfix, record Doc-Conflict-Check + Bugfix-Trace.
  2. **Stage-1 Fast-Gate (`run-fast-gate`)**: Verify active `APPROVED`/`IN_PROGRESS` spec (or `-Bugfix` mode) when executable code is modified.
  3. **Commit Gate (`prepare-commit`)**: Verify Doc-Sync (active spec/roadmap/architecture updated alongside code changes) before approving commit.

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: Governance & Control Hardening
- **Scope & Deliverables**: Update `AGENTS.md`, `rules/subagents.md`, `.github/copilot-instructions.md`, and `skills/ask-control/SKILL.md` to enforce the two planning models (`Concept -> Feature -> Impl`, `Requirement -> Impl`), remove `"proceeding directly if preferred"`, and require mandatory Doc-Conflict-Checks for all changes including bugfixes.
- **Target Feature(s)**: `FEAT-GOV-003`
- **Exit Criteria / DoD**: Byte budgets <= 18.5 KB, zero contradictions across governance files.

### Phase 2: Deterministic Fast-Gate & Prepare-Commit Enforcement
- **Scope & Deliverables**: Extend `scripts/run-fast-gate.ps1/.sh` and `scripts/prepare-commit.ps1/.sh` with Spec-First presence checks (with `-Bugfix` flag for scoped bugfix traces) and Doc-Sync completeness checks.
- **Target Feature(s)**: `FEAT-GOV-003`
- **Exit Criteria / DoD**: `.ps1` and `.sh` parity 100%, unit/integration assertions in `test-skills.ps1/.sh` passing.

### Phase 3: Eval-Harness & Regression Ratchet
- **Scope & Deliverables**: Add behavioral eval cases in `evals/eval-cases.json` for anti-Vibe-Coding gate enforcement, bugfix doc-conflict checks, and doc-sync verification.
- **Target Feature(s)**: `FEAT-GOV-003`
- **Exit Criteria / DoD**: `run-evals.ps1` and `test-skills.ps1` pass 100%.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Items requiring user clarification or design decision before distillation:
- [x] **Q-1**: How strictly should spontaneous changes / Profile A be gated? -> *Decided: Hard Spec-First for all features/changes; pure bugfixes may skip Concept Drafts but must pass a mandatory Doc-Conflict-Check + Bugfix-Trace.*
- [x] **Q-2**: Should the workflow gate hard-stop before code edits until `APPROVED`? -> *Decided: Yes, remove `"proceeding directly if preferred"`.*
- [x] **Q-3**: Which enforcement layers should be implemented? -> *Decided: Workflow Gate (`Control` / `AGENTS.md`) + Deterministic Gate (`run-fast-gate` & `prepare-commit`).*
- [x] **Q-4**: For legacy host repositories that have not yet initialized `docs/features/` or `REQUIREMENTS.md`, should `run-fast-gate` warn (`[SpecMissing]`) or hard-fail unless `GovernanceStrictness` is `Legacy`? -> *Decided: Downgrade to a warning (`[SpecMissing]` / `[DocSyncMissing]`) in `Legacy` / `Prototype` projects (or uninitialized legacy repos), while enforcing a hard-fail in `Standard` and `Enterprise` mode.*

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-GOV-003-strict-spec-first-enforcement.md`:
- **Preview AC-1 (Hard Spec-First Gate)**: Given a spontaneous feature/enhancement request without an `APPROVED` `FEAT-*.md` or `REQ-*`, When `Control` evaluates the request, Then it halts implementation and initiates `Concept -> Feature -> Impl` or `Requirement -> Impl` (no direct code edits).
- **Preview AC-2 (Bugfix Doc-Conflict-Check)**: Given a pure bugfix request, When `Control` starts analysis, Then it checks `docs/features/`, `REQUIREMENTS.md`, and `ARCHITECTURE.md` for contradictions and records a Bugfix-Trace before editing code.
- **Preview AC-3 (Deterministic Fast-Gate & Doc-Sync)**: Given modified executable code in `run-fast-gate` or `prepare-commit` without an active `APPROVED`/`IN_PROGRESS` spec (or `-Bugfix` trace) or without required doc-sync updates, When the gate runs, Then it fails deterministically with an actionable error.

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B (Standard Feature — phased across Governance, Scripts, and Evals)`
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco: GPT-6.1 Terra (Medium) / GPT-6.2 Sol (Low) | Quality: GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-17 | `DRAFT` | Initial concept outline | User / Agent |
| 2026-12-17 | `APPROVED` | Resolved Q-1..Q-4 (Legacy downgrade to warning); approved for distillation into `FEAT-GOV-003` | User / Agent |
