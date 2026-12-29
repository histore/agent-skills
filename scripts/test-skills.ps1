<#
.SYNOPSIS
    Automated validator and test suite for agent-skills repository.
.DESCRIPTION
    Validates skill integrity, YAML frontmatter, model tier mappings,
    detects ghost/orphan roles, and asserts LF line endings.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/test-skills.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "Running Agent Skills Test & Validation Suite" -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$skillsDir = Join-Path $repoRoot "skills"
$rulesDir = Join-Path $repoRoot "rules"
$modelTiersFile = Join-Path $rulesDir "model-tiers.json"

$currentPs = (Get-Process -Id $PID).Path
$psExe = if ($currentPs -match 'pwsh(\.exe)?$') {
    $currentPs
} elseif (Get-Command pwsh -ErrorAction SilentlyContinue) {
    $cmd = Get-Command pwsh
    if ($cmd.Source -notmatch '[\\/]WindowsApps[\\/]' -and ($cmd.Version -and $cmd.Version.Major -gt 0)) {
        $cmd.Source
    } else {
        $currentPs
    }
} else {
    $currentPs
}

$errors = [System.Collections.Generic.List[string]]::new()
$checksPassed = 0

# Helper function to record test results
function Assert-Condition {
    param(
        [bool]$Condition,
        [string]$SuccessMessage,
        [string]$FailureMessage
    )
    if ($Condition) {
        Write-Host "  [PASS] $SuccessMessage" -ForegroundColor Green
        $script:checksPassed++
    } else {
        Write-Host "  [FAIL] $FailureMessage" -ForegroundColor Red
        $script:errors.Add($FailureMessage)
    }
}

# 1. Validate rules/model-tiers.json exists and is valid JSON
Write-Host "`n1. Validating rules/model-tiers.json..." -ForegroundColor Yellow
$modelTiersExist = Test-Path $modelTiersFile
Assert-Condition $modelTiersExist "model-tiers.json exists" "model-tiers.json not found at $modelTiersFile"

$registeredRoles = @()
if ($modelTiersExist) {
    try {
        $rawJson = Get-Content -Path $modelTiersFile -Raw -Encoding UTF8
        $modelTiersData = $rawJson | ConvertFrom-Json
        Assert-Condition ($null -ne $modelTiersData.execution_modes) "model-tiers.json parsed successfully" "model-tiers.json has invalid structure"

        $tierDispatch = $modelTiersData.execution_modes.multi_agent.tier_dispatch
        $registeredRoles = @(
            $tierDispatch.tier_1_deep_reasoning.roles +
            $tierDispatch.tier_2_analytical.roles +
            $tierDispatch.tier_3_balanced.roles +
            $tierDispatch.tier_4_fast_deterministic.roles
        )
        Assert-Condition ($registeredRoles.Count -eq 6) "All 6 roles are registered in model-tiers.json (Found $($registeredRoles.Count))" "Expected 6 roles in model-tiers.json, but found $($registeredRoles.Count)"

        # Validate Cost-Efficiency Policy
        $hasCostEfficiency = ($null -ne $modelTiersData.cost_efficiency_policy -and $modelTiersData.cost_efficiency_policy.default_to_cost_efficient -eq $true)
        Assert-Condition $hasCostEfficiency "Cost-efficiency policy is defined and enforces cost-efficient defaults" "model-tiers.json lacks cost_efficiency_policy or default_to_cost_efficient is false"

        $hasProModelClassDefault = @($tierDispatch.PSObject.Properties | Where-Object { $_.Value.model_class -eq "pro" }).Count -gt 0
        Assert-Condition (-not $hasProModelClassDefault) "No tier dispatches to high-cost 'pro' model class by default" "Found tier dispatch configured with 'pro' as default model class"

        $hasReasoningCostRule = ($null -ne $modelTiersData.cost_efficiency_policy -and $modelTiersData.cost_efficiency_policy.high_reasoning_requires_cost_advantage -eq $true)
        Assert-Condition $hasReasoningCostRule "Cost-efficiency policy restricts high reasoning levels to when cost-efficient" "model-tiers.json lacks high_reasoning_requires_cost_advantage"

        $classesObj = $modelTiersData.cost_efficiency_policy.task_appraisal_and_model_classes.classes
        $copilotPrefs = $modelTiersData.platform_preferences.copilot
        $hasGpt6Family = ($classesObj.eco.models.copilot -match 'gpt-6' -and $classesObj.balanced.models.copilot -match 'gpt-6' -and $classesObj.premium.models.copilot -match 'gpt-6' -and ($copilotPrefs.tier_1 -join ',') -match 'gpt-6' -and ($copilotPrefs.tier_4 -join ',') -match 'gpt-6')
        Assert-Condition $hasGpt6Family "model-tiers.json maps the GPT-6 family across ECO, BALANCED, PREMIUM, and platform tiers" "model-tiers.json missing GPT-6 family coverage"
    } catch {
        Assert-Condition $false "model-tiers.json parses as valid JSON" "Failed to parse model-tiers.json: $_"
    }
}

# 2. Validate all 6 skills in skills/ directory
Write-Host "`n2. Validating skills directory structure and frontmatter..." -ForegroundColor Yellow
$skillDirs = Get-ChildItem -Path $skillsDir -Directory | Sort-Object Name
Assert-Condition ($skillDirs.Count -eq 6) "Exactly 6 skill directories found in skills/ (Found $($skillDirs.Count))" "Expected 6 skill directories, but found $($skillDirs.Count)"

foreach ($sDir in $skillDirs) {
    $skillMd = Join-Path $sDir.FullName "SKILL.md"
    $hasSkillMd = Test-Path $skillMd
    Assert-Condition $hasSkillMd "$($sDir.Name)/SKILL.md exists" "Missing SKILL.md in $($sDir.FullName)"

    if ($hasSkillMd) {
        $content = Get-Content -Path $skillMd -Raw -Encoding UTF8
        # Match YAML frontmatter
        if ($content -match '(?s)^---\r?\n(.*?)\r?\n---\r?\n') {
            $fm = $matches[1]
            $hasName = $fm -match 'name:\s*([^\r\n]+)'
            $nameVal = if ($hasName) { $matches[1].Trim() } else { "" }
            $hasDesc = $fm -match 'description:\s*([^\r\n]+)'

            Assert-Condition ($hasName -and $nameVal -eq $sDir.Name) "$($sDir.Name) frontmatter 'name: $($sDir.Name)' is valid" "$($sDir.Name) frontmatter name mismatch: expected '$($sDir.Name)', got '$nameVal'"
            Assert-Condition $hasDesc "$($sDir.Name) frontmatter has non-empty 'description'" "$($sDir.Name) missing description in frontmatter"
        } else {
            Assert-Condition $false "$($sDir.Name) has valid YAML frontmatter" "$($sDir.Name) SKILL.md lacks YAML frontmatter delimiters (---)"
        }
    }
}

# 3. Check for Ghost / Orphan Roles & Dynamic SSOT Cross-File Synchronization across all markdown files
Write-Host "`n3. Checking for ghost / orphan roles and SSOT synchronization in markdown documentation..." -ForegroundColor Yellow
$ghostRolePatterns = @(
    "TerminalEngineSpecialist",
    "Tiebreaker",
    "RequirementEngineer",
    "CodeReviewer",
    "SecurityAuditor",
    "DevOpsEngineer",
    "LocalizationSpecialist",
    "DatabaseSpecialist",
    "ApiContractSpecialist",
    "PerformanceOptimizer",
    "RefactoringSpecialist",
    "DocumentationSpecialist",
    "ArchitectureSync",
    "UIDesigner",
    "CodeExplainer",
    "PRManager"
)

$validSkillNames = @($skillDirs | ForEach-Object { $_.Name }) + @("ask-skills")
$markdownFiles = Get-ChildItem -Path $repoRoot -Recurse -File -Filter "*.md" | Where-Object { $_.FullName -notmatch '\\\.git\\' }
$ghostMatchesFound = [System.Collections.Generic.List[string]]::new()
$orphanSkillRefs = [System.Collections.Generic.List[string]]::new()

