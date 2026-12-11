# Concept & RFC Draft: `Central Project Registry and Multi-Project Setup Updates`

```yaml
---
id: CONCEPT-TOOL-001
title: "Central Project Registry and Multi-Project Setup Updates"
status: ARCHIVED # DRAFT | UNDER_REVIEW | APPROVED | ARCHIVED
scope: "TOOL" # e.g. AUTH, CORE, UI, API, STORAGE
target_feature: "FEAT-TOOL-006"
author: "User / Agent"
created: "2026-12-11"
---
```

> **Concept Path**: `docs/concepts/drafts/CONCEPT-TOOL-001-central-project-registry-and-multi-project-setup-updates.md`  
> **Lifecycle**: Draft / Under Review $\rightarrow$ Distill to `docs/features/FEAT-TOOL-006.md` $\rightarrow$ Archive to `docs/concepts/archive/`

---

## 1. Problem Statement & Motivation
- **Context & Need**: When `agent-skills` is integrated into multiple host projects in parallel via `setup-agent-skills.ps1` / `setup-agent-skills.sh`, updating `agent-skills` currently requires invoking `-Update -TargetProject <path>` manually for every single project.
- **Desired Outcome**: Project integrations are automatically recorded in a central user-level registry so that users can inspect all known projects and update either a selected subset or all registered projects in one workflow (with full `-DryRun` and `-Force` support across PowerShell and Bash).

---

## 2. Solution Approaches & Trade-Offs
Compare viable approaches before solidifying requirements:

### Approach A (Recommended)
- **Description**: Store a lightweight JSON registry (`projects.json`) in a user-level config directory (e.g. `~/.config/agent-skills/projects.json` or `%USERPROFILE%\.config\agent-skills\projects.json`, overridable for tests via `-RegistryPath` / `--registry-path` or env var). Every project-level `setup-agent-skills` run (setup or update) upserts the project entry (`path`, `client`, `folder_type`, `with_hooks`, `last_updated`). Running `-Update` without `-TargetProject` (or with `-All` / `-Interactive`) lists known projects, supports selecting specific indices or `all`, skips or prunes missing directories cleanly, and reuses the existing single-project update logic per target.
- **Pros**:
  - Zero footprint in host project repositories (no extra files or git diffs in target projects).
  - Full parity between `setup-agent-skills.ps1` and `setup-agent-skills.sh` using standard JSON.
  - Cleanly testable in isolation without touching real user home directories.
- **Cons / Risks**:
  - Projects moved or deleted manually on disk become stale entries in `projects.json` (mitigated by status detection and optional `-Prune` / prompt cleanup).

### Approach B (Alternative)
- **Description**: Scan well-known parent directories (e.g. `C:\projekte\*`) for `_agents` / `.agents` folders on demand instead of maintaining a registry.
- **Pros / Cons**: Rejected because scanning arbitrary directory trees is slow, fragile across diverse developer folder layouts, and cannot remember `Client` / `WithHooks` intent if a folder was only partially configured.

---

## 3. High-Level Architecture & Clean Architecture Boundaries
- **Target Layer**: Infrastructure / CLI Tooling (`scripts/setup-agent-skills.ps1` and `scripts/setup-agent-skills.sh`)
- **Clean Architecture Invariants**: Registry read/write/prune helpers are isolated from per-project update execution; existing single-project `-Update` logic remains the single code path invoked per selected project.
- **Safety Invariants**: Preserve existing `-DryRun` (no registry or project writes) and `-Force` (`.bak` backup on customized files) semantics; never fail silently on missing paths.
- **Data Flow & Components**:
  - **Registry Schema (`projects.json`)**: `{ "version": 1, "projects": [ { "path": "<canonical-abs-path>", "client": "all|agy|copilot", "folder_type": "_agents|.agents|both", "with_hooks": false, "last_updated": "<ISO-8601>" } ] }`.
  - **Auto-Registration**: Triggered on successful non-`-DryRun` project-level setup or `-Update -TargetProject <dir>`.
  - **Batch / Interactive Selection**: `-Update` without `-TargetProject` (and without `-Global`) reads `projects.json`, displays numbered entries with existence status, accepts comma-separated indices or `all` (or `-All` / `--all` non-interactively), and invokes the per-project update pipeline.

