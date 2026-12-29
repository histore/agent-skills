<#
.SYNOPSIS
    Inspects, queries, and scaffolds modular living feature specifications with zero token overhead.
.DESCRIPTION
    Implements the Lazy-Loading & Living Modular Documentation protocol:
    - Lists registered features, phases, and lifecycle statuses across docs/features/*.md and docs/ROADMAP.md.
    - Filters features strictly by Phase or ID so AI agents avoid reading/parsing the entire corpus.
    - Scaffolds new isolated feature specs from template and updates the roadmap index with zero LLM tokens.
    - Performs hash-based drift checks (.spec-state.json) to detect modified specifications deterministically.
.PARAMETER RepoRoot
    Root repository path. Defaults to current directory.
.PARAMETER List
    Lists all discovered feature specifications.
.PARAMETER Phase
    Filters feature specifications for a specific phase (e.g. 1, 2, "Foundation").
.PARAMETER Id
    Looks up a specific feature specification by its ID (e.g. FEAT-AUTH-001).
.PARAMETER New
    Scaffolds a new feature specification from template.
.PARAMETER Title
    Title of the feature when creating with -New.
.PARAMETER Scope
    Domain/module scope identifier (e.g. AUTH, CORE, UI, API).
.PARAMETER TargetRelease
    Target release version (e.g. v0.1.0).
.PARAMETER CheckDrift
    Calculates SHA-256 hashes of feature specs to detect changes without parsing.
.PARAMETER UpdateState
    When used with -CheckDrift, persists current hashes to docs/.spec-state.json.
.PARAMETER ConceptId
    Concept identifier (e.g. CONCEPT-GOV-004) used with -NewConcept, -CheckConceptReadiness, or -New.
.PARAMETER CheckConceptReadiness
    Validates that a concept draft passes the 7-dimension Pre-Distillation Readiness Gate before distillation.
.PARAMETER ValidateFeature
    Validates that a distilled FEAT-*.md specification (specified via -Id, or all features if omitted) is complete, free of open questions/placeholders, and has valid links and references.
.PARAMETER JsonOutput
    Outputs results formatted as JSON.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/inspect-feature-specs.ps1 -List
.EXAMPLE
    pwsh -NoProfile -File ./scripts/inspect-feature-specs.ps1 -Phase 1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/inspect-feature-specs.ps1 -New -Id "FEAT-AUTH-002" -Title "OAuth2 Login" -Phase 1 -Scope "AUTH"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$RepoRoot,

    [Parameter(Mandatory = $false)]
    [switch]$List,

    [Parameter(Mandatory = $false)]
    [string]$Phase,

    [Parameter(Mandatory = $false)]
    [string]$Id,

    [Parameter(Mandatory = $false)]
    [switch]$New,

    [Parameter(Mandatory = $false)]
    [string]$Title,

    [Parameter(Mandatory = $false)]
    [string]$Scope = "CORE",

    [Parameter(Mandatory = $false)]
    [string]$TargetRelease = "v0.1.0",

    [Parameter(Mandatory = $false)]
    [switch]$CheckDrift,

    [Parameter(Mandatory = $false)]
    [switch]$UpdateState,

    [Parameter(Mandatory = $false)]
    [switch]$NewConcept,

    [Parameter(Mandatory = $false)]
    [string]$ConceptId,

    [Parameter(Mandatory = $false)]
    [string]$ArchiveConcept,

    [Parameter(Mandatory = $false)]
    [switch]$CheckConceptReadiness,

    [Parameter(Mandatory = $false)]
    [switch]$ValidateFeature,

    [Parameter(Mandatory = $false)]
    [switch]$JsonOutput
)

$ErrorActionPreference = 'SilentlyContinue'

if (-not $RepoRoot) {
    $RepoRoot = (Get-Location).Path
}

$featuresDir = Join-Path $RepoRoot "docs\features"
$roadmapFile = Join-Path $RepoRoot "docs\ROADMAP.md"
$stateFile = Join-Path $RepoRoot "docs\.spec-state.json"
$conceptsDirName = if ((Test-Path (Join-Path $RepoRoot "docs\concept")) -and -not (Test-Path (Join-Path $RepoRoot "docs\concepts"))) { "concept" } else { "concepts" }
$conceptsDir = Join-Path $RepoRoot "docs\$conceptsDirName"
$conceptsDraftDir = Join-Path $conceptsDir "drafts"
$conceptsArchiveDir = Join-Path $conceptsDir "archive"

# Resolve feature template
$templatePaths = @(
    (Join-Path $RepoRoot "docs\templates\FEATURE_SPEC_TEMPLATE.md"),
    (Join-Path $RepoRoot "_agents\docs\templates\FEATURE_SPEC_TEMPLATE.md"),
    (Join-Path $RepoRoot ".agents\docs\templates\FEATURE_SPEC_TEMPLATE.md")
)
$resolvedTemplate = $templatePaths | Where-Object { Test-Path $_ } | Select-Object -First 1

# Resolve concept template
$conceptTemplatePaths = @(
    (Join-Path $RepoRoot "docs\templates\CONCEPT_TEMPLATE.md"),
    (Join-Path $RepoRoot "_agents\docs\templates\CONCEPT_TEMPLATE.md"),
    (Join-Path $RepoRoot ".agents\docs\templates\CONCEPT_TEMPLATE.md")
)
$resolvedConceptTemplate = $conceptTemplatePaths | Where-Object { Test-Path $_ } | Select-Object -First 1

# Helper to parse YAML-like frontmatter or header
function Get-FeatureMetadata {
    param([string]$FilePath)

    $content = Get-Content -Path $FilePath -Raw -Encoding UTF8
    $relPath = $FilePath.Replace($RepoRoot + "\", "").Replace($RepoRoot + "/", "").Replace("\", "/")

    $featId = [regex]::Match($content, '(?m)^\s*id:\s*["'']?([A-Za-z0-9_\-]+)["'']?').Groups[1].Value
    if (-not $featId) {
        $featId = [regex]::Match($content, '(?m)^\s*#{1,3}\s+.*?(FEAT-[A-Za-z0-9_\-]+|REQ-[A-Za-z0-9_\-]+)').Groups[1].Value
    }
    if (-not $featId) {
        $featId = [System.IO.Path]::GetFileNameWithoutExtension($FilePath)
    }

    $featTitle = [regex]::Match($content, '(?m)^\s*title:\s*["'']?(.*?)["'']?\s*$').Groups[1].Value
    if (-not $featTitle) {
        $firstHeading = [regex]::Match($content, '(?m)^\s*#\s+(?:Feature Specification:\s*)?(?:`?[^`\r\n]+`?\s*)?(.*)$').Groups[1].Value
        $featTitle = if ($firstHeading) { $firstHeading.Trim() } else { [System.IO.Path]::GetFileNameWithoutExtension($FilePath) }
    }

    $featPhase = [regex]::Match($content, '(?m)^\s*phase:\s*["'']?(.*?)["'']?\s*$').Groups[1].Value
    if (-not $featPhase) {
        $featPhase = [regex]::Match($content, '(?m)\*\*Phase\*\*:\s*`?([0-9A-Za-z_-]+)`?').Groups[1].Value
        if (-not $featPhase) { $featPhase = "1" }
    }

    $featStatus = [regex]::Match($content, '(?m)^\s*status:\s*["'']?([A-Za-z_]+)["'']?').Groups[1].Value
    if (-not $featStatus) {
        $featStatus = [regex]::Match($content, '(?m)\*\*Status\*\*:\s*`?([A-Z_]+)`?').Groups[1].Value
        if (-not $featStatus) { $featStatus = "PROPOSED" }
    }

    $featScope = [regex]::Match($content, '(?m)^\s*scope:\s*["'']?([A-Za-z0-9_]+)["'']?').Groups[1].Value
    if (-not $featScope) { $featScope = "CORE" }

    $featRelease = [regex]::Match($content, '(?m)^\s*target_release:\s*["'']?(.*?)["'']?\s*$').Groups[1].Value
    if (-not $featRelease) { $featRelease = "v0.1.0" }

    return [PSCustomObject]@{
        Id = $featId.Trim()
        Title = $featTitle.Trim()
        Phase = $featPhase.Trim()
        Status = $featStatus.Trim()
        Scope = $featScope.Trim()
        TargetRelease = $featRelease.Trim()
        FilePath = $relPath
        FullPath = $FilePath
    }
}

function Get-LinePlaceholderCount {
    param(
        [string]$Line,
        [bool]$InYamlFence = $false
    )

    $count = 0
    if ($InYamlFence) {
        if ($Line -match '\b(?:TBD|TODO|FIXME|TBA)\b' -or $Line -match '\b(?:FEAT|CONCEPT)-[A-Z0-9]+-XXX\b' -or $Line -match '<[A-Za-z][^<>=\r\n]{0,60}>') {
            $count++
        }
        return $count
    }

    # Strip inline code spans (`...`) so documented placeholder examples inside backticks are ignored
    $cleanLine = [regex]::Replace($Line, '`[^`]*`', '')
    $count += [regex]::Matches($cleanLine, '\b(?:TBD|TODO|FIXME|TBA|WIP)\b', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase).Count
    $count += [regex]::Matches($cleanLine, '\b(?:OPEN|TO\s+CLARIFY)\b').Count
    $count += [regex]::Matches($cleanLine, '\b(?:FEAT|CONCEPT)-[A-Z0-9]+-XXX\b').Count

    $allowedHtmlTags = @('br', 'hr', 'p', 'b', 'i', 'u', 'em', 'strong', 'code', 'pre', 'ul', 'ol', 'li', 'details', 'summary', 'sup', 'sub', 'kbd', 'a', 'img', 'div', 'span', 'table', 'tr', 'td', 'th', 'h1', 'h2', 'h3', 'h4', 'blockquote')
    $angleMatches = [regex]::Matches($cleanLine, '(?<![\w])<(?![\s=!/])([A-Za-z][^<>=\r\n]{0,60})(?<!\s)>')
    foreach ($am in $angleMatches) {
        $inner = $am.Groups[1].Value.Trim()
        if ($inner -match '^(https?://|mailto:)') { continue }
        $tagWord = ($inner -split '\s+')[0].ToLowerInvariant()
        if ($allowedHtmlTags -contains $tagWord) { continue }
        $count++
    }
    return $count
}

function Test-MarkdownFileLinks {
    param([string]$FilePath)

    $fileDir = Split-Path -Parent $FilePath
    $broken = [System.Collections.Generic.List[string]]::new()
    $absolute = [System.Collections.Generic.List[string]]::new()
    $lines = @(Get-Content -Path $FilePath -Encoding UTF8)
    $inCode = $false

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = [string]$lines[$i]
        if ($line -match '^\s*(```|~~~)') {
            $inCode = -not $inCode
            continue
        }
        if ($inCode) { continue }

        $cleanLine = [regex]::Replace($line, '`[^`]*`', '')
        $linkMatches = [regex]::Matches($cleanLine, '\[([^\]]+)\]\(([^)]+)\)')
        foreach ($m in $linkMatches) {
            $rawTarget = $m.Groups[2].Value.Trim()
            if ($rawTarget -match '^(https?://|mailto:|#)') { continue }
            if ($rawTarget -match '^file://' -or $rawTarget -match '^[A-Za-z]:[\\/]' -or ($rawTarget.StartsWith('/') -and -not $rawTarget.StartsWith('//'))) {
                $absolute.Add("Line $($i + 1): $rawTarget")
                continue
            }
            $targetPathOnly = ($rawTarget -split '#')[0]
            $targetPathOnly = ($targetPathOnly -split '\?')[0]
            if ([string]::IsNullOrWhiteSpace($targetPathOnly)) { continue }
            try {
                $resolvedPath = [System.IO.Path]::GetFullPath((Join-Path $fileDir $targetPathOnly))
                if (-not (Test-Path -LiteralPath $resolvedPath)) {
                    $broken.Add("Line $($i + 1): $rawTarget")
                }
            } catch {
                $broken.Add("Line $($i + 1): $rawTarget")
            }
        }
    }

    return [PSCustomObject]@{
        broken = @($broken.ToArray())
        absolute = @($absolute.ToArray())
    }
}

function Test-ConceptReadiness {
    param([string]$TargetConceptId)

    $cidClean = if ($TargetConceptId) { $TargetConceptId.Trim() } else { "" }
    if (-not $cidClean -or -not (Test-Path $conceptsDraftDir)) {
        return [PSCustomObject]@{
            status = "not_found"
            concept_id = $cidClean
            file = ""
            open_questions_count = 0
            unchecked_readiness_count = 0
            placeholder_count = 0
            broken_links_count = 0
            absolute_violations_count = 0
            issues = @("Concept draft '$cidClean' not found in docs/$conceptsDirName/drafts")
        }
    }

    $allDrafts = @(Get-ChildItem -Path $conceptsDraftDir -Filter "*.md" -File | Sort-Object Name)
    $matchedFile = $allDrafts | Where-Object {
        (Get-Content -Path $_.FullName -Raw -Encoding UTF8) -match "(?m)^\s*id:\s*[`"']?$([regex]::Escape($cidClean))[`"']?\s*$"
    } | Select-Object -First 1
    if (-not $matchedFile) {
        $matchedFile = $allDrafts | Where-Object { $_.Name -like "*$cidClean*" } | Select-Object -First 1
    }

    if (-not $matchedFile) {
        return [PSCustomObject]@{
            status = "not_found"
            concept_id = $cidClean
            file = ""
            open_questions_count = 0
            unchecked_readiness_count = 0
            placeholder_count = 0
            broken_links_count = 0
            absolute_violations_count = 0
            issues = @("Concept draft '$cidClean' not found in docs/$conceptsDirName/drafts")
        }
    }

    $relConceptPath = "docs/$conceptsDirName/drafts/$($matchedFile.Name)"
    $rawContent = Get-Content -Path $matchedFile.FullName -Raw -Encoding UTF8
    $lines = @($rawContent -split "`r?`n")

    $conceptStatus = [regex]::Match($rawContent, '(?m)^\s*status:\s*["'']?([A-Za-z_]+)["'']?').Groups[1].Value.ToUpperInvariant()

    $hasNonGoals = $false
    $hasReadinessChecklist = $false
    $totalReadinessBoxes = 0
    $openQuestionsCount = 0
    $uncheckedReadinessCount = 0
    $placeholderCount = 0

    $inCodeBlock = $false
    $isYamlFence = $false
    $inReadiness = $false
    $inOpenQuestions = $false

    foreach ($rawLine in $lines) {
        $line = [string]$rawLine
        if ($line -match '^\s*(```|~~~)(.*)$') {
            if (-not $inCodeBlock) {
                $inCodeBlock = $true
                $isYamlFence = ($matches[2].Trim() -match '^ya?ml$')
            } else {
                $inCodeBlock = $false
                $isYamlFence = $false
            }
            continue
        }

        if ($inCodeBlock) {
            if ($isYamlFence) {
                $placeholderCount += (Get-LinePlaceholderCount -Line $line -InYamlFence $true)
            }
            continue
        }

        if ($line -match '^\s*---\s*$') {
            $inReadiness = $false
            $inOpenQuestions = $false
            continue
        }

        if ($line -match '(?i)^\s*(?:#{1,4}\s+.*(?:Non-Goals|Out of Scope)|[-*]\s+\*\*Non-Goals)') {
            $hasNonGoals = $true
        }
        if ($line -match '(?i)^\s*#{1,4}\s+.*Pre-Distillation Readiness Checklist') {
            $hasReadinessChecklist = $true
            $inReadiness = $true
            $inOpenQuestions = $false
            continue
        }
        if ($line -match '(?i)^\s*#{1,4}\s+.*(?:Deferred|Safe Defaults|Low-Priority|Non-Blocking)') {
            $inOpenQuestions = $false
            $inReadiness = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Open Questions|Open Points|Unresolved|Clarifications)') {
            $inOpenQuestions = $true
            $inReadiness = $false
        } elseif ($line -match '^\s*#{1,2}\s+') {
            $inReadiness = $false
            $inOpenQuestions = $false
        }

        if ($inReadiness) {
            if ($line -match '^\s*[-*]\s+\[\s\]') {
                $uncheckedReadinessCount++
                $totalReadinessBoxes++
            } elseif ($line -match '^\s*[-*]\s+\[[xX]\]') {
                $totalReadinessBoxes++
            }
        } elseif ($line -match '^\s*[-*]\s+\[\s\]\s+\*{0,2}Q-\d+' -or ($inOpenQuestions -and $line -match '^\s*[-*]\s+\[\s\]') -or $line -match '^\s*[-*]\s+\*{0,2}Q-\d+\*{0,2}\s*:.*\b(?:OPEN|TBD|TO\s+CLARIFY)\b') {
            $openQuestionsCount++
        }

        $placeholderCount += (Get-LinePlaceholderCount -Line $line -InYamlFence $false)
    }

    $linkReport = Test-MarkdownFileLinks -FilePath $matchedFile.FullName
    $brokenLinksCount = $linkReport.broken.Count
    $absViolationsCount = $linkReport.absolute.Count

    $issues = [System.Collections.Generic.List[string]]::new()
    if ($conceptStatus -eq "ARCHIVED") {
        $issues.Add("Concept '$cidClean' has status ARCHIVED and cannot be distilled from drafts")
    }
    if (-not $hasNonGoals) {
        $issues.Add("Missing 'Non-Goals / Out of Scope' section")
    }
    if (-not $hasReadinessChecklist) {
        $issues.Add("Missing 'Pre-Distillation Readiness Checklist' section")
    } elseif ($totalReadinessBoxes -lt 7) {
        $issues.Add("Pre-Distillation Readiness Checklist must cover all 7 dimensions (found $totalReadinessBoxes item(s))")
    }
    if ($openQuestionsCount -gt 0) {
        $issues.Add("Found $openQuestionsCount unchecked open question(s) ([ ] Q-*)")
    }
    if ($uncheckedReadinessCount -gt 0) {
        $issues.Add("Found $uncheckedReadinessCount unchecked item(s) in Pre-Distillation Readiness Checklist")
    }
    if ($placeholderCount -gt 0) {
        $issues.Add("Found $placeholderCount unresolved TBD/placeholder token(s) outside code spans")
    }
    foreach ($bl in $linkReport.broken) {
        $issues.Add("Broken relative link ($bl)")
    }
    foreach ($av in $linkReport.absolute) {
        $issues.Add("Absolute path violation ($av)")
    }

    $statusVal = if ($issues.Count -gt 0) { "blocked" } else { "ready" }
    return [PSCustomObject]@{
        status = $statusVal
        concept_id = $cidClean
        file = $relConceptPath
        open_questions_count = $openQuestionsCount
        unchecked_readiness_count = $uncheckedReadinessCount
        placeholder_count = $placeholderCount
        broken_links_count = $brokenLinksCount
        absolute_violations_count = $absViolationsCount
        issues = @($issues.ToArray())
    }
}

function Test-SingleFeatureSpec {
    param(
        [string]$FilePath,
        [string[]]$KnownFeatureIds,
        [string]$RoadmapContent
    )

    $relPath = $FilePath.Replace($RepoRoot + "\", "").Replace($RepoRoot + "/", "").Replace("\", "/")
    $rawContent = Get-Content -Path $FilePath -Raw -Encoding UTF8
    $lines = @($rawContent -split "`r?`n")

    $featId = [regex]::Match($rawContent, '(?m)^\s*id:\s*["'']?([A-Za-z0-9_\-]+)["'']?').Groups[1].Value
    if (-not $featId) { $featId = [System.IO.Path]::GetFileNameWithoutExtension($FilePath) }
    $fileName = [System.IO.Path]::GetFileName($FilePath)

    $hasExecSummary = $false
    $hasUserStory = $false
    $hasAcceptanceCriteria = $false
    $hasNonGoals = $false
    $hasArchitecture = $false
    $hasTraceability = $false
    $concreteAcCount = 0
    $openQuestionsCount = 0
    $placeholderCount = 0

    $inCodeBlock = $false
    $isYamlFence = $false
    $inOpenQuestions = $false
    $inAcSection = $false
    $inAcBlock = $false
    $acHasGiven = $false
    $acHasWhen = $false
    $acHasThen = $false

    foreach ($rawLine in $lines) {
        $line = [string]$rawLine
        if ($line -match '^\s*(```|~~~)(.*)$') {
            if (-not $inCodeBlock) {
                $inCodeBlock = $true
                $isYamlFence = ($matches[2].Trim() -match '^ya?ml$')
            } else {
                $inCodeBlock = $false
                $isYamlFence = $false
            }
            continue
        }

        if ($inCodeBlock) {
            if ($isYamlFence) {
                $placeholderCount += (Get-LinePlaceholderCount -Line $line -InYamlFence $true)
            }
            continue
        }

        if ($line -match '^\s*---\s*$') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $acHasGiven = $false; $acHasWhen = $false; $acHasThen = $false
            $inOpenQuestions = $false
            continue
        }

        if ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Executive Summary|Summary)') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $hasExecSummary = $true; $inAcSection = $false; $inOpenQuestions = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?User Story') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $hasUserStory = $true; $inAcSection = $false; $inOpenQuestions = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?Acceptance Criteria') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $hasAcceptanceCriteria = $true; $inAcSection = $true; $inOpenQuestions = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Non-Goals|Out of Scope)') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $hasNonGoals = $true; $inAcSection = $false; $inOpenQuestions = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Architecture|Technical Constraints)') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $hasArchitecture = $true; $inAcSection = $false; $inOpenQuestions = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Traceability|Verification)') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $hasTraceability = $true; $inAcSection = $false; $inOpenQuestions = $false
        } elseif ($line -match '(?i)^\s*#{1,4}\s+.*(?:Deferred|Safe Defaults|Low-Priority|Non-Blocking)') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $inOpenQuestions = $false; $inAcSection = $false
        } elseif ($line -match '(?i)^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Open Questions|Open Points|Unresolved|Clarifications)') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $inOpenQuestions = $true; $inAcSection = $false
        } elseif ($line -match '^\s*#{1,2}\s+') {
            if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
            $inAcBlock = $false; $inOpenQuestions = $false; $inAcSection = $false
        }

        if ($inOpenQuestions -and $line -match '^\s*[-*]\s+\[\s\]') {
            $openQuestionsCount++
        } elseif ($line -match '^\s*[-*]\s+\[\s\]\s+\*{0,2}Q-\d+' -or $line -match '^\s*[-*]\s+\*{0,2}Q-\d+\*{0,2}\s*:.*\b(?:OPEN|TBD|TO\s+CLARIFY)\b') {
            $openQuestionsCount++
        }

        if ($inAcSection) {
            if ($line -match '^\s*[-*]\s+\[[ xX]\]\s+\*{0,2}AC-\d+') {
                if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
                $inAcBlock = $true
                $acHasGiven = ($line -match '(?i)\bGiven\b')
                $acHasWhen = ($line -match '(?i)\bWhen\b')
                $acHasThen = ($line -match '(?i)\bThen\b')
            } elseif ($inAcBlock -and $line -match '^\s+[-*]?\s*\S') {
                if ($line -match '(?i)\bGiven\b') { $acHasGiven = $true }
                if ($line -match '(?i)\bWhen\b') { $acHasWhen = $true }
                if ($line -match '(?i)\bThen\b') { $acHasThen = $true }
            } elseif ($inAcBlock -and $line -match '^\s*[-*]\s+\[[ xX]\]') {
                if ($acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }
                $inAcBlock = $false; $acHasGiven = $false; $acHasWhen = $false; $acHasThen = $false
            }
        }

        $placeholderCount += (Get-LinePlaceholderCount -Line $line -InYamlFence $false)
    }
    if ($inAcBlock -and $acHasGiven -and $acHasWhen -and $acHasThen) { $concreteAcCount++ }

    $missingSections = [System.Collections.Generic.List[string]]::new()
    if (-not $hasExecSummary) { $missingSections.Add("Executive Summary") }
    if (-not $hasUserStory) { $missingSections.Add("User Story") }
    if (-not $hasAcceptanceCriteria) { $missingSections.Add("Acceptance Criteria") }
    if (-not $hasNonGoals) { $missingSections.Add("Non-Goals / Out of Scope") }
    if (-not $hasArchitecture) { $missingSections.Add("Architecture & Technical Constraints") }
    if (-not $hasTraceability) { $missingSections.Add("Traceability & Verification") }

    $issues = [System.Collections.Generic.List[string]]::new()
    foreach ($reqField in @("id", "title", "phase", "status", "scope", "target_release")) {
        if ($rawContent -notmatch "(?m)^\s*$reqField\s*:\s*\S+") {
            $issues.Add("Missing frontmatter field '$reqField'")
        }
    }
    if ($missingSections.Count -gt 0) {
        $issues.Add("Missing required section(s): $($missingSections -join ', ')")
    }
    if ($hasAcceptanceCriteria -and $concreteAcCount -eq 0) {
        $issues.Add("No concrete Given-When-Then acceptance criterion (AC-*) found")
    }
    if ($openQuestionsCount -gt 0) {
        $issues.Add("Found $openQuestionsCount open question(s) in feature specification")
    }
    if ($placeholderCount -gt 0) {
        $issues.Add("Found $placeholderCount unresolved TBD/placeholder token(s) outside code spans")
    }

    $linkReport = Test-MarkdownFileLinks -FilePath $FilePath
    foreach ($bl in $linkReport.broken) {
        $issues.Add("Broken relative link ($bl)")
    }
    foreach ($av in $linkReport.absolute) {
        $issues.Add("Absolute path violation ($av)")
    }

    # Check depends_on FEAT-* references (supports inline [a, b] and multiline YAML lists)
    $brokenDependsCount = 0
    $depIds = [System.Collections.Generic.List[string]]::new()
    $depMatch = [regex]::Match($rawContent, '(?m)^\s*depends_on:\s*\[([^\]]*)\]')
    if ($depMatch.Success) {
        foreach ($dm in [regex]::Matches($depMatch.Groups[1].Value, 'FEAT-[A-Za-z0-9_\-]+')) {
            $depIds.Add($dm.Value)
        }
    } else {
        $inDepList = $false
        foreach ($dl in $lines) {
            if ($dl -match '^\s*depends_on:\s*(?:#.*)?$') {
                $inDepList = $true
                continue
            }
            if ($inDepList) {
                if ($dl -match '^\s+[-*]\s+["'']?(FEAT-[A-Za-z0-9_\-]+)["'']?') {
                    $depIds.Add($matches[1])
                } elseif ($dl -match '^\s*$' -or $dl -match '^\s+#') {
                    continue
                } else {
                    $inDepList = $false
                }
            }
        }
    }
    foreach ($depId in @($depIds | Select-Object -Unique)) {
        if ($KnownFeatureIds -notcontains $depId) {
            $brokenDependsCount++
            $issues.Add("Broken depends_on reference: '$depId' does not exist in docs/features/")
        }
    }

    if ($RoadmapContent -and ($RoadmapContent -notmatch [regex]::Escape($fileName)) -and ($RoadmapContent -notmatch [regex]::Escape($featId))) {
        $issues.Add("Feature '$featId' ($fileName) is not registered in docs/ROADMAP.md")
    }

    $statusVal = if ($issues.Count -gt 0) { "blocked" } else { "ready" }
    return [PSCustomObject]@{
        status = $statusVal
        feature_id = $featId
        file = $relPath
        open_questions_count = $openQuestionsCount
        placeholder_count = $placeholderCount
        broken_links_count = $linkReport.broken.Count
        absolute_violations_count = $linkReport.absolute.Count
        broken_depends_count = $brokenDependsCount
        missing_sections = @($missingSections.ToArray())
        issues = @($issues.ToArray())
    }
}

# 0d. Feature Specification Consistency & Readiness Check (-ValidateFeature)
if ($ValidateFeature) {
    if (-not (Test-Path $featuresDir)) {
        $emptyRes = [PSCustomObject]@{ status = "not_found"; feature_id = $Id; file = ""; issues = @("docs/features directory not found") }
        if ($JsonOutput) { $emptyRes | ConvertTo-Json -Depth 4 -Compress } else { Write-Host "docs/features directory not found." -ForegroundColor Red }
        exit 1
    }

    $featFiles = @(Get-ChildItem -Path $featuresDir -Filter "FEAT-*.md" -File | Sort-Object Name)
    $knownIds = @($featFiles | ForEach-Object { (Get-FeatureMetadata -FilePath $_.FullName).Id })
    $roadmapTxt = if (Test-Path $roadmapFile) { Get-Content -Path $roadmapFile -Raw -Encoding UTF8 } else { "" }

    if ($Id) {
        $trimmedId = $Id.Trim()
        $targetFile = $featFiles | Where-Object { (Get-FeatureMetadata -FilePath $_.FullName).Id -eq $trimmedId } | Select-Object -First 1
        if (-not $targetFile) {
            $targetFile = $featFiles | Where-Object { $_.Name -like "*$trimmedId*" } | Select-Object -First 1
        }
        if (-not $targetFile) {
            $nfRes = [PSCustomObject]@{
                status = "not_found"
                feature_id = $trimmedId
                file = ""
                open_questions_count = 0
                placeholder_count = 0
                broken_links_count = 0
                absolute_violations_count = 0
                broken_depends_count = 0
                missing_sections = @()
                issues = @("Feature specification '$trimmedId' not found in docs/features/")
            }
            if ($JsonOutput) { $nfRes | ConvertTo-Json -Depth 4 -Compress } else { Write-Host "Feature '$trimmedId' not found." -ForegroundColor Red }
            exit 1
        }
        $singleRes = Test-SingleFeatureSpec -FilePath $targetFile.FullName -KnownFeatureIds $knownIds -RoadmapContent $roadmapTxt
        if ($JsonOutput) {
            $singleRes | ConvertTo-Json -Depth 4 -Compress
        } else {
            $color = if ($singleRes.status -eq "ready") { "Green" } else { "Red" }
            Write-Host "Feature Validation ($($singleRes.feature_id)): $($singleRes.status.ToUpperInvariant())" -ForegroundColor $color
            Write-Host "  File: $($singleRes.file)" -ForegroundColor DarkGray
            foreach ($iss in $singleRes.issues) { Write-Host "  - $iss" -ForegroundColor Yellow }
        }
        if ($singleRes.status -eq "ready") { exit 0 } else { exit 1 }
    } else {
        $results = @($featFiles | ForEach-Object { Test-SingleFeatureSpec -FilePath $_.FullName -KnownFeatureIds $knownIds -RoadmapContent $roadmapTxt })
        $blockedCount = @($results | Where-Object { $_.status -ne "ready" }).Count
        $readyCount = $results.Count - $blockedCount
        $aggStatus = if ($blockedCount -gt 0) { "blocked" } else { "ready" }
        $agg = [PSCustomObject]@{
            status = $aggStatus
            total = $results.Count
            ready_count = $readyCount
            blocked_count = $blockedCount
            features = $results
        }
        if ($JsonOutput) {
            $agg | ConvertTo-Json -Depth 5 -Compress
        } else {
            $color = if ($aggStatus -eq "ready") { "Green" } else { "Red" }
            Write-Host "Feature Validation Summary: $($aggStatus.ToUpperInvariant()) ($readyCount/$($results.Count) ready, $blockedCount blocked)" -ForegroundColor $color
            foreach ($r in ($results | Where-Object { $_.status -ne "ready" })) {
                Write-Host "  [$($r.feature_id)] $($r.file)" -ForegroundColor Red
                foreach ($iss in $r.issues) { Write-Host "    - $iss" -ForegroundColor Yellow }
            }
        }
        if ($aggStatus -eq "ready") { exit 0 } else { exit 1 }
    }
}

# 0c. Concept Pre-Distillation Readiness Check (-CheckConceptReadiness)
if ($CheckConceptReadiness) {
    $targetCid = if ($ConceptId) { $ConceptId } elseif ($Id -and $Id -match '^CONCEPT-') { $Id } else { "" }
    $readinessResult = Test-ConceptReadiness -TargetConceptId $targetCid
    if ($JsonOutput) {
        $readinessResult | ConvertTo-Json -Depth 4 -Compress
    } else {
        $color = if ($readinessResult.status -eq "ready") { "Green" } else { "Red" }
        Write-Host "Concept Readiness ($($readinessResult.concept_id)): $($readinessResult.status.ToUpperInvariant())" -ForegroundColor $color
        if ($readinessResult.file) {
            Write-Host "  File: $($readinessResult.file)" -ForegroundColor DarkGray
        }
        Write-Host "  Open Questions: $($readinessResult.open_questions_count) | Unchecked Readiness: $($readinessResult.unchecked_readiness_count) | Placeholders: $($readinessResult.placeholder_count)" -ForegroundColor DarkGray
        foreach ($iss in $readinessResult.issues) {
            Write-Host "  - $iss" -ForegroundColor Yellow
        }
    }
    if ($readinessResult.status -eq "ready") { exit 0 } else { exit 1 }
}

# 0a. Concept Scaffolding Mode (-NewConcept)
if ($NewConcept) {
    $cId = if ($ConceptId) { $ConceptId } elseif ($Id -and $Id -match '^CONCEPT-') { $Id } else { "CONCEPT-$Scope-001" }
    if (-not $Title) { $Title = "Concept $cId" }

    $slug = ($Title -replace '[^a-zA-Z0-9]+', '-').Trim('-').ToLowerInvariant()
    $fileName = "$cId-$slug.md"

    if (-not (Test-Path $conceptsDraftDir)) {
        New-Item -ItemType Directory -Path $conceptsDraftDir -Force | Out-Null
    }

    $targetFile = Join-Path $conceptsDraftDir $fileName
    if (Test-Path $targetFile) {
        Write-Error "Concept draft already exists: $targetFile"
        exit 1
    }

    $today = (Get-Date -Format "yyyy-MM-dd")
    $conceptContent = if ($resolvedConceptTemplate -and (Test-Path $resolvedConceptTemplate)) {
        Get-Content -Path $resolvedConceptTemplate -Raw -Encoding UTF8
    } else {
        @"
# Concept & RFC Draft: <Concept Title>

```yaml
---
id: <CONCEPT-ID>
title: "<Concept Title>"
status: DRAFT
scope: "<SCOPE>"
target_feature: "FEAT-<SCOPE>-001"
author: "User / Agent"
created: "<YYYY-MM-DD>"
---
```

## 1. Problem Statement & Motivation
<Context & Need>

## 2. Solution Approaches & Trade-Offs
- Approach A (Recommended)
- Approach B (Alternative)

## 3. High-Level Architecture
Target Layer: Core Domain / Application

## 4. Phased Implementation Plan
- Phase 1: Foundation & Core Contracts (MVP)
- Phase 2: Feature Integration & Adapters
- Phase 3: Rollout, Migration & Hardening

## 5. Open Questions & Review Checklist
- [ ] Q-1: <Clarification needed>

## 6. Distillation Target Preview
- Preview AC-1: Given, When, Then
"@
    }

    $newContent = $conceptContent.
        Replace("CONCEPT-<SCOPE>-XXX", $cId).
        Replace("<CONCEPT-ID>", $cId).
        Replace("<Concept Title>", $Title).
        Replace("<SCOPE>", $Scope).
        Replace("<YYYY-MM-DD>", $today).
        Replace("<Author>", "User / Agent").
        Replace("<slug>", $slug)

    $nl = [System.Environment]::NewLine
    $newContentEol = ($newContent -replace "`r?`n", $nl)
    [System.IO.File]::WriteAllText($targetFile, $newContentEol, [System.Text.UTF8Encoding]::new($false))

    $result = [PSCustomObject]@{
        status = "created"
        id = $cId
        title = $Title
        file = "docs/$conceptsDirName/drafts/$fileName"
    }

    if ($JsonOutput) {
        $result | ConvertTo-Json -Compress
    } else {
        Write-Host "Created concept draft: docs/$conceptsDirName/drafts/$fileName" -ForegroundColor Green
    }
    exit 0
}

# 0b. Archive Concept Mode (-ArchiveConcept)
if ($ArchiveConcept) {
    if (-not (Test-Path $conceptsDraftDir)) {
        Write-Error "Drafts directory does not exist: $conceptsDraftDir"
        exit 1
    }

    $draftFiles = @(Get-ChildItem -Path $conceptsDraftDir -Filter "*.md" -File | Where-Object {
        $_.Name -like "*$ArchiveConcept*" -or (Get-Content $_.FullName -Raw) -match "id:\s*['`"]?$ArchiveConcept['`"]?"
    })

    if ($draftFiles.Count -eq 0) {
        Write-Error "No matching draft concept found for '$ArchiveConcept' in $conceptsDraftDir"
        exit 1
    }

    $sourceFile = $draftFiles[0]
    if (-not (Test-Path $conceptsArchiveDir)) {
        New-Item -ItemType Directory -Path $conceptsArchiveDir -Force | Out-Null
    }

    $destFile = Join-Path $conceptsArchiveDir $sourceFile.Name
    $content = Get-Content -Path $sourceFile.FullName -Raw -Encoding UTF8
    $content = $content -replace '(?m)^\s*status:\s*["'']?(DRAFT|UNDER_REVIEW|APPROVED)["'']?', 'status: ARCHIVED'

    $nl = [System.Environment]::NewLine
    [System.IO.File]::WriteAllText($destFile, ($content -replace "`r?`n", $nl), [System.Text.UTF8Encoding]::new($false))
    Remove-Item -Path $sourceFile.FullName -Force

    # Rewrite draft->archive links in docs/features/*.md so archiving never breaks references
    $updatedLinksFiles = [System.Collections.Generic.List[string]]::new()
    $draftRelPattern = [regex]::Escape("$conceptsDirName/drafts/$($sourceFile.Name)")
    $archiveRelTarget = "$conceptsDirName/archive/$($sourceFile.Name)"
    if (Test-Path $featuresDir) {
        Get-ChildItem -Path $featuresDir -Filter "*.md" -File | ForEach-Object {
            $featText = Get-Content -Path $_.FullName -Raw -Encoding UTF8
            if ($featText -match $draftRelPattern) {
                $updatedFeatText = [regex]::Replace($featText, $draftRelPattern, $archiveRelTarget)
                [System.IO.File]::WriteAllText($_.FullName, ($updatedFeatText -replace "`r?`n", $nl), [System.Text.UTF8Encoding]::new($false))
                $updatedLinksFiles.Add("docs/features/$($_.Name)")
            }
        }
    }

    $result = [PSCustomObject]@{
        status = "archived"
        id = $ArchiveConcept
        source = "docs/$conceptsDirName/drafts/$($sourceFile.Name)"
        destination = "docs/$conceptsDirName/archive/$($sourceFile.Name)"
        updated_links_files = @($updatedLinksFiles.ToArray())
    }

    if ($JsonOutput) {
        $result | ConvertTo-Json -Compress
    } else {
        Write-Host "Archived concept: docs/$conceptsDirName/archive/$($sourceFile.Name)" -ForegroundColor Green
    }
    exit 0
}

# 1. Scaffolding Mode (-New)
if ($New) {
    $sourceConceptRel = ""
    if ($ConceptId) {
        $gateResult = Test-ConceptReadiness -TargetConceptId $ConceptId
        if ($gateResult.status -ne "ready") {
            if ($JsonOutput) {
                $gateResult | ConvertTo-Json -Depth 4 -Compress
            } else {
                Write-Error "Pre-Distillation Readiness Gate blocked scaffolding from concept '$ConceptId': $($gateResult.issues -join '; ')"
            }
            exit 1
        }
        $sourceConceptRel = $gateResult.file
    }

    if (-not $Id) {
        Write-Error "-Id is required when creating a new feature specification."
        exit 1
    }
    if (-not $Title) {
        $Title = "Feature $Id"
    }
    if (-not $Phase) {
        $Phase = "1"
    }

    $slug = ($Title -replace '[^a-zA-Z0-9]+', '-').Trim('-').ToLowerInvariant()
    $fileName = "$Id-$slug.md"
    
    if (-not (Test-Path $featuresDir)) {
        New-Item -ItemType Directory -Path $featuresDir -Force | Out-Null
    }

    $targetFile = Join-Path $featuresDir $fileName
    if (Test-Path $targetFile) {
        Write-Error "Feature specification file already exists: $targetFile"
        exit 1
    }

    $templateContent = if ($resolvedTemplate -and (Test-Path $resolvedTemplate)) {
        Get-Content -Path $resolvedTemplate -Raw -Encoding UTF8
    } else {
        @"
# Feature Specification: <Feature Title>

```yaml
---
id: <FEAT-ID>
title: "<Feature Title>"
phase: <PHASE>
status: PROPOSED
target_release: "<TARGET_RELEASE>"
scope: "<SCOPE>"
depends_on: []
---
```

> **Specification Path**: docs/features/<FILE_NAME>  
> **Parent Hub**: docs/ROADMAP.md

## 1. Executive Summary
Feature specification for <Feature Title>.

## 2. User Story
> **As a** user, **I want** <capability>, **so that** <value>.

## 3. Acceptance Criteria
- [ ] **AC-1**: **Given** condition, **When** action, **Then** result.

## 4. Non-Goals
- Deferred to later phases.
"@
    }

    $today = (Get-Date -Format "yyyy-MM-dd")
    $newContent = $templateContent.
        Replace("FEAT-<SCOPE>-XXX", $Id).
        Replace("<FEAT-ID>", $Id).
        Replace("<Feature Title>", $Title).
        Replace("<SCOPE>", $Scope).
        Replace("<PHASE>", $Phase).
        Replace("phase: 1", "phase: $Phase").
        Replace("<TARGET_RELEASE>", $TargetRelease).
        Replace("<e.g. v0.1.0>", $TargetRelease).
        Replace("<slug>", $slug).
        Replace("<FILE_NAME>", $fileName).
        Replace("YYYY-MM-DD", $today)

    if ($sourceConceptRel) {
        $conceptFileName = [System.IO.Path]::GetFileName($sourceConceptRel)
        $conceptLinkRel = $sourceConceptRel -replace '^docs/', '../'
        $newContent = $newContent -replace '(?m)(> \*\*Parent Hub(?: / Index)?\*\*:.*)', "`$1  `n> **Source Concept**: [$conceptFileName]($conceptLinkRel)"
    }

    # Ensure OS-native line endings (CRLF on Windows, LF on Linux/macOS)
    $nl = [System.Environment]::NewLine
    $newContentEol = ($newContent -replace "`r?`n", $nl)
    [System.IO.File]::WriteAllText($targetFile, $newContentEol, [System.Text.UTF8Encoding]::new($false))

    # Initialize docs/ROADMAP.md from clean template structure if missing, then insert feature row
    $roadmapCreated = $false
    if (-not (Test-Path $roadmapFile)) {
        $roadmapDir = Split-Path -Parent $roadmapFile
        if (-not (Test-Path $roadmapDir)) {
            New-Item -ItemType Directory -Path $roadmapDir -Force | Out-Null
        }
        $minimalRoadmap = @(
            "# Project Roadmap & Living Feature Index (``docs/ROADMAP.md``)",
            "",
            "> **Role**: Central Hub, Phase Registry, and Lazy-Loading Gateway.",
            "> **Protocol**: Downstream agents and developers read this lightweight index first to identify relevant features. Individual feature specifications are loaded **lazily and on-demand**.",
            "",
            "---",
            "",
            "## 1. Execution Phases",
            "",
            "- **Phase 1: Foundation & Core Domain**: Minimal viable architecture and baseline features.",
            "",
            "---",
            "",
            "## 2. Feature Registry & Lifecycle Tracker",
            "",
            "| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |",
            "| :--- | :--- | :--- | :--- | :--- | :--- | :--- |",
            "",
            "---",
            "",
            "## 3. Context Isolation & Lazy Loading Guidelines",
            "",
            "1. **Lazy Loading**: Read this ``ROADMAP.md`` table first to resolve the exact feature file needed for a task.",
            "2. **Atomic Updates**: Add a new isolated file in ``docs/features/`` and append one row to the table above."
        ) -join $nl
        [System.IO.File]::WriteAllText($roadmapFile, $minimalRoadmap + $nl, [System.Text.UTF8Encoding]::new($false))
        $roadmapCreated = $true
    }

    $roadmapUpdated = $false
    if (Test-Path $roadmapFile) {
        $relRoadmapPath = "features/$fileName"
        $newRow = ('| Phase {0} | `{1}` | {2} | PROPOSED | `{3}` | [{4}]({4}) | `{5}` |' -f $Phase, $Id, $Title, $Scope, $relRoadmapPath, $TargetRelease)
        $rmContent = Get-Content -Path $roadmapFile -Raw -Encoding UTF8
        if ($rmContent -match '\| :--- \| :--- \|') {
            $rmLines = [System.Collections.Generic.List[string]]::new([string[]]($rmContent -split "`r?`n"))
            while ($rmLines.Count -gt 0 -and $rmLines[$rmLines.Count - 1] -eq "") {
                $rmLines.RemoveAt($rmLines.Count - 1)
            }
            $insertIdx = -1
            for ($ri = 0; $ri -lt $rmLines.Count; $ri++) {
                if ($rmLines[$ri] -match '^\s*\|[\s:]*---') {
                    $insertIdx = $ri + 1
                    while ($insertIdx -lt $rmLines.Count -and $rmLines[$insertIdx] -match '^\s*\|') {
                        $insertIdx++
                    }
                    break
                }
            }
            if ($insertIdx -ge 0) {
                $rmLines.Insert($insertIdx, $newRow)
            } else {
                $rmLines.Add($newRow)
            }
            $updatedRoadmap = ($rmLines -join $nl) + $nl
            [System.IO.File]::WriteAllText($roadmapFile, $updatedRoadmap, [System.Text.UTF8Encoding]::new($false))
            $roadmapUpdated = $true
        }
    }

    $result = [PSCustomObject]@{
        status = "created"
        id = $Id
        title = $Title
        phase = $Phase
        file = "docs/features/$fileName"
        roadmap_created = $roadmapCreated
        roadmap_updated = $roadmapUpdated
    }

    if ($JsonOutput) {
        $result | ConvertTo-Json -Compress
    } else {
        Write-Host "Created feature specification: docs/features/$fileName" -ForegroundColor Green
        if ($roadmapCreated) {
            Write-Host "Initialized roadmap index: docs/ROADMAP.md" -ForegroundColor DarkGray
        }
        if ($roadmapUpdated) {
            Write-Host "Appended feature entry to: docs/ROADMAP.md" -ForegroundColor DarkGray
        }
    }
    exit 0
}

# Collect all feature files
$allSpecs = [System.Collections.Generic.List[PSCustomObject]]::new()
if (Test-Path $featuresDir) {
    Get-ChildItem -Path $featuresDir -Filter "*.md" -File | ForEach-Object {
        $meta = Get-FeatureMetadata -FilePath $_.FullName
        $allSpecs.Add($meta)
    }
}

# Also scan docs/requirements/modules/*.md if present
$modulesDir = Join-Path $RepoRoot "docs\requirements\modules"
if (Test-Path $modulesDir) {
    Get-ChildItem -Path $modulesDir -Filter "*.md" -File | ForEach-Object {
        $meta = Get-FeatureMetadata -FilePath $_.FullName
        $allSpecs.Add($meta)
    }
}

# 2. Check Drift Mode (-CheckDrift)
if ($CheckDrift) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $currentState = @{}

    foreach ($spec in $allSpecs) {
        $rawText = [System.IO.File]::ReadAllText($spec.FullPath, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($rawText.Replace("`r`n", "`n"))
        $hashBytes = $sha.ComputeHash($bytes)
        $hashStr = [BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()
        $currentState[$spec.FilePath] = @{
            id = $spec.Id
            hash = $hashStr
            phase = $spec.Phase
            status = $spec.Status
        }
    }

    $driftDetected = $false
    $changedFiles = @()

    if (Test-Path $stateFile) {
        $savedState = Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($key in $currentState.Keys) {
            $prev = $savedState.$key
            if ($null -eq $prev -or $prev.hash -ne $currentState[$key].hash) {
                $driftDetected = $true
                $changedFiles += $key
            }
        }
    } else {
        $driftDetected = ($allSpecs.Count -gt 0)
        $changedFiles = @($currentState.Keys)
    }

    if ($UpdateState) {
        $stateDir = Split-Path -Path $stateFile -Parent
        if ($stateDir -and -not (Test-Path $stateDir)) {
            New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        }
        $nl = [System.Environment]::NewLine
        $jsonState = $currentState | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($stateFile, ($jsonState -replace "`r?`n", $nl), [System.Text.UTF8Encoding]::new($false))
    }

    $driftResult = [PSCustomObject]@{
        status = if ($driftDetected) { "drift_detected" } else { "synchronized" }
        drift_count = $changedFiles.Count
        changed_files = $changedFiles
        total_specs = $allSpecs.Count
    }

    if ($JsonOutput) {
        $driftResult | ConvertTo-Json -Compress
    } else {
        Write-Host "Feature Spec State: $($driftResult.status) ($($driftResult.drift_count) modified, $($driftResult.total_specs) total)" -ForegroundColor $(if ($driftDetected) { "Yellow" } else { "Green" })
    }
    exit 0
}

# 3. Filter by ID (-Id)
if ($Id) {
    $found = $allSpecs | Where-Object { $_.Id -eq $Id.Trim() } | Select-Object -First 1
    if (-not $found) {
        $found = $allSpecs | Where-Object { $_.FilePath -like "*$Id*" } | Select-Object -First 1
    }

    if ($found) {
        if ($JsonOutput) {
            $found | ConvertTo-Json -Compress
        } else {
            Write-Host "Feature: $($found.Id) - $($found.Title)" -ForegroundColor Cyan
            Write-Host "  Phase:   $($found.Phase)"
            Write-Host "  Status:  $($found.Status)"
            Write-Host "  Scope:   $($found.Scope)"
            Write-Host "  Path:    $($found.FilePath)"
        }
        exit 0
    } else {
        if ($JsonOutput) {
            [PSCustomObject]@{ status = "not_found"; id = $Id } | ConvertTo-Json -Compress
        } else {
            Write-Host "Feature '$Id' not found." -ForegroundColor Red
        }
        exit 1
    }
}

# 4. Filter by Phase (-Phase)
if ($Phase) {
    $filtered = @($allSpecs | Where-Object { $_.Phase -eq $Phase.Trim() -or $_.Phase -like "*$Phase*" })
    if ($JsonOutput) {
        if ($filtered.Count -eq 0) { "[]" } else { ConvertTo-Json -InputObject @($filtered) -Compress }
    } else {
        Write-Host "=== Features for Phase $Phase ($($filtered.Count) found) ===" -ForegroundColor Cyan
        foreach ($f in $filtered) {
            Write-Host "  [$($f.Id)] $($f.Title) | Status: $($f.Status) | Path: $($f.FilePath)"
        }
    }
    exit 0
}

# 5. Default List View (-List or no args)
if ($JsonOutput) {
    if ($allSpecs.Count -eq 0) { "[]" } else { ConvertTo-Json -InputObject @($allSpecs.ToArray()) -Compress }
} else {
    Write-Host "=== Discovered Feature Specifications ($($allSpecs.Count) total) ===" -ForegroundColor Cyan
    if ($allSpecs.Count -eq 0) {
        Write-Host "  No feature specifications found in docs/features/ or docs/requirements/modules/." -ForegroundColor DarkGray
    } else {
        foreach ($f in $allSpecs) {
            Write-Host "  [$($f.Id)] Phase $($f.Phase) | $($f.Title) | Status: $($f.Status) | Path: $($f.FilePath)"
        }
    }
}
exit 0
