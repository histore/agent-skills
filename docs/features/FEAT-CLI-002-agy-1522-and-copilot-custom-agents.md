---
id: FEAT-CLI-002
title: AGY 1.5.22 Multi-Edit Hook Hardening, Script Parity, Model Catalog Refresh, and Copilot Custom Agents
status: IMPLEMENTED
phase: 1
scope: CLI
target_release: v0.8.0
---

# Feature Specification: AGY 1.5.22 Hardening, Model Refresh & Copilot Custom Agents (`FEAT-CLI-002`)

## 1. Overview & Motivation
Addresses concrete behavioral gaps discovered against **Antigravity CLI (`agy 1.5.22`)** and current **GitHub Copilot CLI / IDE** capabilities while preserving the saturated `1 + 5` V2 architecture and 75–90% KV-cache efficiency:
1. Close the Safe-Rust `PreToolUse` hook bypass on `edit_file`'s multi-edit `Edits` array introduced in AGY `1.5.22`.
2. Restore full SSOT parity in `scripts/detect-models.sh` (dynamic thresholds, `eco_quality_mapping`, Copilot allowlist/catalog scoring) and align `detect-models.ps1`'s `>272k` fallback.
3. Update `rules/model-tiers.json` with `grok-4.7`, `gpt-5.3-codex` (Enterprise LTS base), AGY `--effort`/`agy usage`/`conversations compact`/orchestrator metadata, and remove obsolete `mai-code-1.1-flash`.
4. Provision native Copilot custom agents (`.github/agents/*.agent.md` and `~/.copilot/agents/*.agent.md`) for the 5 On-Demand Specialists and tighten `AGENTS.md` within the 18 KB sweet spot.

## 2. Acceptance Criteria (Given-When-Then)
- **AC-1 (AGY Multi-Edit `Edits` Hook Guard)**: Given `scripts/hook-pre-tool-guard.ps1` and `.sh`, when an AGY `PreToolUse` `edit_file` payload supplies `Edits` (an array of `{Target, Replacement}` objects) containing `unsafe` or `#[unsafe(...)]` on a `*.rs` file, then both hooks deterministically emit `deny`.
- **AC-2 (Detect-Models SSOT Parity)**: Given `scripts/detect-models.sh` and `.ps1`, when probing the environment, then both read `routine_task_thresholds` dynamically (`1.50` / `8.00`), emit `eco_quality_mapping`, and `detect-models.ps1` resolves `profile_c.quality_above_272k` fallback to `gemini-4-neon-high`.
- **AC-3 (Model Catalog & Capability Refresh)**: Given `rules/model-tiers.json`, then `grok-4.7`, `gpt-5.3-codex`, AGY `1.5.22` capabilities (`effort_flags`, `agy_usage`, `conversations_compact`, `post_tool_use_overwrite_result`), and Copilot `custom_agents`/`explore_task_builtins` are declared without obsolete `mai-code-1.1-flash`.
- **AC-4 (Copilot Custom Agents & Setup Provisioning)**: Given `.github/agents/*.agent.md` for all 5 On-Demand Specialists and `scripts/setup-agent-skills.ps1`/`.sh`, when running project or global Copilot setup, then `.github/agents/*.agent.md` and `~/.copilot/agents/*.agent.md` are provisioned cleanly without rewriting `~/.agents/` fallback paths.
