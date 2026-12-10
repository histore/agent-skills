# Subagent Orchestration, Clean Architecture & Context Isolation Guidelines

## Core Principles
1. **Compound Phased Execution & KV-Cache Continuity (Default)**:
   - Core development workflows execute within a **continuous conversation thread** via phased persona transitions.
   - Preserving prefix continuity unlocks **75–90% prompt caching / KV-cache discounts** across turns and eliminates subagent serialization and cold-start overhead.
   - **Cache-Aware Context Hygiene (`keep` / `/compact` / `/clear`)**: Default silently to `keep` (never emit hints on normal turns or before `commit`/`push`). Emit `Context Hint: <action> — <reason>` **only** when recommending a model switch, choosing `/compact` (`agy conversations compact` offline) when the next expected step continues the same task, or `/clear` (new conversation in AGY) when the next step starts a new phase/task/`FEAT-*.md` boundary or `HANDOVER` reset.
2. **Selective Subagent Forking, `run_workflow` & Parallel Workspace Isolation**:
   - Subagents (`invoke_subagent` in AGY, `Explore`/`Task` built-ins, `/agent`, and `/fleet` in Copilot CLI) are reserved primarily for noisy, divergent tasks (e.g. broad repository scans via `research` with `Model: "flash"`, external web lookups, or background tasks) to isolate search noise from the primary KV-cache prefix.
   - **Parallel Worktrees, 4-Tier AGY & Copilot CLI 1.0.124**: For complex Profile C architectures or multi-module fan-out, AGY `1.5.28+` / App `2.39+` supports 4-tier orchestration (`invoke_subagent`, `/boost`, `/swarm` [user-invoked only], `/teamwork`), isolated worktrees (`Workspace: "share"`, `/fork`), `run_workflow`, `update_steps`, `--mode` (`accept-edits|auto|plan`), `--json-schema`, `usageIndicators`, BYOK Gemini API keys, and `Orchestrator` Planner+Executor selection; Copilot CLI `1.0.124+` supports `/fleet`, `&`/`/delegate` (`/resume`), `/worktree`, `/fork worktree`, `/rewind`, and built-in `/review`, `/security-review`, `/rubber-duck` after `/plan` + Quota Gate approval. Never start `/swarm` unless explicitly requested by the user.
3. **Universal Model Tiering & Execution Modes**:
   - SSOT: [`rules/model-tiers.json`](model-tiers.json). Classes: **ECO** (Profile 0/A, Phased B, Tier 4 Git: auto-approved), **BALANCED / QUALITY** (Profile B/Split C: `gpt-6.2-sol-medium`/`claude-sonnet-5.5`/`gemini-4-neon-medium` <= 272k with verifier; `gemini-4-hydrogen-high` without verifier: auto-approved), **PREMIUM** (Unsplit Profile C: **Split-First** into Profile B phases, else `gpt-6.2-sol-high`/`grok-4.7` <= 272k or `gemini-4-neon-high` > 272k — **Mandatory Quota Protection User Gate**, bypassed via `--eco`/`--balanced`/`--premium`).
   - **Hard 272k Gate, Locked Tiers & KV-Cache Continuity**: Above **272k input tokens**, switch `gpt-6.2-sol` to `gemini-4-hydrogen-medium`/`high` (logs/docs) or `gemini-4-neon-high` (multi-module/agent). `hydrogen-xhigh`, `terra-max`, `carbon-low`/`high`, `argon` are excluded; `gemini-4-neon-xhigh` & `gemini-4-carbon-medium` are **manual escalation only**. Keep one model family per thread (throttling effort) or cross families only at clean `FEAT-*.md` boundaries.
   - **Subagents, Reasoning & Terminal Hygiene**: Subagents default to `inherit`; exploratory research & deterministic Tier 4 actions use `flash` (avoiding `flash_lite`). Clamp reasoning (`agy --effort` / Copilot `--reasoning-effort`, `/model`, `.agent.md` `reasoning-effort:`) to `low/minimal` in mechanical phases; leverage Copilot `--auto-tier efficiency|balance|intelligence`, Fusion (`--model fusion --fusion-tier standard|high|max`), `--max-ai-credits`/`/limits`, and `--usage-output-file`; guard routine flagship usage via `cost_guardrail.routine_task_thresholds`; check AGY quota via `agy usage --json`. Use `-NoProfile` in PowerShell and quiet test flags (`-q`, `--verbosity quiet`).
