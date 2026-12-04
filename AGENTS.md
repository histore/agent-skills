# Workspace Agent Guidelines: Subagent Roles & Context Isolation

## Overview
Workspace governance combining adaptive execution profiles with zero-token deterministic scripts:
1. **Ensure Maximum Quality**: Clean Code, Clean Architecture, Root Cause Analysis, Inner-Loop TDD, two-stage quality gates, data-loss guardrails.
2. **Minimize Cost**: Compound Phased Execution (75–90% KV-cache reuse), Adaptive T-Shirt Sizing (70–80% fast-track savings), Calibrated Thinking Budgets, Zero-Token Scripts, Anti-Ceremony Guardrails.

Toolchains and languages are dynamically detected from project manifests (`Cargo.toml`, `Directory.Build.props`, `package.json`, `pyproject.toml`, `go.mod`, `ARCHITECTURE.md`).

## Core Governance & Architecture Rules
1. **Clean Architecture Principles**: Strict inward layer separation (Domain -> Application Contracts -> Adapters/Presenters -> Infrastructure/UI). Core domain remains framework- and DB-agnostic.
2. **Clean Code & Best Practices**: SOLID, DRY, KISS, YAGNI, Boy Scout Rule, English comments. In Rust codebases, `unsafe` blocks must not be used.
   - **Relative Paths Invariant**: Documentation (`*.md`), specs, and feature links MUST use strictly **relative paths** (`../ARCHITECTURE.md`). Absolute local paths (`C:\...`, `/home/...`, `file:///...`) are prohibited in committed files.
   - **OS-Native Line Endings Invariant**: Use platform-specific line endings (`CRLF` on Windows, `LF` on Linux/macOS) whenever `.gitattributes` `eol=` / `.editorconfig` `end_of_line` does not require otherwise.
   - **Surgical Edit First Invariant**: Modify existing files via targeted block edits (`edit_file`, batching multiple hunks in the same file into one `Edits`-array call) rather than rewriting whole files (`write_file`, reserved for new files or > 80% restructuring), saving ~85% output tokens and extra turns.
3. **Dynamic Tech Stack Specialization**: Detect language, framework, and test commands dynamically without hardcoded assumptions.
4. **Core Lifecycle vs. On-Demand Specialist Capability Packs**:
   - **Unified Core Lifecycle Engineer**: `Control` (`ask-control`). Defaults to Compound Phased Execution (planning, contracts, Inner-Loop TDD, two-stage verification, atomic Git lifecycle) and selectively engages subagents (`invoke_subagent` / `run_workflow` in AGY; `Explore`/`Task`, `/agent`, or `/fleet` in Copilot CLI).
   - **On-Demand Specialist Capability Packs**: Five packs (`ask-troubleshooter`, `ask-git-troubleshooter`, `ask-contract-specialist`, `ask-release-manager`, `ask-skill-auditor`) engage conditionally (see **Subagent Roles & Governance Mappings**).
5. **Automated Testing, Quality & Inner-Loop TDD**:
   - **Profile 0 (Direct Response - Informational / Read-Only / Trivial)**: Answer directly. **Zero Git operations and zero test execution.**
   - **Profile A (Fast-Track - Bugs, Tweaks, Small Features)**: Direct developer loop (`Developer` -> `Verifikation` -> `CommitManager`). Tests run only when executable code was modified; omitted for markdown, docs, comments, or non-testable files.
   - **Profile B (Standard Features)**: Architecture Contract -> `Developer` Inner-Loop TDD -> `Verifikation` gate.
   - **Profile C (Complex / Architectural)**: Modular Contracts -> Skeletons/Integration Tests (`Tester`) -> Implementation (`Developer`) -> Verification.
   - **Purpose-Driven & Targeted Test Execution**: Tests run ONLY when executable code was modified and tests apply. Target only affected test files/classes (`--filter`, specific paths, or `run-fast-gate -TestFilter` in one inner-loop turn); full suite runs once during final verification.
   - **No-Premature-Tests Invariant (No Premature Tests or Formatters)**: Zero test or formatter execution during concept drafting (`docs/concepts/`) and feature specification (`docs/features/`). Never run test runners, fast-gates, or formatters (`spotlessCheck`/`spotlessApply`, `cargo fmt`, `dotnet format`, `ruff format`, `gofmt`) speculatively before code/tests are edited or during intermediate edits (for Gradle, pass `-x spotlessCheck`). Stage-1 fast-gate auto-bypasses build/test when no executable code changed (override via `-Force`).
   - **Two-Stage Quality Gate (Shift-Left Validation)**:
     - **Stage 1 (Deterministic Fast-Gate - Zero Tokens)**: Build, semantic linter, quiet tests, Clean Architecture check, and Safe-Rust/Secret guardrails via `pwsh -NoProfile -File ./scripts/run-fast-gate.ps1` (`run-fast-gate.sh`) after code changes. Pure formatters (`spotlessCheck`, `cargo fmt`, `dotnet format`) and line-ending checks defer strictly to `prepare-commit`.
     - **Stage 2 (Concise Traceability Gate)**: `Verifikation` audits acceptance criteria, Clean Architecture, and correctness.
   - **Zero-Token Log Compaction**: Compact build/test failures via `pwsh -NoProfile -File ./scripts/collect-test-failures.ps1` (`collect-test-failures.sh`) and `run-fast-gate.ps1` instead of ingesting raw CLI dumps.
   - **Verifier-Based Routing**: Tasks **with a local verifier** (compiler, linter, unit tests) route to `gpt-6.1-terra-low` / `gpt-6.2-sol` (`low`/`medium`/`high`) or `gemini-4-neon-medium`; tasks **without a verifier** (code review, spec alignment, doc analysis) route to `gemini-4-hydrogen-high` (8.7% hallucination-rate guardrail).
   - **Test Integrity, Escalation Trigger & `HANDOVER` Reset**: Adjust test fixtures to match contracts, never weaken or delete assertions (100% AAA pass rate). Syntax/build errors allow **max. 1 retry on the same model** and **never** trigger a model upgrade. A model upgrade triggers only after **2 failed logic/test cycles** with a clean context reset via `HANDOVER` (`spec`, `relevant_code_excerpt`, `diff`, `exact_error_message`) before escalating.
   - **Synthetic Evaluation Suite (Eval-Harness)**: Asserted via `evals/eval-cases.json` and `scripts/run-evals.ps1` (`run-evals.sh`).
