<#
.SYNOPSIS
    Executes a Stage-1 deterministic Fast-Gate (build, test, lint) with log compaction.
.DESCRIPTION
    Runs native compilation, targeted/quiet tests, and linter based on auto-detected tech stack.
    On success, outputs a minimal single-line confirmation (zero token noise).
    On failure, compacts raw terminal output to only the relevant error messages.
.PARAMETER ProjectRoot
    Optional root directory of the project. Defaults to current directory.
.PARAMETER TestFilter
    Optional filter targeting only the affected test class or function.
.PARAMETER SkipLint
    Switch to bypass the linter check.
.PARAMETER JsonOutput
    Switch to output results as raw JSON.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/run-fast-gate.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/run-fast-gate.ps1 -TestFilter "UserMapperTests"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$ProjectRoot,

    [Parameter(Mandatory = $false)]
    [string]$TestFilter,

    [Parameter(Mandatory = $false)]
    [switch]$SkipLint,

    [Parameter(Mandatory = $false)]
    [switch]$SkipGuardrails,

    [Parameter(Mandatory = $false)]
    [switch]$Force,

    [Parameter(Mandatory = $false)]
    [int]$MaxDiffLines = 400,

    [Parameter(Mandatory = $false)]
    [string]$SpecId,

    [Parameter(Mandatory = $false)]
    [switch]$Bugfix,

    [Parameter(Mandatory = $false)]
    [switch]$RecordTelemetry,

    [Parameter(Mandatory = $false)]
    [switch]$JsonOutput
)

$ErrorActionPreference = 'SilentlyContinue'

