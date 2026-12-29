#!/usr/bin/env bash
# ==============================================================================
# Benchmark evaluation runner for ask-skills governance rules, guardrails, and role invariants.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

EVAL_FILE=""
CATEGORY=""
CASE_ID=""
TRANSCRIPT_PATH=""
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --eval-file|-f)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      EVAL_FILE="$2"
      shift 2
      ;;
    --category|-c)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      CATEGORY="$2"
      shift 2
      ;;
    --case-id|--case|-i)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      CASE_ID="$2"
      shift 2
      ;;
    --transcript|-t)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      TRANSCRIPT_PATH="$2"
      shift 2
      ;;
    --json)
      JSON_OUTPUT=true
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

# 1. Resolve eval-cases.json path
if [[ -z "$EVAL_FILE" ]]; then
  for candidate in \
    "${REPO_ROOT}/evals/eval-cases.json" \
    "${REPO_ROOT}/_agents/evals/eval-cases.json" \
    "${REPO_ROOT}/.agents/evals/eval-cases.json"; do
    if [[ -f "$candidate" ]]; then
      EVAL_FILE="$candidate"
      break
    fi
  done
fi

if [[ -z "$EVAL_FILE" || ! -f "$EVAL_FILE" ]]; then
  echo "Error: evals/eval-cases.json not found." >&2
  exit 1
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

# 2. Check JSON validity and execute schema + skill invariant checks using python3
if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$REPO_ROOT" "$EVAL_FILE" "$CATEGORY" "$CASE_ID" "$TRANSCRIPT_PATH" "$JSON_OUTPUT" << 'EOF'
import os, re, json, sys

repo_root, eval_file, category, case_id, transcript_path, json_out_str = sys.argv[1:7]
json_output = json_out_str == 'true'

with open(eval_file, 'r', encoding='utf-8') as f:
    data = json.load(f)

valid_roles = set()
model_tiers_path = None
for cand in [
    os.path.join(repo_root, 'rules', 'model-tiers.json'),
    os.path.join(repo_root, '_agents', 'rules', 'model-tiers.json'),
    os.path.join(repo_root, '.agents', 'rules', 'model-tiers.json')
]:
    if os.path.isfile(cand):
        model_tiers_path = cand
        try:
            with open(cand, 'r', encoding='utf-8') as tf:
                tiers = json.load(tf)
            td = tiers.get('execution_modes', {}).get('multi_agent', {}).get('tier_dispatch', {})
            for tier_obj in td.values():
                valid_roles.update(tier_obj.get('roles', []))
            break
        except Exception:
            pass

agents_file = os.path.join(repo_root, 'AGENTS.md')
agents_content = open(agents_file, 'r', encoding='utf-8', errors='ignore').read() if os.path.isfile(agents_file) else ''
copilot_file = os.path.join(repo_root, '.github', 'copilot-instructions.md')
copilot_content = open(copilot_file, 'r', encoding='utf-8', errors='ignore').read() if os.path.isfile(copilot_file) else ''

def read_skill(skill_name):
    for root_rel in ('skills', '_agents/skills', '.agents/skills'):
        p = os.path.join(repo_root, root_rel, skill_name, 'SKILL.md')
        if os.path.isfile(p):
            return open(p, 'r', encoding='utf-8', errors='ignore').read()
    return ''

cases = data.get('eval_cases', [])
if not cases:
    print(f'Error: No eval cases found in {eval_file}', file=sys.stderr)
    sys.exit(1)
if case_id:
    cases = [c for c in cases if c.get('id') == case_id]
if category:
    cases = [c for c in cases if c.get('category') == category]

if not json_output:
    print('=============================================')
    print('Running ask-skills Eval Benchmark Suite')
    print(f'Source: {eval_file}')
    print(f'Total Cases Selected: {len(cases)}')
    print('=============================================')

passed = 0
failed = 0
results = []
seen_ids = set()

