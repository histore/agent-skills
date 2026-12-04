<#
.SYNOPSIS
    Sets up agent-skills in a target project or globally in the user configuration.
.DESCRIPTION
    Integrates agent-skills with strict client directory conventions:
    - Google Antigravity (AGY): '_agents' (User Level: ~/_agents + ~/.gemini/config; Project Level: <project>/_agents)
    - GitHub Copilot (CLI & VS Code): '.agents' (User Level: ~/.agents + inlined ~/.copilot/instructions/; Project Level: <project>/.agents + .github/copilot-instructions.md)
.PARAMETER TargetProject
    Path to the target project directory. Defaults to current directory if not in agent-skills repo.
.PARAMETER Client
    Target AI assistant to configure: 'all' (default: both AGY and Copilot), 'agy' (_agents only), or 'copilot' (.agents only).
.PARAMETER FolderType
    Explicit override for project directory link name: '_agents', '.agents', or 'both'. When omitted, derived automatically from -Client / -SkipCopilot.
.PARAMETER Global
    Configures agent-skills globally in the user's home directory (~/_agents for AGY, ~/.agents for Copilot).
.PARAMETER SkipCopilot
    Skips Copilot integration (.agents and .github/copilot-instructions.md), configuring AGY (_agents) only.
.PARAMETER InitDocs
    Scaffolds initial living documentation (ARCHITECTURE.md, docs/ROADMAP.md, docs/features/, docs/concepts/drafts/) in the target project if not present.
.PARAMETER WithHooks
    Provisions deterministic zero-token PreToolUse guardrail hooks for Copilot CLI (.github/hooks/agent-skills-guard.json or ~/.copilot/hooks/) and/or Antigravity (.agent/hooks.json or ~/.gemini/config/hooks.json).
.PARAMETER Update
    Safely updates toolkit-managed files in an existing global or project installation without overwriting project-owned docs or customized files (use -Force to backup .bak and overwrite).
.PARAMETER DryRun
    Inspects an existing installation and prints pending updates, customizations, and client instructions without modifying files.
.PARAMETER Force
    Overwrites existing links or files if they already exist (creates .bak backup when combined with -Update on customized files).
.EXAMPLE
    # Integrate both AGY (_agents) and Copilot (.agents) into a target project
    pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -TargetProject "C:\projekte\my-app" -InitDocs

.EXAMPLE
    # Integrate Copilot only (.agents + .github/copilot-instructions.md)
    pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -TargetProject "C:\projekte\my-app" -Client copilot

.EXAMPLE
    # Install globally for AGY (~/_agents) and Copilot (~/.agents)
    pwsh -NoProfile -File ./scripts/setup-agent-skills.ps1 -Global
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$TargetProject,

    [Parameter(Mandatory = $false)]
    [ValidateSet('all', 'agy', 'copilot')]
    [string]$Client = 'all',

    [Parameter(Mandatory = $false)]
    [ValidateSet('_agents', '.agents', 'both')]
    [string]$FolderType,

    [Parameter(Mandatory = $false)]
    [switch]$Global,

    [Parameter(Mandatory = $false)]
    [switch]$SkipCopilot,

    [Parameter(Mandatory = $false)]
    [switch]$InitDocs,

    [Parameter(Mandatory = $false)]
    [switch]$WithHooks,

    [Parameter(Mandatory = $false)]
    [string]$UserHome,

    [Parameter(Mandatory = $false)]
    [switch]$Update,

    [Parameter(Mandatory = $false)]
    [switch]$DryRun,

    [Parameter(Mandatory = $false)]
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

function Normalize-PathString {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return "" }
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.Length -gt 3) {
        $full = $full.TrimEnd('\', '/')
    }
    return $full
}

function Resolve-CanonicalPath {
    param([string]$Path)
    $normalized = Normalize-PathString $Path
    if (-not $normalized) { return "" }
    try {
        if (Test-Path -LiteralPath $normalized) {
            $normalized = Normalize-PathString ((Resolve-Path -LiteralPath $normalized).Path)
            $item = Get-Item -LiteralPath $normalized -Force -ErrorAction SilentlyContinue
            if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and $item.Target) {
                $targetCandidate = if ($item.Target -is [array]) { $item.Target[0] } else { $item.Target }
                if (-not [System.IO.Path]::IsPathRooted($targetCandidate)) {
                    $parentDir = Split-Path -Parent $normalized
                    $targetCandidate = Join-Path $parentDir $targetCandidate
                }
                if (Test-Path -LiteralPath $targetCandidate) {
                    $normalized = Normalize-PathString ((Resolve-Path -LiteralPath $targetCandidate).Path)
                }
            }
        }
    } catch {}
    return $normalized
}

