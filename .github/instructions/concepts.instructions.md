---
applyTo: "docs/concepts/**/*.md"
description: "Mandatory schema, template sections, and dual-track lifecycle rules for Concept Drafts (loaded only when editing concept docs)."
---

# Concept Draft Governance (Mandatory Schema)

Whenever authoring or updating a concept in `docs/concepts/drafts/`, strictly follow `.agents/docs/templates/CONCEPT_TEMPLATE.md` (fallback `~/.agents/docs/templates/CONCEPT_TEMPLATE.md` or `docs/templates/CONCEPT_TEMPLATE.md`).

## Scaffolding & Zero-Test Guardrail
- Always scaffold deterministically via:
  `pwsh -NoProfile -File ./.agents/scripts/inspect-feature-specs.ps1 -NewConcept -ConceptId "CONCEPT-<SCOPE>-XXX" -Title "<Title>" -Scope "<SCOPE>"`
  (Bash: `./.agents/scripts/inspect-feature-specs.sh --new-concept ...`).
- **Zero-Test Concept Guardrail**: Never execute compilers, test runners, formatters, or `run-fast-gate` while authoring or refining concept drafts.

## Mandatory Sections (Free-Form Concepts Are Strictly Prohibited)
1. YAML Frontmatter (`id`, `title`, `status: DRAFT`, `scope`, `target_feature`, `author`, `created`)
2. `## 1. Problem Statement & Motivation` (Context, need, desired outcome)
3. `## 2. Solution Approaches & Trade-Offs` (Recommended vs. alternative with pros/cons)
4. `## 3. High-Level Architecture & Clean Architecture Boundaries` (Layering, invariants, safe Rust)
5. `## 4. Phased Implementation Plan` (Phases 1-3 with Scope, Target Features, Exit Criteria/DoD)
6. `## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)`
7. `## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview` (Given-When-Then criteria + recommended planning/distillation & implementation models from `rules/model-tiers.json`)
8. `## 7. Revision & Discussion History`

## Model Recommendation & Complexity-Overflow Gate
- **End-of-Concept Model Output**: Whenever creating or updating a concept draft, fill in Section 6's `Recommended Execution Profile & Models` and explicitly output at the end of the response which model should plan/distill the features (`Gemini 4 Hydrogen (High)` without local verifier) and which model should implement them (`GPT-6.1 Terra (Low)` / `GPT-6.2 Sol (Low/Medium/High)` <=272k or `Gemini 4 Neon (Medium/High)` with local verifier).
- **Complexity-Overflow Warning Gate**: Before writing edits to an existing concept whose scope escalates beyond the active model's capability/profile (e.g., `Profile C`, multi-module redesign, or `> 272k` input on an `ECO`/`Flash`/small model), **halt with an explicit warning** instead of generating incomplete architecture, and offer: `[1] Switch to recommended model`, `[2] Split concept into smaller Profile B phases`, or `[3] Continue anyway (override)`.
- **Context Hint on Model Switch**: Whenever recommending a model switch above, append a single `Context Hint: <action> — <reason>` line based on the next expected step: `/compact` if continuing the same concept draft, or `/clear` (new conversation in AGY) when handing off to a new planning/implementation phase.

## Dual Lifecycle Tracks
1. **Track A (`concept > req > impl`)**: Distill approved draft into `docs/features/FEAT-<SCOPE>-XXX-<slug>.md` (escalate contradictions to user) and archive via `-ArchiveConcept` to `docs/concepts/archive/`. Downstream implementation reads only `FEAT-*.md`.
2. **Track B (`concept > impl`)**: Approved draft serves directly as working contract, is archived to `docs/concepts/archive/`, and implemented via Developer Inner-Loop TDD.
