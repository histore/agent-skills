# Agent Skills & Subagent Roles (`agent-skills`)

[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)

A modular, reusable repository of specialized AI subagent roles, skills, zero-token automation scripts, and governance rules designed for modern software development with Antigravity / Gemini agents and cross-platform AI assistants.

**Core Mission — High Engineering Quality at Minimum Necessary Cost**:
1. **Maximum Result Quality**: Enforces **Clean Architecture**, **Clean Code** (SOLID, Safe Rust), **Inner-Loop TDD**, **Two-Stage Shift-Left Quality Gates**, and **Zero-Data-Loss Safety Guardrails**.
2. **Minimum Necessary Cost**: Slashes token and compute expenditure via **Compound Phased Execution** (75–90% KV-cache discounts), **Adaptive T-Shirt Profiles** (70–80% fast-track savings), **Sweet-Spot Model & Reasoning Allocation**, **Zero-Token Deterministic Scripts**, and strict **Anti-Ceremony / Context Isolation Guardrails**.

All skills and rules are designed to be general and reusable across diverse software projects. Programming languages, frameworks, libraries, and toolchains are never hardcoded; agents dynamically discover and adapt to the target project's conventions, manifests, and architecture.

## Structure

```text
agent-skills/
├── AGENTS.md               # Master guidelines and subagent governance rules
├── COMMON_WORKFLOWS.md     # Engineering workflows & invocation cheat sheet (AGY & Copilot)
├── ARCHITECTURE.md         # System architecture baseline
├── LICENSE                 # Apache License 2.0
├── hooks/                  # Declarative PreToolUse guardrail templates (Copilot CLI & AGY)
├── rules/
│   ├── clean-architecture.json # Declarative Clean Architecture layer rules and metric thresholds
│   ├── model-tiers.json    # Universal model tier mapping and thinking budgets
│   └── subagents.md        # Architectural rules and context-isolation protocol
├── scripts/                # Zero-token deterministic automation, linting, and verification scripts
└── skills/                 # 6 Consolidated Capability Packs
    ├── ask-control/                # Unified Core Lifecycle Engineer & Orchestrator
    ├── ask-troubleshooter/         # Diagnostics, Bug RCA, Adversarial Review, Refactoring & Profiling
    ├── ask-git-troubleshooter/     # Git Safety, Conflicts & Recovery (Zero Data Loss)
    ├── ask-contract-specialist/    # Living Specs, API Contracts, DB Migrations, Arch Sync & i18n
    ├── ask-release-manager/        # Release Automation, DevOps, SemVer & Security Audits
    └── ask-skill-auditor/          # Goal-Driven Skillset Auditing, Anti-Oscillation & LLM Evolution
```

> [!TIP]
> **Daily Development Cheat Sheet**:
> For practical prompt patterns, dual-system command mappings, and execution workflows comparing Google Antigravity and GitHub Copilot, see [COMMON_WORKFLOWS.md](COMMON_WORKFLOWS.md).

## Available Roles & Capability Packs (V2 Architecture)

### 1. Unified Core Lifecycle Engineer (`ask-control`)
- **Control** (`BALANCED` for Contracts/Architecture, `ECO` / `minimal` reasoning during Inner-Loop implementation):
  Universal central workflow orchestrator and full-lifecycle software engineer. Executes end-to-end development phases via **Compound Phased Execution** in Antigravity or **Sequential Persona Transitions** in GitHub Copilot:
  - **Dynamic Tech Stack Discovery**: Dynamically identifies project language, framework, and test runners without hardcoded assumptions.
  - **T-Shirt Sizing & Execution Profiles**: Profile 0 (Direct Response, zero git/tests), Profile A (Fast-Track Developer Inner-Loop TDD), Profile B (Standard feature engineering with contracts), Profile C (Complex architecture redesigns).
  - **Inner-Loop TDD**: Author targeted unit tests (AAA pattern), implement Clean Code, in-place refactor, enforce escalation triggers (max. 1 same-model syntax/build retry; model upgrade with `HANDOVER` reset after 2 failed logic/test cycles), and enforce Safe Rust (zero `unsafe`).
  - **Two-Stage Quality Gate**: Single-command deterministic Stage-1 fast-gate (`pwsh -NoProfile -File ./scripts/run-fast-gate.ps1`), followed by Stage-2 concise requirement and Clean Architecture verification.
  - **Lifecycle Action Governance**: Atomic Git commits and PR creation with host workspace scoping and submodule isolation (`_agents`/`.agents`).

