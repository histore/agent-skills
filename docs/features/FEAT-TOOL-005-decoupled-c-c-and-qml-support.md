# Feature Specification: `Decoupled C/C++ and QML Support`

```yaml
---
id: FEAT-TOOL-005
title: "Decoupled C/C++ and QML Support"
phase: Phase 1
status: IMPLEMENTED # PROPOSED | APPROVED | IN_PROGRESS | IMPLEMENTED | VERIFIED | DEPRECATED
target_release: "v0.1.0"
scope: "TOOL" # e.g. AUTH, CORE, UI, API, STORAGE
depends_on: [FEAT-TOOL-003, FEAT-TOOL-004]
---
```

> **Specification Path**: `docs/features/FEAT-TOOL-005-decoupled-c-c-and-qml-support.md`  
> **Parent Hub / Index**: `docs/ROADMAP.md` (or `REQUIREMENTS.md`)

This document is an **isolated, living feature specification**. It is authored incrementally, updated in-place without rewriting the rest of the documentation, and loaded lazily by AI agents to keep token usage minimal.

---

## 1. Executive Summary & Objective
Decouple C, C++, and QML/Qt support across detection, Stage-1 fast-gate execution, contract linting, AST code outlines, and scoped Copilot instructions. Pure C and C++ codebases (CMake, Meson, Makefile, MSBuild, or standalone files) no longer assume Qt/QML, while QML projects work independently with any host language (Python/PySide6, Rust/`cxx-qt`, Go, C++, or standalone QML).

---

## 2. User Story
> **As a** developer working in C, C++, or polyglot QML repositories,  
> **I want** C/C++ toolchain detection and linting to work independently of Qt/QML, and QML guardrails to apply regardless of host language,  
> **so that** pure C/C++ repos avoid false Qt assumptions and non-C++ QML backends still receive QML quality gates.

---

## 3. Acceptance Criteria (Given-When-Then)
Each acceptance criterion must be verifiable and formulated using Arrange-Act-Assert / Given-When-Then:

- [x] **AC-1 (Pure C / C++ Detection without Qt)**: **Given** a pure C or C++ repository using `CMakeLists.txt`, `meson.build`, `Makefile`, `*.vcxproj`, or standalone `.c`/`.cpp` files without Qt dependencies, **When** `detect-tech-stack` runs, **Then** it emits `language: "c"` or `"cpp"` with appropriate stack (`meson`, `make`, `cmake-*`, `msbuild`, `c-standalone`, `cpp-standalone`), avoids unconditional `ctest` on MSBuild without CTest, and recognizes `c`/`cpp`/`qml` in `archSupportedLangs`.
- [x] **AC-2 (Standalone & Polyglot QML Detection)**: **Given** a standalone QML repository (`qmldir`, `*.qmlproject`, or `.qml` files) or a polyglot project (e.g., Python/PySide6, Rust/`cxx-qt`, or Go with `.qml` files), **When** `detect-tech-stack` runs, **Then** standalone QML resolves to `language: "qml"` / `stack: "qml-standalone"` (with `qmllint`/`qmlformat` if installed) and polyglot projects retain their host stack while triggering QML guardrails when `.qml` files exist.
- [x] **AC-3 (Scoped Contract Linting & C Exclusion)**: **Given** `lint-cpp-qt-contracts` (`-Scope auto|qml|cpp-qt`), **When** run on a pure C (`*.c`) or non-Qt C++ project, **Then** Qt-specific rules (`MissingQObjectMacro`, `MissingNotifySignal`, `LegacySignalSlot`) do not trigger on `.c` files and `RawOwningNew` avoids Qt-only `QObject(..., this)` hints unless Qt headers/markers exist, while `MissingQObjectMacro` and `Qt6ConnectionsSyntax` remain intact for backward compatibility.
- [x] **AC-4 (Independent Fast-Gate Triggering)**: **Given** `run-fast-gate`, **When** working-tree changes include `.qml` files under any host language (`python`, `rust`, `go`, `cpp`, `qml`), **Then** `lint-cpp-qt-contracts -Scope qml` executes; when changes are C++ in a Qt project (detected via Qt markers or Qt C++/CMake patterns), `-Scope cpp-qt` executes; pure non-Qt C/C++ skips Qt C++ contract checks.
- [x] **AC-5 (Focused Instruction Files & C/C++ Outlines)**: **Given** `.github/instructions/`, **When** editing C/C++, QML, or Android/Kotlin files, **Then** instructions are cleanly separated (`cpp.instructions.md` for C/C++, `qml.instructions.md` for QML, `android-kotlin.instructions.md` for Kotlin/KMP) and `get-code-outline` maps `.c` to `c` and C++ sources/headers to `cpp`.
- [x] **AC-6 (PS1/SH Parity, Tests & Evals)**: **Given** all updated PowerShell and Bash scripts, **When** `test-skills.ps1`, `run-evals.ps1`, and `run-all-gates.ps1` execute, **Then** 100% of unit tests, `EVAL-TOOL-005` eval checks, doc lint, and workflow gates pass.

---

## 4. Non-Goals / Out of Scope
Explicitly bound the feature scope to prevent scope creep:
- Full compilation or runtime execution of external C/C++ toolchains inside the skill repository CI (tool invocations remain graceful when `clang-tidy`, `cppcheck`, `qmllint`, etc. are absent).
- Removing existing `MissingQObjectMacro` / `Qt6ConnectionsSyntax` rules from `lint-cpp-qt-contracts` (preserved via `-Scope` for `EVAL-TOOL-003` compatibility).

---

## 5. Architecture & Technical Constraints
- **Target Module / Layer**: `scripts/detect-tech-stack.{ps1,sh}`, `scripts/lint-cpp-qt-contracts.{ps1,sh}`, `scripts/run-fast-gate.{ps1,sh}`, `scripts/get-code-outline.{ps1,sh}`, `.github/instructions/`
- **Clean Architecture Boundaries**: Core domain logic must remain independent of external frameworks and UI/database drivers.
- **Safety Invariants**: In Rust codebases, `unsafe` blocks are strictly forbidden.
- **Data Model & Contracts**: Strict JSON schema and parameter parity between `.ps1` and `.sh` scripts.

---

## 6. Implementation & Phasing Details
- **Phase**: `Phase 1`
- **Estimated Complexity**: `Profile B (Standard)`
- **Prerequisites / Dependencies**: `FEAT-TOOL-003`, `FEAT-TOOL-004`

---

## 7. Traceability & Verification
- **Target Test Suite**: `scripts/test-skills.ps1`, `scripts/test-skills.sh`, `scripts/run-evals.ps1`, `scripts/run-evals.sh`, `scripts/run-all-gates.ps1`
- **Test Types**: Unit tests (Inner-Loop TDD), Deterministic Eval checks (`EVAL-TOOL-005`)
- **Associated Commits / PRs**: `<Filled upon implementation>`

---

## 8. Revision & Delta History
Atomic change log for this specific feature document (avoids full-document diffing):

| Date | Version / Status | Nature of Change | Author / Approver |
| :--- | :--- | :--- | :--- |
| 2026-12-04 | `IN_PROGRESS` | Initial feature specification for decoupled C/C++ and QML support | User / Agent |
| 2026-12-04 | `IMPLEMENTED` | Implemented decoupled C/C++/QML detection, scoped linting, polyglot fast-gate, split instructions, tests, and evals | User / Agent |