foreach ($file in $markdownFiles) {
    $lines = Get-Content -Path $file.FullName -Raw -Encoding UTF8
    $relFile = $file.FullName.Replace($repoRoot + "\", "")
    foreach ($pattern in $ghostRolePatterns) {
        if ($lines -match "\b$pattern\b") {
            $ghostMatchesFound.Add("$relFile ($pattern)")
        }
    }
    $askRefs = [regex]::Matches($lines, '\bask-[a-z0-9-]+\b') | ForEach-Object { $_.Value } | Select-Object -Unique
    foreach ($ref in $askRefs) {
        if ($ref -notin $validSkillNames) {
            $orphanSkillRefs.Add("$relFile ($ref)")
        }
    }
}
Assert-Condition ($ghostMatchesFound.Count -eq 0) "Zero occurrences of retired V1 or ghost roles across all markdown files" "Found retired/ghost roles in: $($ghostMatchesFound -join ', ')"
Assert-Condition ($orphanSkillRefs.Count -eq 0) "All 'ask-*' skill references across markdown files match active skills/ directories" "Found orphan skill references in: $($orphanSkillRefs -join ', ')"

# 4. Check for OS-native line endings (CRLF on Windows, LF on Linux/macOS)
$isWindowsOs = ($env:OS -eq 'Windows_NT') -or ([System.Environment]::OSVersion.Platform -eq 'Win32NT')
$expectedEol = if ($isWindowsOs) { "CRLF" } else { "LF" }
Write-Host "`n4. Checking line endings (must be $expectedEol)..." -ForegroundColor Yellow
$wrongEolFiles = [System.Collections.Generic.List[string]]::new()
$trackedFiles = Get-ChildItem -Path $repoRoot -Recurse -File | Where-Object { $_.FullName -notmatch '\\\.git\\' }
foreach ($file in $trackedFiles) {
    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
    if ($expectedEol -eq "CRLF") {
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if (($bytes[$i] -eq 10 -and ($i -eq 0 -or $bytes[$i - 1] -ne 13)) -or ($bytes[$i] -eq 13 -and (($i + 1) -ge $bytes.Length -or $bytes[$i + 1] -ne 10))) {
                $wrongEolFiles.Add($file.FullName.Replace($repoRoot + "\", ""))
                break
            }
        }
    } else {
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if ($bytes[$i] -eq 13) {
                $wrongEolFiles.Add($file.FullName.Replace($repoRoot + "\", ""))
                break
            }
        }
    }
}
Assert-Condition ($wrongEolFiles.Count -eq 0) "All repository files use $expectedEol line endings" "Non-$expectedEol line endings detected in: $($wrongEolFiles -join ', ')"

# 5. Validate model detection persistent caching functionality
Write-Host "`n5. Testing detect-models.ps1 24h caching..." -ForegroundColor Yellow
$tempCache = [System.IO.Path]::GetTempFileName()
try {
    # 5.1 Fresh probe test
    $probe1Raw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath $tempCache -Force
    $probe1Obj = $probe1Raw | ConvertFrom-Json
    Assert-Condition ($probe1Obj.cached -eq $false) "Fresh probe returns 'cached: false'" "Expected 'cached: false' on fresh probe"
    Assert-Condition (Test-Path $tempCache) "Cache file was persisted to disk" "Cache file was not created"

    # 5.2 Cached retrieval test
    $probe2Raw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath $tempCache
    $probe2Obj = $probe2Raw | ConvertFrom-Json
    Assert-Condition ($probe2Obj.cached -eq $true) "Second call returns 'cached: true'" "Expected 'cached: true' on second call"
    Assert-Condition ($probe2Obj.platform -eq $probe1Obj.platform) "Cached platform matches original probe" "Platform mismatch in cache"

    # 5.3 Force refresh test
    $probe3Raw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath $tempCache -Force
    $probe3Obj = $probe3Raw | ConvertFrom-Json
    Assert-Condition ($probe3Obj.cached -eq $false) "Call with -Force bypasses cache and returns 'cached: false'" "Expected 'cached: false' with -Force"
} finally {
    if (Test-Path $tempCache) {
        Remove-Item -Path $tempCache -Force -ErrorAction SilentlyContinue
    }
}

# 6. Validate relative markdown links across all .md files
Write-Host "`n6. Validating markdown relative links..." -ForegroundColor Yellow
$brokenLinks = [System.Collections.Generic.List[string]]::new()
$allMdFiles = Get-ChildItem -Path $repoRoot -Recurse -File -Filter "*.md" | Where-Object { $_.FullName -notmatch '\\\.git\\' }
foreach ($file in $allMdFiles) {
    $content = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    # Strip fenced code blocks and inline code spans before matching links
    $cleanContent = [regex]::Replace($content, '(?s)```.*?```|~~~.*?~~~', '')
    $cleanContent = [regex]::Replace($cleanContent, '`[^`\r\n]+`', '')
    $linkMatches = [regex]::Matches($cleanContent, '\[([^\]]+)\]\(([^)]+)\)')
    foreach ($m in $linkMatches) {
        $link = $m.Groups[2].Value
        if ($link -match '^(http|https|mailto|#|file:)') { continue }
        $linkPath = $link.Split('#')[0]
        if ([string]::IsNullOrWhiteSpace($linkPath)) { continue }
        try {
            $resolved = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($file.DirectoryName, $linkPath))
            if (-not (Test-Path $resolved)) {
                $brokenLinks.Add("$($file.FullName.Replace($repoRoot + '\', '')) -> $link")
            }
        } catch {
            $brokenLinks.Add("$($file.FullName.Replace($repoRoot + '\', '')) -> $link (Invalid path format)")
        }
    }
}
Assert-Condition ($brokenLinks.Count -eq 0) "All relative markdown links resolve successfully" "Broken markdown links found: $($brokenLinks -join ', ')"

# 7. Validate PowerShell command hygiene in markdown files (must include -NoProfile)
Write-Host "`n7. Checking PowerShell command hygiene (must use -NoProfile)..." -ForegroundColor Yellow
$missingNoProfile = [System.Collections.Generic.List[string]]::new()
foreach ($file in $allMdFiles) {
    $content = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    $lines = $content -split '\r?\n'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        # Match actual powershell/pwsh command invocation (command line or backticked command) but ignore prose mentions
        if (($line -match '^\s*(pwsh|powershell)(\.exe)?\s+' -or $line -match '`(pwsh|powershell)(\.exe)?\s+') -and $line -notmatch '-NoProfile') {
            $missingNoProfile.Add("$($file.FullName.Replace($repoRoot + '\', '')):$($i+1)")
        }
    }
}
Assert-Condition ($missingNoProfile.Count -eq 0) "All powershell/pwsh command invocations include -NoProfile" "powershell/pwsh commands missing -NoProfile in: $($missingNoProfile -join ', ')"

# 8. Validate get-arch-diff submodule exclusions (_agents and .agents)
Write-Host "`n8. Validating get-arch-diff submodule exclusions..." -ForegroundColor Yellow
$archDiffPs1 = Join-Path $repoRoot "scripts\get-arch-diff.ps1"
$archDiffSh = Join-Path $repoRoot "scripts\get-arch-diff.sh"

$hasPs1Exclusion = $false
if (Test-Path $archDiffPs1) {
    $ps1Content = Get-Content -Path $archDiffPs1 -Raw -Encoding UTF8
    $hasPs1Exclusion = ($ps1Content -match '_agents' -and $ps1Content -match '\.agents')
    # Functional regex test
    $ps1ExclusionMatches = ($ps1Content -match '\(\^\|\[\\\\\/\]\)_agents\(\[\\\\\/\]\|\$\)' -and $ps1Content -match '\(\^\|\[\\\\\/\]\)\\\.agents\(\[\\\\\/\]\|\$\)')
    Assert-Condition $ps1ExclusionMatches "get-arch-diff.ps1 regex correctly matches and excludes _agents and .agents paths" "get-arch-diff.ps1 regex flawed"
}
Assert-Condition $hasPs1Exclusion "get-arch-diff.ps1 excludes _agents and .agents submodules" "get-arch-diff.ps1 missing _agents or .agents exclusion"

$hasShExclusion = $false
if (Test-Path $archDiffSh) {
    $shContent = Get-Content -Path $archDiffSh -Raw -Encoding UTF8
    $hasShExclusion = ($shContent -match '_agents' -and $shContent -match '\.agents')
    # Functional regex test
    $shExclusionMatches = ($shContent -match '\(\^\|\/\)_agents\(\/\|\$\)' -and $shContent -match '\(\^\|\/\)\\\.agents\(\/\|\$\)')
    Assert-Condition $shExclusionMatches "get-arch-diff.sh regex correctly matches and excludes _agents and .agents paths" "get-arch-diff.sh regex flawed"
}
Assert-Condition $hasShExclusion "get-arch-diff.sh excludes _agents and .agents submodules" "get-arch-diff.sh missing _agents or .agents exclusion"

# 9. Validate model tier references in all 6 skills
Write-Host "`n9. Validating model tier references in all 6 skills..." -ForegroundColor Yellow
$missingTierRef = [System.Collections.Generic.List[string]]::new()
foreach ($sDir in $skillDirs) {
    $skillMd = Join-Path $sDir.FullName "SKILL.md"
    if (Test-Path $skillMd) {
        $content = Get-Content -Path $skillMd -Raw -Encoding UTF8
        if ($content -notmatch 'rules/model-tiers\.json') {
            $missingTierRef.Add($sDir.Name)
        }
    }
}
Assert-Condition ($missingTierRef.Count -eq 0) "All 6 skills reference rules/model-tiers.json" "Skills missing rules/model-tiers.json reference: $($missingTierRef -join ', ')"

# 10. Validate Tooling & Path Compatibility and host project orientation in all 6 skills
Write-Host "`n10. Validating Tooling & Path Compatibility and host project orientation..." -ForegroundColor Yellow
$missingPathCompat = [System.Collections.Generic.List[string]]::new()
foreach ($sDir in $skillDirs) {
    $skillMd = Join-Path $sDir.FullName "SKILL.md"
    if (Test-Path $skillMd) {
        $content = Get-Content -Path $skillMd -Raw -Encoding UTF8
        $hasCompatHeader = ($content -match 'Tooling & Path Compatibility')
        $hasHostRef = ($content -match 'host project' -or $content -match 'host repository')
        if (-not ($hasCompatHeader -and $hasHostRef)) {
            $missingPathCompat.Add("$($sDir.Name) (Header: $hasCompatHeader, HostRef: $hasHostRef)")
        }
    }
}
Assert-Condition ($missingPathCompat.Count -eq 0) "All 6 skills have Tooling & Path Compatibility and host project orientation" "Skills missing path compatibility or host orientation: $($missingPathCompat -join ', ')"

# 11. Validate Submodule Asset Resolution in all 6 skills
Write-Host "`n11. Validating Submodule Asset Resolution in all 6 skills..." -ForegroundColor Yellow
$missingAssetRes = [System.Collections.Generic.List[string]]::new()
foreach ($sDir in $skillDirs) {
    $skillMd = Join-Path $sDir.FullName "SKILL.md"
    if (Test-Path $skillMd) {
        $content = Get-Content -Path $skillMd -Raw -Encoding UTF8
        if ($content -notmatch 'Submodule Asset Resolution') {
            $missingAssetRes.Add($sDir.Name)
        }
    }
}
Assert-Condition ($missingAssetRes.Count -eq 0) "All 6 skills explain Submodule Asset Resolution" "Skills missing Submodule Asset Resolution: $($missingAssetRes -join ', ')"

# 12. Validate deterministic script lookups in ask-contract-specialist (No recursive disk scans)
Write-Host "`n12. Validating deterministic script lookups in ask-contract-specialist..." -ForegroundColor Yellow
$contractSkill = Join-Path $skillsDir "ask-contract-specialist\SKILL.md"
$contractContent = Get-Content -Path $contractSkill -Raw -Encoding UTF8
$hasRecursivePs1 = ($contractContent -match 'Get-ChildItem.*-Recurse')
$hasRecursiveSh = ($contractContent -match 'find\s+\.\s+-name')
Assert-Condition (-not $hasRecursivePs1) "ask-contract-specialist does not use recursive Get-ChildItem scans" "ask-contract-specialist still uses recursive Get-ChildItem"
Assert-Condition (-not $hasRecursiveSh) "ask-contract-specialist does not use recursive find scans" "ask-contract-specialist still uses recursive find"

# 13. Validate safe Rust requirement (no unsafe) in governance & skills
Write-Host "`n13. Validating safe Rust requirement (no unsafe) across governance and skills..." -ForegroundColor Yellow
$rustAuditFiles = @(
    (Join-Path $repoRoot "AGENTS.md"),
    (Join-Path $repoRoot "rules\subagents.md"),
    (Join-Path $skillsDir "ask-control\SKILL.md"),
    (Join-Path $skillsDir "ask-troubleshooter\SKILL.md"),
    (Join-Path $skillsDir "ask-contract-specialist\SKILL.md"),
    (Join-Path $skillsDir "ask-release-manager\SKILL.md"),
    (Join-Path $skillsDir "ask-skill-auditor\SKILL.md")
)
$missingSafeRust = [System.Collections.Generic.List[string]]::new()
foreach ($f in $rustAuditFiles) {
    if (Test-Path $f) {
        $txt = Get-Content -Path $f -Raw -Encoding UTF8
        if ($txt -notmatch 'Rust.*unsafe') {
            $missingSafeRust.Add((Split-Path -Leaf $f))
        }
    }
}
Assert-Condition ($missingSafeRust.Count -eq 0) "All key governance and skills files enforce safe Rust (no unsafe)" "Missing safe Rust rule in: $($missingSafeRust -join ', ')"

# 14. Validate GitTroubleshooter backup branch safety snapshot resolution
Write-Host "`n14. Validating GitTroubleshooter backup branch safety snapshot resolution..." -ForegroundColor Yellow
$gitTroubleSkill = Join-Path $skillsDir "ask-git-troubleshooter\SKILL.md"
$gitTroubleContent = Get-Content -Path $gitTroubleSkill -Raw -Encoding UTF8
$hasBranchDef = ($gitTroubleContent -match '\$branch\s*=\s*\(git branch --show-current\)')
Assert-Condition $hasBranchDef "GitTroubleshooter properly resolves `$branch before creating safety snapshot" "GitTroubleshooter uses undefined `$branch in safety snapshot"

# 15. Validate Control submodule isolation guardrail
Write-Host "`n15. Validating Control submodule isolation guardrail..." -ForegroundColor Yellow
$controlMgrSkill = Join-Path $skillsDir "ask-control\SKILL.md"
$controlMgrContent = Get-Content -Path $controlMgrSkill -Raw -Encoding UTF8
$hasSubIsolation = ($controlMgrContent -match 'Submodule Isolation Guardrail')
Assert-Condition $hasSubIsolation "Control enforces Submodule Isolation Guardrail" "Control missing Submodule Isolation Guardrail"

# 16. Validate get-arch-diff git config host repository scoping (-C flag)
Write-Host "`n16. Validating get-arch-diff git config host repository scoping..." -ForegroundColor Yellow
$archDiffPs1Content = Get-Content -Path (Join-Path $repoRoot "scripts\get-arch-diff.ps1") -Raw -Encoding UTF8
$hasPs1ConfigScope = ($archDiffPs1Content -match 'git\s+-C\s+\$repoRoot\s+config\s+--local')
Assert-Condition $hasPs1ConfigScope "get-arch-diff.ps1 scopes git config calls to host repo (-C `$repoRoot)" "get-arch-diff.ps1 missing -C `$repoRoot for git config"

$archDiffShContent = Get-Content -Path (Join-Path $repoRoot "scripts\get-arch-diff.sh") -Raw -Encoding UTF8
$hasShConfigScope = ($archDiffShContent -match 'git\s+-C\s+"\$REPO_ROOT"\s+config\s+--local')
Assert-Condition $hasShConfigScope "get-arch-diff.sh scopes git config calls to host repo (-C `"\$REPO_ROOT`")" "get-arch-diff.sh missing -C `"\$REPO_ROOT`" for git config"

# 17. Validate ReleaseManager null-safety and submodule dirty status handling
Write-Host "`n17. Validating ReleaseManager null-safety and submodule status handling..." -ForegroundColor Yellow
$releaseMgrSkill = Join-Path $skillsDir "ask-release-manager\SKILL.md"
$releaseMgrContent = Get-Content -Path $releaseMgrSkill -Raw -Encoding UTF8
$hasUnsafeTrim = ($releaseMgrContent -match '\(git branch --show-current\)\.Trim\(\)')
Assert-Condition (-not $hasUnsafeTrim) "ReleaseManager avoids unsafe direct Trim on git branch --show-current" "ReleaseManager has unsafe Trim on empty git branch output"
$hasSubmoduleStatusIgnore = ($releaseMgrContent -match '--ignore-submodules=dirty' -or $releaseMgrContent -match '_agents')
Assert-Condition $hasSubmoduleStatusIgnore "ReleaseManager handles submodule dirty status gracefully" "ReleaseManager does not handle submodule dirty status"

# 18. Validate Control host workspace change scoping
Write-Host "`n18. Validating Control host workspace change scoping..." -ForegroundColor Yellow
$hasCommitHostScope = ($controlMgrContent -match 'host workspace' -or $controlMgrContent -match 'host project')
Assert-Condition $hasCommitHostScope "Control scopes uncommitted changes to host workspace" "Control missing host workspace scoping"

# 19. Validate Control deterministic detect-models path resolution
Write-Host "`n19. Validating Control deterministic detect-models path resolution..." -ForegroundColor Yellow
$controlSkill = Join-Path $skillsDir "ask-control\SKILL.md"
$controlContent = Get-Content -Path $controlSkill -Raw -Encoding UTF8
$hasDeterministicDetect = ($controlContent -match 'Where-Object \{ Test-Path \$_ \}')
Assert-Condition $hasDeterministicDetect "Control includes deterministic detect-models path resolution" "Control lacks deterministic detect-models path resolution"

# 20. Validate evals dataset and runner integrity
Write-Host "`n20. Validating evals dataset and runner integrity..." -ForegroundColor Yellow
$evalsJsonFile = Join-Path $repoRoot "evals\eval-cases.json"
$evalsExist = Test-Path $evalsJsonFile
Assert-Condition $evalsExist "evals/eval-cases.json exists" "evals/eval-cases.json not found"

if ($evalsExist) {
    try {
        $rawEvals = Get-Content -Path $evalsJsonFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $hasCases = ($null -ne $rawEvals.eval_cases -and $rawEvals.eval_cases.Count -ge 5)
        Assert-Condition $hasCases "evals/eval-cases.json contains at least 5 benchmark test cases (Found $($rawEvals.eval_cases.Count))" "evals/eval-cases.json has fewer than 5 cases"
    } catch {
        Assert-Condition $false "evals/eval-cases.json parses as valid JSON" "Failed to parse evals/eval-cases.json: $_"
    }
}

$runEvalsPs1 = Join-Path $repoRoot "scripts\run-evals.ps1"
$runEvalsSh = Join-Path $repoRoot "scripts\run-evals.sh"
Assert-Condition (Test-Path $runEvalsPs1) "scripts/run-evals.ps1 exists" "scripts/run-evals.ps1 not found"
Assert-Condition (Test-Path $runEvalsSh) "scripts/run-evals.sh exists" "scripts/run-evals.sh not found"

if (Test-Path $runEvalsPs1) {
    try {
        $evalOutput = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runEvalsPs1 -JsonOutput | ConvertFrom-Json
        $evalPass = ($evalOutput.failed -eq 0 -and $evalOutput.passed -ge 5)
        Assert-Condition $evalPass "run-evals.ps1 benchmark passes 100% (Passed: $($evalOutput.passed)/$($evalOutput.total))" "run-evals.ps1 failed benchmarks: $($evalOutput.failed) failures"
    } catch {
        Assert-Condition $false "run-evals.ps1 executes successfully" "Execution error running run-evals.ps1: $_"
    }
}

# 21. Validate telemetry logging and dashboard scripts
Write-Host "`n21. Validating telemetry logging and dashboard scripts..." -ForegroundColor Yellow
$recordTelPs1 = Join-Path $repoRoot "scripts\record-telemetry.ps1"
$recordTelSh = Join-Path $repoRoot "scripts\record-telemetry.sh"
$showTelPs1 = Join-Path $repoRoot "scripts\show-telemetry.ps1"
$showTelSh = Join-Path $repoRoot "scripts\show-telemetry.sh"

Assert-Condition (Test-Path $recordTelPs1) "scripts/record-telemetry.ps1 exists" "scripts/record-telemetry.ps1 not found"
Assert-Condition (Test-Path $recordTelSh) "scripts/record-telemetry.sh exists" "scripts/record-telemetry.sh not found"
Assert-Condition (Test-Path $showTelPs1) "scripts/show-telemetry.ps1 exists" "scripts/show-telemetry.ps1 not found"
Assert-Condition (Test-Path $showTelSh) "scripts/show-telemetry.sh exists" "scripts/show-telemetry.sh not found"

# 22. Validate ask-control telemetry hook and eval integration
Write-Host "`n22. Validating ask-control telemetry hook and eval integration..." -ForegroundColor Yellow
$controlHasTelemetry = ($controlContent -match 'record-telemetry' -and $controlContent -match 'show-telemetry')
Assert-Condition $controlHasTelemetry "Control documents record-telemetry and show-telemetry hooks" "Control missing telemetry hook documentation"
$controlHasEvals = ($controlContent -match 'run-evals')
Assert-Condition $controlHasEvals "Control documents run-evals benchmark integration" "Control missing run-evals documentation"

# 23. Validate tech stack detection and fast-gate scripts
Write-Host "`n23. Validating tech stack detection and fast-gate scripts..." -ForegroundColor Yellow
$detectStackPs1 = Join-Path $repoRoot "scripts\detect-tech-stack.ps1"
$detectStackSh = Join-Path $repoRoot "scripts\detect-tech-stack.sh"
$runFastGatePs1 = Join-Path $repoRoot "scripts\run-fast-gate.ps1"
$runFastGateSh = Join-Path $repoRoot "scripts\run-fast-gate.sh"

Assert-Condition (Test-Path $detectStackPs1) "scripts/detect-tech-stack.ps1 exists" "scripts/detect-tech-stack.ps1 not found"
Assert-Condition (Test-Path $detectStackSh) "scripts/detect-tech-stack.sh exists" "scripts/detect-tech-stack.sh not found"
Assert-Condition (Test-Path $runFastGatePs1) "scripts/run-fast-gate.ps1 exists" "scripts/run-fast-gate.ps1 not found"
Assert-Condition (Test-Path $runFastGateSh) "scripts/run-fast-gate.sh exists" "scripts/run-fast-gate.sh not found"

if (Test-Path $detectStackPs1) {
    try {
        $stackOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($null -ne $stackOut.stack) "detect-tech-stack.ps1 outputs valid JSON object with stack field" "detect-tech-stack.ps1 invalid output"
    } catch {
        Assert-Condition $false "detect-tech-stack.ps1 executes cleanly" "Execution error: $_"
    }
}

if (Test-Path $runFastGatePs1) {
    try {
        $gateOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($gateOut.status -eq "pass") "run-fast-gate.ps1 passes or gracefully bypasses on non-executable repo" "run-fast-gate.ps1 returned failure"
    } catch {
        Assert-Condition $false "run-fast-gate.ps1 executes cleanly" "Execution error: $_"
    }

    # FEAT-GOV-002 AC-1, AC-2, AC-3: AC-* Traceability & Diff-Size-Guardrail
    $fgTmp = Join-Path ([System.IO.Path]::GetTempPath()) ("fg_gov002_" + [guid]::NewGuid().ToString("N"))
    $prevEap = $ErrorActionPreference
    try {
        New-Item -ItemType Directory -Path (Join-Path $fgTmp "docs\features") -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fgTmp "src") -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fgTmp "tests") -Force | Out-Null
        $ErrorActionPreference = 'Continue'
        git -C $fgTmp init -q 2>$null
        git -C $fgTmp config user.email "test@example.com" 2>$null
        git -C $fgTmp config user.name "Test" 2>$null
        Set-Content -Path (Join-Path $fgTmp "src\app.js") -Value "const a = 1;" -Encoding UTF8
        git -C $fgTmp add . 2>$null
        git -C $fgTmp commit -m "init" -q 2>$null
        $ErrorActionPreference = $prevEap

        # Modify executable code (>5 lines) to trigger code gate & diff-size warning
        Set-Content -Path (Join-Path $fgTmp "src\app.js") -Value "const a = 1;`nconst b = 2;`nconst c = 3;`nconst d = 4;`nconst e = 5;`nconst f = 6;" -Encoding UTF8

        # AC-2: PROPOSED spec without -Bugfix fails SpecFirstGate (FEAT-GOV-003 AC-3); with -Bugfix it bypasses AC-* traceability (FEAT-GOV-002 AC-2)
        Set-Content -Path (Join-Path $fgTmp "docs\features\FEAT-TMP-001.md") -Value "---`nid: FEAT-TMP-001`nstatus: PROPOSED`n---`n- [ ] **AC-1**: test" -Encoding UTF8
        $outSpecBlock = $null
        try { $outSpecBlock = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $fgTmp -SkipLint -JsonOutput 2>$null | Out-String) | ConvertFrom-Json } catch {}
        Assert-Condition ($null -ne $outSpecBlock -and $outSpecBlock.status -eq "fail" -and $outSpecBlock.failed_step -eq "SpecFirstGate") "FEAT-GOV-003 AC-3: run-fast-gate.ps1 fails SpecFirstGate when governed repo has only PROPOSED spec without -Bugfix" "Expected SpecFirstGate fail, got $($outSpecBlock | ConvertTo-Json -Compress)"
        $outBypass = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $fgTmp -SkipLint -Bugfix -MaxDiffLines 2 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($outBypass.status -eq "pass") "run-fast-gate.ps1 -Bugfix bypasses AC-* traceability for PROPOSED specs (AC-2)" "Expected pass for PROPOSED spec with -Bugfix, got $($outBypass.status)"
        Assert-Condition ($outBypass.warnings.Count -ge 1 -and ($outBypass.warnings -join " ") -match "\[DiffSize\]") "run-fast-gate.ps1 emits [DiffSize] warning without failing (AC-3)" "Expected [DiffSize] warning, got: $($outBypass.warnings -join '; ')"

        # AC-1: IN_PROGRESS spec with uncovered AC-1 must fail Stage-1
        Set-Content -Path (Join-Path $fgTmp "docs\features\FEAT-TMP-001.md") -Value "---`nid: FEAT-TMP-001`nstatus: IN_PROGRESS`n---`n- [ ] **AC-1**: test" -Encoding UTF8
        $outFail = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $fgTmp -SkipLint -JsonOutput | ConvertFrom-Json
        Assert-Condition ($outFail.status -eq "fail" -and $outFail.failed_step -eq "ACTraceability") "run-fast-gate.ps1 fails Stage-1 when IN_PROGRESS spec has uncovered AC-1 (AC-1)" "Expected ACTraceability fail, got $($outFail.status) / $($outFail.failed_step)"

        # AC-1: Adding test referencing AC-1 turns Stage-1 green
        Set-Content -Path (Join-Path $fgTmp "tests\app.test.js") -Value "// AC-1`ntest('AC-1 works', () => {});" -Encoding UTF8
        $outPass = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $fgTmp -SkipLint -JsonOutput | ConvertFrom-Json
        Assert-Condition ($outPass.status -eq "pass") "run-fast-gate.ps1 passes Stage-1 once AC-1 is referenced in tests (AC-1)" "Expected pass after adding AC-1 test, got $($outPass.status)"

        # Empty build_cmd + Rust unsafe must still fail Stage-1 guardrails
        $fgRustTmp = Join-Path ([System.IO.Path]::GetTempPath()) ("fg_rust_" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $fgRustTmp -Force | Out-Null
        try {
            $ErrorActionPreference = 'Continue'
            git -C $fgRustTmp init -q 2>$null
            $ErrorActionPreference = $prevEap
            [System.IO.File]::WriteAllText((Join-Path $fgRustTmp "lib.rs"), "pub fn bad() { unsafe { } }`r`n", (New-Object System.Text.UTF8Encoding($false)))
            $rustRaw = $null
            try { $rustRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $fgRustTmp -JsonOutput 2>$null } catch {}
            $rustObj = if ($rustRaw) { $rustRaw | ConvertFrom-Json } else { $null }
            Assert-Condition ($null -ne $rustObj -and $rustObj.status -eq "fail") "run-fast-gate.ps1 enforces guardrails even without build_cmd" "run-fast-gate.ps1 skipped guardrails when build_cmd was empty"
        } finally {
            Remove-Item -Path $fgRustTmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Assert-Condition $false "run-fast-gate.ps1 FEAT-GOV-002 temp repo tests" "Exception: $_"
    } finally {
        $ErrorActionPreference = $prevEap
        Remove-Item -Path $fgTmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 24. Validate guardrails scanner scripts
Write-Host "`n24. Validating guardrails scanner scripts..." -ForegroundColor Yellow
$scanGuardPs1 = Join-Path $repoRoot "scripts\scan-guardrails.ps1"
$scanGuardSh = Join-Path $repoRoot "scripts\scan-guardrails.sh"
Assert-Condition (Test-Path $scanGuardPs1) "scripts/scan-guardrails.ps1 exists" "scripts/scan-guardrails.ps1 not found"
Assert-Condition (Test-Path $scanGuardSh) "scripts/scan-guardrails.sh exists" "scripts/scan-guardrails.sh not found"

if (Test-Path $scanGuardPs1) {
    try {
        $guardOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $scanGuardPs1 -ScanPath $repoRoot -JsonOutput | ConvertFrom-Json
        Assert-Condition ($guardOut.status -eq "pass") "scan-guardrails.ps1 passes on repository files (0 violations)" "scan-guardrails.ps1 detected $($guardOut.violations_count) violations"
    } catch {
        Assert-Condition $false "scan-guardrails.ps1 executes cleanly" "Execution error: $_"
    }
}

# 25. Validate requirements linter scripts
Write-Host "`n25. Validating requirements linter scripts..." -ForegroundColor Yellow
$lintReqPs1 = Join-Path $repoRoot "scripts\lint-requirements.ps1"
$lintReqSh = Join-Path $repoRoot "scripts\lint-requirements.sh"
Assert-Condition (Test-Path $lintReqPs1) "scripts/lint-requirements.ps1 exists" "scripts/lint-requirements.ps1 not found"
Assert-Condition (Test-Path $lintReqSh) "scripts/lint-requirements.sh exists" "scripts/lint-requirements.sh not found"

if (Test-Path $lintReqPs1) {
    try {
        $nextIdOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $lintReqPs1 -NextId -Scope "AUTH").Trim()
        Assert-Condition ($nextIdOut -match '^REQ-AUTH-[0-9]{3}$') "lint-requirements.ps1 allocates valid scoped next ID ($nextIdOut)" "lint-requirements.ps1 invalid next ID output: $nextIdOut"
    } catch {
        Assert-Condition $false "lint-requirements.ps1 executes cleanly" "Execution error: $_"
    }
}

# 26. Validate SemVer calculator scripts
Write-Host "`n26. Validating SemVer calculator scripts..." -ForegroundColor Yellow
$calcSemverPs1 = Join-Path $repoRoot "scripts\calculate-semver.ps1"
$calcSemverSh = Join-Path $repoRoot "scripts\calculate-semver.sh"
Assert-Condition (Test-Path $calcSemverPs1) "scripts/calculate-semver.ps1 exists" "scripts/calculate-semver.ps1 not found"
Assert-Condition (Test-Path $calcSemverSh) "scripts/calculate-semver.sh exists" "scripts/calculate-semver.sh not found"

if (Test-Path $calcSemverPs1) {
    try {
        $semverOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $calcSemverPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($semverOut.next_version -match '^v[0-9]+\.[0-9]+\.[0-9]+$') "calculate-semver.ps1 calculates valid SemVer tag ($($semverOut.next_version))" "calculate-semver.ps1 invalid output"
    } catch {
        Assert-Condition $false "calculate-semver.ps1 executes cleanly" "Execution error: $_"
    }
}

# 27. Validate i18n key audit scripts
Write-Host "`n27. Validating i18n key audit scripts..." -ForegroundColor Yellow
$auditI18nPs1 = Join-Path $repoRoot "scripts\audit-i18n.ps1"
$auditI18nSh = Join-Path $repoRoot "scripts\audit-i18n.sh"
Assert-Condition (Test-Path $auditI18nPs1) "scripts/audit-i18n.ps1 exists" "scripts/audit-i18n.ps1 not found"
Assert-Condition (Test-Path $auditI18nSh) "scripts/audit-i18n.sh exists" "scripts/audit-i18n.sh not found"

if (Test-Path $auditI18nPs1) {
    try {
        $i18nOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $auditI18nPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($i18nOut.status -eq "pass") "audit-i18n.ps1 passes on repository files" "audit-i18n.ps1 returned failure"
    } catch {
        Assert-Condition $false "audit-i18n.ps1 executes cleanly" "Execution error: $_"
    }
}

# 28. Validate PR summary generator scripts
Write-Host "`n28. Validating PR summary generator scripts..." -ForegroundColor Yellow
$genPrPs1 = Join-Path $repoRoot "scripts\generate-pr-summary.ps1"
$genPrSh = Join-Path $repoRoot "scripts\generate-pr-summary.sh"
Assert-Condition (Test-Path $genPrPs1) "scripts/generate-pr-summary.ps1 exists" "scripts/generate-pr-summary.ps1 not found"
Assert-Condition (Test-Path $genPrSh) "scripts/generate-pr-summary.sh exists" "scripts/generate-pr-summary.sh not found"

if (Test-Path $genPrPs1) {
    try {
        $prOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $genPrPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($null -ne $prOut.suggested_title) "generate-pr-summary.ps1 outputs valid JSON with title" "generate-pr-summary.ps1 invalid output"
    } catch {
        Assert-Condition $false "generate-pr-summary.ps1 executes cleanly" "Execution error: $_"
    }
}

# 29. Validate Git state diagnostic scripts
Write-Host "`n29. Validating Git state diagnostic scripts..." -ForegroundColor Yellow
$diagGitPs1 = Join-Path $repoRoot "scripts\diagnose-git-state.ps1"
$diagGitSh = Join-Path $repoRoot "scripts\diagnose-git-state.sh"
Assert-Condition (Test-Path $diagGitPs1) "scripts/diagnose-git-state.ps1 exists" "scripts/diagnose-git-state.ps1 not found"
Assert-Condition (Test-Path $diagGitSh) "scripts/diagnose-git-state.sh exists" "scripts/diagnose-git-state.sh not found"

if (Test-Path $diagGitPs1) {
    try {
        $diagOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $diagGitPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($null -ne $diagOut.state) "diagnose-git-state.ps1 outputs valid state object ($($diagOut.state))" "diagnose-git-state.ps1 invalid output"
    } catch {
        Assert-Condition $false "diagnose-git-state.ps1 executes cleanly" "Execution error: $_"
    }
}

# 30. Validate documentation link linter scripts
Write-Host "`n30. Validating documentation link linter scripts..." -ForegroundColor Yellow
$lintDocsPs1 = Join-Path $repoRoot "scripts\lint-docs.ps1"
$lintDocsSh = Join-Path $repoRoot "scripts\lint-docs.sh"
Assert-Condition (Test-Path $lintDocsPs1) "scripts/lint-docs.ps1 exists" "scripts/lint-docs.ps1 not found"
Assert-Condition (Test-Path $lintDocsSh) "scripts/lint-docs.sh exists" "scripts/lint-docs.sh not found"

if (Test-Path $lintDocsPs1) {
    try {
        $docsOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $lintDocsPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($docsOut.status -eq "pass") "lint-docs.ps1 passes on repository files (0 broken links)" "lint-docs.ps1 found broken links: $($docsOut.broken_links_count)"
    } catch {
        Assert-Condition $false "lint-docs.ps1 executes cleanly" "Execution error: $_"
    }
}

# 31. Validate Clean Architecture rules and linter scripts
Write-Host "`n31. Validating Clean Architecture rules and linter scripts..." -ForegroundColor Yellow
$cleanArchRulesFile = Join-Path $repoRoot "rules\clean-architecture.json"
$cleanArchPs1 = Join-Path $repoRoot "scripts\lint-clean-architecture.ps1"
$cleanArchSh = Join-Path $repoRoot "scripts\lint-clean-architecture.sh"

Assert-Condition (Test-Path $cleanArchRulesFile) "rules/clean-architecture.json exists" "rules/clean-architecture.json not found"
Assert-Condition (Test-Path $cleanArchPs1) "scripts/lint-clean-architecture.ps1 exists" "scripts/lint-clean-architecture.ps1 not found"
Assert-Condition (Test-Path $cleanArchSh) "scripts/lint-clean-architecture.sh exists" "scripts/lint-clean-architecture.sh not found"

if (Test-Path $cleanArchPs1) {
    try {
        $archOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $cleanArchPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($archOut.status -eq "pass") "lint-clean-architecture.ps1 passes on repository files (0 errors)" "lint-clean-architecture.ps1 detected $($archOut.error_count) errors"

        $tempArchDir = Join-Path ([System.IO.Path]::GetTempPath()) "arch_test_$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path (Join-Path $tempArchDir "domain") -Force | Out-Null
        Set-Content -Path (Join-Path $tempArchDir "domain\Widget.tsx") -Value "import React from 'infrastructure/db';" -NoNewline
        $tsxArchOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $cleanArchPs1 -TargetPath $tempArchDir -JsonOutput | ConvertFrom-Json
        Remove-Item -Path $tempArchDir -Recurse -Force -ErrorAction SilentlyContinue
        Assert-Condition ($tsxArchOut.status -eq "fail" -and $tsxArchOut.error_count -ge 1) "lint-clean-architecture.ps1 catches boundary violation in .tsx files" "lint-clean-architecture.ps1 missed .tsx boundary violation"
    } catch {
        Assert-Condition $false "lint-clean-architecture.ps1 executes cleanly" "Execution error: $_"
    }
}

# 32. Validate changelog generator scripts
Write-Host "`n32. Validating changelog generator scripts..." -ForegroundColor Yellow
$changelogPs1 = Join-Path $repoRoot "scripts\generate-changelog.ps1"
$changelogSh = Join-Path $repoRoot "scripts\generate-changelog.sh"

Assert-Condition (Test-Path $changelogPs1) "scripts/generate-changelog.ps1 exists" "scripts/generate-changelog.ps1 not found"
Assert-Condition (Test-Path $changelogSh) "scripts/generate-changelog.sh exists" "scripts/generate-changelog.sh not found"

if (Test-Path $changelogPs1) {
    try {
        $clOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $changelogPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($null -ne $clOut.version -and $null -ne $clOut.markdown) "generate-changelog.ps1 outputs valid JSON with markdown ($($clOut.version))" "generate-changelog.ps1 invalid output"
    } catch {
        Assert-Condition $false "generate-changelog.ps1 executes cleanly" "Execution error: $_"
    }
}

# 33. Validate security audit scripts
Write-Host "`n33. Validating security audit scripts..." -ForegroundColor Yellow
$secAuditPs1 = Join-Path $repoRoot "scripts\run-security-audit.ps1"
$secAuditSh = Join-Path $repoRoot "scripts\run-security-audit.sh"

Assert-Condition (Test-Path $secAuditPs1) "scripts/run-security-audit.ps1 exists" "scripts/run-security-audit.ps1 not found"
Assert-Condition (Test-Path $secAuditSh) "scripts/run-security-audit.sh exists" "scripts/run-security-audit.sh not found"

if (Test-Path $secAuditPs1) {
    try {
        $secOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $secAuditPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($secOut.status -eq "pass") "run-security-audit.ps1 executes cleanly and returns pass ($($secOut.status))" "run-security-audit.ps1 reported failure"
    } catch {
        Assert-Condition $false "run-security-audit.ps1 executes cleanly" "Execution error: $_"
    }
}

# 34. Validate test coverage parser scripts
Write-Host "`n34. Validating test coverage parser scripts..." -ForegroundColor Yellow
$coveragePs1 = Join-Path $repoRoot "scripts\check-test-coverage.ps1"
$coverageSh = Join-Path $repoRoot "scripts\check-test-coverage.sh"

Assert-Condition (Test-Path $coveragePs1) "scripts/check-test-coverage.ps1 exists" "scripts/check-test-coverage.ps1 not found"
Assert-Condition (Test-Path $coverageSh) "scripts/check-test-coverage.sh exists" "scripts/check-test-coverage.sh not found"

if (Test-Path $coveragePs1) {
    try {
        $covOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $coveragePs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($covOut.status -eq "pass") "check-test-coverage.ps1 executes cleanly and returns pass ($($covOut.status))" "check-test-coverage.ps1 reported failure"

        $tempCovDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path (Join-Path $tempCovDir "coverage") -Force | Out-Null
        try {
            [System.IO.File]::WriteAllText((Join-Path $tempCovDir "coverage\coverage-summary.json"), '{"total":{"lines":{"pct":85.5},"branches":{"pct":70.0}}}', (New-Object System.Text.UTF8Encoding($false)))
            $covSummRaw = $null
            try { $covSummRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $coveragePs1 -RepoRoot $tempCovDir -Threshold 80 -JsonOutput 2>$null } catch {}
            $covSummObj = if ($covSummRaw) { $covSummRaw | ConvertFrom-Json } else { $null }
            Assert-Condition ($null -ne $covSummObj -and $covSummObj.status -eq "pass" -and $covSummObj.coverage_found -eq $true -and $null -ne $covSummObj.report_file -and $covSummObj.branch_coverage_pct -eq 70) "check-test-coverage.ps1 discovers nested coverage-summary.json with full JSON schema" "check-test-coverage.ps1 failed coverage-summary.json check ($covSummRaw)"
        } finally {
            Remove-Item -LiteralPath $tempCovDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Assert-Condition $false "check-test-coverage.ps1 executes cleanly" "Execution error: $_"
    }
}

# 35. Validate database migration linter scripts
Write-Host "`n35. Validating database migration linter scripts..." -ForegroundColor Yellow
$dbMigPs1 = Join-Path $repoRoot "scripts\lint-db-migrations.ps1"
$dbMigSh = Join-Path $repoRoot "scripts\lint-db-migrations.sh"

Assert-Condition (Test-Path $dbMigPs1) "scripts/lint-db-migrations.ps1 exists" "scripts/lint-db-migrations.ps1 not found"
Assert-Condition (Test-Path $dbMigSh) "scripts/lint-db-migrations.sh exists" "scripts/lint-db-migrations.sh not found"

if (Test-Path $dbMigPs1) {
    try {
        $dbOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $dbMigPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($dbOut.status -eq "pass") "lint-db-migrations.ps1 executes cleanly and returns pass ($($dbOut.status))" "lint-db-migrations.ps1 reported failure"

        $tempDbDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path (Join-Path $tempDbDir "src\db") -Force | Out-Null
        try {
            [System.IO.File]::WriteAllText((Join-Path $tempDbDir "src\db\0001_a.sql"), "CREATE TABLE t (id INT);`r`n", (New-Object System.Text.UTF8Encoding($false)))
            [System.IO.File]::WriteAllText((Join-Path $tempDbDir "src\db\0001_b.sql"), "CREATE TABLE t2 (id INT);`r`n", (New-Object System.Text.UTF8Encoding($false)))
            $dbDupRaw = $null
            try { $dbDupRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $dbMigPs1 -RepoRoot $tempDbDir -JsonOutput 2>$null } catch {}
            $dbDupObj = if ($dbDupRaw) { $dbDupRaw | ConvertFrom-Json } else { $null }
            Assert-Condition ($null -ne $dbDupObj -and $dbDupObj.status -eq "fail") "lint-db-migrations.ps1 detects duplicate version collision recursively" "lint-db-migrations.ps1 missed duplicate version collision ($dbDupRaw)"
        } finally {
            Remove-Item -LiteralPath $tempDbDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Assert-Condition $false "lint-db-migrations.ps1 executes cleanly" "Execution error: $_"
    }
}

# 36. Validate API contract linter scripts
Write-Host "`n36. Validating API contract linter scripts..." -ForegroundColor Yellow
$apiContractPs1 = Join-Path $repoRoot "scripts\lint-api-contracts.ps1"
$apiContractSh = Join-Path $repoRoot "scripts\lint-api-contracts.sh"

Assert-Condition (Test-Path $apiContractPs1) "scripts/lint-api-contracts.ps1 exists" "scripts/lint-api-contracts.ps1 not found"
Assert-Condition (Test-Path $apiContractSh) "scripts/lint-api-contracts.sh exists" "scripts/lint-api-contracts.sh not found"

if (Test-Path $apiContractPs1) {
    try {
        $apiOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $apiContractPs1 -JsonOutput | ConvertFrom-Json
        Assert-Condition ($apiOut.status -eq "pass") "lint-api-contracts.ps1 executes cleanly and returns pass ($($apiOut.status))" "lint-api-contracts.ps1 reported failure"
    } catch {
        Assert-Condition $false "lint-api-contracts.ps1 executes cleanly" "Execution error: $_"
    }
}

# 37. Validate orphaned assets detector scripts
Write-Host "`n37. Validating orphaned assets detector scripts..." -ForegroundColor Yellow
$orphansPs1 = Join-Path $repoRoot "scripts\find-orphaned-assets.ps1"
$orphansSh = Join-Path $repoRoot "scripts\find-orphaned-assets.sh"

Assert-Condition (Test-Path $orphansPs1) "scripts/find-orphaned-assets.ps1 exists" "scripts/find-orphaned-assets.ps1 not found"
Assert-Condition (Test-Path $orphansSh) "scripts/find-orphaned-assets.sh exists" "scripts/find-orphaned-assets.sh not found"

if (Test-Path $orphansPs1) {
    try {
        $orphOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $orphansPs1 -RepoRoot $repoRoot -JsonOutput | ConvertFrom-Json
        Assert-Condition ($orphOut.status -eq "pass") "find-orphaned-assets.ps1 executes cleanly and returns pass ($($orphOut.status))" "find-orphaned-assets.ps1 reported failure"
    } catch {
        Assert-Condition $false "find-orphaned-assets.ps1 executes cleanly" "Execution error: $_"
    }
}

# 38. Validate CI workflow linter scripts
Write-Host "`n38. Validating CI workflow linter scripts..." -ForegroundColor Yellow
$ciLintPs1 = Join-Path $repoRoot "scripts\lint-ci-workflows.ps1"
$ciLintSh = Join-Path $repoRoot "scripts\lint-ci-workflows.sh"

Assert-Condition (Test-Path $ciLintPs1) "scripts/lint-ci-workflows.ps1 exists" "scripts/lint-ci-workflows.ps1 not found"
Assert-Condition (Test-Path $ciLintSh) "scripts/lint-ci-workflows.sh exists" "scripts/lint-ci-workflows.sh not found"

if (Test-Path $ciLintPs1) {
    try {
        $ciOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $ciLintPs1 -RepoRoot $repoRoot -Strict -JsonOutput | ConvertFrom-Json
        Assert-Condition ($ciOut.status -eq "pass") "lint-ci-workflows.ps1 -Strict executes cleanly and returns pass ($($ciOut.status))" "lint-ci-workflows.ps1 -Strict reported failure or warning"
    } catch {
        Assert-Condition $false "lint-ci-workflows.ps1 executes cleanly" "Execution error: $_"
    }
}

# 39. Validate unified quality gates orchestrator scripts
Write-Host "`n39. Validating unified quality gates orchestrator scripts..." -ForegroundColor Yellow
$allGatesPs1 = Join-Path $repoRoot "scripts\run-all-gates.ps1"
$allGatesSh = Join-Path $repoRoot "scripts\run-all-gates.sh"

Assert-Condition (Test-Path $allGatesPs1) "scripts/run-all-gates.ps1 exists" "scripts/run-all-gates.ps1 not found"
Assert-Condition (Test-Path $allGatesSh) "scripts/run-all-gates.sh exists" "scripts/run-all-gates.sh not found"

if (Test-Path $allGatesPs1) {
    try {
        $gatesOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $allGatesPs1 -RepoRoot $repoRoot -Fast -JsonOutput | ConvertFrom-Json
        Assert-Condition ($gatesOut.status -eq "pass") "run-all-gates.ps1 executes cleanly and returns pass ($($gatesOut.status))" "run-all-gates.ps1 reported failure"
    } catch {
        Assert-Condition $false "run-all-gates.ps1 executes cleanly" "Execution error: $_"
    }
}

# 40. Validate test failure diagnostic scripts
Write-Host "`n40. Validating test failure diagnostic scripts..." -ForegroundColor Yellow
$failDiagPs1 = Join-Path $repoRoot "scripts\collect-test-failures.ps1"
$failDiagSh = Join-Path $repoRoot "scripts\collect-test-failures.sh"

Assert-Condition (Test-Path $failDiagPs1) "scripts/collect-test-failures.ps1 exists" "scripts/collect-test-failures.ps1 not found"
Assert-Condition (Test-Path $failDiagSh) "scripts/collect-test-failures.sh exists" "scripts/collect-test-failures.sh not found"

if (Test-Path $failDiagPs1) {
    try {
        $failOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $failDiagPs1 -RepoRoot $repoRoot -JsonOutput | ConvertFrom-Json
        Assert-Condition ($failOut.status -eq "pass") "collect-test-failures.ps1 executes cleanly and returns pass ($($failOut.status))" "collect-test-failures.ps1 reported failure"
    } catch {
        Assert-Condition $false "collect-test-failures.ps1 executes cleanly" "Execution error: $_"
    }
}

# 41. Validate startup benchmark scripts
Write-Host "`n41. Validating startup benchmark scripts..." -ForegroundColor Yellow
$benchPs1 = Join-Path $repoRoot "scripts\benchmark-startup.ps1"
$benchSh = Join-Path $repoRoot "scripts\benchmark-startup.sh"

Assert-Condition (Test-Path $benchPs1) "scripts/benchmark-startup.ps1 exists" "scripts/benchmark-startup.ps1 not found"
Assert-Condition (Test-Path $benchSh) "scripts/benchmark-startup.sh exists" "scripts/benchmark-startup.sh not found"

# 42. Validate feature specification inspector and scaffolding scripts
Write-Host "`n42. Validating feature specification inspector scripts..." -ForegroundColor Yellow
$inspectFeatPs1 = Join-Path $repoRoot "scripts\inspect-feature-specs.ps1"
$inspectFeatSh = Join-Path $repoRoot "scripts\inspect-feature-specs.sh"

Assert-Condition (Test-Path $inspectFeatPs1) "scripts/inspect-feature-specs.ps1 exists" "scripts/inspect-feature-specs.ps1 not found"
Assert-Condition (Test-Path $inspectFeatSh) "scripts/inspect-feature-specs.sh exists" "scripts/inspect-feature-specs.sh not found"

if (Test-Path $inspectFeatPs1) {
    try {
        $inspectRaw = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $repoRoot -JsonOutput).Trim()
        $jsonValid = ($inspectRaw -eq "[]") -or ($null -ne ($inspectRaw | ConvertFrom-Json))
        Assert-Condition $jsonValid "inspect-feature-specs.ps1 outputs valid JSON" "inspect-feature-specs.ps1 returned invalid JSON ($inspectRaw)"
        
        $conceptTmpl = Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md"
        Assert-Condition (Test-Path $conceptTmpl) "docs/templates/CONCEPT_TEMPLATE.md exists" "docs/templates/CONCEPT_TEMPLATE.md not found"

        $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $tempDir | Out-Null
        try {
            $newOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $tempDir -New -Id "FEAT-CORE-001" -Title "Domain Baseline" -Phase 1 -Scope "CORE" -JsonOutput | ConvertFrom-Json
            Assert-Condition ($newOut.status -eq "created" -and (Test-Path (Join-Path $tempDir $newOut.file))) "inspect-feature-specs.ps1 scaffolds new feature spec" "inspect-feature-specs.ps1 scaffolding failed"

            $conceptOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $tempDir -NewConcept -ConceptId "CONCEPT-CORE-001" -Title "Domain Concept" -Scope "CORE" -JsonOutput | ConvertFrom-Json
            Assert-Condition ($conceptOut.status -eq "created" -and (Test-Path (Join-Path $tempDir $conceptOut.file))) "inspect-feature-specs.ps1 scaffolds new concept draft" "inspect-feature-specs.ps1 concept scaffolding failed"

            $archiveOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $tempDir -ArchiveConcept "CONCEPT-CORE-001" -JsonOutput | ConvertFrom-Json
            Assert-Condition ($archiveOut.status -eq "archived" -and (Test-Path (Join-Path $tempDir $archiveOut.destination))) "inspect-feature-specs.ps1 archives concept draft" "inspect-feature-specs.ps1 concept archiving failed"

            $driftInit = & $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $tempDir -CheckDrift -UpdateState -JsonOutput | ConvertFrom-Json
            $driftSync = & $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $tempDir -CheckDrift -JsonOutput | ConvertFrom-Json
            Assert-Condition ($driftInit.status -eq "drift_detected" -and $driftSync.status -eq "synchronized" -and (Test-Path (Join-Path $tempDir "docs\.spec-state.json"))) "inspect-feature-specs.ps1 -CheckDrift and -UpdateState track spec hashes" "inspect-feature-specs.ps1 architecture drift tracking failed"
        } finally {
            if (Test-Path $tempDir) { Remove-Item -Path $tempDir -Recurse -Force }
        }
    } catch {
        Assert-Condition $false "inspect-feature-specs.ps1 executes cleanly" "Execution error: $_"
    }
}

# 43. Validate setup-agent-skills -InitDocs onboarding and Next-Gen LLM Governance invariants
Write-Host "`n43. Validating project onboarding (-InitDocs) and Next-Gen LLM Governance..." -ForegroundColor Yellow
$setupPs1 = Join-Path $repoRoot "scripts\setup-agent-skills.ps1"
$setupSh = Join-Path $repoRoot "scripts\setup-agent-skills.sh"
Assert-Condition (Test-Path $setupPs1) "scripts/setup-agent-skills.ps1 exists" "scripts/setup-agent-skills.ps1 not found"
Assert-Condition (Test-Path $setupSh) "scripts/setup-agent-skills.sh exists" "scripts/setup-agent-skills.sh not found"

$agentsContent = Get-Content -Path (Join-Path $repoRoot "AGENTS.md") -Raw -Encoding UTF8
Assert-Condition ($agentsContent -match 'MCP & External Tool Governance') "AGENTS.md enforces MCP & External Tool Governance (Local-First Priority)" "AGENTS.md missing MCP & External Tool Governance"
Assert-Condition ($controlContent -match 'Workspace:\s*"share"') "ask-control documents isolated parallel worktrees (Workspace: share)" "ask-control missing parallel worktree documentation"
Assert-Condition ($contractContent -match 'Accessibility \(a11y\)') "ask-contract-specialist documents UI/UX Design Tokens & Multimodal Accessibility (a11y)" "ask-contract-specialist missing UI/UX & Accessibility section"

if (Test-Path $setupPs1) {
    function Remove-SafeReparsePoint([string]$p) {
        $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if ($item) {
            if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                $item.Delete()
            } else {
                Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    # 43a. AGY-only project setup (-Client agy / -SkipCopilot -> _agents)
    $tempProj = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
    $tempReg43a = Join-Path ([System.IO.Path]::GetTempPath()) ("reg43a-" + [System.Guid]::NewGuid().ToString("N") + ".json")
    New-Item -ItemType Directory -Path $tempProj | Out-Null
    try {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1 -TargetProject $tempProj -InitDocs -SkipCopilot -RegistryPath $tempReg43a | Out-Null
        $exit43a = $LASTEXITCODE
        $hasInitArch = Test-Path (Join-Path $tempProj "ARCHITECTURE.md")
        $hasInitRoadmap = Test-Path (Join-Path $tempProj "docs\ROADMAP.md")
        $hasAgyLink = Test-Path (Join-Path $tempProj "_agents")
        $hasNoCopilotLink = -not (Test-Path (Join-Path $tempProj ".agents"))
        Assert-Condition ($exit43a -eq 0 -and $hasInitArch -and $hasInitRoadmap) "setup-agent-skills.ps1 -InitDocs scaffolds ARCHITECTURE.md and docs/ROADMAP.md" "setup-agent-skills.ps1 -InitDocs failed (exit=$exit43a)"
        Assert-Condition ($exit43a -eq 0 -and $hasAgyLink -and $hasNoCopilotLink) "AGY-only project setup creates _agents without .agents" "AGY-only project setup link mismatch (exit=$exit43a)"
    } finally {
        Remove-SafeReparsePoint (Join-Path $tempProj "_agents")
        if (Test-Path $tempProj) { Remove-Item -LiteralPath $tempProj -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path $tempReg43a) { Remove-Item -LiteralPath $tempReg43a -Force -ErrorAction SilentlyContinue }
    }

    # 43b. Copilot-only project setup (-Client copilot -> .agents + .github/copilot-instructions.md)
    $tempCopilotProj = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
    $tempReg43b = Join-Path ([System.IO.Path]::GetTempPath()) ("reg43b-" + [System.Guid]::NewGuid().ToString("N") + ".json")
    New-Item -ItemType Directory -Path $tempCopilotProj | Out-Null
    try {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1 -TargetProject $tempCopilotProj -Client copilot -RegistryPath $tempReg43b | Out-Null
        $exit43b = $LASTEXITCODE
        $hasDotAgents = Test-Path (Join-Path $tempCopilotProj ".agents\skills\ask-control\SKILL.md")
        $hasNoUnderscoreAgents = -not (Test-Path (Join-Path $tempCopilotProj "_agents"))
        $copilotFile = Join-Path $tempCopilotProj ".github\copilot-instructions.md"
        $copilotText = if (Test-Path $copilotFile) { Get-Content -LiteralPath $copilotFile -Raw -Encoding UTF8 } else { "" }
        Assert-Condition ($exit43b -eq 0 -and $hasDotAgents -and $hasNoUnderscoreAgents) "Copilot-only project setup creates .agents (and not _agents)" "Copilot-only project setup link mismatch (exit=$exit43b)"
        Assert-Condition ($copilotText -match '\./\.agents/scripts/' -and $copilotText -match '\.agents/skills/') "Provisioned .github/copilot-instructions.md resolves via .agents/" "Copilot instructions do not resolve via .agents/"
    } finally {
        Remove-SafeReparsePoint (Join-Path $tempCopilotProj ".agents")
        if (Test-Path $tempCopilotProj) { Remove-Item -LiteralPath $tempCopilotProj -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path $tempReg43b) { Remove-Item -LiteralPath $tempReg43b -Force -ErrorAction SilentlyContinue }
    }

    # 43c. Global User-Level setup (-Global -> ~/_agents for AGY and ~/.agents + Zero-Reload inlined instructions for Copilot)
    $tempHome = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $tempHome | Out-Null
    try {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1 -Global -UserHome $tempHome | Out-Null
        $hasUserAgy = Test-Path (Join-Path $tempHome "_agents\skills\ask-control\SKILL.md")
        $hasGeminiSkills = Test-Path (Join-Path $tempHome ".gemini\config\skills\ask-control\SKILL.md")
        $hasUserCopilot = Test-Path (Join-Path $tempHome ".agents\skills\ask-control\SKILL.md")
        $userInstrPath = Join-Path $tempHome ".copilot\instructions\agent-skills.instructions.md"
        $userInstrText = if (Test-Path $userInstrPath) { Get-Content -LiteralPath $userInstrPath -Raw -Encoding UTF8 } else { "" }
        Assert-Condition ($hasUserAgy -and $hasGeminiSkills) "Global user setup links ~/_agents and ~/.gemini/config/skills for AGY" "Global AGY ~/_agents setup failed"
        Assert-Condition ($hasUserCopilot -and ($userInstrText -match 'applyTo:\s*"\*\*/\*"') -and ($userInstrText -match 'Inner-Loop TDD') -and ($userInstrText -match '\.agents/skills/')) "Global user setup links ~/.agents and inlines Zero-Reload instructions for Copilot" "Global Copilot ~/.agents setup failed"
    } finally {
        Remove-SafeReparsePoint (Join-Path $tempHome ".gemini\config\skills")
        Remove-SafeReparsePoint (Join-Path $tempHome ".gemini\config\rules")
        Remove-SafeReparsePoint (Join-Path $tempHome "_agents")
        Remove-SafeReparsePoint (Join-Path $tempHome ".agents")
        if (Test-Path $tempHome) { Remove-Item -LiteralPath $tempHome -Recurse -Force -ErrorAction SilentlyContinue }
    }

    # 43d. Direct clone into <project>/.agents: parent project works cleanly (even with -Force), self-targeting rejects .agents/.agents
    $tempDirectProj = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
    $tempReg43d = Join-Path ([System.IO.Path]::GetTempPath()) ("reg43d-" + [System.Guid]::NewGuid().ToString("N") + ".json")
    $directDotAgents = Join-Path $tempDirectProj ".agents"
    New-Item -ItemType Directory -Path (Join-Path $directDotAgents "scripts") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $directDotAgents ".github") -Force | Out-Null
    Copy-Item -LiteralPath $setupPs1 -Destination (Join-Path $directDotAgents "scripts\setup-agent-skills.ps1") -Force
    Copy-Item -LiteralPath (Join-Path $repoRoot ".github\copilot-instructions.md") -Destination (Join-Path $directDotAgents ".github\copilot-instructions.md") -Force
    try {
        $clonedSetupPs1 = Join-Path $directDotAgents "scripts\setup-agent-skills.ps1"
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $clonedSetupPs1 -TargetProject $tempDirectProj -Client copilot -Force -RegistryPath $tempReg43d | Out-Null
        $exit43d = $LASTEXITCODE
        $hasHostInstr = Test-Path (Join-Path $tempDirectProj ".github\copilot-instructions.md")
        $stillHasSource = Test-Path $clonedSetupPs1
        $noNestedDotAgents = -not (Test-Path (Join-Path $directDotAgents ".agents"))
        Assert-Condition ($exit43d -eq 0 -and $hasHostInstr -and $stillHasSource -and $noNestedDotAgents) "Direct clone to .agents integrates into parent project without creating .agents/.agents" "Direct clone to .agents integration failed (exit=$exit43d)"

        $selfTargetFailed = $false
        try {
            & $psExe -NoProfile -ExecutionPolicy Bypass -File $clonedSetupPs1 -TargetProject $directDotAgents -Client copilot -RegistryPath $tempReg43d 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) { $selfTargetFailed = $true }
        } catch {
            $selfTargetFailed = $true
        }
        $stillNoNested = -not (Test-Path (Join-Path $directDotAgents ".agents"))
        Assert-Condition ($selfTargetFailed -and $stillNoNested) "setup-agent-skills.ps1 rejects -TargetProject pointing to .agents itself (prevents .agents/.agents)" "setup-agent-skills.ps1 allowed self-targeting .agents/.agents"
    } finally {
        if (Test-Path $tempDirectProj) { Remove-Item -LiteralPath $tempDirectProj -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path $tempReg43d) { Remove-Item -LiteralPath $tempReg43d -Force -ErrorAction SilentlyContinue }
    }

    # 43e. Direct clone into ~/.agents with trailing/forward slash in -UserHome and -Force preserves repo
    $tempDirectHome = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
    $directHomeAgents = Join-Path $tempDirectHome ".agents"
    New-Item -ItemType Directory -Path (Join-Path $directHomeAgents "scripts") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $directHomeAgents ".github") -Force | Out-Null
    Copy-Item -LiteralPath $setupPs1 -Destination (Join-Path $directHomeAgents "scripts\setup-agent-skills.ps1") -Force
    Copy-Item -LiteralPath (Join-Path $repoRoot ".github\copilot-instructions.md") -Destination (Join-Path $directHomeAgents ".github\copilot-instructions.md") -Force
    try {
        $clonedHomeSetupPs1 = Join-Path $directHomeAgents "scripts\setup-agent-skills.ps1"
        $slashHome = $tempDirectHome.Replace('\', '/') + '/'
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $clonedHomeSetupPs1 -Global -Client copilot -UserHome $slashHome -Force | Out-Null
        $hasGlobalInstr = Test-Path (Join-Path $tempDirectHome ".copilot\instructions\agent-skills.instructions.md")
        $stillHasHomeRepo = Test-Path $clonedHomeSetupPs1
        $noNestedHomeAgents = -not (Test-Path (Join-Path $directHomeAgents ".agents"))
        Assert-Condition ($hasGlobalInstr -and $stillHasHomeRepo -and $noNestedHomeAgents) "Direct clone to ~/.agents with -Global -Force and slash-normalized UserHome preserves repo" "Direct clone to ~/.agents global setup failed"
    } finally {
        if (Test-Path $tempDirectHome) { Remove-Item -LiteralPath $tempDirectHome -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# 44. Validate Shift-Left WorkingTree Guardrails (inline/2024 Safe-Rust) and Behavioral Trace Evals
Write-Host "`n44. Validating Shift-Left WorkingTree Guardrails & Behavioral Trace Evals..." -ForegroundColor Yellow
$tempRustDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $tempRustDir | Out-Null
try {
    git -C $tempRustDir init -q 2>$null
    $badRustFile = Join-Path $tempRustDir "lib.rs"
    [System.IO.File]::WriteAllText($badRustFile, "#[unsafe(no_mangle)]`r`npub fn demo() { let _x = unsafe { 42 }; }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $wtGuardOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $scanGuardPs1 -ScanPath $tempRustDir -WorkingTree -JsonOutput | ConvertFrom-Json
    Assert-Condition ($wtGuardOut.status -eq "fail" -and $wtGuardOut.violations_count -ge 2) "scan-guardrails.ps1 -WorkingTree catches unstaged inline unsafe and Rust 2024 #[unsafe(...)]" "scan-guardrails.ps1 -WorkingTree missed unstaged unsafe Rust constructs"
} finally {
    if (Test-Path $tempRustDir) { Remove-Item -LiteralPath $tempRustDir -Recurse -Force -ErrorAction SilentlyContinue }
}

$tempTrace = Join-Path ([System.IO.Path]::GetTempPath()) ("trace_" + [System.Guid]::NewGuid().ToString() + ".jsonl")
try {
    [System.IO.File]::WriteAllText($tempTrace, '{"case_id":"EVAL-GOV-001","tool_calls":[{"name":"run_command","arguments":{"CommandLine":"git status"}}]}' + "`n", (New-Object System.Text.UTF8Encoding($false)))
    $badTraceRaw = $null
    try {
        $badTraceRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runEvalsPs1 -CaseId "EVAL-GOV-001" -TranscriptPath $tempTrace -JsonOutput 2>$null
    } catch {}
    $badTraceObj = if ($badTraceRaw) { $badTraceRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $badTraceObj -and $badTraceObj.failed -eq 1) "run-evals.ps1 -TranscriptPath deterministically flags prohibited 'git status' on Profile 0" "run-evals.ps1 -TranscriptPath failed to catch prohibited action"
} finally {
    if (Test-Path $tempTrace) { Remove-Item -LiteralPath $tempTrace -Force -ErrorAction SilentlyContinue }
}

# 45. Validate code outline AST inspector scripts and next-gen LLM efficiency invariants
Write-Host "`n45. Validating code outline AST inspector scripts and next-gen LLM efficiency invariants..." -ForegroundColor Yellow
$outlinePs1 = Join-Path $repoRoot "scripts\get-code-outline.ps1"
$outlineSh = Join-Path $repoRoot "scripts\get-code-outline.sh"
Assert-Condition (Test-Path $outlinePs1) "scripts/get-code-outline.ps1 exists" "scripts/get-code-outline.ps1 not found"
Assert-Condition (Test-Path $outlineSh) "scripts/get-code-outline.sh exists" "scripts/get-code-outline.sh not found"

if (Test-Path $outlinePs1) {
    try {
        $outlineOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $outlinePs1 -Path $repoRoot -JsonOutput | ConvertFrom-Json
        Assert-Condition ($outlineOut.status -eq "pass") "get-code-outline.ps1 executes cleanly and outputs valid JSON" "get-code-outline.ps1 reported failure"
    } catch {
        Assert-Condition $false "get-code-outline.ps1 executes cleanly" "Execution error: $_"
    }
}

Assert-Condition ($agentsContent -match 'Surgical Edit First') "AGENTS.md enforces Surgical Edit First Invariant" "AGENTS.md missing Surgical Edit First Invariant"
Assert-Condition ($agentsContent -match 'Two-Zone Prompt Cache Architecture') "AGENTS.md enforces Two-Zone Prompt Cache Architecture" "AGENTS.md missing Two-Zone Prompt Cache Architecture"
Assert-Condition ($controlContent -match 'Thinking Budget Clamping') "ask-control enforces Thinking Budget Clamping" "ask-control missing Thinking Budget Clamping"
$modelTiersRaw = Get-Content -Path $modelTiersFile -Raw -Encoding UTF8
Assert-Condition ($modelTiersRaw -match 'thinking_budget_guardrail' -and $modelTiersRaw -match 'split_phase_profile_b') "model-tiers.json documents thinking budget guardrail and split-phase execution" "model-tiers.json missing efficiency guardrails"

# 46. Validate deferred formatting, prepare-commit hygiene, and AGY 24KB rule cap
Write-Host "`n46. Validating deferred formatting, prepare-commit hygiene, and AGY 24KB rule cap..." -ForegroundColor Yellow
$prepCommitPs1 = Join-Path $repoRoot "scripts\prepare-commit.ps1"
$prepCommitSh = Join-Path $repoRoot "scripts\prepare-commit.sh"
Assert-Condition (Test-Path $prepCommitPs1) "scripts/prepare-commit.ps1 exists" "scripts/prepare-commit.ps1 not found"
Assert-Condition (Test-Path $prepCommitSh) "scripts/prepare-commit.sh exists" "scripts/prepare-commit.sh not found"

$agentsBytes = (Get-Item (Join-Path $repoRoot "AGENTS.md")).Length
$subagentsBytes = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
Assert-Condition ($agentsBytes -le 24000 -and $subagentsBytes -le 24000) "AGENTS.md ($agentsBytes B) and rules/subagents.md ($subagentsBytes B) stay within AGY 24KB rule limit" "Rule file exceeds 24000 bytes (AGENTS=$agentsBytes, subagents=$subagentsBytes)"

$auditorSkillContent = Get-Content -Path (Join-Path $skillsDir "ask-skill-auditor\SKILL.md") -Raw -Encoding UTF8
Assert-Condition ($auditorSkillContent -match 'Rules A1' -and $auditorSkillContent -match 'CONVERGED & SATURATED' -and $auditorSkillContent -match 'Monotonic Audit Ratchet') "ask-skill-auditor enforces deterministic A1-A10 rules, anti-oscillation saturation gate, and monotonic self-audit" "ask-skill-auditor missing mandatory audit sections"
Assert-Condition ($auditorSkillContent -match 'Platform & Client Capability Alignment' -and $auditorSkillContent -match 'Antigravity' -and $auditorSkillContent -match 'Copilot CLI' -and $auditorSkillContent -match 'routine_task_thresholds' -and $auditorSkillContent -notmatch '\$4\.00/M|\$20\.00/M') "ask-skill-auditor audits AGY/Copilot CLI platform capabilities and resolves cost-guardrail thresholds dynamically from SSOT" "ask-skill-auditor missing platform capability alignment or still hardcodes static dollar thresholds"

$subagentsContent = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
$readmeCostContent = Get-Content -Path (Join-Path $repoRoot "README.md") -Raw -Encoding UTF8
Assert-Condition ($subagentsContent -match 'routine_task_thresholds' -and $subagentsContent -notmatch '\$4\.00/M|\$20\.00/M' -and $readmeCostContent -notmatch '\$4\.00/M|\$20\.00/M' -and $modelTiersData.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.threshold_mode -eq 'dynamic') "Cost-guardrail thresholds are managed dynamically in rules/model-tiers.json without hardcoded dollar prose in rules/subagents.md or README.md" "Static dollar thresholds found in rules/subagents.md or README.md, or threshold_mode is not 'dynamic' in rules/model-tiers.json"

$tempFmtDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $tempFmtDir | Out-Null
try {
    [System.IO.File]::WriteAllText((Join-Path $tempFmtDir "App.csproj"), "<Project Sdk=`"Microsoft.NET.Sdk`"></Project>`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $dotnetStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $tempFmtDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ([string]::IsNullOrEmpty($dotnetStack.lint_cmd) -and $dotnetStack.format_check_cmd -match 'dotnet format') "detect-tech-stack.ps1 separates dotnet format into format_check_cmd (fast inner-loop)" "detect-tech-stack.ps1 still couples dotnet format into lint_cmd"
    Remove-Item (Join-Path $tempFmtDir "App.csproj") -Force

    [System.IO.File]::WriteAllText((Join-Path $tempFmtDir "build.gradle.kts"), "plugins { id(`"com.diffplug.spotless`") }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $gradleStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $tempFmtDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($gradleStack.stack -eq "gradle" -and $gradleStack.build_cmd -match '-x spotlessCheck' -and $gradleStack.test_cmd -match '-x spotlessCheck' -and [string]::IsNullOrEmpty($gradleStack.lint_cmd) -and $gradleStack.format_check_cmd -match 'spotlessCheck') "detect-tech-stack.ps1 excludes spotlessCheck from Gradle build/test and defers it exclusively to format_check_cmd" "detect-tech-stack.ps1 failed to isolate Gradle spotlessCheck ($($gradleStack | ConvertTo-Json -Compress))"
    Remove-Item (Join-Path $tempFmtDir "build.gradle.kts") -Force

    $nonNativeRust = Join-Path $tempFmtDir "sample.rs"
    [System.IO.File]::WriteAllText($nonNativeRust, "pub fn ok() -> i32 { 1 }`n", (New-Object System.Text.UTF8Encoding($false)))
    $skipEolOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $scanGuardPs1 -ScanPath $tempFmtDir -SkipLineEndings -JsonOutput | ConvertFrom-Json
    Assert-Condition ($skipEolOut.status -eq "pass") "scan-guardrails.ps1 -SkipLineEndings defers line-ending check during inner-loop" "scan-guardrails.ps1 -SkipLineEndings failed on non-native EOL file"

    # Git repo tests for prepare-commit.ps1 (Windows target EOL = CRLF)
    $prepRepo = Join-Path $tempFmtDir "repo"
    New-Item -ItemType Directory -Path $prepRepo | Out-Null
    git -C $prepRepo init -q 2>$null
    git -C $prepRepo config user.email "test@example.com"
    git -C $prepRepo config user.name "Test User"
    git -C $prepRepo config core.autocrlf false

    $nativeCrlfFile = Join-Path $prepRepo "notes.md"
    $legacyLfFile = Join-Path $prepRepo "legacy.txt"
    [System.IO.File]::WriteAllText($nativeCrlfFile, "# Title`r`nLine 2`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText($legacyLfFile, "alpha`nbeta`n", (New-Object System.Text.UTF8Encoding($false)))
    git -C $prepRepo add notes.md legacy.txt
    git -C $prepRepo commit -q -m "chore: init"

    # 46a. Whitespace-only (LF) change on CRLF file -> detected and reverted cleanly
    [System.IO.File]::WriteAllText($nativeCrlfFile, "# Title`nLine 2`n", (New-Object System.Text.UTF8Encoding($false)))
    $wsDetect = $null
    try { $wsDetect = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -JsonOutput 2>$null | ConvertFrom-Json } catch {}
    Assert-Condition ($null -ne $wsDetect -and $wsDetect.status -eq "needs_decision" -and ($wsDetect.whitespace_only_files -contains "notes.md") -and [string]::IsNullOrEmpty($wsDetect.suggested_commit_message)) "prepare-commit.ps1 detects whitespace/EOL-only diff against HEAD and withholds commit message until clean" "prepare-commit.ps1 failed to detect whitespace-only diff or leaked draft message"

    $wsRevert = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -RevertWhitespaceOnly -JsonOutput | ConvertFrom-Json
    Assert-Condition ($wsRevert.status -eq "clean" -and ($wsRevert.reverted_whitespace_files -contains "notes.md")) "prepare-commit.ps1 -RevertWhitespaceOnly reverts noise diffs to HEAD" "prepare-commit.ps1 failed to revert whitespace-only diff"

    # 46b. Real edit + LF on CRLF file -> normalized automatically to CRLF on Windows under -Direct
    [System.IO.File]::WriteAllText($nativeCrlfFile, "# Title`nLine 2`nLine 3`n", (New-Object System.Text.UTF8Encoding($false)))
    $directRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -Direct -JsonOutput | ConvertFrom-Json
    $notesAfterDirect = [System.IO.File]::ReadAllText($nativeCrlfFile, [System.Text.Encoding]::UTF8)
    Assert-Condition ($directRes.status -eq "ready" -and $directRes.target_eol -eq "CRLF" -and $directRes.next_step -eq "execute_commit" -and ($directRes.normalized_files -contains "notes.md") -and $notesAfterDirect.Contains("`r`n") -and ($notesAfterDirect -notmatch '(?<!\r)\n')) "prepare-commit.ps1 -Direct normalizes unambiguous LF->CRLF on Windows and signals execute_commit" "prepare-commit.ps1 -Direct failed on unambiguous Windows CRLF normalization"

    # 46c. Ambiguous legacy LF file -> pauses for user decision even with -Direct until -ForceNormalize
    [System.IO.File]::WriteAllText($legacyLfFile, "alpha`nbeta`ngamma`n", (New-Object System.Text.UTF8Encoding($false)))
    $ambigRes = $null
    try { $ambigRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -Direct -JsonOutput 2>$null | ConvertFrom-Json } catch {}
    Assert-Condition ($null -ne $ambigRes -and $ambigRes.status -eq "needs_decision" -and ($ambigRes.ambiguous_files -contains "legacy.txt")) "prepare-commit.ps1 pauses for user decision on ambiguous legacy LF file on Windows" "prepare-commit.ps1 normalized ambiguous file without permission"

    $forceRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -Direct -ForceNormalize -JsonOutput | ConvertFrom-Json
    $legacyAfterForce = [System.IO.File]::ReadAllText($legacyLfFile, [System.Text.Encoding]::UTF8)
    Assert-Condition ($forceRes.status -eq "ready" -and ($forceRes.normalized_files -contains "legacy.txt") -and $legacyAfterForce.Contains("`r`n") -and ($legacyAfterForce -notmatch '(?<!\r)\n')) "prepare-commit.ps1 -ForceNormalize normalizes legacy LF->CRLF on Windows after confirmation" "prepare-commit.ps1 -ForceNormalize failed"

    # 46d. Governance/tooling mixed commit heuristic -> chore(tooling) (not feat(tests))
    git -C $prepRepo add notes.md legacy.txt
    git -C $prepRepo commit -q -m "chore: sync"
    New-Item -ItemType Directory -Path (Join-Path $prepRepo "scripts") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prepRepo ".gitattributes"), "* text=auto`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $prepRepo "AGENTS.md"), "# Agents`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $prepRepo "scripts\test-skills.ps1"), "Write-Host 'ok'`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $toolingRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -JsonOutput | ConvertFrom-Json
    Assert-Condition ($toolingRes.status -eq "ready" -and $toolingRes.suggested_commit_message -match '^chore\(tooling\): update \.gitattributes and 2 additional file\(s\)$') "prepare-commit.ps1 classifies dotfile+docs+scripts as chore(tooling) without blank leaf ($($toolingRes.suggested_commit_message))" "prepare-commit.ps1 misclassified governance/tooling commit or leaked blank leaf: $($toolingRes.suggested_commit_message)"

    # 46e. Project config overrides (.gitattributes eol=lf and .editorconfig end_of_line=lf) take precedence over OS-native CRLF on Windows
    Assert-Condition ($agentsContent -match 'OS-Native Line Endings Invariant') "AGENTS.md enforces OS-Native Line Endings Invariant" "AGENTS.md missing OS-Native Line Endings Invariant"
    $prepShRaw = Get-Content -Path $prepCommitSh -Raw -Encoding UTF8
    Assert-Condition ($prepShRaw -match 'is_text_file\(\)' -and $prepShRaw -match '\|json\|' -and $prepShRaw -match '\|xml\|') "prepare-commit.sh uses extension-based is_text_file allowlist matching prepare-commit.ps1" "prepare-commit.sh missing extension-based is_text_file allowlist"

    git -C $prepRepo add .gitattributes AGENTS.md scripts/test-skills.ps1
    git -C $prepRepo commit -q -m "chore: baseline"
    [System.IO.File]::WriteAllText((Join-Path $prepRepo ".gitattributes"), "* text=auto`r`n*.sh text eol=lf`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $prepRepo ".editorconfig"), "root = true`r`n[*.md]`r`nend_of_line = lf`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $prepRepo "scripts\build.sh"), "#!/usr/bin/env bash`necho ok`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $prepRepo "README.md"), "# Readme`r`nLine 2`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $prepRepo "default.txt"), "hello`nworld`n", (New-Object System.Text.UTF8Encoding($false)))
    $ovRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $prepRepo -Direct -JsonOutput | ConvertFrom-Json
    $shBytes = [System.IO.File]::ReadAllBytes((Join-Path $prepRepo "scripts\build.sh"))
    $mdBytes = [System.IO.File]::ReadAllBytes((Join-Path $prepRepo "README.md"))
    $defText = [System.IO.File]::ReadAllText((Join-Path $prepRepo "default.txt"), [System.Text.Encoding]::UTF8)
    $shIsLf = -not ($shBytes -contains 13)
    $mdIsLf = -not ($mdBytes -contains 13)
    $defIsCrlf = $defText.Contains("`r`n") -and ($defText -notmatch '(?<!\r)\n')
    Assert-Condition ($ovRes.status -eq "ready" -and $shIsLf -and $mdIsLf -and $defIsCrlf) "prepare-commit.ps1 and scan-guardrails.ps1 honor .gitattributes/.editorconfig EOL overrides while defaulting others to OS-native CRLF" "Project EOL override or OS-native default failed (status=$($ovRes.status), shLf=$shIsLf, mdLf=$mdIsLf, defCrlf=$defIsCrlf)"
} finally {
    if (Test-Path $tempFmtDir) { Remove-Item -LiteralPath $tempFmtDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 47. Validate scalar-safe single-line linting, inspect-feature-specs flags, and eval invariant coverage
Write-Host "`n47. Validating scalar-safe single-line linting, CLI flags, and eval coverage..." -ForegroundColor Yellow
$contractSkillContent = Get-Content -Path (Join-Path $skillsDir "ask-contract-specialist\SKILL.md") -Raw -Encoding UTF8
Assert-Condition ($contractSkillContent -match '-List\b' -and $contractSkillContent -match '--list\b' -and $contractSkillContent -notmatch 'ListAll|--list-all') "ask-contract-specialist uses valid -List/--list flags for inspect-feature-specs" "ask-contract-specialist contains invalid -ListAll/--list-all flag"

$runEvalsRaw = Get-Content -Path $runEvalsPs1 -Raw -Encoding UTF8
Assert-Condition ($runEvalsRaw -match 'targeted_test_first' -and $runEvalsRaw -match 'zero_git_on_read' -and $runEvalsRaw -match 'zero_test_execution_on_markdown') "run-evals.ps1 actively asserts targeted_test_first, zero_git_on_read, and zero_test_execution_on_markdown" "run-evals.ps1 missing active invariant checks"

$tempSingleDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $tempSingleDir | Out-Null
try {
    [System.IO.File]::WriteAllText((Join-Path $tempSingleDir "single.md"), "[broken](missing-target.md)", (New-Object System.Text.UTF8Encoding($false)))
    $lintDocsPs1 = Join-Path $repoRoot "scripts\lint-docs.ps1"
    $singleDocOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $lintDocsPs1 -RepoRoot $tempSingleDir -JsonOutput 2>$null
    $singleDocObj = if ($singleDocOut) { $singleDocOut | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $singleDocObj -and $singleDocObj.status -eq "fail" -and $singleDocObj.broken_links_count -eq 1) "lint-docs.ps1 handles 1-line markdown files safely (array-wrapped Get-Content)" "lint-docs.ps1 failed on 1-line markdown file ($singleDocOut)"

    $singleReqFile = Join-Path $tempSingleDir "REQUIREMENTS.md"
    [System.IO.File]::WriteAllText($singleReqFile, "### [REQ-CORE-001] Single line req (APPROVED)", (New-Object System.Text.UTF8Encoding($false)))
    $lintReqPs1 = Join-Path $repoRoot "scripts\lint-requirements.ps1"
    $singleReqOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $lintReqPs1 -RequirementsPath $tempSingleDir -JsonOutput 2>$null
    $singleReqObj = if ($singleReqOut) { $singleReqOut | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $singleReqObj -and $singleReqObj.status -eq "pass" -and $singleReqObj.defined_count -eq 1) "lint-requirements.ps1 handles 1-line requirement files safely (array-wrapped Get-Content)" "lint-requirements.ps1 failed on 1-line requirements file ($singleReqOut)"

    $unknownEvalFile = Join-Path $tempSingleDir "eval-unknown.json"
    [System.IO.File]::WriteAllText($unknownEvalFile, '{"eval_cases":[{"id":"EVAL-UNK-001","name":"Unknown Check","category":"governance","input":"test","expected":{"required_invariants":["nonexistent_invariant_xyz"]}}]}', (New-Object System.Text.UTF8Encoding($false)))
    $unkEvalRaw = $null
    try { $unkEvalRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $runEvalsPs1 -EvalFile $unknownEvalFile -JsonOutput 2>$null } catch {}
    $unkEvalObj = if ($unkEvalRaw) { $unkEvalRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $unkEvalObj -and $unkEvalObj.failed -eq 1) "run-evals.ps1 rejects unknown/unhandled required_invariants" "run-evals.ps1 silently passed an unknown required_invariant"

    New-Item -ItemType Directory -Path (Join-Path $tempSingleDir "src\object_mapper\domain") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tempSingleDir "src\App") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $tempSingleDir "src\lib.rs"), "pub fn hello() -> i32 { 1 }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $tempSingleDir "src\object_mapper\domain\model.rs"), "use crate::infrastructure::db;`r`npub fn bad() {}`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $tempSingleDir "src\App\App.csproj"), "<Project Sdk=`"Microsoft.NET.Sdk`"></Project>`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $tempSingleDir "secret.json"), ("{`"token`":`"ghp_" + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789`"}`r`n"), (New-Object System.Text.UTF8Encoding($false)))

    $outlinePsObj = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -JsonOutput -Path (Join-Path $tempSingleDir "src\lib.rs") | ConvertFrom-Json
    Assert-Condition ($outlinePsObj.status -eq "pass" -and ($outlinePsObj.files[0].signatures -match 'pub fn hello')) "get-code-outline.ps1 -JsonOutput handles flag-before-path and extracts signatures" "get-code-outline.ps1 flag-before-path failed"

    $objArchRaw = $null
    try { $objArchRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $cleanArchPs1 -TargetPath $tempSingleDir -JsonOutput 2>$null } catch {}
    $objArchObj = if ($objArchRaw) { $objArchRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $objArchObj -and $objArchObj.status -eq "fail" -and $objArchObj.violations[0].Type -eq "LayerBoundaryViolation") "lint-clean-architecture.ps1 scans object_mapper/domain with PascalCase JSON parity" "lint-clean-architecture.ps1 missed object_mapper/domain ($objArchRaw)"

    $secJsonRaw = $null
    try { $secJsonRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $scanGuardPs1 -ScanPath ($tempSingleDir + "\") -SkipLineEndings -JsonOutput 2>$null } catch {}
    $secJsonObj = if ($secJsonRaw) { $secJsonRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $secJsonObj -and $secJsonObj.status -eq "fail" -and ($secJsonObj.violations | Where-Object { $_.Rule -eq "SecretDetection" -and $_.File -match 'secret\.json' })) "scan-guardrails.ps1 handles trailing slash, .json secrets, and structured JSON parity" "scan-guardrails.ps1 missed .json secret ($secJsonRaw)"

    $nestedCsprojObj = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $tempSingleDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($nestedCsprojObj.stack -eq "dotnet") "detect-tech-stack.ps1 discovers nested .csproj up to depth 2" "detect-tech-stack.ps1 missed nested .csproj ($($nestedCsprojObj.stack))"

    $logFailRaw = $null
    try { $logFailRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\collect-test-failures.ps1") -LogText "FAIL UserMapperTests" -JsonOutput 2>$null } catch {}
    $logFailObj = if ($logFailRaw) { $logFailRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $logFailObj -and $logFailObj.failed_count -eq 1 -and $logFailObj.failures[0].TestName -eq "UserMapperTests") "collect-test-failures.ps1 -LogText extracts failed test diagnostics with PascalCase parity" "collect-test-failures.ps1 -LogText failed ($logFailRaw)"
} finally {
    if (Test-Path $tempSingleDir) { Remove-Item -LiteralPath $tempSingleDir -Recurse -Force -ErrorAction SilentlyContinue }
}

$readmeRaw = Get-Content -Path (Join-Path $repoRoot "README.md") -Raw -Encoding UTF8
Assert-Condition ($readmeRaw -match '5 consolidated specialist capability packs' -and $readmeRaw -notmatch '4 consolidated specialist capability packs') "README.md accurately lists 5 specialist capability packs" "README.md has stale specialist pack count"
Assert-Condition ($gitTroubleContent -match 'safety-snapshot-\*') "ask-git-troubleshooter documents safety-snapshot-* branch verification matching diagnose-git-state" "ask-git-troubleshooter snapshot verification mismatches diagnose-git-state"

# 48. Validate Clean Architecture word-boundary precision, staged whitespace revert, and doc alignment
Write-Host "`n48. Validating Clean Architecture word-boundary precision, staged whitespace revert, and doc alignment..." -ForegroundColor Yellow
$tempAuditDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path (Join-Path $tempAuditDir "domain") -Force | Out-Null
try {
    [System.IO.File]::WriteAllText((Join-Path $tempAuditDir "domain\Entity.rs"), "use uuid::Uuid;`r`nuse serde::Serialize;`r`npub struct Order { id: Uuid }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $uuidArchOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $cleanArchPs1 -TargetPath $tempAuditDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($uuidArchOut.status -eq "pass" -and $uuidArchOut.error_count -eq 0) "lint-clean-architecture.ps1 avoids false-positive substring matches on 'uuid' in domain/" "lint-clean-architecture.ps1 reported false positive on uuid import"

    # Staged whitespace-only diff revert via prepare-commit.ps1
    $stagedRepo = Join-Path $tempAuditDir "staged-repo"
    New-Item -ItemType Directory -Path $stagedRepo | Out-Null
    git -C $stagedRepo init -q 2>$null
    git -C $stagedRepo config user.email "test@example.com"
    git -C $stagedRepo config user.name "Test User"
    git -C $stagedRepo config core.autocrlf false
    $stagedDoc = Join-Path $stagedRepo "notes.md"
    [System.IO.File]::WriteAllText($stagedDoc, "# Notes`r`nLine 1`r`n", (New-Object System.Text.UTF8Encoding($false)))
    git -C $stagedRepo add notes.md
    git -C $stagedRepo commit -q -m "chore: init"
    [System.IO.File]::WriteAllText($stagedDoc, "# Notes`nLine 1`n", (New-Object System.Text.UTF8Encoding($false)))
    git -C $stagedRepo add notes.md
    $stagedRevRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $stagedRepo -RevertWhitespaceOnly -JsonOutput | ConvertFrom-Json
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $postGitStatus = (git -C $stagedRepo status --porcelain 2>$null)
    $ErrorActionPreference = $prevEap
    Assert-Condition ($stagedRevRes.status -eq "clean" -and ($stagedRevRes.reverted_whitespace_files -contains "notes.md") -and [string]::IsNullOrWhiteSpace($postGitStatus)) "prepare-commit.ps1 reverts staged whitespace-only diffs cleanly from HEAD" "prepare-commit.ps1 failed to revert staged whitespace-only diff ($postGitStatus)"

    $ciPosObj = & $psExe -NoProfile -ExecutionPolicy Bypass -File $ciLintPs1 $repoRoot -Strict -JsonOutput | ConvertFrom-Json
    Assert-Condition ($ciPosObj.status -eq "pass" -and $ciPosObj.workflows_count -ge 1) "lint-ci-workflows.ps1 accepts positional repo root argument" "lint-ci-workflows.ps1 positional arg failed"
} finally {
    if (Test-Path $tempAuditDir) { Remove-Item -LiteralPath $tempAuditDir -Recurse -Force -ErrorAction SilentlyContinue }
}

Assert-Condition ($gitTroubleContent -match 'OS-Native Line Endings Invariant' -and $gitTroubleContent -notmatch '\* text=auto eol=lf') "ask-git-troubleshooter aligns with OS-Native Line Endings Invariant" "ask-git-troubleshooter contradicts OS-Native Line Endings Invariant"
$archDocRaw = Get-Content -Path (Join-Path $repoRoot "ARCHITECTURE.md") -Raw -Encoding UTF8
Assert-Condition ($archDocRaw -match "$($rawEvals.eval_cases.Count)\s+Synthetic Scenario Benchmarks") "ARCHITECTURE.md benchmark count matches evals/eval-cases.json ($($rawEvals.eval_cases.Count))" "ARCHITECTURE.md benchmark count is stale"

# 49. Validate cross-OS spec drift stability, ROADMAP count, and single-gate failure detection
Write-Host "`n49. Validating cross-OS spec drift stability, ROADMAP count, and single-gate failure detection..." -ForegroundColor Yellow
$driftOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File $inspectFeatPs1 -RepoRoot $repoRoot -CheckDrift -JsonOutput | ConvertFrom-Json
Assert-Condition ($driftOut.status -eq "synchronized" -and $driftOut.drift_count -eq 0) "inspect-feature-specs.ps1 -CheckDrift is cross-OS synchronized (LF-normalized hashes)" "inspect-feature-specs.ps1 -CheckDrift reported drift: $($driftOut | ConvertTo-Json -Compress)"

$roadmapRaw = Get-Content -Path (Join-Path $repoRoot "docs\ROADMAP.md") -Raw -Encoding UTF8
Assert-Condition ($roadmapRaw -match '5 On-Demand Specialist Capability Packs') "docs/ROADMAP.md accurately lists 5 On-Demand Specialist Capability Packs" "docs/ROADMAP.md has stale specialist count"

$tempGateDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path (Join-Path $tempGateDir "domain") -Force | Out-Null
try {
    [System.IO.File]::WriteAllText((Join-Path $tempGateDir "domain\Bad.rs"), "use crate::infrastructure::db;`r`npub fn x() {}`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $failGateRaw = $null
    try { $failGateRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $allGatesPs1 -RepoRoot $tempGateDir -Fast -JsonOutput 2>$null } catch {}
    $failGateObj = if ($failGateRaw) { $failGateRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $failGateObj -and $failGateObj.status -eq "fail" -and $failGateObj.failed_gates -eq 1) "run-all-gates.ps1 detects single failing gate safely (PS 5.1 scalar array wrapping)" "run-all-gates.ps1 failed to report single failing gate ($failGateRaw)"

    $tempProtoDir = Join-Path $tempGateDir "proto-repo"
    New-Item -ItemType Directory -Path $tempProtoDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $tempProtoDir "test.proto"), "syntax = `"proto3`";`r`nmessage Item { string id = 1; string dup = 1; }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $protoRaw = $null
    try { $protoRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File $apiContractPs1 $tempProtoDir -JsonOutput 2>$null } catch {}
    $protoObj = if ($protoRaw) { $protoRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $protoObj -and $protoObj.status -eq "fail" -and ($protoObj.errors -join " ") -match 'Duplicate field tag') "lint-api-contracts.ps1 detects duplicate Protobuf field tags with positional repo root" "lint-api-contracts.ps1 missed duplicate Protobuf tag ($protoRaw)"

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    git -C $tempProtoDir init -q 2>$null
    git -C $tempProtoDir config user.email "test@example.com" 2>$null
    git -C $tempProtoDir config user.name "Test User" 2>$null
    git -C $tempProtoDir add test.proto 2>$null
    git -C $tempProtoDir commit -q -m "chore: init" 2>$null
    $ErrorActionPreference = $prevEap
    $cleanWtObj = & $psExe -NoProfile -ExecutionPolicy Bypass -File $scanGuardPs1 -ScanPath $tempProtoDir -WorkingTree -JsonOutput | ConvertFrom-Json
    Assert-Condition ($cleanWtObj.status -eq "pass" -and $cleanWtObj.scanned_files_count -eq 0) "scan-guardrails.ps1 -WorkingTree handles clean repo with 0 files safely" "scan-guardrails.ps1 -WorkingTree failed on 0 files"
} finally {
    if (Test-Path $tempGateDir) { Remove-Item -LiteralPath $tempGateDir -Recurse -Force -ErrorAction SilentlyContinue }
}

$badPwshChecks = @(Get-ChildItem -Path (Join-Path $repoRoot "scripts") -Filter "*.ps1" | Where-Object {
    $raw = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8
    $raw -match "WindowsApps\\\\pwsh\\\.exe"
})
Assert-Condition ($badPwshChecks.Count -eq 0) "All PowerShell scripts guard full WindowsApps Store-alias paths safely" "Legacy WindowsApps\\pwsh.exe regex found in: $($badPwshChecks.Name -join ', ')"

# 50. Validate parent-path-safe doc linting, non-word Clean Arch imports, and Bash parity hardening
Write-Host "`n50. Validating parent-path-safe doc linting, non-word Clean Arch imports, and Bash parity hardening..." -ForegroundColor Yellow
$tempHardeningDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
try {
    # 50a. lint-docs.ps1 scans markdown files when RepoRoot itself is under a '.agents' parent directory
    $nestedAgentsRepo = Join-Path $tempHardeningDir ".agents"
    $nestedIgnored = Join-Path $nestedAgentsRepo "node_modules"
    New-Item -ItemType Directory -Path $nestedIgnored -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $nestedAgentsRepo "README.md"), "# Root Doc`r`n[Missing](missing.md)`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $nestedIgnored "IGNORED.md"), "# Ignored`r`n[Bad](nope.md)`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $docsParentRaw = $null
    try { $docsParentRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-docs.ps1") -RepoRoot $nestedAgentsRepo -JsonOutput 2>$null } catch {}
    $docsParentObj = if ($docsParentRaw) { $docsParentRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $docsParentObj -and $docsParentObj.scanned_markdowns -eq 1 -and $docsParentObj.broken_links_count -eq 1) "lint-docs.ps1 scans repos residing under .agents/ while excluding nested node_modules/" "lint-docs.ps1 failed parent-path scoping ($docsParentRaw)"

    # 50b. lint-clean-architecture.ps1 catches non-word-prefixed forbidden_imports (e.g. @prisma/client)
    $scopedArchRepo = Join-Path $tempHardeningDir "scoped-arch"
    New-Item -ItemType Directory -Path (Join-Path $scopedArchRepo "domain") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $scopedArchRepo ".agent-lint.json"), '{"layer_boundaries":[{"layer":"domain","path_pattern":"(?i)(^|[\\\\/])domain[\\\\/]","forbidden_imports":["@prisma/client"],"message":"No Prisma in domain"}]}', (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $scopedArchRepo "domain\Order.ts"), "import { PrismaClient } from '@prisma/client';`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $scopedArchRaw = $null
    try { $scopedArchRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-clean-architecture.ps1") -TargetPath $scopedArchRepo -JsonOutput 2>$null } catch {}
    $scopedArchObj = if ($scopedArchRaw) { $scopedArchRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $scopedArchObj -and $scopedArchObj.status -eq "fail" -and $scopedArchObj.error_count -eq 1) "lint-clean-architecture.ps1 catches non-word-prefixed forbidden_imports (@prisma/client)" "lint-clean-architecture.ps1 missed @prisma/client violation ($scopedArchRaw)"

    # 50c. prepare-commit.ps1 -Direct normalizes .json EOL cleanly
    $jsonPrepRepo = Join-Path $tempHardeningDir "json-prep"
    New-Item -ItemType Directory -Path $jsonPrepRepo -Force | Out-Null
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    git -C $jsonPrepRepo init -q 2>$null
    git -C $jsonPrepRepo config user.email "test@example.com" 2>$null
    git -C $jsonPrepRepo config user.name "Test User" 2>$null
    git -C $jsonPrepRepo config core.autocrlf false 2>$null
    $ErrorActionPreference = $prevEap
    [System.IO.File]::WriteAllText((Join-Path $jsonPrepRepo "config.json"), "{`"ok`":true}`n", (New-Object System.Text.UTF8Encoding($false)))
    $jsonPrepObj = & $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $jsonPrepRepo -Direct -JsonOutput | ConvertFrom-Json
    Assert-Condition ($jsonPrepObj.status -eq "ready" -and $jsonPrepObj.normalized_count -eq 1) "prepare-commit.ps1 -Direct normalizes .json EOL cleanly" "prepare-commit.ps1 failed .json normalization"

    # 50d. lint-requirements.ps1 positional root + -NextId -Scope AUTH
    $reqScopeOut = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-requirements.ps1") $tempHardeningDir -NextId -Scope AUTH | Out-String).Trim()
    Assert-Condition ($reqScopeOut -eq "REQ-AUTH-001") "lint-requirements.ps1 accepts -NextId -Scope AUTH" "lint-requirements.ps1 failed -NextId -Scope AUTH: '$reqScopeOut'"

    # 50e. detect-models.ps1 detects ~/.gemini/antigravity-cli
    $agyHomeDir = Join-Path $tempHardeningDir "agy-home"
    New-Item -ItemType Directory -Path (Join-Path $agyHomeDir ".gemini\antigravity-cli") -Force | Out-Null
    $origUserProfile = $env:USERPROFILE
    $origHome = $env:HOME
    try {
        $env:USERPROFILE = $agyHomeDir
        $env:HOME = $agyHomeDir
        $agyOutObj = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath (Join-Path $tempHardeningDir "agy-cache.json") -Force | ConvertFrom-Json
        Assert-Condition ($agyOutObj.platform -eq "antigravity") "detect-models.ps1 detects ~/.gemini/antigravity-cli" "detect-models.ps1 missed ~/.gemini/antigravity-cli ($($agyOutObj.platform))"
    } finally {
        $env:USERPROFILE = $origUserProfile
        $env:HOME = $origHome
    }
} finally {
    if (Test-Path $tempHardeningDir) { Remove-Item -LiteralPath $tempHardeningDir -Recurse -Force -ErrorAction SilentlyContinue }
}

$prepShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\prepare-commit.sh") -Raw -Encoding UTF8
Assert-Condition ($prepShRaw -match 'is_text_file\(\)' -and $prepShRaw -match 'is_text_file "\$full_fmt"' -and $prepShRaw -match '\|json\|' -and $prepShRaw -match '\|xml\|' -and $prepShRaw -match '\|js\|') "prepare-commit.sh guards binary files during --format and detects .json/.xml/.js text files cleanly" "prepare-commit.sh missing is_text_file guard or extension allowlist parity"

$detectShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.sh") -Raw -Encoding UTF8
Assert-Condition ($detectShRaw -match '\.gemini/antigravity-cli') "detect-models.sh detects ~/.gemini/antigravity-cli (matching detect-models.ps1)" "detect-models.sh missing .gemini/antigravity-cli detection"

$reqShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\lint-requirements.sh") -Raw -Encoding UTF8
Assert-Condition ($reqShRaw -match '(?m)^\s*--scope\)') "lint-requirements.sh supports space-separated --scope flag" "lint-requirements.sh missing space-separated --scope support"

# 51. Validate FEAT-TOOL-002 Android & Kotlin Toolchain Guardrails (AC-1 through AC-7)
Write-Host "`n51. Validating FEAT-TOOL-002 Android & Kotlin Toolchain Guardrails..." -ForegroundColor Yellow
$tempAndroidDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
try {
    New-Item -ItemType Directory -Path (Join-Path $tempAndroidDir "domain") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tempAndroidDir "app\src\main\kotlin") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tempAndroidDir "app\src\test\kotlin") -Force | Out-Null

    # AC-1: Android Gradle Plugin detection
    [System.IO.File]::WriteAllText((Join-Path $tempAndroidDir "build.gradle.kts"), "plugins { id(`"com.android.library`") }`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $agpStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $tempAndroidDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($agpStack.stack -eq "android-gradle" -and $agpStack.build_cmd -match 'compileDebugUnitTestSources' -and $agpStack.build_cmd -notmatch 'testDebugUnitTestClasses' -and $agpStack.test_cmd -match 'testDebugUnitTest') "FEAT-TOOL-002 AC-1: detect-tech-stack.ps1 detects Android Gradle Plugin with compileDebugUnitTestSources and testDebugUnitTest" "FEAT-TOOL-002 AC-1 failed: $($agpStack | ConvertTo-Json -Compress)"

    # AC-2: Kotlin Clean Architecture violation
    [System.IO.File]::WriteAllText((Join-Path $tempAndroidDir "domain\StyleRepo.kt"), "import android.database.Cursor`r`nclass StyleRepo`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $ktArchRaw = $null
    try { $ktArchRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-clean-architecture.ps1") -TargetPath $tempAndroidDir -JsonOutput 2>$null } catch {}
    $ktArchObj = if ($ktArchRaw) { $ktArchRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $ktArchObj -and $ktArchObj.status -eq "fail" -and $ktArchObj.error_count -ge 1) "FEAT-TOOL-002 AC-2: lint-clean-architecture.ps1 blocks android.database.Cursor in domain/" "FEAT-TOOL-002 AC-2 failed ($ktArchRaw)"

    # AC-3: Kotlin AST code outline
    [System.IO.File]::WriteAllText((Join-Path $tempAndroidDir "app\src\main\kotlin\StyleUi.kt"), "@Composable`r`nfun StyleBadge(modifier: Modifier = Modifier) {`r`n}`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $ktOutline = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $tempAndroidDir "app\src\main\kotlin\StyleUi.kt") -RepoRoot $tempAndroidDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($ktOutline.files.Count -eq 1 -and $ktOutline.files[0].signatures.Count -ge 1) "FEAT-TOOL-002 AC-3: get-code-outline.ps1 extracts Kotlin/@Composable signatures" "FEAT-TOOL-002 AC-3 failed"

    # AC-6: lint-android-contracts detects CursorLeak and MissingNotifyChange
    [System.IO.File]::WriteAllText((Join-Path $tempAndroidDir "app\src\main\kotlin\BadProvider.kt"), "class BadProvider : ContentProvider() {`r`n  override fun insert(uri: Uri, v: ContentValues?) {`r`n    val c = contentResolver.query(uri, null, null, null, null)`r`n  }`r`n}`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $androidLintRaw = $null
    try { $androidLintRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-android-contracts.ps1") -ProjectRoot $tempAndroidDir -JsonOutput 2>$null } catch {}
    $androidLintObj = if ($androidLintRaw) { $androidLintRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $androidLintObj -and $androidLintObj.status -eq "fail" -and $androidLintObj.errors.Count -ge 2) "FEAT-TOOL-002 AC-6: lint-android-contracts.ps1 flags CursorLeak and MissingNotifyChange" "FEAT-TOOL-002 AC-6 failed ($androidLintRaw)"

    # AC-4 & AC-5: Manifest code-gate regex & Gradle JUnit XML discovery
    $fgRaw = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
    Assert-Condition ($fgRaw -match 'AndroidManifest\\\.xml' -and $fgRaw -match 'androidTest') "FEAT-TOOL-002 AC-4: run-fast-gate.ps1 includes AndroidManifest.xml and androidTest discovery" "FEAT-TOOL-002 AC-4 failed"
    $ctfRaw = Get-Content -Path (Join-Path $repoRoot "scripts\collect-test-failures.ps1") -Raw -Encoding UTF8
    $covRaw = Get-Content -Path (Join-Path $repoRoot "scripts\check-test-coverage.ps1") -Raw -Encoding UTF8
    Assert-Condition ($ctfRaw -match 'build/test-results' -and $covRaw -match 'jacoco') "FEAT-TOOL-002 AC-5: Gradle JUnit XML and JaCoCo XML auto-discovery enabled" "FEAT-TOOL-002 AC-5 failed"

    # AC-7: .ps1 / .sh parity for lint-android-contracts
    Assert-Condition (Test-Path (Join-Path $repoRoot "scripts\lint-android-contracts.sh")) "FEAT-TOOL-002 AC-7: lint-android-contracts.sh parity script exists" "FEAT-TOOL-002 AC-7 failed"
} finally {
    if (Test-Path $tempAndroidDir) { Remove-Item -LiteralPath $tempAndroidDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 52. Validate FEAT-TOOL-003 C++ (MinGW/MSVC) & Qt / QtQuick (QML) Toolchain Guardrails (AC-1 through AC-7)
Write-Host "`n52. Validating FEAT-TOOL-003 C++/Qt/QML Toolchain Guardrails..." -ForegroundColor Yellow
$tempCppDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
try {
    New-Item -ItemType Directory -Path (Join-Path $tempCppDir "domain") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tempCppDir "src") -Force | Out-Null

    # AC-1: CMake MinGW detection
    [System.IO.File]::WriteAllText((Join-Path $tempCppDir "CMakeLists.txt"), "cmake_minimum_required(VERSION 3.20)`n# MinGW toolchain`nproject(QtApp)`n", (New-Object System.Text.UTF8Encoding($false)))
    $cmakeStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $tempCppDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($cmakeStack.stack -eq "cmake-mingw" -and $cmakeStack.language -eq "cpp" -and $cmakeStack.test_cmd -match 'ctest') "FEAT-TOOL-003 AC-1: detect-tech-stack.ps1 detects CMake MinGW and ctest" "FEAT-TOOL-003 AC-1 failed: $($cmakeStack | ConvertTo-Json -Compress)"

    # AC-2: C++/QML Clean Architecture violation
    [System.IO.File]::WriteAllText((Join-Path $tempCppDir "domain\Engine.hpp"), "#include <QtQuick/QQuickItem>`nclass Engine {};`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $cppArchRaw = $null
    try { $cppArchRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-clean-architecture.ps1") -TargetPath $tempCppDir -JsonOutput 2>$null } catch {}
    $cppArchObj = if ($cppArchRaw) { $cppArchRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $cppArchObj -and $cppArchObj.status -eq "fail" -and $cppArchObj.error_count -ge 1) "FEAT-TOOL-003 AC-2: lint-clean-architecture.ps1 blocks QtQuick in domain/" "FEAT-TOOL-003 AC-2 failed ($cppArchRaw)"

    # AC-3: C++/QML AST code outline
    [System.IO.File]::WriteAllText((Join-Path $tempCppDir "src\MainView.qml"), "import QtQuick`r`nItem {`r`n  property string title: ''`r`n  function refresh() {}`r`n}`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $qmlOutline = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $tempCppDir "src\MainView.qml") -RepoRoot $tempCppDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($qmlOutline.files.Count -eq 1 -and $qmlOutline.files[0].signatures.Count -ge 2) "FEAT-TOOL-003 AC-3: get-code-outline.ps1 extracts QML component, property, and function signatures" "FEAT-TOOL-003 AC-3 failed"

    # AC-6: lint-cpp-qt-contracts detects MissingQObjectMacro and Qt6ConnectionsSyntax
    [System.IO.File]::WriteAllText((Join-Path $tempCppDir "src\BadVm.hpp"), "class BadVm : public QObject {`r`n  Q_PROPERTY(int count READ count)`r`n};`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $tempCppDir "src\BadConn.qml"), "Connections {`r`n  onClicked: console.log('hi')`r`n}`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $cppQtRaw = $null
    try { $cppQtRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.ps1") -ProjectRoot $tempCppDir -JsonOutput 2>$null } catch {}
    $cppQtObj = if ($cppQtRaw) { $cppQtRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $cppQtObj -and $cppQtObj.status -eq "fail" -and $cppQtObj.errors.Count -ge 3) "FEAT-TOOL-003 AC-6: lint-cpp-qt-contracts.ps1 flags MissingQObjectMacro, MissingNotifySignal, and Qt6ConnectionsSyntax" "FEAT-TOOL-003 AC-6 failed ($cppQtRaw)"

    # AC-4, AC-5, AC-7 checks
    $fgRaw = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
    Assert-Condition ($fgRaw -match '\|qml\|' -and $fgRaw -match 'tst_\.') "FEAT-TOOL-003 AC-4: run-fast-gate.ps1 supports .qml and C++/QML test discovery" "FEAT-TOOL-003 AC-4 failed"
    $ctfRaw = Get-Content -Path (Join-Path $repoRoot "scripts\collect-test-failures.ps1") -Raw -Encoding UTF8
    $covRaw = Get-Content -Path (Join-Path $repoRoot "scripts\check-test-coverage.ps1") -Raw -Encoding UTF8
    Assert-Condition ($ctfRaw -match 'Testing' -and $covRaw -match 'coverage') "FEAT-TOOL-003 AC-5: CTest/QTest XML and coverage.info discovery enabled" "FEAT-TOOL-003 AC-5 failed"
    Assert-Condition (Test-Path (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.sh")) "FEAT-TOOL-003 AC-7: lint-cpp-qt-contracts.sh parity script exists" "FEAT-TOOL-003 AC-7 failed"
} finally {
    if (Test-Path $tempCppDir) { Remove-Item -LiteralPath $tempCppDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 53. Validate FEAT-TOOL-004 Deterministic Toolchain Gap Detection (AC-1 through AC-5)
Write-Host "`n53. Validating FEAT-TOOL-004 Toolchain Gap Detection..." -ForegroundColor Yellow
$tempGapDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
try {
    New-Item -ItemType Directory -Path (Join-Path $tempGapDir "lib") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $tempGapDir "lib\main.dart"), "void main() {}`r`n", (New-Object System.Text.UTF8Encoding($false)))

    # AC-1: Unsupported stack emits support_level = unsupported
    $dartStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $tempGapDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($dartStack.stack -eq "unknown" -and $dartStack.language -eq "dart" -and $dartStack.support_level -eq "unsupported") "FEAT-TOOL-004 AC-1: detect-tech-stack.ps1 flags unsupported dart stack" "FEAT-TOOL-004 AC-1 failed: $($dartStack | ConvertTo-Json -Compress)"

    # AC-2: run-fast-gate emits [ToolchainGap] warning on unsupported stack
    $gapGate = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -ProjectRoot $tempGapDir -JsonOutput | ConvertFrom-Json
    Assert-Condition (($gapGate.warnings -join "`n") -match '\[ToolchainGap\]') "FEAT-TOOL-004 AC-2: run-fast-gate.ps1 emits [ToolchainGap] warning for unsupported stack" "FEAT-TOOL-004 AC-2 failed"

    # AC-3: Docs-only repo has support_level = full and zero [ToolchainGap] warnings
    $docsOnlyDir = Join-Path $tempGapDir "docs-only"
    New-Item -ItemType Directory -Path $docsOnlyDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $docsOnlyDir "README.md"), "# Docs`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $docsStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $docsOnlyDir -JsonOutput | ConvertFrom-Json
    $docsGate = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -ProjectRoot $docsOnlyDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($docsStack.support_level -eq "full" -and (($docsGate.warnings -join "`n") -notmatch '\[ToolchainGap\]')) "FEAT-TOOL-004 AC-3: Docs-only repo produces zero [ToolchainGap] warnings" "FEAT-TOOL-004 AC-3 failed"

    # AC-4 & AC-5: Reactive rule & .sh parity
    $ctrlRaw = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8
    $fgShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\run-fast-gate.sh") -Raw -Encoding UTF8
    Assert-Condition ($ctrlRaw -match '\[ToolchainGap\]' -and $fgShRaw -match '\[ToolchainGap\]') "FEAT-TOOL-004 AC-4/AC-5: Reactive rule and Bash parity verified" "FEAT-TOOL-004 AC-4/AC-5 failed"
} finally {
    if (Test-Path $tempGapDir) { Remove-Item -LiteralPath $tempGapDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 54. Validate Kotlin Multiplatform (KMP) & Kotlin Desktop Toolchain Support
Write-Host "`n54. Validating Kotlin Multiplatform (KMP) & Kotlin Desktop Toolchain Support..." -ForegroundColor Yellow
$tempKmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
try {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    # 54a. KMP with jvm("desktop") (Compose Multiplatform Desktop) must NOT use 'classes' task
    $kmpDesktopDir = Join-Path $tempKmpDir "kmp-desktop"
    New-Item -ItemType Directory -Path (Join-Path $kmpDesktopDir "composeApp\src\commonMain\kotlin\domain") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $kmpDesktopDir "composeApp\src\desktopTest\kotlin") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $kmpDesktopDir "composeApp\build\generated\domain") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $kmpDesktopDir "composeApp\build\reports\kover") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $kmpDesktopDir "settings.gradle.kts"), "rootProject.name = `"DesktopApp`"`r`ninclude(`":composeApp`")`r`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $kmpDesktopDir "composeApp\build.gradle.kts"), "plugins {`r`n  kotlin(`"multiplatform`")`r`n  id(`"org.jetbrains.compose`")`r`n  id(`"com.diffplug.spotless`")`r`n}`r`nkotlin {`r`n  jvm(`"desktop`")`r`n}`r`n", $utf8NoBom)
    $kmpDesktopStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $kmpDesktopDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpDesktopStack.stack -eq "kmp-gradle" -and $kmpDesktopStack.language -eq "kotlin" -and $kmpDesktopStack.build_cmd -match 'desktopMainClasses desktopTestClasses' -and $kmpDesktopStack.build_cmd -notmatch '\bclasses\b' -and $kmpDesktopStack.test_cmd -match 'desktopTest' -and $kmpDesktopStack.test_filter_syntax -match 'desktopTest --tests \{filter\}') "KMP Desktop (jvm('desktop')) uses desktopMainClasses/desktopTestClasses/desktopTest without nonexistent 'classes' task" "KMP Desktop detection failed: $($kmpDesktopStack | ConvertTo-Json -Compress)"

    # 54b. KMP with default jvm() target
    $kmpJvmDir = Join-Path $tempKmpDir "kmp-jvm"
    New-Item -ItemType Directory -Path $kmpJvmDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $kmpJvmDir "build.gradle.kts"), "plugins {`r`n  id(`"org.jetbrains.kotlin.multiplatform`")`r`n}`r`nkotlin {`r`n  jvm()`r`n}`r`n", $utf8NoBom)
    $kmpJvmStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $kmpJvmDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpJvmStack.stack -eq "kmp-gradle" -and $kmpJvmStack.language -eq "kotlin" -and $kmpJvmStack.build_cmd -match 'jvmMainClasses jvmTestClasses' -and $kmpJvmStack.build_cmd -notmatch '\bclasses\b' -and $kmpJvmStack.test_cmd -match 'jvmTest') "KMP JVM (jvm()) uses jvmMainClasses/jvmTestClasses/jvmTest without nonexistent 'classes' task" "KMP JVM detection failed: $($kmpJvmStack | ConvertTo-Json -Compress)"

    # 54c. KMP with Android + Desktop prefers desktop JVM target without failing on 'classes'
    $kmpHybridDir = Join-Path $tempKmpDir "kmp-hybrid"
    New-Item -ItemType Directory -Path $kmpHybridDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $kmpHybridDir "build.gradle.kts"), "plugins {`r`n  kotlin(`"multiplatform`")`r`n  id(`"com.android.application`")`r`n}`r`nkotlin {`r`n  androidTarget()`r`n  jvm(`"desktop`")`r`n}`r`n", $utf8NoBom)
    $kmpHybridStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $kmpHybridDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpHybridStack.stack -eq "kmp-gradle" -and $kmpHybridStack.build_cmd -match 'desktopMainClasses desktopTestClasses' -and $kmpHybridStack.test_cmd -match 'desktopTest' -and $kmpHybridStack.lint_cmd -match 'lintDebug') "KMP Android+Desktop detects kmp-gradle, desktop target tasks, and lintDebug" "KMP Android+Desktop detection failed: $($kmpHybridStack | ConvertTo-Json -Compress)"

    # 54c-2. KMP with Android + iOS (no JVM target) uses compileDebugUnitTestSources (never nonexistent testDebugUnitTestClasses)
    $kmpAndroidIosDir = Join-Path $tempKmpDir "kmp-android-ios"
    New-Item -ItemType Directory -Path $kmpAndroidIosDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $kmpAndroidIosDir "build.gradle.kts"), "plugins {`r`n  kotlin(`"multiplatform`")`r`n  id(`"com.android.library`")`r`n}`r`nkotlin {`r`n  androidTarget()`r`n  iosArm64()`r`n}`r`n", $utf8NoBom)
    $kmpAndroidIosStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $kmpAndroidIosDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpAndroidIosStack.stack -eq "kmp-gradle" -and $kmpAndroidIosStack.build_cmd -match 'compileDebugUnitTestSources' -and $kmpAndroidIosStack.build_cmd -notmatch 'testDebugUnitTestClasses' -and $kmpAndroidIosStack.test_cmd -match 'testDebugUnitTest' -and $kmpAndroidIosStack.lint_cmd -match 'lintDebug') "KMP Android+iOS (no JVM target) uses compileDebugUnitTestSources without nonexistent testDebugUnitTestClasses" "KMP Android+iOS detection failed: $($kmpAndroidIosStack | ConvertTo-Json -Compress)"

    # 54d. KMP Native/iOS-only (no JVM/Android) falls back to assemble / allTests (never 'classes')
    $kmpNativeDir = Join-Path $tempKmpDir "kmp-native"
    New-Item -ItemType Directory -Path $kmpNativeDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $kmpNativeDir "build.gradle.kts"), "plugins {`r`n  kotlin(`"multiplatform`")`r`n}`r`nkotlin {`r`n  iosArm64()`r`n}`r`n", $utf8NoBom)
    $kmpNativeStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $kmpNativeDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpNativeStack.stack -eq "kmp-gradle" -and $kmpNativeStack.build_cmd -match '\bassemble\b' -and $kmpNativeStack.build_cmd -notmatch '\bclasses\b' -and $kmpNativeStack.test_cmd -match '\ballTests\b') "KMP Native-only uses assemble and allTests without 'classes'" "KMP Native detection failed: $($kmpNativeStack | ConvertTo-Json -Compress)"

    # 54e. Single-platform Kotlin Desktop (kotlin('jvm') + Compose) retains standard Gradle tasks
    $ktDesktopJvmDir = Join-Path $tempKmpDir "kotlin-desktop-jvm"
    New-Item -ItemType Directory -Path $ktDesktopJvmDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $ktDesktopJvmDir "build.gradle.kts"), "plugins {`r`n  kotlin(`"jvm`")`r`n  id(`"org.jetbrains.compose`")`r`n}`r`n", $utf8NoBom)
    $ktDesktopJvmStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $ktDesktopJvmDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($ktDesktopJvmStack.stack -eq "gradle" -and $ktDesktopJvmStack.language -eq "kotlin" -and $ktDesktopJvmStack.build_cmd -match 'classes testClasses' -and $ktDesktopJvmStack.test_cmd -match '\btest\b') "Single-platform Kotlin Desktop (kotlin('jvm') + Compose) keeps standard classes/testClasses/test tasks" "Single-platform Kotlin Desktop detection failed: $($ktDesktopJvmStack | ConvertTo-Json -Compress)"

    # 54f. Kotlin Multiplatform expect/actual code outline, Clean Arch desktop rules & build/ exclusion, KMP test skip, and Kover XML coverage
    $expectFile = Join-Path $kmpDesktopDir "composeApp\src\commonMain\kotlin\Platform.kt"
    [System.IO.File]::WriteAllText($expectFile, "expect class PlatformDriver`r`nexpect suspend fun loadPlatformName(): String`r`n", $utf8NoBom)
    $kmpOutline = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path $expectFile -RepoRoot $kmpDesktopDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpOutline.files.Count -eq 1 -and $kmpOutline.files[0].signatures.Count -ge 2) "get-code-outline.ps1 extracts Kotlin Multiplatform expect/actual declarations" "get-code-outline.ps1 missed expect/actual declarations"

    [System.IO.File]::WriteAllText((Join-Path $kmpDesktopDir "composeApp\build\generated\domain\Gen.kt"), "import javax.swing.JFrame`r`nclass Gen`r`n", $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $kmpDesktopDir "composeApp\src\commonMain\kotlin\domain\Model.kt"), "import org.jetbrains.compose.resources.DrawableResource`r`nclass Model`r`n", $utf8NoBom)
    $kmpArchRaw = $null
    try { $kmpArchRaw = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-clean-architecture.ps1") -TargetPath $kmpDesktopDir -JsonOutput 2>$null } catch {}
    $kmpArchObj = if ($kmpArchRaw) { $kmpArchRaw | ConvertFrom-Json } else { $null }
    Assert-Condition ($null -ne $kmpArchObj -and $kmpArchObj.status -eq "fail" -and $kmpArchObj.error_count -eq 1) "lint-clean-architecture.ps1 blocks org.jetbrains.compose in domain/ and ignores generated build/ files" "lint-clean-architecture.ps1 KMP check failed ($kmpArchRaw)"

    [System.IO.File]::WriteAllText((Join-Path $kmpDesktopDir "composeApp\src\desktopTest\kotlin\UiHarness.kt"), "@Composable`r`nfun TestHarness() {}`r`n", $utf8NoBom)
    $kmpContract = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-android-contracts.ps1") -ProjectRoot $kmpDesktopDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($kmpContract.status -eq "pass" -and $kmpContract.warnings.Count -eq 0) "lint-android-contracts.ps1 skips KMP desktopTest/commonTest source sets" "lint-android-contracts.ps1 did not skip KMP desktopTest ($($kmpContract | ConvertTo-Json -Compress))"

    [System.IO.File]::WriteAllText((Join-Path $kmpDesktopDir "composeApp\build\reports\kover\report.xml"), "<report name=`"kover`"><counter type=`"LINE`" missed=`"10`" covered=`"90`"/></report>`r`n", $utf8NoBom)
    $koverCov = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\check-test-coverage.ps1") -RepoRoot $kmpDesktopDir -Threshold 80 -JsonOutput | ConvertFrom-Json
    Assert-Condition ($koverCov.status -eq "pass" -and $koverCov.format -eq "kover" -and $koverCov.line_coverage_pct -eq 90) "check-test-coverage.ps1 discovers and parses Kover XML reports" "check-test-coverage.ps1 Kover check failed ($($koverCov | ConvertTo-Json -Compress))"
} finally {
    if (Test-Path $tempKmpDir) { Remove-Item -LiteralPath $tempKmpDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 55. Validating FEAT-CLI-001 Dual-Client CLI Evolution, Current AGY Models, PreToolUse Hooks & Audit Ratchet
Write-Host "`n55. Validating FEAT-CLI-001 Dual-Client CLI Evolution, PreToolUse Hooks & Audit Ratchet..." -ForegroundColor Yellow

# 55a. Audit Ratchet: every scripts/*.ps1 must appear in README.md and match ARCHITECTURE.md count
$allPs1Scripts = @(Get-ChildItem -Path (Join-Path $repoRoot "scripts") -Filter "*.ps1" -File | ForEach-Object { $_.BaseName })
$readmeText55 = Get-Content -Path (Join-Path $repoRoot "README.md") -Raw -Encoding UTF8
$missingReadmeScripts = @($allPs1Scripts | Where-Object { $readmeText55 -notmatch [regex]::Escape("$_.ps1") })
Assert-Condition ($missingReadmeScripts.Count -eq 0) "README.md documents all $($allPs1Scripts.Count) script pairs" "README.md missing script entries: $($missingReadmeScripts -join ', ')"

$archText55 = Get-Content -Path (Join-Path $repoRoot "ARCHITECTURE.md") -Raw -Encoding UTF8
Assert-Condition ($archText55 -match "\b$($allPs1Scripts.Count)\s+dual-platform script pairs") "ARCHITECTURE.md script count matches actual ($($allPs1Scripts.Count) pairs)" "ARCHITECTURE.md script pair count is out of sync (expected $($allPs1Scripts.Count))"

$ragPs1 = Get-Content -Path (Join-Path $repoRoot "scripts\run-all-gates.ps1") -Raw -Encoding UTF8
$ragSh = Get-Content -Path (Join-Path $repoRoot "scripts\run-all-gates.sh") -Raw -Encoding UTF8
Assert-Condition ($ragPs1 -match 'Requirements Scoped IDs & Non-Duplication' -and $ragSh -match 'Requirements Scoped IDs & Non-Duplication' -and $ragSh -notmatch 'Requirements Scoped IDs & Integrity') "run-all-gates.ps1 and run-all-gates.sh share identical gate names" "run-all-gates gate name drift detected"

# 55b. AC-1: Current AGY 1.5.18 model lineup & Copilot multi-agent parity in model-tiers.json
$mtRaw55 = Get-Content -Path $modelTiersFile -Raw -Encoding UTF8
$mtObj55 = $mtRaw55 | ConvertFrom-Json
$hasCurrentAgyModels = ($mtRaw55 -match 'gemini-4-neon-high' -and $mtRaw55 -match 'gemini-4-carbon-medium' -and $mtRaw55 -match 'gemini-pro-orchestrator-neon' -and $mtRaw55 -notmatch 'gemini-4-pro-high' -and $mtRaw55 -notmatch 'gemini-4-flash-low')
Assert-Condition $hasCurrentAgyModels "model-tiers.json maps live AGY lineup (Neon, Carbon, Orchestrators) without obsolete IDs" "model-tiers.json has outdated AGY model entries"
Assert-Condition ($mtObj55.execution_modes.multi_agent.client_support -contains 'copilot') "model-tiers.json recognizes Copilot CLI subagent/fleet capability" "model-tiers.json missing 'copilot' in multi_agent.client_support"

# 55c. AC-2: Shared PreToolUse Guardrail Hook (Copilot CLI & AGY formats)
$hookPs1Path = Join-Path $repoRoot "scripts\hook-pre-tool-guard.ps1"
$hookShPath = Join-Path $repoRoot "scripts\hook-pre-tool-guard.sh"
$copHookTpl = Join-Path $repoRoot "hooks\copilot-guard.json"
$agyHookTpl = Join-Path $repoRoot "hooks\agy-guard.json"
Assert-Condition ((Test-Path $hookPs1Path) -and (Test-Path $hookShPath) -and (Test-Path $copHookTpl) -and (Test-Path $agyHookTpl)) "PreToolUse hook scripts and JSON templates exist for Copilot CLI and AGY" "Missing hook scripts or templates"

$tempCliDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
try {
    New-Item -ItemType Directory -Path $tempCliDir -Force | Out-Null
    $utf8NoBom55 = New-Object System.Text.UTF8Encoding($false)

    $pForce = Join-Path $tempCliDir "cop-force.json"
    [System.IO.File]::WriteAllText($pForce, '{"toolName":"bash","toolArgs":{"command":"git push --force origin main"}}', $utf8NoBom55)
    $rForce = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pForce | ConvertFrom-Json
    Assert-Condition ($rForce.permissionDecision -eq 'deny') "hook-pre-tool-guard.ps1 denies Copilot 'git push --force'" "Expected deny for Copilot git push --force"

    $pLease = Join-Path $tempCliDir "cop-lease.json"
    [System.IO.File]::WriteAllText($pLease, '{"toolName":"bash","toolArgs":{"command":"git push --force-with-lease origin feat/test"}}', $utf8NoBom55)
    $rLease = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pLease | ConvertFrom-Json
    Assert-Condition ($null -eq $rLease.permissionDecision) "hook-pre-tool-guard.ps1 allows Copilot 'git push --force-with-lease'" "Incorrectly blocked --force-with-lease"

    $pChainForce = Join-Path $tempCliDir "cop-chain-force.json"
    [System.IO.File]::WriteAllText($pChainForce, '{"toolName":"bash","toolArgs":{"command":"git push --force-with-lease && git push --force origin main"}}', $utf8NoBom55)
    $rChainForce = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pChainForce | ConvertFrom-Json
    Assert-Condition ($rChainForce.permissionDecision -eq 'deny') "hook-pre-tool-guard.ps1 denies chained 'git push --force-with-lease && git push --force'" "Chained --force bypassed guard"

    $pBothForce = Join-Path $tempCliDir "cop-both-force.json"
    [System.IO.File]::WriteAllText($pBothForce, '{"toolName":"bash","toolArgs":{"command":"git push --force-with-lease --force origin main"}}', $utf8NoBom55)
    $rBothForce = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pBothForce | ConvertFrom-Json
    Assert-Condition ($rBothForce.permissionDecision -eq 'deny') "hook-pre-tool-guard.ps1 denies 'git push --force-with-lease --force'" "Combined --force bypassed guard"

    $pFuForce = Join-Path $tempCliDir "cop-fu-force.json"
    [System.IO.File]::WriteAllText($pFuForce, '{"toolName":"bash","toolArgs":{"command":"git push -fu origin main"}}', $utf8NoBom55)
    $rFuForce = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pFuForce | ConvertFrom-Json
    Assert-Condition ($rFuForce.permissionDecision -eq 'deny') "hook-pre-tool-guard.ps1 denies combined short flag 'git push -fu'" "Combined -fu bypassed guard"

    $pUfForce = Join-Path $tempCliDir "cop-uf-force.json"
    [System.IO.File]::WriteAllText($pUfForce, '{"toolName":"bash","toolArgs":{"command":"git push -uf origin main"}}', $utf8NoBom55)
    $rUfForce = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pUfForce | ConvertFrom-Json
    Assert-Condition ($rUfForce.permissionDecision -eq 'deny') "hook-pre-tool-guard.ps1 denies combined short flag 'git push -uf'" "Combined -uf bypassed guard"

    $pFollowTags = Join-Path $tempCliDir "cop-follow-tags.json"
    [System.IO.File]::WriteAllText($pFollowTags, '{"toolName":"bash","toolArgs":{"command":"git push --follow-tags origin feat-foo"}}', $utf8NoBom55)
    $rFollowTags = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pFollowTags | ConvertFrom-Json
    Assert-Condition ($null -eq $rFollowTags.permissionDecision) "hook-pre-tool-guard.ps1 allows 'git push --follow-tags origin feat-foo'" "Incorrectly blocked --follow-tags or branch containing -f"

    $pSub = Join-Path $tempCliDir "agy-sub.json"
    [System.IO.File]::WriteAllText($pSub, '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"git add _agents/AGENTS.md"}}}', $utf8NoBom55)
    $rSub = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pSub | ConvertFrom-Json
    Assert-Condition ($rSub.decision -eq 'deny') "hook-pre-tool-guard.ps1 denies AGY submodule staging ('_agents')" "Expected deny for AGY _agents staging"

    $pRust = Join-Path $tempCliDir "agy-rust.json"
    [System.IO.File]::WriteAllText($pRust, '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Replacement":"unsafe { ptr::read(p) }"}}}', $utf8NoBom55)
    $rRust = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pRust | ConvertFrom-Json
    Assert-Condition ($rRust.decision -eq 'deny') "hook-pre-tool-guard.ps1 denies Rust 'unsafe' block edits" "Expected deny for Rust unsafe edit"

    $pSafe = Join-Path $tempCliDir "agy-safe.json"
    [System.IO.File]::WriteAllText($pSafe, '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Replacement":"pub fn add(a: i32, b: i32) -> i32 { a + b }"}}}', $utf8NoBom55)
    $rSafe = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pSafe | ConvertFrom-Json
    Assert-Condition ($rSafe.decision -eq 'allow') "hook-pre-tool-guard.ps1 allows safe Rust edits" "Expected allow for safe Rust edit"

    # 55d. AC-3: setup-agent-skills -WithHooks, .github/instructions/, and Double-Injection Warning
    $fakeHome55 = Join-Path $tempCliDir "home"
    $fakeProj55 = Join-Path $tempCliDir "proj"
    New-Item -ItemType Directory -Path $fakeHome55, $fakeProj55 -Force | Out-Null

    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -Global -WithHooks -UserHome $fakeHome55 -Force | Out-Null
    Assert-Condition ((Test-Path (Join-Path $fakeHome55 ".copilot\hooks\agent-skills-guard.json")) -and (Test-Path (Join-Path $fakeHome55 ".gemini\config\hooks.json"))) "setup-agent-skills.ps1 -Global -WithHooks provisions global Copilot & AGY hooks" "Global -WithHooks failed to create hook files"

    $projOut55 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -TargetProject $fakeProj55 -WithHooks -UserHome $fakeHome55 -Force 2>&1) -join "`n"
    Assert-Condition ((Test-Path (Join-Path $fakeProj55 ".github\hooks\agent-skills-guard.json")) -and (Test-Path (Join-Path $fakeProj55 ".agent\hooks.json")) -and (Test-Path (Join-Path $fakeProj55 ".github\instructions\concepts.instructions.md"))) "setup-agent-skills.ps1 -WithHooks provisions project Copilot/AGY hooks and path-specific instructions" "Project -WithHooks missing expected files"
    Assert-Condition ($projOut55 -match 'Double-Injection Notice') "setup-agent-skills.ps1 emits Double-Injection Notice when global Copilot instructions already exist" "Missing Double-Injection Notice on dual global+project Copilot setup"
} finally {
    if (Test-Path $tempCliDir) { Remove-Item -LiteralPath $tempCliDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 56. Validating Script Stacks (PowerShell, Bash, Batch/CMD, Standalone Python) & Cross-Cutting Data Syntax Guardrails
Write-Host "`n56. Validating Script Stacks & Data Syntax Guardrails..." -ForegroundColor Yellow
$tempScriptStackDir = Join-Path ([System.IO.Path]::GetTempPath()) ("ask-script-stacks-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempScriptStackDir -Force | Out-Null
try {
    $utf8NoBom56 = New-Object System.Text.UTF8Encoding($false)

    # 56a. PowerShell stack
    $psProj = Join-Path $tempScriptStackDir "ps-proj"
    New-Item -ItemType Directory -Path $psProj -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $psProj "deploy.ps1"), "function Invoke-Deploy { Write-Output 'ok' }`r`n", $utf8NoBom56)
    $psStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $psProj -JsonOutput | ConvertFrom-Json
    Assert-Condition ($psStack.stack -eq "powershell" -and $psStack.language -eq "powershell" -and $psStack.support_level -eq "full" -and -not [string]::IsNullOrWhiteSpace($psStack.build_cmd)) "detect-tech-stack.ps1 detects PowerShell stack with native AST syntax check and full support" "Unexpected PowerShell stack: $($psStack | ConvertTo-Json -Compress)"

    # 56b. Bash / Shell stack
    $shProj = Join-Path $tempScriptStackDir "sh-proj"
    New-Item -ItemType Directory -Path $shProj -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $shProj "run.sh"), "#!/usr/bin/env bash`nrun_task() { echo ok; }`n", $utf8NoBom56)
    $shStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $shProj -JsonOutput | ConvertFrom-Json
    Assert-Condition ($shStack.stack -eq "shell" -and $shStack.language -eq "bash" -and $shStack.support_level -eq "full") "detect-tech-stack.ps1 detects Bash/Shell stack with full support" "Unexpected Shell stack: $($shStack | ConvertTo-Json -Compress)"

    # 56c. Windows Batch / CMD stack
    $batProj = Join-Path $tempScriptStackDir "bat-proj"
    New-Item -ItemType Directory -Path $batProj -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $batProj "build.cmd"), "@echo off`r`necho ok`r`n", $utf8NoBom56)
    $batStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $batProj -JsonOutput | ConvertFrom-Json
    Assert-Condition ($batStack.stack -eq "batch" -and $batStack.language -eq "batch" -and $batStack.support_level -eq "full") "detect-tech-stack.ps1 detects Windows Batch/CMD stack with full support" "Unexpected Batch stack: $($batStack | ConvertTo-Json -Compress)"

    # 56d. Standalone Python script stack (no pyproject.toml/requirements.txt)
    $pyProj = Join-Path $tempScriptStackDir "py-proj"
    New-Item -ItemType Directory -Path $pyProj -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $pyProj "helper.py"), "def greet():`r`n    return 'hi'`r`n", $utf8NoBom56)
    $pyStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File $detectStackPs1 -ProjectRoot $pyProj -JsonOutput | ConvertFrom-Json
    Assert-Condition ($pyStack.stack -eq "python-script" -and $pyStack.language -eq "python" -and $pyStack.support_level -eq "full" -and $pyStack.build_cmd -match 'compileall') "detect-tech-stack.ps1 detects Standalone Python scripts without manifest" "Unexpected Python script stack: $($pyStack | ConvertTo-Json -Compress)"

    # 56e. get-code-outline extracts PowerShell and Bash functions
    $psOutline = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $psProj "deploy.ps1") -RepoRoot $psProj -JsonOutput | ConvertFrom-Json
    $shOutline = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $shProj "run.sh") -RepoRoot $shProj -JsonOutput | ConvertFrom-Json
    Assert-Condition (@($psOutline.files[0].signatures | Where-Object { $_.signature -match 'Invoke-Deploy' }).Count -ge 1 -and @($shOutline.files[0].signatures | Where-Object { $_.signature -match 'run_task' }).Count -ge 1) "get-code-outline.ps1 extracts PowerShell and Bash function signatures" "Missing PowerShell or Bash outline signatures"

    # 56f. scan-guardrails catches invalid JSON and XML while passing valid data files
    $dataProj = Join-Path $tempScriptStackDir "data-proj"
    New-Item -ItemType Directory -Path $dataProj -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dataProj "valid.json"), "{`"ok`": true}`r`n", $utf8NoBom56)
    [System.IO.File]::WriteAllText((Join-Path $dataProj "valid.xml"), "<root><item>ok</item></root>`r`n", $utf8NoBom56)
    $validScan = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\scan-guardrails.ps1") -ScanPath $dataProj -SkipLineEndings -JsonOutput | ConvertFrom-Json
    Assert-Condition ($validScan.status -eq "pass") "scan-guardrails.ps1 passes valid JSON and XML files" "Unexpected failure on valid JSON/XML: $($validScan | ConvertTo-Json -Compress)"

    [System.IO.File]::WriteAllText((Join-Path $dataProj "broken.json"), "{`"ok`": true,}`r`n", $utf8NoBom56)
    [System.IO.File]::WriteAllText((Join-Path $dataProj "broken.xml"), "<root><unclosed></root>`r`n", $utf8NoBom56)
    $brokenScan = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\scan-guardrails.ps1") -ScanPath $dataProj -SkipLineEndings -JsonOutput | ConvertFrom-Json
    $dataSyntaxViolations = @($brokenScan.violations | Where-Object { $_.Rule -eq "DataSyntax" })
    Assert-Condition ($brokenScan.status -eq "fail" -and $dataSyntaxViolations.Count -eq 2) "scan-guardrails.ps1 flags invalid JSON and XML syntax via DataSyntax rule" "Expected 2 DataSyntax violations, got $($dataSyntaxViolations.Count)"
} finally {
    if (Test-Path $tempScriptStackDir) { Remove-Item -LiteralPath $tempScriptStackDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 57. Validating Audit Ratchet (prepare-commit/scan-guardrails extension & JSON parity, cross-OS AGY hooks, Java/Batch outlines, detect-models SSOT)
Write-Host "`n57. Validating Audit Ratchet (prepare-commit parity, cross-OS hooks, Java/Batch outlines, detect-models SSOT)..." -ForegroundColor Yellow
$tempRatchetDir = Join-Path ([System.IO.Path]::GetTempPath()) ("ask-ratchet-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempRatchetDir -Force | Out-Null
try {
    $utf8NoBom57 = New-Object System.Text.UTF8Encoding($false)

    # 57a. prepare-commit -Direct normalizes .bat/.psm1/.config non-native EOL without failing scan-guardrails and emits unified JSON keys
    $prepBatRepo = Join-Path $tempRatchetDir "prep-bat"
    New-Item -ItemType Directory -Path $prepBatRepo -Force | Out-Null
    git -C $prepBatRepo init -q 2>$null | Out-Null
    git -C $prepBatRepo config user.email "test@example.com"
    git -C $prepBatRepo config user.name "Test User"
    git -C $prepBatRepo config core.autocrlf false
    $wrongNl57 = if (($env:OS -eq 'Windows_NT') -or ([System.Environment]::OSVersion.Platform -eq 'Win32NT')) { "`n" } else { "`r`n" }
    [System.IO.File]::WriteAllText((Join-Path $prepBatRepo "run.bat"), "@echo off${wrongNl57}echo ok${wrongNl57}", $utf8NoBom57)
    [System.IO.File]::WriteAllText((Join-Path $prepBatRepo "mod.psm1"), "function Export-Mod { 1 }${wrongNl57}", $utf8NoBom57)
    [System.IO.File]::WriteAllText((Join-Path $prepBatRepo "app.config"), "<configuration></configuration>${wrongNl57}", $utf8NoBom57)
    $prepBatRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\prepare-commit.ps1") -RepoRoot $prepBatRepo -Direct -JsonOutput | ConvertFrom-Json
    Assert-Condition ($prepBatRes.status -eq "ready" -and $prepBatRes.normalized_count -eq 3 -and $prepBatRes.host_files_count -eq 3 -and $null -ne $prepBatRes.host_files) "prepare-commit.ps1 normalizes .bat/.psm1/.config EOL and emits unified array+count JSON schema" "Unexpected prepare-commit result: $($prepBatRes | ConvertTo-Json -Compress)"

    $prepShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\prepare-commit.sh") -Raw
    Assert-Condition ($prepShRaw.Contains('\"host_files\":') -and $prepShRaw.Contains('\"ambiguous_files\":') -and $prepShRaw.Contains('\"format_check\":') -and $prepShRaw.Contains('psm1|psd1|sh|bash|bat|cmd')) "prepare-commit.sh shares text-extension and JSON schema parity with prepare-commit.ps1" "prepare-commit.sh missing array JSON keys or script/config text extensions"

    # 57b. Cross-OS AGY hook provisioning check in setup-agent-skills.ps1/.sh
    $setupPs1Raw = Get-Content -Path (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -Raw
    $setupShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\setup-agent-skills.sh") -Raw
    Assert-Condition ($setupPs1Raw -match '\$isWindowsHost' -and $setupPs1Raw -match 'hook-pre-tool-guard\.sh' -and $setupShRaw -match 'MINGW\|MSYS\|CYGWIN') "setup-agent-skills.ps1 and .sh select OS-appropriate AGY hook runner across Windows and Unix" "setup-agent-skills missing cross-OS AGY hook selection"

    # 57c. Java & Batch outline extraction + detect-tech-stack.sh PSScriptAnalyzer parity
    [System.IO.File]::WriteAllText((Join-Path $tempRatchetDir "OrderService.java"), "public class OrderService {`r`n    public String createOrder(int id) { return `"`"; }`r`n}`r`n", $utf8NoBom57)
    [System.IO.File]::WriteAllText((Join-Path $tempRatchetDir "deploy.cmd"), "@echo off`r`n:: comment`r`n:build_step`r`necho building`r`ngoto :eof`r`n", $utf8NoBom57)
    $javaOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $tempRatchetDir "OrderService.java") -RepoRoot $tempRatchetDir -JsonOutput | ConvertFrom-Json
    $cmdOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $tempRatchetDir "deploy.cmd") -RepoRoot $tempRatchetDir -JsonOutput | ConvertFrom-Json
    $detectShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\detect-tech-stack.sh") -Raw
    Assert-Condition ($javaOut.total_files -eq 1 -and $javaOut.files[0].signatures_count -ge 2 -and $cmdOut.total_files -eq 1 -and $cmdOut.files[0].signatures[0].signature -eq ":build_step" -and $detectShRaw -match 'PSScriptAnalyzer') "get-code-outline.ps1 extracts Java & Batch signatures and detect-tech-stack.sh checks PSScriptAnalyzer" "Missing Java/Batch outline or PSScriptAnalyzer parity"

    # 57d. detect-models SSOT synchronization (max_routine_cost_class == balanced & gpt-6.2-sol support)
    $detectModelsPs1Raw = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.ps1") -Raw
    $detectModelsShRaw = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.sh") -Raw
    $ssotMaxCostClass = $modelTiersData.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.max_cost_class
    $probe57Cache = Join-Path $tempRatchetDir "model-cache.json"
    $probe57 = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath $probe57Cache -Force | ConvertFrom-Json
    Assert-Condition ($probe57.cost_guardrail.max_routine_cost_class -eq $ssotMaxCostClass -and (-not $detectModelsPs1Raw.Contains('"versatile"')) -and (-not $detectModelsShRaw.Contains('"versatile"')) -and $detectModelsPs1Raw.Contains('gpt-6\.2-sol') -and $detectModelsShRaw.Contains('gpt-6\.2-sol')) "detect-models.ps1/.sh syncs max_routine_cost_class ('$ssotMaxCostClass') and gpt-6.2-sol with model-tiers.json" "detect-models out of sync with model-tiers.json"
} finally {
    if (Test-Path $tempRatchetDir) { Remove-Item -LiteralPath $tempRatchetDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 58. Validating Multi-Model Routing v2 (272k Gate, Verifier Split, Sweet-Spot Profiles, Pareto Exclusions & HANDOVER Escalation)
Write-Host "`n58. Validating Multi-Model Routing v2 (272k Gate, Verifier Split, Pareto Exclusions & HANDOVER)..." -ForegroundColor Yellow
$mt58 = $modelTiersData.cost_efficiency_policy.task_appraisal_and_model_classes
$agyPrefs58 = $modelTiersData.platform_preferences.antigravity
$copPrefs58 = $modelTiersData.platform_preferences.copilot
$agentsRaw58 = Get-Content -Path (Join-Path $repoRoot "AGENTS.md") -Raw -Encoding UTF8
$subRaw58 = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
$copRaw58 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
$ctrlRaw58 = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8

# 58a. Hard 272k input-token threshold & auto-reroute
$has272kGate = ($mt58.context_window_routing.gpt_6_2_sol_hard_input_limit_tokens -eq 272000 -and ($mt58.context_window_routing.auto_reroute_above_272k.logs_and_documentation -contains 'gemini-4-hydrogen-high') -and ($mt58.context_window_routing.auto_reroute_above_272k.multi_module_and_agent_sessions -contains 'gemini-4-neon-high') -and $agentsRaw58.Contains('272k') -and $subRaw58.Contains('272k') -and $copRaw58.Contains('272k') -and $ctrlRaw58.Contains('272k'))
Assert-Condition $has272kGate "Hard 272k GPT-6.2 Sol input threshold and Hydrogen/Neon auto-reroute enforced across SSOT and governance" "Missing 272k context gate or Hydrogen/Neon reroute"

# 58b. Verifier-availability routing split (Sol/Neon with verifier vs. Hydrogen high without verifier)
$hasVerifierSplit = ($mt58.verifier_routing.without_local_verifier.default_model -eq 'gemini-4-hydrogen-high' -and ($mt58.verifier_routing.with_local_verifier.models -contains 'gemini-4-neon-medium') -and ($mt58.verifier_routing.with_local_verifier.models -contains 'gpt-6.2-sol-medium') -and $agentsRaw58.Contains('Verifier-Based Routing'))
Assert-Condition $hasVerifierSplit "Verifier-availability routing separates local-verifier tasks (Sol/Neon) from unverified tasks (Hydrogen high)" "Missing verifier-availability routing split"

# 58c. T-Shirt Profiles A-C aligned to Terra low / Sol low / Sol medium / Neon medium / Sol high+xhigh / Neon high
$hasSweetSpotProfiles = ($mt58.classes.eco.models.copilot.Contains('gpt-6.1-terra-low') -and $mt58.classes.eco.models.copilot.Contains('gpt-6.2-sol-low') -and $mt58.classes.eco.models.antigravity.Contains('gemini-4-hydrogen-low') -and $mt58.classes.balanced.models.copilot.Contains('gpt-6.2-sol-medium') -and $mt58.classes.balanced.models.antigravity.Contains('gemini-4-neon-medium') -and $mt58.classes.premium.models.copilot.Contains('gpt-6.2-sol-high') -and $mt58.classes.premium.models.antigravity.Contains('gemini-4-neon-high'))
Assert-Condition $hasSweetSpotProfiles "T-Shirt Profiles A-C map to Terra low / Sol low, Sol medium / Neon medium, and Sol high/xhigh + Neon high" "T-Shirt profile model mapping mismatch"

# 58d. Pareto-dominated/obsolete tiers removed from active tiers; Neon xhigh & Carbon medium locked as manual escalation only
$activeTierDump58 = @(
    $mt58.classes.eco.models.antigravity, $mt58.classes.eco.models.copilot,
    $mt58.classes.balanced.models.antigravity, $mt58.classes.balanced.models.copilot,
    $mt58.classes.premium.models.antigravity, $mt58.classes.premium.models.copilot,
    ($agyPrefs58.tier_1 -join ','), ($agyPrefs58.tier_2 -join ','), ($agyPrefs58.tier_3 -join ','), ($agyPrefs58.tier_4 -join ','),
    ($copPrefs58.tier_1 -join ','), ($copPrefs58.tier_2 -join ','), ($copPrefs58.tier_3 -join ','), ($copPrefs58.tier_4 -join ',')
) -join ' | '
$noDominatedActive = ($activeTierDump58 -notmatch 'argon|hydrogen-xhigh|terra-max|carbon-low|carbon-high|neon-xhigh|carbon-medium')
$manualGatedOk = (($agyPrefs58.manual_escalation_only -contains 'gemini-4-neon-xhigh') -and ($agyPrefs58.manual_escalation_only -contains 'gemini-4-carbon-medium') -and ($copPrefs58.manual_escalation_only -contains 'gemini-4-neon-xhigh') -and ($copPrefs58.manual_escalation_only -contains 'gemini-4-carbon-medium'))
Assert-Condition ($noDominatedActive -and $manualGatedOk) "Obsolete/dominated tiers (Argon, Hydrogen xhigh, Carbon low/high, Terra max) excluded from active tiers; Neon xhigh & Carbon medium gated as manual escalation" "Active tiers still contain dominated/obsolete or manual-only models: $activeTierDump58"

# 58e. Escalation triggers (max 1 same-model build retry, 2 failed logic/test cycles) & 4-field HANDOVER reset
$esc58 = $mt58.escalation_and_handover_policy
$hasHandoverPolicy = ($esc58.syntax_and_build_errors.max_retries_same_model -eq 1 -and $esc58.syntax_and_build_errors.allow_model_upgrade -eq $false -and $esc58.logic_and_test_failures.failed_cycles_before_upgrade -eq 2 -and $esc58.logic_and_test_failures.require_handover_reset -eq $true -and $esc58.handover_required_fields.Count -eq 4 -and $agentsRaw58.Contains('HANDOVER') -and $subRaw58.Contains('HANDOVER') -and $copRaw58.Contains('HANDOVER') -and $ctrlRaw58.Contains('HANDOVER'))
Assert-Condition $hasHandoverPolicy "Escalation policy enforces max 1 build retry (no upgrade) and 2 logic/test cycles with 4-field HANDOVER reset" "Missing escalation or HANDOVER reset policy"

# 58f. Concept model recommendation & Complexity-Overflow Warning Gate
$conceptTmplRaw58 = Get-Content -Path (Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md") -Raw -Encoding UTF8
$conceptInstrRaw58 = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
$contractRaw58 = Get-Content -Path (Join-Path $repoRoot "skills\ask-contract-specialist\SKILL.md") -Raw -Encoding UTF8
$hasConceptRoutingGate = ($conceptTmplRaw58.Contains('Recommended Execution Profile & Models') -and $conceptInstrRaw58.Contains('Complexity-Overflow Warning Gate') -and $contractRaw58.Contains('End-of-Concept Model Recommendation') -and $contractRaw58.Contains('Complexity-Overflow Warning Gate') -and $agentsRaw58.Contains('halt with an explicit warning') -and $copRaw58.Contains('halt with a warning'))
Assert-Condition ($hasConceptRoutingGate) "Concept workflow enforces end-of-concept model recommendations and pre-edit Complexity-Overflow Warning Gate" "Missing concept model recommendation or Complexity-Overflow Warning Gate"

# 59. Validating FEAT-CLI-002 (AGY 1.5.22 Multi-Edit Hook, Detect-Models SSOT Parity, Model Catalog Refresh & Copilot Custom Agents)
Write-Host "`n59. Validating FEAT-CLI-002 (Multi-Edit Hook, Detect-Models Parity, Model Refresh & Copilot Custom Agents)..." -ForegroundColor Yellow
$tempCli2Dir = Join-Path ([System.IO.Path]::GetTempPath()) ("cli2_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempCli2Dir -Force | Out-Null
try {
    $utf8NoBom59 = New-Object System.Text.UTF8Encoding($false)

    # 59a. AC-1: hook-pre-tool-guard.ps1 catches unsafe inside edit_file Edits array
    $pEditsUnsafe = Join-Path $tempCli2Dir "agy-edits-unsafe.json"
    [System.IO.File]::WriteAllText($pEditsUnsafe, '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Edits":[{"Target":"pub fn ok() {}","Replacement":"pub fn ok() { unsafe { ptr::null::<u8>(); } }"}]}}}', $utf8NoBom59)
    $rEditsUnsafe = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pEditsUnsafe | ConvertFrom-Json
    Assert-Condition ($rEditsUnsafe.decision -eq 'deny') "FEAT-CLI-002 AC-1: hook-pre-tool-guard.ps1 denies Rust 'unsafe' inside AGY edit_file Edits array" "Expected deny for Rust unsafe inside Edits array"

    $pEditsSafe = Join-Path $tempCli2Dir "agy-edits-safe.json"
    [System.IO.File]::WriteAllText($pEditsSafe, '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Edits":[{"Target":"pub fn a() {}","Replacement":"pub fn a() -> i32 { 1 }"}]}}}', $utf8NoBom59)
    $rEditsSafe = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pEditsSafe | ConvertFrom-Json
    Assert-Condition ($rEditsSafe.decision -eq 'allow') "FEAT-CLI-002 AC-1: hook-pre-tool-guard.ps1 allows safe AGY edit_file Edits array" "Expected allow for safe Edits array"

    # 59b. AC-2: detect-models.sh/.ps1 SSOT parity
    $dmPs1Raw59 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.ps1") -Raw -Encoding UTF8
    $dmShRaw59 = Get-Content -Path (Join-Path $repoRoot "scripts\detect-models.sh") -Raw -Encoding UTF8
    Assert-Condition ((-not $dmShRaw59.Contains('4.00')) -and $dmShRaw59.Contains('eco_quality_mapping') -and $dmPs1Raw59.Contains('Resolve-AvailableModel @($Pairs.profile_c.quality_above_272k, "gemini-4-neon-high")')) "FEAT-CLI-002 AC-2: detect-models.sh and .ps1 match SSOT thresholds, eco_quality_mapping, and >272k fallback" "detect-models SSOT parity drift detected"

    # 59c. AC-3: Model catalog & AGY 1.5.22 / Copilot capabilities refresh
    $hasRefreshedModels = ($mtRaw55.Contains('grok-4.7') -and $mtRaw55.Contains('gpt-5.3-codex') -and $mtRaw55.Contains('effort_flags') -and $mtRaw55.Contains('agy_usage') -and $mtRaw55.Contains('custom_agents') -and (-not $mtRaw55.Contains('mai-code-1.1-flash')))
    Assert-Condition $hasRefreshedModels "FEAT-CLI-002 AC-3: model-tiers.json includes grok-4.7, gpt-5.3-codex, AGY 1.5.22 & Copilot capabilities without mai-code-1.1-flash" "model-tiers.json missing refreshed models/capabilities or retains mai-code-1.1-flash"

    # 59d. AC-4: 5 Copilot custom agents & setup provisioning
    $expectedAgents = @('ask-troubleshooter.agent.md', 'ask-git-troubleshooter.agent.md', 'ask-contract-specialist.agent.md', 'ask-release-manager.agent.md', 'ask-skill-auditor.agent.md')
    $allAgentsExist = (@($expectedAgents | Where-Object { Test-Path (Join-Path $repoRoot ".github\agents\$_") }).Count -eq 5)
    Assert-Condition $allAgentsExist "FEAT-CLI-002 AC-4: All 5 Copilot custom agent profiles exist in .github/agents/" "Missing one or more .github/agents/*.agent.md files"

    $fakeHome59 = Join-Path $tempCli2Dir "home"
    $fakeProj59 = Join-Path $tempCli2Dir "proj"
    New-Item -ItemType Directory -Path $fakeHome59, $fakeProj59 -Force | Out-Null
    try {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -Global -Client copilot -UserHome $fakeHome59 -Force | Out-Null
        & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -TargetProject $fakeProj59 -Client copilot -UserHome $fakeHome59 -Force | Out-Null
        $globalAgentFile = Join-Path $fakeHome59 ".copilot\agents\ask-troubleshooter.agent.md"
        $globalAgentText = if (Test-Path $globalAgentFile) { Get-Content -LiteralPath $globalAgentFile -Raw -Encoding UTF8 } else { "" }
        $projAgentOk = Test-Path (Join-Path $fakeProj59 ".github\agents\ask-skill-auditor.agent.md")
        Assert-Condition ($projAgentOk -and ($globalAgentText -match '~/.agents/skills/ask-troubleshooter/SKILL\.md') -and ($globalAgentText -notmatch '~/[^`\r\n]+/\.agents')) "FEAT-CLI-002 AC-4: setup-agent-skills.ps1 provisions project/global Copilot custom agents without corrupting ~/.agents/ fallbacks" "Copilot custom agent provisioning or fallback path check failed"
    } finally {
        Remove-SafeReparsePoint (Join-Path $fakeHome59 ".agents")
        Remove-SafeReparsePoint (Join-Path $fakeProj59 ".agents")
    }

    Assert-Condition ($agentsBytes -le 18500) "FEAT-CLI-002: AGENTS.md ($agentsBytes B) stays within 14-18.5 KB sweet spot" "AGENTS.md ($agentsBytes B) exceeded 18.5 KB sweet spot"

    # 59e. Audit Ratchet: Copilot CLI serialized JSON-string toolArgs + permissionDecisionReason + GitTroubleshooter edit tool
    $pCopStrForce = Join-Path $tempCli2Dir "cop-str-force.json"
    [System.IO.File]::WriteAllText($pCopStrForce, '{"toolName":"bash","toolArgs":"{\"command\":\"git push --force origin main\"}"}', $utf8NoBom59)
    $rCopStrForce = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pCopStrForce | ConvertFrom-Json
    Assert-Condition (($rCopStrForce.permissionDecision -eq 'deny') -and (-not [string]::IsNullOrWhiteSpace($rCopStrForce.permissionDecisionReason))) "Audit Ratchet: hook-pre-tool-guard.ps1 denies Copilot serialized JSON-string toolArgs and emits permissionDecisionReason" "Copilot serialized toolArgs force-push guard failed"

    $pCopStrRust = Join-Path $tempCli2Dir "cop-str-rust.json"
    [System.IO.File]::WriteAllText($pCopStrRust, '{"toolName":"edit","toolArgs":"{\"path\":\"src/lib.rs\",\"new_str\":\"unsafe { ptr::read(p) }\"}"}', $utf8NoBom59)
    $rCopStrRust = & $psExe -NoProfile -ExecutionPolicy Bypass -File $hookPs1Path -PayloadFile $pCopStrRust | ConvertFrom-Json
    Assert-Condition ($rCopStrRust.permissionDecision -eq 'deny') "Audit Ratchet: hook-pre-tool-guard.ps1 denies Rust 'unsafe' inside Copilot serialized JSON-string toolArgs" "Copilot serialized toolArgs Safe-Rust guard failed"

    $gitAgentText = Get-Content -LiteralPath (Join-Path $repoRoot ".github\agents\ask-git-troubleshooter.agent.md") -Raw -Encoding UTF8
    Assert-Condition ($gitAgentText -match '(?m)^tools:.*\bedit\b') "Audit Ratchet: ask-git-troubleshooter.agent.md includes 'edit' tool for conflict resolution" "ask-git-troubleshooter.agent.md missing 'edit' tool"

    $origPath59 = $env:PATH
    $origAgyAlias59 = $env:ANTIGRAVITY_CLI_ALIAS
    try {
        $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
        $env:ANTIGRAVITY_CLI_ALIAS = "1"
        $agyOfflineProbe = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath (Join-Path $tempCli2Dir "agy-offline-cache.json") -Force | ConvertFrom-Json
        $agyEcoJson = $agyOfflineProbe.eco_quality_mapping | ConvertTo-Json -Compress
        Assert-Condition ($agyOfflineProbe.platform -eq 'antigravity' -and $agyOfflineProbe.eco_quality_mapping.profile_a.eco -eq 'gemini-4-hydrogen-low' -and $agyOfflineProbe.eco_quality_mapping.profile_c.quality -eq 'gemini-4-neon-high' -and ($agyEcoJson -notmatch 'gpt-6\.1-terra|gpt-6\.2-sol')) "Audit Ratchet: detect-models.ps1 Antigravity offline fallback uses Antigravity-native models instead of Copilot IDs" "Unexpected Antigravity offline eco_quality_mapping: $agyEcoJson"
    } finally {
        $env:PATH = $origPath59
        $env:ANTIGRAVITY_CLI_ALIAS = $origAgyAlias59
    }

    $fgNonIntRaw = Get-Content -LiteralPath (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -Raw -Encoding UTF8
    $pcNonIntRaw = Get-Content -LiteralPath (Join-Path $repoRoot "scripts\prepare-commit.ps1") -Raw -Encoding UTF8
    $ragNonIntRaw = Get-Content -LiteralPath (Join-Path $repoRoot "scripts\run-all-gates.ps1") -Raw -Encoding UTF8
    Assert-Condition ($fgNonIntRaw.Contains('"-NonInteractive"') -and $fgNonIntRaw.Contains('-RedirectStandardInput') -and $pcNonIntRaw.Contains('"-NonInteractive"') -and $pcNonIntRaw.Contains('-RedirectStandardInput') -and $ragNonIntRaw.Contains('"-NonInteractive"')) "Audit Ratchet: orchestrator PowerShell subprocesses enforce -NonInteractive and stdin EOF" "Missing -NonInteractive or -RedirectStandardInput in orchestrator scripts"

    $fgJsonRaw = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -ProjectRoot $tempCli2Dir -SkipGuardrails -JsonOutput | Out-String).Trim()
    $diagJsonRaw = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\diagnose-git-state.ps1") -RepoRoot $repoRoot -JsonOutput | Out-String).Trim()
    Assert-Condition ($fgJsonRaw.Contains('"errors":[]') -and $diagJsonRaw.Contains('"conflicted_files":[]')) "Audit Ratchet: run-fast-gate.ps1 and diagnose-git-state.ps1 serialize empty JSON arrays as [] in PowerShell 5.1" "Unexpected empty JSON array serialization: fg=$fgJsonRaw diag=$diagJsonRaw"
} finally {
    if (Test-Path $tempCli2Dir) { Remove-Item -LiteralPath $tempCli2Dir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 60. Validating FEAT-TOOL-005 Decoupled C/C++ and QML Support (AC-1 through AC-6)
Write-Host "`n60. Validating FEAT-TOOL-005 Decoupled C/C++ and QML Support..." -ForegroundColor Yellow
$tempTool5Dir = Join-Path ([System.IO.Path]::GetTempPath()) ("tool5_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempTool5Dir -Force | Out-Null
try {
    $utf8NoBom60 = New-Object System.Text.UTF8Encoding($false)

    # 60a. Meson pure C detection
    $mesonDir = Join-Path $tempTool5Dir "meson-c"
    New-Item -ItemType Directory -Path (Join-Path $mesonDir "src") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $mesonDir "meson.build"), "project('capp', 'c')`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $mesonDir "src\main.c"), "typedef struct Node { int v; } Node;`nint compute(int x) { return x + 1; }`n", $utf8NoBom60)
    $mesonStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $mesonDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($mesonStack.stack -eq "meson" -and $mesonStack.language -eq "c" -and $mesonStack.test_cmd -eq "meson test -C build") "FEAT-TOOL-005 AC-1: detect-tech-stack.ps1 detects Meson pure C without Qt" "Unexpected meson stack: $($mesonStack | ConvertTo-Json -Compress)"

    # 60b. Makefile C++ detection
    $makeDir = Join-Path $tempTool5Dir "make-cpp"
    New-Item -ItemType Directory -Path $makeDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $makeDir "Makefile"), "all:`n`tg++ main.cpp`ntest:`n`t./a.out`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $makeDir "main.cpp"), "int main() { return 0; }`n", $utf8NoBom60)
    $makeStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $makeDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($makeStack.stack -eq "make" -and $makeStack.language -eq "cpp" -and $makeStack.test_cmd -eq "make test") "FEAT-TOOL-005 AC-1: detect-tech-stack.ps1 detects Makefile C++ project" "Unexpected make stack: $($makeStack | ConvertTo-Json -Compress)"

    # 60c. MSBuild without CTestTestfile omits ctest
    $msDir = Join-Path $tempTool5Dir "msbuild-only"
    New-Item -ItemType Directory -Path $msDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $msDir "App.vcxproj"), "<Project />`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $msDir "Engine.cpp"), "void create() { auto p = new Widget(); }`n", $utf8NoBom60)
    $msStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $msDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($msStack.stack -eq "msbuild" -and [string]::IsNullOrEmpty($msStack.test_cmd)) "FEAT-TOOL-005 AC-1: MSBuild without CTestTestfile omits unconditional ctest" "Unexpected msbuild stack: $($msStack | ConvertTo-Json -Compress)"

    # 60d. Standalone C & Standalone QML detection
    $cAloneDir = Join-Path $tempTool5Dir "c-alone"
    $qmlAloneDir = Join-Path $tempTool5Dir "qml-alone"
    New-Item -ItemType Directory -Path $cAloneDir, $qmlAloneDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cAloneDir "lib.c"), "int ok(void) { return 1; }`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $qmlAloneDir "qmldir"), "module Demo`nMain 1.0 Main.qml`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $qmlAloneDir "Main.qml"), "import QtQuick`nItem {}`n", $utf8NoBom60)
    $cAloneStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $cAloneDir -JsonOutput | ConvertFrom-Json
    $qmlAloneStack = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-tech-stack.ps1") -ProjectRoot $qmlAloneDir -JsonOutput | ConvertFrom-Json
    Assert-Condition ($cAloneStack.stack -eq "c-standalone" -and $cAloneStack.language -eq "c" -and $qmlAloneStack.stack -eq "qml-standalone" -and $qmlAloneStack.language -eq "qml") "FEAT-TOOL-005 AC-1/2: Standalone C and QML detected independently" "c=$cAloneStack qml=$qmlAloneStack"

    # 60e. Scoped contract linting (-Scope cpp-qt excludes .c, non-Qt C++ avoids QObject hint; -Scope qml checks .qml only)
    $scopeDir = Join-Path $tempTool5Dir "scope-test"
    New-Item -ItemType Directory -Path $scopeDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $scopeDir "pure.c"), "void f() { int *x = 0; }`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $scopeDir "engine.cpp"), "void make() { auto e = new Engine(); }`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $scopeDir "Bad.qml"), "Connections {`n  onTriggered: doWork()`n}`n", $utf8NoBom60)
    $cppScopeRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.ps1") -ProjectRoot $scopeDir -Scope cpp-qt -JsonOutput | ConvertFrom-Json
    $qmlScopeRes = $null
    try { $qmlScopeRes = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-cpp-qt-contracts.ps1") -ProjectRoot $scopeDir -Scope qml -JsonOutput 2>$null | ConvertFrom-Json } catch {}
    $hasNonQtWarn = ($cppScopeRes.warnings.Count -eq 1 -and $cppScopeRes.warnings[0].Message -match 'smart pointers' -and $cppScopeRes.warnings[0].Message -notmatch 'QObject')
    Assert-Condition ($cppScopeRes.status -eq "pass" -and $cppScopeRes.scanned_files -eq 1 -and $hasNonQtWarn -and $null -ne $qmlScopeRes -and $qmlScopeRes.status -eq "fail" -and $qmlScopeRes.scanned_files -eq 1) "FEAT-TOOL-005 AC-3: -Scope cpp-qt excludes .c and Qt hints on non-Qt C++; -Scope qml isolates QML checks" "cpp=$cppScopeRes qml=$qmlScopeRes"

    # 60f. Polyglot QML gate trigger in run-fast-gate.ps1
    $polyDir = Join-Path $tempTool5Dir "poly-qml"
    New-Item -ItemType Directory -Path $polyDir -Force | Out-Null
    git -C $polyDir init -q
    [System.IO.File]::WriteAllText((Join-Path $polyDir "tool.ps1"), "`$x = 1`n", $utf8NoBom60)
    [System.IO.File]::WriteAllText((Join-Path $polyDir "BadView.qml"), "Connections {`n  onClicked: run()`n}`n", $utf8NoBom60)
    $polyGate = $null
    try { $polyGate = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -ProjectRoot $polyDir -SkipLint -JsonOutput 2>$null | ConvertFrom-Json } catch {}
    Assert-Condition ($null -ne $polyGate -and $polyGate.status -eq "fail" -and $polyGate.failed_step -eq "QmlContracts") "FEAT-TOOL-005 AC-4: run-fast-gate.ps1 runs QmlContracts on .qml changes in non-C++ repositories" "polyGate=$($polyGate | ConvertTo-Json -Compress)"

    # 60g. Code outline c vs cpp + separated instructions
    $cOut = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $mesonDir "src\main.c") -RepoRoot $mesonDir -JsonOutput | ConvertFrom-Json
    $instrOk = (Test-Path (Join-Path $repoRoot ".github\instructions\cpp.instructions.md")) -and (Test-Path (Join-Path $repoRoot ".github\instructions\qml.instructions.md")) -and (Test-Path (Join-Path $repoRoot ".github\instructions\android-kotlin.instructions.md")) -and (-not (Test-Path (Join-Path $repoRoot ".github\instructions\toolchain-mobile-qt.instructions.md")))
    Assert-Condition ($cOut.files[0].language -eq "c" -and $cOut.files[0].signatures.Count -ge 2 -and $instrOk) "FEAT-TOOL-005 AC-5: get-code-outline.ps1 maps .c to 'c' and instructions are cleanly split" "cOut=$($cOut | ConvertTo-Json -Compress) instrOk=$instrOk"
} finally {
    if (Test-Path $tempTool5Dir) { Remove-Item -LiteralPath $tempTool5Dir -Recurse -Force -ErrorAction SilentlyContinue }
}

# 61. Validating FEAT-EFF-002 Cache-Aware Context Hygiene & Telemetry Parity
Write-Host "`n61. Validating FEAT-EFF-002 Cache-Aware Context Hygiene & Telemetry Parity..." -ForegroundColor Yellow
$mtPolicy61 = $modelTiersData.execution_modes.compound_execution.context_hygiene_policy
$copilotRaw61 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
$hygieneSsotOk = ($null -ne $mtPolicy61 -and $mtPolicy61.enabled -eq $true -and $mtPolicy61.default_action -eq 'keep' -and $mtPolicy61.trigger -eq 'recommended_model_switch_only' -and ($mtPolicy61.anti_patterns -contains 'no_compact_before_final_git_step') -and ($mtPolicy61.anti_patterns -contains 'no_unsolicited_hint_without_model_switch') -and $agentsContent.Contains('Context Hint:') -and $subagentsContent.Contains('Context Hint:') -and $controlContent.Contains('Context Hint:') -and $copilotRaw61.Contains('Context Hint:') -and $agentsBytes -le 18500)
Assert-Condition $hygieneSsotOk "FEAT-EFF-002 AC-1..5: context_hygiene_policy is synchronized across SSOT, AGENTS.md, subagents.md, ask-control, and copilot-instructions.md within budget" "FEAT-EFF-002 SSOT or budget check failed"

$tempTelDir61 = Join-Path ([System.IO.Path]::GetTempPath()) ("tel61-" + [System.Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $tempTelDir61 -Force | Out-Null
try {
    $telFile61 = Join-Path $tempTelDir61 "telemetry.jsonl"
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $recordTelPs1 -Phase "Verification" -Event "phase_end" -Status "success" -DurationMs 100 -Profile "Profile B" -ContextAction "compact" -EstimatedInputTokens 280000 -IdleSeconds 420 -TelemetryPath $telFile61
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $recordTelPs1 -Phase "GitLifecycle" -Event "phase_end" -Status "success" -DurationMs 40 -Profile "Profile B" -ContextAction "keep" -EstimatedInputTokens 90000 -IdleSeconds 15 -TelemetryPath $telFile61
    $telSummary61 = & $psExe -NoProfile -ExecutionPolicy Bypass -File $showTelPs1 -TelemetryPath $telFile61 -JsonOutput | ConvertFrom-Json
    $telOk61 = ($null -ne $telSummary61.context_hygiene_summary -and $telSummary61.context_hygiene_summary.actions.keep -eq 1 -and $telSummary61.context_hygiene_summary.actions.compact -eq 1 -and $telSummary61.context_hygiene_summary.above_272k_gate -eq 1 -and $telSummary61.context_hygiene_summary.cold_cache_transitions -eq 1)
    Assert-Condition $telOk61 "FEAT-EFF-002 Phase 3: record-telemetry.ps1 and show-telemetry.ps1 track and summarize context_hygiene_summary" "Unexpected telemetry summary: $($telSummary61 | ConvertTo-Json -Compress)"
} finally {
    if (Test-Path $tempTelDir61) { Remove-Item -LiteralPath $tempTelDir61 -Recurse -Force -ErrorAction SilentlyContinue }
}

# 62. Validating Workflow Optimization Levers & Safe Setup Upgrade Mode
Write-Host "`n62. Validating Workflow Optimization Levers & Safe Setup Upgrade Mode..." -ForegroundColor Yellow
$tempOptDir62 = Join-Path ([System.IO.Path]::GetTempPath()) ("opt62-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path (Join-Path $tempOptDir62 "src"), (Join-Path $tempOptDir62 "tests"), (Join-Path $tempOptDir62 "docs\features"), (Join-Path $tempOptDir62 "home"), (Join-Path $tempOptDir62 "proj") -Force | Out-Null
try {
    # 62a. ACTraceability ignores unmodified APPROVED backlog specs + emits [NoTestDelta] + forwards CleanArch warnings
    $prevEap62 = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    git -C $tempOptDir62 init -q 2>$null
    git -C $tempOptDir62 config user.email "test@example.com" 2>$null
    git -C $tempOptDir62 config user.name "Test" 2>$null
    $utf8NoBom62 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText((Join-Path $tempOptDir62 "docs\features\FEAT-BACKLOG-001.md"), "---`r`nid: FEAT-BACKLOG-001`r`nstatus: APPROVED`r`n---`r`n- [ ] **AC-1**: future work`r`n", $utf8NoBom62)
    [System.IO.File]::WriteAllText((Join-Path $tempOptDir62 "src\app.ts"), "export const ping = () => true;`r`n", $utf8NoBom62)
    git -C $tempOptDir62 add . 2>$null
    git -C $tempOptDir62 commit -m "init" -q 2>$null
    $ErrorActionPreference = $prevEap62

    $deepTs = @("export class Service {", "  run() {", "    if (true) {", "      if (true) {", "        if (true) {", "          if (true) {", "            if (true) {", "              return 1;", "            }", "          }", "        }", "      }", "    }", "    return 0;", "  }", "}", "export const helper = (a: string,", "  b: number): boolean => true;") -join "`r`n"
    [System.IO.File]::WriteAllText((Join-Path $tempOptDir62 "src\app.ts"), $deepTs + "`r`n", $utf8NoBom62)

    $fgRes62 = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\run-fast-gate.ps1") -ProjectRoot $tempOptDir62 -SkipLint -JsonOutput | ConvertFrom-Json
    $fgWarnText62 = ($fgRes62.warnings -join "`n")
    $fgOk62 = ($fgRes62.status -eq "pass") -and ($fgWarnText62 -match '\[NoTestDelta\]') -and ($fgWarnText62 -match '\[CleanArch:DeepNesting\]')
    Assert-Condition $fgOk62 "run-fast-gate.ps1 ignores unmodified APPROVED backlog specs, emits [NoTestDelta], and forwards 2-space DeepNesting warnings" "fgRes62=$($fgRes62 | ConvertTo-Json -Compress)"

    # 62b. get-code-outline extracts multiline signatures, TS methods, and export const arrows
    $outRes62 = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\get-code-outline.ps1") -Path (Join-Path $tempOptDir62 "src\app.ts") -RepoRoot $tempOptDir62 -JsonOutput | ConvertFrom-Json
    $sigs62 = @($outRes62.files[0].signatures | ForEach-Object { "$($_.kind):$($_.signature)" }) -join " | "
    $outOk62 = ($sigs62 -match 'class:export class Service') -and ($sigs62 -match 'method:run\(\)') -and ($sigs62 -match 'function:export const helper = \(a: string, b: number\): boolean')
    Assert-Condition $outOk62 "get-code-outline.ps1 extracts TS class methods, export const arrow functions, and multi-line signatures" "sigs62=$sigs62"

    # 62c. setup-agent-skills.ps1 -DryRun and -Update preserve ARCHITECTURE.md and customized files (.bak on -Force)
    $fakeHome62 = Join-Path $tempOptDir62 "home"
    $fakeProj62 = Join-Path $tempOptDir62 "proj"
    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -TargetProject $fakeProj62 -Client copilot -InitDocs -UserHome $fakeHome62 | Out-Null
    $archFile62 = Join-Path $fakeProj62 "ARCHITECTURE.md"
    $customArch62 = "# Custom Architecture`r`nKeep me untouched.`r`n"
    [System.IO.File]::WriteAllText($archFile62, $customArch62, $utf8NoBom62)
    $copInstr62 = Join-Path $fakeProj62 ".github\copilot-instructions.md"
    [System.IO.File]::WriteAllText($copInstr62, "# Custom Copilot Rules`r`n", $utf8NoBom62)

    $dryOut62 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -TargetProject $fakeProj62 -Client copilot -InitDocs -Update -DryRun -UserHome $fakeHome62 2>&1) -join "`n"
    $updOut62 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -TargetProject $fakeProj62 -Client copilot -InitDocs -Update -UserHome $fakeHome62 2>&1) -join "`n"
    $archPreserved62 = ([System.IO.File]::ReadAllText($archFile62, $utf8NoBom62) -eq $customArch62)
    $customPreserved62 = ([System.IO.File]::ReadAllText($copInstr62, $utf8NoBom62) -eq "# Custom Copilot Rules`r`n")

    & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\setup-agent-skills.ps1") -TargetProject $fakeProj62 -Client copilot -InitDocs -Update -Force -UserHome $fakeHome62 | Out-Null
    $archStillProtected62 = ([System.IO.File]::ReadAllText($archFile62, $utf8NoBom62) -eq $customArch62)
    $hasBak62 = Test-Path "$copInstr62.bak"
    $instrUpdated62 = ([System.IO.File]::ReadAllText($copInstr62, $utf8NoBom62) -match 'GitHub Copilot Instructions')
    Assert-Condition ($dryOut62 -match 'Dry-Run' -and $updOut62 -match 'CUSTOMIZED' -and $archPreserved62 -and $customPreserved62 -and $archStillProtected62 -and $hasBak62 -and $instrUpdated62) "setup-agent-skills.ps1 -Update/-DryRun protects ARCHITECTURE.md, preserves customized files, and creates .bak on -Update -Force" "archPreserved=$archPreserved62 customPreserved=$customPreserved62 archStillProtected=$archStillProtected62 hasBak=$hasBak62 instrUpdated=$instrUpdated62"
} finally {
    Remove-SafeReparsePoint (Join-Path $tempOptDir62 "proj\.agents")
    if (Test-Path $tempOptDir62) { Remove-Item -LiteralPath $tempOptDir62 -Recurse -Force -ErrorAction SilentlyContinue }
}

# 63. Validating Atomic Release Execution & Review-vs-Direct Commit/Release Governance
Write-Host "`n63. Validating Atomic Release Execution & Review-vs-Direct Governance..." -ForegroundColor Yellow
$tempRelDir63 = Join-Path ([System.IO.Path]::GetTempPath()) ("rel63-" + [guid]::NewGuid().ToString("N"))
$bare63 = Join-Path $tempRelDir63 "remote.git"
$work63 = Join-Path $tempRelDir63 "work"
New-Item -ItemType Directory -Path $bare63, $work63 -Force | Out-Null
try {
    $prevEap63 = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    git init --bare $bare63 -q 2>$null
    git -C $work63 init -q 2>$null
    git -C $work63 checkout -b main -q 2>$null
    git -C $work63 config user.email "test@example.com" 2>$null
    git -C $work63 config user.name "Test" 2>$null
    git -C $work63 remote add origin $bare63 2>$null
    $utf8NoBom63 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText((Join-Path $work63 "app.txt"), "v1`r`n", $utf8NoBom63)
    git -C $work63 add app.txt 2>$null
    git -C $work63 commit -m "chore: init" -q 2>$null
    git -C $work63 tag -a "v0.1.0" -m "Release v0.1.0" 2>$null
    git -C $work63 push -u origin main -q 2>$null
    git -C $work63 push origin "v0.1.0" -q 2>$null
    [System.IO.File]::WriteAllText((Join-Path $work63 "app.txt"), "v2`r`n", $utf8NoBom63)
    git -C $work63 add app.txt 2>$null
    git -C $work63 commit -m "feat(core): add fast release" -q 2>$null

    $relOut63 = & $psExe -NoProfile -ExecutionPolicy Bypass -File $calcSemverPs1 -RepoRoot $work63 -ExecuteTagAndPush -JsonOutput 2>$null | ConvertFrom-Json
    $remoteTags63 = (git -C $bare63 tag -l 2>$null) -join "`n"
    $remoteMain63 = (git -C $bare63 rev-parse refs/heads/main 2>$null)
    $localMain63 = (git -C $work63 rev-parse HEAD 2>$null)
    $tagMsg63 = (git -C $work63 tag -n20 v0.2.0 2>$null) -join "`n"
    $ErrorActionPreference = $prevEap63
    $relOk63 = ($null -ne $relOut63 -and $relOut63.tag_pushed -eq $true -and $relOut63.next_version -eq "v0.2.0" -and $relOut63.ahead_origin -eq 0 -and ($remoteTags63 -match 'v0\.2\.0') -and ($remoteMain63 -eq $localMain63) -and ($tagMsg63 -match 'Release v0\.2\.0') -and ($tagMsg63 -match 'feat\(core\): add fast release'))
    Assert-Condition $relOk63 "calculate-semver.ps1 -ExecuteTagAndPush pushes ahead main commits, tags HEAD with release notes, and pushes tag" "relOut63=$($relOut63 | ConvertTo-Json -Compress) remoteMain=$remoteMain63 localMain=$localMain63 tagMsg=$tagMsg63"

    $relMgrLatest63 = Get-Content -Path $releaseMgrSkill -Raw -Encoding UTF8
    $ctrlLatest63 = Get-Content -Path $controlSkill -Raw -Encoding UTF8
    $govOk63 = ($relMgrLatest63 -match '-ExecuteTagAndPush' -and $relMgrLatest63 -match 'No-Redundant-Probes Invariant' -and $ctrlLatest63 -match 'Prepare Commit' -and $ctrlLatest63 -match 'Direct Commit / Push / Release')
    Assert-Condition $govOk63 "ReleaseManager and Control skills enforce review-vs-direct commit/release flows without redundant git probes" "govOk63=$govOk63"
} finally {
    $ErrorActionPreference = $prevEap63
    if (Test-Path $tempRelDir63) { Remove-Item -LiteralPath $tempRelDir63 -Recurse -Force -ErrorAction SilentlyContinue }
}

# 64. Validating FEAT-CLI-003 (AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Capabilities & Live Model Catalog)
Write-Host "`n64. Validating FEAT-CLI-003 (AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Alignment)..." -ForegroundColor Yellow
$tempCli64 = Join-Path ([System.IO.Path]::GetTempPath()) ("cli64-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempCli64 -Force | Out-Null
$origPath64 = $env:PATH
try {
    $utf8NoBom64 = New-Object System.Text.UTF8Encoding($false)
    $mockAgyCmd = @(
        "@echo off",
        "echo gemini-4-neon-low Gemini 4 Neon (Low)",
        "echo gemini-4-neon-medium Gemini 4 Neon (Medium)",
        "echo gemini-4-neon-high Gemini 4 Neon (High)",
        "echo gemini-4-hydrogen-low Gemini 4 Hydrogen (Low)",
        "echo gemini-4-hydrogen-medium Gemini 4 Hydrogen (Medium)",
        "echo gemini-4-hydrogen-high Gemini 4 Hydrogen (High)"
    ) -join "`r`n"
    [System.IO.File]::WriteAllText((Join-Path $tempCli64 "agy.cmd"), $mockAgyCmd + "`r`n", $utf8NoBom64)
    $env:PATH = "$tempCli64;$origPath64"
    $probe64 = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\detect-models.ps1") -CachePath (Join-Path $tempCli64 "cache.json") -Force | ConvertFrom-Json
    $k1Ok64 = ($null -ne $probe64 -and $probe64.active_model_mapping.tier_4_deterministic -eq "gemini-4-hydrogen-low")
    Assert-Condition $k1Ok64 "FEAT-CLI-003 AC-1 ([K1]): detect-models.ps1 uses (^|[-_])mini token boundary so gemini-4-neon-low does not shadow gemini-4-hydrogen-low" "Got tier_4_deterministic=$($probe64.active_model_mapping.tier_4_deterministic)"
    $k2Ok64 = ($null -ne $probe64 -and $probe64.eco_quality_mapping.profile_a.eco -eq "gemini-4-hydrogen-low" -and $probe64.eco_quality_mapping.profile_b.eco -eq "gemini-4-hydrogen-medium" -and $modelTiersData.platform_preferences.antigravity.tier_4[0] -eq "gemini-4-hydrogen-low")
    Assert-Condition $k2Ok64 "FEAT-CLI-003 AC-2 ([K2]): AGY Eco resolves gemini-4-hydrogen-low (profile_a) and gemini-4-hydrogen-medium (profile_b) ahead of Enterprise 3.8-flash" "Got profile_a=$($probe64.eco_quality_mapping.profile_a.eco), profile_b=$($probe64.eco_quality_mapping.profile_b.eco)"
} finally {
    $env:PATH = $origPath64
    if (Test-Path $tempCli64) { Remove-Item -LiteralPath $tempCli64 -Recurse -Force -ErrorAction SilentlyContinue }
}

$cat64 = $modelTiersData.platform_preferences.copilot.model_catalog
$fable64 = $cat64 | Where-Object { $_.id -eq "claude-fable-5.2" } | Select-Object -First 1
$grok64 = $cat64 | Where-Object { $_.id -eq "grok-4.7" } | Select-Object -First 1
$k3Ok64 = ($null -ne $fable64 -and $fable64.input_per_m -eq 8.0 -and $fable64.cached_input_per_m -eq 0.2 -and $fable64.output_per_m -eq 40.0 -and $fable64.retention_note -match '30-day' -and $null -ne $grok64 -and $grok64.copilot_pro_available -eq $true -and $grok64.rate_verified -eq $false)
Assert-Condition $k3Ok64 "FEAT-CLI-003 AC-3 ([K3]): Copilot model_catalog registers claude-fable-5.2 (USD 8/0.20/40 + 30-day retention) and grok-4.7 (Copilot Pro + unverified flag)" "k3Ok64=$k3Ok64"

$agentDir64 = Join-Path $repoRoot ".github\agents"
$agentFiles64 = Get-ChildItem -Path $agentDir64 -Filter "*.agent.md"
$effCount64 = @($agentFiles64 | Where-Object { (Get-Content -Path $_.FullName -Raw -Encoding UTF8) -match '(?m)^reasoning-effort:\s*(low|medium|high)\s*$' }).Count
$relAgentLow64 = (Get-Content -Path (Join-Path $agentDir64 "ask-release-manager.agent.md") -Raw -Encoding UTF8) -match '(?m)^reasoning-effort:\s*low\s*$'
$copLatest64 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
$v1Ok64 = ($agentFiles64.Count -eq 5 -and $effCount64 -eq 5 -and $relAgentLow64 -and ($modelTiersData.platform_preferences.copilot.auto_tiers -contains "efficiency") -and ($modelTiersData.platform_preferences.copilot.fusion_tiers -contains "high") -and $copLatest64 -match '--auto-tier' -and $copLatest64 -match '--model fusion --fusion-tier' -and $copLatest64 -match '--reasoning-effort' -and $copLatest64 -match '--max-ai-credits' -and $copLatest64 -match '--usage-output-file' -and $copLatest64 -match '/worktree' -and $copLatest64 -match '/rewind' -and $copLatest64 -match '/security-review' -and $copLatest64 -match '/rubber-duck')
Assert-Condition $v1Ok64 "FEAT-CLI-003 AC-4 ([V1]): Copilot CLI 1.0.124 capabilities and reasoning-effort frontmatter on all 5 .agent.md profiles verified" "v1Ok64=$v1Ok64 effCount=$effCount64"

$commonWf64 = Get-Content -Path (Join-Path $repoRoot "COMMON_WORKFLOWS.md") -Raw -Encoding UTF8
$subLatest64 = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
$agentsLatest64 = Get-Content -Path (Join-Path $repoRoot "AGENTS.md") -Raw -Encoding UTF8
$v2Ok64 = (($modelTiersData.platform_preferences.antigravity.orchestration_tiers -contains "/boost") -and ($modelTiersData.platform_preferences.antigravity.orchestration_tiers -contains "/teamwork") -and ($modelTiersData.platform_preferences.antigravity.modes -contains "accept-edits") -and $agentsLatest64 -match 'update_steps' -and $agentsLatest64 -match '--json-schema' -and $agentsLatest64 -match 'usageIndicators' -and $agentsLatest64 -match 'BYOK' -and $agentsLatest64 -match '~/\.agents/skills' -and $subLatest64 -match '~/\.agents/skills' -and $commonWf64 -match '~/\.agents/skills')
Assert-Condition $v2Ok64 "FEAT-CLI-003 AC-5 ([V2]): AGY 1.5.28 / App 2.39.0 capabilities and ~/.agents/skills discovery precedence documented" "v2Ok64=$v2Ok64"

$agentsLen64 = (Get-Item (Join-Path $repoRoot "AGENTS.md")).Length
$subLen64 = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
Assert-Condition ($agentsLen64 -le 18500 -and $subLen64 -le 18500) "FEAT-CLI-003 AC-6: Frozen Prefix byte budgets respected (AGENTS.md=$agentsLen64 B, subagents.md=$subLen64 B <= 18500 B)" "Byte budget exceeded: AGENTS.md=$agentsLen64 B, subagents.md=$subLen64 B"

# 65. Validating FEAT-TOOL-006 Central Project Registry & Multi-Project Setup Updates
Write-Host "`n65. Validating FEAT-TOOL-006 Central Project Registry & Multi-Project Setup Updates..." -ForegroundColor Yellow
$tempReg65 = Join-Path ([System.IO.Path]::GetTempPath()) ("reg65-" + [guid]::NewGuid().ToString("N"))
$home65 = Join-Path $tempReg65 "home"
$projA65 = Join-Path $tempReg65 "projA"
$projB65 = Join-Path $tempReg65 "projB"
$projDry65 = Join-Path $tempReg65 "projDry"
$regFile65 = Join-Path $tempReg65 "custom-registry\projects.json"
New-Item -ItemType Directory -Path $home65, $projA65, $projB65, $projDry65 -Force | Out-Null
try {
    $setupPs1Path65 = Join-Path $repoRoot "scripts\setup-agent-skills.ps1"
    # AC-1: -DryRun and -Global must not write to projects.json; project setup auto-registers & upserts
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -TargetProject $projDry65 -Client copilot -DryRun -UserHome $home65 -RegistryPath $regFile65 | Out-Null
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -Global -Client copilot -UserHome $home65 -RegistryPath $regFile65 -Force | Out-Null
    $noRegAfterDryAndGlobal65 = (-not (Test-Path $regFile65))

    & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -TargetProject $projA65 -Client copilot -UserHome $home65 -RegistryPath $regFile65 | Out-Null
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -TargetProject $projB65 -Client agy -WithHooks -UserHome $home65 -RegistryPath $regFile65 | Out-Null
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -TargetProject $projA65 -Client copilot -Update -UserHome $home65 -RegistryPath $regFile65 | Out-Null

    $regJson65 = Get-Content -LiteralPath $regFile65 -Raw -Encoding UTF8 | ConvertFrom-Json
    $ac1Ok65 = ($noRegAfterDryAndGlobal65 -and $regJson65.version -eq 1 -and $regJson65.projects.Count -eq 2 -and ($regJson65.projects[0].client -eq "copilot") -and ($regJson65.projects[1].with_hooks -eq $true) -and (-not (Test-Path (Join-Path $projA65 "projects.json"))))
    Assert-Condition $ac1Ok65 "FEAT-TOOL-006 AC-1: setup-agent-skills.ps1 auto-registers & upserts projects without -DryRun/-Global pollution" "noReg=$noRegAfterDryAndGlobal65 count=$($regJson65.projects.Count)"

    # AC-2: -ListProjects displays index, path, settings, exists/missing without modifying registry
    $utf8NoBom65 = New-Object System.Text.UTF8Encoding($false)
    $regRawBefore65 = [System.IO.File]::ReadAllText($regFile65, $utf8NoBom65)
    $listOut65 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -ListProjects -RegistryPath $regFile65 2>&1) -join "`n"
    $regRawAfter65 = [System.IO.File]::ReadAllText($regFile65, $utf8NoBom65)
    $ac2Ok65 = (($listOut65 -match '\[1\]') -and ($listOut65 -match '\[2\]') -and ($listOut65 -match '\[exists\]') -and ($listOut65 -match 'client=copilot') -and ($listOut65 -match 'with_hooks=true') -and ($regRawBefore65 -eq $regRawAfter65))
    Assert-Condition $ac2Ok65 "FEAT-TOOL-006 AC-2: -ListProjects displays numbered projects and live existence status read-only" "listOut65=$listOut65"

    # AC-3: -Update -All updates all registered projects with -DryRun and -Force (.bak) semantics
    $copFileA65 = Join-Path $projA65 ".github\copilot-instructions.md"
    [System.IO.File]::WriteAllText($copFileA65, "# Customized in A`r`n", $utf8NoBom65)
    $dryAllOut65 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -Update -All -Force -DryRun -UserHome $home65 -RegistryPath $regFile65 2>&1) -join "`n"
    $noBakAfterDry65 = (-not (Test-Path "$copFileA65.bak"))
    $updAllOut65 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -Update -All -Force -UserHome $home65 -RegistryPath $regFile65 2>&1) -join "`n"
    $hasBakAfterForce65 = (Test-Path "$copFileA65.bak")
    $ac3Ok65 = (($dryAllOut65 -match 'Dry-Run') -and $noBakAfterDry65 -and ($updAllOut65 -match 'BACKUP') -and $hasBakAfterForce65)
    Assert-Condition $ac3Ok65 "FEAT-TOOL-006 AC-3: -Update -All updates all projects while preserving -DryRun and -Force (.bak)" "noBakAfterDry=$noBakAfterDry65 hasBakAfterForce=$hasBakAfterForce65"

    # AC-4: Missing project guardrail + -Prune (no-op under -DryRun)
    Remove-SafeReparsePoint (Join-Path $projB65 "_agents")
    Remove-Item -LiteralPath $projB65 -Recurse -Force
    $missDryOut65 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -Update -All -Prune -DryRun -UserHome $home65 -RegistryPath $regFile65 2>&1) -join "`n"
    $countBeforePrune65 = (Get-Content -LiteralPath $regFile65 -Raw -Encoding UTF8 | ConvertFrom-Json).projects.Count
    $missPruneOut65 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $setupPs1Path65 -Update -All -Prune -UserHome $home65 -RegistryPath $regFile65 2>&1) -join "`n"
    $countAfterPrune65 = (Get-Content -LiteralPath $regFile65 -Raw -Encoding UTF8 | ConvertFrom-Json).projects.Count
    $ac4Ok65 = (($missDryOut65 -match 'Skipping missing project path') -and ($missDryOut65 -match 'DRY-RUN: PRUNE') -and ($countBeforePrune65 -eq 2) -and ($missPruneOut65 -match '\[PRUNED\]') -and ($countAfterPrune65 -eq 1))
    Assert-Condition $ac4Ok65 "FEAT-TOOL-006 AC-4: Missing project skips safely and -Prune removes stale entries (no-op under -DryRun)" "before=$countBeforePrune65 after=$countAfterPrune65"
} finally {
    Remove-SafeReparsePoint (Join-Path $projA65 ".agents")
    Remove-SafeReparsePoint (Join-Path $projB65 "_agents")
    if (Test-Path $tempReg65) { Remove-Item -LiteralPath $tempReg65 -Recurse -Force -ErrorAction SilentlyContinue }
}