### 2. On-Demand Specialist Capability Packs
Five domain-specific capability packs engaged conditionally when deep specialization is required:
1. **Troubleshooter** (`ask-troubleshooter`, `Tier 1 | Deep Reasoning`):
   Consolidated diagnostics and code health: systematic root cause analysis (RCA), failing reproduction test specifications (Phase RED), adversarial code review (hunting edge-case regressions, concurrency hazards, memory leaks), safe Fowler refactoring, and startup/throughput profiling (`benchmark-startup.ps1`).
2. **GitTroubleshooter** (`ask-git-troubleshooter`, `Tier 1 | Deep Reasoning`):
   Git safety and recovery: diagnoses repository anomalies and creates pre-mutation safety snapshots (`diagnose-git-state.ps1 -CreateSnapshot`), resolves 3-way merge/rebase conflicts, recovers detached states via reflog, and enforces a strict zero-data-loss invariant.
3. **ContractSpecialist** (`ask-contract-specialist`, `Tier 2 | Analytical`):
   System specifications and contracts: authors living feature specs (`docs/features/FEAT-*.md`) and concept tracks (`concept > req > impl` and `concept > impl`) via `inspect-feature-specs.ps1`, requirements governance (`lint-requirements.ps1`), REST OpenAPI / gRPC Protobuf contracts (`lint-api-contracts.ps1`), database migrations and ORM models (`lint-db-migrations.ps1`), incremental architecture synchronization (`get-arch-diff.ps1`), and bilingual i18n audits (`audit-i18n.ps1`).
4. **ReleaseManager** (`ask-release-manager`, `Tier 4 | Fast Deterministic`):
   Release automation, DevOps, and security: calculates SemVer bumps (`calculate-semver.ps1`), generates release notes and `CHANGELOG.md` (`generate-changelog.ps1`), audits GitHub Actions workflows and Dockerfiles (`lint-ci-workflows.ps1`), runs dependency CVE and secret security audits (`run-security-audit.ps1`, `scan-guardrails.ps1`), and creates clean Git release tags on `main`.
5. **SkillAuditor** (`ask-skill-auditor`, `Tier 2 | Analytical`):
   Goal-driven skillset auditor and anti-oscillation specialist: executes the 10-rule deterministic audit catalog (Rules A1–A10), classifies findings into Corrections `[K]`, Redundancies `[R]`, and Improvements `[V]`, filters out stylistic/ping-pong churn via a strict Value-vs-Churn Gate (`STATUS: CONVERGED`), and performs LLM-evolution self-audits.

## Four-Step Codebase Analysis Protocol

1. **Check Modular Baseline**: Inspect `ARCHITECTURE.md`, `docs/architecture/modules/*.md`, and `.arch-sync.json`.
2. **Synchronize if Needed**: Run `ContractSpecialist` (`ask-contract-specialist` via `get-arch-diff.ps1/.sh`) if module docs are outdated.
3. **Deduce from Module Docs**: Derive contracts, dependencies, and state flows from `docs/architecture/modules/<module>.md` to avoid whole-repo scans.
4. **Targeted Code Inspection**: Inspect structural outlines (`get-code-outline.ps1/.sh`) and read concrete source files only for essential low-level details (localized fixes inspect the single target file directly).

## Recommended Workflow: Concept Draft > Feature > Implementation

For new features, architectural changes, and non-trivial enhancements, `agent-skills` is designed around a **three-stage lifecycle** that keeps context lean, prevents premature coding, and preserves 75–90% KV-cache efficiency:

```text
  1. Concept Draft (CONCEPT-*)          2. Feature Spec (FEAT-*)           3. Implementation (impl)
  docs/concepts/drafts/                 docs/features/                     ask-control (Profile B/C)
  ──────────────────────────────   ──►  ───────────────────────────   ──►  ───────────────────────────
  • Explore problem & trade-offs        • Distill Given-When-Then AC       • Read ONLY target FEAT-*.md
  • Zero tests / zero code edits        • Archive draft to archive/        • Inner-Loop TDD + Fast-Gate
```

### Workflow Guideline (When to Use Which Track)

| Task Type | Recommended Path | Entry Point |
| :--- | :--- | :--- |
| **Q&A / Analysis** (Profile 0) | Direct answer (no docs, no git, no tests) | `/ask-control <question>` |
| **Small Bugfix / Tweak / Docs** (Profile A) | Direct Inner-Loop TDD (bypass concept & spec ceremony) | `/ask-control Fix <bug>` |
| **Prototype / Internal Tool** (Track B: `concept > impl`) | **Concept Draft** $\rightarrow$ Archive $\rightarrow$ Direct Implementation | `/ask-contract-specialist` $\rightarrow$ `/ask-control` |
| **Standard / Complex Feature** (Track A: `concept > req > impl`) | **Concept Draft** $\rightarrow$ **Feature Spec (`FEAT-*`)** + Archive $\rightarrow$ **Implementation** | `/ask-contract-specialist` $\rightarrow$ `/ask-control` |