6. **Internationalization, UI/UX Tokens & Accessibility (i18n / l10n / a11y)**: 0% hardcoded user strings; bilingual resources in German (`de`) and English (`en`); semantic UI/UX design tokens, keyboard accessibility, and multimodal visual verification where applicable.
7. **Requirements Governance & Modular Architecture**:
   - Small projects (< ~30–50 items) use single `REQUIREMENTS.md`. Scaled systems partition into `docs/requirements/modules/<module>.md` with `REQUIREMENTS.md` as Hub/Registry.
   - **Living Modular Documentation**: Grow specs as isolated files (`docs/features/FEAT-<SCOPE>-XXX-<slug>.md`). Updates touch only the single feature file and append a line to `docs/ROADMAP.md` (zero-full-diff guarantee).
   - **Concept Workflows & Mandatory Schema**: Draft in `docs/concepts/drafts/` (`inspect-feature-specs.ps1 -NewConcept`, matching [`docs/templates/CONCEPT_TEMPLATE.md`](docs/templates/CONCEPT_TEMPLATE.md); Problem Statement, Trade-Offs, High-Level Architecture, Phased Plan, Open Questions, Given-When-Then Preview; no free-form concepts). Output recommended **Planning/Distillation** and **Implementation** models after creating/updating; if complexity exceeds the active model tier (`Profile C` or `> 272k` on `ECO`), **halt with an explicit warning** before editing (offer model switch, phase split, or override). Plural `docs/concepts/` is standard (compatible with `docs/concept/`), supporting dual tracks:
     1. **`concept > req > impl` (Standard / Complex Features)**: Distill draft into `docs/features/FEAT-*.md` (escalating contradictions to user) and archive to `docs/concepts/archive/` (`inspect-feature-specs.ps1 -ArchiveConcept`). Downstream implementation roles never read concept files.
     2. **`concept > impl` (Fast-Track / Prototypes)**: Approved draft serves directly as working contract, is archived to `docs/concepts/archive/`, and implemented directly via Developer Inner-Loop TDD.
   - **Lazy Loading Protocol**: Query features via `scripts/inspect-feature-specs.ps1` or read only the Hub index to load strictly the single affected file. Scoped IDs: `REQ-<SCOPE>-XXX` (`PROPOSED`, `APPROVED`, `IN_PROGRESS`, `IMPLEMENTED`, `VERIFIED`, `DEPRECATED`).
