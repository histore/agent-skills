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

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
    PY_BIN="python"
fi

dm_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

# 1. Determine persistent cache location across sessions & skills
if [[ -z "$cache_path" ]]; then
    base_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}"
    cache_path="$base_cache_dir/agent-skills/model-cache.json"
fi

# 2. Check existing cache unless --force was specified
if [[ "$force" = false && -f "$cache_path" ]]; then
    cached_output=""
    if [[ -n "$PY_BIN" ]]; then
        cached_output=$("$PY_BIN" - "$cache_path" "$max_age_hours" << 'PYEOF' 2>/dev/null || true
import json, sys
from datetime import datetime, timedelta, timezone

cache_path, max_age_h = sys.argv[1], int(sys.argv[2])
try:
    with open(cache_path, "r", encoding="utf-8") as f:
        obj = json.load(f)
    ts_str = obj.get("timestamp")
    if not ts_str:
        sys.exit(1)
    ts_norm = ts_str.replace("Z", "+00:00")
    cache_dt = datetime.fromisoformat(ts_norm)
    if cache_dt.tzinfo is None:
        cache_dt = cache_dt.replace(tzinfo=timezone.utc)
    now_dt = datetime.now(timezone.utc)
    age_h = (now_dt - cache_dt).total_seconds() / 3600.0
    if 0 <= age_h < max_age_h:
        obj["cached"] = True
        obj["cached_at"] = ts_str
        obj["cache_expires_at"] = (cache_dt + timedelta(hours=max_age_h)).isoformat().replace("+00:00", "Z")
        obj["cache_file"] = cache_path
        print(json.dumps(obj, indent=2))
except Exception:
    sys.exit(1)
PYEOF
        )
    fi
    if [[ -z "$cached_output" ]]; then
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
                cached_output=$(jq --arg cache_file "$cache_path" '. + {cached: true, cached_at: .timestamp, cache_file: $cache_file}' "$cache_path" 2>/dev/null || sed 's/"cached": false/"cached": true/' "$cache_path")
            else
                cached_output=$(sed 's/"cached": false/"cached": true/' "$cache_path")
            fi
        fi
    fi

    if [[ -n "$cached_output" ]]; then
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
    elif [[ -n "$PY_BIN" ]]; then
        read -r max_cost_class thresh_in thresh_out < <("$PY_BIN" -c '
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
if [[ -n "$PY_BIN" ]]; then
    read -r timestamp cache_expires_at < <("$PY_BIN" -c '
import sys
from datetime import datetime, timedelta, timezone
now = datetime.now(timezone.utc)
exp = now + timedelta(hours=int(sys.argv[1]))
print(now.isoformat().replace("+00:00", "Z"), exp.isoformat().replace("+00:00", "Z"))
' "$max_age_hours" 2>/dev/null || echo "$(date -u +"%Y-%m-%dT%H:%M:%SZ") $(date -u +"%Y-%m-%dT%H:%M:%SZ")")
else
    timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    cache_expires_at="$timestamp"
fi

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
                m_name="${m_name#"${m_name%%[![:space:]]*}"}"
                m_name="${m_name%"${m_name##*[![:space:]]}"}"
                models_array+=("{\"id\":\"$(dm_json_esc "$m_id")\",\"name\":\"$(dm_json_esc "$m_name")\"}")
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
        flash_high=$(echo "$raw_models" | awk '{print $1}' | grep -E '((flash|haiku|luna)|(^|[-_])mini).*high' | head -n1 || true)
        flash_med=$(echo "$raw_models" | awk '{print $1}' | grep -E '^(gemini-4-neon-medium|gpt-6\.2-sol(-medium)?|gemini-3\.8-flash-medium|claude-sonnet.*medium)$' | head -n1 || true)
        if [[ -z "$flash_med" ]]; then
            flash_med=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(argon|carbon)' | grep -E '(neon|sol|flash|sonnet).*medium' | head -n1 || true)
        fi
        flash_low=$(echo "$raw_models" | awk '{print $1}' | grep -Ev '(argon|carbon|terra-max)' | grep -E '(gpt-6\.1-terra-low|gpt-6\.2-sol-low|((flash|hydrogen|haiku|luna)|(^|[-_])mini).*low)' | head -n1 || true)

        t1="${flagship_high:-${flash_high:-inherit}}"
        t2="${analytical_high:-${flash_high:-inherit}}"
        t3="${flash_med:-${flash_high:-inherit}}"
        t4="${flash_low:-${flash_med:-flash}}"
    fi

    agy_eco_map="{}"
    if [[ -f "$SSOT_PATH" && -n "$PY_BIN" ]]; then
        agy_eco_map=$("$PY_BIN" - "$SSOT_PATH" "$models_json" << 'PYEOF' 2>/dev/null || echo "{}"
import json, sys
try:
    ssot = json.load(open(sys.argv[1], encoding="utf-8"))
    pairs = ssot.get("cost_efficiency_policy", {}).get("task_appraisal_and_model_classes", {}).get("eco_quality_pairs", {})
    if not pairs:
        print("{}")
        sys.exit(0)
    avail = [x["id"] for x in json.loads(sys.argv[2])]
    if not avail:
        agy_prefs = ssot.get("platform_preferences", {}).get("antigravity", {})
        for tk in ("tier_1", "tier_2", "tier_3", "tier_4"):
            avail.extend([str(m) for m in (agy_prefs.get(tk) or []) if m])
    def resolve_avail(cands, default_fb):
        clean = [c for c in cands if c and str(c).strip()]
        if not avail:
            return clean[0] if clean else default_fb
        for c in clean:
            for a in avail:
                if a.lower() == str(c).lower():
                    return a
        return default_fb if default_fb else avail[0]
    eco_distill = resolve_avail([pairs.get("distillation_and_spec", {}).get("eco"), "gemini-4-hydrogen-medium", "gemini-3.8-flash-medium", "flash"], "flash")
    qual_distill = resolve_avail([pairs.get("distillation_and_spec", {}).get("quality"), "gemini-4-neon-medium", "inherit"], "inherit")
    eco_a = resolve_avail([pairs.get("profile_a", {}).get("eco"), "gpt-6.2-sol-low", "gemini-4-hydrogen-low", "gemini-3.8-flash-low", "flash"], "flash")
    qual_a = resolve_avail([pairs.get("profile_a", {}).get("quality"), "gemini-4-neon-medium", "inherit"], "inherit")
    eco_b = resolve_avail([pairs.get("profile_b", {}).get("eco"), "gpt-6.2-sol-low", "gemini-4-hydrogen-medium", "gemini-3.8-flash-medium", "flash"], "flash")
    qual_b = resolve_avail([pairs.get("profile_b", {}).get("quality"), "gemini-4-neon-medium", "claude-sonnet-5-5-medium", "inherit"], "inherit")
    qual_c = resolve_avail([pairs.get("profile_c", {}).get("quality"), "gemini-4-neon-high", "claude-opus-5-5-high", "pro"], "pro")
    qual_c272 = resolve_avail([pairs.get("profile_c", {}).get("quality_above_272k"), "gemini-pro-orchestrator-neon", "pro"], "pro")
    print(json.dumps({
        "distillation_and_spec": {"eco": eco_distill, "quality": qual_distill},
        "profile_a": {"eco": eco_a, "quality": qual_a},
        "profile_b": {"eco": eco_b, "quality": qual_b},
        "profile_c": {"eco": f"Split into Profile B phases + {eco_b} / {qual_b}", "quality": qual_c, "quality_above_272k": qual_c272},
    }))
except Exception:
    print("{}")
PYEOF
        )
    fi

    json_output=$(cat <<EOF
{
  "timestamp": "$timestamp",
  "cached": false,
  "cache_expires_at": "$cache_expires_at",
  "cache_file": "$(dm_json_esc "$cache_path")",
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
  "eco_quality_mapping": $agy_eco_map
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
    if [[ -n "$PY_BIN" && -f "$SSOT_PATH" ]]; then
        allowed_csv=$(IFS=','; echo "${allowed_models[*]}")
        copilot_json_py=$(DOCS_HTML="$docs_html" "$PY_BIN" -c '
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

def resolve_avail(cands, default_fb):
    clean = [c for c in cands if c and str(c).strip()]
    if not avail:
        return clean[0] if clean else default_fb
    for c in clean:
        for a in avail:
            if a.lower() == str(c).lower():
                return a
    return default_fb if default_fb else avail[0]

d_pair = select_pair("distillation_and_spec") or {
    "eco": resolve_avail([pairs["distillation_and_spec"]["eco"], "gpt-6.1-terra-medium"], pairs["distillation_and_spec"]["eco"]),
    "quality": resolve_avail([pairs["distillation_and_spec"]["quality"], "gpt-6.2-sol-medium"], pairs["distillation_and_spec"]["quality"]),
}
a_pair = select_pair("profile_a") or {
    "eco": resolve_avail([pairs["profile_a"]["eco"], "gpt-6.2-sol-low", "claude-haiku-5.5"], pairs["profile_a"]["eco"]),
    "quality": resolve_avail([pairs["profile_a"]["quality"], "claude-sonnet-5.5"], pairs["profile_a"]["quality"]),
}
b_pair = select_pair("profile_b") or {
    "eco": resolve_avail([pairs["profile_b"]["eco"], "gpt-6.2-sol-low", "mai-code-2"], pairs["profile_b"]["eco"]),
    "quality": resolve_avail([pairs["profile_b"]["quality"], "gemini-4-neon-medium", "claude-sonnet-5.5"], pairs["profile_b"]["quality"]),
}
c_pair = select_pair("profile_c")
c_qual = c_pair["quality"] if c_pair else resolve_avail([pairs["profile_c"]["quality"], "gemini-4-neon-high", "claude-opus-5.5"], pairs["profile_c"]["quality"])
c_272 = resolve_avail([pairs["profile_c"].get("quality_above_272k"), "gemini-4-neon-high"], pairs["profile_c"].get("quality_above_272k", "gemini-4-neon-high"))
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
        detected_models_block=$(echo "$copilot_json_py" | "$PY_BIN" -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["detected_models"]))')
        eco_map_block=$(echo "$copilot_json_py" | "$PY_BIN" -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["eco_quality_mapping"]))')
    else
        detected_models_block="[]"
        eco_map_block="{}"
    fi

    json_output=$(cat <<EOF
{
  "timestamp": "$timestamp",
  "cached": false,
  "cache_expires_at": "$cache_expires_at",
  "cache_file": "$(dm_json_esc "$cache_path")",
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
  "cache_expires_at": "$cache_expires_at",
  "cache_file": "$(dm_json_esc "$cache_path")",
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