---

## 4. Phased Implementation Plan
Structure implementation into incremental, independently testable phases to reduce risk and ensure verifiable milestones:

### Phase 1: Registry Schema, Auto-Registration & Batch Update (`setup-agent-skills.ps1/.sh`)
- **Scope & Deliverables**: Add `projects.json` registry management (read/upsert/prune, `-RegistryPath` test override), auto-register on project setup/update, add `-All` / `--all` and interactive selection on `-Update` without `-TargetProject`, and cover all paths in `scripts/test-skills.ps1`.
- **Target Feature(s)**: `FEAT-TOOL-006`
- **Exit Criteria / DoD**: PowerShell & Bash parity verified; `test-skills.ps1` and `lint-docs.ps1` pass 100%.

### Phase 2: Documentation & Workflow Alignment
- **Scope & Deliverables**: Document new parameters (`-All`, `-ListProjects`, `-Prune` if included) in `README.md` and `COMMON_WORKFLOWS.md`.
- **Target Feature(s)**: `FEAT-TOOL-006`
- **Exit Criteria / DoD**: Zero broken relative links; `README.md` parameter docs match script parameters.

---

## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)
Items requiring user clarification or design decision before distillation:
- [x] **Q-1**: Default registry path resolved: `~/.config/agent-skills/projects.json` (`$HOME/.config/agent-skills/projects.json`, avoiding collisions with `~/.agents` symlinks/junctions).
- [x] **Q-2**: Missing/deleted project paths during `-Update`: Resolved to interactive prompt asking whether to remove stale entries from `projects.json` (with safe warning + skip in non-interactive runs).
- [x] **Q-3**: Standalone `-ListProjects` / `--list-projects` read-only flag: Resolved **Yes** — list all registered projects and their on-disk status without modifying files.

---

## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview
Preliminary preview of acceptance criteria to be extracted into `docs/features/FEAT-TOOL-006.md`:
- **Preview AC-1 (Auto-Registration)**: Given a project setup via `setup-agent-skills.ps1 -TargetProject <dir>`, When setup completes without `-DryRun`, Then `<dir>` is upserted in `projects.json` with its `client`, `folder_type`, and `with_hooks` settings.
- **Preview AC-2 (Selective & All-Project Update)**: Given multiple registered projects in `projects.json`, When the user runs `setup-agent-skills.ps1 -Update` (interactive selection or `-All`), Then only the selected (or all existing) projects are updated while preserving `-DryRun` / `-Force` guarantees.
- **Preview AC-3 (Missing Project Guardrail)**: Given a registered path that no longer exists on disk, When `-Update` runs, Then the script reports a clear warning, skips the missing path without aborting remaining updates, and supports pruning stale entries.

### Recommended Execution Profile & Models (`rules/model-tiers.json` — Eco vs. Quality)
- **Estimated Complexity Profile**: `Profile B (Standard Feature — Track A: concept > req > impl)`
- **Feature Planning & Distillation (no local verifier)**: `Eco: Gemini 4 Hydrogen (Medium) | Quality: Gemini 4 Hydrogen (High)`
- **Implementation & Verification (with local verifier)**: `Eco (safe, longer duration/phased): GPT-6.1 Terra (Medium) | Quality (safe, faster first-pass): GPT-6.2 Sol (Medium) <=272k or Gemini 4 Neon (Medium)`

---

## 7. Revision & Discussion History
| Date | Status | Changes & Decision Notes | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-11 | `DRAFT` | Initial concept outline | User / Agent |
| 2026-12-11 | `APPROVED` | Resolved Q-1..Q-3 (`~/.config/agent-skills/projects.json`, interactive stale-entry prompt, `-ListProjects` flag) | User |