8. **User Decision on Conflicts**: Escalate discrepancies, distillation contradictions, or requirement conflicts directly to user.
9. **Immutability of Existing Requirements**: Modified only with explicit user instruction.
10. **100% Coverage for Functional Features**: Enterprise features require approved requirements; minor tweaks do not require requirement overhead.
11. **Dynamic Model Allocation & Universal Execution Strategy**:
    - **Right-Sizing into 3 Classes** ([rules/model-tiers.json](rules/model-tiers.json)):
      - **ECO (Profile 0/A & Phased B)**: `gpt-6.1-terra-low` (Profile A), `gpt-6.1-terra-medium` / `gpt-6.2-sol-low` (Profile B), `gemini-4-hydrogen-medium` (routine distillation), `flash` / `gemini-3.8-flash-low`, `claude-haiku-5.5`.
      - **BALANCED / QUALITY (Profile B & Split C)**: With verifier (<= 272k): `gpt-6.2-sol-medium`, `claude-sonnet-5.5`, `gemini-4-neon-medium` (Enterprise LTS base: `gpt-5.3-codex`); without verifier: `gemini-4-hydrogen-high`. Keep same-family models within one thread (throttling effort) or switch families only across a clean `FEAT-*.md` boundary/subagent to preserve KV-cache.
      - **PREMIUM (Unsplit Profile C)**: **Split-First** into Profile B phases; if unsplit, `gpt-6.2-sol-high` / `grok-4.7` (<= 272k) or `gemini-4-neon-high` (> 272k) (**Subject to Mandatory Quota Protection User Gate**).
    - **Hard 272k Input-Token Gate (`GPT-6.2 Sol`) & Locked Tiers**: Above **272k input tokens** (2x `Sol` input pricing), auto-switch `gpt-6.2-sol` to `gemini-4-hydrogen-medium`/`high` (logs/docs) or `gemini-4-neon-high` (multi-module/agent sessions). `hydrogen-xhigh`, `terra-max`, `carbon-low`/`high`, and `argon` are excluded; `gemini-4-neon-xhigh` and `gemini-4-carbon-medium` are **manual escalation only**.
    - **Quota Protection User Gate**: On Profile C / Premium tasks, `Control` pauses and offers `[1] Premium`, `[2] Balanced`, `[3] Eco` (bypassed via `--eco`, `--balanced`, `--premium`).
    - **Compound Phased Execution & Zero-Reload Invariant (Default Strategy)**: Single-context persona transitions preserve prefix continuity (75–90% KV-cache discounts).
      - **Zero-Reload Core Invariant**: In Profile 0/A/B, core rules are embedded here; do NOT load core skill files. Load `SKILL.md` strictly for the 5 On-Demand Specialists (or invoke via `/agent` in Copilot).
      - **Zero-Probe Environment Detection**: Infer `multi_agent` vs. `sequential_persona` from tool declarations without running `detect-models.ps1` during normal tasks.
    - **Selective Subagent Forking, `run_workflow` & Parallel Execution**: Reserve `invoke_subagent` (`research` with `Model: "flash"`), Copilot `Explore`/`Task` built-ins, or `/fleet` for noisy searches or independent Profile C modules (`Workspace: "share"` in AGY). Use AGY `run_workflow` for structured fan-out; never start `/swarm` unless requested. In Copilot CLI, pair `/plan`, `/autopilot`, and `&`/`/delegate` (guarded by `PreToolUse` hooks via `scripts/hook-pre-tool-guard.ps1/.sh`); use `agy usage` for zero-token quota checks.
    - **Thinking Budget Clamping & Reasoning Token Guardrail**: Clamp reasoning effort (`agy --effort low|medium|high|xhigh|max` / Copilot `/model` effort) to `minimal`/`low` during mechanical phases (TDD implementation, test fixes, Git lifecycle).
    - **Two-Zone Prompt Cache Architecture (Byte-Stable Frozen Prefix)**: Zone 1 (Static Frozen Prefix: base governance, tool declarations, schemata) remains 100% byte-identical across turns to maximize KV-cache hits (75-90% discount). Zone 2 (Dynamic Tail: diffs, logs, user input) is strictly append-only at prompt tail.
    - **Terminal & Context Hygiene**: Run PowerShell with `-NoProfile` (on Windows, prefer `pwsh -NoProfile`, falling back immediately to `powershell -NoProfile` if `pwsh` resolves to a sandbox-blocked `WindowsApps\pwsh.exe` Store alias) and testrunners in quiet mode (`-q`, `--verbosity quiet`). Record telemetry zero-turn via `-RecordTelemetry` on `run-fast-gate`/`prepare-commit` (invoke `record-telemetry.ps1` standalone only for explicit profiling).
12. **Branch & PR Process Model**: Dedicated branches (`feat/`, `fix/`, `refactor/`). Squash-and-merge via PRs after developer testing and passing CI.
    - **Purpose-Bound Git Operations**: Git status/branch checks execute ONLY when committing, pushing, or creating PRs, never proactively during read-only queries or edits.