1. **Stage 1 — Concept Draft (`docs/concepts/drafts/`)**:
   Start exploratory ideas and feature proposals as a structured draft (`inspect-feature-specs.ps1 -NewConcept` or `/ask-contract-specialist`) matching [`docs/templates/CONCEPT_TEMPLATE.md`](docs/templates/CONCEPT_TEMPLATE.md). Refine trade-offs, architecture, and phases with the agent before writing code. *Zero tests or formatters run during this stage.*
2. **Stage 2 — Feature Specification (`docs/features/FEAT-<SCOPE>-XXX-<slug>.md`)**:
   - **Track A (`concept > req > impl`, Default for Standard/Complex Features)**: Distill the approved concept into an isolated `FEAT-*.md` specification with Given-When-Then acceptance criteria, register it in `docs/ROADMAP.md`, and archive the draft to `docs/concepts/archive/` (`-ArchiveConcept`).
   - **Track B (`concept > impl`, Fast-Track Prototypes)**: Archive the approved draft immediately and proceed directly to implementation without creating a `FEAT-*.md`.
3. **Stage 3 — Implementation (`impl`)**:
   Hand the single target `FEAT-*.md` (or archived Track B concept) to `ask-control` (or GitHub Copilot). Downstream implementation roles (`Architekt`, `Developer`, `Verifikation`) read **only** that single spec—never old concept drafts—and execute Inner-Loop TDD, Stage-1 Fast-Gate (`run-fast-gate`), Stage-2 review, and atomic Git commit (`prepare-commit`).

