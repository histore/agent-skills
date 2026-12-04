<#
.SYNOPSIS
    Lints Clean Architecture layer boundaries and Clean Code metrics deterministically.
.DESCRIPTION
    Validates that source files adhere to declarative architectural boundary rules
    (e.g. Domain layer must not import Infrastructure, Database, or UI) and Clean Code metrics
    (file size limits, nesting depth) with zero LLM tokens.
.PARAMETER RulesPath
    Optional custom path to clean-architecture.json rules file.
.PARAMETER TargetPath
    Path to scan. Defaults to current directory.
.PARAMETER StagedOnly
    Switch to scan only git staged files.
.PARAMETER JsonOutput
    Switch to output results as raw JSON.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/lint-clean-architecture.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/lint-clean-architecture.ps1 -StagedOnly
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$RulesPath,

    [Parameter(Mandatory = $false)]
    [string]$TargetPath,

    [Parameter(Mandatory = $false)]
    [switch]$StagedOnly,

    [Parameter(Mandatory = $false)]
    [switch]$WorkingTree,

    [Parameter(Mandatory = $false)]
    [switch]$JsonOutput
)

$ErrorActionPreference = 'SilentlyContinue'

$scriptDir = $PSScriptRoot
$repoRoot = (Resolve-Path (Join-Path $scriptDir "..")).Path