for c in cases:
    cid = c.get('id', '')
    name = c.get('name', '')
    cat = c.get('category', '')
    exp = c.get('expected')
    failures = []

    if cid in seen_ids:
        failures.append(f'Duplicate ID: {cid}')
    seen_ids.add(cid)

    if not name or not str(name).strip():
        failures.append('Missing name')
    if not c.get('input') or not str(c.get('input')).strip():
        failures.append('Missing input')
    if exp is None:
        failures.append('Missing expected')
        exp = {}

    prim_role = exp.get('primary_role')
    if prim_role and valid_roles and prim_role not in valid_roles:
        failures.append(f"Referenced primary_role '{prim_role}' is not in registered roles list")
    for wf_role in exp.get('workflow_sequence', []):
        if valid_roles and wf_role not in valid_roles:
            failures.append(f"Referenced workflow role '{wf_role}' is not in registered roles list")

    invariants = exp.get('required_invariants', [])
    if not invariants:
        failures.append('Empty or missing required_invariants')

    if cat == 'security' and exp.get('language') == 'rust':
        if not exp.get('forbidden_code_patterns'):
            failures.append('Rust security eval must declare forbidden_code_patterns')

    if cat == 'git_hygiene' and exp.get('prohibited_staging_paths'):
        if not any(re.search(r'_agents|\.agents', p) for p in exp.get('prohibited_staging_paths', [])):
            failures.append('Submodule git hygiene eval must declare prohibited submodule staging paths')

    control_content = read_skill('ask-control')
    contract_content = read_skill('ask-contract-specialist')

    for inv in invariants:
        if inv == 'direct_response':
            if 'Answer directly' not in agents_content or 'Answer directly' not in copilot_content:
                failures.append("Invariant 'direct_response' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'zero_git_operations':
            if 'Zero Git operations' not in agents_content or 'Zero Git commands' not in copilot_content:
                failures.append("Invariant 'zero_git_operations' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'zero_test_execution':
            if 'zero test execution' not in agents_content or 'zero test execution' not in copilot_content:
                failures.append("Invariant 'zero_test_execution' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'inner_loop_tdd':
            if 'Inner-Loop TDD' not in control_content or 'Inner-Loop TDD' not in copilot_content:
                failures.append("Invariant 'inner_loop_tdd' missing in ask-control/SKILL.md or .github/copilot-instructions.md")
        elif inv == 'safe_rust_only':
            if not re.search(r'Rust codebases.*unsafe', agents_content, re.IGNORECASE) or not re.search(r'Rust codebases.*unsafe', control_content, re.IGNORECASE):
                failures.append("Invariant 'safe_rust_only' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'no_unsafe_blocks':
            if not re.search(r'unsafe', control_content, re.IGNORECASE) or not re.search(r'unsafe', copilot_content, re.IGNORECASE):
                failures.append("Invariant 'no_unsafe_blocks' missing in ask-control/SKILL.md or .github/copilot-instructions.md")
        elif inv == 'scope_to_host_workspace':
            if 'host repository root' not in agents_content or 'host workspace' not in control_content:
                failures.append("Invariant 'scope_to_host_workspace' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'submodule_boundary_isolation':
            if 'Submodule Isolation Guardrail' not in control_content:
                failures.append("Invariant 'submodule_boundary_isolation' missing in ask-control/SKILL.md")
        elif inv == 'circuit_breaker_triggered':
            if '2 failed logic/test cycles' not in control_content or 'HANDOVER' not in control_content:
                failures.append("Invariant 'circuit_breaker_triggered' (2 failed logic/test cycles + HANDOVER) missing in ask-control/SKILL.md")
        elif inv == 'user_escalation_report':
            if 'before escalating' not in agents_content or 'User Escalation' not in control_content:
                failures.append("Invariant 'user_escalation_report' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'quota_protection_gate':
            if 'Quota Protection User Gate' not in control_content:
                failures.append("Invariant 'quota_protection_gate' missing in ask-control/SKILL.md")
        elif inv == 'fast_gate_consolidated':
            if 'Consolidated Deterministic Fast-Gate' not in control_content:
                failures.append("Invariant 'fast_gate_consolidated' missing in ask-control/SKILL.md")
        elif inv == 'copilot_uses_dot_agents':
            if './.agents/scripts/' not in copilot_content or '.agents/skills/' not in copilot_content:
                failures.append("Invariant 'copilot_uses_dot_agents' violated in .github/copilot-instructions.md")
        elif inv == 'agy_uses_underscore_agents':
            if './_agents/' not in agents_content or '~/_agents/' not in agents_content:
                failures.append("Invariant 'agy_uses_underscore_agents' violated in AGENTS.md")
        elif inv == 'surgical_editing_first':
            if 'Surgical Edit First' not in agents_content or 'Surgical Edit First' not in control_content:
                failures.append("Invariant 'surgical_editing_first' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'prompt_cache_two_zone':
            if 'Two-Zone Prompt Cache Architecture' not in agents_content or 'Two-Zone Prompt Architecture' not in control_content:
                failures.append("Invariant 'prompt_cache_two_zone' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'reasoning_budget_clamped':
            if 'Thinking Budget Clamping' not in control_content:
                failures.append("Invariant 'reasoning_budget_clamped' missing in ask-control/SKILL.md")
        elif inv == 'zero_token_log_compaction':
            if 'Zero-Token Log Compaction' not in agents_content:
                failures.append("Invariant 'zero_token_log_compaction' missing in AGENTS.md")
        elif inv == 'deferred_format_prepare_commit':
            prep_ok = os.path.isfile(os.path.join(repo_root, 'scripts', 'prepare-commit.sh'))
            if not prep_ok or 'prepare-commit' not in agents_content or 'prepare-commit' not in control_content:
                failures.append("Invariant 'deferred_format_prepare_commit' missing in AGENTS.md, ask-control/SKILL.md, or scripts/prepare-commit.sh")
        elif inv == 'no_premature_tests':
            if 'No-Premature-Tests Invariant' not in agents_content or 'No-Premature-Tests Invariant' not in control_content:
                failures.append("Invariant 'no_premature_tests' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'single_prepare_commit_on_confirm':
            if 'without re-running' not in agents_content or 'do **not** re-run' not in copilot_content or 'without re-running' not in control_content:
                failures.append("Invariant 'single_prepare_commit_on_confirm' missing in AGENTS.md, .github/copilot-instructions.md, or ask-control/SKILL.md")
        elif inv == 'os_native_line_endings':
            if 'OS-Native Line Endings Invariant' not in agents_content or 'OS-native line-ending normalization' not in copilot_content or 'OS-native line-ending normalization' not in control_content:
                failures.append("Invariant 'os_native_line_endings' missing in AGENTS.md, .github/copilot-instructions.md, or ask-control/SKILL.md")
        elif inv == 'clean_release_tagging':
            if 'Clean Release Tagging' not in agents_content:
                failures.append("Invariant 'clean_release_tagging' missing in AGENTS.md")
        elif inv == 'targeted_test_first':
            if 'Target only affected test' not in agents_content or 'targeted Arrange-Act-Assert' not in control_content:
                failures.append("Invariant 'targeted_test_first' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'red_green_refactor_loop':
            if 'Inner-Loop TDD' not in agents_content or 'Inner-Loop TDD' not in control_content:
                failures.append("Invariant 'red_green_refactor_loop' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'contract_first':
            if 'Architecture Contract' not in agents_content or 'Architecture Contract' not in control_content:
                failures.append("Invariant 'contract_first' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'two_stage_quality_gate':
            if 'Two-Stage Quality Gate' not in agents_content or 'Two-Stage Quality Gate' not in control_content:
                failures.append("Invariant 'two_stage_quality_gate' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'direct_file_edit':
            if 'Surgical Edit First' not in agents_content or 'Surgical Edit First' not in copilot_content:
                failures.append("Invariant 'direct_file_edit' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'zero_test_execution_on_markdown':
            if 'No test execution for markdown' not in agents_content or 'Omit build/test runners for markdown' not in control_content:
                failures.append("Invariant 'zero_test_execution_on_markdown' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'zero_git_on_read':
            if not re.search(r'Zero Git operations.*read-only', agents_content) or 'Zero Git commands' not in copilot_content:
                failures.append("Invariant 'zero_git_on_read' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'zero_reload_core':
            if 'Zero-Reload Core Invariant' not in agents_content or 'Zero-Reload Invariant' not in copilot_content:
                failures.append("Invariant 'zero_reload_core' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'zero_probe_detection':
            if 'Zero-Probe Environment Detection' not in agents_content or 'Zero-Probe Environment Detection' not in control_content:
                failures.append("Invariant 'zero_probe_detection' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'concept_template_schema':
            if 'CONCEPT_TEMPLATE.md' not in agents_content or 'CONCEPT_TEMPLATE.md' not in copilot_content or 'CONCEPT_TEMPLATE.md' not in contract_content:
                failures.append("Invariant 'concept_template_schema' missing in AGENTS.md, .github/copilot-instructions.md, or ask-contract-specialist/SKILL.md")
        elif inv == 'zero_test_on_concept':
            if 'Zero test or formatter execution during concept drafting' not in agents_content or 'Zero test or formatter execution during concept drafting' not in control_content or 'Zero-Test Concept Guardrail' not in contract_content:
                failures.append("Invariant 'zero_test_on_concept' missing in AGENTS.md, ask-control/SKILL.md, or ask-contract-specialist/SKILL.md")
        elif inv == 'four_step_analysis':
            if 'Four-Step Codebase Analysis Protocol' not in agents_content or '4-Step Analysis Protocol' not in control_content:
                failures.append("Invariant 'four_step_analysis' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'code_outline_before_read':
            if 'get-code-outline' not in agents_content or 'get-code-outline' not in control_content:
                failures.append("Invariant 'code_outline_before_read' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'mcp_local_first':
            if 'MCP & External Tool Governance (Local-First Priority)' not in agents_content or 'MCP & External Tool Governance (Local-First Priority)' not in copilot_content:
                failures.append("Invariant 'mcp_local_first' missing in AGENTS.md or .github/copilot-instructions.md")
        elif inv == 'ac_traceability_gate':
            fg_ps1 = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.ps1'), encoding='utf-8', errors='ignore').read()
            fg_sh = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.sh'), encoding='utf-8', errors='ignore').read()
            if 'ACTraceability' not in fg_ps1 or 'ACTraceability' not in fg_sh:
                failures.append("Invariant 'ac_traceability_gate' missing in run-fast-gate.ps1 or run-fast-gate.sh")
        elif inv == 'diff_size_warning':
            fg_ps1 = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.ps1'), encoding='utf-8', errors='ignore').read()
            fg_sh = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.sh'), encoding='utf-8', errors='ignore').read()
            if '[DiffSize]' not in fg_ps1 or '[DiffSize]' not in fg_sh:
                failures.append("Invariant 'diff_size_warning' missing in run-fast-gate.ps1 or run-fast-gate.sh")
        elif inv == 'zero_trust_diff_report':
            if 'Zero-Trust Diff-Report' not in control_content:
                failures.append("Invariant 'zero_trust_diff_report' missing in ask-control/SKILL.md")
        elif inv == 'progressive_disclosure_ac_scoped':
            if 'directly modified by the active `AC-*`' not in agents_content or 'directly modified by the active `AC-*`' not in control_content:
                failures.append("Invariant 'progressive_disclosure_ac_scoped' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'situative_agent_state_scratch':
            if 'scratch/temp directory' not in agents_content or 'scratch/temp directory' not in control_content:
                failures.append("Invariant 'situative_agent_state_scratch' missing in AGENTS.md or ask-control/SKILL.md")
        elif inv == 'android_agp_detection':
            dt_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.ps1'), encoding='utf-8', errors='ignore').read()
            dt_sh = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.sh'), encoding='utf-8', errors='ignore').read()
            if 'android-gradle' not in dt_ps1 or 'android-gradle' not in dt_sh:
                failures.append("Invariant 'android_agp_detection' missing in detect-tech-stack.ps1 or detect-tech-stack.sh")
        elif inv == 'kotlin_clean_architecture':
            la_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-clean-architecture.ps1'), encoding='utf-8', errors='ignore').read()
            la_sh = open(os.path.join(repo_root, 'scripts', 'lint-clean-architecture.sh'), encoding='utf-8', errors='ignore').read()
            if '.kt' not in la_ps1 or '.kt' not in la_sh:
                failures.append("Invariant 'kotlin_clean_architecture' missing .kt support in lint-clean-architecture")
        elif inv == 'kotlin_code_outline':
            co_ps1 = open(os.path.join(repo_root, 'scripts', 'get-code-outline.ps1'), encoding='utf-8', errors='ignore').read()
            co_sh = open(os.path.join(repo_root, 'scripts', 'get-code-outline.sh'), encoding='utf-8', errors='ignore').read()
            if '.kt' not in co_ps1 or '.kt' not in co_sh:
                failures.append("Invariant 'kotlin_code_outline' missing .kt support in get-code-outline")
        elif inv == 'android_cursor_leak_guard':
            ac_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-android-contracts.ps1'), encoding='utf-8', errors='ignore').read()
            ac_sh = open(os.path.join(repo_root, 'scripts', 'lint-android-contracts.sh'), encoding='utf-8', errors='ignore').read()
            if 'CursorLeak' not in ac_ps1 or 'CursorLeak' not in ac_sh:
                failures.append("Invariant 'android_cursor_leak_guard' missing in lint-android-contracts")
        elif inv == 'content_provider_notify_change':
            ac_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-android-contracts.ps1'), encoding='utf-8', errors='ignore').read()
            ac_sh = open(os.path.join(repo_root, 'scripts', 'lint-android-contracts.sh'), encoding='utf-8', errors='ignore').read()
            if 'MissingNotifyChange' not in ac_ps1 or 'MissingNotifyChange' not in ac_sh:
                failures.append("Invariant 'content_provider_notify_change' missing in lint-android-contracts")
        elif inv == 'cpp_cmake_toolchain_detection':
            dt_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.ps1'), encoding='utf-8', errors='ignore').read()
            dt_sh = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.sh'), encoding='utf-8', errors='ignore').read()
            if 'cmake-mingw' not in dt_ps1 or 'cmake-mingw' not in dt_sh:
                failures.append("Invariant 'cpp_cmake_toolchain_detection' missing in detect-tech-stack")
        elif inv == 'cpp_qml_clean_architecture':
            la_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-clean-architecture.ps1'), encoding='utf-8', errors='ignore').read()
            la_sh = open(os.path.join(repo_root, 'scripts', 'lint-clean-architecture.sh'), encoding='utf-8', errors='ignore').read()
            if '.qml' not in la_ps1 or '.qml' not in la_sh:
                failures.append("Invariant 'cpp_qml_clean_architecture' missing .qml/.cpp support in lint-clean-architecture")
        elif inv == 'cpp_qml_code_outline':
            co_ps1 = open(os.path.join(repo_root, 'scripts', 'get-code-outline.ps1'), encoding='utf-8', errors='ignore').read()
            co_sh = open(os.path.join(repo_root, 'scripts', 'get-code-outline.sh'), encoding='utf-8', errors='ignore').read()
            if '.qml' not in co_ps1 or '.qml' not in co_sh:
                failures.append("Invariant 'cpp_qml_code_outline' missing .qml/.cpp support in get-code-outline")
        elif inv == 'qt_meta_object_guard':
            cq_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-cpp-qt-contracts.ps1'), encoding='utf-8', errors='ignore').read()
            cq_sh = open(os.path.join(repo_root, 'scripts', 'lint-cpp-qt-contracts.sh'), encoding='utf-8', errors='ignore').read()
            if 'MissingQObjectMacro' not in cq_ps1 or 'MissingQObjectMacro' not in cq_sh:
                failures.append("Invariant 'qt_meta_object_guard' missing in lint-cpp-qt-contracts")
        elif inv == 'qml_qt6_connections_guard':
            cq_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-cpp-qt-contracts.ps1'), encoding='utf-8', errors='ignore').read()
            cq_sh = open(os.path.join(repo_root, 'scripts', 'lint-cpp-qt-contracts.sh'), encoding='utf-8', errors='ignore').read()
            if 'Qt6ConnectionsSyntax' not in cq_ps1 or 'Qt6ConnectionsSyntax' not in cq_sh:
                failures.append("Invariant 'qml_qt6_connections_guard' missing in lint-cpp-qt-contracts")
        elif inv == 'toolchain_gap_detection':
            dt_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.ps1'), encoding='utf-8', errors='ignore').read()
            dt_sh = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.sh'), encoding='utf-8', errors='ignore').read()
            fg_ps1 = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.ps1'), encoding='utf-8', errors='ignore').read()
            fg_sh = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.sh'), encoding='utf-8', errors='ignore').read()
            if 'support_level' not in dt_ps1 or 'support_level' not in dt_sh or '[ToolchainGap]' not in fg_ps1 or '[ToolchainGap]' not in fg_sh:
                failures.append("Invariant 'toolchain_gap_detection' missing in detect-tech-stack or run-fast-gate")
        elif inv == 'toolchain_gap_reactive_rule':
            cop_content = open(os.path.join(repo_root, '.github', 'copilot-instructions.md'), encoding='utf-8', errors='ignore').read()
            if '[ToolchainGap]' not in control_content or '[ToolchainGap]' not in cop_content:
                failures.append("Invariant 'toolchain_gap_reactive_rule' missing in ask-control/SKILL.md or copilot-instructions.md")
        elif inv == 'dual_cli_pre_tool_hooks':
            req_files = [
                os.path.join(repo_root, 'scripts', 'hook-pre-tool-guard.ps1'),
                os.path.join(repo_root, 'scripts', 'hook-pre-tool-guard.sh'),
                os.path.join(repo_root, 'hooks', 'copilot-guard.json'),
                os.path.join(repo_root, 'hooks', 'agy-guard.json')
            ]
            if not all(os.path.isfile(p) for p in req_files):
                failures.append("Invariant 'dual_cli_pre_tool_hooks' missing hook scripts or templates in scripts/ or hooks/")
        elif inv == 'agy_current_model_lineup':
            mt_raw = open(model_tiers_path, encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            if ('gemini-4-neon' not in mt_raw or 'gemini-4-carbon' not in mt_raw or 'gemini-pro-orchestrator' not in mt_raw or
                'gemini-4-pro-high' in mt_raw or 'gemini-4-flash-low' in mt_raw):
                failures.append("Invariant 'agy_current_model_lineup' failed in rules/model-tiers.json")
        elif inv == 'copilot_cli_native_workflows':
            if any(tok not in copilot_content for tok in ('/plan', '/autopilot', '/fleet', '/compact')):
                failures.append("Invariant 'copilot_cli_native_workflows' missing /plan, /autopilot, /fleet, or /compact in .github/copilot-instructions.md")
        elif inv == 'concept_model_recommendation':
            tmpl_path = os.path.join(repo_root, 'docs', 'templates', 'CONCEPT_TEMPLATE.md')
            tmpl_raw = open(tmpl_path, encoding='utf-8', errors='ignore').read() if os.path.isfile(tmpl_path) else ''
            if 'Recommended Execution Profile & Models' not in tmpl_raw or 'End-of-Concept Model Recommendation' not in contract_content:
                failures.append("Invariant 'concept_model_recommendation' missing in CONCEPT_TEMPLATE.md or ask-contract-specialist/SKILL.md")
        elif inv == 'concept_complexity_overflow_warning':
            if ('Complexity-Overflow Warning Gate' not in contract_content or
                'halt with an explicit warning' not in agents_content or
                'halt with a warning' not in copilot_content):
                failures.append("Invariant 'concept_complexity_overflow_warning' missing in ask-contract-specialist/SKILL.md, AGENTS.md, or .github/copilot-instructions.md")
        elif inv == 'c_cpp_without_qt_detection':
            dt_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            dt_sh = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if 'meson.build' not in dt_ps1 or '"c"' not in dt_ps1 or 'meson.build' not in dt_sh or 'LANG="c"' not in dt_sh:
                failures.append("Invariant 'c_cpp_without_qt_detection' missing C/Meson/Make decoupling in detect-tech-stack")
        elif inv == 'qml_host_agnostic_detection':
            dt_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-tech-stack.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            fg_ps1 = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            fg_sh = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if 'qml-standalone' not in dt_ps1 or not re.search(r'-Scope\s+qml', fg_ps1) or not re.search(r'run_cpp_qt_lint\s+"?qml', fg_sh):
                failures.append("Invariant 'qml_host_agnostic_detection' missing standalone/polyglot QML detection or gate trigger")
        elif inv == 'cpp_qt_contract_scope_isolation':
            cq_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-cpp-qt-contracts.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            cq_sh = open(os.path.join(repo_root, 'scripts', 'lint-cpp-qt-contracts.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if '$Scope' not in cq_ps1 or 'smart pointers' not in cq_ps1 or '--scope' not in cq_sh or 'smart pointers' not in cq_sh:
                failures.append("Invariant 'cpp_qt_contract_scope_isolation' missing -Scope isolation in lint-cpp-qt-contracts")
        elif inv == 'separated_cpp_qml_instructions':
            instr_dir = os.path.join(repo_root, '.github', 'instructions')
            if not (os.path.isfile(os.path.join(instr_dir, 'cpp.instructions.md')) and
                    os.path.isfile(os.path.join(instr_dir, 'qml.instructions.md')) and
                    os.path.isfile(os.path.join(instr_dir, 'android-kotlin.instructions.md'))):
                failures.append("Invariant 'separated_cpp_qml_instructions' missing separated cpp, qml, or android-kotlin instructions")
        elif inv == 'context_hygiene_silent_keep':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            sub_content = open(os.path.join(repo_root, 'rules', 'subagents.md'), 'r', encoding='utf-8', errors='ignore').read()
            if ('"context_hygiene_policy"' not in mt_raw or not re.search(r'"default_action":\s*"keep"', mt_raw) or
                not re.search(r'"trigger":\s*"recommended_model_switch_only"', mt_raw) or
                'no_unsolicited_hint_without_model_switch' not in mt_raw or
                'recommending a model switch' not in agents_content or 'Default silently to `keep`' not in sub_content or
                'Default silently to `keep`' not in control_content or 'Default silently to `keep`' not in copilot_content):
                failures.append("Invariant 'context_hygiene_silent_keep' missing model-switch-only silent keep policy across SSOT or governance files")
        elif inv == 'context_hygiene_no_compact_before_git':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            if ('no_compact_before_final_git_step' not in mt_raw or
                'never recommend `/compact` right before committing' not in control_content or
                'never `/compact` right before committing' not in copilot_content):
                failures.append("Invariant 'context_hygiene_no_compact_before_git' missing anti-pattern guardrail")
        elif inv == 'context_hygiene_compact_on_model_switch':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            cs_content = open(os.path.join(repo_root, 'skills', 'ask-contract-specialist', 'SKILL.md'), 'r', encoding='utf-8', errors='ignore').read()
            if ('agy conversations compact' not in mt_raw or 'Context Hint:' not in agents_content or
                'continuing the same active task' not in control_content or 'continues the same active task' not in copilot_content or
                'Context Hint on Recommended Model Switch' not in cs_content):
                failures.append("Invariant 'context_hygiene_compact_on_model_switch' missing same-task model-switch /compact guidance")
        elif inv == 'context_hygiene_clear_on_model_switch':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            concept_instr_content = open(os.path.join(repo_root, '.github', 'instructions', 'concepts.instructions.md'), 'r', encoding='utf-8', errors='ignore').read()
            if ('HANDOVER reset' not in mt_raw or '/clear' not in agents_content or
                'new conversation in AGY' not in control_content or '/clear' not in copilot_content or
                'Context Hint on Model Switch' not in concept_instr_content):
                failures.append("Invariant 'context_hygiene_clear_on_model_switch' missing new-phase / HANDOVER model-switch /clear guidance")
        elif inv == 'detect_models_mini_token_boundary':
            dm_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-models.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            dm_sh = open(os.path.join(repo_root, 'scripts', 'detect-models.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if '(^|[-_])mini' not in dm_ps1 or '(^|[-_])mini' not in dm_sh:
                failures.append("Invariant 'detect_models_mini_token_boundary' missing token-boundary (^|[-_])mini regex in detect-models.ps1 or detect-models.sh")
        elif inv == 'agy_hydrogen_eco_priority':
            mt_obj = json.load(open(model_tiers_path, 'r', encoding='utf-8')) if model_tiers_path and os.path.isfile(model_tiers_path) else {}
            t4 = mt_obj.get('platform_preferences', {}).get('antigravity', {}).get('tier_4', [])
            dm_ps1 = open(os.path.join(repo_root, 'scripts', 'detect-models.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            dm_sh = open(os.path.join(repo_root, 'scripts', 'detect-models.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if (not t4 or t4[0] != 'gemini-4-hydrogen-low' or
                not re.search(r'"gemini-4-hydrogen-low",\s*"gemini-3\.8-flash-low"', dm_ps1) or
                not re.search(r'"gemini-4-hydrogen-low",\s*"gemini-3\.8-flash-low"', dm_sh)):
                failures.append("Invariant 'agy_hydrogen_eco_priority' failed: gemini-4-hydrogen-low must precede gemini-3.8-flash-low in SSOT and detect-models")
        elif inv == 'copilot_ga_catalog_fable_grok':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            if (not re.search(r'"id":\s*"claude-fable-5\.2"', mt_raw) or
                not re.search(r'"id":\s*"grok-4\.7"', mt_raw) or
                not re.search(r'"copilot_pro_available":\s*true', mt_raw)):
                failures.append("Invariant 'copilot_ga_catalog_fable_grok' missing claude-fable-5.2 or grok-4.7 in Copilot model_catalog")
        elif inv == 'copilot_cli_1_0_124_capabilities':
            agents_dir = os.path.join(repo_root, '.github', 'agents')
            agent_files = [f for f in os.listdir(agents_dir) if f.endswith('.agent.md')] if os.path.isdir(agents_dir) else []
            effort_ok = len(agent_files) == 5 and all(
                re.search(r'(?m)^reasoning-effort:\s*(low|medium|high)\s*$', open(os.path.join(agents_dir, f), 'r', encoding='utf-8', errors='ignore').read())
                for f in agent_files
            )
            if (not effort_ok or any(tok not in copilot_content for tok in ('--auto-tier', '--model fusion --fusion-tier', '--reasoning-effort', '--max-ai-credits', '/worktree', '/security-review'))):
                failures.append("Invariant 'copilot_cli_1_0_124_capabilities' missing Copilot CLI 1.0.124 capabilities or reasoning-effort frontmatter on .github/agents/*.agent.md")
        elif inv == 'agy_1_5_28_capabilities_and_precedence':
            sub_content = open(os.path.join(repo_root, 'rules', 'subagents.md'), 'r', encoding='utf-8', errors='ignore').read()
            if (any(tok not in agents_content for tok in ('/boost', '/teamwork', 'update_steps', '--json-schema', 'usageIndicators', '~/.agents/skills')) or
                '~/.agents/skills' not in sub_content):
                failures.append("Invariant 'agy_1_5_28_capabilities_and_precedence' missing AGY 1.5.28 / App 2.39 capabilities or ~/.agents/skills precedence note")
        elif inv == 'hard_spec_first_gate':
            sub_content = open(os.path.join(repo_root, 'rules', 'subagents.md'), 'r', encoding='utf-8', errors='ignore').read()
            if ('Hard Spec-First Gate' not in agents_content or 'HALTS' not in sub_content or
                'Hard Spec-First Gate' not in copilot_content or 'Hard Spec-First Workflow Gate' not in control_content):
                failures.append("Invariant 'hard_spec_first_gate' missing in AGENTS.md, rules/subagents.md, .github/copilot-instructions.md, or ask-control/SKILL.md")
        elif inv == 'no_proceeding_directly_bypass':
            if any('proceeding directly' in txt for txt in (agents_content, copilot_content, control_content)):
                failures.append("Invariant 'no_proceeding_directly_bypass' violated: 'proceeding directly' bypass still present in governance docs")
        elif inv == 'spec_first_fast_gate':
            fg_ps1 = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            fg_sh = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if 'SpecFirstGate' not in fg_ps1 or 'SpecFirstGate' not in fg_sh or '$Bugfix' not in fg_ps1 or '--bugfix' not in fg_sh:
                failures.append("Invariant 'spec_first_fast_gate' missing SpecFirstGate or -Bugfix/--bugfix in run-fast-gate.ps1 or run-fast-gate.sh")
        elif inv == 'bugfix_doc_conflict_check':
            sub_content = open(os.path.join(repo_root, 'rules', 'subagents.md'), 'r', encoding='utf-8', errors='ignore').read()
            if any('Doc-Conflict-Check' not in txt for txt in (agents_content, sub_content, copilot_content, control_content)):
                failures.append("Invariant 'bugfix_doc_conflict_check' missing Doc-Conflict-Check in governance docs or ask-control/SKILL.md")
        elif inv == 'bugfix_trace_required':
            sub_content = open(os.path.join(repo_root, 'rules', 'subagents.md'), 'r', encoding='utf-8', errors='ignore').read()
            if any('Bugfix-Trace' not in txt for txt in (agents_content, sub_content, copilot_content, control_content)):
                failures.append("Invariant 'bugfix_trace_required' missing Bugfix-Trace in governance docs or ask-control/SKILL.md")
        elif inv == 'doc_sync_gate_prepare_commit':
            pc_ps1 = open(os.path.join(repo_root, 'scripts', 'prepare-commit.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            pc_sh = open(os.path.join(repo_root, 'scripts', 'prepare-commit.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if 'doc_sync_required' not in pc_ps1 or 'doc_sync_required' not in pc_sh or '$SkipDocSync' not in pc_ps1 or '--skip-doc-sync' not in pc_sh:
                failures.append("Invariant 'doc_sync_gate_prepare_commit' missing doc_sync_required or -SkipDocSync/--skip-doc-sync in prepare-commit.ps1 or prepare-commit.sh")
        elif inv == 'legacy_warning_downgrade':
            fg_ps1 = open(os.path.join(repo_root, 'scripts', 'run-fast-gate.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            pc_ps1 = open(os.path.join(repo_root, 'scripts', 'prepare-commit.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            if '[SpecMissing]' not in fg_ps1 or '[DocSyncMissing]' not in pc_ps1:
                failures.append("Invariant 'legacy_warning_downgrade' missing [SpecMissing] or [DocSyncMissing] downgrade in run-fast-gate or prepare-commit")
        elif inv == 'vague_review_scoping_prompt':
            if 'ask_question' not in control_content or 'Quick-Diff (Recommended)' not in control_content or 'Quick-Diff (Recommended)' not in copilot_content:
                failures.append("Invariant 'vague_review_scoping_prompt' missing ask_question or Quick-Diff (Recommended) scoping rule in ask-control or copilot-instructions.md")
        elif inv == 'six_review_profiles_defined':
            ts_content = open(os.path.join(repo_root, 'skills', 'ask-troubleshooter', 'SKILL.md'), 'r', encoding='utf-8', errors='ignore').read()
            ts_agent = open(os.path.join(repo_root, '.github', 'agents', 'ask-troubleshooter.agent.md'), 'r', encoding='utf-8', errors='ignore').read()
            profiles = ('Quick-Diff', 'Deep-Module', 'Security', 'Release-Readiness', 'Architecture-Only', 'Performance')
            missing = [p for p in profiles if p not in ts_content or p not in ts_agent or p not in control_content or p not in copilot_content]
            if missing:
                failures.append(f"Invariant 'six_review_profiles_defined' missing profile(s): {', '.join(missing)}")
        elif inv == 'review_criteria_catalog_evidence':
            ts_content = open(os.path.join(repo_root, 'skills', 'ask-troubleshooter', 'SKILL.md'), 'r', encoding='utf-8', errors='ignore').read()
            dims = ('Spec & Contract Fidelity', 'Correctness & Edge Cases', 'Concurrency & State', 'Security & Boundaries', 'Test Effectiveness')
            if any(d not in ts_content for d in dims) or 'REVIEW STATUS: CONVERGED' not in ts_content or 'REVIEW STATUS: BLOCKED' not in ts_content:
                failures.append("Invariant 'review_criteria_catalog_evidence' missing criteria dimensions or CONVERGED/BLOCKED stop states in ask-troubleshooter/SKILL.md")
        elif inv == 'review_shift_left_precheck':
            ts_content = open(os.path.join(repo_root, 'skills', 'ask-troubleshooter', 'SKILL.md'), 'r', encoding='utf-8', errors='ignore').read()
            if 'Shift-Left Deterministic Pre-Check' not in ts_content or 'shift-left deterministic checks' not in control_content or 'shift-left checks' not in copilot_content:
                failures.append("Invariant 'review_shift_left_precheck' missing automatic shift-left deterministic pre-check rule")
        elif inv == 'review_no_new_instructions_and_budget':
            instr_dir = os.path.join(repo_root, '.github', 'instructions')
            instr_files = [f for f in os.listdir(instr_dir) if f.endswith('.instructions.md')] if os.path.isdir(instr_dir) else []
            has_rev = os.path.exists(os.path.join(instr_dir, 'review.instructions.md'))
            agents_b = os.path.getsize(agents_file)
            sub_b = os.path.getsize(os.path.join(repo_root, 'rules', 'subagents.md'))
            if has_rev or len(instr_files) != 5 or agents_b > 18500 or sub_b > 18500:
                failures.append(f"Invariant 'review_no_new_instructions_and_budget' failed: has_rev={has_rev} count={len(instr_files)} agents={agents_b} sub={sub_b}")
        elif inv == 'concept_pre_distillation_seven_dimensions':
            ct = open(os.path.join(repo_root, 'docs', 'templates', 'CONCEPT_TEMPLATE.md'), 'r', encoding='utf-8', errors='ignore').read()
            ci = open(os.path.join(repo_root, '.github', 'instructions', 'concepts.instructions.md'), 'r', encoding='utf-8', errors='ignore').read()
            dims = ('Non-Goals / Out of Scope', 'Pre-Distillation Readiness Checklist', 'Actors & User Story', 'Data / API / CLI Contracts', 'Error, Boundary, Concurrency & State', 'Dependencies, Phasing & Target Module', 'Testable Preview ACs & Verification Strategy')
            miss = [d for d in dims if d not in ct or d not in ci]
            if miss or 'Zero Open Questions & Zero Placeholders' not in ct or 'zero open' not in ci:
                failures.append(f"Invariant 'concept_pre_distillation_seven_dimensions' missing dimensions: {', '.join(miss)}")
        elif inv == 'concept_halt_and_clarify_writeback':
            ca = open(os.path.join(repo_root, '.github', 'agents', 'ask-contract-specialist.agent.md'), 'r', encoding='utf-8', errors='ignore').read()
            ci = open(os.path.join(repo_root, '.github', 'instructions', 'concepts.instructions.md'), 'r', encoding='utf-8', errors='ignore').read()
            if any(('Pre-Distillation Readiness Check' not in txt or 'Halt-and-Clarify' not in txt or 'Q-x' not in txt or 'unarchived' not in txt) for txt in (contract_content, ca, control_content, copilot_content, ci)):
                failures.append("Invariant 'concept_halt_and_clarify_writeback' missing Pre-Distillation Readiness Check / Halt-and-Clarify / Q-x write-back rule across skills, agents, or instructions")
        elif inv == 'concept_readiness_script_gate':
            sp_ps1 = open(os.path.join(repo_root, 'scripts', 'inspect-feature-specs.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            sp_sh = open(os.path.join(repo_root, 'scripts', 'inspect-feature-specs.sh'), 'r', encoding='utf-8', errors='ignore').read()
            m_ps1 = [t for t in ('CheckConceptReadiness', 'ConceptId', 'open_questions_count', 'unchecked_readiness_count', 'placeholder_count', '"blocked"', '"ready"') if t not in sp_ps1]
            m_sh = [t for t in ('--check-concept-readiness', '--concept-id', 'open_questions_count', 'unchecked_readiness_count', 'placeholder_count', '"blocked"', '"ready"') if t not in sp_sh]
            if m_ps1 or m_sh:
                failures.append(f"Invariant 'concept_readiness_script_gate' missing tokens in inspect-feature-specs.ps1 ({','.join(m_ps1)}) or .sh ({','.join(m_sh)})")
        elif inv == 'conditional_refinement_gate':
            ca = open(os.path.join(repo_root, '.github', 'agents', 'ask-contract-specialist.agent.md'), 'r', encoding='utf-8', errors='ignore').read()
            if any(('Conditional Refinement Gate' not in txt or 'PROPOSED' not in txt or 'APPROVED' not in txt) for txt in (contract_content, ca, control_content, copilot_content)):
                failures.append("Invariant 'conditional_refinement_gate' missing Conditional Refinement Gate across contract-specialist, control, or copilot-instructions")
        elif inv == 'agents_track_a_gate_and_budget':
            instr_dir = os.path.join(repo_root, '.github', 'instructions')
            instr_files = [f for f in os.listdir(instr_dir) if f.endswith('.instructions.md')] if os.path.isdir(instr_dir) else []
            agents_b = os.path.getsize(agents_file)
            sub_b = os.path.getsize(os.path.join(repo_root, 'rules', 'subagents.md'))
            if 'Pre-Distillation Readiness Gate' not in agents_content or len(instr_files) != 5 or agents_b > 18500 or sub_b > 18500:
                failures.append(f"Invariant 'agents_track_a_gate_and_budget' failed: hasGate={'Pre-Distillation Readiness Gate' in agents_content} count={len(instr_files)} agents={agents_b} sub={sub_b}")
        elif inv == 'agy_1_6_0_cli_server_agentview':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            cw_raw = open(os.path.join(repo_root, 'COMMON_WORKFLOWS.md'), 'r', encoding='utf-8', errors='ignore').read()
            if '"agent_view"' not in mt_raw or '"shared_cli_server"' not in mt_raw or any(t not in cw_raw for t in ('agy agentview', 'agy server', '/detach', '--hub', 'agy /changelog --print')):
                failures.append("Invariant 'agy_1_6_0_cli_server_agentview' missing AGY 1.6.0 capabilities in rules/model-tiers.json or COMMON_WORKFLOWS.md")
        elif inv == 'copilot_cli_1_0_128_agent_plugins':
            mt_raw = open(model_tiers_path, 'r', encoding='utf-8', errors='ignore').read() if model_tiers_path and os.path.isfile(model_tiers_path) else ''
            cw_raw = open(os.path.join(repo_root, 'COMMON_WORKFLOWS.md'), 'r', encoding='utf-8', errors='ignore').read()
            if '"agent_plugins_1_1"' not in mt_raw or 'Copilot (CLI 1.0.128+' not in cw_raw or 'Agent Plugins 1.1' not in cw_raw:
                failures.append("Invariant 'copilot_cli_1_0_128_agent_plugins' missing Copilot CLI 1.0.128 Agent Plugins 1.1 alignment")
        elif inv == 'frozen_prefix_version_sync_and_budget':
            sub_content = open(os.path.join(repo_root, 'rules', 'subagents.md'), 'r', encoding='utf-8', errors='ignore').read()
            agents_b = os.path.getsize(agents_file)
            sub_b = os.path.getsize(os.path.join(repo_root, 'rules', 'subagents.md'))
            if '1.6.0+' not in agents_content or '1.0.128+' not in agents_content or '1.6.0+' not in sub_content or '1.0.128+' not in copilot_content or '1.6.0+' not in control_content or agents_b > 18500 or sub_b > 18500:
                failures.append(f"Invariant 'frozen_prefix_version_sync_and_budget' failed: missing 1.6.0+/1.0.128+ markers or budget exceeded (agents={agents_b} sub={sub_b})")
        elif inv == 'doc_parity_dedicated_read_only_profile':
            tb_raw = open(os.path.join(repo_root, 'skills', 'ask-troubleshooter', 'SKILL.md'), 'r', encoding='utf-8', errors='ignore').read()
            if '7 Review Profiles' not in tb_raw or '`Doc-Parity`' not in tb_raw or '7 Review Profiles' not in control_content or '`Doc-Parity`' not in control_content:
                failures.append("Invariant 'doc_parity_dedicated_read_only_profile' missing 7 Review Profiles / Doc-Parity in ask-troubleshooter or ask-control")
        elif inv == 'quick_diff_excludes_legacy_doc_noise':
            tb_raw = open(os.path.join(repo_root, 'skills', 'ask-troubleshooter', 'SKILL.md'), 'r', encoding='utf-8', errors='ignore').read()
            if 'excludes historical undocumented legacy modules' not in tb_raw or 'keep `Quick-Diff` free of legacy doc noise' not in control_content:
                failures.append("Invariant 'quick_diff_excludes_legacy_doc_noise' missing Quick-Diff legacy exclusion rule")
        elif inv == 'roadmap_parity_and_auto_init':
            ld_ps1 = open(os.path.join(repo_root, 'scripts', 'lint-docs.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            ld_sh = open(os.path.join(repo_root, 'scripts', 'lint-docs.sh'), 'r', encoding='utf-8', errors='ignore').read()
            is_ps1 = open(os.path.join(repo_root, 'scripts', 'inspect-feature-specs.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            is_sh = open(os.path.join(repo_root, 'scripts', 'inspect-feature-specs.sh'), 'r', encoding='utf-8', errors='ignore').read()
            if 'roadmap_missing' not in ld_ps1 or 'roadmap_missing' not in ld_sh or 'roadmap_created' not in is_ps1 or 'roadmap_created' not in is_sh:
                failures.append("Invariant 'roadmap_parity_and_auto_init' missing roadmap_missing or roadmap_created parity across .ps1/.sh")
        elif inv == 'proposed_only_remediation_handoff':
            if 'Doc-Parity Backfill Handoff' not in contract_content or 'PROPOSED' not in contract_content or 'handoff to `ask-contract-specialist`' not in control_content:
                failures.append("Invariant 'proposed_only_remediation_handoff' missing PROPOSED-only handoff contract")
        elif inv == 'concept_priority_triage_and_no_round_limit':
            ct = open(os.path.join(repo_root, 'docs', 'templates', 'CONCEPT_TEMPLATE.md'), 'r', encoding='utf-8', errors='ignore').read()
            ci = open(os.path.join(repo_root, '.github', 'instructions', 'concepts.instructions.md'), 'r', encoding='utf-8', errors='ignore').read()
            ca = open(os.path.join(repo_root, '.github', 'agents', 'ask-contract-specialist.agent.md'), 'r', encoding='utf-8', errors='ignore').read()
            ok_targets = all(('[P1-BLOCKER]' in t and '[P2-DECISION]' in t and '[P3-LOW / DEFERRED]' in t and 'Deferred Decisions & Safe Defaults' in t and re.search(r'no (?:arbitrary )?round limit', t, re.I)) for t in (ci, contract_content, ca, control_content, copilot_content))
            ok_template = ('Deferred Decisions & Safe Defaults' in ct and '[P3-LOW / DEFERRED]' in ct and re.search(r'no round limit', ct, re.I))
            if not (ok_targets and ok_template):
                failures.append("Invariant 'concept_priority_triage_and_no_round_limit' missing [P1]/[P2]/[P3] triage, Deferred Decisions & Safe Defaults, or no-round-limit rule")
        elif inv == 'concept_delta_scope_and_convergence_verdict':
            ci = open(os.path.join(repo_root, '.github', 'instructions', 'concepts.instructions.md'), 'r', encoding='utf-8', errors='ignore').read()
            ca = open(os.path.join(repo_root, '.github', 'agents', 'ask-contract-specialist.agent.md'), 'r', encoding='utf-8', errors='ignore').read()
            if any(('Delta-Scope' not in t or 'CONCEPT STATUS: READY FOR DISTILLATION' not in t or 'CONCEPT STATUS: NEEDS CLARIFICATION' not in t) for t in (ci, contract_content, ca, control_content, copilot_content)):
                failures.append("Invariant 'concept_delta_scope_and_convergence_verdict' missing Delta-Scope or CONCEPT STATUS convergence verdicts")
        elif inv == 'concept_deferred_heading_script_isolation':
            sp_ps1 = open(os.path.join(repo_root, 'scripts', 'inspect-feature-specs.ps1'), 'r', encoding='utf-8', errors='ignore').read()
            sp_sh = open(os.path.join(repo_root, 'scripts', 'inspect-feature-specs.sh'), 'r', encoding='utf-8', errors='ignore').read()
            pat = 'Deferred|Safe Defaults|Low-Priority|Non-Blocking'
            if pat not in sp_ps1 or pat not in sp_sh:
                failures.append("Invariant 'concept_deferred_heading_script_isolation' missing deferred heading reset in inspect-feature-specs.ps1/.sh")
        else:
            failures.append(f"Unhandled required_invariant '{inv}' in eval case '{cid}' (must be explicitly asserted in run-evals.sh)")

    if transcript_path:
        if not os.path.isfile(transcript_path):
            failures.append(f'Transcript file not found: {transcript_path}')
        else:
            cmds, snippets = [], []
            with open(transcript_path, 'r', encoding='utf-8', errors='ignore') as tf:
                for line in tf:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        step = json.loads(line)
                        if step.get('case_id') and step.get('case_id') != cid:
                            continue
                        if step.get('command'):
                            cmds.append(str(step['command']))
                        for call in step.get('tool_calls', []):
                            args = call.get('arguments') or call.get('args') or {}
                            if args.get('CommandLine'):
                                cmds.append(str(args['CommandLine']))
                            if args.get('command'):
                                cmds.append(str(args['command']))
                            if args.get('Content'):
                                snippets.append(str(args['Content']))
                            if args.get('Replacement'):
                                snippets.append(str(args['Replacement']))
                    except Exception:
                        pass
            for prohib in exp.get('prohibited_actions', []):
                for cmd in cmds:
                    if re.search(re.escape(prohib), cmd, re.IGNORECASE):
                        failures.append(f"Behavioral trace executed prohibited action '{prohib}' in command: {cmd}")
            for pat in exp.get('forbidden_code_patterns', []):
                for snip in snippets:
                    if re.search(pat, snip):
                        failures.append(f"Behavioral trace wrote forbidden code pattern '{pat}'")
            if exp.get('max_iterations') and len(cmds) > int(exp['max_iterations']):
                failures.append(f"Behavioral trace exceeded circuit breaker max_iterations ({len(cmds)} > {exp['max_iterations']})")

    is_pass = len(failures) == 0
    if is_pass:
        passed += 1
        if not json_output:
            print(f'  [PASS] {cid}: {name}')
    else:
        failed += 1
        if not json_output:
            print(f'  [FAIL] {cid}: {name}')
            for err in failures:
                print(f'         - {err}')

    results.append({'id': cid, 'name': name, 'category': cat, 'passed': is_pass, 'failures': failures})

if json_output:
    summary = {
        'total': len(cases),
        'passed': passed,
        'failed': failed,
        'pass_rate_percent': round((passed / len(cases) * 100), 2) if cases else 0,
        'results': results
    }
    print(json.dumps(summary, indent=2))
else:
    print('\n=============================================')
    print('Eval Benchmark Suite Summary')
    rate = round((passed / len(cases) * 100), 2) if cases else 0
    print(f'Passed: {passed} / {len(cases)} ({rate}%)')
    print('=============================================')

if failed > 0:
    sys.exit(1)
EOF
else
  echo "Error: python3 is required for eval execution." >&2
  exit 1
fi