function Test-SameOrSubPath {
    param(
        [string]$CandidatePath,
        [string]$BasePath
    )
    $candidates = @((Normalize-PathString $CandidatePath), (Resolve-CanonicalPath $CandidatePath)) | Select-Object -Unique
    $bases = @((Normalize-PathString $BasePath), (Resolve-CanonicalPath $BasePath)) | Select-Object -Unique
    foreach ($cand in $candidates) {
        if (-not $cand) { continue }
        foreach ($base in $bases) {
            if (-not $base) { continue }
            if ($cand -ieq $base) { return $true }
            $prefix = if ($base.EndsWith('\') -or $base.EndsWith('/')) { $base } else { $base + [System.IO.Path]::DirectorySeparatorChar }
            if ($cand.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
    }
    return $false
}

$rawHome = if ($UserHome) { $UserHome } else { $HOME }
$effectiveHome = Normalize-PathString $rawHome

$setupAgy = ($Client -eq 'all' -or $Client -eq 'agy')
$setupCopilot = ($Client -eq 'all' -or $Client -eq 'copilot') -and (-not $SkipCopilot)

if ($PSBoundParameters.ContainsKey('FolderType')) {
    if ($FolderType -eq '_agents') {
        $setupAgy = $true
        if ($SkipCopilot) { $setupCopilot = $false }
    } elseif ($FolderType -eq '.agents') {
        if (-not $PSBoundParameters.ContainsKey('Client')) { $setupAgy = $false }
        $setupCopilot = (-not $SkipCopilot)
    } else {
        $setupAgy = $true
        $setupCopilot = (-not $SkipCopilot)
    }
} else {
    $FolderType = if ($setupAgy -and $setupCopilot) { 'both' } elseif ($setupCopilot) { '.agents' } else { '_agents' }
}

$repoRoot = Resolve-CanonicalPath (Join-Path $PSScriptRoot "..")
$copilotTemplate = Join-Path $repoRoot ".github\copilot-instructions.md"

$script:SummaryUpdated = [System.Collections.Generic.List[string]]::new()
$script:SummaryUpToDate = [System.Collections.Generic.List[string]]::new()
$script:SummaryCustomized = [System.Collections.Generic.List[string]]::new()
$script:SummaryPending = [System.Collections.Generic.List[string]]::new()
$script:SummaryProtected = [System.Collections.Generic.List[string]]::new()

function Get-StringSha256 {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-FileSha256 {
    param([string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return "" }
    $raw = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
    return (Get-StringSha256 ($raw -replace "`r`n", "`n"))
}

function Load-ToolkitManifest {
    param([string]$ManifestPath)
    $map = @{}
    if (Test-Path -LiteralPath $ManifestPath -PathType Leaf) {
        try {
            $obj = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($obj -and $obj.files) {
                foreach ($prop in $obj.files.PSObject.Properties) {
                    $map[$prop.Name] = [string]$prop.Value
                }
            }
        } catch {}
    }
    return $map
}

function Save-ToolkitManifest {
    param([string]$ManifestPath, [hashtable]$Map)
    if ($DryRun) { return }
    try {
        $dir = Split-Path -Parent $ManifestPath
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $orderedFiles = [ordered]@{}
        foreach ($k in ($Map.Keys | Sort-Object)) { $orderedFiles[$k] = $Map[$k] }
        $payload = [ordered]@{
            version    = 1
            updated_at = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            files      = $orderedFiles
        }
        $nl = [System.Environment]::NewLine
        [System.IO.File]::WriteAllText($ManifestPath, (($payload | ConvertTo-Json -Depth 4) -replace "`r?`n", $nl) + $nl, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Sync-ManagedFile {
    param(
        [string]$DestPath,
        [string]$Content,
        [string]$Label,
        [hashtable]$ManifestMap
    )
    $nl = [System.Environment]::NewLine
    $normalizedContent = ($Content -replace "`r?`n", $nl)
    $newHash = Get-StringSha256 ($normalizedContent -replace "`r`n", "`n")
    $exists = Test-Path -LiteralPath $DestPath -PathType Leaf

    if (-not $exists) {
        if ($DryRun) {
            $script:SummaryPending.Add($Label)
            Write-Host "  [DRY-RUN: CREATE] $Label" -ForegroundColor Cyan
            return
        }
        $parent = Split-Path -Parent $DestPath
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        [System.IO.File]::WriteAllText($DestPath, $normalizedContent, (New-Object System.Text.UTF8Encoding($false)))
        $ManifestMap[$Label] = $newHash
        $script:SummaryUpdated.Add($Label)
        Write-Host "  [OK] Provisioned $Label" -ForegroundColor Green
        return
    }

    $curHash = Get-FileSha256 $DestPath
    if ($curHash -eq $newHash) {
        $ManifestMap[$Label] = $newHash
        $script:SummaryUpToDate.Add($Label)
        if ($Update -or $DryRun) {
            Write-Host "  [OK] Up-to-date: $Label" -ForegroundColor DarkGray
        } else {
            Write-Host "  [SKIP] $Label already exists (up-to-date)" -ForegroundColor DarkGray
        }
        return
    }

    $trackedHash = if ($ManifestMap.ContainsKey($Label)) { $ManifestMap[$Label] } else { "" }
    $isUnmodifiedManaged = (-not [string]::IsNullOrEmpty($trackedHash)) -and ($curHash -eq $trackedHash)

    if (-not $Update -and -not $Force) {
        if ($DryRun) {
            $script:SummaryCustomized.Add($Label)
            Write-Host "  [DRY-RUN: DIFF] $Label differs from current toolkit template (use -Update or -Update -Force)" -ForegroundColor Yellow
        } else {
            Write-Host "  [SKIP] $Label already exists (use -Update or -Force to overwrite)" -ForegroundColor Yellow
        }
        return
    }

    if ($Update -and -not $isUnmodifiedManaged -and -not $Force) {
        $script:SummaryCustomized.Add($Label)
        Write-Host "  [CUSTOMIZED] $Label has local edits or pre-manifest drift; preserved (re-run with -Update -Force to backup .bak & overwrite)" -ForegroundColor Yellow
        return
    }

    if ($DryRun) {
        $script:SummaryPending.Add($Label)
        $actionTag = if ($isUnmodifiedManaged) { "UPDATE" } else { "BACKUP+OVERWRITE" }
        Write-Host "  [DRY-RUN: $actionTag] $Label" -ForegroundColor Cyan
        return
    }

    if ($Update -and -not $isUnmodifiedManaged -and $Force) {
        $bakPath = "$DestPath.bak"
        Copy-Item -LiteralPath $DestPath -Destination $bakPath -Force
        Write-Host "  [BACKUP] Saved local copy to $bakPath" -ForegroundColor DarkYellow
    }

    [System.IO.File]::WriteAllText($DestPath, $normalizedContent, (New-Object System.Text.UTF8Encoding($false)))
    $ManifestMap[$Label] = $newHash
    $script:SummaryUpdated.Add($Label)
    Write-Host "  [UPDATED] $Label" -ForegroundColor Green
}

function Create-DirectoryLink {
    param(
        [string]$LinkPath,
        [string]$TargetPath,
        [bool]$Overwrite
    )

    $normLink = Normalize-PathString $LinkPath
    $normTarget = Normalize-PathString $TargetPath
    $canonTarget = Resolve-CanonicalPath $TargetPath

    if ($normLink -ieq $normTarget) {
        Write-Host "  [OK] Path is already the source repository: $LinkPath" -ForegroundColor Green
        return
    }

    $existingItem = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue
    if ($existingItem) {
        $isReparse = [bool]($existingItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
        if (-not $isReparse -and ((Resolve-CanonicalPath $LinkPath) -ieq $canonTarget)) {
            Write-Host "  [OK] Path is already the source repository: $LinkPath" -ForegroundColor Green
            return
        }
        if ($isReparse -and $existingItem.Target) {
            $existingTarget = if ($existingItem.Target -is [array]) { $existingItem.Target[0] } else { $existingItem.Target }
            if (-not [System.IO.Path]::IsPathRooted($existingTarget)) {
                $existingTarget = Join-Path (Split-Path -Parent $normLink) $existingTarget
            }
            $normExistingTarget = Normalize-PathString $existingTarget
            if ($normExistingTarget -ieq $normTarget -or $normExistingTarget -ieq $canonTarget) {
                Write-Host "  [OK] Link already points to target: $LinkPath -> $TargetPath" -ForegroundColor Green
                return
            }
        }
        if (-not $isReparse -and ($Update -or $DryRun) -and (-not $Overwrite)) {
            $script:SummaryCustomized.Add($LinkPath)
            Write-Host "  [WARN] '$LinkPath' is a static copy rather than a link; re-run with -Update -Force to refresh from '$TargetPath'" -ForegroundColor Yellow
            return
        }
        if (-not $Overwrite) {
            Write-Host "  [SKIP] Link already exists: $LinkPath (use -Force to overwrite)" -ForegroundColor Yellow
            return
        }
        if ($DryRun) {
            $script:SummaryPending.Add($LinkPath)
            Write-Host "  [DRY-RUN: RELINK] Would replace link/directory: $LinkPath -> $TargetPath" -ForegroundColor Cyan
            return
        }
        Write-Host "  [REMOVE] Existing link/directory: $LinkPath" -ForegroundColor DarkGray
        if ($isReparse) {
            $existingItem.Delete()
        } else {
            Remove-Item -LiteralPath $LinkPath -Recurse -Force
        }
    }

    if ($DryRun) {
        $script:SummaryPending.Add($LinkPath)
        Write-Host "  [DRY-RUN: LINK] Would link $LinkPath -> $TargetPath" -ForegroundColor Cyan
        return
    }

    $created = $false
    # 1. Try Junction (native PowerShell)
    try {
        if ((Get-Command New-Item).Parameters.ContainsKey('Target')) {
            New-Item -ItemType Junction -Path $LinkPath -Target $TargetPath -Force -ErrorAction Stop | Out-Null
        } else {
            New-Item -ItemType Junction -Path $LinkPath -Value $TargetPath -Force -ErrorAction Stop | Out-Null
        }
        $created = $true
        Write-Host "  [OK] Created Junction: $LinkPath -> $TargetPath" -ForegroundColor Green
    } catch {}

    # 2. Try cmd /c mklink /J (bypasses PowerShell permission quirks on some Windows configurations)
    if (-not $created) {
        try {
            cmd.exe /c "mklink /J `"$LinkPath`" `"$TargetPath`"" 2>$null | Out-Null
            if (Test-Path $LinkPath) {
                $created = $true
                Write-Host "  [OK] Created Junction via mklink: $LinkPath -> $TargetPath" -ForegroundColor Green
            }
        } catch {}
    }

    # 3. Fallback: Symbolic link (requires SeCreateSymbolicLinkPrivilege or Developer Mode)
    if (-not $created) {
        try {
            if ((Get-Command New-Item).Parameters.ContainsKey('Target')) {
                New-Item -ItemType SymbolicLink -Path $LinkPath -Target $TargetPath -Force -ErrorAction Stop | Out-Null
            } else {
                New-Item -ItemType SymbolicLink -Path $LinkPath -Value $TargetPath -Force -ErrorAction Stop | Out-Null
            }
            $created = $true
            Write-Host "  [OK] Created SymbolicLink: $LinkPath -> $TargetPath" -ForegroundColor Green
        } catch {}
    }

    # 4. Fallback: Copy-Item if symlinks and junctions are restricted in environment/sandbox
    if (-not $created) {
        try {
            Copy-Item -Path $TargetPath -Destination $LinkPath -Recurse -Force -ErrorAction Stop | Out-Null
            $created = $true
            Write-Host "  [OK] Copied directory (fallback): $LinkPath -> $TargetPath" -ForegroundColor Green
        } catch {
            Write-Host "  [WARN] Failed to link or copy ${LinkPath} -> ${TargetPath}: $_" -ForegroundColor Yellow
        }
    }
}

function Write-SetupSummaryAndInstructions {
    param(
        [string]$ScopeMode,
        [string]$ScopeTarget,
        [bool]$HasDoubleInjection,
        [string]$UserInstrPath
    )
    Write-Host "`n---------------------------------------------" -ForegroundColor Cyan
    Write-Host "Installation & Upgrade Summary ($ScopeMode)" -ForegroundColor Cyan
    Write-Host "---------------------------------------------" -ForegroundColor Cyan
    Write-Host "  Up-to-date : $($script:SummaryUpToDate.Count)" -ForegroundColor DarkGray
    Write-Host "  Updated    : $($script:SummaryUpdated.Count)" -ForegroundColor Green
    if ($DryRun) { Write-Host "  Pending    : $($script:SummaryPending.Count)" -ForegroundColor Cyan }
    if ($script:SummaryCustomized.Count -gt 0) {
        Write-Host "  Customized : $($script:SummaryCustomized.Count) (preserved)" -ForegroundColor Yellow
        foreach ($c in $script:SummaryCustomized) {
            Write-Host "    - $c" -ForegroundColor Yellow
        }
        $rerunFlag = if ($ScopeMode -eq 'Global') { "-Global" } else { "-TargetProject `"$ScopeTarget`"" }
        Write-Host "  -> Action: Inspect differences or run with '$rerunFlag -Update -Force' to save .bak backups and overwrite." -ForegroundColor Yellow
    }
    if ($script:SummaryProtected.Count -gt 0) {
        Write-Host "  Protected  : $($script:SummaryProtected.Count) project-owned doc(s) untouched" -ForegroundColor Green
    }
    if ($HasDoubleInjection) {
        Write-Host "  [ACTION] Copilot Double-Injection detected (global + project instructions active)." -ForegroundColor Yellow
        Write-Host "           In Copilot CLI run '/instructions' to disable duplicate rules or verify via 'copilot instruction list'." -ForegroundColor White
    }
    if ($ScopeMode -eq 'Global' -and $setupCopilot -and $UserInstrPath) {
        Write-Host "  [Copilot VS Code] Ensure settings.json references: $($UserInstrPath.Replace('\', '/'))" -ForegroundColor White
    }
    if ($setupAgy) {
        Write-Host "  [AGY] Rules & skills resolve via _agents (project) / ~/.gemini/config (global)." -ForegroundColor White
    }
}

Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "Agent Skills Setup & Integration Helper" -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan

if ($Global) {
    $modeLabel = if ($DryRun) { "Dry-Run" } elseif ($Update) { "Update" } else { "Install" }
    Write-Host "`nConfiguring Global User Mode [$modeLabel] (Home: $effectiveHome, Client: $Client)" -ForegroundColor Yellow
    $globalManifestPath = Join-Path $effectiveHome ".agent-skills-manifest.json"
    $globalManifest = Load-ToolkitManifest $globalManifestPath

    if ($setupAgy) {
        # 1. Antigravity (AGY) User Level via ~/_agents + ~/.gemini/config
        $agyUserDir = Join-Path $effectiveHome "_agents"
        Create-DirectoryLink -LinkPath $agyUserDir -TargetPath $repoRoot -Overwrite $Force

        $geminiConfigDir = Join-Path $effectiveHome ".gemini\config"
        if (-not $DryRun -and -not (Test-Path $geminiConfigDir)) {
            New-Item -ItemType Directory -Path $geminiConfigDir -Force | Out-Null
        }

        $globalSkills = Join-Path $geminiConfigDir "skills"
        $globalRules = Join-Path $geminiConfigDir "rules"
        Create-DirectoryLink -LinkPath $globalSkills -TargetPath (Join-Path $agyUserDir "skills") -Overwrite $Force
        Create-DirectoryLink -LinkPath $globalRules -TargetPath (Join-Path $agyUserDir "rules") -Overwrite $Force

        $agyHookFile = Join-Path $geminiConfigDir "hooks.json"
        if ($WithHooks -or (($Update -or $DryRun) -and (Test-Path -LiteralPath $agyHookFile))) {
            $isWindowsHost = ($env:OS -eq 'Windows_NT') -or ([System.Environment]::OSVersion.Platform -eq 'Win32NT')
            $agyHookCmd = if ($isWindowsHost) {
                $agyGuardPath = (Join-Path $agyUserDir "scripts\hook-pre-tool-guard.ps1").Replace('\', '/')
                "powershell -NoProfile -ExecutionPolicy Bypass -File `"$agyGuardPath`" -Format agy"
            } else {
                $agyGuardShPath = (Join-Path $agyUserDir "scripts/hook-pre-tool-guard.sh").Replace('\', '/')
                "bash `"$agyGuardShPath`" --format agy"
            }
            $agyHookObj = [ordered]@{
                "agent-skills-guard" = [ordered]@{
                    "PreToolUse" = @(
                        [ordered]@{
                            "matcher" = "run_command|edit_file|write_file"
                            "hooks"   = @(
                                [ordered]@{
                                    "type"    = "command"
                                    "command" = $agyHookCmd
                                    "timeout" = 10
                                }
                            )
                        }
                    )
                }
            }
            $nl = [System.Environment]::NewLine
            $agyHookJson = (($agyHookObj | ConvertTo-Json -Depth 6) -replace "`r?`n", $nl) + $nl
            Sync-ManagedFile -DestPath $agyHookFile -Content $agyHookJson -Label "global/.gemini/config/hooks.json" -ManifestMap $globalManifest
        }

        Write-Host "`nAntigravity / Gemini Setup (~/_agents):" -ForegroundColor Cyan
        Write-Host "  - User Root: $agyUserDir" -ForegroundColor White
        Write-Host "  - Auto-Discovery: ~/.gemini/config/skills & ~/.gemini/config/rules -> ~/_agents" -ForegroundColor White
        if ($WithHooks -or (Test-Path -LiteralPath $agyHookFile)) {
            Write-Host "  - PreToolUse Hook: ~/.gemini/config/hooks.json" -ForegroundColor White
        }
        Write-Host "  - Optional Global Rules: Add Control orchestrator defaults to ~/.gemini/GEMINI.md (preserved if already present)" -ForegroundColor Gray
    }

    $userInstructionsFile = ""
    if ($setupCopilot) {
        # 2. GitHub Copilot User Level via ~/.agents + inlined ~/.copilot/instructions/
        $copilotAgentsDir = Join-Path $effectiveHome ".agents"
        Create-DirectoryLink -LinkPath $copilotAgentsDir -TargetPath $repoRoot -Overwrite $Force

        $copilotInstructionsDir = Join-Path $effectiveHome ".copilot\instructions"
        if (-not $DryRun -and -not (Test-Path $copilotInstructionsDir)) {
            New-Item -ItemType Directory -Path $copilotInstructionsDir -Force | Out-Null
        }

        $userInstructionsFile = Join-Path $copilotInstructionsDir "agent-skills.instructions.md"
        $copilotAgentsSlash = $copilotAgentsDir.Replace('\', '/')
        $baseInstructions = Get-Content -LiteralPath $copilotTemplate -Raw -Encoding UTF8
        #Adapt project-relative ./.agents/ and .agents/ paths to also resolve cleanly from user-level ~/.agents/
        $inlinedBody = $baseInstructions.
            Replace('./.agents/scripts/', "$copilotAgentsSlash/scripts/").
            Replace('`.agents/skills/', ('`' + $copilotAgentsSlash + '/skills/')).
            Replace('`.agents/docs/', ('`' + $copilotAgentsSlash + '/docs/'))

        $instructionContent = @"
---
applyTo: "**/*"
description: "Universal Clean Code, Clean Architecture, and Zero-Reload Copilot instructions (.agents)"
---

$inlinedBody
"@

        Sync-ManagedFile -DestPath $userInstructionsFile -Content $instructionContent -Label "global/.copilot/instructions/agent-skills.instructions.md" -ManifestMap $globalManifest

        $srcAgentsDir = Join-Path $repoRoot ".github\agents"
        if (Test-Path -LiteralPath $srcAgentsDir) {
            $copilotAgentsOutDir = Join-Path $effectiveHome ".copilot\agents"
            if (-not $DryRun -and -not (Test-Path $copilotAgentsOutDir)) {
                New-Item -ItemType Directory -Path $copilotAgentsOutDir -Force | Out-Null
            }
            foreach ($agentFile in (Get-ChildItem -LiteralPath $srcAgentsDir -Filter "*.agent.md" -File)) {
                $agentRaw = Get-Content -LiteralPath $agentFile.FullName -Raw -Encoding UTF8
                $agentInlined = $agentRaw.
                    Replace('`.agents/skills/', ('`' + $copilotAgentsSlash + '/skills/')).
                    Replace('`.agents/scripts/', ('`' + $copilotAgentsSlash + '/scripts/')).
                    Replace('`rules/model-tiers.json`', ('`' + $copilotAgentsSlash + '/rules/model-tiers.json`'))
                $destAgent = Join-Path $copilotAgentsOutDir $agentFile.Name
                Sync-ManagedFile -DestPath $destAgent -Content $agentInlined -Label "global/.copilot/agents/$($agentFile.Name)" -ManifestMap $globalManifest
            }
        }

        $copilotHooksDir = Join-Path $effectiveHome ".copilot\hooks"
        $copilotHookFile = Join-Path $copilotHooksDir "agent-skills-guard.json"
        if ($WithHooks -or (($Update -or $DryRun) -and (Test-Path -LiteralPath $copilotHookFile))) {
            $copilotHookObj = [ordered]@{
                "version" = 1
                "hooks"   = [ordered]@{
                    "preToolUse" = @(
                        [ordered]@{
                            "type"       = "command"
                            "bash"       = "bash `"$copilotAgentsSlash/scripts/hook-pre-tool-guard.sh`" --format copilot"
                            "powershell" = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$copilotAgentsSlash/scripts/hook-pre-tool-guard.ps1`" -Format copilot"
                            "timeoutSec" = 10
                        }
                    )
                }
            }
            $nl = [System.Environment]::NewLine
            $copilotHookJson = (($copilotHookObj | ConvertTo-Json -Depth 6) -replace "`r?`n", $nl) + $nl
            Sync-ManagedFile -DestPath $copilotHookFile -Content $copilotHookJson -Label "global/.copilot/hooks/agent-skills-guard.json" -ManifestMap $globalManifest
        }

        Write-Host "`nGitHub Copilot CLI Setup (~/.agents):" -ForegroundColor Cyan
        Write-Host "  - User Root: $copilotAgentsDir" -ForegroundColor White
        Write-Host "  - Instructions (Zero-Reload inlined): ~/.copilot/instructions/agent-skills.instructions.md" -ForegroundColor White
        Write-Host "  - Custom Agents: ~/.copilot/agents/*.agent.md (invoke via '/agent')" -ForegroundColor White
        Write-Host "  - Skills: Auto-discovered from ~/.agents/skills" -ForegroundColor White
        if ($WithHooks -or (Test-Path -LiteralPath $copilotHookFile)) {
            Write-Host "  - PreToolUse Hook: ~/.copilot/hooks/agent-skills-guard.json" -ForegroundColor White
        }
        Write-Host "  - Double-Injection Note: Copilot CLI combines global + project instructions; use '/instructions' to disable duplicates in repos that also define .github/copilot-instructions.md or AGENTS.md." -ForegroundColor Gray
        Write-Host "  - Verification commands: 'copilot instruction list' and 'copilot skill list'" -ForegroundColor White

        Write-Host "`nGitHub Copilot (VS Code User Settings):" -ForegroundColor Cyan
        Write-Host "  Add the following to your VS Code settings.json:" -ForegroundColor White
        Write-Host @"
  "github.copilot.chat.codeGeneration.instructions": [
    {
      "file": "$($userInstructionsFile.Replace('\', '/'))"
    }
  ]
"@ -ForegroundColor Gray
    }

    Save-ToolkitManifest -ManifestPath $globalManifestPath -Map $globalManifest
    Write-SetupSummaryAndInstructions -ScopeMode "Global" -ScopeTarget $effectiveHome -HasDoubleInjection $false -UserInstrPath $userInstructionsFile

} else {
    if (-not $TargetProject) {
        $TargetProject = (Get-Location).Path
    }

    if (-not (Test-Path -LiteralPath $TargetProject)) {
        Write-Error "Target project directory does not exist: $TargetProject"
        return
    }

    $targetFullPath = Normalize-PathString ((Resolve-Path -LiteralPath $TargetProject).Path)
    if (Test-SameOrSubPath -CandidatePath $targetFullPath -BasePath $repoRoot) {
        Write-Error "Target project '$targetFullPath' points to (or inside) the agent-skills repository itself ('$repoRoot'). Specify the host project directory with -TargetProject (e.g. '..'), or use -Global to install globally."
        return
    }
    $projModeLabel = if ($DryRun) { "Dry-Run" } elseif ($Update) { "Update" } else { "Install" }
    Write-Host "`nIntegrating into Project [$projModeLabel]: $targetFullPath (Client: $Client, Links: $FolderType)" -ForegroundColor Yellow

    $projKeyHash = (Get-StringSha256 ($targetFullPath.ToLowerInvariant())).Substring(0, 16)
    $projManifestPath = Join-Path $effectiveHome ".agent-skills-manifests\$projKeyHash.json"
    $projManifest = Load-ToolkitManifest $projManifestPath

    # 1. Create _agents (AGY) and/or .agents (Copilot) directory links
    $folderNames = @()
    if ($FolderType -eq '_agents' -or $FolderType -eq 'both') { $folderNames += '_agents' }
    if ($FolderType -eq '.agents' -or $FolderType -eq 'both') { $folderNames += '.agents' }

    foreach ($name in $folderNames) {
        $linkPath = Join-Path $targetFullPath $name
        Create-DirectoryLink -LinkPath $linkPath -TargetPath $repoRoot -Overwrite $Force
    }

    $hasGlobalCopilotInstr = $false
    # 2. Setup .github/copilot-instructions.md, path-specific .github/instructions/, and optional hooks
    if ($setupCopilot) {
        $globalCopilotInstr = Join-Path $effectiveHome ".copilot\instructions\agent-skills.instructions.md"
        try { $hasGlobalCopilotInstr = Test-Path -LiteralPath $globalCopilotInstr -ErrorAction SilentlyContinue } catch { $hasGlobalCopilotInstr = $false }
        if ($hasGlobalCopilotInstr) {
            Write-Host "  [WARN] Double-Injection Notice: Global Copilot instructions also exist at '$globalCopilotInstr'. Copilot CLI combines global + project instructions (and AGENTS.md); toggle duplicates with '/instructions' if needed." -ForegroundColor Yellow
        }

        $githubDir = Join-Path $targetFullPath ".github"
        $destCopilot = Join-Path $githubDir "copilot-instructions.md"
        $copilotBody = Get-Content -LiteralPath $copilotTemplate -Raw -Encoding UTF8
        Sync-ManagedFile -DestPath $destCopilot -Content $copilotBody -Label ".github/copilot-instructions.md" -ManifestMap $projManifest

        $srcInstrDir = Join-Path $repoRoot ".github\instructions"
        if (Test-Path -LiteralPath $srcInstrDir) {
            $destInstrDir = Join-Path $githubDir "instructions"
            foreach ($instrFile in (Get-ChildItem -LiteralPath $srcInstrDir -Filter "*.instructions.md" -File)) {
                $destFile = Join-Path $destInstrDir $instrFile.Name
                $instrBody = Get-Content -LiteralPath $instrFile.FullName -Raw -Encoding UTF8
                Sync-ManagedFile -DestPath $destFile -Content $instrBody -Label ".github/instructions/$($instrFile.Name)" -ManifestMap $projManifest
            }
        }

        $srcAgentsDir = Join-Path $repoRoot ".github\agents"
        if (Test-Path -LiteralPath $srcAgentsDir) {
            $destAgentsDir = Join-Path $githubDir "agents"
            foreach ($agentFile in (Get-ChildItem -LiteralPath $srcAgentsDir -Filter "*.agent.md" -File)) {
                $destAgent = Join-Path $destAgentsDir $agentFile.Name
                $agentBody = Get-Content -LiteralPath $agentFile.FullName -Raw -Encoding UTF8
                Sync-ManagedFile -DestPath $destAgent -Content $agentBody -Label ".github/agents/$($agentFile.Name)" -ManifestMap $projManifest
            }
        }

        $destHooksDir = Join-Path $githubDir "hooks"
        $destHook = Join-Path $destHooksDir "agent-skills-guard.json"
        $srcCopilotHook = Join-Path $repoRoot "hooks\copilot-guard.json"
        if (($WithHooks -or (($Update -or $DryRun) -and (Test-Path -LiteralPath $destHook))) -and (Test-Path -LiteralPath $srcCopilotHook)) {
            $hookBody = Get-Content -LiteralPath $srcCopilotHook -Raw -Encoding UTF8
            Sync-ManagedFile -DestPath $destHook -Content $hookBody -Label ".github/hooks/agent-skills-guard.json" -ManifestMap $projManifest
        }
    }

    $destAgyHook = Join-Path $targetFullPath ".agent\hooks.json"
    if ($setupAgy -and ($WithHooks -or (($Update -or $DryRun) -and (Test-Path -LiteralPath $destAgyHook)))) {
        $isWindowsHost = ($env:OS -eq 'Windows_NT') -or ([System.Environment]::OSVersion.Platform -eq 'Win32NT')
        $srcAgyHook = Join-Path $repoRoot "hooks\agy-guard.json"
        $agyHookContent = if ($isWindowsHost -and (Test-Path -LiteralPath $srcAgyHook)) {
            Get-Content -LiteralPath $srcAgyHook -Raw -Encoding UTF8
        } else {
            $agyProjHookObj = [ordered]@{
                "agent-skills-guard" = [ordered]@{
                    "PreToolUse" = @(
                        [ordered]@{
                            "matcher" = "run_command|edit_file|write_file"
                            "hooks"   = @(
                                [ordered]@{
                                    "type"    = "command"
                                    "command" = "bash ../_agents/scripts/hook-pre-tool-guard.sh --format agy"
                                    "timeout" = 10
                                }
                            )
                        }
                    )
                }
            }
            $nl = [System.Environment]::NewLine
            (($agyProjHookObj | ConvertTo-Json -Depth 6) -replace "`r?`n", $nl) + $nl
        }
        Sync-ManagedFile -DestPath $destAgyHook -Content $agyHookContent -Label ".agent/hooks.json" -ManifestMap $projManifest
    }

    # 3. Optional: Bootstrap Living Modular Documentation (-InitDocs, never overwritten in -Update mode)
    if ($InitDocs) {
        Write-Host "`nBootstrapping Living Modular Documentation in Target Project..." -ForegroundColor Yellow
        $projectName = Split-Path -Leaf $targetFullPath
        $dateStr = (Get-Date).ToString("yyyy-MM-dd")
        $detectedStacks = "Auto-detected"
        $detectScript = Join-Path $PSScriptRoot "detect-tech-stack.ps1"
        if (Test-Path $detectScript) {
            try {
                $stackInfo = & $detectScript -ProjectRoot $targetFullPath -JsonOutput | ConvertFrom-Json
                if ($stackInfo.stack -and $stackInfo.stack -ne "unknown") {
                    $detectedStacks = "$($stackInfo.stack) ($($stackInfo.language))"
                }
            } catch { }
        }

        foreach ($subDir in @("docs\features", "docs\concepts\drafts", "docs\concepts\archive", "docs\architecture\modules")) {
            $fullSubDir = Join-Path $targetFullPath $subDir
            if (-not $DryRun -and -not (Test-Path $fullSubDir)) {
                New-Item -ItemType Directory -Path $fullSubDir -Force | Out-Null
                Write-Host "  [OK] Created directory: $subDir" -ForegroundColor Green
            }
        }

        $archFile = Join-Path $targetFullPath "ARCHITECTURE.md"
        if ((Test-Path $archFile) -and ($Update -or -not $Force)) {
            if ($Update) { $script:SummaryProtected.Add("ARCHITECTURE.md") }
            Write-Host "  [PROTECTED] ARCHITECTURE.md already exists (project-owned doc preserved)" -ForegroundColor Yellow
        } elseif (-not $DryRun) {
            $archContent = @"
# System Architecture Baseline: $projectName

> **Status**: APPROVED  
> **Last Synchronized**: $dateStr  
> **Detected Tech Stack**: $detectedStacks  

## 1. Clean Architecture & Layer Boundaries

Dependencies point strictly inward:
- **Domain Layer**: Entities, Value Objects, Domain Invariants (zero external framework dependencies).
- **Application Layer**: Use Cases, Service Contracts, DTOs, Port Interfaces.
- **Adapters / Presentation Layer**: Controllers, ViewModels, Presenters, Persistence Mappers.
- **Infrastructure / Drivers Layer**: UI Frameworks, Database Providers, External APIs, CLI/OS Drivers.

## 2. Modular Specifications
- Living Feature Specifications: [docs/ROADMAP.md](docs/ROADMAP.md)
- Module Architecture Specs: ``docs/architecture/modules/``
"@
            $nl = [System.Environment]::NewLine
            [System.IO.File]::WriteAllText($archFile, ($archContent -replace "`r?`n", $nl), (New-Object System.Text.UTF8Encoding($false)))
            Write-Host "  [OK] Scaffolded ARCHITECTURE.md (Stack: $detectedStacks)" -ForegroundColor Green
        } else {
            Write-Host "  [DRY-RUN: CREATE] ARCHITECTURE.md" -ForegroundColor Cyan
        }

        $roadmapFile = Join-Path $targetFullPath "docs\ROADMAP.md"
        if ((Test-Path $roadmapFile) -and ($Update -or -not $Force)) {
            if ($Update) { $script:SummaryProtected.Add("docs/ROADMAP.md") }
            Write-Host "  [PROTECTED] docs/ROADMAP.md already exists (project-owned doc preserved)" -ForegroundColor Yellow
        } elseif (-not $DryRun) {
            $roadmapContent = @"
# Project Roadmap & Living Feature Index (``docs/ROADMAP.md``)

> **System Baseline**: $projectName  
> **Architecture Specification**: [ARCHITECTURE.md](../ARCHITECTURE.md)  

---

## 1. Feature Registry & Lifecycle Tracker

| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
"@
            $nl = [System.Environment]::NewLine
            [System.IO.File]::WriteAllText($roadmapFile, ($roadmapContent -replace "`r?`n", $nl), (New-Object System.Text.UTF8Encoding($false)))
            Write-Host "  [OK] Scaffolded docs/ROADMAP.md" -ForegroundColor Green
        } else {
            Write-Host "  [DRY-RUN: CREATE] docs/ROADMAP.md" -ForegroundColor Cyan
        }
    }

    Save-ToolkitManifest -ManifestPath $projManifestPath -Map $projManifest

    Write-Host "`nProject Integration Complete!" -ForegroundColor Green
    if ($FolderType -eq '_agents' -or $FolderType -eq 'both') {
        Write-Host "  - Antigravity (AGY): Discovers skills via _agents/skills and rules via _agents/rules" -ForegroundColor White
    }
    if ($FolderType -eq '.agents' -or $FolderType -eq 'both') {
        Write-Host "  - GitHub Copilot: Discovers skills via .agents/skills and instructions via .github/copilot-instructions.md" -ForegroundColor White
    }
    Write-SetupSummaryAndInstructions -ScopeMode "Project" -ScopeTarget $targetFullPath -HasDoubleInjection ($hasGlobalCopilotInstr -or (Test-Path -LiteralPath (Join-Path $targetFullPath "AGENTS.md"))) -UserInstrPath ""
}