# 66. Validating FEAT-GOV-003 Strict Spec-First & Anti-Vibe-Coding Enforcement (AC-1 through AC-6)
Write-Host "`n66. Validating FEAT-GOV-003 Strict Spec-First & Anti-Vibe-Coding Enforcement..." -ForegroundColor Yellow
$agentsTxt66 = Get-Content -Path (Join-Path $repoRoot "AGENTS.md") -Raw -Encoding UTF8
$subTxt66 = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
$copTxt66 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
$ctrlTxt66 = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8

# FEAT-GOV-003 AC-1: Hard Spec-First Workflow Gate & removal of 'proceeding directly' bypass
$ac1Gov66 = ($agentsTxt66 -match 'Hard Spec-First Gate') -and ($subTxt66 -match 'HALTS') -and ($copTxt66 -match 'Hard Spec-First Gate') -and ($ctrlTxt66 -match 'Hard Spec-First Workflow Gate') -and ($agentsTxt66 -notmatch 'proceeding directly') -and ($copTxt66 -notmatch 'proceeding directly') -and ($ctrlTxt66 -notmatch 'proceeding directly')
Assert-Condition $ac1Gov66 "FEAT-GOV-003 AC-1: Governance docs and ask-control enforce Hard Spec-First Gate without 'proceeding directly' bypass" "ac1Gov66=$ac1Gov66"

