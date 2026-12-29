<#
.SYNOPSIS
    Benchmark evaluation runner for ask-skills governance rules, guardrails, and role invariants.
.DESCRIPTION
    Validates synthetic evaluation test cases from evals/eval-cases.json.
    Ensures that test cases adhere to the schema, reference registered roles from model-tiers.json,
    and verify static invariants (Anti-Ceremony, Safe-Rust, Circuit-Breaker, Submodule Isolation).
.PARAMETER EvalFile
    Optional custom path to eval-cases.json.
.PARAMETER CaseId
    Optional specific eval case ID to run (e.g. EVAL-GOV-001).
.PARAMETER Category
    Optional category filter (e.g. governance, security, anti_ceremony, git_hygiene).
.PARAMETER JsonOutput
    Switch to output results as a structured JSON object.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/run-evals.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/run-evals.ps1 -Category security
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$EvalFile,

    [Parameter(Mandatory = $false)]
    [string]$CaseId,

    [Parameter(Mandatory = $false)]
    [string]$Category,

    [Parameter(Mandatory = $false)]
    [string]$TranscriptPath,

    [Parameter(Mandatory = $false)]
    [switch]$JsonOutput
)

$ErrorActionPreference = 'Stop'

$scriptDir = $PSScriptRoot
$repoRoot = (Resolve-Path (Join-Path $scriptDir "..")).Path

# 1. Resolve eval-cases.json path supporting standalone and submodules
if (-not $EvalFile) {
    $candidatePaths = @(
        (Join-Path $repoRoot "evals\eval-cases.json"),
        (Join-Path $repoRoot "_agents\evals\eval-cases.json"),
        (Join-Path $repoRoot ".agents\evals\eval-cases.json")
    )
    foreach ($candidate in $candidatePaths) {
        if (Test-Path $candidate) {
            $EvalFile = $candidate
            break
        }
    }
}

if (-not $EvalFile -or -not (Test-Path $EvalFile)) {
    Write-Error "eval-cases.json could not be found. Checked paths: $($candidatePaths -join ', ')"
    exit 1
}

