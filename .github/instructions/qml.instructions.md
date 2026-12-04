---
applyTo: "**/*.qml"
description: "Host-agnostic guardrails for QML / QtQuick UI files (C++, Python/PySide6, Rust/cxx-qt, Go, or standalone QML)."
---

# QML / QtQuick Guardrails

- **Declarative Presentation Boundary**: Keep business logic in the backend host (`domain/` / `application/`); keep `QtQuick` / UI imports strictly out of `domain/`.
- **Qt 6 Connections Syntax**: Use explicit `function onSignalName(...) { ... }` handlers inside QML `Connections` blocks (`Qt6ConnectionsSyntax`).
- **Bindings & Contracts**: Bind declaratively to explicit backend properties (`NOTIFY` / `CONSTANT` or host signals) without embedding imperative state machines in views.