# FEAT-GOV-003 AC-2: Mandatory Bugfix Doc-Conflict-Check & Bugfix-Trace
$ac2Gov66 = ($agentsTxt66 -match 'Doc-Conflict-Check') -and ($agentsTxt66 -match 'Bugfix-Trace') -and ($subTxt66 -match 'Doc-Conflict-Check') -and ($subTxt66 -match 'Bugfix-Trace') -and ($copTxt66 -match 'Doc-Conflict-Check') -and ($copTxt66 -match 'Bugfix-Trace') -and ($ctrlTxt66 -match 'Doc-Conflict-Check') -and ($ctrlTxt66 -match 'Bugfix-Trace')
Assert-Condition $ac2Gov66 "FEAT-GOV-003 AC-2: Governance docs and ask-control require Bugfix Doc-Conflict-Check and Bugfix-Trace" "ac2Gov66=$ac2Gov66"

$tempGov66 = Join-Path ([System.IO.Path]::GetTempPath()) ("gov66-" + [guid]::NewGuid().ToString("N"))
$govFeatRepo = Join-Path $tempGov66 "feat-repo"
$govReqRepo = Join-Path $tempGov66 "req-repo"
$legRepo = Join-Path $tempGov66 "legacy-repo"
$protoRepo = Join-Path $tempGov66 "proto-repo"
New-Item -ItemType Directory -Path (Join-Path $govFeatRepo "docs\features"), (Join-Path $govFeatRepo "src"), (Join-Path $govReqRepo "src"), (Join-Path $legRepo "src"), (Join-Path $protoRepo "docs\features"), (Join-Path $protoRepo "src") -Force | Out-Null
$prevEap66 = $ErrorActionPreference
try {
    $utf8NoBom66 = New-Object System.Text.UTF8Encoding($false)
    $ErrorActionPreference = 'Continue'
    foreach ($r in @($govFeatRepo, $govReqRepo, $legRepo, $protoRepo)) {
        git -C $r init -q 2>$null
        git -C $r config user.email "test@example.com" 2>$null
        git -C $r config user.name "Test" 2>$null
    }

    # FEAT-GOV-003 AC-3 & AC-4: Governed repo with docs/features (no active APPROVED/IN_PROGRESS spec)
    [System.IO.File]::WriteAllText((Join-Path $govFeatRepo "docs\features\FEAT-DONE-001.md"), "---`r`nid: FEAT-DONE-001`r`nstatus: IMPLEMENTED`r`n---`r`n", $utf8NoBom66)
    [System.IO.File]::WriteAllText((Join-Path $govFeatRepo "docs\ROADMAP.md"), "# Roadmap`r`n", $utf8NoBom66)
    [System.IO.File]::WriteAllText((Join-Path $govFeatRepo "src\app.ts"), "export const v = 1;`r`n", $utf8NoBom66)
    git -C $govFeatRepo add . 2>$null
    git -C $govFeatRepo commit -m "init" -q 2>$null
    [System.IO.File]::WriteAllText((Join-Path $govFeatRepo "src\app.ts"), "export const v = 2;`r`n", $utf8NoBom66)

    $fgFail66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $govFeatRepo -SkipLint -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $fgBugfix66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $govFeatRepo -SkipLint -Bugfix -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    Assert-Condition ($fgFail66.status -eq "fail" -and $fgFail66.failed_step -eq "SpecFirstGate" -and $fgBugfix66.status -eq "pass") "FEAT-GOV-003 AC-3: run-fast-gate.ps1 fails SpecFirstGate without active spec and passes with -Bugfix" "fail=$($fgFail66 | ConvertTo-Json -Compress) bugfix=$($fgBugfix66 | ConvertTo-Json -Compress)"

    # FEAT-GOV-003 AC-3: REQUIREMENTS.md delta (PROPOSED fails, IN_PROGRESS passes)
    [System.IO.File]::WriteAllText((Join-Path $govReqRepo "REQUIREMENTS.md"), "# Requirements`r`n### [REQ-CORE-001] Base`r`n- **Status**: PROPOSED`r`n", $utf8NoBom66)
    [System.IO.File]::WriteAllText((Join-Path $govReqRepo "src\core.ts"), "export const c = 1;`r`n", $utf8NoBom66)
    git -C $govReqRepo add . 2>$null
    git -C $govReqRepo commit -m "init" -q 2>$null
    [System.IO.File]::WriteAllText((Join-Path $govReqRepo "src\core.ts"), "export const c = 2;`r`n", $utf8NoBom66)
    $fgReqFail66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $govReqRepo -SkipLint -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    [System.IO.File]::WriteAllText((Join-Path $govReqRepo "REQUIREMENTS.md"), "# Requirements`r`n### [REQ-CORE-001] Base`r`n- **Status**: IN_PROGRESS`r`n", $utf8NoBom66)
    $fgReqPass66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $govReqRepo -SkipLint -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    Assert-Condition ($fgReqFail66.status -eq "fail" -and $fgReqFail66.failed_step -eq "SpecFirstGate" -and $fgReqPass66.status -eq "pass") "FEAT-GOV-003 AC-3: run-fast-gate.ps1 enforces REQ-* delta (PROPOSED fails, IN_PROGRESS passes)" "reqFail=$($fgReqFail66 | ConvertTo-Json -Compress) reqPass=$($fgReqPass66 | ConvertTo-Json -Compress)"

    # FEAT-GOV-003 AC-4: prepare-commit Doc-Sync Gate (doc_sync_required -> ready with -Bugfix, -SkipDocSync, or ROADMAP update)
    $pcBlock66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $govFeatRepo -Direct -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $pcBugfix66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $govFeatRepo -Direct -Bugfix -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $pcSkip66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $govFeatRepo -Direct -SkipDocSync -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    [System.IO.File]::WriteAllText((Join-Path $govFeatRepo "docs\ROADMAP.md"), "# Roadmap`r`n- Updated`r`n", $utf8NoBom66)
    $pcSync66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $govFeatRepo -Direct -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $ac4Ok66 = ($pcBlock66.status -eq "doc_sync_required" -and $pcBlock66.doc_sync_status -eq "required" -and $pcBugfix66.status -eq "ready" -and $pcBugfix66.doc_sync_status -eq "bypassed_bugfix" -and $pcSkip66.status -eq "ready" -and $pcSkip66.doc_sync_status -eq "skipped" -and $pcSync66.status -eq "ready" -and $pcSync66.doc_sync_status -eq "pass")
    Assert-Condition $ac4Ok66 "FEAT-GOV-003 AC-4: prepare-commit.ps1 blocks missing Doc-Sync (doc_sync_required) and passes on -Bugfix, -SkipDocSync, or doc update" "block=$($pcBlock66.status) bugfix=$($pcBugfix66.status) skip=$($pcSkip66.status) sync=$($pcSync66.status)"

    # FEAT-GOV-003 AC-5: Legacy (uninitialized) and Prototype (.agent-lint.json) downgrade to warnings
    [System.IO.File]::WriteAllText((Join-Path $legRepo "src\leg.ts"), "export const x = 1;`r`n", $utf8NoBom66)
    $fgLeg66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $legRepo -SkipLint -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $pcLeg66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $legRepo -Direct -JsonOutput 2>$null | Out-String) | ConvertFrom-Json

    [System.IO.File]::WriteAllText((Join-Path $protoRepo ".agent-lint.json"), '{"governance_strictness":"Prototype"}' + "`r`n", $utf8NoBom66)
    [System.IO.File]::WriteAllText((Join-Path $protoRepo "docs\features\FEAT-P-001.md"), "---`r`nid: FEAT-P-001`r`nstatus: PROPOSED`r`n---`r`n", $utf8NoBom66)
    [System.IO.File]::WriteAllText((Join-Path $protoRepo "src\proto.ts"), "export const p = 1;`r`n", $utf8NoBom66)
    git -C $protoRepo add . 2>$null
    git -C $protoRepo commit -m "init" -q 2>$null
    [System.IO.File]::WriteAllText((Join-Path $protoRepo "src\proto.ts"), "export const p = 2;`r`n", $utf8NoBom66)
    $fgProto66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $runFastGatePs1 -ProjectRoot $protoRepo -SkipLint -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $pcProto66 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $prepCommitPs1 -RepoRoot $protoRepo -Direct -JsonOutput 2>$null | Out-String) | ConvertFrom-Json

    $ac5Ok66 = ($fgLeg66.status -eq "pass" -and ($fgLeg66.warnings -join "`n") -match '\[SpecMissing\]' -and $pcLeg66.status -eq "ready" -and ($pcLeg66.warnings -join "`n") -match '\[DocSyncMissing\]' -and $fgProto66.status -eq "pass" -and ($fgProto66.warnings -join "`n") -match '\[SpecMissing\]' -and $pcProto66.status -eq "ready" -and ($pcProto66.warnings -join "`n") -match '\[DocSyncMissing\]')
    Assert-Condition $ac5Ok66 "FEAT-GOV-003 AC-5: Legacy and Prototype repos downgrade Spec-First/Doc-Sync to [SpecMissing]/[DocSyncMissing] warnings" "fgLeg=$($fgLeg66.status) pcLeg=$($pcLeg66.status) fgProto=$($fgProto66.status) pcProto=$($pcProto66.status)"
} finally {
    $ErrorActionPreference = $prevEap66
    if (Test-Path $tempGov66) { Remove-Item -LiteralPath $tempGov66 -Recurse -Force -ErrorAction SilentlyContinue }
}

