---
applyTo: "**/*.{kt,kts}"
description: "Stack-specific guardrails for Android / Kotlin / KMP codebases (loaded only on matching files)."
---

# Android / Kotlin / KMP Guardrails

- **Clean Architecture**: Keep `android.*` and `org.jetbrains.compose.*` strictly out of `domain/`.
- **Resource & Provider Safety**: Close all `Cursor` instances via `.use { ... }` (`CursorLeak`) and invoke `notifyChange` after `ContentProvider` mutations.
- **Inner-Loop Formatting**: Exclude pure formatters during inner-loop Gradle builds/tests (`-x spotlessCheck`); let `prepare-commit` run `spotlessCheck` once before committing.