13. **Four-Step Codebase Analysis Protocol & Progressive Disclosure**: Check baseline (`ARCHITECTURE.md`) -> Sync if needed (`ask-contract-specialist`) -> Deduce state from module docs -> Targeted code inspection only when essential: inspect signatures/contracts first via `scripts/get-code-outline.ps1` and load full implementation files **only** when directly modified by the active `AC-*` (or for localized single-file fixes).
14. **Lifecycle Action Execution Governance (Commit, Push, PR Merge, Release)**:
    - **Strict Atomic Action**: Execute only what was requested (commit does not auto-push).
    - **Deferred Format & Commit Preparation (`prepare-commit` - Single Execution)**: Pure formatting (`spotlessCheck`/`spotlessApply`, `cargo fmt`, `dotnet format`, `ruff format`, `gofmt`), whitespace-only cleanup, and OS-native line-ending normalization (`CRLF` on Windows, `LF` on Linux/macOS unless `.gitattributes`/`.editorconfig` requires otherwise) run **exclusively once** via `scripts/prepare-commit.ps1` (`prepare-commit.sh`) at commit prep (asking user on ambiguous legacy files).
    - **Two Commit Modes**:
      - *Prepare Commit*: Run `prepare-commit -RevertWhitespaceOnly -FixLineEndings`, present commit message for review, and upon acceptance (no intervening edits) run `git commit` **directly with that exact approved message** without re-running `prepare-commit`, formatters (`spotless`), or gates.
      - *Direct Commit*: Skip message confirmation, but **still execute** `prepare-commit -Direct` once before `git commit`.
    - **State-Driven Prerequisites, Next-Step Offering & Clean Release Tagging**: Resolve prerequisites automatically, suggest the next logical step, pause on anomalies, and tag HEAD directly on `main` (`vX.Y.Z`, no standalone changelog commits).
15. **Adaptive Governance Strictness Levels**: `Standard` (Default), `Enterprise`, `Legacy`, `Prototype`.
16. **Purpose-Driven Execution & Anti-Ceremony Guardrail (No Process for Process's Sake)**:
    - Zero Git operations and zero test execution on read-only tasks. No test execution for markdown, docs, comments, or static text assets. Small fixes bypass requirement/arch ceremony.
    - **MCP & External Tool Governance (Local-First Priority)**: Deterministic local scripts (`scripts/*.ps1`, `scripts/*.sh`) take precedence over external MCP tools.
17. **Evidence-Based LLM Evolution & Anti-Churn Policy**:
    - Adaptations to real LLM/model/platform evolution (`rules/model-tiers.json`) are supported (via `ask-skill-auditor`); do NOT propose speculative splits of the saturated `1 + 5` V2 structure when `test-skills.ps1` and `run-evals.ps1` pass 100%.

## Subagent Roles & Governance Mappings
SSOT: [`rules/model-tiers.json`](rules/model-tiers.json):
- **Core Lifecycle**: `Control` (`ask-control` — Planning, Contracts, Inner-Loop TDD, Two-Stage Gate, Lifecycle Git).
- **On-Demand Specialist Capability Packs**: `Troubleshooter` (`ask-troubleshooter`), `GitTroubleshooter` (`ask-git-troubleshooter`), `ContractSpecialist` (`ask-contract-specialist`), `ReleaseManager` (`ask-release-manager`), `SkillAuditor` (`ask-skill-auditor`).

## Context Isolation & Compaction Protocol
- Pass downstream agents strictly scoped context. Synthesize concise State Checkpoints (max 3–5 bullets), never echo full modified files, and apply **Cache-Aware Context Hygiene** (`rules/model-tiers.json`): stay silent (`keep`) during in-flight flows and directly before final small Git steps (`commit`/`push`); emit a 1-line `Context Hint:` recommending `/compact` (`agy conversations compact` offline) only when continuing the same task after heavy noise/near 272k, or a fresh session (`/clear` in Copilot CLI / new conversation in AGY) after task completion before an unrelated topic or on context poisoning.
- **Situative `.agent-state.json` & Escalation `HANDOVER` (Scratch/Temp Only)**: Never write `.agent-state.json` in regular single-thread runs; write it exclusively in the scratch/temp directory on explicit Copilot thread switch, and use the 4-field `HANDOVER` reset on model upgrades after 2 failed logic/test cycles.

## Client Directory Compatibility (`_agents` for AGY vs. `.agents` for Copilot)
- **Google Antigravity (AGY / Gemini)**: `./_agents/`, `~/_agents/` + `~/.gemini/config/`, optional `.agent/hooks.json` / `hooks.json` (`20,000`-token rules budget).
- **GitHub Copilot (CLI & VS Code)**: `./.agents/` + `.github/copilot-instructions.md` + `.github/instructions/*.instructions.md` + `.github/agents/*.agent.md`, `~/.agents/` + `~/.copilot/instructions/` + `~/.copilot/agents/`, optional `hooks/`.
- Submodule/link operations strictly target the host repository root.
