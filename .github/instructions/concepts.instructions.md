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
2. `## 1. Problem Statement & Motivation` (Context, actors/user value, desired outcome + `### Non-Goals / Out of Scope` subsection)
3. `## 2. Solution Approaches & Trade-Offs` (Recommended vs. alternative with pros/cons)
4. `## 3. High-Level Architecture & Clean Architecture Boundaries` (Target layer/module, invariants, safe Rust, Data/API/CLI Contracts, Error/Boundary/Concurrency/State rules, Dependencies)
5. `## 4. Phased Implementation Plan` (Phases 1-3 with Scope, Target Features, Exit Criteria/DoD — multi-feature split optional for Track B)
6. `## 5. Open Questions, Edge Cases & Clarifications (Review Checklist)` + `### Pre-Distillation Readiness Checklist` (7 readiness dimensions)
7. `## 6. Distillation Target, Recommended Models & Acceptance Criteria Preview` (Given-When-Then criteria + Target Verification Strategy + recommended planning/distillation & implementation models from `rules/model-tiers.json`)
8. `## 7. Revision & Discussion History`

## Pre-Distillation Readiness Check & Halt-and-Clarify
- **Mandatory 7-Dimension Audit**: Before distilling a concept into `docs/features/FEAT-*.md` (Track A) or starting Track B (`concept > impl`) implementation, verify all 7 readiness dimensions: (1) Actors & User Story, (2) Non-Goals / Out of Scope, (3) Data / API / CLI Contracts, (4) Error, Boundary, Concurrency & State Rules, (5) Dependencies, Phasing & Target Module (multi-feature split optional for Track B), (6) Testable Preview ACs & Verification Strategy, and (7) zero open `[ ] Q-*` or `TBD`/placeholder tokens outside code spans.
- **Deterministic Script Gate**: Run `pwsh -NoProfile -File ./.agents/scripts/inspect-feature-specs.ps1 -CheckConceptReadiness -ConceptId "<CONCEPT-ID>"` (`--check-concept-readiness --concept-id "<CONCEPT-ID>"` in `.sh`) and pass `-ConceptId` to `-New` so unready concepts return `status: "blocked"` (exit `1`).
- **Halt-and-Clarify Rule (Zero Guessing)**: Even if `## 5. Open Questions` has zero prior unchecked `[ ] Q-*`, if the semantic readiness check discovers ANY unstated assumption, missing Non-Goal, underspecified error/boundary behavior, or unresolved contract, **HALT** `FEAT-*.md` distillation (or Track B implementation), append the newly discovered items as `[ ] Q-x` in `## 5. Open Questions`, keep the concept unarchived (`DRAFT` / `UNDER_REVIEW`), and ask the user to resolve them without guessing.

## Model Recommendation & Complexity-Overflow Gate
- **End-of-Concept Model Output**: Whenever creating or updating a concept draft, fill in Section 6's `Recommended Execution Profile & Models` and explicitly output at the end of the response which model should plan/distill the features (`Gemini 4 Hydrogen (High)` without local verifier) and which model should implement them (`GPT-6.1 Terra (Low)` / `GPT-6.2 Sol (Low/Medium/High)` <=272k or `Gemini 4 Neon (Medium/High)` with local verifier).
- **Complexity-Overflow Warning Gate**: Before writing edits to an existing concept whose scope escalates beyond the active model's capability/profile (e.g., `Profile C`, multi-module redesign, or `> 272k` input on an `ECO`/`Flash`/small model), **halt with an explicit warning** instead of generating incomplete architecture, and offer: `[1] Switch to recommended model`, `[2] Split concept into smaller Profile B phases`, or `[3] Continue anyway (override)`.
- **Context Hint on Model Switch**: Whenever recommending a model switch above, append a single `Context Hint: <action> — <reason>` line based on the next expected step: `/compact` if continuing the same concept draft, or `/clear` (new conversation in AGY) when handing off to a new planning/implementation phase.

## Dual Lifecycle Tracks
1. **Track A (`concept > req > impl`)**: Run the Pre-Distillation Readiness Check + `-CheckConceptReadiness`; once ready, distill into `docs/features/FEAT-<SCOPE>-XXX-<slug>.md` (`PROPOSED` directly without a mandatory post-distillation refinement loop, escalating contradictions to user), archive via `-ArchiveConcept` to `docs/concepts/archive/` (which automatically rewrites `drafts/` → `archive/` links in `docs/features/*.md`), and verify completeness, zero open points/placeholders, valid relative links, and `depends_on:` references via `-ValidateFeature -Id "<FEAT-ID>"` (`--validate-feature --id "<FEAT-ID>"` in `.sh`, exit `0` / `status: "ready"`). Downstream implementation reads only `FEAT-*.md`.
2. **Track B (`concept > impl`)**: Run the same 7-dimension Pre-Distillation Readiness Check (multi-feature split optional) + `-CheckConceptReadiness`; approved draft serves directly as working contract, is archived to `docs/concepts/archive/`, and implemented via Developer Inner-Loop TDD.