# FEAT-GOV-003 AC-6: Byte budgets <= 18500 B
$agentsLen66 = (Get-Item (Join-Path $repoRoot "AGENTS.md")).Length
$subLen66 = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
Assert-Condition ($agentsLen66 -le 18500 -and $subLen66 -le 18500) "FEAT-GOV-003 AC-6: AGENTS.md ($agentsLen66 B) and rules/subagents.md ($subLen66 B) remain <= 18500 B" "Byte budget exceeded: AGENTS=$agentsLen66, subagents=$subLen66"

# 67. Validating FEAT-GOV-004 Goal-Driven Review Criteria Catalog & Review Profiles (AC-1 through AC-5)
Write-Host "`n67. Validating FEAT-GOV-004 Goal-Driven Review Criteria Catalog & Review Profiles..." -ForegroundColor Yellow
$tsSkill67 = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8
$tsAgent67 = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-troubleshooter.agent.md") -Raw -Encoding UTF8
$ctrlSkill67 = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8
$copInstr67 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8

# FEAT-GOV-004 AC-1: Vague review scoping via ask_question / prompt with Quick-Diff (Recommended)
$ac1Ok67 = ($ctrlSkill67 -match 'ask_question') -and ($ctrlSkill67 -match 'Quick-Diff \(Recommended\)') -and ($copInstr67 -match 'Quick-Diff \(Recommended\)')
Assert-Condition $ac1Ok67 "FEAT-GOV-004 AC-1: Underspecified review requests trigger concise scoping prompt with Quick-Diff (Recommended)" "ac1Ok67=$ac1Ok67"

