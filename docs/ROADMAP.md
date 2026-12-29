# Project Roadmap & Living Feature Index (`docs/ROADMAP.md`)

> **System Baseline**: Agent Skills Toolkit  
> **Architecture Specification**: [ARCHITECTURE.md](../ARCHITECTURE.md)  
> **Status Registry**: Phase 0 Baseline is **VERIFIED** and frozen via `docs/.spec-state.json`.

---

## 1. Execution Phases

- **Phase 0: Baseline Architecture & Tooling (VERIFIED)**:
  - V2 Architecture: Unified Core Lifecycle Engineer & 5 On-Demand Specialist Capability Packs
  - Deterministic Zero-Token Script Toolkit & Quality Gate Orchestration
  - Living Modular Documentation, Lazy Loading & Hash-Based Spec Freeze
- **Phase 1: Dynamic Project Extension (PLANNED)**:
  - Additional Domain Specialist integrations
  - Automated project onboarding wizards

---

## 2. Feature Registry & Lifecycle Tracker

Zero-token phase inspection and scaffolding:
```powershell
pwsh -NoProfile -File ./scripts/inspect-feature-specs.ps1 -Phase 0
```

| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Phase 0 | `FEAT-GOV-001` | Governance & Adaptive Orchestration Engine | VERIFIED | `GOV` | [features/FEAT-GOV-001-governance-and-orchestration.md](features/FEAT-GOV-001-governance-and-orchestration.md) | `v0.1.0` |
| Phase 0 | `FEAT-ROLE-001` | Specialized Subagent Role System | VERIFIED | `ROLES` | [features/FEAT-ROLE-001-subagent-role-system.md](features/FEAT-ROLE-001-subagent-role-system.md) | `v0.1.0` |
| Phase 0 | `FEAT-TOOL-001` | Deterministic Zero-Token Script Toolkit | VERIFIED | `TOOLING` | [features/FEAT-TOOL-001-zero-token-scripts.md](features/FEAT-TOOL-001-zero-token-scripts.md) | `v0.1.0` |
| Phase 0 | `FEAT-SPEC-001` | Living Modular Documentation & Phased Specs | VERIFIED | `SPEC` | [features/FEAT-SPEC-001-living-modular-docs.md](features/FEAT-SPEC-001-living-modular-docs.md) | `v0.1.0` |
| Phase 0 | `FEAT-EFF-001` | Next-Gen LLM Efficiency & AST Inspector | VERIFIED | `EFFICIENCY` | [features/FEAT-EFF-001-next-gen-llm-efficiency.md](features/FEAT-EFF-001-next-gen-llm-efficiency.md) | `v0.2.2` |
| Phase 1 | `FEAT-GOV-002` | Pareto Autonomy & Deterministic Verification | IMPLEMENTED | `GOV` | [features/FEAT-GOV-002-pareto-autonomy-verification.md](features/FEAT-GOV-002-pareto-autonomy-verification.md) | `v0.3.0` |
| Phase 1 | `FEAT-TOOL-002` | Android & Kotlin Toolchain Guardrails | IMPLEMENTED | `TOOLING` | [features/FEAT-TOOL-002-android-kotlin-guardrails.md](features/FEAT-TOOL-002-android-kotlin-guardrails.md) | `v0.4.0` |
| Phase 1 | `FEAT-TOOL-003` | C++ (MinGW / MSVC) & Qt / QtQuick (QML) Toolchain Guardrails | IMPLEMENTED | `TOOLING` | [features/FEAT-TOOL-003-cpp-qt-qml-guardrails.md](features/FEAT-TOOL-003-cpp-qt-qml-guardrails.md) | `v0.4.0` |
| Phase 1 | `FEAT-TOOL-004` | Deterministic Toolchain Gap Detection ([ToolchainGap]) | IMPLEMENTED | `TOOLING` | [features/FEAT-TOOL-004-toolchain-gap-detection.md](features/FEAT-TOOL-004-toolchain-gap-detection.md) | `v0.4.0` |
| Phase 1 | `FEAT-CLI-001` | Dual-Client CLI Evolution (Copilot CLI & AGY 1.5.18) and PreToolUse Hooks | IMPLEMENTED | `CLI` | [features/FEAT-CLI-001-dual-cli-evolution-and-hooks.md](features/FEAT-CLI-001-dual-cli-evolution-and-hooks.md) | `v0.7.0` |
| Phase 1 | `FEAT-CLI-002` | AGY 1.5.22 Multi-Edit Hook Hardening, Script Parity, Model Catalog Refresh, and Copilot Custom Agents | IMPLEMENTED | `CLI` | [features/FEAT-CLI-002-agy-1522-and-copilot-custom-agents.md](features/FEAT-CLI-002-agy-1522-and-copilot-custom-agents.md) | `v0.8.0` |
| Phase 1 | `FEAT-TOOL-005` | Decoupled C/C++ and QML Support | IMPLEMENTED | `TOOLING` | [features/FEAT-TOOL-005-decoupled-c-c-and-qml-support.md](features/FEAT-TOOL-005-decoupled-c-c-and-qml-support.md) | `v0.8.1` |
| Phase 1 | `FEAT-EFF-002` | Cache-Aware Context Hygiene & Compaction/Reset Recommendations | IMPLEMENTED | `EFFICIENCY` | [features/FEAT-EFF-002-cache-aware-context-hygiene.md](features/FEAT-EFF-002-cache-aware-context-hygiene.md) | `v0.9.0` |
| Phase 1 | `FEAT-CLI-003` | AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Capabilities and Live Model Catalog Alignment | IMPLEMENTED | `CLI` | [features/FEAT-CLI-003-agy-1-5-28-app-2-39-copilot-cli-1-0-124-capabilities-and-live-model-catalog-alignment.md](features/FEAT-CLI-003-agy-1-5-28-app-2-39-copilot-cli-1-0-124-capabilities-and-live-model-catalog-alignment.md) | `v0.10.0` |
| Phase 1 | `FEAT-TOOL-006` | Central Project Registry and Multi-Project Setup Updates | IMPLEMENTED | `TOOLING` | [features/FEAT-TOOL-006-central-project-registry-and-multi-project-setup-updates.md](features/FEAT-TOOL-006-central-project-registry-and-multi-project-setup-updates.md) | `v0.11.0` |
| Phase 1 | `FEAT-GOV-003` | Strict Spec-First and Anti-Vibe-Coding Enforcement | IMPLEMENTED | `GOV` | [features/FEAT-GOV-003-strict-spec-first-and-anti-vibe-coding-enforcement.md](features/FEAT-GOV-003-strict-spec-first-and-anti-vibe-coding-enforcement.md) | `v0.12.0` |
| Phase 1 | `FEAT-GOV-004` | Goal-Driven Review Criteria Catalog and Review Profiles | IMPLEMENTED | `GOV` | [features/FEAT-GOV-004-goal-driven-review-criteria-catalog-and-review-profiles.md](features/FEAT-GOV-004-goal-driven-review-criteria-catalog-and-review-profiles.md) | `v0.19.0` |
| Phase 1 | `FEAT-GOV-005` | Concept Pre-Distillation Readiness Gate | IMPLEMENTED | `GOV` | [features/FEAT-GOV-005-concept-pre-distillation-readiness-gate.md](features/FEAT-GOV-005-concept-pre-distillation-readiness-gate.md) | `v0.20.0` |
| Phase 1 | `FEAT-CLI-004` | AGY 1.6.0 / App 2.40 and Copilot CLI 1.0.128 Capabilities Alignment | IMPLEMENTED | `CLI` | [features/FEAT-CLI-004-agy-1-6-0-app-2-40-and-copilot-cli-1-0-128-capabilities-alignment.md](features/FEAT-CLI-004-agy-1-6-0-app-2-40-and-copilot-cli-1-0-128-capabilities-alignment.md) | `v0.21.0` |
| Phase 1 | `FEAT-GOV-006` | Doc-Parity Review Profile and Historical Documentation Gap Audit | IMPLEMENTED | `GOV` | [features/FEAT-GOV-006-doc-parity-review-profile-and-historical-documentation-gap-audit.md](features/FEAT-GOV-006-doc-parity-review-profile-and-historical-documentation-gap-audit.md) | `v0.21.0` |
| Phase 1 | `FEAT-GOV-007` | Convergent Concept Readiness Gate and Priority Triage | PROPOSED | `GOV` | [features/FEAT-GOV-007-convergent-concept-readiness-gate-and-priority-triage.md](features/FEAT-GOV-007-convergent-concept-readiness-gate-and-priority-triage.md) | `v0.22.0` |

---

## 3. Implementation Progress Summary

- **Total Features Registered**: 21
- **Completed & Verified (Phase 0 Baseline)**: 5 (24%)
- **Implemented (Phase 1, pending final freeze)**: 16
- **Proposed / Planned (Phase 1)**: 0

---

## 4. Context Isolation & Lazy Loading Guidelines

1. **Lazy Loading**: AI agents and tools must read this `ROADMAP.md` table first to resolve the specific feature file needed for a task. Never load all feature files simultaneously.
2. **Append-Only Growth**: When proposing a new feature for Phase 1, create a new isolated document `docs/features/FEAT-<SCOPE>-XXX-<slug>.md` and append a single row to the table above.
3. **State Checkpointing**: Persist state freezes using:
   ```powershell
   pwsh -NoProfile -File ./scripts/inspect-feature-specs.ps1 -CheckDrift -UpdateState
   ```
