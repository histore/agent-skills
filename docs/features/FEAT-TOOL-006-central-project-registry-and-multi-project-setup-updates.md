# Feature Specification: `Central Project Registry and Multi-Project Setup Updates`

```yaml
---
id: FEAT-TOOL-006
title: "Central Project Registry and Multi-Project Setup Updates"
phase: Phase 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.11.0"
scope: "TOOL" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: []
---
```

> **Specification Path**: `docs/features/FEAT-TOOL-006-central-project-registry-and-multi-project-setup-updates.md`  
> **Parent Hub / Index**: `docs/ROADMAP.md` (or `REQUIREMENTS.md`)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Record project-level `agent-skills` integrations in a central user-level JSON registry (`~/.config/agent-skills/projects.json`) so users can inspect all known host projects and update a selected subset or all registered projects in a single command. Both `scripts/setup-agent-skills.ps1` and `scripts/setup-agent-skills.sh` share identical registry semantics, test-overridable paths, and `-DryRun` / `-Force` safety guarantees without leaving any extra files in host repositories.

---

## 2. User Story
> **As a** developer using `agent-skills` across multiple host repositories,  
> **I want** `setup-agent-skills` to automatically remember each integrated project in a central user-level registry and support listing, interactive selection, or batch `-All` updates,  
> **so that** I can keep all my projects synchronized with new toolkit releases without manually re-entering every `-TargetProject` path.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (Auto-Registration & Upsert)**: **Given** a project-level `setup-agent-skills.ps1` or `setup-agent-skills.sh` invocation (initial setup or `-Update -TargetProject <dir>` / `--update --target-project <dir>`) without `-DryRun` and without `-Global`, **When** the operation completes successfully, **Then** `<dir>` is canonicalized and upserted in `~/.config/agent-skills/projects.json` (or the path provided via `-RegistryPath` / `--registry-path` or `AGENT_SKILLS_REGISTRY_PATH`) with `path`, `client`, `folder_type`, `with_hooks`, and `last_updated` (ISO-8601), while creating zero extra files inside `<dir>`.
- [x] **AC-2 (Read-Only Project Listing via `-ListProjects` / `--list-projects`)**: **Given** an existing `projects.json` registry (or an absent registry file), **When** the user runs `setup-agent-skills.ps1 -ListProjects` (`--list-projects`), **Then** all registered projects are displayed with their index, canonical path, recorded settings (`client`, `folder_type`, `with_hooks`), `last_updated`, and live on-disk existence status (`exists` / `missing`) without modifying `projects.json` or any project directory.
- [x] **AC-3 (Interactive & Batch Multi-Project Update)**: **Given** multiple registered projects in `projects.json`, **When** the user runs `-Update` (`--update`) without `-TargetProject` and without `-Global`, **Then** the script displays the numbered project list and prompts for selection (comma-separated indices or `all`), or when `-All` (`--all`) is passed, selects all registered projects non-interactively, and invokes the existing single-project update pipeline per selected project using its recorded `client`, `folder_type`, and `with_hooks` settings while preserving `-DryRun` (no registry or project writes) and `-Force` (`.bak` backup on customized files) semantics.
- [x] **AC-4 (Missing Project Guardrail & Stale Entry Pruning)**: **Given** a registered path in `projects.json` that no longer exists on disk, **When** `-Update` runs, **Then** the script emits a clear warning and skips that path without aborting remaining updates; in interactive mode it prompts whether to remove stale entries from `projects.json`, and in non-interactive mode (or with `-Prune` / `--prune`) it either skips safely with a warning or prunes stale entries deterministically (remaining a no-op under `-DryRun`).
- [x] **AC-5 (PowerShell / Bash Parity, Documentation & Tests)**: **Given** updated `scripts/setup-agent-skills.ps1` and `scripts/setup-agent-skills.sh`, **When** `scripts/test-skills.ps1`, `scripts/test-skills.sh`, and `scripts/lint-docs.ps1` execute, **Then** isolated registry tests using `-RegistryPath` / `--registry-path` (setup auto-registration, upsert, `-ListProjects`, `-All`, `-DryRun`, `-Force`, missing-path handling, `-Prune`) pass 100%, and `README.md` / `COMMON_WORKFLOWS.md` document the new parameters with zero broken relative links.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Scanning arbitrary filesystem trees (e.g. `C:\projekte\*`) to auto-discover unregistered repositories.
- Writing registry metadata files or lockfiles inside host project repositories.
- Modifying global (`-Global` / `--global`) installation semantics or registering the global home installation inside `projects.json`.

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: Infrastructure / CLI Tooling (`scripts/setup-agent-skills.ps1`, `scripts/setup-agent-skills.sh`, `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `README.md`, `COMMON_WORKFLOWS.md`)
- **Clean Architecture Boundaries**: Registry read/write/upsert/prune helpers are isolated from per-project update execution; existing single-project `-Update` logic remains the single code path invoked per selected project.
- **Safety Invariants**: Preserve existing `-DryRun` (no registry or project writes) and `-Force` (`.bak` backup on customized files) guarantees; never fail silently on missing paths or corrupt JSON.
- **Data Model & Contracts**:
  - **Default Registry Path**: `$HOME/.config/agent-skills/projects.json` (`%USERPROFILE%\.config\agent-skills\projects.json` on Windows), overridable via `-RegistryPath <path>` (`--registry-path <path>`) or `AGENT_SKILLS_REGISTRY_PATH` for isolated testing.
  - **Registry Schema (`projects.json`)**:
    ```json
    {
      "version": 1,
      "projects": [
        {
          "path": "<canonical-abs-path>",
          "client": "all|agy|copilot",
          "folder_type": "_agents|.agents|both",
          "with_hooks": false,
          "last_updated": "<ISO-8601>"
        }
      ]
    }
    ```

---

## 6. Implementation & Phasing Details
- **Phase**: `Phase 1`
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: None
- **Phased Breakdown**:
  1. **Phase 1 — Registry Schema, Auto-Registration & Batch Update**: Implement `projects.json` read/upsert/prune helpers, `-RegistryPath` override, auto-registration on project setup/update, `-ListProjects`, `-All`, `-Prune`, interactive selection on `-Update`, and isolated tests in `scripts/test-skills.ps1` / `scripts/test-skills.sh`.
  2. **Phase 2 — Documentation & Workflow Alignment**: Document `-All`, `-ListProjects`, `-Prune`, and `-RegistryPath` in `README.md` and `COMMON_WORKFLOWS.md` with relative links verified by `lint-docs.ps1`.

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/lint-docs.ps1`
- **Test Types**: Unit & integration tests (isolated temp directories + `-RegistryPath` / `--registry-path`, AAA pattern)
- **Associated Commits / PRs**: `<Filled upon implementation>`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-11 | `APPROVED` | Distilled from `CONCEPT-TOOL-001` into formal feature specification | User / Agent |
| 2026-12-11 | `IMPLEMENTED` | Implemented central `projects.json` registry, `-ListProjects`, `-Update -All`, `-Prune`, `-RegistryPath`, docs, and isolated tests | Agent |
