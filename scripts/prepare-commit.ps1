#Requires -Version 5.1
<#
.SYNOPSIS
    Deterministic zero-token commit preparation: deferred format/line-ending checks, whitespace-only diff cleanup, and commit message drafting.
.DESCRIPTION
    Executes deferred pre-commit hygiene without LLM token overhead:
    1. Detects and optionally reverts whitespace/line-ending-only diffs against HEAD (-RevertWhitespaceOnly).
    2. Distinguishes unambiguous line-ending regressions from legacy non-native files (ambiguous -> user decision).
    3. Normalizes unambiguous line endings deterministically to the OS target (CRLF on Windows, LF on Linux/macOS) (-FixLineEndings or -Direct).
    4. Runs deferred tech-stack formatter check (format_check_cmd) and optional auto-format (-Format).
    5. Runs final guardrails (Safe-Rust, Secrets, LineEndings, Submodule isolation) & Clean Architecture check.
    6. Outputs a suggested Conventional Commit message and clear next-step state.
.PARAMETER RepoRoot
    Path to the host repository root. Defaults to current repository root.
.PARAMETER RevertWhitespaceOnly
    Automatically reverts tracked files whose diff against HEAD contains only whitespace/line-ending changes.
.PARAMETER FixLineEndings
    Normalizes unambiguous line endings to OS target (CRLF on Windows, LF on Linux/macOS) in modified/untracked files.
.PARAMETER Format
    Runs the detected tech-stack formatter fix command if format checks fail.
.PARAMETER ForceNormalize
    Includes ambiguous legacy files in line-ending normalization (use only after user confirmation).
.PARAMETER Direct
    Direct-commit mode: automatically performs safe whitespace-only reverts and unambiguous OS-native line-ending normalizations
    without pausing for commit-message confirmation, while still enforcing format checks and stopping on ambiguous files.
.PARAMETER JsonOutput
    Outputs structured JSON result.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/prepare-commit.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/prepare-commit.ps1 -RevertWhitespaceOnly -FixLineEndings -JsonOutput
.EXAMPLE
    pwsh -NoProfile -File ./scripts/prepare-commit.ps1 -Direct -JsonOutput
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$RepoRoot,

    [Parameter(Mandatory = $false)]
    [switch]$RevertWhitespaceOnly,

    [Parameter(Mandatory = $false)]
    [switch]$FixLineEndings,

    [Parameter(Mandatory = $false)]
    [switch]$Format,

    [Parameter(Mandatory = $false)]
    [switch]$ForceNormalize,

    [Parameter(Mandatory = $false)]
    [switch]$Direct,

    [Parameter(Mandatory = $false)]
    [switch]$Bugfix,

    [Parameter(Mandatory = $false)]
    [switch]$SkipDocSync,

    [Parameter(Mandatory = $false)]
    [switch]$RecordTelemetry,

    [Parameter(Mandatory = $false)]
    [switch]$JsonOutput
)

$ErrorActionPreference = 'SilentlyContinue'

function Get-HostRepoRoot {
    $superproject = git rev-parse --show-superproject-working-tree 2>$null
    if ($superproject) { return $superproject.Trim() }
    $toplevel = git rev-parse --show-toplevel 2>$null
    if ($toplevel) {
        $root = $toplevel.Trim()
        if ($root -match '[\\/](_agents|\.agents)$') {
            $root = Split-Path -Parent $root
        }
        return $root
    }
    return (Get-Location).Path
}

if (-not $RepoRoot) {
    $RepoRoot = Get-HostRepoRoot
}
$RepoRoot = (Resolve-Path $RepoRoot).Path
$scriptDir = $PSScriptRoot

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

$doRevertWs = $RevertWhitespaceOnly -or $Direct
$doFixEol = $FixLineEndings -or $Direct
$isWindowsOs = ($env:OS -eq 'Windows_NT') -or ([System.Environment]::OSVersion.Platform -eq 'Win32NT')
$targetEol = if ($isWindowsOs) { "CRLF" } else { "LF" }

