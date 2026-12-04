#!/usr/bin/env bash
# ==============================================================================
# Records structured lifecycle telemetry and phase transitions for ask-skills.
# ==============================================================================
set -euo pipefail

PHASE=""
EVENT=""
STATUS="success"
DURATION_MS=0
PROFILE=""
SESSION_ID=""
DETAILS=""
TELEMETRY_PATH=""
CONTEXT_ACTION=""
ESTIMATED_INPUT_TOKENS=""
IDLE_SECONDS=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --phase|-p)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      PHASE="$2"
      shift 2
      ;;
    --event|-e)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      EVENT="$2"
      shift 2
      ;;
    --status|-s)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      STATUS="$2"
      shift 2
      ;;
    --duration-ms|-d)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      DURATION_MS="$2"
      shift 2
      ;;
    --profile)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      PROFILE="$2"
      shift 2
      ;;
    --session-id)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      SESSION_ID="$2"
      shift 2
      ;;
    --details)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      DETAILS="$2"
      shift 2
      ;;
    --telemetry-path)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      TELEMETRY_PATH="$2"
      shift 2
      ;;
    --context-action)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      CONTEXT_ACTION="$2"
      shift 2
      ;;
    --estimated-input-tokens)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      ESTIMATED_INPUT_TOKENS="$2"
      shift 2
      ;;
    --idle-seconds)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      IDLE_SECONDS="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$PHASE" || -z "$EVENT" ]]; then
  echo "Usage: record-telemetry.sh --phase <phase> --event <event> [options]" >&2
  exit 1
fi

case "$EVENT" in
  phase_start|phase_end|checkpoint|circuit_breaker|anomaly_gate) ;;
  *) echo "Invalid --event '$EVENT'. Allowed: phase_start, phase_end, checkpoint, circuit_breaker, anomaly_gate" >&2; exit 1 ;;
esac

case "$STATUS" in
  running|success|failed|escalated|bypassed) ;;
  *) echo "Invalid --status '$STATUS'. Allowed: running, success, failed, escalated, bypassed" >&2; exit 1 ;;
esac

if ! [[ "$DURATION_MS" =~ ^-?[0-9]+$ ]]; then
  echo "Invalid --duration-ms '$DURATION_MS'. Must be an integer." >&2
  exit 1
fi

if [[ -n "$CONTEXT_ACTION" ]]; then
  case "$CONTEXT_ACTION" in
    keep|compact|clear) ;;
    *) echo "Invalid --context-action '$CONTEXT_ACTION'. Allowed: keep, compact, clear" >&2; exit 1 ;;
  esac
fi

if [[ -n "$ESTIMATED_INPUT_TOKENS" ]] && ! [[ "$ESTIMATED_INPUT_TOKENS" =~ ^[0-9]+$ ]]; then
  echo "Invalid --estimated-input-tokens '$ESTIMATED_INPUT_TOKENS'. Must be a non-negative integer." >&2
  exit 1
fi

if [[ -n "$IDLE_SECONDS" ]] && ! [[ "$IDLE_SECONDS" =~ ^[0-9]+$ ]]; then
  echo "Invalid --idle-seconds '$IDLE_SECONDS'. Must be a non-negative integer." >&2
  exit 1
fi

if [[ -z "$TELEMETRY_PATH" ]]; then
  BASE_DIR="${XDG_CACHE_HOME:-${HOME:-.}/.cache}/agent-skills"
  mkdir -p "$BASE_DIR" 2>/dev/null || true
  TELEMETRY_PATH="${BASE_DIR}/telemetry.jsonl"
else
  mkdir -p "$(dirname "$TELEMETRY_PATH")" 2>/dev/null || true
fi

# Rotate if > 10MB
if [[ -f "$TELEMETRY_PATH" ]]; then
  SIZE=$(wc -c < "$TELEMETRY_PATH" 2>/dev/null | tr -d ' ' || echo 0)
  if (( SIZE > 10485760 )); then
    mv -f "$TELEMETRY_PATH" "${TELEMETRY_PATH}.bak" 2>/dev/null || true
  fi
fi

if [[ -z "$SESSION_ID" ]]; then
  SESSION_ID="${CONVERSATION_ID:-session-$(date +%Y%m%d)}"
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  TIMESTAMP=$("$PY_BIN" -c 'from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.")+f"{datetime.now(timezone.utc).microsecond//1000:03d}Z")' 2>/dev/null || date -u +"%Y-%m-%dT%H:%M:%S.000Z")
  "$PY_BIN" - "$TIMESTAMP" "$SESSION_ID" "$PHASE" "$EVENT" "$STATUS" "$DURATION_MS" "$PROFILE" "$DETAILS" "$TELEMETRY_PATH" "$CONTEXT_ACTION" "$ESTIMATED_INPUT_TOKENS" "$IDLE_SECONDS" << 'EOF' 2>/dev/null || true
import json, sys

timestamp, session_id, phase, event, status, duration_ms, profile, details, telemetry_path, context_action, est_tokens, idle_seconds = sys.argv[1:13]

record = {
    'timestamp': timestamp,
    'session_id': session_id,
    'phase': phase,
    'event': event,
    'status': status,
    'duration_ms': int(duration_ms)
}
if profile:
    record['profile'] = profile
if context_action:
    record['context_action'] = context_action
if est_tokens:
    record['estimated_input_tokens'] = int(est_tokens)
if idle_seconds:
    record['idle_seconds'] = int(idle_seconds)
if details:
    try:
        record['details'] = json.loads(details)
    except Exception:
        record['details'] = details

with open(telemetry_path, 'a', encoding='utf-8') as f:
    f.write(json.dumps(record) + '\n')
EOF
else
  TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%S.000Z")
  tel_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
  }
  EXTRA=""
  [[ -n "$PROFILE" ]] && EXTRA+=",\"profile\":\"$(tel_esc "$PROFILE")\""
  [[ -n "$CONTEXT_ACTION" ]] && EXTRA+=",\"context_action\":\"$(tel_esc "$CONTEXT_ACTION")\""
  [[ -n "$ESTIMATED_INPUT_TOKENS" ]] && EXTRA+=",\"estimated_input_tokens\":$ESTIMATED_INPUT_TOKENS"
  [[ -n "$IDLE_SECONDS" ]] && EXTRA+=",\"idle_seconds\":$IDLE_SECONDS"
  [[ -n "$DETAILS" ]] && EXTRA+=",\"details\":\"$(tel_esc "$DETAILS")\""
  echo "{\"timestamp\":\"$TIMESTAMP\",\"session_id\":\"$(tel_esc "$SESSION_ID")\",\"phase\":\"$(tel_esc "$PHASE")\",\"event\":\"$EVENT\",\"status\":\"$STATUS\",\"duration_ms\":$DURATION_MS$EXTRA}" >> "$TELEMETRY_PATH" 2>/dev/null || true
fi