$scriptDir = $PSScriptRoot
if (-not $ProjectRoot) {
    $ProjectRoot = (Get-Location).Path
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$failedStep = $null
$failureLogs = [System.Collections.Generic.List[string]]::new()
$warnings = [System.Collections.Generic.List[string]]::new()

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

# 1. Detect tech stack in-process (zero subprocess spawn overhead)
$detectScript = Join-Path $scriptDir "detect-tech-stack.ps1"
$stackInfo = [ordered]@{
    stack = "unknown"
    build_cmd = ""
    test_cmd = ""
    lint_cmd = ""
}

if (Test-Path $detectScript) {
    try {
        $rawStack = & $detectScript -ProjectRoot $ProjectRoot -JsonOutput | ConvertFrom-Json
        $stackInfo = $rawStack
    } catch {}
}

# Helper to execute command and collect errors with context lines
function Invoke-GateStep {
    param([string]$StepName, [string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $true }
    
    $stdinFile = Join-Path ([System.IO.Path]::GetTempPath()) "gate_stdin_${PID}_$([guid]::NewGuid().ToString('N')).log"
    $stdoutFile = Join-Path ([System.IO.Path]::GetTempPath()) "gate_stdout_${PID}_$([guid]::NewGuid().ToString('N')).log"
    $stderrFile = Join-Path ([System.IO.Path]::GetTempPath()) "gate_stderr_${PID}_$([guid]::NewGuid().ToString('N')).log"
    try {
        [System.IO.File]::WriteAllBytes($stdinFile, [byte[]]@())
        $escapedRoot = $ProjectRoot.Replace("'", "''")
        $fullScript = "`$ProgressPreference = 'SilentlyContinue'; Set-Location -LiteralPath '$escapedRoot'; $CommandLine"
        $encodedCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($fullScript))
        $proc = Start-Process -FilePath $psExe -ArgumentList "-NoProfile", "-NonInteractive", "-OutputFormat", "Text", "-EncodedCommand", $encodedCmd -NoNewWindow -PassThru -RedirectStandardInput $stdinFile -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile
        $null = $proc.Handle
        $proc.WaitForExit()
        $exitCode = if ($null -ne $proc.ExitCode) { $proc.ExitCode } else { 0 }

        $stdout = if (Test-Path $stdoutFile) { Get-Content $stdoutFile -Raw } else { "" }
        $stderr = if (Test-Path $stderrFile) { Get-Content $stderrFile -Raw } else { "" }
        Remove-Item $stdinFile, $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue

        if ($exitCode -ne 0) {
            $combined = ($stderr + "`n" + $stdout) -split "`r?`n"
            # Compact errors with up to 2 trailing context lines for assertion/location clarity (capped for model context hygiene)
            $matchedIndices = [System.Collections.Generic.HashSet[int]]::new()
            for ($i = 0; $i -lt $combined.Length; $i++) {
                if ($combined[$i] -match '(?i)error|failed|exception|assert|fatal|panicked') {
                    for ($ctx = [Math]::Max(0, $i - 1); $ctx -le [Math]::Min($combined.Length - 1, $i + 2); $ctx++) {
                        if (-not [string]::IsNullOrWhiteSpace($combined[$ctx])) {
                            [void]$matchedIndices.Add($ctx)
                        }
                    }
                    if ($matchedIndices.Count -ge 12) { break }
                }
            }
            if ($matchedIndices.Count -gt 0) {
                foreach ($idx in ($matchedIndices | Sort-Object)) {
                    $script:failureLogs.Add($combined[$idx].Trim())
                }
            } else {
                $tailLines = $combined | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Last 8
                foreach ($tl in $tailLines) { $script:failureLogs.Add($tl.Trim()) }
            }
            $script:failedStep = $StepName
            return $false
        }
        return $true
    } catch {
        $script:failureLogs.Add("Execution exception in $StepName : $_")
        $script:failedStep = $StepName
        return $false
    }
}

# 2. Run Build, Test, Lint if executable stack is present
$buildSuccess = $true
$testSuccess = $true
$lintSuccess = $true
$bypassedNoCode = $false
$wtFiles = @()
$isGitRepo = $false

try {
    if ((git -C $ProjectRoot rev-parse --is-inside-work-tree 2>$null) -eq "true") {
        $isGitRepo = $true
        $gitStatus = git -C $ProjectRoot status --porcelain -uall 2>$null
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($gitStatus)) {
            $wtSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($line in ($gitStatus -split "`r?`n")) {
                if ([string]::IsNullOrWhiteSpace($line) -or $line.Length -lt 3) { continue }
                $rawPath = $line.Substring(2).Trim()
                if ($rawPath -match '->') {
                    $rawPath = ($rawPath -split '->')[-1].Trim()
                }
                $rawPath = $rawPath.Trim('"').Replace('\', '/')
                if (-not [string]::IsNullOrWhiteSpace($rawPath) -and $rawPath -notmatch '^(\.agents|_agents)/') {
                    [void]$wtSet.Add($rawPath)
                }
            }
            $wtFiles = @($wtSet)
        }
    }
} catch {}

if ($stackInfo.stack -ne "unknown") {
    # Change-Detection-Guard: bypass build & test if no executable code was modified in working tree
    if (-not $Force -and -not $env:CI -and -not $env:GITHUB_ACTIONS -and $isGitRepo) {
        if ($wtFiles.Count -eq 0) {
            $bypassedNoCode = $true
        } else {
            $hasExecutableCode = $false
            $codeExtRegex = '\.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$'
            $manifestRegex = '^(Cargo\.(toml|lock)|package\.json|package-lock\.json|pnpm-lock\.yaml|yarn\.lock|.*\.csproj|.*\.fsproj|.*\.sln|Directory\.Build\.(props|targets)|pyproject\.toml|requirements\.txt|Pipfile|go\.(mod|sum)|pom\.xml|(build|settings)\.gradle(\.kts)?|libs\.versions\.toml|AndroidManifest\.xml|CMakeLists\.txt|CMakePresets\.json|meson\.build|.*\.vcxproj|Makefile|GNUmakefile|qmldir|.*\.qmlproject)$'

            foreach ($rawPath in $wtFiles) {
                $fileName = [System.IO.Path]::GetFileName($rawPath)
                if ($fileName -match $codeExtRegex -or $fileName -match $manifestRegex) {
                    $hasExecutableCode = $true
                    break
                }
            }
            if (-not $hasExecutableCode) {
                $bypassedNoCode = $true
            }
        }
    }

    if (-not $bypassedNoCode) {
        if ($stackInfo.build_cmd) {
            $buildSuccess = Invoke-GateStep -StepName "Build" -CommandLine $stackInfo.build_cmd
        }
        if ($buildSuccess -and $stackInfo.test_cmd) {
            $testCmd = $stackInfo.test_cmd
            if ($TestFilter -and $stackInfo.test_filter_syntax) {
                $testCmd = $stackInfo.test_filter_syntax.Replace("{filter}", $TestFilter)
            }
            $testSuccess = Invoke-GateStep -StepName "Test" -CommandLine $testCmd
        }
        if ($buildSuccess -and $testSuccess -and -not $SkipLint -and $stackInfo.lint_cmd) {
            $lintSuccess = Invoke-GateStep -StepName "Lint" -CommandLine $stackInfo.lint_cmd
        }
    }
} elseif ($stackInfo.support_level -eq "unsupported") {
    $gapList = if ($stackInfo.support_gaps) { $stackInfo.support_gaps -join ", " } else { "no_build_or_test_runner" }
    $warnings.Add("[ToolchainGap] Stack '$($stackInfo.stack)' / Language '$($stackInfo.language)' is unsupported ($gapList). Automated Build/Test/Architecture gates were skipped.")
}

# 3. Consolidated Guardrails & Clean Architecture Check (in-process across working-tree changes, zero extra tool roundtrips)
function Resolve-GovernanceStrictness {
    param([string]$Root)
    $lintCfgPath = Join-Path $Root ".agent-lint.json"
    if (Test-Path $lintCfgPath -PathType Leaf) {
        try {
            $lintCfg = Get-Content -Path $lintCfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($lintCfg.governance_strictness) {
                switch -Regex (([string]$lintCfg.governance_strictness).Trim()) {
                    '^(?i)enterprise$' { return "Enterprise" }
                    '^(?i)standard$'   { return "Standard" }
                    '^(?i)legacy$'     { return "Legacy" }
                    '^(?i)prototype$'  { return "Prototype" }
                }
            }
        } catch {}
    }
    if ((Test-Path (Join-Path $Root "docs\features") -PathType Container) -or (Test-Path (Join-Path $Root "REQUIREMENTS.md") -PathType Leaf)) {
        return "Standard"
    }
    return "Legacy"
}

$governanceStrictness = Resolve-GovernanceStrictness -Root $ProjectRoot
$guardrailsSuccess = $true
if ($buildSuccess -and $testSuccess -and $lintSuccess -and -not $SkipGuardrails) {
    if (-not $bypassedNoCode -and $stackInfo.support_level -eq "partial" -and $stackInfo.support_gaps -and $stackInfo.support_gaps.Count -gt 0) {
        $warnings.Add("[ToolchainGap] Partial support for '$($stackInfo.stack)': $($stackInfo.support_gaps -join ', ').")
    }
    $archScript = Join-Path $scriptDir "lint-clean-architecture.ps1"
    if (Test-Path $archScript) {
        try {
            $archRes = & $archScript -TargetPath $ProjectRoot -WorkingTree -JsonOutput | ConvertFrom-Json
            $archWarnCount = 0
            foreach ($vw in ($archRes.violations | Where-Object { $_.Severity -eq "Warning" })) {
                $warnings.Add("[CleanArch:$($vw.Type)] $($vw.File):$($vw.Line) - $($vw.Message)")
                $archWarnCount++
                if ($archWarnCount -ge 5) { break }
            }
            if ($archRes.status -eq "fail") {
                $guardrailsSuccess = $false
                $failedStep = "CleanArchitecture"
                foreach ($v in $archRes.violations | Where-Object { $_.Severity -eq "Error" }) {
                    $failureLogs.Add("[$($v.Type)] $($v.File):$($v.Line) - $($v.Message)")
                }
            }
        } catch {}
    }

    $scanScript = Join-Path $scriptDir "scan-guardrails.ps1"
    if ($guardrailsSuccess -and (Test-Path $scanScript)) {
        try {
            $scanRes = & $scanScript -ScanPath $ProjectRoot -WorkingTree -SkipLineEndings -JsonOutput | ConvertFrom-Json
            if ($scanRes.status -eq "fail") {
                $guardrailsSuccess = $false
                $failedStep = "Guardrails"
                foreach ($v in $scanRes.violations) {
                    $failureLogs.Add("[$($v.Rule)] $($v.File):$($v.Line) - $($v.Message)")
                }
            }
        } catch {}
    }

    $androidScript = Join-Path $scriptDir "lint-android-contracts.ps1"
    if ($guardrailsSuccess -and ($stackInfo.stack -eq "android-gradle" -or $stackInfo.language -eq "kotlin") -and (Test-Path $androidScript)) {
        try {
            $androidRes = & $androidScript -ProjectRoot $ProjectRoot -WorkingTree -JsonOutput | ConvertFrom-Json
            foreach ($w in $androidRes.warnings) {
                $warnings.Add("[$($w.Rule)] $($w.File):$($w.Line) - $($w.Message)")
            }
            if ($androidRes.status -eq "fail") {
                $guardrailsSuccess = $false
                $failedStep = "AndroidContracts"
                foreach ($v in $androidRes.errors) {
                    $failureLogs.Add("[$($v.Rule)] $($v.File):$($v.Line) - $($v.Message)")
                }
            }
        } catch {}
    }

    $cppQtScript = Join-Path $scriptDir "lint-cpp-qt-contracts.ps1"
    if ($guardrailsSuccess -and (Test-Path $cppQtScript)) {
        $hasQmlScope = ($stackInfo.language -eq "qml") -or (@($wtFiles | Where-Object { $_ -match '(?i)\.qml$' }).Count -gt 0)
        if ($hasQmlScope) {
            try {
                $qmlRes = & $cppQtScript -ProjectRoot $ProjectRoot -Scope qml -WorkingTree -JsonOutput | ConvertFrom-Json
                foreach ($w in $qmlRes.warnings) {
                    $warnings.Add("[$($w.Rule)] $($w.File):$($w.Line) - $($w.Message)")
                }
                if ($qmlRes.status -eq "fail") {
                    $guardrailsSuccess = $false
                    $failedStep = "QmlContracts"
                    foreach ($v in $qmlRes.errors) {
                        $failureLogs.Add("[$($v.Rule)] $($v.File):$($v.Line) - $($v.Message)")
                    }
                }
            } catch {}
        }

        $isCppStack = ($stackInfo.language -eq "cpp") -or ($stackInfo.stack -match 'cmake|msbuild|meson|make|cpp-standalone')
        if ($guardrailsSuccess -and $isCppStack -and $stackInfo.language -ne "c") {
            $hasQtCppContext = $hasQmlScope
            if (-not $hasQtCppContext) {
                foreach ($mf in @("CMakeLists.txt", "CMakePresets.json", "meson.build")) {
                    $mfPath = Join-Path $ProjectRoot $mf
                    if ((Test-Path $mfPath) -and ((Get-Content -Path $mfPath -Raw -Encoding UTF8) -match '(?i)find_package\s*\(\s*Qt|\bQt[56]?::|\bqt_add_|\bqt6_add_|Q_OBJECT')) {
                        $hasQtCppContext = $true
                        break
                    }
                }
            }
            if (-not $hasQtCppContext) {
                $changedCpp = @($wtFiles | Where-Object { $_ -match '(?i)\.(cpp|cc|cxx|h|hpp|hxx)$' })
                foreach ($cf in $changedCpp) {
                    $cfPath = Join-Path $ProjectRoot $cf
                    if ((Test-Path $cfPath -PathType Leaf) -and ((Get-Content -Path $cfPath -Raw -Encoding UTF8) -cmatch '\b(QObject|QWidget|QQuickItem|Q_OBJECT|Q_PROPERTY|QPointer)\b|#include\s*[<"]Q')) {
                        $hasQtCppContext = $true
                        break
                    }
                }
            }
            if ($hasQtCppContext) {
                try {
                    $cppQtRes = & $cppQtScript -ProjectRoot $ProjectRoot -Scope cpp-qt -WorkingTree -JsonOutput | ConvertFrom-Json
                    foreach ($w in $cppQtRes.warnings) {
                        $warnings.Add("[$($w.Rule)] $($w.File):$($w.Line) - $($w.Message)")
                    }
                    if ($cppQtRes.status -eq "fail") {
                        $guardrailsSuccess = $false
                        $failedStep = "CppQtContracts"
                        foreach ($v in $cppQtRes.errors) {
                            $failureLogs.Add("[$($v.Rule)] $($v.File):$($v.Line) - $($v.Message)")
                        }
                    }
                } catch {}
            }
        }
    }

    # 3b. Diff-Size & No-Test-Delta Guardrails (FEAT-GOV-002 AC-3 + Zero-Token TDD delta check)
    $testPathPattern = '(?i)((^|[\\/])(tests?|androidTest|commonTest|jvmTest|desktopTest|androidUnitTest|androidInstrumentedTest|iosTest|jsTest|wasmJsTest|nativeTest|specs?|__tests__|evals)[\\/]|(test|spec)\.[a-z0-9]+$|Test\.(kt|java|cpp|cc|cxx|cs)$|tst_.*\.(cpp|qml)$|_test\.[a-z0-9]+$|eval-cases\.json$|test-skills\.(ps1|sh)$)'
    $changedProdCode = @()
    if (-not $bypassedNoCode -and $wtFiles.Count -gt 0) {
        $codeExtSimple = '\.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|c|cpp|cc|cxx|h|hpp|hxx|qml|swift|rb|php|scala|dart|zig|ps1|psm1|sh)$'
        $changedProdCode = @($wtFiles | Where-Object { $_ -match $codeExtSimple -and $_ -notmatch $testPathPattern })
        $changedTests = @($wtFiles | Where-Object { $_ -match $testPathPattern })
        if ($changedProdCode.Count -gt 0 -and $changedTests.Count -eq 0) {
            $warnings.Add("[NoTestDelta] Production code modified without corresponding test file changes in working tree ($($changedProdCode.Count) file(s)).")
        }
    }
    if (-not $bypassedNoCode -and $MaxDiffLines -gt 0) {
        try {
            $numstatLines = git -C $ProjectRoot diff --numstat HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and $numstatLines) {
                $totalDiffLines = 0
                $codeExtPattern = '\.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$'
                foreach ($nline in ($numstatLines -split "`r?`n")) {
                    if ($nline -match '^(\d+)\s+(\d+)\s+(.+)$') {
                        $added = [int]$Matches[1]
                        $deleted = [int]$Matches[2]
                        $diffFile = $Matches[3].Trim()
                        if ($diffFile -match $codeExtPattern) {
                            $totalDiffLines += ($added + $deleted)
                        }
                    }
                }
                if ($totalDiffLines -gt $MaxDiffLines) {
                    $warnings.Add("[DiffSize] $totalDiffLines executable code lines changed in working tree (threshold: $MaxDiffLines). Consider splitting into smaller atomic commits.")
                }
            }
        } catch {}
    }

    # 3b-spec. Deterministic Spec-First Gate (FEAT-GOV-003 AC-3 & AC-5)
    $wtRelSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($wf in $wtFiles) { [void]$wtRelSet.Add($wf.Replace('\', '/')) }
    if ($guardrailsSuccess -and -not $bypassedNoCode -and $changedProdCode.Count -gt 0) {
        $hasSpecCoverage = [bool]$Bugfix
        $featuresDirGate = Join-Path $ProjectRoot "docs\features"
        if (-not $hasSpecCoverage -and (Test-Path $featuresDirGate -PathType Container)) {
            $featCandidates = Get-ChildItem -Path $featuresDirGate -Filter "FEAT-*.md" -File -ErrorAction SilentlyContinue
            foreach ($fc in $featCandidates) {
                $rawFc = Get-Content -Path $fc.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($SpecId) {
                    if (($rawFc -notmatch "(?m)^id:\s*$([regex]::Escape($SpecId))\b") -and ($fc.Name -notlike "${SpecId}*")) { continue }
                }
                if ($rawFc -match '(?m)^status:\s*(APPROVED|IN_PROGRESS)\b') {
                    $hasSpecCoverage = $true
                    break
                }
                $relFc = $fc.FullName.Substring($ProjectRoot.Length).TrimStart('\', '/').Replace('\', '/')
                if ($wtRelSet.Contains($relFc) -and ($rawFc -match '(?m)^status:\s*IMPLEMENTED\b')) {
                    $headFc = if ($isGitRepo) { (& git -C $ProjectRoot show "HEAD:$relFc" 2>$null) -join "`n" } else { "" }
                    if ([string]::IsNullOrWhiteSpace($headFc) -or ($headFc -notmatch '(?m)^status:\s*(IMPLEMENTED|VERIFIED|DEPRECATED)\b')) {
                        $hasSpecCoverage = $true
                        break
                    }
                }
            }
        }
        if (-not $hasSpecCoverage) {
            $reqFiles = [System.Collections.Generic.List[string]]::new()
            $rootReqFile = Join-Path $ProjectRoot "REQUIREMENTS.md"
            if (Test-Path $rootReqFile -PathType Leaf) { $reqFiles.Add($rootReqFile) }
            $reqModDir = Join-Path $ProjectRoot "docs\requirements"
            if (Test-Path $reqModDir -PathType Container) {
                Get-ChildItem -Path $reqModDir -Recurse -Filter "*.md" -File -ErrorAction SilentlyContinue | ForEach-Object { $reqFiles.Add($_.FullName) }
            }
            foreach ($rf in $reqFiles) {
                $reqRaw = Get-Content -Path $rf -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if (-not $reqRaw -or ($reqRaw -notmatch '\bREQ-[A-Za-z0-9_]+-\d+\b')) { continue }
                if ($reqRaw -match '(?i)(Status\**:\s*`?IN_PROGRESS`?|\|\s*IN_PROGRESS\s*\|)') {
                    $hasSpecCoverage = $true
                    break
                }
                $relReq = $rf.Substring($ProjectRoot.Length).TrimStart('\', '/').Replace('\', '/')
                if ($wtRelSet.Contains($relReq)) {
                    $reqDiff = if ($isGitRepo) { (& git -C $ProjectRoot diff HEAD -- $relReq 2>$null) -join "`n" } else { "" }
                    $addedReqLines = (($reqDiff -split "`r?`n") | Where-Object { $_ -match '^\+[^+]' }) -join "`n"
                    $deltaText = if ([string]::IsNullOrWhiteSpace($addedReqLines)) { $reqRaw } else { $addedReqLines }
                    if ($deltaText -match '(?i)\b(IN_PROGRESS|IMPLEMENTED)\b' -or ($deltaText -match '\bREQ-[A-Za-z0-9_]+-\d+\b' -and $deltaText -match '(?i)\bAPPROVED\b')) {
                        $hasSpecCoverage = $true
                        break
                    }
                }
            }
        }
        if (-not $hasSpecCoverage) {
            if ($governanceStrictness -in @("Legacy", "Prototype")) {
                $warnings.Add("[SpecMissing] Executable production code modified ($($changedProdCode.Count) file(s)) without an active APPROVED/IN_PROGRESS FEAT-*.md, IN_PROGRESS/IMPLEMENTED REQ-* delta, or -Bugfix.")
            } else {
                $guardrailsSuccess = $false
                $failedStep = "SpecFirstGate"
                $failureLogs.Add("[SpecFirstGate] Governed repository ($governanceStrictness): executable production code modified ($($changedProdCode.Count) file(s)) without an active APPROVED/IN_PROGRESS FEAT-*.md, IN_PROGRESS/IMPLEMENTED REQ-* delta, or -Bugfix.")
            }
        }
    }

    # 3c. AC-* Traceability Check (Scoped to IN_PROGRESS specs, working-tree-modified APPROVED specs, or explicit -SpecId)
    if ($guardrailsSuccess -and -not $bypassedNoCode) {
        $featuresDir = Join-Path $ProjectRoot "docs\features"
        if (Test-Path $featuresDir) {
            $activeSpecs = Get-ChildItem -Path $featuresDir -Filter "FEAT-*.md" -File -ErrorAction SilentlyContinue | Where-Object {
                $rawSpec = Get-Content -Path $_.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $relSpecPath = $_.FullName.Substring($ProjectRoot.Length).TrimStart('\', '/').Replace('\', '/')
                if ($SpecId) {
                    ($rawSpec -match "(?m)^id:\s*$([regex]::Escape($SpecId))\b") -or ($_.Name -like "${SpecId}*")
                } elseif ($rawSpec -match '(?m)^status:\s*IN_PROGRESS\b') {
                    $true
                } elseif (($rawSpec -match '(?m)^status:\s*APPROVED\b') -and ($wtRelSet.Contains($relSpecPath) -or -not $isGitRepo)) {
                    $true
                } else {
                    $false
                }
            }
            if ($activeSpecs) {
                $testFiles = Get-ChildItem -Path $ProjectRoot -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
                    $_.FullName -notmatch '[\\/](node_modules|target|bin|obj|\.git|_agents|\.agents|dist|build)[\\/]' -and
                    ($_.FullName -match $testPathPattern)
                }
                $testCorpus = ""
                if ($testFiles) {
                    $sb = [System.Text.StringBuilder]::new()
                    foreach ($tf in $testFiles) {
                        $tContent = Get-Content -Path $tf.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                        if ($tContent) { [void]$sb.AppendLine($tContent) }
                    }
                    $testCorpus = $sb.ToString()
                }
                foreach ($specFile in $activeSpecs) {
                    $specContent = Get-Content -Path $specFile.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                    $acMatches = [regex]::Matches($specContent, '(?m)^\s*-\s*\[[ xX]\]\s*\*\*(AC-\d+)\*\*')
                    $relSpec = $specFile.FullName.Substring($ProjectRoot.Length).TrimStart('\', '/')
                    foreach ($m in $acMatches) {
                        $acId = $m.Groups[1].Value
                        if ($testCorpus -notmatch "\b$([regex]::Escape($acId))\b") {
                            $guardrailsSuccess = $false
                            $failedStep = "ACTraceability"
                            $failureLogs.Add("[ACTraceability] ${relSpec}: Missing test reference for $acId (reference $acId in a test name or comment)")
                        }
                    }
                }
            }
        }
    }
}

$sw.Stop()
$overallPass = ($buildSuccess -and $testSuccess -and $lintSuccess -and $guardrailsSuccess)

if ($RecordTelemetry) {
    $telScript = Join-Path $scriptDir "record-telemetry.ps1"
    if (Test-Path $telScript) {
        $telStatus = if ($bypassedNoCode) { "bypassed" } elseif ($overallPass) { "success" } else { "failed" }
        try {
            & $telScript -Phase "FastGate" -Event "phase_end" -Status $telStatus -DurationMs ([int]$sw.ElapsedMilliseconds) | Out-Null
        } catch {}
    }
}

$result = [ordered]@{
    status = if ($overallPass) { "pass" } else { "fail" }
    failed_step = $failedStep
    governance_strictness = $governanceStrictness
    duration_ms = $sw.ElapsedMilliseconds
    bypassed_code_gate = $bypassedNoCode
    errors = @(if (-not $overallPass) { $failureLogs.ToArray() })
    warnings = $warnings.ToArray()
}

if ($JsonOutput) {
    $result | ConvertTo-Json -Depth 4 -Compress
} else {
    if ($overallPass) {
        if ($bypassedNoCode) {
            Write-Host "Stage-1 Fast-Gate: PASS ($($sw.ElapsedMilliseconds)ms) - Bypassed (no executable code modified in working tree; use -Force to override)" -ForegroundColor Green
        } else {
            Write-Host "Stage-1 Fast-Gate: PASS ($($sw.ElapsedMilliseconds)ms) - Zero errors" -ForegroundColor Green
        }
        foreach ($warn in $warnings) {
            Write-Host "  [WARN] $warn" -ForegroundColor Yellow
        }
    } else {
        Write-Host "Stage-1 Fast-Gate: FAIL at step '$failedStep' ($($sw.ElapsedMilliseconds)ms)" -ForegroundColor Red
        foreach ($err in $failureLogs) {
            Write-Host "  - $err" -ForegroundColor Yellow
        }
        foreach ($warn in $warnings) {
            Write-Host "  [WARN] $warn" -ForegroundColor DarkYellow
        }
    }
}

if (-not $overallPass) {
    exit 1
}
