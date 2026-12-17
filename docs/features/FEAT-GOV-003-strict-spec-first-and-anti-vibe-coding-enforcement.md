# Feature Specification: `Strict Spec-First and Anti-Vibe-Coding Enforcement`

```yaml
---
id: FEAT-GOV-003
title: "Strict Spec-First and Anti-Vibe-Coding Enforcement"
phase: 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.12.0"
scope: "GOV" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: ["FEAT-GOV-001", "FEAT-GOV-002", "FEAT-SPEC-001"]
---
```

> **Specification Path**: `docs/features/FEAT-GOV-003-strict-spec-first-and-anti-vibe-coding-enforcement.md`  
> **Parent Hub / Index**: [ROADMAP.md](../ROADMAP.md)  
> **Source Concept**: [CONCEPT-GOV-002-strict-spec-first-anti-vibe-coding-enforcement.md](../concepts/archive/CONCEPT-GOV-002-strict-spec-first-anti-vibe-coding-enforcement.md)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Enforces strict **Spec-First Governance** across both supported planning workflows (`Concept Draft -> Feature Spec -> Implementation` and `Requirement/Feature Spec -> Implementation`) to eliminate unspec'd "Vibe Coding", spontaneous undocumented edits, and documentation drift. Combines a hard pre-implementation workflow gate in `Control` and Frozen Prefix rules (allowing only pure bugfixes without a concept draft after a mandatory Doc-Conflict-Check and Bugfix-Trace) with deterministic Spec-First and Doc-Sync enforcement in `run-fast-gate` and `prepare-commit` (downgrading cleanly to warnings in `Legacy` / `Prototype` projects).

---