For copy-paste prompt patterns across Google Antigravity and GitHub Copilot, see [COMMON_WORKFLOWS.md](COMMON_WORKFLOWS.md#5-concept-ideation-refinement--distillation).

## Universal Model Tiering & Compound Execution Strategy

This repository supports cross-platform execution across **Google Antigravity**, **GitHub Copilot**, **Cursor**, and standalone LLM environments. Detailed tier mappings, thinking budgets, and platform preferences are specified in [`rules/model-tiers.json`](rules/model-tiers.json).

> [!TIP]
> **Cost-Efficiency & Sweet-Spot Policy**: Always hit the "sweet spot" balancing cognitive capability and cost-efficiency. Avoid wasteful over-provisioning (flagship models for simple deterministic tasks or file grepping) as well as destructive under-provisioning (starving complex architectural, diagnostic, or security analysis with underpowered models that cause hallucination loops, test thrashing, or flawed system designs). In multi-agent environments, subagents default to `inherit` to preserve session fidelity without artificial downgrades. For divergent research, dispatch lightweight models (`flash`). For mechanical lifecycle tasks (commit, PR, release), dispatch reliable models (`flash`), strictly avoiding underpowered tiers (`flash_lite`). For complex profiles (Profile C) or persistent diagnostic impasses, escalate to flagship models (`pro`) or high reasoning depth.
> **Cost-Guardrail (Budget Protection)**: Automatically throttles subagent dispatches or triggers an advisory confirmation gate when `PREMIUM` flagship models exceeding the dynamic thresholds in [`rules/model-tiers.json`](rules/model-tiers.json) (`cost_guardrail.routine_task_thresholds`) are active for routine or mechanical operations.

### Execution Strategy & Modes
1. **Compound Phased Execution (Default & Recommended)**:
   - The primary agent executes role phases sequentially within a single persistent session (Control -> Requirement -> Architekt -> Developer -> Verifikation).
   - **KV-Cache Continuity**: Retaining the conversation history unlocks 75–90% prompt caching discounts across turns, dramatically slashing latency and token expenditure.
   - **Calibrated Thinking Budgets**: Inner-Loop implementation and test execution clamp reasoning budgets to `minimal` (`ECO` / Flash Split-Phase) because compiler diagnostics and test suites act as deterministic ground truth.
   - **Terminal Hygiene**: Scripts and testrunners run quietly (`dotnet test --verbosity quiet`, `cargo test -q`, PowerShell `-NoProfile`) to eliminate terminal spam.
2. **Selective Subagent Forking & Parallel Orchestration (Antigravity & GitHub Copilot CLI)**:
   - Subagents (`invoke_subagent` / `run_workflow` / user-invoked `/swarm` in AGY; native subagents & `/fleet` in Copilot CLI) are leveraged selectively for **divergent, high-noise exploration** or independent Profile C modules to avoid polluting the primary thread's cache prefix.
3. **Sequential Persona Mode (IDE Chat / Cursor / Single-Model)**:
   - In single-model sessions or when maximizing KV-cache continuity, a single agent executes role phases sequentially using calibrated thinking budgets (paired with `/plan`, `/autopilot`, and `/compact` in Copilot CLI).

### Zero-Token Runtime Capability Detection & 24h Persistent Caching
During normal tasks, agents infer the environment (`multi_agent` vs. `sequential_persona`) directly from available tool declarations without running scripts (**Zero-Probe Environment Detection**). For explicit diagnostics or manual environment checks at zero token cost:

```powershell
# Windows (Cached for 24 hours across sessions & skills)
pwsh -NoProfile -ExecutionPolicy Bypass -File ./_agents/scripts/detect-models.ps1

# Force on-demand re-probe
pwsh -NoProfile -ExecutionPolicy Bypass -File ./_agents/scripts/detect-models.ps1 -Force
```
```bash
# macOS / Linux (Cached for 24 hours across sessions & skills)
bash ./_agents/scripts/detect-models.sh

# Force on-demand re-probe
bash ./_agents/scripts/detect-models.sh --force
```

### Deterministic Automation & Zero-Token Script Toolkit (`scripts/`)

To minimize LLM token consumption, eliminate non-deterministic hallucinations, and protect the context window from massive terminal log dumps, repetitive operational checks are offloaded to high-performance local scripts (PowerShell & Bash parity):

| Script | Relevant Role(s) | Functionality |
| :--- | :--- | :--- |
| `detect-models.ps1/.sh` | `ask-control` | Probes active environment, model catalog, and cost-guardrail thresholds with 24-hour persistent local disk caching. |
| `detect-tech-stack.ps1/.sh` | `ask-control` | Auto-detects programming languages, build systems, package managers, and test runners. |
| `run-fast-gate.ps1/.sh` | `ask-control` | Stage 1 Zero-Token compiler, linter, and quiet test suite fast gate. |
| `run-all-gates.ps1/.sh` | `ask-control` | Unified quality gates orchestrator running all static zero-token linters and Stage 1 fast gate. |
| `lint-clean-architecture.ps1/.sh` | `ask-control`, `ask-troubleshooter` | Evaluates declarative layer import boundaries ([`rules/clean-architecture.json`](rules/clean-architecture.json)) and code metric limits. |
| `lint-android-contracts.ps1/.sh` | `ask-control`, `ask-troubleshooter` | Enforces Android/Kotlin/KMP guardrails (`CursorLeak`, `ContentProvider` `notifyChange`, Manifest/Compose checks). |
| `lint-cpp-qt-contracts.ps1/.sh` | `ask-control`, `ask-troubleshooter` | Enforces C++/Qt/QML guardrails (`Q_OBJECT`, `Q_PROPERTY` `NOTIFY`, Qt 6 `Connections` syntax). |
| `hook-pre-tool-guard.ps1/.sh` | `ask-control` | Zero-token `PreToolUse` safety hook for Copilot CLI & AGY blocking destructive Git commands, `_agents`/`.agents` staging, and Rust `unsafe` edits. |
| `scan-guardrails.ps1/.sh` | `ask-release-manager`, `ask-control` | Pre-commit scanner enforcing Safe Rust (0 `unsafe`), secret leak prevention, and terminal hygiene (`-SkipLineEndings` available for inner-loop code checks). |
| `prepare-commit.ps1/.sh` | `ask-control` | Zero-token commit preparation: deferred format checks, whitespace-only diff cleanup, OS-native line-ending normalization (`CRLF` on Windows, `LF` on Linux/macOS unless `.gitattributes`/`.editorconfig` requires otherwise; user decision on ambiguous files), and commit message drafting (`-Direct` skips confirmation without skipping format checks). |
| `lint-requirements.ps1/.sh` | `ask-contract-specialist` | Validates requirement formatting, duplicate detection, and allocates scoped IDs (`REQ-<SCOPE>-XXX`). |
| `calculate-semver.ps1/.sh` | `ask-release-manager` | Parses Conventional Commits to deterministically calculate next SemVer tag (`major`, `minor`, `patch`). |
| `generate-changelog.ps1/.sh` | `ask-release-manager` | Generates Keep-a-Changelog compatible release notes from git commits since last tag. |
| `audit-i18n.ps1/.sh` | `ask-contract-specialist` | Verifies key parity between German (`de`) and English (`en`) localization resource files. |
| `generate-pr-summary.ps1/.sh` | `ask-control` | Generates structured PR descriptions, commit listings, and test evidence summaries. |
| `diagnose-git-state.ps1/.sh` | `ask-git-troubleshooter` | Analyzes branch state, dirty working tree, diverged commits, merge/rebase status, and creates zero-data-loss backup snapshots (`-CreateSnapshot`). |
| `run-security-audit.ps1/.sh` | `ask-release-manager` | Universal dependency CVE audit runner (`dotnet list package --vulnerable`, `cargo audit`, `npm audit`, `pip-audit`). |
| `check-test-coverage.ps1/.sh` | `ask-control` | Parses Cobertura XML, LCOV, and coverage JSON to assert coverage threshold compliance. |
| `collect-test-failures.ps1/.sh` | `ask-troubleshooter`, `ask-control` | Parses JUnit/TRX test reports and extracts compacted failure messages and stack traces. |
| `benchmark-startup.ps1/.sh` | `ask-troubleshooter` | Measures cold/warm CLI or application startup latency (min, avg, median, p95, max). |
| `lint-db-migrations.ps1/.sh` | `ask-contract-specialist` | Lints database migrations for versioning, `.up.sql`/`.down.sql` symmetry, and destructive DDL statements. |
| `lint-api-contracts.ps1/.sh` | `ask-contract-specialist` | Validates OpenAPI schema structure, internal `$ref` pointers, Protobuf tags, and GraphQL schemas. |
| `find-orphaned-assets.ps1/.sh` | `ask-troubleshooter`, `ask-contract-specialist` | Detects unreferenced media files and unindexed modular documentation files. |
| `lint-ci-workflows.ps1/.sh` | `ask-release-manager` | Lints GitHub Actions workflows for syntax, least-privilege `permissions:`, and `-NoProfile` hygiene. |
| `lint-docs.ps1/.sh` | `ask-contract-specialist` | Validates relative markdown links (ignoring fenced/inline code) and modular architecture parity. |
| `inspect-feature-specs.ps1/.sh` | `ask-contract-specialist`, `ask-control` | Living modular feature spec inspector, concept scaffolding (`-NewConcept`), and state checkpoint hash tracker. |
| `get-arch-diff.ps1/.sh` | `ask-contract-specialist` | Identifies modified host files since last sync commit, strictly excluding submodules. |
| `get-code-outline.ps1/.sh` | `ask-control`, `ask-troubleshooter` | Extracts compact structural AST/signature outlines so agents inspect interfaces before reading large files. |
| `record-telemetry.ps1/.sh` | `ask-control` | Zero-overhead lifecycle event and duration recorder. |
| `show-telemetry.ps1/.sh` | `ask-control` | Formats local telemetry run history. |
| `run-evals.ps1/.sh` | `ask-control` | Runs synthetic evaluation cases ([`evals/eval-cases.json`](evals/eval-cases.json)) against governance and skill file invariants. |
| `setup-agent-skills.ps1/.sh` | Setup / Admin | Automates integration of agent-skills globally (user level) or into target projects (with optional `-InitDocs` scaffolding). |
| `test-skills.ps1/.sh` | CI / Quality Gate | Comprehensive test harness validating all skills, scripts, links, and line endings. |

## Lifecycle Action Execution Governance

Lifecycle actions (`commit`, `push`, `pr merge`, `release`) follow seven core rules (full details in [AGENTS.md](AGENTS.md) and [COMMON_WORKFLOWS.md](COMMON_WORKFLOWS.md)):

1. **Strict Atomic Scope**: Execute only what was requested (e.g. `commit` never auto-pushes).
2. **State-Driven Prerequisites**: Automatically resolve prerequisites first (e.g. commit uncommitted changes before `push`).
3. **Proactive Next-Step Offering**: Suggest the logical successor action upon completion.
4. **Adaptive Gate & Commit Modes**: *Prepare Commit* runs `prepare-commit` (deferred format check + whitespace/CRLF cleanup) and presents the message for approval; once confirmed (with no intervening edits), `git commit` executes directly without re-running checks. *Direct Commit* skips confirmation while still running `prepare-commit -Direct`.
5. **Explicit User Override**: Combined instructions (e.g. "commit and push") execute as requested.
6. **Anomaly Gate**: Pause for confirmation on detached HEAD, merge conflicts, out-of-scope files, or ambiguous CRLF normalizations.
7. **Clean Release Tagging**: Apply release tags (`vX.Y.Z`) directly to HEAD on `main` without standalone changelog commits on `main`.

## Integration & Usage Guide (Project & User Level)

`agent-skills` can be deployed at two distinct scopes depending on your workflow:
- **User Level (Global Machine Scope)**: Configured once per developer workstation. All skills, governance rules, and the `ask-control` orchestrator are instantly active across every folder and project you open without modifying repository files or adding submodules.
- **Project Level (Repository / Team Scope)**: Embedded directly into a specific project (via lightweight directory link or Git submodule). Shares rules, architecture contracts, and deterministic CI/CD verification scripts with the entire team.

Both **Google Antigravity (AGY / Gemini)** and **GitHub Copilot (VS Code & CLI)** are fully supported at both levels.

> [!TIP]
> **Daily Usage Flow**: Once integrated, start new features or larger changes with **Concept Draft $\rightarrow$ Feature Spec (`FEAT-*`) $\rightarrow$ Implementation** (see [Recommended Workflow](#recommended-workflow-concept-draft--feature--implementation) and [COMMON_WORKFLOWS.md](COMMON_WORKFLOWS.md)), while small bugfixes and Q&A run directly via `ask-control`.

---

### Integration Matrix: At a Glance

| AI Assistant | Canonical Directory | User Level (Global Machine Scope) | Project Level (Project Scope) |
| :--- | :--- | :--- | :--- |
| **Google Antigravity (AGY / Gemini)** | **`_agents`** | `~/_agents/` linked into `~/.gemini/config/` (`skills`, `rules`) + optional `~/.gemini/GEMINI.md` | Directory link or submodule in `_agents/` + project `AGENTS.md` |
| **GitHub Copilot (VS Code & CLI)** | **`.agents`** | `~/.agents/` + Zero-Reload inlined `~/.copilot/instructions/agent-skills.instructions.md` + `~/.copilot/agents/*.agent.md` | Directory link or submodule in `.agents/` + `.github/copilot-instructions.md` + `.github/agents/*.agent.md` |
| **Automated 1-Click Setup (Both)** | `_agents` & `.agents` | `pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Global`<br>`./scripts/setup-agent-skills.sh --global` | `pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -TargetProject <dir>`<br>`./scripts/setup-agent-skills.sh -p <dir>` |

---

### Quickstart: 1-Click Automated Setup Scripts

The repository includes dedicated automation scripts ([`scripts/setup-agent-skills.ps1`](scripts/setup-agent-skills.ps1) and [`scripts/setup-agent-skills.sh`](scripts/setup-agent-skills.sh)) enforcing `_agents` for Antigravity and `.agents` for Copilot across both scopes.

#### Option 1: Global User-Level Setup (All Projects)
Provisions `~/_agents` (linked into `~/.gemini/config/skills` and `~/.gemini/config/rules` for Antigravity) and `~/.agents` (with Zero-Reload inlined `~/.copilot/instructions/agent-skills.instructions.md` for GitHub Copilot CLI & VS Code).

- **Windows (PowerShell)**:
  ```powershell
  # Both AGY (~/_agents) and Copilot (~/.agents):
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Global

  # Only AGY (~/_agents) or only Copilot (~/.agents):
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Global -Client agy
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Global -Client copilot
  ```
- **macOS / Linux (Bash)**:
  ```bash
  ./scripts/setup-agent-skills.sh --global
  # Or target a single client: --client agy | --client copilot
  ```

#### Option 2: Project-Level Setup (Specific Project)
Creates `_agents` (for Antigravity) and `.agents` + `.github/copilot-instructions.md` (for Copilot) in the target project.

- **Windows (PowerShell)**:
  ```powershell
  # Default (-Client all): creates both _agents (AGY) and .agents + .github/copilot-instructions.md (Copilot)
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -TargetProject "C:\path\to\target-project"

  # Copilot only (.agents + .github/copilot-instructions.md):
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -TargetProject "C:\path\to\target-project" -Client copilot

  # Antigravity only (_agents):
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -TargetProject "C:\path\to\target-project" -Client agy
  ```
- **macOS / Linux (Bash)**:
  ```bash
  # Default (--client all): creates both _agents (AGY) and .agents + .github/copilot-instructions.md (Copilot)
  ./scripts/setup-agent-skills.sh -p /path/to/target-project

  # Copilot only (.agents) or Antigravity only (_agents):
  ./scripts/setup-agent-skills.sh -p /path/to/target-project -c copilot
  ./scripts/setup-agent-skills.sh -p /path/to/target-project -c agy
  ```

**Script Parameters**:
- `-TargetProject <dir>` / `-p, --project <dir>`: Path to the target project directory.
- `-Client <all|agy|copilot>` / `-c, --client <type>`: Configures `all` (default: `_agents` + `.agents`), `agy` (`_agents` only), or `copilot` (`.agents` only).
- `-Global` / `-g, --global`: Installs globally in user home (`~/_agents` for AGY, `~/.agents` for Copilot).
- `-FolderType <type>` / `-t, --folder-type <type>`: Explicit override (`_agents`, `.agents`, or `both`).
- `-InitDocs` / `--init-docs`: Auto-detects target project stack and scaffolds `ARCHITECTURE.md`, `docs/ROADMAP.md`, `docs/features/`, and `docs/concepts/drafts/`.
- `-WithHooks` / `--with-hooks`: Provisions deterministic `PreToolUse` guardrail hooks for Copilot CLI (`.github/hooks/` or `~/.copilot/hooks/`) and Antigravity (`.agent/hooks.json` or `~/.gemini/config/hooks.json`).
- `-SkipCopilot` / `--skip-copilot`: Skips Copilot setup (`.agents` and `.github/copilot-instructions.md`).
- `-Update` / `-u, --update`: Safely updates toolkit-managed files in an existing global or project installation without overwriting project-owned docs (`ARCHITECTURE.md`, `docs/ROADMAP.md`) or locally customized files. When run without `-TargetProject` / `-Global`, lists registered projects from `~/.config/agent-skills/projects.json` and prompts for selection (or updates all with `-All`).
- `-All` / `--all`: Non-interactively updates all registered projects when combined with `-Update` (without `-TargetProject`).
- `-ListProjects` / `--list-projects`: Lists all registered projects in `projects.json` with their recorded settings (`client`, `folder_type`, `with_hooks`, `last_updated`) and live `exists`/`missing` status without modifying any files.
- `-Prune` / `--prune`: Removes stale registry entries whose paths no longer exist on disk (no-op under `-DryRun`).
- `-RegistryPath <path>` / `--registry-path <path>`: Overrides the central project registry JSON path (default: `~/.config/agent-skills/projects.json` or `AGENT_SKILLS_REGISTRY_PATH`).
- `-DryRun` / `-n, --dry-run`: Inspects an existing installation and prints pending updates, customizations, double-injection notices, and client instructions without modifying files or `projects.json`.
- `-Force` / `-f, --force`: Overwrites existing symlinks/junctions or files (creates `.bak` backups on customized files when combined with `-Update`).

  ```powershell
  # List all registered host projects
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -ListProjects

  # Batch-update all registered projects (dry-run or live, optionally pruning missing paths)
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Update -All -DryRun
  pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Update -All -Prune
  ```

---

### Manual Setup: Google Antigravity (AGY / Gemini — `_agents`)

#### A. User Level (Global Machine Scope via `~/_agents`)
Enables all 6 capability packs, model tier mappings, and the `ask-control` orchestrator globally across all projects on your workstation.

1. **Link `~/_agents` and User Gemini Config**:
   - **Windows (PowerShell)**:
     ```powershell
     # Replace C:\path\to\agent-skills with your local clone path
     $repoTarget = "C:\path\to\agent-skills"
     $agyUserRoot = "$env:USERPROFILE\_agents"
     $geminiConfig = "$env:USERPROFILE\.gemini\config"

     New-Item -ItemType Junction -Path $agyUserRoot -Target $repoTarget -Force
     New-Item -ItemType Directory -Path $geminiConfig -Force | Out-Null
     New-Item -ItemType Junction -Path "$geminiConfig\skills" -Target "$agyUserRoot\skills" -Force
     New-Item -ItemType Junction -Path "$geminiConfig\rules" -Target "$agyUserRoot\rules" -Force
     ```
   - **macOS / Linux (Bash)**:
     ```bash
     ln -sfn /path/to/agent-skills ~/_agents
     mkdir -p ~/.gemini/config
     ln -sfn ~/_agents/skills ~/.gemini/config/skills
     ln -sfn ~/_agents/rules ~/.gemini/config/rules
     ```

2. **Configure Global Default Orchestrator (`ask-control`)**:
   Add the default orchestrator directive to your global instructions (`~/.gemini/GEMINI.md` or `%USERPROFILE%\.gemini\GEMINI.md`):
   ```markdown
   ## Default Role & Orchestration
   - Default to the `Control` persona (`ask-control`) as the central orchestrator for all tasks.
   - Automatically classify requests into adaptive execution profiles (Profile 0, A, B, C) and coordinate downstream roles.
   ```
   Now, any Antigravity conversation across any workspace automatically initializes in the `Control` orchestrator mindset.

#### B. Project Level (Project Scope)

- **Approach 1: Directory Junction / Symlink (Recommended for Local Work)**:
  Zero-overhead integration without Git submodule baggage:
  - **Windows (PowerShell)**:
    ```powershell
    New-Item -ItemType Junction -Path "C:\path\to\target-project\_agents" -Target "C:\path\to\agent-skills"
    ```
  - **macOS / Linux (Bash)**:
    ```bash
    ln -sfn /path/to/agent-skills /path/to/target-project/_agents
    ```
  Antigravity automatically loads customizations from `_agents/skills` and `_agents/rules`. Add project-specific rules in the project root's `AGENTS.md`.

- **Approach 2: Git Submodule (Recommended for Teams & CI/CD)**:
  If your entire team should share the skills and run deterministic CI scripts:
  ```bash
  git submodule add --name agent-skills -b main https://github.com/histore/agent-skills.git _agents
  ```

---

### GitHub Copilot (VS Code & CLI — `.agents`)

GitHub Copilot defaults to **Compound Phased Execution** (`Control` -> `Developer` -> `Verifikation` -> `CommitManager`) for KV-cache efficiency, while Copilot CLI also supports native `/plan`, `/autopilot`, `/fleet` subagents, `Explore`/`Task` built-ins, custom agents (`/agent` via `.github/agents/*.agent.md`), `/delegate` (`&`, `/resume`), `/compact`, path-specific `.github/instructions/*.instructions.md`, and deterministic `preToolUse` hooks (`.github/hooks/`). It integrates strictly via **`.agents`** at both user level (`~/.agents`) and project level (`./.agents`).

> [!TIP]
> **Copilot Efficiency, Path-Specific Rules & Avoiding Double Injection**:
> Core lifecycle engineering is embedded directly in `.github/copilot-instructions.md` (and inlined into `~/.copilot/instructions/agent-skills.instructions.md` on user level) while the 5 consolidated specialist capability packs load strictly on demand from `.agents/skills/` (or `~/.agents/skills/`) and stack-specific rules load via `.github/instructions/*.instructions.md` (`applyTo`). Because Copilot CLI **combines** global and project instruction files (and `AGENTS.md`), use `/instructions` in Copilot CLI to disable duplicates if both user-level and project-level instructions exist in the same repo.

#### A. User Level (Global Machine Scope via `~/.agents`)

1. **Link `~/.agents` & Generate Zero-Reload Instructions (`~/.copilot/instructions/agent-skills.instructions.md`)**:
   Link `~/.agents` to your `agent-skills` clone (`New-Item -ItemType Junction -Path "$HOME\.agents" -Target "C:\path\to\agent-skills"` or `ln -sfn /path/to/agent-skills ~/.agents`) and run `setup-agent-skills.ps1 -Global -Client copilot` to inline `.github/copilot-instructions.md` with YAML frontmatter `applyTo: "**/*"` referencing `~/.agents/skills/` and `~/.agents/scripts/`.

2. **VS Code Copilot Chat Setup**:
   Add the instruction file to your VS Code User `settings.json`:
   ```json
   "github.copilot.chat.codeGeneration.instructions": [
     {
       "file": "C:/Users/<Username>/.copilot/instructions/agent-skills.instructions.md"
     }
   ]
   ```

3. **GitHub Copilot CLI (`copilot`) Setup**:
   The GitHub Copilot CLI automatically discovers both instructions and personal skills without manual `copilot skill add` loops:
   - **Instructions**: Auto-discovered from `~/.copilot/instructions/*.instructions.md`
   - **Custom Agents**: Auto-discovered from `~/.copilot/agents/*.agent.md` (invoke via `/agent`)
   - **Personal Skills**: Auto-discovered from `~/.agents/skills/`
   ```bash
   copilot instruction list
   copilot skill list
   ```

#### B. Project Level (Project Scope via `.agents`)

1. **Skills & Scripts Folder (`.agents/`)**:
   - **Directory Link (Local)**:
     - Windows: `New-Item -ItemType Junction -Path ".\.agents" -Target "C:\path\to\agent-skills"`
     - Linux/macOS: `ln -sfn /path/to/agent-skills ./.agents`
   - **Git Submodule (Team / CI)**:
     ```bash
     git submodule add --name agent-skills -b main https://github.com/histore/agent-skills.git .agents
     ```
2. **Project-Specific Copilot Instructions (`.github/copilot-instructions.md`)**:
   ```bash
   mkdir -p .github
   cp ./.agents/.github/copilot-instructions.md .github/copilot-instructions.md
   ```
   Both GitHub Copilot CLI and VS Code automatically load `.github/copilot-instructions.md` and discover skills in `.agents/skills/`.

---

### Submodule Maintenance (Cloning & Updating)

#### Cloning a Repository with Submodules
```bash
git clone --recurse-submodules <repo-url>
# or in an existing clone:
git submodule update --init --recursive
```

#### Updating to Latest Skills
```bash
# For _agents (Antigravity):
git submodule update --remote _agents

# For .agents (Copilot / Universal):
git submodule update --remote .agents
```

---

## License

This project is licensed under the **Apache License 2.0** — see the [LICENSE](LICENSE) file for details.