function Restore-FileFromHead {
    param([string]$Root, [string]$RelPath)
    $fullPath = Join-Path $Root $RelPath
    & git -C $Root checkout HEAD -- $RelPath 2>$null
    if ($LASTEXITCODE -eq 0) { return $true }

    # Sandbox fallback: write exact raw HEAD blob bytes directly to disk
    try {
        $psi = [System.Diagnostics.ProcessStartInfo]::new("git")
        $psi.Arguments = "-C `"$Root`" cat-file blob `"HEAD:$($RelPath.Replace('\', '/'))`""
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $ms = [System.IO.MemoryStream]::new()
        $proc.StandardOutput.BaseStream.CopyTo($ms)
        $proc.WaitForExit()
        if ($proc.ExitCode -eq 0) {
            [System.IO.File]::WriteAllBytes($fullPath, $ms.ToArray())
            return $true
        }
    } catch {}
    return $false
}

function Normalize-FileEol {
    param([string]$FullPath, [string]$Target = $targetEol)
    try {
        $bytes = [System.IO.File]::ReadAllBytes($FullPath)
        $text = [System.Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
        $lfText = $text.Replace("`r`n", "`n").Replace("`r", "`n")
        $fixed = if ($Target -eq "CRLF") { $lfText.Replace("`n", "`r`n") } else { $lfText }
        [System.IO.File]::WriteAllText($FullPath, $fixed, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch {
        return $false
    }
}

function Test-NeedsEolNormalization {
    param([string]$FullPath, [string]$Target = $targetEol)
    try {
        $bytes = [System.IO.File]::ReadAllBytes($FullPath)
        if ($bytes.Length -eq 0) { return $false }
        if ($Target -eq "CRLF") {
            for ($i = 0; $i -lt $bytes.Length; $i++) {
                if ($bytes[$i] -eq 10) {
                    if ($i -eq 0 -or $bytes[$i - 1] -ne 13) { return $true }
                } elseif ($bytes[$i] -eq 13) {
                    if (($i + 1) -ge $bytes.Length -or $bytes[$i + 1] -ne 10) { return $true }
                }
            }
            return $false
        } else {
            for ($i = 0; $i -lt $bytes.Length; $i++) {
                if ($bytes[$i] -eq 13) { return $true }
            }
            return $false
        }
    } catch {}
    return $false
}

function Get-WorkingTreeFiles {
    param([string]$Root)
    $candidates = [System.Collections.Generic.List[PSCustomObject]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $staged = (& git -C $Root diff --name-only --cached 2>$null) -split "`r?`n"
    $unstaged = (& git -C $Root diff --name-only 2>$null) -split "`r?`n"
    $untracked = (& git -C $Root ls-files --others --exclude-standard 2>$null) -split "`r?`n"

    $untrackedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($u in $untracked) {
        if (-not [string]::IsNullOrWhiteSpace($u)) { [void]$untrackedSet.Add($u.Trim()) }
    }

    foreach ($raw in ($staged + $unstaged + $untracked)) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $rel = $raw.Trim().Replace('\', '/')
        if ($seen.Add($rel)) {
            $candidates.Add([PSCustomObject]@{
                RelPath = $rel
                IsUntracked = $untrackedSet.Contains($rel)
            })
        }
    }
    return $candidates
}

function Convert-GlobToRegex([string]$Pattern) {
    $hasSlash = $Pattern.Contains('/')
    $p = $Pattern.TrimStart('/')
    $sb = [System.Text.StringBuilder]::new()
    if ($hasSlash) { [void]$sb.Append('^') } else { [void]$sb.Append('(?:^|/)') }
    $i = 0
    while ($i -lt $p.Length) {
        if (($i + 2) -lt $p.Length -and $p.Substring($i, 3) -eq '**/') {
            [void]$sb.Append('(?:.*/)?')
            $i += 3
            continue
        }
        $c = $p[$i]
        if ($c -eq '*') {
            if (($i + 1) -lt $p.Length -and $p[$i + 1] -eq '*') {
                [void]$sb.Append('.*')
                $i += 2
                continue
            }
            [void]$sb.Append('[^/]*')
        } elseif ($c -eq '?') {
            [void]$sb.Append('[^/]')
        } elseif ($c -eq '{') {
            $close = $p.IndexOf('}', $i + 1)
            if ($close -gt $i) {
                $inner = $p.Substring($i + 1, $close - $i - 1)
                $alts = ($inner -split ',') | ForEach-Object { [regex]::Escape($_) }
                [void]$sb.Append('(?:' + ($alts -join '|') + ')')
                $i = $close + 1
                continue
            }
            [void]$sb.Append('\{')
        } else {
            [void]$sb.Append([regex]::Escape([string]$c))
        }
        $i++
    }
    [void]$sb.Append('$')
    return $sb.ToString()
}

function Get-ProjectEolContext([string]$Root, [string[]]$RelPaths) {
    $gitOverrides = @{}
    $ecRules = [System.Collections.Generic.List[PSCustomObject]]::new()

    $ecPath = Join-Path $Root ".editorconfig"
    if (Test-Path $ecPath -PathType Leaf) {
        $curRegex = $null
        foreach ($rawLine in [System.IO.File]::ReadAllLines($ecPath)) {
            $line = $rawLine.Trim()
            if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#') -or $line.StartsWith(';')) { continue }
            if ($line -match '^\[(.+)\]$') {
                $curRegex = Convert-GlobToRegex $Matches[1].Trim()
            } elseif ($curRegex -and $line -match '^end_of_line\s*=\s*(lf|crlf)\b') {
                $ecRules.Add([PSCustomObject]@{ Regex = $curRegex; Eol = $Matches[1].ToUpperInvariant() })
            }
        }
    }

    if ($RelPaths.Count -gt 0 -and (Test-Path (Join-Path $Root ".gitattributes") -PathType Leaf)) {
        try {
            $psi = [System.Diagnostics.ProcessStartInfo]::new("git", "-C `"$Root`" check-attr --stdin -z text eol")
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $proc = [System.Diagnostics.Process]::Start($psi)
            $payload = ($RelPaths -join "`0") + "`0"
            $inBytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
            $proc.StandardInput.BaseStream.Write($inBytes, 0, $inBytes.Length)
            $proc.StandardInput.Close()
            $rawOut = $proc.StandardOutput.ReadToEnd()
            $proc.WaitForExit()
            if ($proc.ExitCode -eq 0 -and -not [string]::IsNullOrEmpty($rawOut)) {
                $toks = $rawOut -split "`0"
                for ($t = 0; ($t + 2) -lt $toks.Length; $t += 3) {
                    $p = $toks[$t].Replace('\', '/')
                    $attr = $toks[$t + 1]
                    $val = $toks[$t + 2]
                    if ($attr -eq "text" -and $val -eq "unset") {
                        $gitOverrides[$p] = "SKIP"
                    } elseif ($attr -eq "eol" -and $gitOverrides[$p] -ne "SKIP") {
                        if ($val -eq "lf") { $gitOverrides[$p] = "LF" }
                        elseif ($val -eq "crlf") { $gitOverrides[$p] = "CRLF" }
                    }
                }
            }
        } catch {}
    }

    return [PSCustomObject]@{
        GitOverrides = $gitOverrides
        EcRules      = $ecRules
    }
}

function Resolve-TargetEol([string]$RelUnix, $Ctx, [string]$DefaultEol) {
    if ($Ctx.GitOverrides.ContainsKey($RelUnix)) {
        return [PSCustomObject]@{ Eol = $Ctx.GitOverrides[$RelUnix]; HasOverride = $true }
    }
    $ecEol = $null
    foreach ($r in $Ctx.EcRules) {
        if ($RelUnix -cmatch $r.Regex) { $ecEol = $r.Eol }
    }
    if ($ecEol) {
        return [PSCustomObject]@{ Eol = $ecEol; HasOverride = $true }
    }
    return [PSCustomObject]@{ Eol = $DefaultEol; HasOverride = $false }
}

$hasHead = $false
& git -C $RepoRoot rev-parse --verify HEAD 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) { $hasHead = $true }

$candidates = Get-WorkingTreeFiles -Root $RepoRoot
$eolContext = Get-ProjectEolContext -Root $RepoRoot -RelPaths @($candidates | ForEach-Object { $_.RelPath })
$submoduleFiles = [System.Collections.Generic.List[string]]::new()
$hostFiles = [System.Collections.Generic.List[string]]::new()
$whitespaceOnlyFiles = [System.Collections.Generic.List[string]]::new()
$revertedWhitespaceFiles = [System.Collections.Generic.List[string]]::new()
$crlfFiles = [System.Collections.Generic.List[string]]::new()
$ambiguousFiles = [System.Collections.Generic.List[string]]::new()
$normalizedFiles = [System.Collections.Generic.List[string]]::new()

$textExtensions = @(".rs", ".cs", ".fs", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".py", ".go", ".java", ".kt", ".kts", ".gradle", ".c", ".cpp", ".cc", ".cxx", ".h", ".hpp", ".hxx", ".qml", ".qrc", ".ui", ".json", ".md", ".yml", ".yaml", ".toml", ".ps1", ".psm1", ".psd1", ".sh", ".bash", ".bat", ".cmd", ".axaml", ".props", ".targets", ".xml", ".txt", ".csproj", ".fsproj", ".vcxproj", ".config", ".sln", ".editorconfig", ".gitattributes", ".gitignore", ".manifest")
$codeExtRegex = '\.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$'
$autoCrlfCfg = (& git -C $RepoRoot config --get core.autocrlf 2>$null)
$autoCrlf = if ($autoCrlfCfg) { $autoCrlfCfg.Trim().ToLowerInvariant() } else { "" }

foreach ($entry in $candidates) {
    $rel = $entry.RelPath
    if ($rel -match '^((\.agents|_agents)(/|$))') {
        $submoduleFiles.Add($rel)
        continue
    }

    $fullPath = Join-Path $RepoRoot $rel
    if (-not (Test-Path $fullPath -PathType Leaf)) {
        # Deleted tracked file
        $hostFiles.Add($rel)
        continue
    }

    # 1. Whitespace-only / line-ending-only diff check against HEAD
    if (-not $entry.IsUntracked -and $hasHead) {
        $rawDiff = (& git -C $RepoRoot diff HEAD -- $rel 2>$null) -join "`n"
        $wsIgnoreDiff = (& git -C $RepoRoot diff -w HEAD -- $rel 2>$null) -join "`n"
        if (-not [string]::IsNullOrWhiteSpace($rawDiff) -and [string]::IsNullOrWhiteSpace($wsIgnoreDiff)) {
            if ($doRevertWs -and (Restore-FileFromHead -Root $RepoRoot -RelPath $rel)) {
                $revertedWhitespaceFiles.Add($rel)
                continue
            } else {
                $whitespaceOnlyFiles.Add($rel)
            }
        }
    }

    $hostFiles.Add($rel)

    # 2. Line-ending check & ambiguity classification (OS-native CRLF on Windows, LF on Linux/macOS unless overridden by .gitattributes/.editorconfig)
    $ext = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
    $leafName = [System.IO.Path]::GetFileName($fullPath)
    if (($textExtensions -contains $ext) -or ($leafName -match '^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)$')) {
        $resolvedEol = Resolve-TargetEol -RelUnix $rel -Ctx $eolContext -DefaultEol $targetEol
        $effectiveTargetEol = $resolvedEol.Eol
        $hasProjectOverride = $resolvedEol.HasOverride
        if ($effectiveTargetEol -ne "SKIP" -and (Test-NeedsEolNormalization -FullPath $fullPath -Target $effectiveTargetEol)) {
            $isAmbiguous = $false
            if (-not $hasProjectOverride -and -not $entry.IsUntracked) {
                $eolInfo = (& git -C $RepoRoot ls-files --eol -- $rel 2>$null) -join " "
                if ($effectiveTargetEol -eq "CRLF") {
                    if ($eolInfo -match '\bi/lf\b' -and $eolInfo -notmatch 'eol=crlf' -and (($eolInfo -match 'eol=lf') -or ($autoCrlf -ne 'true' -and $eolInfo -notmatch 'text=auto'))) {
                        $isAmbiguous = $true
                    }
                } else {
                    if ($eolInfo -match '\bi/crlf\b' -and $eolInfo -notmatch 'eol=lf') {
                        $isAmbiguous = $true
                    }
                }
            }

            if ($isAmbiguous -and -not $ForceNormalize) {
                $ambiguousFiles.Add($rel)
            } elseif ($doFixEol -or ($isAmbiguous -and $ForceNormalize)) {
                if (Normalize-FileEol -FullPath $fullPath -Target $effectiveTargetEol) {
                    $normalizedFiles.Add($rel)
                } else {
                    $crlfFiles.Add($rel)
                }
            } else {
                $crlfFiles.Add($rel)
            }
        }
    }
}

# 3. Deferred Format Check (when executable code is in hostFiles and no pending normalization decisions block readiness)
$formatStatus = "skipped"
$formatCommand = ""
$formatFixCommand = ""
$formatErrors = [System.Collections.Generic.List[string]]::new()

$hasDecisionItems = ($whitespaceOnlyFiles.Count -gt 0) -or ($ambiguousFiles.Count -gt 0) -or ($crlfFiles.Count -gt 0)
$hasExecutableChanges = @($hostFiles | Where-Object { $_ -match $codeExtRegex }).Count -gt 0
if ($hasExecutableChanges -and -not $hasDecisionItems -and $submoduleFiles.Count -eq 0) {
    $detectScript = Join-Path $scriptDir "detect-tech-stack.ps1"
    if (Test-Path $detectScript) {
        try {
            $stackInfo = & $detectScript -ProjectRoot $RepoRoot -JsonOutput | ConvertFrom-Json
            $formatCommand = [string]$stackInfo.format_check_cmd
            $formatFixCommand = [string]$stackInfo.format_fix_cmd
        } catch {}
    }

    if (-not [string]::IsNullOrWhiteSpace($formatCommand)) {
        function Invoke-FormatCmd([string]$Cmd) {
            $inFile = Join-Path ([System.IO.Path]::GetTempPath()) "fmt_${PID}_$([guid]::NewGuid().ToString('N')).in"
            $outFile = Join-Path ([System.IO.Path]::GetTempPath()) "fmt_${PID}_$([guid]::NewGuid().ToString('N')).log"
            [System.IO.File]::WriteAllBytes($inFile, [byte[]]@())
            $escapedRoot = $RepoRoot.Replace("'", "''")
            $fullScript = "`$ProgressPreference = 'SilentlyContinue'; Set-Location -LiteralPath '$escapedRoot'; $Cmd"
            $encodedCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($fullScript))
            $p = Start-Process -FilePath $psExe -ArgumentList "-NoProfile", "-NonInteractive", "-OutputFormat", "Text", "-EncodedCommand", $encodedCmd -NoNewWindow -PassThru -RedirectStandardInput $inFile -RedirectStandardOutput $outFile -RedirectStandardError "${outFile}.err"
            $p.WaitForExit()
            $out = if (Test-Path $outFile) { (Get-Content $outFile -Raw) } else { "" }
            $err = if (Test-Path "${outFile}.err") { (Get-Content "${outFile}.err" -Raw) } else { "" }
            Remove-Item $inFile, $outFile, "${outFile}.err" -Force -ErrorAction SilentlyContinue
            $code = $p.ExitCode
            if ($Cmd -match '^gofmt\s+-l' -and -not [string]::IsNullOrWhiteSpace($out)) {
                $code = 1
            }
            return [PSCustomObject]@{ ExitCode = $code; Output = ($err + "`n" + $out).Trim() }
        }

        $fmtRes = Invoke-FormatCmd $formatCommand
        if ($fmtRes.ExitCode -ne 0 -and $Format -and -not [string]::IsNullOrWhiteSpace($formatFixCommand) -and $ambiguousFiles.Count -eq 0) {
            $fixRes = Invoke-FormatCmd $formatFixCommand
            if ($fixRes.ExitCode -eq 0) {
                foreach ($rel in $hostFiles) {
                    if ($ambiguousFiles -contains $rel) { continue }
                    $fullP = Join-Path $RepoRoot $rel
                    if (Test-Path $fullP -PathType Leaf) {
                        $ext = [System.IO.Path]::GetExtension($fullP).ToLowerInvariant()
                        $leafName = [System.IO.Path]::GetFileName($fullP)
                        if (($textExtensions -contains $ext) -or ($leafName -match '^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)$')) {
                            $resolvedAfterFmt = Resolve-TargetEol -RelUnix $rel -Ctx $eolContext -DefaultEol $targetEol
                            if ($resolvedAfterFmt.Eol -ne "SKIP" -and (Test-NeedsEolNormalization -FullPath $fullP -Target $resolvedAfterFmt.Eol)) {
                                [void](Normalize-FileEol -FullPath $fullP -Target $resolvedAfterFmt.Eol)
                            }
                        }
                    }
                }
                $fmtRes = [PSCustomObject]@{ ExitCode = 0; Output = "" }
            } else {
                $fmtRes = $fixRes
            }
        }

        if ($fmtRes.ExitCode -eq 0) {
            $formatStatus = "pass"
        } else {
            $formatStatus = "fail"
            if ($fmtRes.Output) {
                $lines = ($fmtRes.Output -split "`r?`n") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 10
                foreach ($l in $lines) { $formatErrors.Add($l.Trim()) }
            }
        }
    }
}

# 4. Final Guardrails & Clean Architecture check (with CRLF enabled)
$guardrailsStatus = "pass"
$guardrailErrors = [System.Collections.Generic.List[string]]::new()
$scanScript = Join-Path $scriptDir "scan-guardrails.ps1"
if ((Test-Path $scanScript) -and $hostFiles.Count -gt 0) {
    try {
        $scanOut = & $scanScript -ScanPath $RepoRoot -WorkingTree -JsonOutput | ConvertFrom-Json
        if ($scanOut.status -eq "fail") {
            $guardrailsStatus = "fail"
            foreach ($v in $scanOut.violations) {
                $relV = ([string]$v.File).Replace('\', '/')
                $isHandledEol = ($v.Rule -eq "LineEndings") -and (($ambiguousFiles -contains $relV) -or ($crlfFiles -contains $relV) -or ($whitespaceOnlyFiles -contains $relV))
                if ($isHandledEol) { continue }
                $guardrailErrors.Add("[$($v.Rule)] $($v.File): $($v.Message)")
            }
            if ($guardrailErrors.Count -eq 0) { $guardrailsStatus = "pass" }
        }
    } catch {}
}

$archStatus = "pass"
$archScript = Join-Path $scriptDir "lint-clean-architecture.ps1"
if ((Test-Path $archScript) -and $hostFiles.Count -gt 0) {
    try {
        $archOut = & $archScript -TargetPath $RepoRoot -WorkingTree -JsonOutput | ConvertFrom-Json
        if ($archOut.status -eq "fail") {
            $archStatus = "fail"
            foreach ($v in $archOut.violations | Where-Object { $_.Severity -eq "Error" }) {
                $guardrailErrors.Add("[$($v.Type)] $($v.File):$($v.Line) - $($v.Message)")
            }
        }
    } catch {}
}

# 5. Deterministic Doc-Sync Gate & Overall Status (FEAT-GOV-003 AC-4 & AC-5)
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

$governanceStrictness = Resolve-GovernanceStrictness -Root $RepoRoot
$warnings = [System.Collections.Generic.List[string]]::new()
$docSyncRequired = $false
$docSyncStatus = "pass"
$testPathPattern = '(?i)((^|[\\/])(tests?|androidTest|commonTest|jvmTest|desktopTest|androidUnitTest|androidInstrumentedTest|iosTest|jsTest|wasmJsTest|nativeTest|specs?|__tests__|evals)[\\/]|(test|spec)\.[a-z0-9]+$|Test\.(kt|java|cpp|cc|cxx|cs)$|tst_.*\.(cpp|qml)$|_test\.[a-z0-9]+$|eval-cases\.json$|test-skills\.(ps1|sh)$)'
$changedProdCode = @($hostFiles | Where-Object { $_ -match $codeExtRegex -and $_ -notmatch $testPathPattern })
$docSyncPattern = '(?i)^(docs/features/FEAT-.*\.md|docs/ROADMAP\.md|REQUIREMENTS\.md|docs/requirements/.*\.md|ARCHITECTURE\.md|docs/architecture/.*\.md)$'
$hasDocSync = (@($hostFiles | Where-Object { $_ -match $docSyncPattern }).Count -gt 0)

if ($changedProdCode.Count -gt 0) {
    if ($Bugfix) {
        $docSyncStatus = "bypassed_bugfix"
    } elseif ($SkipDocSync) {
        $docSyncStatus = "skipped"
    } elseif (-not $hasDocSync) {
        if ($governanceStrictness -in @("Legacy", "Prototype")) {
            $docSyncStatus = "missing_warning"
            $warnings.Add("[DocSyncMissing] Executable production code modified ($($changedProdCode.Count) file(s)) without corresponding doc update (docs/features/FEAT-*.md, docs/ROADMAP.md, REQUIREMENTS.md, docs/requirements/, or ARCHITECTURE.md/docs/architecture/).")
        } else {
            $docSyncRequired = $true
            $docSyncStatus = "required"
            $guardrailErrors.Add("[DocSyncRequired] Governed repository ($governanceStrictness): executable production code modified ($($changedProdCode.Count) file(s)) without updating docs/features/FEAT-*.md, docs/ROADMAP.md, REQUIREMENTS.md, docs/requirements/, or ARCHITECTURE.md/docs/architecture/. Update specs/docs or pass -Bugfix / -SkipDocSync.")
        }
    }
}

$hasDecisionItems = ($whitespaceOnlyFiles.Count -gt 0) -or ($ambiguousFiles.Count -gt 0) -or ($crlfFiles.Count -gt 0)
$hasHardFailures = ($guardrailsStatus -eq "fail") -or ($archStatus -eq "fail") -or ($formatStatus -eq "fail") -or ($submoduleFiles.Count -gt 0)

$overallStatus = if ($hostFiles.Count -eq 0 -and $revertedWhitespaceFiles.Count -gt 0) {
    "clean"
} elseif ($hostFiles.Count -eq 0) {
    "no_changes"
} elseif ($hasHardFailures) {
    "fail"
} elseif ($hasDecisionItems) {
    "needs_decision"
} elseif ($docSyncRequired) {
    "doc_sync_required"
} else {
    "ready"
}

$nextStep = switch ($overallStatus) {
    "clean"             { "nothing_to_commit_whitespace_reverted" }
    "no_changes"        { "nothing_to_commit" }
    "needs_decision"    { "ask_user_normalization" }
    "doc_sync_required" { "update_specs_or_architecture_docs" }
    "fail"              { "resolve_format_or_guardrail_errors" }
    "ready"             { if ($Direct) { "execute_commit" } else { "present_commit_message" } }
}

# 6. Draft Conventional Commit message deterministically only when ready
$suggestedCommit = ""
if ($overallStatus -eq "ready" -and $hostFiles.Count -gt 0) {
    $allDocs = ($hostFiles | Where-Object { $_ -notmatch '(\.(md|txt|rst)$|^docs/|^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)(\..*)?$)' }).Count -eq 0
    $allMetaOrTooling = ($hostFiles | Where-Object { $_ -notmatch '(\.(md|txt|rst)$|^(docs/|scripts/|rules/|skills/|evals/|\.github/)|^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)(\..*)?$|^\.(gitignore|gitattributes|editorconfig)$)' }).Count -eq 0
    $hasTests = ($hostFiles | Where-Object { $_ -match '(^|/)(tests?|specs?)/|(\.|_)(test|spec)\.' }).Count -gt 0
    $prefix = if ($allDocs) { "docs" } elseif ($allMetaOrTooling) { "chore" } elseif ($hasTests) { "test" } else { "feat" }
    $scope = if ($allDocs) { "docs" } elseif ($allMetaOrTooling) { "tooling" } elseif ($hasTests) { "tests" } else { "core" }
    $firstLeaf = [System.IO.Path]::GetFileNameWithoutExtension($hostFiles[0])
    if ([string]::IsNullOrWhiteSpace($firstLeaf)) {
        $firstLeaf = [System.IO.Path]::GetFileName($hostFiles[0])
    }
    $suggestedCommit = if ($hostFiles.Count -eq 1) {
        "${prefix}(${scope}): update $firstLeaf"
    } else {
        "${prefix}(${scope}): update $firstLeaf and $($hostFiles.Count - 1) additional file(s)"
    }
}

$result = [ordered]@{
    status                    = $overallStatus
    mode                      = if ($Direct) { "direct" } else { "prepare" }
    target_eol                = $targetEol
    next_step                 = $nextStep
    host_files                = $hostFiles.ToArray()
    host_files_count          = $hostFiles.Count
    reverted_whitespace_files = $revertedWhitespaceFiles.ToArray()
    reverted_whitespace_count = $revertedWhitespaceFiles.Count
    normalized_files          = $normalizedFiles.ToArray()
    normalized_count          = $normalizedFiles.Count
    whitespace_only_files     = $whitespaceOnlyFiles.ToArray()
    whitespace_only_count     = $whitespaceOnlyFiles.Count
    eol_files                 = $crlfFiles.ToArray()
    eol_count                 = $crlfFiles.Count
    crlf_files                = $crlfFiles.ToArray()
    crlf_count                = $crlfFiles.Count
    ambiguous_files           = $ambiguousFiles.ToArray()
    ambiguous_count           = $ambiguousFiles.Count
    submodule_files           = $submoduleFiles.ToArray()
    submodule_count           = $submoduleFiles.Count
    format_status             = $formatStatus
    format_check              = [ordered]@{
        status          = $formatStatus
        command         = $formatCommand
        can_auto_format = (-not [string]::IsNullOrWhiteSpace($formatFixCommand))
        errors          = $formatErrors.ToArray()
    }
    guardrails_status         = $guardrailsStatus
    arch_status               = $archStatus
    governance_strictness     = $governanceStrictness
    doc_sync_status           = $docSyncStatus
    errors                    = $guardrailErrors.ToArray()
    warnings                  = $warnings.ToArray()
    suggested_commit_message  = $suggestedCommit
}

if ($JsonOutput) {
    $result | ConvertTo-Json -Depth 5 -Compress
} else {
    $eolDirLabel = if ($targetEol -eq "CRLF") { "LF -> CRLF" } else { "CRLF -> LF" }
    $wrongEolLabel = if ($targetEol -eq "CRLF") { "LF" } else { "CRLF" }
    Write-Host "=============================================" -ForegroundColor Cyan
    Write-Host "Commit Preparation ($($result.mode.ToUpper())) [Target EOL: $targetEol]" -ForegroundColor Cyan
    Write-Host "=============================================" -ForegroundColor Cyan
    Write-Host "Status: $overallStatus | Next Step: $nextStep" -ForegroundColor $(if ($overallStatus -in @("ready", "clean")) { "Green" } elseif ($overallStatus -in @("needs_decision", "doc_sync_required")) { "Yellow" } else { "Red" })
    if ($revertedWhitespaceFiles.Count -gt 0) { Write-Host "Reverted whitespace-only files: $($revertedWhitespaceFiles -join ', ')" -ForegroundColor DarkGray }
    if ($normalizedFiles.Count -gt 0) { Write-Host "Normalized ${eolDirLabel}: $($normalizedFiles -join ', ')" -ForegroundColor DarkGray }
    if ($whitespaceOnlyFiles.Count -gt 0) { Write-Host "Whitespace-only diffs awaiting revert (-RevertWhitespaceOnly): $($whitespaceOnlyFiles -join ', ')" -ForegroundColor Yellow }
    if ($crlfFiles.Count -gt 0) { Write-Host "Unambiguous $wrongEolLabel files needing $targetEol normalization (-FixLineEndings): $($crlfFiles -join ', ')" -ForegroundColor Yellow }
    if ($ambiguousFiles.Count -gt 0) { Write-Host "Ambiguous legacy $wrongEolLabel files (user decision required, -ForceNormalize): $($ambiguousFiles -join ', ')" -ForegroundColor Yellow }
    if ($submoduleFiles.Count -gt 0) { Write-Host "Submodule changes detected (must not be committed in host repo): $($submoduleFiles -join ', ')" -ForegroundColor Red }
    if ($formatStatus -eq "fail") { Write-Host "Format check failed ($formatCommand): $($formatErrors -join ' | ')" -ForegroundColor Red }
    if ($guardrailErrors.Count -gt 0) { Write-Host "Errors: $($guardrailErrors -join ' | ')" -ForegroundColor Red }
    foreach ($warn in $warnings) { Write-Host "  [WARN] $warn" -ForegroundColor Yellow }
    if ($suggestedCommit) { Write-Host "Suggested Commit: $suggestedCommit" -ForegroundColor White }
}

if ($RecordTelemetry) {
    $telScript = Join-Path $scriptDir "record-telemetry.ps1"
    if (Test-Path $telScript) {
        $telStatus = if ($overallStatus -in @("ready", "clean", "no_changes")) { "success" } else { "failed" }
        try {
            & $telScript -Phase "GitLifecycle" -Event "phase_end" -Status $telStatus | Out-Null
        } catch {}
    }
}

if ($overallStatus -eq "fail" -or $overallStatus -eq "needs_decision" -or $overallStatus -eq "doc_sync_required") {
    exit 1
}