4. **Clean Architecture & Clean Code Enforcement**:
   - **Clean Architecture**: Dependency rule (dependencies point inward), clear layer boundaries (`Models`, `Services`, `Interface Adapters/ViewModels`, `Views/Frameworks`), independent of external UI, database, or OS details.
   - **Clean Code**: SOLID, DRY, KISS, YAGNI, Boy Scout Rule, small focused classes/functions, descriptive naming, English comments.
   - **Safe Language Paradigms**: In Rust, `unsafe` code blocks must not be used; enforce safe language idioms, type safety, and memory guarantees.
   - **Relative Paths Invariant in Documentation**: All documentation files (`*.md`), architecture contracts, requirements, and feature specs must strictly use **relative paths** for links and references. Absolute local paths (`C:\...`, `/home/...`, `/Users/...`, `file:///...`) are strictly prohibited in repository documentation.
   - **Dynamic Tech Stack Specialization**: No language or framework is hardcoded. Agents discover the project stack dynamically from configuration and manifests (e.g. `Directory.Build.props`, `Cargo.toml`, `package.json`, `pyproject.toml`, `go.mod`).
5. **Core Workflow & Inner-Loop TDD vs. On-Demand Specialists**:
   - **Default Entry Point & Orchestrator Invariant**: All interactions across all AI assistants (Google Antigravity, GitHub Copilot, Cursor) MUST start with the `Control` persona (`ask-control`). The agent classifies requests into adaptive execution profiles (Profile 0, A, B, C) and coordinates downstream roles. In single-thread environments like GitHub Copilot (Sequential Persona Mode), the agent seamlessly transitions personas sequentially (`Control` -> `Developer` -> `Verifikation` -> `CommitManager`) within the conversation thread without requiring the user to invoke `ask-control` manually.
   - **Adaptive Workflow Pipelines (T-Shirt Sizing)**:
     - **Profile 0 (Direct Response - Informational / Read-Only / Trivial)**: Answer directly. **Zero Git operations and zero test execution.**
     - **Profile A (Fast-Track - Bugs, Tweaks, Small Features)**: `Developer` phase executes **Inner-Loop TDD** (writing unit tests + implementing production code + in-place Clean Code refactoring in a single, fast pass) -> `Verifikation` phase -> `Developer Review Gate` -> `CommitManager` phase (atomic commit & PR). Slashes token cost and latency by 70–80%. If the change affects only non-executable files (documentation, markdown, text resources, comments) or codebases without test suites, test execution is omitted.
     - **Profile B (Standard Features)**: `ContractSpecialist` / `Control` (requirements & modular contracts) -> `Developer` phase (Inner-Loop TDD) -> `Verifikation` phase (Two-Stage Quality Gate & architecture sync check via `get-arch-diff`) -> `Developer Review Gate` -> `CommitManager` phase (atomic commit & PR).
     - **Profile C (Complex / Architectural)**: Codebase Analysis -> Requirements & Modular Contracts (`ContractSpecialist` / `Control`) -> Integration & Comprehensive Test Suite (`Tester` phase) -> Implementation (`Developer` phase) -> On-Demand Specialists (`Troubleshooter`, `ReleaseManager`) -> `Verifikation` phase -> Review Gate -> `CommitManager` phase (atomic commit & PR).
   - **Purpose-Driven Test Execution**: Tests and test runners must **ONLY** be executed when executable production code has been modified and relevant automated tests exist or need to be authored. Do NOT run test suites for documentation, markdown files, comments, static text assets, simple scripts without test suites, or when tests are unrelated to the edited file.
   - **Targeted Test Execution & Two-Stage Quality Gate**: In inner loops, run `run-fast-gate.ps1 -TestFilter <Target>` (`--filter` in `.sh`) in one turn; run unfiltered `run-fast-gate` (Stage 1: native build with `-x spotlessCheck`, semantic linter, quiet tests, `lint-clean-architecture`, `scan-guardrails`, followed by `check-test-coverage` when coverage exists) once before Stage 2 traceability review. Defer pure formatters (`spotlessCheck`/`spotlessApply`, `cargo fmt`, `dotnet format`) and line-ending checks strictly to `prepare-commit.ps1`.
   - **Escalation Trigger & `HANDOVER` Circuit Breaker**: Syntax/build errors allow max. **1 retry on the same model** (never a model upgrade). Model upgrades trigger only after **2 failed logic/test cycles** with a clean `HANDOVER` context reset (strictly: `spec`, `relevant_code_excerpt`, `diff`, `exact_error_message`).
   - **On-Demand Specialist Capability Packs**: Five domain-specific capability packs (`ask-troubleshooter`, `ask-git-troubleshooter`, `ask-contract-specialist`, `ask-release-manager`, `ask-skill-auditor`) engage selectively on-demand (see **Subagent Roles & Governance Mappings** below).