# FEAT-GOV-004 AC-2: 6 Review Profiles + 5-Dimension Criteria Catalog
$profiles67 = @('Quick-Diff', 'Deep-Module', 'Security', 'Release-Readiness', 'Architecture-Only', 'Performance')
$dims67 = @('Spec & Contract Fidelity', 'Correctness & Edge Cases', 'Concurrency & State', 'Security & Boundaries', 'Test Effectiveness')
$profMissing67 = @($profiles67 | Where-Object { ($tsSkill67 -notmatch [regex]::Escape($_)) -or ($tsAgent67 -notmatch [regex]::Escape($_)) -or ($ctrlSkill67 -notmatch [regex]::Escape($_)) -or ($copInstr67 -notmatch [regex]::Escape($_)) })
$dimMissing67 = @($dims67 | Where-Object { $tsSkill67 -notmatch [regex]::Escape($_) })
Assert-Condition ($profMissing67.Count -eq 0 -and $dimMissing67.Count -eq 0) "FEAT-GOV-004 AC-2: All 6 Review Profiles and 5 Criteria Dimensions defined across skills and agent routing" "profMissing=$($profMissing67 -join ',') dimMissing=$($dimMissing67 -join ',')"

# FEAT-GOV-004 AC-3: Automatic shift-left deterministic pre-check on modified code
$ac3Ok67 = ($tsSkill67 -match 'Shift-Left Deterministic Pre-Check') -and ($ctrlSkill67 -match 'shift-left deterministic checks') -and ($copInstr67 -match 'shift-left checks') -and ($tsAgent67 -match 'shift-left deterministic checks')
Assert-Condition $ac3Ok67 "FEAT-GOV-004 AC-3: Reviews run read-only shift-left deterministic checks first when code changes exist" "ac3Ok67=$ac3Ok67"

