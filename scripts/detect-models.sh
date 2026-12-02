#!/usr/bin/env bash
# ==============================================================================
# detect-models.sh - Probes the AI environment, available models, and optimal
# execution mode. Persists detection results to a cross-session cache with a
# 24-hour TTL (configurable) to eliminate redundant probing.
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SSOT_PATH="$(cd "${SCRIPT_DIR}/.." && pwd)/rules/model-tiers.json"

output_path=""
cache_path=""
max_age_hours=24
force=false
offline=false
allowed_models=()

while [[ "$#" -gt 0 ]]; do
    case $1 in
        -o|--output) output_path="$2"; shift 2 ;;
        -c|--cache-path) cache_path="$2"; shift 2 ;;
        -m|--max-age-hours) max_age_hours="$2"; shift 2 ;;
        -f|--force) force=true; shift ;;
        --offline) offline=true; shift ;;
        --allowed-models)
            IFS=',' read -ra _parts <<< "${2:-}"
            for _p in "${_parts[@]}"; do
                [[ -n "$_p" ]] && allowed_models+=("$_p")
            done
            shift 2
            ;;
        *)
            if [[ -z "$output_path" && ! "$1" =~ ^- ]]; then
                output_path="$1"
            fi
            shift
            ;;
    esac
done

# 1. Determine persistent cache location across sessions & skills
if [[ -z "$cache_path" ]]; then
    base_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}"
    cache_path="$base_cache_dir/agent-skills/model-cache.json"
fi

# 2. Check existing cache unless --force was specified
if [[ "$force" = false && -f "$cache_path" ]]; then
    now_epoch=$(date +%s)
    if stat -c %Y "$cache_path" &>/dev/null; then
        file_epoch=$(stat -c %Y "$cache_path")
    elif stat -f %m "$cache_path" &>/dev/null; then
        file_epoch=$(stat -f %m "$cache_path")
    else
        file_epoch=0
    fi

    age_seconds=$((now_epoch - file_epoch))
    max_age_seconds=$((max_age_hours * 3600))

    if [[ "$age_seconds" -ge 0 && "$age_seconds" -lt "$max_age_seconds" ]]; then
        if command -v jq &>/dev/null; then
            cached_output=$(jq --arg cache_file "$cache_path" '. + {cached: true, cache_file: $cache_file}' "$cache_path" 2>/dev/null || sed 's/"cached": false/"cached": true/' "$cache_path")
        else
            cached_output=$(sed 's/"cached": false/"cached": true/' "$cache_path")
        fi

        if [[ -n "$output_path" ]]; then
            mkdir -p "$(dirname "$output_path")"
            echo "$cached_output" > "$output_path"
        fi
        echo "$cached_output"
        exit 0
    fi
fi

