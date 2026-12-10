<#
.SYNOPSIS
    Detects the current AI execution environment, available model catalog, and optimal execution mode.
.DESCRIPTION
    Inspects whether Antigravity CLI (agy), GitHub Copilot (gh copilot), or generic LLM environments are active.
    Outputs a structured JSON object specifying the detected platform, execution mode (multi_agent vs. sequential_persona),
    and available model tiers without consuming cloud tokens.
    Persists detection results to a cross-session cache with a 24-hour TTL (configurable) to eliminate redundant probing.
.PARAMETER OutputPath
    Optional file path to persist the detected configuration.
.PARAMETER CachePath
    Optional custom path to the cache file. Defaults to %LOCALAPPDATA%/agent-skills/model-cache.json (Windows)
    or ~/.cache/agent-skills/model-cache.json (macOS/Linux).
.PARAMETER MaxAgeHours
    Cache time-to-live in hours. Default is 24.
.PARAMETER Force
    Switch to bypass the cache and force an immediate re-probe of the environment.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/detect-models.ps1
.EXAMPLE
    pwsh -NoProfile -File ./scripts/detect-models.ps1 -Force
.EXAMPLE
    pwsh -NoProfile -File ./scripts/detect-models.ps1 -MaxAgeHours 12
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$OutputPath,

    [Parameter(Mandatory = $false)]
    [string]$CachePath,

    [Parameter(Mandatory = $false)]
    [int]$MaxAgeHours = 24,

    [Parameter(Mandatory = $false)]
    [switch]$Force,

    [Parameter(Mandatory = $false)]
    [switch]$Offline,

    [Parameter(Mandatory = $false)]
    [string[]]$AllowedModels
)

$ErrorActionPreference = 'SilentlyContinue'