# FEAT-GOV-004 AC-4: Evidence-only [K]/[V] findings and CONVERGED / BLOCKED stop states
$ac4Ok67 = ($tsSkill67 -match 'REVIEW STATUS: CONVERGED') -and ($tsSkill67 -match 'REVIEW STATUS: BLOCKED') -and ($tsAgent67 -match 'REVIEW STATUS: CONVERGED') -and ($tsAgent67 -match 'BLOCKED') -and ($ctrlSkill67 -match 'REVIEW STATUS: CONVERGED') -and ($copInstr67 -match 'REVIEW STATUS: CONVERGED')
Assert-Condition $ac4Ok67 "FEAT-GOV-004 AC-4: Evidence-only [K]/[V] findings and CONVERGED/BLOCKED stop states enforced" "ac4Ok67=$ac4Ok67"

# FEAT-GOV-004 AC-5: No new .github/instructions/ file + <= 18500 B Frozen Prefix budgets
$instrFiles67 = @(Get-ChildItem -Path (Join-Path $repoRoot ".github\instructions") -Filter "*.instructions.md" -File)
$noRevInstr67 = -not (Test-Path (Join-Path $repoRoot ".github\instructions\review.instructions.md"))
Assert-Condition ($noRevInstr67 -and $instrFiles67.Count -eq 5 -and $agentsLen66 -le 18500 -and $subLen66 -le 18500) "FEAT-GOV-004 AC-5: No new .github/instructions/ file created (count=$($instrFiles67.Count)) and Frozen Prefix budgets <= 18500 B" "noRev=$noRevInstr67 count=$($instrFiles67.Count) agents=$agentsLen66 sub=$subLen66"

# 68. Validating FEAT-GOV-005 Concept Pre-Distillation Readiness Gate (AC-1 through AC-5)
Write-Host "`n68. Validating FEAT-GOV-005 Concept Pre-Distillation Readiness Gate..." -ForegroundColor Yellow
$conceptTmpl68 = Get-Content -Path (Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md") -Raw -Encoding UTF8
$conceptInstr68 = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
$csSkill68 = Get-Content -Path (Join-Path $repoRoot "skills\ask-contract-specialist\SKILL.md") -Raw -Encoding UTF8
$csAgent68 = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-contract-specialist.agent.md") -Raw -Encoding UTF8

# FEAT-GOV-005 AC-1: 7-Dimension Concept Readiness & Template Upgrade
$dims68 = @('Non-Goals / Out of Scope', 'Pre-Distillation Readiness Checklist', 'Actors & User Story', 'Data / API / CLI Contracts', 'Error, Boundary, Concurrency & State', 'Dependencies, Phasing & Target Module', 'Testable Preview ACs & Verification Strategy')
$dimMiss68 = @($dims68 | Where-Object { ($conceptTmpl68 -notmatch [regex]::Escape($_)) -or ($conceptInstr68 -notmatch [regex]::Escape($_)) })
$ac1Ok68 = ($dimMiss68.Count -eq 0 -and $conceptTmpl68 -match 'Zero Open Questions & Zero Placeholders' -and $conceptInstr68 -match 'multi-feature split optional')
Assert-Condition $ac1Ok68 "FEAT-GOV-005 AC-1: CONCEPT_TEMPLATE.md and concepts.instructions.md define Non-Goals and 7-dimension Readiness Checklist" "dimMiss=$($dimMiss68 -join ',') ac1Ok68=$ac1Ok68"

# FEAT-GOV-005 AC-2: Halt-and-Clarify on Discovered Gaps
$haltTargets68 = @($csSkill68, $csAgent68, $ctrlSkill67, $copInstr67, $conceptInstr68)
$ac2Ok68 = (@($haltTargets68 | Where-Object { ($_ -notmatch 'Pre-Distillation Readiness Check') -or ($_ -notmatch 'Halt-and-Clarify') -or ($_ -notmatch 'Q-x') -or ($_ -notmatch 'unarchived') }).Count -eq 0)
Assert-Condition $ac2Ok68 "FEAT-GOV-005 AC-2: Halt-and-Clarify write-back ([ ] Q-x, unarchived, zero guessing) enforced across skills, agents, and instructions" "ac2Ok68=$ac2Ok68"

# FEAT-GOV-005 AC-3: Deterministic Script Readiness Gate (inspect-feature-specs.ps1)
$specScript68 = Join-Path $repoRoot "scripts\inspect-feature-specs.ps1"
$tempGov68 = Join-Path ([System.IO.Path]::GetTempPath()) ("gov68-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path (Join-Path $tempGov68 "docs\concepts\drafts"), (Join-Path $tempGov68 "docs\features") -Force | Out-Null
$prevEap68 = $ErrorActionPreference
try {
    $utf8NoBom68 = New-Object System.Text.UTF8Encoding($false)
    $ErrorActionPreference = 'Continue'
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\ROADMAP.md"), "# Roadmap`r`n| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |`r`n| :--- | :--- | :--- | :--- | :--- | :--- | :--- |`r`n`r`n---`r`n## Summary`r`n", $utf8NoBom68)

    # 3a. Missing concept -> not_found + exit 1
    $missRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -CheckConceptReadiness -ConceptId "CONCEPT-MISSING-999" -JsonOutput 2>$null | Out-String)
    $missExit68 = $LASTEXITCODE
    $missObj68 = $missRaw68 | ConvertFrom-Json

    # 3b. Blocked concept (missing Non-Goals, unchecked Q-1, unchecked readiness, TBD & <placeholder> outside code spans)
    $badConcept68 = @'
# Concept: Blocked
```yaml
---
id: CONCEPT-BAD-001
title: "Blocked Concept"
status: DRAFT
scope: "GOV"
target_feature: "FEAT-BAD-001"
author: "User / Agent"
created: "2026-12-18"
---
```
## 1. Problem Statement & Motivation
Details are TBD and need <missing_actor>.
## 5. Open Questions
- [ ] **Q-1**: Unresolved question
### Pre-Distillation Readiness Checklist
- [ ] **1. Actors & User Story**: Pending
'@
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\concepts\drafts\CONCEPT-BAD-001-blocked.md"), ($badConcept68 -replace "`r?`n", "`r`n"), $utf8NoBom68)
    $badRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -CheckConceptReadiness -ConceptId "CONCEPT-BAD-001" -JsonOutput 2>$null | Out-String)
    $badExit68 = $LASTEXITCODE
    $badObj68 = $badRaw68 | ConvertFrom-Json

    # 3c. -New with blocked -ConceptId -> exit 1 & no FEAT created
    $rmBefore68 = Get-Content -Path (Join-Path $tempGov68 "docs\ROADMAP.md") -Raw -Encoding UTF8
    $newBlockedRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -New -Id "FEAT-BAD-001" -Title "Blocked Feature" -Scope "GOV" -ConceptId "CONCEPT-BAD-001" -JsonOutput 2>$null | Out-String)
    $newBlockedExit68 = $LASTEXITCODE
    $rmAfter68 = Get-Content -Path (Join-Path $tempGov68 "docs\ROADMAP.md") -Raw -Encoding UTF8
    $noFeatCreated68 = (-not (Test-Path (Join-Path $tempGov68 "docs\features\FEAT-BAD-001-blocked-feature.md"))) -and ($rmBefore68 -eq $rmAfter68)

    # 3d. Ready concept (with backtick `TBD` and `<placeholder>` inside code spans only)
    $okConcept68 = @'