if (-not $TargetPath) {
    $TargetPath = (Get-Location).Path
}
$TargetPath = (Resolve-Path $TargetPath).Path.TrimEnd('\', '/')

# 1. Resolve rules file (host project TargetPath takes precedence over submodule repoRoot)
if (-not $RulesPath) {
    $candidateRules = @(
        (Join-Path $TargetPath ".agent-lint.json"),
        (Join-Path $TargetPath "rules\clean-architecture.json"),
        (Join-Path $repoRoot ".agent-lint.json"),
        (Join-Path $repoRoot "rules\clean-architecture.json"),
        (Join-Path $repoRoot "_agents\rules\clean-architecture.json"),
        (Join-Path $repoRoot ".agents\rules\clean-architecture.json")
    )
    foreach ($cand in $candidateRules) {
        if (Test-Path $cand) {
            $RulesPath = $cand
            break
        }
    }
}

$rules = $null
if ($RulesPath -and (Test-Path $RulesPath)) {
    try {
        $rules = Get-Content -Path $RulesPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {}
}

$maxFileLines = if ($rules -and $rules.metrics.max_file_lines) { [int]$rules.metrics.max_file_lines } else { 500 }
$maxFuncLines = if ($rules -and $rules.metrics.max_function_lines) { [int]$rules.metrics.max_function_lines } else { 60 }
$maxNesting = if ($rules -and $rules.metrics.max_nesting_depth) { [int]$rules.metrics.max_nesting_depth } else { 4 }
$layerBoundaries = if ($rules -and $rules.layer_boundaries) { $rules.layer_boundaries } else { @() }

# 2. Collect files
$filesToScan = [System.Collections.Generic.List[string]]::new()
$srcExts = @(".rs", ".cs", ".ts", ".tsx", ".js", ".jsx", ".py", ".go", ".kt", ".kts", ".java", ".c", ".cpp", ".cc", ".cxx", ".h", ".hpp", ".hxx", ".qml")

if ($StagedOnly) {
    $staged = git -C $TargetPath diff --name-only --cached 2>$null
    foreach ($f in ($staged -split "`r?`n")) {
        if (-not [string]::IsNullOrWhiteSpace($f)) {
            $full = Join-Path $TargetPath $f
            if ((Test-Path $full) -and ($srcExts -contains [System.IO.Path]::GetExtension($full).ToLowerInvariant())) {
                $filesToScan.Add($full)
            }
        }
    }
} elseif ($WorkingTree) {
    $isGit = git -C $TargetPath rev-parse --is-inside-work-tree 2>$null
    if ($isGit -eq "true") {
        $seenPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $wtCandidates = @()
        $wtCandidates += (git -C $TargetPath diff --name-only --cached 2>$null) -split "`r?`n"
        $wtCandidates += (git -C $TargetPath diff --name-only 2>$null) -split "`r?`n"
        $wtCandidates += (git -C $TargetPath ls-files --others --exclude-standard 2>$null) -split "`r?`n"
        foreach ($f in $wtCandidates) {
            if (-not [string]::IsNullOrWhiteSpace($f) -and $f -notmatch '^((\.agents|_agents)[\\/])') {
                $full = Join-Path $TargetPath $f
                if ((Test-Path $full -PathType Leaf) -and ($srcExts -contains [System.IO.Path]::GetExtension($full).ToLowerInvariant()) -and $seenPaths.Add($full)) {
                    $filesToScan.Add($full)
                }
            }
        }
    } else {
        $allFiles = Get-ChildItem -Path $TargetPath -Recurse -File | Where-Object {
            $_.FullName -notmatch '[\\/]\.git[\\/]' -and
            $_.FullName -notmatch '[\\/]\.gradle[\\/]' -and
            $_.FullName -notmatch '[\\/]build[\\/]' -and
            $_.FullName -notmatch '[\\/](_agents|\.agents)[\\/]' -and
            $_.FullName -notmatch '[\\/]node_modules[\\/]' -and
            $_.FullName -notmatch '[\\/]target[\\/]' -and
            $_.FullName -notmatch '[\\/]bin[\\/]' -and
            $_.FullName -notmatch '[\\/]obj[\\/]' -and
            ($srcExts -contains $_.Extension.ToLowerInvariant())
        }
        foreach ($f in $allFiles) { $filesToScan.Add($f.FullName) }
    }
} else {
    $allFiles = Get-ChildItem -Path $TargetPath -Recurse -File | Where-Object {
        $_.FullName -notmatch '[\\/]\.git[\\/]' -and
        $_.FullName -notmatch '[\\/]\.gradle[\\/]' -and
        $_.FullName -notmatch '[\\/]build[\\/]' -and
        $_.FullName -notmatch '[\\/](_agents|\.agents)[\\/]' -and
        $_.FullName -notmatch '[\\/]node_modules[\\/]' -and
        $_.FullName -notmatch '[\\/]target[\\/]' -and
        $_.FullName -notmatch '[\\/]bin[\\/]' -and
        $_.FullName -notmatch '[\\/]obj[\\/]' -and
        ($srcExts -contains $_.Extension.ToLowerInvariant())
    }
    foreach ($f in $allFiles) {
        $filesToScan.Add($f.FullName)
    }
}

$violations = [System.Collections.Generic.List[PSCustomObject]]::new()

# Import regex patterns across languages (use, import, using, from)
$importRegex = '^\s*(#include\s+[<"]|use\s+|import\s+|using\s+|from\s+)([^;>"]+)'
$funcRegex = '^\s*((pub(\([^)]+\))?\s+)?(async\s+)?fn\s+\w+|def\s+\w+|func\s+(\([^)]+\)\s*)?\w+|function\s+\w+\s*\(|(@Composable\s+)?((public|private|protected|internal)\s+)?(expect\s+|actual\s+|override\s+|inline\s+|suspend\s+)*fun\s+\w+|(public|private|protected|internal)\s+(static\s+|async\s+|virtual\s+|override\s+)*[\w<>[\],\s]+\s+\w+\s*\(|(virtual\s+|static\s+|inline\s+|explicit\s+)*[\w:<>~*&]+\s+[\w:~]+\s*\([^;]*$)'

foreach ($filePath in $filesToScan) {
    $relPath = $filePath.Replace($TargetPath + "\", "").Replace($TargetPath + "/", "").Replace('\', '/')
    $lines = @(Get-Content -Path $filePath -Encoding UTF8)

    # Metric 1: Max file lines
    if ($lines.Length -gt $maxFileLines) {
        $violations.Add([PSCustomObject]@{
            Type = "FileSizeLimit"
            File = $relPath
            Line = $lines.Length
            Severity = "Warning"
            Message = "File exceeds $maxFileLines lines ($($lines.Length) lines); consider modular decomposition"
        })
    }

    # Match active layer rules
    $activeLayerRules = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($lb in $layerBoundaries) {
        if ($relPath -match $lb.path_pattern) {
            $activeLayerRules.Add($lb)
        }
    }

    $isTestFile = ($relPath -match '(?i)(test|spec|tests|benches)[\\/._-]')
    $isPython = ($relPath -match '(?i)\.py$')
    $indentUnit = 4
    $minSpaceIndent = 999
    foreach ($scanLine in $lines) {
        if ($scanLine -match '^( +)\S') {
            $spLen = $Matches[1].Length
            if ($spLen -ge 2 -and $spLen -lt $minSpaceIndent) { $minSpaceIndent = $spLen }
        }
    }
    if ($minSpaceIndent -eq 2) { $indentUnit = 2 }

    $currentFuncStart = 0
    $funcEntryDepth = 0
    $funcSawOpenBrace = $false
    $braceDepth = 0
    $pyFuncIndent = -1
    $lastNonEmptyLine = 0

    for ($i = 0; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        $lineNum = $i + 1
        $trimmedLine = $line.Trim()
        if (-not [string]::IsNullOrWhiteSpace($trimmedLine)) {
            $lastNonEmptyLine = $lineNum
        }

        if ($isPython) {
            if (-not $isTestFile -and $currentFuncStart -gt 0 -and -not [string]::IsNullOrWhiteSpace($trimmedLine) -and -not $trimmedLine.StartsWith('#')) {
                $curIndent = ($line -replace '^(\s*).*', '$1').Length
                if ($curIndent -le $pyFuncIndent) {
                    $span = $lastNonEmptyLine - $currentFuncStart
                    if ($span -gt $maxFuncLines) {
                        $violations.Add([PSCustomObject]@{
                            Type = "FunctionSizeLimit"
                            File = $relPath
                            Line = $currentFuncStart
                            Severity = "Warning"
                            Message = "Function starting at line $currentFuncStart spans $span lines (exceeds recommended limit of $maxFuncLines)"
                        })
                    }
                    $currentFuncStart = 0
                    $pyFuncIndent = -1
                }
            }
            if (-not $isTestFile -and $currentFuncStart -eq 0 -and $line -match $funcRegex) {
                $currentFuncStart = $lineNum
                $pyFuncIndent = ($line -replace '^(\s*).*', '$1').Length
            }
        } else {
            $depthBefore = $braceDepth
            $codeNoComment = ($line -replace '//.*$', '')
            $openCount = ([regex]::Matches($codeNoComment, '\{')).Count
            $closeCount = ([regex]::Matches($codeNoComment, '\}')).Count
            $braceDepth = [Math]::Max(0, $braceDepth + $openCount - $closeCount)

            if (-not $isTestFile) {
                if ($currentFuncStart -eq 0 -and $line -match $funcRegex -and ($trimmedLine -notmatch ';\s*$' -or $openCount -gt 0)) {
                    $currentFuncStart = $lineNum
                    $funcEntryDepth = $depthBefore
                    $funcSawOpenBrace = ($openCount -gt 0)
                } elseif ($currentFuncStart -gt 0) {
                    if ($openCount -gt 0) { $funcSawOpenBrace = $true }
                    if (-not $funcSawOpenBrace -and ($trimmedLine -match ';\s*$' -or ($lineNum - $currentFuncStart) -gt 6)) {
                        $currentFuncStart = 0
                    }
                }
                if ($currentFuncStart -gt 0 -and $funcSawOpenBrace -and $braceDepth -le $funcEntryDepth) {
                    $span = $lineNum - $currentFuncStart + 1
                    if ($span -gt $maxFuncLines) {
                        $violations.Add([PSCustomObject]@{
                            Type = "FunctionSizeLimit"
                            File = $relPath
                            Line = $currentFuncStart
                            Severity = "Warning"
                            Message = "Function starting at line $currentFuncStart spans $span lines (exceeds recommended limit of $maxFuncLines)"
                        })
                    }
                    $currentFuncStart = 0
                    $funcSawOpenBrace = $false
                }
            }
        }

        # Metric 3: Max nesting depth (tab and 2/4-space aware)
        if ($line -match '^\s*(if|for|while|match|switch)\b') {
            $leadingWs = ($line -replace '^(\s*).*', '$1')
            $tabCount = ([regex]::Matches($leadingWs, '\t')).Count
            $spaceCount = $leadingWs.Length - $tabCount
            $depth = $tabCount + [math]::Floor($spaceCount / $indentUnit)
            if ($depth -gt $maxNesting) {
                $violations.Add([PSCustomObject]@{
                    Type = "DeepNesting"
                    File = $relPath
                    Line = $lineNum
                    Severity = "Warning"
                    Message = "Control block nesting depth of $depth exceeds recommended limit of $maxNesting"
                })
            }
        }

        # Check Layer Boundaries
        if ($activeLayerRules.Count -gt 0 -and $line -match $importRegex) {
            $importTarget = $matches[2].ToLowerInvariant()
            foreach ($rule in $activeLayerRules) {
                foreach ($forbidden in $rule.forbidden_imports) {
                    $pattern = if ($forbidden -match '^\w' -and $forbidden -match '\w$') { "\b$forbidden\b" } else { $forbidden }
                    if ($importTarget -match $pattern) {
                        $violations.Add([PSCustomObject]@{
                            Type = "LayerBoundaryViolation"
                            File = $relPath
                            Line = $lineNum
                            Severity = "Error"
                            Message = "Layer '$($rule.layer)' illegally imports '$forbidden': $($rule.message)"
                        })
                    }
                }
            }
        }
    }

    if ($isPython -and -not $isTestFile -and $currentFuncStart -gt 0) {
        $span = $lines.Length - $currentFuncStart + 1
        if ($span -gt $maxFuncLines) {
            $violations.Add([PSCustomObject]@{
                Type = "FunctionSizeLimit"
                File = $relPath
                Line = $currentFuncStart
                Severity = "Warning"
                Message = "Function starting at line $currentFuncStart spans $span lines (exceeds recommended limit of $maxFuncLines)"
            })
        }
    }
}

$errorViolations = @($violations | Where-Object { $_.Severity -eq "Error" })
$warningViolations = @($violations | Where-Object { $_.Severity -eq "Warning" })
$hasErrors = $errorViolations.Count -gt 0
$isPass = (-not $hasErrors)

$result = [ordered]@{
    status = if ($isPass) { "pass" } else { "fail" }
    scanned_source_files = $filesToScan.Count
    violations_count = $violations.Count
    error_count = $errorViolations.Count
    warning_count = $warningViolations.Count
    violations = $violations.ToArray()
}

if ($JsonOutput) {
    $result | ConvertTo-Json -Depth 5 -Compress
} else {
    if ($isPass) {
        Write-Host "Clean Architecture Linter: PASS ($($filesToScan.Count) files, 0 boundary errors)" -ForegroundColor Green
    } else {
        Write-Host "Clean Architecture Linter: FAIL ($($result.error_count) errors, $($result.warning_count) warnings in $($filesToScan.Count) files)" -ForegroundColor Red
        foreach ($v in $violations) {
            $color = if ($v.Severity -eq "Error") { "Red" } else { "Yellow" }
            Write-Host "  [$($v.Severity): $($v.Type)] $($v.File):$($v.Line) - $($v.Message)" -ForegroundColor $color
        }
    }
}

if ($hasErrors) {
    exit 1
}