function Resolve-AvailableModel {
    param(
        [string[]]$Candidates,
        [string[]]$AvailableIds,
        [string]$DefaultFallback
    )
    $cleanCandidates = @($Candidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if (-not $AvailableIds -or $AvailableIds.Count -eq 0) {
        if ($cleanCandidates.Count -gt 0) { return $cleanCandidates[0] }
        return $DefaultFallback
    }
    foreach ($candidate in $cleanCandidates) {
        $match = $AvailableIds | Where-Object { $_ -ieq $candidate } | Select-Object -First 1
        if ($match) { return $match }
    }
    if ($DefaultFallback) { return $DefaultFallback }
    return $AvailableIds[0]
}

function Get-EstimatedTaskCostUsd {
    param(
        $ModelEntry,
        $TaskProfile,
        $EffortMultipliers,
        [bool]$IsEco
    )
    if (-not $ModelEntry -or -not $TaskProfile) { return [double]::MaxValue }
    $passes = if ($IsEco) { [double]$TaskProfile.eco_expected_passes } else { [double]$TaskProfile.quality_expected_passes }
    $effort = if ($ModelEntry.effort) { "$($ModelEntry.effort)" } else { "medium" }
    $effortMult = if ($EffortMultipliers -and $EffortMultipliers.$effort) { [double]$EffortMultipliers.$effort } else { 1.0 }
    $inRate = [double]$ModelEntry.input_per_m
    $cachedRate = if ($null -ne $ModelEntry.cached_input_per_m) { [double]$ModelEntry.cached_input_per_m } else { [math]::Round($inRate * 0.1, 4) }
    $outRate = [double]$ModelEntry.output_per_m

    $uncachedCost = ([double]$TaskProfile.uncached_input_k / 1000.0) * $inRate
    $cachedCost = ([double]$TaskProfile.cached_input_k / 1000.0) * $cachedRate * [math]::Max(1.0, $passes)
    $outputCost = ([double]$TaskProfile.output_k / 1000.0) * $outRate * $effortMult * $passes
    return [math]::Round(($uncachedCost + $cachedCost + $outputCost), 4)
}

function Select-CapabilityFirstPair {
    param(
        [string]$TaskClass,
        [array]$Catalog,
        [string[]]$AvailableIds,
        $TaskCostModel,
        $FallbackPair
    )
    if (-not $Catalog -or $Catalog.Count -eq 0 -or -not $TaskCostModel) {
        return $null
    }
    $taskProfile = $TaskCostModel.task_class_profiles.$TaskClass
    if (-not $taskProfile) { return $null }
    $effortMults = $TaskCostModel.effort_output_multipliers

    $qualified = @($Catalog | Where-Object {
        ($_.capability_classes -contains $TaskClass) -and
        ((-not $AvailableIds) -or ($AvailableIds.Count -eq 0) -or ($AvailableIds -contains $_.id))
    })
    if ($qualified.Count -eq 0) {
        return $null
    }

    $ecoRanked = @($qualified | ForEach-Object {
        [PSCustomObject]@{
            entry = $_
            cost  = Get-EstimatedTaskCostUsd -ModelEntry $_ -TaskProfile $taskProfile -EffortMultipliers $effortMults -IsEco $true
        }
    } | Sort-Object cost)

    $qualPool = @($qualified | Where-Object { $_.class -ne "eco" })
    if ($qualPool.Count -eq 0) { $qualPool = $qualified }
    $qualRanked = @($qualPool | ForEach-Object {
        [PSCustomObject]@{
            entry = $_
            cost  = Get-EstimatedTaskCostUsd -ModelEntry $_ -TaskProfile $taskProfile -EffortMultipliers $effortMults -IsEco $false
        }
    } | Sort-Object cost)

    $ecoPick = $ecoRanked[0]
    $qualPick = $qualRanked[0]
    return [ordered]@{
        eco                       = $ecoPick.entry.id
        eco_est_task_cost_usd     = $ecoPick.cost
        quality                   = $qualPick.entry.id
        quality_est_task_cost_usd = $qualPick.cost
    }
}

function Build-EcoQualityMapping {
    param(
        $Pairs,
        [string[]]$AvailableIds,
        [string]$Platform,
        [array]$Catalog = @(),
        $TaskCostModel = $null
    )
    if (-not $Pairs) { return [ordered]@{} }
    if ($Platform -eq "antigravity") {
        $ecoDistill = Resolve-AvailableModel @($Pairs.distillation_and_spec.eco, "gemini-4-hydrogen-medium", "gemini-3.8-flash-medium", "flash") $AvailableIds "flash"
        $qualDistill = Resolve-AvailableModel @($Pairs.distillation_and_spec.quality, "gemini-4-neon-medium", "inherit") $AvailableIds "inherit"
        $ecoA = Resolve-AvailableModel @($Pairs.profile_a.eco, "gpt-6.2-sol-low", "gemini-4-hydrogen-low", "gemini-3.8-flash-low", "flash") $AvailableIds "flash"
        $qualA = Resolve-AvailableModel @($Pairs.profile_a.quality, "gemini-4-neon-medium", "inherit") $AvailableIds "inherit"
        $ecoB = Resolve-AvailableModel @($Pairs.profile_b.eco, "gpt-6.2-sol-low", "gemini-4-hydrogen-medium", "gemini-3.8-flash-medium", "flash") $AvailableIds "flash"
        $qualB = Resolve-AvailableModel @($Pairs.profile_b.quality, "gemini-4-neon-medium", "claude-sonnet-5-5-medium", "inherit") $AvailableIds "inherit"
        $qualC = Resolve-AvailableModel @($Pairs.profile_c.quality, "gemini-4-neon-high", "claude-opus-5-5-high", "pro") $AvailableIds "pro"
        $qualC272 = Resolve-AvailableModel @($Pairs.profile_c.quality_above_272k, "gemini-pro-orchestrator-neon", "pro") $AvailableIds "pro"
        return [ordered]@{
            distillation_and_spec = [ordered]@{ eco = $ecoDistill; quality = $qualDistill }
            profile_a             = [ordered]@{ eco = $ecoA; quality = $qualA }
            profile_b             = [ordered]@{ eco = $ecoB; quality = $qualB }
            profile_c             = [ordered]@{ eco = "Split into Profile B phases + $ecoB / $qualB"; quality = $qualC; quality_above_272k = $qualC272 }
        }
    }

    $distillRanked = Select-CapabilityFirstPair -TaskClass "distillation_and_spec" -Catalog $Catalog -AvailableIds $AvailableIds -TaskCostModel $TaskCostModel -FallbackPair $Pairs.distillation_and_spec
    $aRanked = Select-CapabilityFirstPair -TaskClass "profile_a" -Catalog $Catalog -AvailableIds $AvailableIds -TaskCostModel $TaskCostModel -FallbackPair $Pairs.profile_a
    $bRanked = Select-CapabilityFirstPair -TaskClass "profile_b" -Catalog $Catalog -AvailableIds $AvailableIds -TaskCostModel $TaskCostModel -FallbackPair $Pairs.profile_b
    $cRanked = Select-CapabilityFirstPair -TaskClass "profile_c" -Catalog $Catalog -AvailableIds $AvailableIds -TaskCostModel $TaskCostModel -FallbackPair $Pairs.profile_c

    $ecoBId = if ($bRanked) { $bRanked.eco } else { Resolve-AvailableModel @($Pairs.profile_b.eco, "gpt-6.2-sol-low", "mai-code-2") $AvailableIds $Pairs.profile_b.eco }
    $qualBId = if ($bRanked) { $bRanked.quality } else { Resolve-AvailableModel @($Pairs.profile_b.quality, "gemini-4-neon-medium", "claude-sonnet-5.5") $AvailableIds $Pairs.profile_b.quality }
    $qualC272 = Resolve-AvailableModel @($Pairs.profile_c.quality_above_272k, "gemini-4-neon-high") $AvailableIds $Pairs.profile_c.quality_above_272k

    return [ordered]@{
        ranking_strategy      = "capability_class_first_then_estimated_task_cost"
        distillation_and_spec = if ($distillRanked) { $distillRanked } else { [ordered]@{ eco = (Resolve-AvailableModel @($Pairs.distillation_and_spec.eco, "gpt-6.1-terra-medium") $AvailableIds $Pairs.distillation_and_spec.eco); quality = (Resolve-AvailableModel @($Pairs.distillation_and_spec.quality, "gpt-6.2-sol-medium") $AvailableIds $Pairs.distillation_and_spec.quality) } }
        profile_a             = if ($aRanked) { $aRanked } else { [ordered]@{ eco = (Resolve-AvailableModel @($Pairs.profile_a.eco, "gpt-6.2-sol-low", "claude-haiku-5.5") $AvailableIds $Pairs.profile_a.eco); quality = (Resolve-AvailableModel @($Pairs.profile_a.quality, "claude-sonnet-5.5") $AvailableIds $Pairs.profile_a.quality) } }
        profile_b             = if ($bRanked) { $bRanked } else { [ordered]@{ eco = $ecoBId; quality = $qualBId } }
        profile_c             = [ordered]@{
            eco                       = "Split into Profile B phases + $ecoBId / $qualBId"
            quality                   = if ($cRanked) { $cRanked.quality } else { Resolve-AvailableModel @($Pairs.profile_c.quality, "gemini-4-neon-high", "claude-opus-5.5") $AvailableIds $Pairs.profile_c.quality }
            quality_est_task_cost_usd = if ($cRanked) { $cRanked.quality_est_task_cost_usd } else { $null }
            quality_above_272k        = $qualC272
        }
    }
}

# Helper: Load SSOT model-tiers.json relative to script location
$ssotPath = Join-Path (Split-Path -Parent $PSScriptRoot) "rules\model-tiers.json"
$ssot = $null
if (Test-Path $ssotPath) {
    try {
        $ssot = [System.IO.File]::ReadAllText($ssotPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch {
        $ssot = $null
    }
}

# 1. Determine persistent cache location across sessions & skills
if (-not $CachePath) {
    if ($IsWindows -or $env:OS -match 'Windows') {
        $baseDir = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } elseif ($env:USERPROFILE) { Join-Path $env:USERPROFILE "AppData\Local" } else { "." }
        $cacheDir = Join-Path $baseDir "agent-skills"
    } else {
        $baseDir = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } elseif ($env:HOME) { Join-Path $env:HOME ".cache" } else { "." }
        $cacheDir = Join-Path $baseDir "agent-skills"
    }
    $CachePath = Join-Path $cacheDir "model-cache.json"
}

# 2. Check existing cache unless -Force was specified
if (-not $Force -and (Test-Path $CachePath)) {
    try {
        $cachedRaw = [System.IO.File]::ReadAllText($CachePath, [System.Text.Encoding]::UTF8)
        $cachedObj = $cachedRaw | ConvertFrom-Json
        if ($cachedObj.timestamp) {
            $cacheTime = [DateTime]::Parse($cachedObj.timestamp, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal)
            $ageHours = ((Get-Date).ToUniversalTime() - $cacheTime).TotalHours
            if ($ageHours -ge 0 -and $ageHours -lt $MaxAgeHours) {
                # Attach/update cache metadata
                $cachedObj | Add-Member -MemberType NoteProperty -Name "cached" -Value $true -Force
                $cachedObj | Add-Member -MemberType NoteProperty -Name "cached_at" -Value $cachedObj.timestamp -Force
                $cachedObj | Add-Member -MemberType NoteProperty -Name "cache_expires_at" -Value ($cacheTime.AddHours($MaxAgeHours).ToString("o")) -Force
                $cachedObj | Add-Member -MemberType NoteProperty -Name "cache_file" -Value $CachePath -Force

                $jsonOutput = $cachedObj | ConvertTo-Json -Depth 5
                if ($OutputPath) {
                    $parentDir = Split-Path -Parent $OutputPath
                    if ($parentDir -and !(Test-Path $parentDir)) {
                        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
                    }
                    [System.IO.File]::WriteAllText($OutputPath, $jsonOutput, [System.Text.UTF8Encoding]::new($false))
                }
                Write-Output $jsonOutput
                return
            }
        }
    } catch {
        # On cache corruption or read failure, proceed with probe
    }
}

# 3. Perform fresh environment probe
$now = (Get-Date).ToUniversalTime()
$result = [ordered]@{
    timestamp          = $now.ToString("o")
    cached             = $false
    cache_expires_at   = $now.AddHours($MaxAgeHours).ToString("o")
    cache_file         = $CachePath
    platform           = "generic"
    execution_mode     = "sequential_persona"
    cost_efficiency    = $true
    cost_guardrail     = [ordered]@{
        enabled                            = $true
        max_routine_cost_class             = if ($ssot -and $ssot.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.max_cost_class) { $ssot.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.max_cost_class } else { "balanced" }
        flagship_threshold_input_per_m     = if ($ssot -and $ssot.cost_efficiency_policy.cost_guardrail.routine_task_thresholds) { $ssot.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.flagship_cost_threshold_input_per_m } else { 1.50 }
        flagship_threshold_output_per_m    = if ($ssot -and $ssot.cost_efficiency_policy.cost_guardrail.routine_task_thresholds) { $ssot.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.flagship_cost_threshold_output_per_m } else { 8.00 }
        throttle_routine_to_cost_efficient = $true
    }
    supports_subagents  = $false
    supports_hooks      = $false
    detected_models     = @()
    recommended_tiers   = [ordered]@{}
    eco_quality_mapping = [ordered]@{}
}

# 3.1. Probe for Antigravity (agy CLI or Antigravity runtime environment)
$agyCmd = Get-Command agy -ErrorAction SilentlyContinue
$isAntigravityEnv = ($null -ne $agyCmd) -or ($null -ne $env:ANTIGRAVITY_CLI_ALIAS) -or (Test-Path (Join-Path $HOME ".gemini\antigravity")) -or (Test-Path (Join-Path $HOME ".gemini\antigravity-cli"))
if ($isAntigravityEnv) {
    $result.platform = "antigravity"
    $result.execution_mode = "multi_agent"
    $result.supports_subagents = $true
    $result.supports_hooks = $true

    $rawModels = $null
    if ($agyCmd) {
        try {
            $rawModels = & agy models 2>$null
        } catch {
            $rawModels = $null
        }
    }
    if ($rawModels) {
        $modelList = @()
        foreach ($item in $rawModels) {
            foreach ($line in ($item -split "`r?`n")) {
                if ($line -match '^([a-z0-9][a-z0-9._-]+)\s+(.+)$' -and $matches[1] -notin @("Fetching", "ERROR", "Failed")) {
                    $modelList += [ordered]@{
                        id   = $matches[1]
                        name = $matches[2].Trim()
                    }
                }
            }
        }
        $result.detected_models = $modelList
    }

    $result.recommended_tiers = [ordered]@{
        tier_1 = [ordered]@{ model_class = "inherit"; fallback = "flash"; exception_model_class = "pro"; reasoning_effort = "high_extended" }
        tier_2 = [ordered]@{ model_class = "inherit"; fallback = "flash"; exception_model_class = "pro"; reasoning_effort = "high" }
        tier_3 = [ordered]@{ model_class = "inherit"; fallback = "flash"; reasoning_effort = "medium" }
        tier_4 = [ordered]@{ model_class = "flash"; fallback = "flash_lite"; reasoning_effort = "low" }
    }

    if ($modelList -and $modelList.Count -gt 0) {
        $flagshipHigh = ($modelList | Where-Object { $_.id -notmatch '(neon-xhigh|hydrogen-xhigh|carbon-(low|medium|high)|terra-max|argon)' -and ($_.id -match '^(gemini-4-neon-high|gemini-pro-orchestrator-neon|gpt-6\.2-sol-(high|xhigh)|claude-opus-5-5-high)$') } | Select-Object -First 1).id
        if (-not $flagshipHigh) {
            $flagshipHigh = ($modelList | Where-Object { $_.id -notmatch '(neon-xhigh|hydrogen-xhigh|carbon|terra-max|argon)' -and $_.id -match '(neon-high|sol-(high|xhigh)|opus|astra)' } | Select-Object -First 1).id
        }
        $analyticalHigh = ($modelList | Where-Object { $_.id -match '^(gemini-4-hydrogen-high|gemini-4-neon-medium|gpt-6\.2-sol(-medium)?|claude-sonnet.*high)$' } | Select-Object -First 1).id
        if (-not $analyticalHigh) {
            $analyticalHigh = ($modelList | Where-Object { $_.id -notmatch '(carbon|argon|opus|xhigh|astra)' -and $_.id -match '(hydrogen-high|neon-medium|sol-medium|sonnet.*high)' } | Select-Object -First 1).id
        }
        $flashHigh = ($modelList | Where-Object { $_.id -match '((flash|haiku|luna)|(^|[-_])mini).*high' } | Select-Object -First 1).id
        $flashMed = ($modelList | Where-Object { $_.id -match '^(gemini-4-neon-medium|gpt-6\.2-sol(-medium)?|gemini-3\.8-flash-medium|claude-sonnet.*medium)$' } | Select-Object -First 1).id
        if (-not $flashMed) {
            $flashMed = ($modelList | Where-Object { $_.id -notmatch '(argon|carbon)' -and $_.id -match '(neon|sol|flash|sonnet).*medium' } | Select-Object -First 1).id
        }
        $flashLow = ($modelList | Where-Object { $_.id -notmatch '(argon|carbon|terra-max)' -and $_.id -match '(gpt-6\.1-terra-low|gpt-6\.2-sol-low|((flash|hydrogen|haiku|luna)|(^|[-_])mini).*low)' } | Select-Object -First 1).id

        $result.active_model_mapping = [ordered]@{
            tier_1_deep_reasoning = if ($flagshipHigh) { $flagshipHigh } elseif ($flashHigh) { $flashHigh } else { "inherit" }
            tier_2_analytical     = if ($analyticalHigh) { $analyticalHigh } elseif ($flashHigh) { $flashHigh } else { "inherit" }
            tier_3_balanced       = if ($flashMed) { $flashMed } elseif ($flashHigh) { $flashHigh } else { "inherit" }
            tier_4_deterministic  = if ($flashLow) { $flashLow } elseif ($flashMed) { $flashMed } else { "flash" }
        }
    }
    $availableIds = @()
    if ($modelList -and $modelList.Count -gt 0) {
        $availableIds = @($modelList | ForEach-Object { $_.id })
    } elseif ($ssot -and $ssot.platform_preferences.antigravity) {
        $ap = $ssot.platform_preferences.antigravity
        $availableIds = @($ap.tier_1 + $ap.tier_2 + $ap.tier_3 + $ap.tier_4 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    $result.eco_quality_mapping = if ($ssot -and $ssot.cost_efficiency_policy.task_appraisal_and_model_classes.eco_quality_pairs) {
        Build-EcoQualityMapping -Pairs $ssot.cost_efficiency_policy.task_appraisal_and_model_classes.eco_quality_pairs -AvailableIds $availableIds -Platform "antigravity"
    } else { [ordered]@{} }
}
# 3.2. Probe for standalone GitHub Copilot CLI ('copilot') or gh-copilot extension
elseif ((Get-Command copilot -ErrorAction SilentlyContinue) -or ($null -ne $env:COPILOT_CLI) -or (Test-Path (Join-Path $HOME ".copilot")) -or ((Get-Command gh -ErrorAction SilentlyContinue) -and ((& gh extension list 2>$null) -match 'gh-copilot'))) {
    $hasCopilotCli = ($null -ne (Get-Command copilot -ErrorAction SilentlyContinue)) -or ($null -ne $env:COPILOT_CLI) -or (Test-Path (Join-Path $HOME ".copilot"))
    $result.platform = "copilot"
    $result.execution_mode = "compound_execution"
    $result.supports_subagents = $hasCopilotCli
    $result.supports_hooks = $hasCopilotCli

    # Optional 24h-cached online check against GitHub Copilot supported models docs (graceful offline fallback)
    $docsHtml = $null
    if (-not $Offline) {
        try {
            $resp = Invoke-WebRequest -Uri "https://docs.github.com/en/copilot/reference/supported-ai-models" -TimeoutSec 4 -UseBasicParsing -ErrorAction SilentlyContinue
            if ($resp -and $resp.StatusCode -eq 200) {
                $docsHtml = $resp.Content
            }
        } catch {
            $docsHtml = $null
        }
    }

    # Check local Copilot CLI config for any explicit allowed/selected model hints
    $copilotConfigPath = Join-Path $HOME ".copilot\config.json"
    $copilotConfig = $null
    if (Test-Path $copilotConfigPath) {
        try {
            $copilotConfig = [System.IO.File]::ReadAllText($copilotConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        } catch {
            $copilotConfig = $null
        }
    }

    $catalogModels = @()
    if ($ssot -and $ssot.platform_preferences.copilot.model_catalog) {
        foreach ($entry in $ssot.platform_preferences.copilot.model_catalog) {
            $verifiedOnline = $false
            if ($docsHtml) {
                $cleanName = ($entry.name -replace '\s*\([^)]*\)', '').Trim()
                if ($docsHtml -match [regex]::Escape($cleanName) -or $docsHtml -match [regex]::Escape($entry.id)) {
                    $verifiedOnline = $true
                }
            }
            $catalogModels += [ordered]@{
                id                 = $entry.id
                name               = $entry.name
                class              = $entry.class
                input_per_m        = $entry.input_per_m
                output_per_m       = $entry.output_per_m
                cached_input_per_m = $entry.cached_input_per_m
                verified_online    = $verifiedOnline
            }
        }
    }
    $result.detected_models = $catalogModels

    $result.recommended_tiers = [ordered]@{
        tier_1 = [ordered]@{ reasoning_effort = "high"; strategy = "maximum_thinking_or_split_first"; preferred_family = "Split Profile C -> Profile B (Eco: gpt-6.1-terra-medium / Quality: gpt-6.2-sol-medium); unsplit: gpt-6.2-sol-high (<=272k) / gemini-4-neon-high (>272k)" }
        tier_2 = [ordered]@{ reasoning_effort = "medium"; strategy = "distillation_and_review"; preferred_family = "Eco: gemini-4-hydrogen-medium | Quality: gemini-4-hydrogen-high (open/contradictory)" }
        tier_3 = [ordered]@{ reasoning_effort = "medium"; strategy = "verified_feature_sweet_spot"; preferred_family = "Eco: gpt-6.1-terra-medium | Quality: gpt-6.2-sol-medium (<=272k) / gemini-4-neon-medium" }
        tier_4 = [ordered]@{ reasoning_effort = "low"; strategy = "routine_verified"; preferred_family = "Eco: gpt-6.1-terra-low / mai-code-2-flash / claude-haiku-5.5 | Quality: gpt-6.2-sol-low" }
    }

    $availableCopilotIds = @()
    if ($AllowedModels -and $AllowedModels.Count -gt 0) {
        $availableCopilotIds = @($AllowedModels)
    } elseif ($copilotConfig -and $copilotConfig.allowed_models -and $copilotConfig.allowed_models.Count -gt 0) {
        $availableCopilotIds = @($copilotConfig.allowed_models)
    } elseif ($docsHtml) {
        $onlineVerified = @($catalogModels | Where-Object { $_.verified_online } | ForEach-Object { $_.id })
        if ($onlineVerified.Count -gt 0) {
            $availableCopilotIds = $onlineVerified
        }
    }

    $result.eco_quality_mapping = if ($ssot -and $ssot.cost_efficiency_policy.task_appraisal_and_model_classes.eco_quality_pairs) {
        $mapping = Build-EcoQualityMapping -Pairs $ssot.cost_efficiency_policy.task_appraisal_and_model_classes.eco_quality_pairs -AvailableIds $availableCopilotIds -Platform "copilot" -Catalog $ssot.platform_preferences.copilot.model_catalog -TaskCostModel $ssot.cost_efficiency_policy.cost_guardrail.task_cost_model
        $mapping["active_cli_model"] = if ($copilotConfig -and $copilotConfig.model) { $copilotConfig.model } else { $null }
        $mapping["filtered_by_allowlist"] = ($availableCopilotIds.Count -gt 0)
        $mapping
    } else { [ordered]@{} }
}
# 3.3. Generic LLM Fallback
else {
    $result.platform = "generic"
    $result.execution_mode = "sequential_persona"
    $result.supports_subagents = $false
    $result.recommended_tiers = [ordered]@{
        tier_1 = [ordered]@{ reasoning_effort = "high"; strategy = "deep_reasoning" }
        tier_2 = [ordered]@{ reasoning_effort = "high"; strategy = "focused_analysis" }
        tier_3 = [ordered]@{ reasoning_effort = "medium"; strategy = "implementation" }
        tier_4 = [ordered]@{ reasoning_effort = "low"; strategy = "fast_execution" }
    }
}

$jsonOutput = $result | ConvertTo-Json -Depth 5

# 4. Save to persistent cache file
try {
    $cacheParent = Split-Path -Parent $CachePath
    if ($cacheParent -and !(Test-Path $cacheParent)) {
        New-Item -ItemType Directory -Path $cacheParent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($CachePath, $jsonOutput, [System.Text.UTF8Encoding]::new($false))
} catch {
    # If cache directory is unwritable, continue gracefully
}

# 5. Save to explicit OutputPath if requested
if ($OutputPath) {
    $parentDir = Split-Path -Parent $OutputPath
    if ($parentDir -and !(Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($OutputPath, $jsonOutput, [System.Text.UTF8Encoding]::new($false))
}

Write-Output $jsonOutput