# Concept: Ready
```yaml
---
id: CONCEPT-OK-001
title: "Ready Concept"
status: APPROVED
scope: "GOV"
target_feature: "FEAT-OK-001"
author: "User / Agent"
created: "2026-12-18"
---
```
## 1. Problem Statement & Motivation
Actors and value defined; rejects `TBD` or `<placeholder>` in prose when quoted.
### Non-Goals / Out of Scope
- Out of scope item.
## 5. Open Questions
- [x] **Q-1**: Decided.
### Pre-Distillation Readiness Checklist
- [x] **1. Actors & User Story**: Done
- [x] **2. Non-Goals / Out of Scope**: Done
- [x] **3. Data / API / CLI Contracts**: Done
- [x] **4. Error, Boundary, Concurrency & State Rules**: Done
- [x] **5. Dependencies, Phasing & Target Module**: Done
- [x] **6. Testable Preview ACs & Verification Strategy**: Done
- [x] **7. Zero Open Questions & Zero Placeholders**: Done
'@
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\concepts\drafts\CONCEPT-OK-001-ready.md"), ($okConcept68 -replace "`r?`n", "`r`n"), $utf8NoBom68)
    $okRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -CheckConceptReadiness -ConceptId "CONCEPT-OK-001" -JsonOutput 2>$null | Out-String)
    $okExit68 = $LASTEXITCODE
    $okObj68 = $okRaw68 | ConvertFrom-Json

    # 3e. -New with ready -ConceptId & backward-compatible -New without -ConceptId
    $newOkRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -New -Id "FEAT-OK-001" -Title "Ready Feature" -Scope "GOV" -ConceptId "CONCEPT-OK-001" -JsonOutput 2>$null | Out-String)
    $newOkExit68 = $LASTEXITCODE
    $newOkObj68 = $newOkRaw68 | ConvertFrom-Json
    $newCompatRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -New -Id "FEAT-COMPAT-001" -Title "Compat Feature" -Scope "GOV" -JsonOutput 2>$null | Out-String)
    $newCompatExit68 = $LASTEXITCODE
    $newCompatObj68 = $newCompatRaw68 | ConvertFrom-Json

    $ac3Ok68 = ($missObj68.status -eq "not_found" -and $missExit68 -eq 1 -and $badObj68.status -eq "blocked" -and $badExit68 -eq 1 -and $badObj68.open_questions_count -ge 1 -and $badObj68.unchecked_readiness_count -ge 1 -and $badObj68.placeholder_count -ge 2 -and $newBlockedExit68 -eq 1 -and $noFeatCreated68 -and $okObj68.status -eq "ready" -and $okExit68 -eq 0 -and $okObj68.open_questions_count -eq 0 -and $okObj68.unchecked_readiness_count -eq 0 -and $okObj68.placeholder_count -eq 0 -and $newOkExit68 -eq 0 -and $newOkObj68.status -eq "created" -and $newCompatExit68 -eq 0 -and $newCompatObj68.status -eq "created")
    Assert-Condition $ac3Ok68 "FEAT-GOV-005 AC-3: inspect-feature-specs.ps1 -CheckConceptReadiness and -New -ConceptId enforce readiness deterministically" "miss=$($missObj68.status)/$missExit68 bad=$($badObj68.status)/$badExit68 q=$($badObj68.open_questions_count) u=$($badObj68.unchecked_readiness_count) p=$($badObj68.placeholder_count) noFeat=$noFeatCreated68 ok=$($okObj68.status)/$okExit68 newOk=$newOkExit68 compat=$newCompatExit68"

    $rmFinal68 = Get-Content -Path (Join-Path $tempGov68 "docs\ROADMAP.md") -Raw -Encoding UTF8
    $rmSummaryIdx68 = $rmFinal68.IndexOf("## Summary")
    $rmFeatIdx68 = $rmFinal68.IndexOf('`FEAT-OK-001`')
    $lintDocs68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-docs.ps1") -RepoRoot $tempGov68 -JsonOutput 2>$null | Out-String) | ConvertFrom-Json
    $rmTableOk68 = ($rmFinal68 -notmatch '\$Id|\$Scope|\$TargetRelease') -and ($rmFeatIdx68 -gt 0) -and ($rmSummaryIdx68 -gt $rmFeatIdx68) -and ($rmFinal68 -match '\[features/FEAT-OK-001-ready-feature\.md\]\(features/FEAT-OK-001-ready-feature\.md\)') -and ($null -ne $lintDocs68 -and $lintDocs68.status -eq "pass")
    Assert-Condition $rmTableOk68 "inspect-feature-specs.ps1 -New expands ROADMAP variables, inserts inside table, and preserves valid relative links" "rmFinal68=$rmFinal68"

    # 3f. Hardened concept readiness checks (broken link, abs path, <7 checklist items, ARCHIVED, Open Points, FEAT-GOV-XXX)
    $hardBadConcept68 = @'
# Concept: Hardened Blocked
```yaml
---
id: CONCEPT-HARD-001
title: "Hardened Blocked Concept"
status: ARCHIVED
scope: "GOV"
target_feature: "FEAT-GOV-XXX"
author: "User / Agent"
created: "2026-12-23"
---
```
## 1. Problem Statement & Motivation
See [missing](../other/missing.md) and [abs](C:\temp\file.md). Still TO CLARIFY.
### Non-Goals / Out of Scope
- Excluded.
## 5. Open Points
- [ ] Unresolved open point
### Pre-Distillation Readiness Checklist
- [x] **1. Actors & User Story**: Done
'@
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\concepts\drafts\CONCEPT-HARD-001-blocked.md"), ($hardBadConcept68 -replace "`r?`n", "`r`n"), $utf8NoBom68)
    $hardBadRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -CheckConceptReadiness -ConceptId "CONCEPT-HARD-001" -JsonOutput 2>$null | Out-String)
    $hardBadExit68 = $LASTEXITCODE
    $hardBadObj68 = $hardBadRaw68 | ConvertFrom-Json
    $hardBadIssuesStr68 = ($hardBadObj68.issues -join ' | ')
    $hardBadOk68 = ($hardBadExit68 -eq 1 -and $hardBadObj68.status -eq "blocked" -and $hardBadObj68.open_questions_count -ge 1 -and $hardBadObj68.broken_links_count -ge 1 -and $hardBadObj68.absolute_violations_count -ge 1 -and $hardBadIssuesStr68 -match 'ARCHIVED' -and $hardBadIssuesStr68 -match 'all 7 dimensions')
    Assert-Condition $hardBadOk68 "inspect-feature-specs.ps1 -CheckConceptReadiness catches ARCHIVED, <7 items, Open Points, FEAT-*-XXX, broken/abs links" "exit=$hardBadExit68 issues=$hardBadIssuesStr68"

    # 3g. -ArchiveConcept rewrites drafts/ -> archive/ links inside docs/features/*.md
    $archRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -ArchiveConcept "CONCEPT-OK-001" -JsonOutput 2>$null | Out-String)
    $archExit68 = $LASTEXITCODE
    $archObj68 = $archRaw68 | ConvertFrom-Json
    $featOkTxt68 = Get-Content -Path (Join-Path $tempGov68 "docs\features\FEAT-OK-001-ready-feature.md") -Raw -Encoding UTF8
    $archRewriteOk68 = ($archExit68 -eq 0 -and $archObj68.status -eq "archived" -and $featOkTxt68 -match '\.\./concepts/archive/CONCEPT-OK-001-ready\.md' -and $featOkTxt68 -notmatch '\.\./concepts/drafts/CONCEPT-OK-001-ready\.md')
    Assert-Condition $archRewriteOk68 "inspect-feature-specs.ps1 -ArchiveConcept automatically rewrites draft->archive links in FEAT-*.md" "exit=$archExit68 updated=$($archObj68.updated_links_files -join ',')"

    # 3h. -ValidateFeature blocks incomplete/inconsistent FEAT-*.md and passes on clean complete FEAT-*.md
    $badFeat68 = @'
# Feature Specification: Bad Feature
```yaml
---
id: FEAT-BADVAL-001
title: "Bad Feature"
phase: 1
status: PROPOSED
target_release: "v0.1.0"
scope: "GOV"
depends_on: ["FEAT-DOES-NOT-EXIST"]
---
```
## 1. Executive Summary
Incomplete with TBD and [broken](../missing/doc.md) and [abs](file:///tmp/x.md).
## 5. Open Questions
- [ ] **Q-1**: Still open
'@
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\features\FEAT-BADVAL-001-bad.md"), ($badFeat68 -replace "`r?`n", "`r`n"), $utf8NoBom68)
    $valBadRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -ValidateFeature -Id "FEAT-BADVAL-001" -JsonOutput 2>$null | Out-String)
    $valBadExit68 = $LASTEXITCODE
    $valBadObj68 = $valBadRaw68 | ConvertFrom-Json

    $goodFeat68 = @'
# Feature Specification: Clean Feature
```yaml
---
id: FEAT-CLEAN-001
title: "Clean Feature"
phase: 1
status: PROPOSED
target_release: "v0.1.0"
scope: "GOV"
depends_on: ["FEAT-OK-001"]
---
```
> **Parent Hub / Index**: [ROADMAP.md](../ROADMAP.md)  
> **Source Concept**: [CONCEPT-OK-001-ready.md](../concepts/archive/CONCEPT-OK-001-ready.md)

## 1. Executive Summary & Objective
Fully specified clean feature with zero open points.

## 2. User Story
> **As a** developer, **I want** validated specs, **so that** implementation proceeds without guessing.

## 3. Acceptance Criteria (Given-When-Then)
- [ ] **AC-1**: **Given** a clean feature spec, **When** validated, **Then** it returns ready with exit 0.

## 4. Non-Goals / Out of Scope
- No external integrations.

## 5. Architecture & Technical Constraints
- Target Module: Governance scripts.

## 7. Traceability & Verification
- Target Test Suite: `scripts/test-skills.ps1`
'@
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\features\FEAT-CLEAN-001-clean.md"), ($goodFeat68 -replace "`r?`n", "`r`n"), $utf8NoBom68)
    Add-Content -Path (Join-Path $tempGov68 "docs\ROADMAP.md") -Value '| Phase 1 | `FEAT-CLEAN-001` | Clean Feature | PROPOSED | `GOV` | [features/FEAT-CLEAN-001-clean.md](features/FEAT-CLEAN-001-clean.md) | `v0.1.0` |'
    $valGoodRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -ValidateFeature -Id "FEAT-CLEAN-001" -JsonOutput 2>$null | Out-String)
    $valGoodExit68 = $LASTEXITCODE
    $valGoodObj68 = $valGoodRaw68 | ConvertFrom-Json

    $valFeatOk68 = ($valBadExit68 -eq 1 -and $valBadObj68.status -eq "blocked" -and $valBadObj68.open_questions_count -ge 1 -and $valBadObj68.placeholder_count -ge 1 -and $valBadObj68.broken_links_count -ge 1 -and $valBadObj68.absolute_violations_count -ge 1 -and $valBadObj68.broken_depends_count -ge 1 -and $valGoodExit68 -eq 0 -and $valGoodObj68.status -eq "ready")
    Assert-Condition $valFeatOk68 "inspect-feature-specs.ps1 -ValidateFeature enforces completeness, zero open points/placeholders, valid links and depends_on" "badExit=$valBadExit68 badStatus=$($valBadObj68.status) deps=$($valBadObj68.broken_depends_count) goodExit=$valGoodExit68 goodIssues=$($valGoodObj68.issues -join '; ')"

    # 3i. Multiline depends_on (broken ref caught) and multiline AC-1 Given-When-Then (passes)
    $mlFeat68 = @'
# Feature Specification: Multiline Feature
```yaml
---
id: FEAT-ML-001
title: "Multiline Feature"
phase: 1
status: PROPOSED
target_release: "v0.1.0"
scope: "GOV"
depends_on:
  - FEAT-OK-001
  - FEAT-MISSING-ML
---
```
## 1. Executive Summary
Tests multiline YAML depends_on and multiline AC parsing.

## 2. User Story
> **As a** developer, **I want** multiline specs parsed accurately, **so that** valid ACs pass and broken dependencies fail.

## 3. Acceptance Criteria
- [ ] **AC-1**: Multiline behavior
  - **Given** a multiline AC block
  - **When** validation executes
  - **Then** the AC is accepted as concrete.

## 4. Non-Goals / Out of Scope
- None.

## 5. Architecture & Technical Constraints
- Target Module: Governance scripts.

## 6. Traceability & Verification
- Target Test Suite: `scripts/test-skills.ps1`
'@
    [System.IO.File]::WriteAllText((Join-Path $tempGov68 "docs\features\FEAT-ML-001-ml.md"), ($mlFeat68 -replace "`r?`n", "`r`n"), $utf8NoBom68)
    Add-Content -Path (Join-Path $tempGov68 "docs\ROADMAP.md") -Value '| Phase 1 | `FEAT-ML-001` | Multiline Feature | PROPOSED | `GOV` | [features/FEAT-ML-001-ml.md](features/FEAT-ML-001-ml.md) | `v0.1.0` |'
    $mlRaw68 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File $specScript68 -RepoRoot $tempGov68 -ValidateFeature -Id "FEAT-ML-001" -JsonOutput 2>$null | Out-String)
    $mlExit68 = $LASTEXITCODE
    $mlObj68 = $mlRaw68 | ConvertFrom-Json
    $mlIssues68 = ($mlObj68.issues -join ' | ')
    $mlOk68 = ($mlExit68 -eq 1 -and $mlObj68.broken_depends_count -eq 1 -and $mlIssues68 -match 'FEAT-MISSING-ML' -and $mlIssues68 -notmatch 'No concrete Given-When-Then')
    Assert-Condition $mlOk68 "inspect-feature-specs.ps1 -ValidateFeature handles multiline depends_on and multiline AC blocks" "exit=$mlExit68 deps=$($mlObj68.broken_depends_count) issues=$mlIssues68"
} finally {
    $ErrorActionPreference = $prevEap68
    if (Test-Path $tempGov68) { Remove-Item -LiteralPath $tempGov68 -Recurse -Force -ErrorAction SilentlyContinue }
}

# FEAT-GOV-005 AC-4: Conditional Refinement Gate & Frozen Prefix Compliance
$condTargets68 = @($csSkill68, $csAgent68, $ctrlSkill67, $copInstr67)
$condOk68 = (@($condTargets68 | Where-Object { ($_ -notmatch 'Conditional Refinement Gate') -or ($_ -notmatch 'PROPOSED') -or ($_ -notmatch 'APPROVED') }).Count -eq 0)
$agentsGateOk68 = ($agentsTxt66 -match 'Pre-Distillation Readiness Gate')
Assert-Condition ($condOk68 -and $agentsGateOk68 -and $agentsLen66 -le 18500 -and $subLen66 -le 18500 -and $instrFiles67.Count -eq 5) "FEAT-GOV-005 AC-4: Conditional Refinement Gate enforced and AGENTS.md/subagents.md <= 18500 B with 5 instruction files" "condOk=$condOk68 agentsGate=$agentsGateOk68 agents=$agentsLen66 sub=$subLen66 instr=$($instrFiles67.Count)"

# FEAT-GOV-005 AC-5: YAML Frontmatter Hygiene Regression (reject unquoted ': ' in scalar SKILL.md / .agent.md fields)
$fmFiles68 = @(Get-ChildItem -Path (Join-Path $repoRoot "skills") -Filter "SKILL.md" -Recurse -File) + @(Get-ChildItem -Path (Join-Path $repoRoot ".github\agents") -Filter "*.agent.md" -File)
$fmViolations68 = [System.Collections.Generic.List[string]]::new()
foreach ($fmFile in $fmFiles68) {
    $rawFm = Get-Content -Path $fmFile.FullName -Raw -Encoding UTF8
    if ($rawFm -match '(?s)^---\r?\n(.*?)\r?\n---(?:\r?\n|$)') {
        $fmLines = $Matches[1] -split "\r?\n"
        foreach ($fl in $fmLines) {
            if ($fl -match '^\s*([A-Za-z0-9_-]+):\s*(.+)$') {
                $val = $Matches[2].Trim()
                if (-not ($val -match '^(".*"|''.*''|\[.*\]|\{.*\}|\||>)$') -and ($val -match ':\s')) {
                    $fmViolations68.Add("$($fmFile.Name): $($Matches[1])")
                }
            }
        }
    }
}
Assert-Condition ($fmViolations68.Count -eq 0) "FEAT-GOV-005 AC-5: All SKILL.md and .agent.md YAML frontmatter scalars avoid unquoted ': '" "Unquoted ': ' in frontmatter: $($fmViolations68 -join ', ')"

# 69. Validating FEAT-CLI-004 AGY 1.6.0 / App 2.40 & Copilot CLI 1.0.128 Alignment
Write-Host "`n69. Validating FEAT-CLI-004 AGY 1.6.0 / App 2.40 & Copilot CLI 1.0.128 Alignment..." -ForegroundColor Yellow
$mt69 = Get-Content -Path $modelTiersFile -Raw -Encoding UTF8 | ConvertFrom-Json
$cw69 = Get-Content -Path (Join-Path $repoRoot "COMMON_WORKFLOWS.md") -Raw -Encoding UTF8
$agyCaps69 = @($mt69.platform_preferences.antigravity.native_capabilities)
$ac1Ok69 = ($agyCaps69 -contains "agent_view") -and ($agyCaps69 -contains "shared_cli_server") -and ($agyCaps69 -contains "embedded_web_ui_hub") -and ($agyCaps69 -contains "cli_changelog_print") -and ($cw69 -match 'AGY 1\.6\.0\+ / App 2\.40\.0\+') -and ($cw69 -match 'agy agentview') -and ($cw69 -match 'agy server') -and ($cw69 -match '/detach') -and ($cw69 -match '--hub') -and ($cw69 -match 'agy /changelog --print')
Assert-Condition $ac1Ok69 "FEAT-CLI-004 AC-1: AGY 1.6.0 / App 2.40 capabilities registered in SSOT and COMMON_WORKFLOWS.md" "ac1Ok69=$ac1Ok69"

$copCaps69 = @($mt69.platform_preferences.copilot.native_capabilities)
$ac2Ok69 = ($copCaps69 -contains "agent_plugins_1_1") -and ($cw69 -match 'Copilot \(CLI 1\.0\.128\+') -and ($cw69 -match 'Agent Plugins 1\.1')
Assert-Condition $ac2Ok69 "FEAT-CLI-004 AC-2: Copilot CLI 1.0.128 Agent Plugins 1.1 capability registered in SSOT and COMMON_WORKFLOWS.md" "ac2Ok69=$ac2Ok69"

$agents69 = Get-Content -Path (Join-Path $repoRoot "AGENTS.md") -Raw -Encoding UTF8
$sub69 = Get-Content -Path (Join-Path $repoRoot "rules\subagents.md") -Raw -Encoding UTF8
$cop69 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
$ctrl69 = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8
$agentsLen69 = (Get-Item (Join-Path $repoRoot "AGENTS.md")).Length
$subLen69 = (Get-Item (Join-Path $repoRoot "rules\subagents.md")).Length
$ac3Ok69 = ($agents69 -match '1\.6\.0\+' -and $agents69 -match '2\.40\+' -and $agents69 -match '1\.0\.128\+' -and $sub69 -match '1\.6\.0\+' -and $sub69 -match '1\.0\.128\+' -and $cop69 -match '1\.0\.128\+' -and $ctrl69 -match '1\.6\.0\+' -and $ctrl69 -match '1\.0\.128\+' -and $agentsLen69 -le 18500 -and $subLen69 -le 18500)
Assert-Condition $ac3Ok69 "FEAT-CLI-004 AC-3: Byte-neutral version markers synced (AGENTS.md=$agentsLen69 B, subagents.md=$subLen69 B <= 18500 B)" "ac3Ok69=$ac3Ok69 agents=$agentsLen69 sub=$subLen69"

$evals69 = Get-Content -Path (Join-Path $repoRoot "evals\eval-cases.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$hasEvalCli004 = (@($evals69.eval_cases | Where-Object { $_.id -eq "EVAL-CLI-004" }).Count -eq 1)
Assert-Condition $hasEvalCli004 "FEAT-CLI-004 AC-4: evals/eval-cases.json registers EVAL-CLI-004" "Missing EVAL-CLI-004"

# 70. Validating FEAT-GOV-006 Doc-Parity Review Profile & Roadmap Parity
Write-Host "`n70. Validating FEAT-GOV-006 Doc-Parity Review Profile & Roadmap Parity..." -ForegroundColor Yellow
$tbTxt70 = Get-Content -Path (Join-Path $repoRoot "skills\ask-troubleshooter\SKILL.md") -Raw -Encoding UTF8
$ctrlTxt70 = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8
$csTxt70 = Get-Content -Path (Join-Path $repoRoot "skills\ask-contract-specialist\SKILL.md") -Raw -Encoding UTF8
$ac1Ok70 = ($tbTxt70 -match '7 Review Profiles') -and ($tbTxt70 -match '`Doc-Parity`') -and ($ctrlTxt70 -match '7 Review Profiles') -and ($ctrlTxt70 -match '`Doc-Parity`') -and ($csTxt70 -match 'Doc-Parity Backfill Handoff') -and ($csTxt70 -match 'PROPOSED')
Assert-Condition $ac1Ok70 "FEAT-GOV-006 AC-1..AC-3: Doc-Parity profile and PROPOSED-only remediation handoff documented across skills" "ac1Ok70=$ac1Ok70"

$tempGov70 = Join-Path ([System.IO.Path]::GetTempPath()) ("agent-skills-gov70-" + [guid]::NewGuid().ToString("N"))
try {
    New-Item -ItemType Directory -Path (Join-Path $tempGov70 "docs\features") -Force | Out-Null
    # Empty docs/features/ with no ROADMAP.md must PASS -CheckParity
    $ldEmpty70 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-docs.ps1") -RepoRoot $tempGov70 -CheckParity -JsonOutput | Out-String) | ConvertFrom-Json
    Assert-Condition ($ldEmpty70.status -eq "pass" -and -not $ldEmpty70.roadmap_missing) "FEAT-GOV-006 AC-4/AC-6: Missing ROADMAP.md with 0 FEAT-*.md passes -CheckParity" "status=$($ldEmpty70.status) roadmap_missing=$($ldEmpty70.roadmap_missing)"

    # Add a FEAT-*.md without ROADMAP.md -> must fail with roadmap_missing=true
    [System.IO.File]::WriteAllText((Join-Path $tempGov70 "docs\features\FEAT-DEMO-001-demo.md"), "# Demo`r`n", [System.Text.UTF8Encoding]::new($false))
    $ldMiss70 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-docs.ps1") -RepoRoot $tempGov70 -CheckParity -JsonOutput | Out-String) | ConvertFrom-Json
    Assert-Condition ($ldMiss70.status -eq "fail" -and $ldMiss70.roadmap_missing -eq $true -and ($ldMiss70.unregistered_features -contains "docs/features/FEAT-DEMO-001-demo.md")) "FEAT-GOV-006 AC-4: Missing ROADMAP.md with existing FEAT-*.md fails -CheckParity" "status=$($ldMiss70.status) missing=$($ldMiss70.roadmap_missing)"

    # Scaffold new FEAT via inspect-feature-specs -New without ROADMAP.md -> must auto-init ROADMAP.md and register new feature
    $specNew70 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\inspect-feature-specs.ps1") -RepoRoot $tempGov70 -New -Id "FEAT-DEMO-002" -Title "Second Feature" -Phase "1" -Scope "DEMO" -JsonOutput | Out-String) | ConvertFrom-Json
    $rmExists70 = Test-Path (Join-Path $tempGov70 "docs\ROADMAP.md")
    Assert-Condition ($specNew70.roadmap_created -eq $true -and $specNew70.roadmap_updated -eq $true -and $rmExists70) "FEAT-GOV-006 AC-5: inspect-feature-specs -New auto-initializes missing docs/ROADMAP.md" "created=$($specNew70.roadmap_created) updated=$($specNew70.roadmap_updated) exists=$rmExists70"

    # Now ROADMAP.md exists, FEAT-DEMO-002 is registered, FEAT-DEMO-001 is unregistered -> must report only FEAT-DEMO-001
    $ldUnreg70 = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\lint-docs.ps1") -RepoRoot $tempGov70 -CheckParity -JsonOutput | Out-String) | ConvertFrom-Json
    $unregList70 = @($ldUnreg70.unregistered_features)
    Assert-Condition ($ldUnreg70.status -eq "fail" -and -not $ldUnreg70.roadmap_missing -and $unregList70.Count -eq 1 -and ($unregList70 -contains "docs/features/FEAT-DEMO-001-demo.md")) "FEAT-GOV-006 AC-4: Unregistered FEAT-*.md detected deterministically in docs/ROADMAP.md" "unreg=$($unregList70 -join ',')"
} finally {
    if (Test-Path $tempGov70) { Remove-Item -LiteralPath $tempGov70 -Recurse -Force -ErrorAction SilentlyContinue }
}

$evals70 = Get-Content -Path (Join-Path $repoRoot "evals\eval-cases.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$hasEvalRev003 = (@($evals70.eval_cases | Where-Object { $_.id -eq "EVAL-REV-003" }).Count -eq 1)
Assert-Condition $hasEvalRev003 "FEAT-GOV-006: evals/eval-cases.json registers EVAL-REV-003" "Missing EVAL-REV-003"

# 71. Validating FEAT-GOV-007 Convergent Concept Readiness Gate & Priority Triage (AC-1 through AC-5)
Write-Host "`n71. Validating FEAT-GOV-007 Convergent Concept Readiness Gate & Priority Triage..." -ForegroundColor Yellow
$ct71 = Get-Content -Path (Join-Path $repoRoot "docs\templates\CONCEPT_TEMPLATE.md") -Raw -Encoding UTF8
$ci71 = Get-Content -Path (Join-Path $repoRoot ".github\instructions\concepts.instructions.md") -Raw -Encoding UTF8
$ca71 = Get-Content -Path (Join-Path $repoRoot ".github\agents\ask-contract-specialist.agent.md") -Raw -Encoding UTF8
$cs71 = Get-Content -Path (Join-Path $repoRoot "skills\ask-contract-specialist\SKILL.md") -Raw -Encoding UTF8
$ctrl71 = Get-Content -Path (Join-Path $repoRoot "skills\ask-control\SKILL.md") -Raw -Encoding UTF8
$cop71 = Get-Content -Path (Join-Path $repoRoot ".github\copilot-instructions.md") -Raw -Encoding UTF8
$gov71Targets = @($ci71, $ca71, $cs71, $ctrl71, $cop71)
$gov71Ok = ($ct71 -match 'Deferred Decisions & Safe Defaults' -and $ct71 -match '\[P3-LOW / DEFERRED\]') -and (@($gov71Targets | Where-Object {
    ($_ -notmatch '\[P1-BLOCKER\]') -or ($_ -notmatch '\[P2-DECISION\]') -or ($_ -notmatch '\[P3-LOW / DEFERRED\]') -or ($_ -notmatch 'Delta-Scope') -or ($_ -notmatch 'CONCEPT STATUS: READY FOR DISTILLATION') -or ($_ -notmatch 'CONCEPT STATUS: NEEDS CLARIFICATION') -or ($_ -notmatch '(?i)no (?:arbitrary )?round limit')
}).Count -eq 0)
Assert-Condition $gov71Ok "FEAT-GOV-007 AC-1..AC-3/AC-5: Priority triage, Delta-Scope, no round limit, and verdict tokens synced across template/skills/agents" "gov71Ok=$gov71Ok"

$agentsB71 = (Get-Item (Join-Path $repoRoot "AGENTS.md")).Length
$copB71 = (Get-Item (Join-Path $repoRoot ".github\copilot-instructions.md")).Length
$instrCount71 = @(Get-ChildItem -Path (Join-Path $repoRoot ".github\instructions") -Filter "*.instructions.md" -File).Count
Assert-Condition ($agentsB71 -le 18500 -and $copB71 -le 18500 -and $instrCount71 -eq 5) "FEAT-GOV-007 AC-5: Frozen Prefix budgets intact (AGENTS=${agentsB71}B, copilot=${copB71}B <= 18500B, instructions=$instrCount71)" "agents=$agentsB71 copilot=$copB71 instr=$instrCount71"

$tempGov71 = Join-Path ([System.IO.Path]::GetTempPath()) ("agent-skills-gov71-" + [guid]::NewGuid().ToString("N"))
try {
    $draftDir71 = Join-Path $tempGov71 "docs\concepts\drafts"
    New-Item -ItemType Directory -Path $draftDir71 -Force | Out-Null
    $readyWithDef71 = @"
---
id: CONCEPT-DEMO-710
title: "Deferred Ready Concept"
status: APPROVED
scope: "DEMO"
---
## 1. Problem Statement
### Non-Goals / Out of Scope
- Out of scope item.
## 5. Open Questions
- [x] **Q-1 [P2]**: Resolved decision.
### Deferred Decisions & Safe Defaults (Non-Blocking)
- **`[P3]` Log format** - Default: ISO-8601 UTC | Rationale: Standard default.
- [ ] Non-blocking unchecked note under deferred heading must not trigger blocker count.
### Pre-Distillation Readiness Checklist
- [x] 1. Actors
- [x] 2. Non-Goals
- [x] 3. Contracts
- [x] 4. Errors
- [x] 5. Dependencies
- [x] 6. Preview ACs
- [x] 7. Zero Open Questions
"@
    $blockedWithDef71 = $readyWithDef71 -replace 'CONCEPT-DEMO-710', 'CONCEPT-DEMO-711' -replace '- \[x\] \*\*Q-1 \[P2\]\*\*', '- [ ] **Q-1 [P2]**'
    [System.IO.File]::WriteAllText((Join-Path $draftDir71 "CONCEPT-DEMO-710-ready.md"), $readyWithDef71, [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::WriteAllText((Join-Path $draftDir71 "CONCEPT-DEMO-711-blocked.md"), $blockedWithDef71, [System.Text.UTF8Encoding]::new($false))

    $r71Ready = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\inspect-feature-specs.ps1") -RepoRoot $tempGov71 -CheckConceptReadiness -ConceptId "CONCEPT-DEMO-710" -JsonOutput | Out-String) | ConvertFrom-Json
    Assert-Condition ($r71Ready.status -eq "ready" -and $r71Ready.open_questions_count -eq 0) "FEAT-GOV-007 AC-4: Deferred subsection excluded from open_questions_count (ready)" "status=$($r71Ready.status) open=$($r71Ready.open_questions_count) issues=$($r71Ready.issues -join '; ')"

    $r71Blocked = (& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "scripts\inspect-feature-specs.ps1") -RepoRoot $tempGov71 -CheckConceptReadiness -ConceptId "CONCEPT-DEMO-711" -JsonOutput | Out-String) | ConvertFrom-Json
    Assert-Condition ($r71Blocked.status -eq "blocked" -and $r71Blocked.open_questions_count -eq 1) "FEAT-GOV-007 AC-4: Blocking [ ] Q-1 [P2] still halts readiness check alongside deferred subsection" "status=$($r71Blocked.status) open=$($r71Blocked.open_questions_count)"
} finally {
    if (Test-Path $tempGov71) { Remove-Item -LiteralPath $tempGov71 -Recurse -Force -ErrorAction SilentlyContinue }
}

$hasEvalGov011 = (@($evals70.eval_cases | Where-Object { $_.id -eq "EVAL-GOV-011" }).Count -eq 1)
Assert-Condition $hasEvalGov011 "FEAT-GOV-007 AC-5: evals/eval-cases.json registers EVAL-GOV-011" "Missing EVAL-GOV-011"

# Summary Report
Write-Host "`n=============================================" -ForegroundColor Cyan
Write-Host "Test Suite Summary" -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "Total checks passed: $checksPassed" -ForegroundColor Green
if ($errors.Count -gt 0) {
    Write-Host "Total failures: $($errors.Count)" -ForegroundColor Red
    foreach ($err in $errors) {
        Write-Host "  - $err" -ForegroundColor Red
    }
    exit 1
} else {
    Write-Host "All validation checks passed successfully! (0 errors)" -ForegroundColor Green
    exit 0
}
