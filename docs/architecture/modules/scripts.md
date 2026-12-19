# Module Specification: Deterministic Zero-Token Script Toolkit (`scripts/`)

> **Parent Hub**: [ARCHITECTURE.md](../../../ARCHITECTURE.md)  
> **Scope**: 33 dual-platform script pairs (`.ps1` for Windows PowerShell and `.sh` for POSIX Bash)  
> **Status**: `APPROVED`

This index centralizes the deterministic script surface so agents and developers can locate contracts and flags without scanning every script file.

---

## 1. Tech Stack Detection & Quality Gates
| Script Pair (`.ps1` / `.sh`) | Primary Responsibility |
| :--- | :--- |
| `detect-tech-stack` | Detects repository language, framework, build tool, and test runner (`-JsonOutput` / `--json`). |
| `run-fast-gate` | Consolidated Stage-1 gate: build, quiet tests, clean architecture, guardrails, `SpecFirstGate` (`-Bugfix`, `-TestFilter`, `-RecordTelemetry`). |
| `run-all-gates` | Orchestrates full deterministic verification gates across the repository. |
| `check-test-coverage` | Evaluates automated test coverage thresholds. |
| `collect-test-failures` | Compacts test failure logs (JUnit/TRX) into concise JSON/text summaries. |
| `run-security-audit` | Runs dependency/CVE security checks. |
| `benchmark-startup` | Profiles application or command startup latency. |

## 2. Linters, Contracts & Guardrails
| Script Pair (`.ps1` / `.sh`) | Primary Responsibility |
| :--- | :--- |
| `lint-clean-architecture` | Enforces inward Clean Architecture dependency rules (`-WorkingTree` supported). |
| `lint-docs` | Validates relative Markdown links, forbids absolute local paths, and checks `src/` ↔ `docs/architecture/modules/*.md` plus `docs/ROADMAP.md` / `FEAT-*.md` parity (`-CheckParity`). |
| `lint-requirements` | Validates `REQ-<SCOPE>-XXX` uniqueness/structure and allocates sequential IDs (`-NextId -Scope`). |
| `lint-api-contracts` | Validates OpenAPI/Swagger, gRPC/Protobuf, or API contract hygiene. |
| `lint-db-migrations` | Checks database migration ordering, reversibility, and version collisions. |
| `lint-android-contracts` | Audits Android/Kotlin contracts (`CursorLeak`, `MissingNotifyChange`, Compose checks). |
| `lint-cpp-qt-contracts` | Audits C/C++ and Qt/QML contracts with isolated `-Scope` targeting. |
| `lint-ci-workflows` | Audits GitHub Actions / CI workflow configurations (`-Strict`). |
| `audit-i18n` | Checks bilingual (`de`/`en`) resource completeness and hardcoded user strings. |
| `scan-guardrails` | Checks Safe Rust (zero `unsafe`), secrets, and OS-native line endings (`-WorkingTree`, `-StagedOnly`, `-SkipLineEndings`). |
| `find-orphaned-assets` | Detects unreferenced media assets or unindexed documentation files. |
| `hook-pre-tool-guard` | Deterministic `PreToolUse` safety guardrail supporting single and multi-edit (`Edits`) tool calls. |

## 3. Living Specs, Architecture Sync & Code Outline
| Script Pair (`.ps1` / `.sh`) | Primary Responsibility |
| :--- | :--- |
| `inspect-feature-specs` | Lists/filters `FEAT-*.md`, scaffolds concepts/features (`-NewConcept`, `-New` with `docs/ROADMAP.md` auto-init), checks readiness (`-CheckConceptReadiness`), archives concepts (`-ArchiveConcept`), and detects SHA-256 drift (`-CheckDrift`, `-UpdateState`). |
| `get-arch-diff` | Computes incremental Git deltas for internal/external architecture sync (`-SetDocDir`, `-SetMode`). |
| `get-code-outline` | Extracts structural symbol signatures before loading full implementation files. |

## 4. Git Lifecycle, Releases & PRs
| Script Pair (`.ps1` / `.sh`) | Primary Responsibility |
| :--- | :--- |
| `prepare-commit` | Single-pass deferred formatting, whitespace-only revert, OS-native EOL normalization, and `DocSyncRequired` check (`-RevertWhitespaceOnly`, `-FixLineEndings`, `-Direct`, `-Bugfix`, `-SkipDocSync`). |
| `diagnose-git-state` | Diagnoses Git conflicts, detached HEAD, divergence, and reflog state safely. |
| `calculate-semver` | Calculates SemVer bump from commits and optionally tags/pushes (`-ExecuteTagAndPush`). |
| `generate-changelog` | Generates/updates changelog entries from Conventional Commits. |
| `generate-pr-summary` | Drafts structured pull request summaries from branch diffs. |

## 5. Setup, Model Discovery, Evals & Telemetry
| Script Pair (`.ps1` / `.sh`) | Primary Responsibility |
| :--- | :--- |
| `setup-agent-skills` | Links/installs toolkit assets, manages central project registry (`-ListProjects`, `-Update -All`, `-Prune`). |
| `detect-models` | Probes available client platform/model catalogs with 24h cache (`-Force`). |
| `record-telemetry` | Records phase duration and status telemetry events. |
| `show-telemetry` | Displays aggregated local telemetry metrics. |
| `run-evals` | Runs synthetic governance and regression evaluation cases (`evals/eval-cases.json`). |
| `test-skills` | Full deterministic validation suite verifying skills, scripts, frontmatter, EOL, links, and SSOT invariants. |

---

## Cross-Platform Invariant
- Every script listed above maintains both `.ps1` and `.sh` implementations with matching flags and JSON output fields.
- Detailed parameter docs and usage examples live directly in each script's `.SYNOPSIS` (PowerShell) or header comment (Bash).
