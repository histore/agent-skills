---
applyTo: "**/*.{c,cpp,cc,cxx,h,hpp,hxx}"
description: "Stack-specific guardrails for C and C++ codebases (loaded only on matching files; Qt rules apply only when Qt is used)."
---

# C & C++ Guardrails

- **Clean Architecture**: Keep platform, GUI, and hardware drivers (`windows.h`, `Qt*`, UI toolkits) strictly out of `domain/`.
- **Memory & Ownership**: Prefer RAII (`std::make_unique`, `std::make_shared`) in C++ over raw owning `new`; define clear ownership and deterministic cleanup in C.
- **Qt Opt-In Only**: Apply Qt rules (`Q_OBJECT` on `QObject` subclasses, `NOTIFY` signals on non-`CONSTANT` `Q_PROPERTY`, pointer-to-member `connect(...)`) **only** when the repository uses Qt (`find_package(Qt...)`, `Qt5::`/`Qt6::`, or `#include <Q...>`).