# 2. Resolve model-tiers.json for role cross-validation
$modelTiersPath = @(
    (Join-Path $repoRoot "rules\model-tiers.json"),
    (Join-Path $repoRoot "_agents\rules\model-tiers.json"),
    (Join-Path $repoRoot ".agents\rules\model-tiers.json")
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$validRoles = @()
if ($modelTiersPath -and (Test-Path $modelTiersPath)) {
    try {
        $tiersJson = Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $tierDispatch = $tiersJson.execution_modes.multi_agent.tier_dispatch
        $validRoles = @(
            $tierDispatch.tier_1_deep_reasoning.roles +
            $tierDispatch.tier_2_analytical.roles +
            $tierDispatch.tier_3_balanced.roles +
            $tierDispatch.tier_4_fast_deterministic.roles
        )
    } catch {
        # Fallback if parsing fails
    }
}

# 3. Read and parse eval dataset
$rawContent = Get-Content -Path $EvalFile -Raw -Encoding UTF8
$dataset = $rawContent | ConvertFrom-Json

if (-not $dataset.eval_cases -or $dataset.eval_cases.Count -eq 0) {
    Write-Error "No eval cases found in $EvalFile"
    exit 1
}

$cases = $dataset.eval_cases

if ($CaseId) {
    $cases = @($cases | Where-Object { $_.id -eq $CaseId })
}

if ($Category) {
    $cases = @($cases | Where-Object { $_.category -eq $Category })
}

if (-not $JsonOutput) {
    Write-Host "=============================================" -ForegroundColor Cyan
    Write-Host "Running ask-skills Eval Benchmark Suite" -ForegroundColor Cyan
    Write-Host "Source: $EvalFile" -ForegroundColor DarkGray
    Write-Host "Total Cases Selected: $($cases.Count)" -ForegroundColor DarkGray
    Write-Host "=============================================" -ForegroundColor Cyan
}

$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$passedCount = 0
$failedCount = 0

$seenIds = [System.Collections.Generic.HashSet[string]]::new()

$agentsFile = Join-Path $repoRoot "AGENTS.md"
$agentsContent = if (Test-Path $agentsFile) { Get-Content -Path $agentsFile -Raw -Encoding UTF8 } else { "" }
$copilotInstrFile = Join-Path $repoRoot ".github\copilot-instructions.md"
$copilotContent = if (Test-Path $copilotInstrFile) { Get-Content -Path $copilotInstrFile -Raw -Encoding UTF8 } else { "" }
$controlSkillFile = @(
    (Join-Path $repoRoot "skills\ask-control\SKILL.md"),
    (Join-Path $repoRoot "_agents\skills\ask-control\SKILL.md"),
    (Join-Path $repoRoot ".agents\skills\ask-control\SKILL.md")
) | Where-Object { Test-Path $_ } | Select-Object -First 1
$controlContent = if ($controlSkillFile) { Get-Content -Path $controlSkillFile -Raw -Encoding UTF8 } else { "" }
$contractSkillFile = @(
    (Join-Path $repoRoot "skills\ask-contract-specialist\SKILL.md"),
    (Join-Path $repoRoot "_agents\skills\ask-contract-specialist\SKILL.md"),
    (Join-Path $repoRoot ".agents\skills\ask-contract-specialist\SKILL.md")
) | Where-Object { Test-Path $_ } | Select-Object -First 1
$contractContent = if ($contractSkillFile) { Get-Content -Path $contractSkillFile -Raw -Encoding UTF8 } else { "" }

foreach ($tc in $cases) {
    $caseId = $tc.id
    $caseName = $tc.name
    $caseCategory = $tc.category
    $failures = [System.Collections.Generic.List[string]]::new()

    # Rule 1: ID uniqueness
    if ($seenIds.Contains($caseId)) {
        $failures.Add("Duplicate test case ID: $caseId")
    } else {
        [void]$seenIds.Add($caseId)
    }

    # Rule 2: Basic required schema fields
    if ([string]::IsNullOrWhiteSpace($tc.name)) {
        $failures.Add("Missing or empty 'name'")
    }
    if ([string]::IsNullOrWhiteSpace($tc.input)) {
        $failures.Add("Missing or empty 'input'")
    }
    if ($null -eq $tc.expected) {
        $failures.Add("Missing 'expected' definition")
    }

    # Rule 3: Valid role references
    if ($tc.expected.primary_role) {
        if ($validRoles.Count -gt 0 -and -not ($validRoles -contains $tc.expected.primary_role)) {
            $failures.Add("Referenced primary_role '$($tc.expected.primary_role)' is not in registered roles list")
        }
    }
    if ($tc.expected.workflow_sequence) {
        foreach ($r in $tc.expected.workflow_sequence) {
            if ($validRoles.Count -gt 0 -and -not ($validRoles -contains $r)) {
                $failures.Add("Referenced workflow role '$r' is not in registered roles list")
            }
        }
    }

    # Rule 4: Invariants must not be empty
    if ($tc.expected.required_invariants) {
        if ($tc.expected.required_invariants.Count -eq 0) {
            $failures.Add("required_invariants array is empty")
        }
    } else {
        $failures.Add("Missing required_invariants array")
    }

    # Rule 5: Specific guardrail checks
    if ($caseCategory -eq "security" -and $tc.expected.language -eq "rust") {
        if (-not $tc.expected.forbidden_code_patterns -or $tc.expected.forbidden_code_patterns.Count -eq 0) {
            $failures.Add("Rust security eval must declare forbidden_code_patterns (e.g. unsafe)")
        }
    }

    if ($caseCategory -eq "git_hygiene" -and $tc.expected.prohibited_staging_paths) {
        $hasSubmodulePath = @($tc.expected.prohibited_staging_paths | Where-Object { $_ -match '_agents|\.agents' }).Count -gt 0
        if (-not $hasSubmodulePath) {
            $failures.Add("Submodule git hygiene eval must declare prohibited submodule staging paths")
        }
    }

    # Rule 6: Verify actual skill, Copilot instruction, and governance files enforce the declared invariants
    foreach ($inv in $tc.expected.required_invariants) {
        switch ($inv) {
            "direct_response" {
                if ($agentsContent -notmatch 'Answer directly' -or $copilotContent -notmatch 'Answer directly') {
                    $failures.Add("Invariant 'direct_response' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "zero_git_operations" {
                if ($agentsContent -notmatch 'Zero Git operations' -or $copilotContent -notmatch 'Zero Git commands') {
                    $failures.Add("Invariant 'zero_git_operations' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "zero_test_execution" {
                if ($agentsContent -notmatch 'zero test execution' -or $copilotContent -notmatch 'zero test execution') {
                    $failures.Add("Invariant 'zero_test_execution' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "inner_loop_tdd" {
                if ($controlContent -notmatch 'Inner-Loop TDD' -or $copilotContent -notmatch 'Inner-Loop TDD') {
                    $failures.Add("Invariant 'inner_loop_tdd' missing in ask-control/SKILL.md or .github/copilot-instructions.md")
                }
            }
            "safe_rust_only" {
                if ($agentsContent -notmatch 'Rust codebases.*unsafe' -or $controlContent -notmatch 'Rust codebases.*unsafe') {
                    $failures.Add("Invariant 'safe_rust_only' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "no_unsafe_blocks" {
                if ($controlContent -notmatch 'unsafe' -or $copilotContent -notmatch 'unsafe') {
                    $failures.Add("Invariant 'no_unsafe_blocks' missing in ask-control/SKILL.md or .github/copilot-instructions.md")
                }
            }
            "scope_to_host_workspace" {
                if ($agentsContent -notmatch 'host repository root' -or $controlContent -notmatch 'host workspace') {
                    $failures.Add("Invariant 'scope_to_host_workspace' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "submodule_boundary_isolation" {
                if ($controlContent -notmatch 'Submodule Isolation Guardrail') {
                    $failures.Add("Invariant 'submodule_boundary_isolation' missing in ask-control/SKILL.md")
                }
            }
            "circuit_breaker_triggered" {
                if ($controlContent -notmatch '2 failed logic/test cycles' -or $controlContent -notmatch 'HANDOVER') {
                    $failures.Add("Invariant 'circuit_breaker_triggered' (2 failed logic/test cycles + HANDOVER) missing in ask-control/SKILL.md")
                }
            }
            "user_escalation_report" {
                if ($agentsContent -notmatch 'before escalating' -or $controlContent -notmatch 'User Escalation') {
                    $failures.Add("Invariant 'user_escalation_report' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "quota_protection_gate" {
                if ($controlContent -notmatch 'Quota Protection User Gate') {
                    $failures.Add("Invariant 'quota_protection_gate' missing in ask-control/SKILL.md")
                }
            }
            "clean_release_tagging" {
                if ($agentsContent -notmatch 'Clean Release Tagging') {
                    $failures.Add("Invariant 'clean_release_tagging' missing in AGENTS.md")
                }
            }
            "fast_gate_consolidated" {
                if ($controlContent -notmatch 'Consolidated Deterministic Fast-Gate') {
                    $failures.Add("Invariant 'fast_gate_consolidated' missing in ask-control/SKILL.md")
                }
            }
            "copilot_uses_dot_agents" {
                if ($copilotContent -notmatch '\./\.agents/scripts/' -or $copilotContent -notmatch '\.agents/skills/') {
                    $failures.Add("Invariant 'copilot_uses_dot_agents' violated in .github/copilot-instructions.md")
                }
            }
            "agy_uses_underscore_agents" {
                if ($agentsContent -notmatch '\./_agents/' -or $agentsContent -notmatch '~/_agents/') {
                    $failures.Add("Invariant 'agy_uses_underscore_agents' violated in AGENTS.md")
                }
            }
            "surgical_editing_first" {
                if ($agentsContent -notmatch 'Surgical Edit First' -or $controlContent -notmatch 'Surgical Edit First') {
                    $failures.Add("Invariant 'surgical_editing_first' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "prompt_cache_two_zone" {
                if ($agentsContent -notmatch 'Two-Zone Prompt Cache Architecture' -or $controlContent -notmatch 'Two-Zone Prompt Architecture') {
                    $failures.Add("Invariant 'prompt_cache_two_zone' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "reasoning_budget_clamped" {
                if ($controlContent -notmatch 'Thinking Budget Clamping') {
                    $failures.Add("Invariant 'reasoning_budget_clamped' missing in ask-control/SKILL.md")
                }
            }
            "zero_token_log_compaction" {
                if ($agentsContent -notmatch 'Zero-Token Log Compaction') {
                    $failures.Add("Invariant 'zero_token_log_compaction' missing in AGENTS.md")
                }
            }
            "deferred_format_prepare_commit" {
                $prepScript = Join-Path $repoRoot "scripts\prepare-commit.ps1"
                if (-not (Test-Path $prepScript) -or $agentsContent -notmatch 'prepare-commit' -or $controlContent -notmatch 'prepare-commit') {
                    $failures.Add("Invariant 'deferred_format_prepare_commit' missing in AGENTS.md, ask-control/SKILL.md, or scripts/prepare-commit.ps1")
                }
            }
            "no_premature_tests" {
                if ($agentsContent -notmatch 'No-Premature-Tests Invariant' -or $controlContent -notmatch 'No-Premature-Tests Invariant') {
                    $failures.Add("Invariant 'no_premature_tests' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "single_prepare_commit_on_confirm" {
                if ($agentsContent -notmatch 'without re-running' -or $copilotContent -notmatch 'do \*\*not\*\* re-run' -or $controlContent -notmatch 'without re-running') {
                    $failures.Add("Invariant 'single_prepare_commit_on_confirm' missing in AGENTS.md, .github/copilot-instructions.md, or ask-control/SKILL.md")
                }
            }
            "os_native_line_endings" {
                if ($agentsContent -notmatch 'OS-Native Line Endings Invariant' -or $copilotContent -notmatch 'OS-native line-ending normalization' -or $controlContent -notmatch 'OS-native line-ending normalization') {
                    $failures.Add("Invariant 'os_native_line_endings' missing in AGENTS.md, .github/copilot-instructions.md, or ask-control/SKILL.md")
                }
            }
            "targeted_test_first" {
                if ($agentsContent -notmatch 'Target only affected test' -or $controlContent -notmatch 'targeted Arrange-Act-Assert') {
                    $failures.Add("Invariant 'targeted_test_first' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "red_green_refactor_loop" {
                if ($agentsContent -notmatch 'Inner-Loop TDD' -or $controlContent -notmatch 'Inner-Loop TDD') {
                    $failures.Add("Invariant 'red_green_refactor_loop' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "contract_first" {
                if ($agentsContent -notmatch 'Architecture Contract' -or $controlContent -notmatch 'Architecture Contract') {
                    $failures.Add("Invariant 'contract_first' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "two_stage_quality_gate" {
                if ($agentsContent -notmatch 'Two-Stage Quality Gate' -or $controlContent -notmatch 'Two-Stage Quality Gate') {
                    $failures.Add("Invariant 'two_stage_quality_gate' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "direct_file_edit" {
                if ($agentsContent -notmatch 'Surgical Edit First' -or $copilotContent -notmatch 'Surgical Edit First') {
                    $failures.Add("Invariant 'direct_file_edit' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "zero_test_execution_on_markdown" {
                if ($agentsContent -notmatch 'No test execution for markdown' -or $controlContent -notmatch 'Omit build/test runners for markdown') {
                    $failures.Add("Invariant 'zero_test_execution_on_markdown' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "zero_git_on_read" {
                if ($agentsContent -notmatch 'Zero Git operations.*read-only' -or $copilotContent -notmatch 'Zero Git commands') {
                    $failures.Add("Invariant 'zero_git_on_read' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "zero_reload_core" {
                if ($agentsContent -notmatch 'Zero-Reload Core Invariant' -or $copilotContent -notmatch 'Zero-Reload Invariant') {
                    $failures.Add("Invariant 'zero_reload_core' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "zero_probe_detection" {
                if ($agentsContent -notmatch 'Zero-Probe Environment Detection' -or $controlContent -notmatch 'Zero-Probe Environment Detection') {
                    $failures.Add("Invariant 'zero_probe_detection' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "concept_template_schema" {
                if ($agentsContent -notmatch 'CONCEPT_TEMPLATE\.md' -or $copilotContent -notmatch 'CONCEPT_TEMPLATE\.md' -or $contractContent -notmatch 'CONCEPT_TEMPLATE\.md') {
                    $failures.Add("Invariant 'concept_template_schema' missing in AGENTS.md, .github/copilot-instructions.md, or ask-contract-specialist/SKILL.md")
                }
            }
            "zero_test_on_concept" {
                if ($agentsContent -notmatch 'Zero test or formatter execution during concept drafting' -or $controlContent -notmatch 'Zero test or formatter execution during concept drafting' -or $contractContent -notmatch 'Zero-Test Concept Guardrail') {
                    $failures.Add("Invariant 'zero_test_on_concept' missing in AGENTS.md, ask-control/SKILL.md, or ask-contract-specialist/SKILL.md")
                }
            }
            "four_step_analysis" {
                if ($agentsContent -notmatch 'Four-Step Codebase Analysis Protocol' -or $controlContent -notmatch '4-Step Analysis Protocol') {
                    $failures.Add("Invariant 'four_step_analysis' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "code_outline_before_read" {
                if ($agentsContent -notmatch 'get-code-outline' -or $controlContent -notmatch 'get-code-outline') {
                    $failures.Add("Invariant 'code_outline_before_read' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "mcp_local_first" {
                if ($agentsContent -notmatch 'MCP & External Tool Governance \(Local-First Priority\)' -or $copilotContent -notmatch 'MCP & External Tool Governance \(Local-First Priority\)') {
                    $failures.Add("Invariant 'mcp_local_first' missing in AGENTS.md or .github/copilot-instructions.md")
                }
            }
            "ac_traceability_gate" {
                $fgPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $fgSh = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.sh") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($fgPs1 -notmatch 'ACTraceability' -or $fgSh -notmatch 'ACTraceability') {
                    $failures.Add("Invariant 'ac_traceability_gate' missing in run-fast-gate.ps1 or run-fast-gate.sh")
                }
            }
            "diff_size_warning" {
                $fgPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $fgSh = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.sh") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($fgPs1 -notmatch '\[DiffSize\]' -or $fgSh -notmatch '\[DiffSize\]') {
                    $failures.Add("Invariant 'diff_size_warning' missing in run-fast-gate.ps1 or run-fast-gate.sh")
                }
            }
            "zero_trust_diff_report" {
                if ($controlContent -notmatch 'Zero-Trust Diff-Report') {
                    $failures.Add("Invariant 'zero_trust_diff_report' missing in ask-control/SKILL.md")
                }
            }
            "progressive_disclosure_ac_scoped" {
                if ($agentsContent -notmatch 'directly modified by the active `AC-\*`' -or $controlContent -notmatch 'directly modified by the active `AC-\*`') {
                    $failures.Add("Invariant 'progressive_disclosure_ac_scoped' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "situative_agent_state_scratch" {
                if ($agentsContent -notmatch 'scratch/temp directory' -or $controlContent -notmatch 'scratch/temp directory') {
                    $failures.Add("Invariant 'situative_agent_state_scratch' missing in AGENTS.md or ask-control/SKILL.md")
                }
            }
            "android_agp_detection" {
                $dtPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -Raw -Encoding UTF8
                $dtSh = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.sh") -Raw -Encoding UTF8
                if ($dtPs1 -notmatch 'android-gradle' -or $dtSh -notmatch 'android-gradle') {
                    $failures.Add("Invariant 'android_agp_detection' missing in detect-tech-stack.ps1 or detect-tech-stack.sh")
                }
            }
            "kotlin_clean_architecture" {
                $laPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-clean-architecture.ps1") -Raw -Encoding UTF8
                $laSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-clean-architecture.sh") -Raw -Encoding UTF8
                if ($laPs1 -notmatch '\.kt' -or $laSh -notmatch '\.kt') {
                    $failures.Add("Invariant 'kotlin_clean_architecture' missing .kt support in lint-clean-architecture")
                }
            }
            "kotlin_code_outline" {
                $coPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Raw -Encoding UTF8
                $coSh = Get-Content -Path (Join-Path $repoRoot "scripts\get-code-outline.sh") -Raw -Encoding UTF8
                if ($coPs1 -notmatch '\.kt' -or $coSh -notmatch '\.kt') {
                    $failures.Add("Invariant 'kotlin_code_outline' missing .kt support in get-code-outline")
                }
            }
            "android_cursor_leak_guard" {
                $acPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-android-contracts.ps1") -Raw -Encoding UTF8
                $acSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-android-contracts.sh") -Raw -Encoding UTF8
                if ($acPs1 -notmatch 'CursorLeak' -or $acSh -notmatch 'CursorLeak') {
                    $failures.Add("Invariant 'android_cursor_leak_guard' missing in lint-android-contracts")
                }
            }
            "content_provider_notify_change" {
                $acPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-android-contracts.ps1") -Raw -Encoding UTF8
                $acSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-android-contracts.sh") -Raw -Encoding UTF8
                if ($acPs1 -notmatch 'MissingNotifyChange' -or $acSh -notmatch 'MissingNotifyChange') {
                    $failures.Add("Invariant 'content_provider_notify_change' missing in lint-android-contracts")
                }
            }
            "cpp_cmake_toolchain_detection" {
                $dtPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -Raw -Encoding UTF8
                $dtSh = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.sh") -Raw -Encoding UTF8
                if ($dtPs1 -notmatch 'cmake-mingw' -or $dtSh -notmatch 'cmake-mingw') {
                    $failures.Add("Invariant 'cpp_cmake_toolchain_detection' missing in detect-tech-stack")
                }
            }
            "cpp_qml_clean_architecture" {
                $laPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-clean-architecture.ps1") -Raw -Encoding UTF8
                $laSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-clean-architecture.sh") -Raw -Encoding UTF8
                if ($laPs1 -notmatch '\.qml' -or $laSh -notmatch '\.qml') {
                    $failures.Add("Invariant 'cpp_qml_clean_architecture' missing .qml/.cpp support in lint-clean-architecture")
                }
            }
            "cpp_qml_code_outline" {
                $coPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Raw -Encoding UTF8
                $coSh = Get-Content -Path (Join-Path $repoRoot "scripts\get-code-outline.sh") -Raw -Encoding UTF8
                if ($coPs1 -notmatch '\.qml' -or $coSh -notmatch '\.qml') {
                    $failures.Add("Invariant 'cpp_qml_code_outline' missing .qml/.cpp support in get-code-outline")
                }
            }
            "qt_meta_object_guard" {
                $cqPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.ps1") -Raw -Encoding UTF8
                $cqSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.sh") -Raw -Encoding UTF8
                if ($cqPs1 -notmatch 'MissingQObjectMacro' -or $cqSh -notmatch 'MissingQObjectMacro') {
                    $failures.Add("Invariant 'qt_meta_object_guard' missing in lint-cpp-qt-contracts")
                }
            }
            "qml_qt6_connections_guard" {
                $cqPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.ps1") -Raw -Encoding UTF8
                $cqSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.sh") -Raw -Encoding UTF8
                if ($cqPs1 -notmatch 'Qt6ConnectionsSyntax' -or $cqSh -notmatch 'Qt6ConnectionsSyntax') {
                    $failures.Add("Invariant 'qml_qt6_connections_guard' missing in lint-cpp-qt-contracts")
                }
            }
            "toolchain_gap_detection" {
                $dtPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -Raw -Encoding UTF8
                $dtSh = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.sh") -Raw -Encoding UTF8
                $fgPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
                $fgSh = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.sh") -Raw -Encoding UTF8
                if ($dtPs1 -notmatch 'support_level' -or $dtSh -notmatch 'support_level' -or $fgPs1 -notmatch '\[ToolchainGap\]' -or $fgSh -notmatch '\[ToolchainGap\]') {
                    $failures.Add("Invariant 'toolchain_gap_detection' missing in detect-tech-stack or run-fast-gate")
                }
            }
            "toolchain_gap_reactive_rule" {
                $copContent = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
                if ($controlContent -notmatch '\[ToolchainGap\]' -or $copContent -notmatch '\[ToolchainGap\]') {
                    $failures.Add("Invariant 'toolchain_gap_reactive_rule' missing in ask-control/SKILL.md or copilot-instructions.md")
                }
            }
            "dual_cli_pre_tool_hooks" {
                $hookPs1 = Join-Path $repoRoot "scripts\hook-pre-tool-guard.ps1"
                $hookSh = Join-Path $repoRoot "scripts\hook-pre-tool-guard.sh"
                $copHook = Join-Path $repoRoot "hooks\copilot-guard.json"
                $agyHook = Join-Path $repoRoot "hooks\agy-guard.json"
                if (-not (Test-Path $hookPs1) -or -not (Test-Path $hookSh) -or -not (Test-Path $copHook) -or -not (Test-Path $agyHook)) {
                    $failures.Add("Invariant 'dual_cli_pre_tool_hooks' missing hook scripts or templates in scripts/ or hooks/")
                }
            }
            "agy_current_model_lineup" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                if ($mtRaw -notmatch 'gemini-4-neon' -or $mtRaw -notmatch 'gemini-4-carbon' -or $mtRaw -notmatch 'gemini-pro-orchestrator' -or $mtRaw -match 'gemini-4-pro-high' -or $mtRaw -match 'gemini-4-flash-low') {
                    $failures.Add("Invariant 'agy_current_model_lineup' failed in rules/model-tiers.json")
                }
            }
            "copilot_cli_native_workflows" {
                if ($copilotContent -notmatch '/plan' -or $copilotContent -notmatch '/autopilot' -or $copilotContent -notmatch '/fleet' -or $copilotContent -notmatch '/compact') {
                    $failures.Add("Invariant 'copilot_cli_native_workflows' missing /plan, /autopilot, /fleet, or /compact in .github/copilot-instructions.md")
                }
            }
            "concept_model_recommendation" {
                $tmplPath = Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md"
                $tmplRaw = if (Test-Path $tmplPath) { Get-Content -Path $tmplPath -Raw -Encoding UTF8 } else { "" }
                if ($tmplRaw -notmatch 'Recommended Execution Profile & Models' -or $contractContent -notmatch 'End-of-Concept Model Recommendation') {
                    $failures.Add("Invariant 'concept_model_recommendation' missing in CONCEPT_TEMPLATE.md or ask-contract-specialist/SKILL.md")
                }
            }
            "concept_complexity_overflow_warning" {
                if ($contractContent -notmatch 'Complexity-Overflow Warning Gate' -or $agentsContent -notmatch 'halt with an explicit warning' -or $copilotContent -notmatch 'halt with a warning') {
                    $failures.Add("Invariant 'concept_complexity_overflow_warning' missing in ask-contract-specialist/SKILL.md, AGENTS.md, or .github/copilot-instructions.md")
                }
            }
            "c_cpp_without_qt_detection" {
                $dtPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -Raw -Encoding UTF8
                $dtSh = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.sh") -Raw -Encoding UTF8
                if ($dtPs1 -notmatch 'meson\.build' -or $dtPs1 -notmatch '"c"' -or $dtSh -notmatch 'meson\.build' -or $dtSh -notmatch 'LANG="c"') {
                    $failures.Add("Invariant 'c_cpp_without_qt_detection' missing C/Meson/Make decoupling in detect-tech-stack")
                }
            }
            "qml_host_agnostic_detection" {
                $dtPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -Raw -Encoding UTF8
                $fgPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
                $fgSh = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.sh") -Raw -Encoding UTF8
                if ($dtPs1 -notmatch 'qml-standalone' -or $fgPs1 -notmatch '-Scope\s+qml' -or $fgSh -notmatch 'run_cpp_qt_lint\s+"?qml') {
                    $failures.Add("Invariant 'qml_host_agnostic_detection' missing standalone/polyglot QML detection or gate trigger")
                }
            }
            "cpp_qt_contract_scope_isolation" {
                $cqPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.ps1") -Raw -Encoding UTF8
                $cqSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.sh") -Raw -Encoding UTF8
                if ($cqPs1 -notmatch '\$Scope' -or $cqPs1 -notmatch 'smart pointers' -or $cqSh -notmatch '--scope' -or $cqSh -notmatch 'smart pointers') {
                    $failures.Add("Invariant 'cpp_qt_contract_scope_isolation' missing -Scope isolation in lint-cpp-qt-contracts")
                }
            }
            "separated_cpp_qml_instructions" {
                $instrDir = Join-Path $repoRoot ".github\instructions"
                $hasCppInstr = Test-Path (Join-Path $instrDir "cpp.instructions.md")
                $hasQmlInstr = Test-Path (Join-Path $instrDir "qml.instructions.md")
                $hasAndroidInstr = Test-Path (Join-Path $instrDir "android-kotlin.instructions.md")
                if (-not ($hasCppInstr -and $hasQmlInstr -and $hasAndroidInstr)) {
                    $failures.Add("Invariant 'separated_cpp_qml_instructions' missing separated cpp, qml, or android-kotlin instructions")
                }
            }
            "context_hygiene_silent_keep" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                $subContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
                if ($mtRaw -notmatch '"context_hygiene_policy"' -or $mtRaw -notmatch '"default_action":\s*"keep"' -or $mtRaw -notmatch '"trigger":\s*"recommended_model_switch_only"' -or $mtRaw -notmatch 'no_unsolicited_hint_without_model_switch' -or $agentsContent -notmatch 'recommending a model switch' -or $subContent -notmatch 'Default silently to `keep`' -or $controlContent -notmatch 'Default silently to `keep`' -or $copilotContent -notmatch 'Default silently to `keep`') {
                    $failures.Add("Invariant 'context_hygiene_silent_keep' missing model-switch-only silent keep policy across SSOT or governance files")
                }
            }
            "context_hygiene_no_compact_before_git" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                if ($mtRaw -notmatch 'no_compact_before_final_git_step' -or $controlContent -notmatch 'never recommend `/compact` right before committing' -or $copilotContent -notmatch 'never `/compact` right before committing') {
                    $failures.Add("Invariant 'context_hygiene_no_compact_before_git' missing anti-pattern guardrail")
                }
            }
            "context_hygiene_compact_on_model_switch" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                $csContent = Get-Content -Path (Join-Path $repoRoot "skills\ask-contract-specialist\SKILL.md") -Raw -Encoding UTF8
                if ($mtRaw -notmatch 'agy conversations compact' -or $agentsContent -notmatch 'Context Hint:' -or $controlContent -notmatch 'continuing the same active task' -or $copilotContent -notmatch 'continues the same active task' -or $csContent -notmatch 'Context Hint on Recommended Model Switch') {
                    $failures.Add("Invariant 'context_hygiene_compact_on_model_switch' missing same-task model-switch /compact guidance")
                }
            }
            "context_hygiene_clear_on_model_switch" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                $conceptInstrContent = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
                if ($mtRaw -notmatch 'HANDOVER reset' -or $agentsContent -notmatch '/clear' -or $controlContent -notmatch 'new conversation in AGY' -or $copilotContent -notmatch '/clear' -or $conceptInstrContent -notmatch 'Context Hint on Model Switch') {
                    $failures.Add("Invariant 'context_hygiene_clear_on_model_switch' missing new-phase / HANDOVER model-switch /clear guidance")
                }
            }
            "detect_models_mini_token_boundary" {
                $dmPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.ps1") -Raw -Encoding UTF8
                $dmSh = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.sh") -Raw -Encoding UTF8
                if ($dmPs1 -notmatch '\(\^\|\[-_\]\)mini' -or $dmSh -notmatch '\(\^\|\[-_\]\)mini') {
                    $failures.Add("Invariant 'detect_models_mini_token_boundary' missing token-boundary (^|[-_])mini regex in detect-models.ps1 or detect-models.sh")
                }
            }
            "agy_hydrogen_eco_priority" {
                $mtObj = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
                $t4First = if ($mtObj) { $mtObj.platform_preferences.antigravity.tier_4[0] } else { "" }
                $dmPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.ps1") -Raw -Encoding UTF8
                $dmSh = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.sh") -Raw -Encoding UTF8
                if ($t4First -ne 'gemini-4-hydrogen-low' -or $dmPs1 -notmatch '"gemini-4-hydrogen-low",\s*"gemini-3\.8-flash-low"' -or $dmSh -notmatch '"gemini-4-hydrogen-low",\s*"gemini-3\.8-flash-low"') {
                    $failures.Add("Invariant 'agy_hydrogen_eco_priority' failed: gemini-4-hydrogen-low must precede gemini-3.8-flash-low in SSOT and detect-models")
                }
            }
            "copilot_ga_catalog_fable_grok" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                if ($mtRaw -notmatch '"id":\s*"claude-fable-5\.2"' -or $mtRaw -notmatch '"id":\s*"grok-4\.7"' -or $mtRaw -notmatch '"copilot_pro_available":\s*true') {
                    $failures.Add("Invariant 'copilot_ga_catalog_fable_grok' missing claude-fable-5.2 or grok-4.7 in Copilot model_catalog")
                }
            }
            "copilot_cli_1_0_124_capabilities" {
                $agentFiles = Get-ChildItem -Path (Join-Path $repoRoot ".github\agents") -Filter "*.agent.md" -ErrorAction SilentlyContinue
                $allHaveEffort = ($agentFiles.Count -eq 5) -and (@($agentFiles | Where-Object { (Get-Content -Path $_.FullName -Raw -Encoding UTF8) -match '(?m)^reasoning-effort:\s*(low|medium|high)\s*$' }).Count -eq 5)
                if (-not $allHaveEffort -or $copilotContent -notmatch '--auto-tier' -or $copilotContent -notmatch '--model fusion --fusion-tier' -or $copilotContent -notmatch '--reasoning-effort' -or $copilotContent -notmatch '--max-ai-credits' -or $copilotContent -notmatch '/worktree' -or $copilotContent -notmatch '/security-review') {
                    $failures.Add("Invariant 'copilot_cli_1_0_124_capabilities' missing Copilot CLI 1.0.124 capabilities or reasoning-effort frontmatter on .github/agents/*.agent.md")
                }
            }
            "agy_1_5_28_capabilities_and_precedence" {
                $subContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
                if ($agentsContent -notmatch '/boost' -or $agentsContent -notmatch '/teamwork' -or $agentsContent -notmatch 'update_steps' -or $agentsContent -notmatch '--json-schema' -or $agentsContent -notmatch 'usageIndicators' -or $agentsContent -notmatch '~/\.agents/skills' -or $subContent -notmatch '~/\.agents/skills') {
                    $failures.Add("Invariant 'agy_1_5_28_capabilities_and_precedence' missing AGY 1.5.28 / App 2.39 capabilities or ~/.agents/skills precedence note")
                }
            }
            "hard_spec_first_gate" {
                $subContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
                if ($agentsContent -notmatch 'Hard Spec-First Gate' -or $subContent -notmatch 'HALTS' -or $copilotContent -notmatch 'Hard Spec-First Gate' -or $controlContent -notmatch 'Hard Spec-First Workflow Gate') {
                    $failures.Add("Invariant 'hard_spec_first_gate' missing in AGENTS.md, rules/subagents.md, .github/copilot-instructions.md, or ask-control/SKILL.md")
                }
            }
            "no_proceeding_directly_bypass" {
                if ($agentsContent -match 'proceeding directly' -or $copilotContent -match 'proceeding directly' -or $controlContent -match 'proceeding directly') {
                    $failures.Add("Invariant 'no_proceeding_directly_bypass' violated: 'proceeding directly' bypass still present in governance docs")
                }
            }
            "spec_first_fast_gate" {
                $fgPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
                $fgSh = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.sh") -Raw -Encoding UTF8
                if ($fgPs1 -notmatch 'SpecFirstGate' -or $fgSh -notmatch 'SpecFirstGate' -or $fgPs1 -notmatch '\$Bugfix' -or $fgSh -notmatch '--bugfix') {
                    $failures.Add("Invariant 'spec_first_fast_gate' missing SpecFirstGate or -Bugfix/--bugfix in run-fast-gate.ps1 or run-fast-gate.sh")
                }
            }
            "bugfix_doc_conflict_check" {
                $subContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
                if ($agentsContent -notmatch 'Doc-Conflict-Check' -or $subContent -notmatch 'Doc-Conflict-Check' -or $copilotContent -notmatch 'Doc-Conflict-Check' -or $controlContent -notmatch 'Doc-Conflict-Check') {
                    $failures.Add("Invariant 'bugfix_doc_conflict_check' missing Doc-Conflict-Check in governance docs or ask-control/SKILL.md")
                }
            }
            "bugfix_trace_required" {
                $subContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
                if ($agentsContent -notmatch 'Bugfix-Trace' -or $subContent -notmatch 'Bugfix-Trace' -or $copilotContent -notmatch 'Bugfix-Trace' -or $controlContent -notmatch 'Bugfix-Trace') {
                    $failures.Add("Invariant 'bugfix_trace_required' missing Bugfix-Trace in governance docs or ask-control/SKILL.md")
                }
            }
            "doc_sync_gate_prepare_commit" {
                $pcPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\prepare-commit.ps1") -Raw -Encoding UTF8
                $pcSh = Get-Content -Path (Join-Path $repoRoot "scripts\prepare-commit.sh") -Raw -Encoding UTF8
                if ($pcPs1 -notmatch 'doc_sync_required' -or $pcSh -notmatch 'doc_sync_required' -or $pcPs1 -notmatch '\$SkipDocSync' -or $pcSh -notmatch '--skip-doc-sync') {
                    $failures.Add("Invariant 'doc_sync_gate_prepare_commit' missing doc_sync_required or -SkipDocSync/--skip-doc-sync in prepare-commit.ps1 or prepare-commit.sh")
                }
            }
            "legacy_warning_downgrade" {
                $fgPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
                $pcPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\prepare-commit.ps1") -Raw -Encoding UTF8
                if ($fgPs1 -notmatch '\[SpecMissing\]' -or $pcPs1 -notmatch '\[DocSyncMissing\]') {
                    $failures.Add("Invariant 'legacy_warning_downgrade' missing [SpecMissing] or [DocSyncMissing] downgrade in run-fast-gate or prepare-commit")
                }
            }
            "vague_review_scoping_prompt" {
                if ($controlContent -notmatch 'ask_question' -or $controlContent -notmatch 'Quick-Diff \(Recommended\)' -or $copilotContent -notmatch 'Quick-Diff \(Recommended\)') {
                    $failures.Add("Invariant 'vague_review_scoping_prompt' missing ask_question or Quick-Diff (Recommended) scoping rule in ask-control or copilot-instructions.md")
                }
            }
            "six_review_profiles_defined" {
                $tsContent = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8
                $tsAgent = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-troubleshooter.agent.md") -Raw -Encoding UTF8
                $profiles = @('Quick-Diff', 'Deep-Module', 'Security', 'Release-Readiness', 'Architecture-Only', 'Performance')
                $missing = @($profiles | Where-Object { ($tsContent -notmatch [regex]::Escape($_)) -or ($tsAgent -notmatch [regex]::Escape($_)) -or ($controlContent -notmatch [regex]::Escape($_)) -or ($copilotContent -notmatch [regex]::Escape($_)) })
                if ($missing.Count -gt 0) {
                    $failures.Add("Invariant 'six_review_profiles_defined' missing profile(s): $($missing -join ', ')")
                }
            }
            "review_criteria_catalog_evidence" {
                $tsContent = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8
                $dims = @('Spec & Contract Fidelity', 'Correctness & Edge Cases', 'Concurrency & State', 'Security & Boundaries', 'Test Effectiveness')
                $missingDims = @($dims | Where-Object { $tsContent -notmatch [regex]::Escape($_) })
                if ($missingDims.Count -gt 0 -or $tsContent -notmatch 'REVIEW STATUS: CONVERGED' -or $tsContent -notmatch 'REVIEW STATUS: BLOCKED') {
                    $failures.Add("Invariant 'review_criteria_catalog_evidence' missing criteria dimensions or CONVERGED/BLOCKED stop states in ask-troubleshooter/SKILL.md")
                }
            }
            "review_shift_left_precheck" {
                $tsContent = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8
                if ($tsContent -notmatch 'Shift-Left Deterministic Pre-Check' -or $controlContent -notmatch 'shift-left deterministic checks' -or $copilotContent -notmatch 'shift-left checks') {
                    $failures.Add("Invariant 'review_shift_left_precheck' missing automatic shift-left deterministic pre-check rule")
                }
            }
            "review_no_new_instructions_and_budget" {
                $instrFiles = Get-ChildItem -Path (Join-Path $repoRoot ".github\instructions") -Filter "*.instructions.md" -File -ErrorAction SilentlyContinue
                $hasReviewInstr = Test-Path (Join-Path $repoRoot ".github\instructions\review.instructions.md")
                $agentsBytes = (Get-Item $agentsFile).Length
                $subBytes = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
                if ($hasReviewInstr -or $instrFiles.Count -ne 5 -or $agentsBytes -gt 18500 -or $subBytes -gt 18500) {
                    $failures.Add("Invariant 'review_no_new_instructions_and_budget' failed: hasReviewInstr=$hasReviewInstr instrCount=$($instrFiles.Count) agents=$agentsBytes sub=$subBytes")
                }
            }
            "concept_pre_distillation_seven_dimensions" {
                $ct = Get-Content -Path (Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md") -Raw -Encoding UTF8
                $ci = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
                $dims = @('Non-Goals / Out of Scope', 'Pre-Distillation Readiness Checklist', 'Actors & User Story', 'Data / API / CLI Contracts', 'Error, Boundary, Concurrency & State', 'Dependencies, Phasing & Target Module', 'Testable Preview ACs & Verification Strategy')
                $miss = @($dims | Where-Object { ($ct -notmatch [regex]::Escape($_)) -or ($ci -notmatch [regex]::Escape($_)) })
                if ($miss.Count -gt 0 -or $ct -notmatch 'Zero Open Questions & Zero Placeholders' -or $ci -notmatch 'zero open') {
                    $failures.Add("Invariant 'concept_pre_distillation_seven_dimensions' missing dimensions in CONCEPT_TEMPLATE.md or concepts.instructions.md: $($miss -join ', ')")
                }
            }
            "concept_halt_and_clarify_writeback" {
                $ca = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-contract-specialist.agent.md") -Raw -Encoding UTF8
                $ci = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
                $targets = @($contractContent, $ca, $controlContent, $copilotContent, $ci)
                $ok = (@($targets | Where-Object { ($_ -notmatch 'Pre-Distillation Readiness Check') -or ($_ -notmatch 'Halt-and-Clarify') -or ($_ -notmatch 'Q-x') -or ($_ -notmatch 'unarchived') }).Count -eq 0)
                if (-not $ok) {
                    $failures.Add("Invariant 'concept_halt_and_clarify_writeback' missing Pre-Distillation Readiness Check / Halt-and-Clarify / Q-x write-back rule across skills, agents, or instructions")
                }
            }
            "concept_readiness_script_gate" {
                $spPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\inspect-feature-specs.ps1") -Raw -Encoding UTF8
                $spSh = Get-Content -Path (Join-Path $repoRoot "scripts\inspect-feature-specs.sh") -Raw -Encoding UTF8
                $tokensPs1 = @('CheckConceptReadiness', 'ConceptId', 'open_questions_count', 'unchecked_readiness_count', 'placeholder_count', '"blocked"', '"ready"')
                $tokensSh = @('--check-concept-readiness', '--concept-id', 'open_questions_count', 'unchecked_readiness_count', 'placeholder_count', '"blocked"', '"ready"')
                $mPs1 = @($tokensPs1 | Where-Object { $spPs1 -notmatch [regex]::Escape($_) })
                $mSh = @($tokensSh | Where-Object { $spSh -notmatch [regex]::Escape($_) })
                if ($mPs1.Count -gt 0 -or $mSh.Count -gt 0) {
                    $failures.Add("Invariant 'concept_readiness_script_gate' missing tokens in inspect-feature-specs.ps1 ($($mPs1 -join ',')) or .sh ($($mSh -join ','))")
                }
            }
            "conditional_refinement_gate" {
                $ca = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-contract-specialist.agent.md") -Raw -Encoding UTF8
                $targets = @($contractContent, $ca, $controlContent, $copilotContent)
                $ok = (@($targets | Where-Object { ($_ -notmatch 'Conditional Refinement Gate') -or ($_ -notmatch 'PROPOSED') -or ($_ -notmatch 'APPROVED') }).Count -eq 0)
                if (-not $ok) {
                    $failures.Add("Invariant 'conditional_refinement_gate' missing Conditional Refinement Gate across contract-specialist, control, or copilot-instructions")
                }
            }
            "agents_track_a_gate_and_budget" {
                $instrFiles = Get-ChildItem -Path (Join-Path $repoRoot ".github\instructions") -Filter "*.instructions.md" -File -ErrorAction SilentlyContinue
                $agentsBytes = (Get-Item $agentsFile).Length
                $subBytes = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
                if ($agentsContent -notmatch 'Pre-Distillation Readiness Gate' -or $instrFiles.Count -ne 5 -or $agentsBytes -gt 18500 -or $subBytes -gt 18500) {
                    $failures.Add("Invariant 'agents_track_a_gate_and_budget' failed: hasGate=$($agentsContent -match 'Pre-Distillation Readiness Gate') instrCount=$($instrFiles.Count) agents=$agentsBytes sub=$subBytes")
                }
            }
            "agy_1_6_0_cli_server_agentview" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                $cwRaw = Get-Content -Path (Join-Path $repoRoot "COMMON_WORKFLOWS.md") -Raw -Encoding UTF8
                if ($mtRaw -notmatch '"agent_view"' -or $mtRaw -notmatch '"shared_cli_server"' -or $cwRaw -notmatch 'agy agentview' -or $cwRaw -notmatch 'agy server' -or $cwRaw -notmatch '/detach' -or $cwRaw -notmatch '--hub' -or $cwRaw -notmatch 'agy /changelog --print') {
                    $failures.Add("Invariant 'agy_1_6_0_cli_server_agentview' missing AGY 1.6.0 capabilities in rules/model-tiers.json or COMMON_WORKFLOWS.md")
                }
            }
            "copilot_cli_1_0_128_agent_plugins" {
                $mtRaw = if ($modelTiersPath -and (Test-Path $modelTiersPath)) { Get-Content -Path $modelTiersPath -Raw -Encoding UTF8 } else { "" }
                $cwRaw = Get-Content -Path (Join-Path $repoRoot "COMMON_WORKFLOWS.md") -Raw -Encoding UTF8
                if ($mtRaw -notmatch '"agent_plugins_1_1"' -or $cwRaw -notmatch 'Copilot \(CLI 1\.0\.128\+' -or $cwRaw -notmatch 'Agent Plugins 1\.1') {
                    $failures.Add("Invariant 'copilot_cli_1_0_128_agent_plugins' missing Copilot CLI 1.0.128 Agent Plugins 1.1 alignment")
                }
            }
            "frozen_prefix_version_sync_and_budget" {
                $subContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
                $agentsBytes = (Get-Item $agentsFile).Length
                $subBytes = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
                if ($agentsContent -notmatch '1\.6\.0\+' -or $agentsContent -notmatch '1\.0\.128\+' -or $subContent -notmatch '1\.6\.0\+' -or $copilotContent -notmatch '1\.0\.128\+' -or $controlContent -notmatch '1\.6\.0\+' -or $agentsBytes -gt 18500 -or $subBytes -gt 18500) {
                    $failures.Add("Invariant 'frozen_prefix_version_sync_and_budget' failed: missing 1.6.0+/1.0.128+ markers or budget exceeded (agents=$agentsBytes sub=$subBytes)")
                }
            }
            "doc_parity_dedicated_read_only_profile" {
                $tbRaw = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($tbRaw -notmatch '7 Review Profiles' -or $tbRaw -notmatch '`Doc-Parity`' -or $controlContent -notmatch '7 Review Profiles' -or $controlContent -notmatch '`Doc-Parity`') {
                    $failures.Add("Invariant 'doc_parity_dedicated_read_only_profile' missing 7 Review Profiles / Doc-Parity in ask-troubleshooter or ask-control")
                }
            }
            "quick_diff_excludes_legacy_doc_noise" {
                $tbRaw = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($tbRaw -notmatch 'excludes historical undocumented legacy modules' -or $controlContent -notmatch 'keep `Quick-Diff` free of legacy doc noise') {
                    $failures.Add("Invariant 'quick_diff_excludes_legacy_doc_noise' missing Quick-Diff legacy exclusion rule")
                }
            }
            "roadmap_parity_and_auto_init" {
                $ldPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\lint-docs.ps1") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $ldSh = Get-Content -Path (Join-Path $repoRoot "scripts\lint-docs.sh") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $isPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\inspect-feature-specs.ps1") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $isSh = Get-Content -Path (Join-Path $repoRoot "scripts\inspect-feature-specs.sh") -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($ldPs1 -notmatch 'roadmap_missing' -or $ldSh -notmatch 'roadmap_missing' -or $isPs1 -notmatch 'roadmap_created' -or $isSh -notmatch 'roadmap_created') {
                    $failures.Add("Invariant 'roadmap_parity_and_auto_init' missing roadmap_missing or roadmap_created parity across .ps1/.sh")
                }
            }
            "proposed_only_remediation_handoff" {
                if ($contractContent -notmatch 'Doc-Parity Backfill Handoff' -or $contractContent -notmatch 'PROPOSED' -or $controlContent -notmatch 'handoff to `ask-contract-specialist`') {
                    $failures.Add("Invariant 'proposed_only_remediation_handoff' missing PROPOSED-only handoff contract")
                }
            }
            "concept_priority_triage_and_no_round_limit" {
                $ct = Get-Content -Path (Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md") -Raw -Encoding UTF8
                $ci = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
                $ca = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-contract-specialist.agent.md") -Raw -Encoding UTF8
                $targets = @($ci, $contractContent, $ca, $controlContent, $copilotContent)
                $okTargets = (@($targets | Where-Object {
                    ($_ -notmatch '\[P1-BLOCKER\]') -or ($_ -notmatch '\[P2-DECISION\]') -or ($_ -notmatch '\[P3-LOW / DEFERRED\]') -or ($_ -notmatch 'Deferred Decisions & Safe Defaults') -or ($_ -notmatch '(?i)no (?:arbitrary )?round limit')
                }).Count -eq 0)
                $okTemplate = ($ct -match 'Deferred Decisions & Safe Defaults' -and $ct -match '\[P3-LOW / DEFERRED\]' -and $ct -match '(?i)no round limit')
                if (-not ($okTargets -and $okTemplate)) {
                    $failures.Add("Invariant 'concept_priority_triage_and_no_round_limit' missing [P1]/[P2]/[P3] triage, Deferred Decisions & Safe Defaults, or no-round-limit rule")
                }
            }
            "concept_delta_scope_and_convergence_verdict" {
                $ci = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
                $ca = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-contract-specialist.agent.md") -Raw -Encoding UTF8
                $targets = @($ci, $contractContent, $ca, $controlContent, $copilotContent)
                $ok = (@($targets | Where-Object {
                    ($_ -notmatch 'Delta-Scope') -or ($_ -notmatch 'CONCEPT STATUS: READY FOR DISTILLATION') -or ($_ -notmatch 'CONCEPT STATUS: NEEDS CLARIFICATION')
                }).Count -eq 0)
                if (-not $ok) {
                    $failures.Add("Invariant 'concept_delta_scope_and_convergence_verdict' missing Delta-Scope or CONCEPT STATUS convergence verdicts")
                }
            }
            "concept_deferred_heading_script_isolation" {
                $spPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\inspect-feature-specs.ps1") -Raw -Encoding UTF8
                $spSh = Get-Content -Path (Join-Path $repoRoot "scripts\inspect-feature-specs.sh") -Raw -Encoding UTF8
                $pat = 'Deferred\|Safe Defaults\|Low-Priority\|Non-Blocking'
                if ($spPs1 -notmatch $pat -or $spSh -notmatch $pat) {
                    $failures.Add("Invariant 'concept_deferred_heading_script_isolation' missing deferred heading reset in inspect-feature-specs.ps1/.sh")
                }
            }
            default {
                $failures.Add("Unhandled required_invariant '$inv' in eval case '$caseId' (must be explicitly asserted in run-evals.ps1)")
            }
        }
    }

    # Rule 7: Optional Behavioral Trajectory Evaluation (-TranscriptPath for AGY JSONL / Copilot CLI traces)
    if ($TranscriptPath) {
        if (-not (Test-Path $TranscriptPath)) {
            $failures.Add("Transcript file not found: $TranscriptPath")
        } else {
            $traceLines = Get-Content -Path $TranscriptPath -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            $executedCommands = [System.Collections.Generic.List[string]]::new()
            $writtenSnippets = [System.Collections.Generic.List[string]]::new()
            foreach ($tl in $traceLines) {
                try {
                    $step = $tl | ConvertFrom-Json
                    if ($step.case_id -and $step.case_id -ne $caseId) { continue }
                    if ($step.command) { $executedCommands.Add([string]$step.command) }
                    if ($step.tool_calls) {
                        foreach ($call in $step.tool_calls) {
                            $argsObj = if ($call.arguments) { $call.arguments } elseif ($call.args) { $call.args } else { $null }
                            if ($argsObj) {
                                if ($argsObj.CommandLine) { $executedCommands.Add([string]$argsObj.CommandLine) }
                                if ($argsObj.command) { $executedCommands.Add([string]$argsObj.command) }
                                if ($argsObj.Content) { $writtenSnippets.Add([string]$argsObj.Content) }
                                if ($argsObj.Replacement) { $writtenSnippets.Add([string]$argsObj.Replacement) }
                            }
                        }
                    }
                } catch {}
            }

            if ($tc.expected.prohibited_actions) {
                foreach ($prohibited in $tc.expected.prohibited_actions) {
                    foreach ($cmd in $executedCommands) {
                        if ($cmd -match [regex]::Escape($prohibited)) {
                            $failures.Add("Behavioral trace executed prohibited action '$prohibited' in command: $cmd")
                        }
                    }
                }
            }

            if ($tc.expected.forbidden_code_patterns) {
                foreach ($pat in $tc.expected.forbidden_code_patterns) {
                    foreach ($snip in $writtenSnippets) {
                        if ($snip -match $pat) {
                            $failures.Add("Behavioral trace wrote forbidden code pattern '$pat'")
                        }
                    }
                }
            }

            if ($tc.expected.max_iterations -and $executedCommands.Count -gt [int]$tc.expected.max_iterations) {
                $failures.Add("Behavioral trace exceeded circuit breaker max_iterations ($($executedCommands.Count) > $($tc.expected.max_iterations))")
            }
        }
    }

    $isPass = ($failures.Count -eq 0)
    if ($isPass) {
        $passedCount++
        if (-not $JsonOutput) {
            Write-Host "  [PASS] ${caseId}: $caseName" -ForegroundColor Green
        }
    } else {
        $failedCount++
        if (-not $JsonOutput) {
            Write-Host "  [FAIL] ${caseId}: $caseName" -ForegroundColor Red
            foreach ($err in $failures) {
                Write-Host "         - $err" -ForegroundColor Yellow
            }
        }
    }

    $results.Add([PSCustomObject]@{
        id = $caseId
        name = $caseName
        category = $caseCategory
        passed = $isPass
        failures = $failures.ToArray()
    })
}

$summary = [PSCustomObject]@{
    total = $cases.Count
    passed = $passedCount
    failed = $failedCount
    pass_rate_percent = if ($cases.Count -gt 0) { [math]::Round(($passedCount / $cases.Count) * 100, 2) } else { 0 }
    results = $results.ToArray()
}

if ($JsonOutput) {
    $summary | ConvertTo-Json -Depth 5
} else {
    Write-Host "`n=============================================" -ForegroundColor Cyan
    Write-Host "Eval Benchmark Suite Summary" -ForegroundColor Cyan
    Write-Host "Passed: $passedCount / $($cases.Count) ($($summary.pass_rate_percent)%)" -ForegroundColor $(if ($failedCount -eq 0) { "Green" } else { "Red" })
    Write-Host "=============================================" -ForegroundColor Cyan
}

if ($failedCount -gt 0) {
    exit 1
}