# 3. Resolve dynamic SSOT thresholds
max_cost_class="balanced"
thresh_in="1.50"
thresh_out="8.00"
if [[ -f "$SSOT_PATH" ]]; then
    if command -v jq &>/dev/null; then
        max_cost_class=$(jq -r '.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.max_cost_class // "balanced"' "$SSOT_PATH" 2>/dev/null || echo "balanced")
        thresh_in=$(jq -r '.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.flagship_cost_threshold_input_per_m // 1.50' "$SSOT_PATH" 2>/dev/null || echo "1.50")
        thresh_out=$(jq -r '.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.flagship_cost_threshold_output_per_m // 8.00' "$SSOT_PATH" 2>/dev/null || echo "8.00")
    elif command -v python3 &>/dev/null; then
        read -r max_cost_class thresh_in thresh_out < <(python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    rt = d["cost_efficiency_policy"]["cost_guardrail"]["routine_task_thresholds"]
    print(rt.get("max_cost_class", "balanced"), rt.get("flagship_cost_threshold_input_per_m", 1.50), rt.get("flagship_cost_threshold_output_per_m", 8.00))
except Exception:
    print("balanced 1.50 8.00")
' "$SSOT_PATH" 2>/dev/null || echo "balanced 1.50 8.00")
    fi
fi

# 4. Perform fresh environment probe
timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

if command -v agy &>/dev/null || [[ -n "${ANTIGRAVITY_CLI_ALIAS:-}" ]] || [[ -d "$HOME/.gemini/antigravity" ]] || [[ -d "$HOME/.gemini/antigravity-cli" ]]; then
    platform="antigravity"
    execution_mode="multi_agent"
    supports_subagents=true

    models_json="[]"
    raw_models=""
    t1="inherit"
    t2="inherit"
    t3="inherit"
    t4="flash"
    if command -v agy &>/dev/null; then
        if command -v timeout >/dev/null 2>&1; then
            raw_models=$(timeout 3 agy models 2>/dev/null || true)
        else
            raw_models=$(agy models 2>/dev/null || true)
        fi
    fi
    if [[ -n "$raw_models" ]]; then
        models_array=()
        while IFS= read -r line; do
            if [[ "$line" =~ ^([a-z0-9][a-z0-9._-]+)[[:space:]]+(.+)$ ]] && [[ "${BASH_REMATCH[1]}" != "Fetching" && "${BASH_REMATCH[1]}" != "ERROR" && "${BASH_REMATCH[1]}" != "Failed" ]]; then
                m_id="${BASH_REMATCH[1]}"
                m_name="${BASH_REMATCH[2]}"
                models_array+=("{\"id\":\"$m_id\",\"name\":\"$m_name\"}")
            fi
        done <<< "$raw_models"

        if [ ${#models_array[@]} -gt 0 ]; then
            models_json="["$(IFS=,; echo "${models_array[*]}")"]"
        fi
        flagship_high=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(neon-xhigh|hydrogen-xhigh|carbon-(low|medium|high)|terra-max|argon)' | grep -E '^(gemini-4-neon-high|gemini-pro-orchestrator-neon|gpt-6\.2-sol-(high|xhigh)|claude-opus-5-5-high)$' | head -n1 || true)
        if [[ -z "$flagship_high" ]]; then
            flagship_high=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(neon-xhigh|hydrogen-xhigh|carbon|terra-max|argon)' | grep -E '(neon-high|sol-(high|xhigh)|opus|astra)' | head -n1 || true)
        fi
        analytical_high=$(echo "$raw_models" | awk '{print $1}' | grep -E '^(gemini-4-hydrogen-high|gemini-4-neon-medium|gpt-6\.2-sol(-medium)?|claude-sonnet.*high)$' | head -n1 || true)
        if [[ -z "$analytical_high" ]]; then
            analytical_high=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(carbon|argon|opus|xhigh|astra)' | grep -E '(hydrogen-high|neon-medium|sol-medium|sonnet.*high)' | head -n1 || true)
        fi
        flash_high=$(echo "$raw_models" | awk '{print $1}' | grep -E '(flash|haiku|mini|luna).*high' | head -n1 || true)
        flash_med=$(echo "$raw_models" | awk '{print $1}' | grep -E '^(gemini-4-neon-medium|gpt-6\.2-sol(-medium)?|gemini-3\.8-flash-medium|claude-sonnet.*medium)$' | head -n1 || true)
        if [[ -z "$flash_med" ]]; then
            flash_med=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(argon|carbon)' | grep -E '(neon|sol|flash|sonnet).*medium' | head -n1 || true)
        fi
        flash_low=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(argon|carbon|terra-max)' | grep -E '(gpt-6\.1-terra-low|gpt-6\.2-sol-low|(flash|hydrogen|haiku|mini|luna).*low)' | head -n1 || true)

        t1="${flagship_high:-${flash_high:-inherit}}"
        t2="${analytical_high:-${flash_high:-inherit}}"
        t3="${flash_med:-${flash_high:-inherit}}"
        t4="${flash_low:-${flash_med:-flash}}"
    fi

    agy_eco_distill="gemini-4-hydrogen-medium"
    agy_qual_distill="gemini-4-hydrogen-high"
    agy_eco_a="flash"
    agy_qual_a="inherit"
    agy_eco_b="flash"
    agy_qual_b="gemini-4-neon-medium"
    agy_qual_c="gemini-4-neon-high"
    agy_qual_c272="gemini-4-neon-high"
    if [[ -n "$raw_models" ]] && command -v python3 &>/dev/null; then
        read -r agy_eco_distill agy_qual_distill agy_eco_a agy_qual_a agy_eco_b agy_qual_b agy_qual_c agy_qual_c272 < <(python3 -c '
import json, sys
avail = [x["id"] for x in json.loads(sys.argv[1])]
def pick(cands, default):
    for c in cands:
        for a in avail:
            if a.lower() == c.lower():
                return a
    return default
print(
    pick(["gemini-4-hydrogen-medium", "gemini-3.8-flash-medium", "flash"], "flash"),
    pick(["gemini-4-hydrogen-high", "gemini-4-neon-medium", "inherit"], "inherit"),
    pick(["gemini-3.8-flash-low", "flash"], "flash"),
    pick(["gemini-4-neon-medium", "inherit"], "inherit"),
    pick(["gemini-3.8-flash-medium", "flash"], "flash"),
    pick(["gemini-4-neon-medium", "claude-sonnet-5-5-medium", "inherit"], "inherit"),
    pick(["gemini-4-neon-high", "claude-opus-5-5-high", "pro"], "pro"),
    pick(["gemini-4-neon-high", "gemini-pro-orchestrator-neon", "pro"], "pro"),
)
' "$models_json" 2>/dev/null || echo "$agy_eco_distill $agy_qual_distill $agy_eco_a $agy_qual_a $agy_eco_b $agy_qual_b $agy_qual_c $agy_qual_c272")
    fi

    json_output=$(cat <<EOF
{
  "timestamp": "$timestamp",
  "cached": false,
  "cache_file": "$cache_path",
  "platform": "$platform",
  "execution_mode": "$execution_mode",
  "cost_efficiency": true,
  "cost_guardrail": {
    "enabled": true,
    "max_routine_cost_class": "$max_cost_class",
    "flagship_threshold_input_per_m": $thresh_in,
    "flagship_threshold_output_per_m": $thresh_out,
    "throttle_routine_to_cost_efficient": true
  },
  "supports_subagents": $supports_subagents,
  "supports_hooks": true,
  "detected_models": $models_json,
  "recommended_tiers": {
    "tier_1": { "model_class": "inherit", "fallback": "flash", "exception_model_class": "pro", "reasoning_effort": "high_extended" },
    "tier_2": { "model_class": "inherit", "fallback": "flash", "exception_model_class": "pro", "reasoning_effort": "high" },
    "tier_3": { "model_class": "inherit", "fallback": "flash", "reasoning_effort": "medium" },
    "tier_4": { "model_class": "flash", "fallback": "flash_lite", "reasoning_effort": "low" }
  },
  "active_model_mapping": {
    "tier_1_deep_reasoning": "$t1",
    "tier_2_analytical": "$t2",
    "tier_3_balanced": "$t3",
    "tier_4_deterministic": "$t4"
  },
  "eco_quality_mapping": {
    "distillation_and_spec": { "eco": "$agy_eco_distill", "quality": "$agy_qual_distill" },
    "profile_a": { "eco": "$agy_eco_a", "quality": "$agy_qual_a" },
    "profile_b": { "eco": "$agy_eco_b", "quality": "$agy_qual_b" },
    "profile_c": { "eco": "Split into Profile B phases + $agy_eco_b / $agy_qual_b", "quality": "$agy_qual_c", "quality_above_272k": "$agy_qual_c272" }
  }
}
EOF
)

elif command -v copilot &>/dev/null || [[ -n "${COPILOT_CLI:-}" ]] || [[ -d "$HOME/.copilot" ]] || (command -v gh &>/dev/null && gh extension list 2>/dev/null | grep -q 'gh-copilot'); then
    copilot_cli_active=false
    if command -v copilot &>/dev/null || [[ -n "${COPILOT_CLI:-}" ]] || [[ -d "$HOME/.copilot" ]]; then
        copilot_cli_active=true
    fi

    docs_html=""
    if [[ "$offline" = false ]] && command -v curl &>/dev/null; then
        docs_html=$(curl -fsSL --max-time 4 "https://docs.github.com/en/copilot/reference/supported-ai-models" 2>/dev/null || true)
    fi

    copilot_json_py=""
    if command -v python3 &>/dev/null && [[ -f "$SSOT_PATH" ]]; then
        allowed_csv=$(IFS=','; echo "${allowed_models[*]}")
        copilot_json_py=$(DOCS_HTML="$docs_html" python3 -c '
import json, os, re, sys

ssot_path, copilot_cfg_path, allowed_csv = sys.argv[1], sys.argv[2], sys.argv[3]
docs_html = os.environ.get("DOCS_HTML", "")
ssot = json.load(open(ssot_path, encoding="utf-8"))
cop_prefs = ssot.get("platform_preferences", {}).get("copilot", {})
catalog = cop_prefs.get("model_catalog", [])
tcm = ssot.get("cost_efficiency_policy", {}).get("cost_guardrail", {}).get("task_cost_model", {})
pairs = ssot.get("cost_efficiency_policy", {}).get("task_appraisal_and_model_classes", {}).get("eco_quality_pairs", {})

cfg = {}
if os.path.isfile(copilot_cfg_path):
    try:
        cfg = json.load(open(copilot_cfg_path, encoding="utf-8"))
    except Exception:
        cfg = {}

detected = []
for e in catalog:
    clean_name = re.sub(r"\s*\([^)]*\)", "", e.get("name", "")).strip()
    verified = False
    if docs_html and (clean_name in docs_html or e.get("id", "") in docs_html):
        verified = True
    detected.append({
        "id": e.get("id"),
        "name": e.get("name"),
        "class": e.get("class"),
        "input_per_m": e.get("input_per_m"),
        "output_per_m": e.get("output_per_m"),
        "cached_input_per_m": e.get("cached_input_per_m"),
        "verified_online": verified,
    })

avail = [x for x in allowed_csv.split(",") if x] if allowed_csv else []
if not avail and isinstance(cfg.get("allowed_models"), list) and cfg["allowed_models"]:
    avail = [str(x) for x in cfg["allowed_models"]]
elif not avail and docs_html:
    online = [m["id"] for m in detected if m["verified_online"]]
    if online:
        avail = online

def est_cost(entry, profile, mults, is_eco):
    passes = float(profile["eco_expected_passes"] if is_eco else profile["quality_expected_passes"])
    effort = str(entry.get("effort") or "medium")
    eff_mult = float(mults.get(effort, 1.0))
    in_rate = float(entry["input_per_m"])
    cached_rate = float(entry["cached_input_per_m"]) if entry.get("cached_input_per_m") is not None else round(in_rate * 0.1, 4)
    out_rate = float(entry["output_per_m"])
    uncached_cost = (float(profile["uncached_input_k"]) / 1000.0) * in_rate
    cached_cost = (float(profile["cached_input_k"]) / 1000.0) * cached_rate * max(1.0, passes)
    output_cost = (float(profile["output_k"]) / 1000.0) * out_rate * eff_mult * passes
    return round(uncached_cost + cached_cost + output_cost, 4)

def select_pair(task_class):
    prof = tcm.get("task_class_profiles", {}).get(task_class)
    if not prof or not catalog:
        return None
    mults = tcm.get("effort_output_multipliers", {})
    qual = [e for e in catalog if task_class in (e.get("capability_classes") or []) and (not avail or e["id"] in avail)]
    if not qual:
        return None
    eco_pick = min(qual, key=lambda e: est_cost(e, prof, mults, True))
    q_pool = [e for e in qual if e.get("class") != "eco"] or qual
    q_pick = min(q_pool, key=lambda e: est_cost(e, prof, mults, False))
    return {
        "eco": eco_pick["id"],
        "eco_est_task_cost_usd": est_cost(eco_pick, prof, mults, True),
        "quality": q_pick["id"],
        "quality_est_task_cost_usd": est_cost(q_pick, prof, mults, False),
    }

d_pair = select_pair("distillation_and_spec") or {"eco": pairs["distillation_and_spec"]["eco"], "quality": pairs["distillation_and_spec"]["quality"]}
a_pair = select_pair("profile_a") or {"eco": pairs["profile_a"]["eco"], "quality": pairs["profile_a"]["quality"]}
b_pair = select_pair("profile_b") or {"eco": pairs["profile_b"]["eco"], "quality": pairs["profile_b"]["quality"]}
c_pair = select_pair("profile_c")
c_qual = c_pair["quality"] if c_pair else pairs["profile_c"]["quality"]
c_272 = pairs["profile_c"].get("quality_above_272k", "gemini-4-neon-high")
eco_map = {
    "ranking_strategy": "capability_class_first_then_estimated_task_cost",
    "distillation_and_spec": d_pair,
    "profile_a": a_pair,
    "profile_b": b_pair,
    "profile_c": {
        "eco": "Split into Profile B phases + {} / {}".format(b_pair["eco"], b_pair["quality"]),
        "quality": c_qual,
        "quality_est_task_cost_usd": c_pair["quality_est_task_cost_usd"] if c_pair else None,
        "quality_above_272k": c_272,
    },
    "active_cli_model": cfg.get("model"),
    "filtered_by_allowlist": len(avail) > 0,
}
print(json.dumps({"detected_models": detected, "eco_quality_mapping": eco_map}, indent=2))
' "$SSOT_PATH" "$HOME/.copilot/config.json" "$allowed_csv" 2>/dev/null || true)
    fi

    if [[ -n "$copilot_json_py" ]]; then
        detected_models_block=$(echo "$copilot_json_py" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["detected_models"]))')
        eco_map_block=$(echo "$copilot_json_py" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["eco_quality_mapping"]))')
    else
        detected_models_block="[]"
        eco_map_block='{"ranking_strategy":"capability_class_first_then_estimated_task_cost","distillation_and_spec":{"eco":"gemini-4-hydrogen-medium","quality":"gemini-4-hydrogen-high"},"profile_a":{"eco":"gpt-6.1-terra-low","quality":"gpt-6.2-sol-medium"},"profile_b":{"eco":"gpt-6.1-terra-medium","quality":"gpt-6.2-sol-medium"},"profile_c":{"eco":"Split into Profile B phases + gpt-6.1-terra-medium / gpt-6.2-sol-medium","quality":"gpt-6.2-sol-high","quality_above_272k":"gemini-4-neon-high"}}'
    fi

    json_output=$(cat <<EOF
{
  "timestamp": "$timestamp",
  "cached": false,
  "cache_file": "$cache_path",
  "platform": "copilot",
  "execution_mode": "compound_execution",
  "cost_efficiency": true,
  "cost_guardrail": {
    "enabled": true,
    "max_routine_cost_class": "$max_cost_class",
    "flagship_threshold_input_per_m": $thresh_in,
    "flagship_threshold_output_per_m": $thresh_out,
    "throttle_routine_to_cost_efficient": true
  },
  "supports_subagents": $copilot_cli_active,
  "supports_hooks": $copilot_cli_active,
  "detected_models": $detected_models_block,
  "recommended_tiers": {
    "tier_1": { "reasoning_effort": "high", "strategy": "maximum_thinking_or_split_first", "preferred_family": "Split Profile C -> Profile B (Eco: gpt-6.1-terra-medium / Quality: gpt-6.2-sol-medium); unsplit: gpt-6.2-sol-high (<=272k) / gemini-4-neon-high (>272k)" },
    "tier_2": { "reasoning_effort": "medium", "strategy": "distillation_and_review", "preferred_family": "Eco: gemini-4-hydrogen-medium | Quality: gemini-4-hydrogen-high (open/contradictory)" },
    "tier_3": { "reasoning_effort": "medium", "strategy": "verified_feature_sweet_spot", "preferred_family": "Eco: gpt-6.1-terra-medium | Quality: gpt-6.2-sol-medium (<=272k) / gemini-4-neon-medium" },
    "tier_4": { "reasoning_effort": "low", "strategy": "routine_verified", "preferred_family": "Eco: gpt-6.1-terra-low / mai-code-2-flash / claude-haiku-5.5 | Quality: gpt-6.2-sol-low" }
  },
  "eco_quality_mapping": $eco_map_block
}
EOF
)

else
    json_output=$(cat <<EOF
{
  "timestamp": "$timestamp",
  "cached": false,
  "cache_file": "$cache_path",
  "platform": "generic",
  "execution_mode": "sequential_persona",
  "cost_efficiency": true,
  "cost_guardrail": {
    "enabled": true,
    "max_routine_cost_class": "$max_cost_class",
    "flagship_threshold_input_per_m": $thresh_in,
    "flagship_threshold_output_per_m": $thresh_out,
    "throttle_routine_to_cost_efficient": true
  },
  "supports_subagents": false,
  "supports_hooks": false,
  "detected_models": [],
  "recommended_tiers": {
    "tier_1": { "reasoning_effort": "high", "strategy": "deep_reasoning" },
    "tier_2": { "reasoning_effort": "high", "strategy": "focused_analysis" },
    "tier_3": { "reasoning_effort": "medium", "strategy": "implementation" },
    "tier_4": { "reasoning_effort": "low", "strategy": "fast_execution" }
  },
  "eco_quality_mapping": {}
}
EOF
)
fi

# 5. Save to persistent cache file
mkdir -p "$(dirname "$cache_path")" 2>/dev/null || true
echo "$json_output" > "$cache_path" 2>/dev/null || true

# 6. Save to explicit output_path if requested
if [[ -n "$output_path" ]]; then
    mkdir -p "$(dirname "$output_path")"
    echo "$json_output" > "$output_path"
fi

echo "$json_output"
