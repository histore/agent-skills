<#
.SYNOPSIS
    Lints documentation integrity, validates internal relative links, and checks architecture parity.
.DESCRIPTION
    Scans repository markdown files for broken relative links and anchors.
    Optionally audits architecture modular parity to ensure src/ modules have corresponding
    docs/architecture/modules/*.md specifications with zero LLM tokens.
.PARAMETER RepoRoot
    Optional root path of the repository. Defaults to current directory.
.PARAMETER CheckParity
    Switch to verify that src/ subdirectories have corresponding architecture module docs.
.PARAMETER JsonOutput
    Switch to output results as raw JSON.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/lint-docs.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/lint-docs.ps1 -CheckParity
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$RepoRoot,

    [Parameter(Mandatory = $false)]
    [switch]$CheckParity,

    [Parameter(Mandatory = $false)]
    [switch]$JsonOutput
)

$ErrorActionPreference = 'SilentlyContinue'

if (-not $RepoRoot) {
    $RepoRoot = (Get-Location).Path
}
$RepoRoot = (Resolve-Path $RepoRoot).Path.TrimEnd('\', '/')

$mdFiles = @(Get-ChildItem -Path $RepoRoot -Recurse -File -Filter "*.md" | Where-Object {
    $rel = $_.FullName.Substring($RepoRoot.Length)
    $rel -notmatch '[\\/](\.git|_agents|\.agents|node_modules|target|bin|obj|\.venv)([\\/]|$)'
})

$brokenLinks = [System.Collections.Generic.List[PSCustomObject]]::new()
$absoluteViolations = [System.Collections.Generic.List[PSCustomObject]]::new()
$totalLinksChecked = 0

# Match markdown links: [text](path)
$linkRegex = '\[([^\]]+)\]\(([^)]+)\)'

foreach ($file in $mdFiles) {
    $fileDir = $file.DirectoryName
    $relSource = $file.FullName.Replace($RepoRoot + "\", "").Replace($RepoRoot + "/", "")
    $lines = @(Get-Content -Path $file.FullName -Encoding UTF8)

    $inCodeBlock = $false
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        if ($line -match '^\s*(```|~~~)') {
            $inCodeBlock = -not $inCodeBlock
            continue
        }
        if ($inCodeBlock) {
            continue
        }

        # Strip inline code spans (`...`) to avoid matching code constructs like [type](var)
        $cleanLine = [regex]::Replace($line, '`[^`]+`', '')
        $matches = [regex]::Matches($cleanLine, $linkRegex)
        foreach ($m in $matches) {
            $rawTarget = $m.Groups[2].Value.Trim()

            # Skip external web URLs, mailto, or self-anchors
            if ($rawTarget -match '^(https?://|mailto:|#)') {
                continue
            }

            # Enforce Relative Paths Invariant: Flag forbidden absolute paths (e.g. C:\..., /abs/..., file://...)
            if ($rawTarget -match '^file://' -or $rawTarget -match '^[A-Za-z]:[\\/]' -or ($rawTarget.StartsWith('/') -and -not $rawTarget.StartsWith('//'))) {
                $absoluteViolations.Add([PSCustomObject]@{
                    SourceFile = $relSource
                    Line = $i + 1
                    Target = $rawTarget
                })
                continue
            }

            # Strip anchor if present
            $targetPathOnly = ($rawTarget -split '#')[0]
            if ([string]::IsNullOrWhiteSpace($targetPathOnly)) { continue }

            # Strip query params if present
            $targetPathOnly = ($targetPathOnly -split '\?')[0]

            $totalLinksChecked++

            # Resolve relative to current markdown file
            $resolvedPath = [System.IO.Path]::GetFullPath((Join-Path $fileDir $targetPathOnly))
            if (-not (Test-Path $resolvedPath)) {
                $brokenLinks.Add([PSCustomObject]@{
                    SourceFile = $relSource
                    Line = $i + 1
                    Target = $rawTarget
                    Resolved = $resolvedPath
                })
            }
        }
    }
}

# Optional Architecture & Roadmap Parity check
$parityMismatches = [System.Collections.Generic.List[string]]::new()
$roadmapMissing = $false
$unregisteredFeatures = [System.Collections.Generic.List[string]]::new()
if ($CheckParity) {
    $srcDir = Join-Path $RepoRoot "src"
    $archModDir = Join-Path $RepoRoot "docs\architecture\modules"
    if ((Test-Path $srcDir) -and (Test-Path $archModDir)) {
        $srcModules = Get-ChildItem -Path $srcDir -Directory | Select-Object -ExpandProperty Name
        foreach ($mod in $srcModules) {
            $expectedSpec = Join-Path $archModDir "$mod.md"
            if (-not (Test-Path $expectedSpec)) {
                $parityMismatches.Add("Module 'src/$mod' missing spec in docs/architecture/modules/$mod.md")
            }
        }
    }

    # Deterministic Roadmap & Feature Registry parity check (no code-to-feature heuristics)
    $featuresDir = Join-Path $RepoRoot "docs\features"
    $roadmapFile = Join-Path $RepoRoot "docs\ROADMAP.md"
    if (Test-Path $featuresDir) {
        $featFiles = @(Get-ChildItem -Path $featuresDir -File -Filter "FEAT-*.md" | Sort-Object Name)
        if ($featFiles.Count -gt 0) {
            if (-not (Test-Path $roadmapFile)) {
                $roadmapMissing = $true
                $parityMismatches.Add("Missing docs/ROADMAP.md while $($featFiles.Count) feature spec(s) exist in docs/features/")
                foreach ($ff in $featFiles) {
                    $unregisteredFeatures.Add("docs/features/$($ff.Name)")
                }
            } else {
                $roadmapText = Get-Content -Path $roadmapFile -Raw -Encoding UTF8
                foreach ($ff in $featFiles) {
                    if ($roadmapText -notmatch [regex]::Escape($ff.Name)) {
                        $unregisteredFeatures.Add("docs/features/$($ff.Name)")
                        $parityMismatches.Add("Feature spec 'docs/features/$($ff.Name)' is not registered in docs/ROADMAP.md")
                    }
                }
            }
        }
    }
}

$isPass = ($brokenLinks.Count -eq 0 -and $absoluteViolations.Count -eq 0 -and $parityMismatches.Count -eq 0)

$result = [ordered]@{
    status                     = if ($isPass) { "pass" } else { "fail" }
    scanned_markdowns          = $mdFiles.Count
    links_checked              = $totalLinksChecked
    broken_links_count         = $brokenLinks.Count
    broken_links               = $brokenLinks.ToArray()
    absolute_violations_count  = $absoluteViolations.Count
    absolute_violations        = $absoluteViolations.ToArray()
    roadmap_missing            = $roadmapMissing
    unregistered_features      = $unregisteredFeatures.ToArray()
    parity_mismatches          = $parityMismatches.ToArray()
}

if ($JsonOutput) {
    $result | ConvertTo-Json -Depth 5 -Compress
} else {
    Write-Host "=============================================" -ForegroundColor Cyan
    Write-Host "Deterministic Documentation & Link Integrity Linter" -ForegroundColor Cyan
    Write-Host "Markdown Files: $($mdFiles.Count) | Links Checked: $totalLinksChecked" -ForegroundColor DarkGray
    Write-Host "=============================================" -ForegroundColor Cyan
    if ($isPass) {
        Write-Host "Documentation Status: PASS (0 broken relative links, 0 absolute path violations)" -ForegroundColor Green
    } else {
        Write-Host "Documentation Status: FAIL ($($brokenLinks.Count) broken links, $($absoluteViolations.Count) absolute violations, $($parityMismatches.Count) parity gaps)" -ForegroundColor Red
        foreach ($av in $absoluteViolations) {
            Write-Host "  [Absolute Path Violation] $($av.SourceFile):$($av.Line) -> $($av.Target) (must use relative path)" -ForegroundColor Red
        }
        foreach ($bl in $brokenLinks) {
            Write-Host "  [Broken Link] $($bl.SourceFile):$($bl.Line) -> $($bl.Target)" -ForegroundColor Yellow
        }
        foreach ($pm in $parityMismatches) {
            Write-Host "  [Parity Gap] $pm" -ForegroundColor Yellow
        }
    }
    Write-Host "=============================================" -ForegroundColor Cyan
}

if (-not $isPass) {
    exit 1
}