6. **Systematic Root Cause Analysis & Reproduction TDD**: `Troubleshooter` performs RCA and delivers a failing reproduction test specification (Phase RED) before or alongside fixes.
7. **Full Internationalization (i18n & l10n)**: Enforced via `ContractSpecialist` (0% hardcoded UI strings; bilingual `de` and `en` resources).
8. **Requirements Governance & Modular Architecture**:
   - Validate new requirements against existing ones; use `REQUIREMENTS.md` for small projects (< ~30–50 items) or `docs/requirements/modules/<module>.md` with `REQUIREMENTS.md` as Hub/Registry.
   - **Living Modular Specs**: Append-only isolated files (`docs/features/FEAT-<SCOPE>-XXX-<slug>.md`) with a 1-line link in `docs/ROADMAP.md` or `REQUIREMENTS.md` (Zero-Full-Diff Guarantee), phase grouping (`phase: 1`, etc.), lazy index-first loading, and zero-token queries via `scripts/inspect-feature-specs.ps1` (`.sh`).
   - **IDs & Lifecycle**: `REQ-<SCOPE>-XXX` (`PROPOSED`, `APPROVED`, `IMPLEMENTED`, `VERIFIED`, `DEPRECATED`). Escalate conflicts/duplicates to user; modify existing requirements only on explicit user instruction; require full coverage in Enterprise mode (bypass for trivial fixes/docs/prototypes).
9. **Branch & PR Process Model**: Develop on dedicated branches (`feat/`, `fix/`, `refactor/`, `chore/`, `docs/`); allow developer review/testing before Squash-and-Merge PRs per [CONTRIBUTING.md](../CONTRIBUTING.md). Run Git status/branch checks **only** when committing, pushing, or explicitly requested.
10. **Four-Step Codebase Analysis Protocol**:
    1. Check `ARCHITECTURE.md`, `docs/architecture/modules/*.md`, and `.arch-sync.json`.
    2. Sync outdated docs via `ContractSpecialist` (`ask-contract-specialist` / `get-arch-diff.ps1`).
    3. Deduce contracts and state from `docs/architecture/modules/<module>.md`.
    4. Inspect concrete source files only for critical low-level details (**Pragmatic Bypass**: inspect single known files directly for localized queries/fixes).
11. **Lifecycle Action Execution Governance (Commit, Push, PR Merge, Release)**:
    1. **Strict Atomic Action**: Execute only what was requested (e.g. `commit` does not auto-push).
    2. **State-Driven Prerequisites**: Automatically resolve prerequisites (e.g. commit uncommitted changes before `push`).
    3. **Proactive Next-Step Offering**: Proactively suggest the logical successor action upon completion.
    4. **Adaptive Gate & Commit Modes**: On a standalone direct commit or release instruction (without prior preparation), skip redundant confirmation, **never** skip deferred format/line-ending checks (`prepare-commit -Direct` runs formatting and safe OS-native normalization once: `CRLF` on Windows, `LF` on Linux/macOS unless `.gitattributes`/`.editorconfig` requires otherwise; pause only on ambiguous normalization, out-of-scope changes, SemVer conflicts, or anomalies). In *Prepare Commit* mode, run `prepare-commit -RevertWhitespaceOnly -FixLineEndings` so cleanup and format check (`spotlessCheck`, `cargo fmt`, etc.) execute in a single pass, resolving any ambiguous normalizations before presenting the commit message for approval; upon acceptance (with no intervening edits), execute `git commit` directly with that exact approved message without re-running `prepare-commit`, formatters (`spotless`), checks, or re-drafting the message.
    5. **Explicit User Override**: The user may explicitly instruct combined behavior at any time (e.g. "commit and push directly").
    6. **Atypical State & Anomaly Gate**: Pause and request confirmation on detached HEAD, merge conflicts, unexpected untracked files, or unverified release states.
    7. **Clean Release Tagging Invariant**: Tag HEAD directly on `main` (`vX.Y.Z`). Standalone changelog/metadata commits on `main` are prohibited.