## 2. User Story
> **As a** project maintainer and orchestrator of `agent-skills` (Antigravity & GitHub Copilot),  
> **I want** both planning models (`Concept -> Feature -> Impl` and `Requirement -> Impl`), mandatory doc-conflict reconciliation, and post-change doc updates to be strictly enforced before and after code edits,  
> **so that** spontaneous Vibe Coding and documentation contradictions/gaps are prevented deterministically without breaking legacy repositories.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (Hard Spec-First Workflow Gate in `Control` & Governance)**: **Given** a feature or enhancement request without an `APPROVED` `FEAT-*.md` or `REQ-*` entry, **When** `Control` (`ask-control`) classifies the request, **Then** it halts implementation (removing any `"proceeding directly if preferred"` bypass), routes into `Concept -> Feature -> Impl` or `Requirement -> Impl`, and blocks production code edits until the user approves the specification (`APPROVED`).
- [x] **AC-2 (Mandatory Bugfix Doc-Conflict-Check & Bugfix-Trace)**: **Given** a pure bugfix request without a concept draft, **When** `Control` starts analysis, **Then** it checks existing `docs/features/`, `REQUIREMENTS.md`, and `ARCHITECTURE.md` for contradictions/conflicts and records an explicit **Bugfix-Trace** (RCA + affected spec/contract check) before editing production code.
- [x] **AC-3 (Deterministic Spec-First Gate in `run-fast-gate.ps1/.sh`)**: **Given** a governed repository (`docs/features/` or `REQUIREMENTS.md` present, and `governance_strictness` not `Legacy`/`Prototype`) with modified executable production code in the working tree, **When** `run-fast-gate.ps1` / `.sh` runs without an active `APPROVED`/`IN_PROGRESS` `FEAT-*.md`, an `IN_PROGRESS`/`IMPLEMENTED` `REQ-*` delta, or `-Bugfix`, **Then** the gate fails with `status: fail` (`failed_step: "SpecFirstGate"`).
- [x] **AC-4 (Deterministic Doc-Sync Gate in `prepare-commit.ps1/.sh`)**: **Given** a governed repository with modified executable production code staged or in the working tree (and not `-Bugfix`), **When** `prepare-commit.ps1` / `.sh` runs without a corresponding documentation update (`docs/features/FEAT-*.md`, `docs/ROADMAP.md`, `REQUIREMENTS.md`, `docs/requirements/`, or `ARCHITECTURE.md` / `docs/architecture/`), **Then** `prepare-commit` blocks commit readiness with `status: doc_sync_required` (or `fail` in JSON) listing the missing doc sync.
- [x] **AC-5 (Legacy & Prototype Warning Downgrade)**: **Given** a legacy or prototype repository (`.agent-lint.json` `governance_strictness: "Legacy"` or `"Prototype"`, or an uninitialized repo lacking `docs/features/` and `REQUIREMENTS.md`), **When** `run-fast-gate.ps1/.sh` or `prepare-commit.ps1/.sh` checks Spec-First / Doc-Sync rules on modified executable code, **Then** it emits `[SpecMissing]` / `[DocSyncMissing]` warnings instead of failing or blocking commits.
- [x] **AC-6 (Cross-Platform Parity, Byte Budgets & Eval Regression)**: **Given** updated `.ps1`/`.sh` gates, governance docs (`AGENTS.md`, `rules/subagents.md`, `.github/copilot-instructions.md`, `ask-control`), and new eval cases in `evals/eval-cases.json`, **When** `scripts/test-skills.ps1`, `scripts/run-evals.ps1`, and `scripts/lint-docs.ps1` run, **Then** all assertions pass 100% and `AGENTS.md` / `rules/subagents.md` remain strictly within the 24 KB rule limit (target <= 18.5 KB).

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Blocking read-only queries, documentation-only edits (`*.md`), or non-executable assets via Spec-First/Doc-Sync gates.
- Modifying `hook-pre-tool-guard` to block per-edit tool calls across host editors (deferred per `CONCEPT-GOV-002` Approach B).
- Retroactively requiring `FEAT-*.md` authoring for existing Legacy/Prototype repositories without `docs/features/` or `REQUIREMENTS.md`.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Governance Rules ([AGENTS.md](../../AGENTS.md), [subagents.md](../../rules/subagents.md), [copilot-instructions.md](../../.github/copilot-instructions.md)), Orchestrator ([ask-control](../../skills/ask-control/SKILL.md)), Deterministic Gates ([run-fast-gate.ps1](../../scripts/run-fast-gate.ps1), [prepare-commit.ps1](../../scripts/prepare-commit.ps1)).
- **Clean Architecture Boundaries**: Spec-First and Doc-Sync checks remain stateless and language-agnostic in `scripts/` with 100% `.ps1` / `.sh` parity.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden. No host files are auto-mutated by `run-fast-gate`; `prepare-commit` never silently invents doc changes.
- **Data Model & Contracts**:
  - `.agent-lint.json` optional field `"governance_strictness": "Standard" | "Enterprise" | "Legacy" | "Prototype"` (defaults to `"Standard"` when `docs/features/` or `REQUIREMENTS.md` exists, else `"Legacy"`).
  - `run-fast-gate.ps1/.sh`: adds `[-Bugfix]` / `--bugfix` switch; adds `failed_step: "SpecFirstGate"` on hard fail or `[SpecMissing]` warning in Legacy/Prototype.
  - `prepare-commit.ps1/.sh`: adds `[-Bugfix]` / `--bugfix` and `[-SkipDocSync]` / `--skip-doc-sync` switches; reports `status: "doc_sync_required"` (or `[DocSyncMissing]` warning in Legacy/Prototype).

---

## 6. Implementation & Phasing Details
- **Phase**: `1` (Dynamic Project Extension)
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: `FEAT-GOV-001`, `FEAT-GOV-002`, `FEAT-SPEC-001`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/run-evals.ps1`, `scripts/lint-docs.ps1`
- **Test Types**: Deterministic gate tests (`SpecFirstGate`, `DocSyncGate`, `Legacy` warning downgrade), cross-file governance checks, eval-harness behavioral tests
- **Associated Commits / PRs**: `<Filled upon implementation>`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-17 | `PROPOSED` | Distilled from approved `CONCEPT-GOV-002` (Q-1..Q-4 resolved) | User / Agent |
| 2026-12-17 | `IMPLEMENTED` | Implemented Hard Spec-First Gate, Bugfix Doc-Conflict-Check/Trace, SpecFirstGate (`run-fast-gate`), DocSyncGate (`prepare-commit`), Legacy/Prototype warning downgrade, and evals (`EVAL-GOV-006..008`) | User / Agent |