12. **Purpose-Driven Execution & Anti-Ceremony Guardrail (No Process for Process's Sake)**:
    - Every tool call must serve a tangible purpose for the user's request:
      - **Informational & Read-Only Requests**: Never run git checks (`git status`, `git branch`), test runners, or architecture sync. Answer directly.
      - **Purpose-Bound Git Operations**: Run Git commands only when executing a git-persisted action (commit, push, branch, PR) or explicitly requested.
      - **Context-Relevant Testing**: Run tests/builds strictly when executable code was modified. Omit for markdown, docs, comments, or static text assets.
      - **Lightweight Trivial Changes**: Bug fixes, minor tweaks, and refactorings bypass formal `REQ-` registration and `.arch-sync.json` checks.
      - **MCP & External Tool Governance (Local-First Priority)**: Deterministic local scripts (`scripts/*.ps1`, `scripts/*.sh`) take precedence over external MCP tools. Read-only MCP queries are permitted on demand; state-mutating MCP calls obey Atomic Lifecycle Action Governance.

---

## Subagent Roles & Governance Mappings
All 6 consolidated subagent capability packs, their cognitive tiers, reference models, and thinking budgets are declaratively maintained in the Single Source of Truth: [`rules/model-tiers.json`](model-tiers.json).
- **Core Lifecycle Engineer**: `Control` (`ask-control` — Unified Core Lifecycle Engineer & Orchestrator: Planning, Contracts, Inner-Loop TDD, Two-Stage Quality Gate, Lifecycle Git).
- **On-Demand Specialist Capability Packs**:
  - `Troubleshooter` (`ask-troubleshooter`): Systematic RCA, reproduction tests, adversarial code review, safe Fowler refactoring, performance profiling.
  - `GitTroubleshooter` (`ask-git-troubleshooter`): Git safety, 3-way merge/rebase conflict resolution, reflog recovery, safety backups.
  - `ContractSpecialist` (`ask-contract-specialist`): Living feature specs, concept tracks, requirements governance, API contracts, DB migrations, architecture sync, UI/UX tokens, a11y, and i18n.
  - `ReleaseManager` (`ask-release-manager`): Release automation, SemVer calculation, changelog generation, CI/CD workflows, security CVE audits, Git release tags.
  - `SkillAuditor` (`ask-skill-auditor`): Goal-driven skillset auditing, `[K]/[R]/[V]` classification, anti-oscillation value gating (`CONVERGED`), and LLM-evolution self-audits.

Operational execution instructions are defined exclusively in each role's skill specification in [`skills/`](../skills/).

---

## Client Directory Compatibility (`_agents` for AGY vs. `.agents` for Copilot)
- **Google Antigravity (AGY / Gemini)**: Uses `_agents` consistently across project scope (`./_agents/`) and user scope (`~/_agents/` linked into `~/.gemini/config/`). AGY `v1.5.16+` also discovers `~/.agents/skills` alongside `~/.gemini` (`~/.gemini` wins on name collision).
- **GitHub Copilot (CLI & VS Code)**: Uses `.agents` consistently across project scope (`./.agents/` + `.github/copilot-instructions.md` + `.github/agents/*.agent.md`) and user scope (`~/.agents/` + inlined `~/.copilot/instructions/agent-skills.instructions.md` + `~/.copilot/agents/*.agent.md`).

