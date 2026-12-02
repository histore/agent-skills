#!/usr/bin/env bash
# ==============================================================================
# Displays and summarizes lifecycle telemetry metrics for ask-skills.
# ==============================================================================
set -euo pipefail

LIMIT=25
SESSION_ID=""
JSON_OUTPUT=false
TELEMETRY_PATH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --limit|-l)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      LIMIT="$2"
      shift 2
      ;;
    --session-id|-s)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      SESSION_ID="$2"
      shift 2
      ;;
    --json)
      JSON_OUTPUT=true
      shift
      ;;
    --telemetry-path)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      TELEMETRY_PATH="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if ! [[ "$LIMIT" =~ ^[0-9]+$ ]]; then
  echo "Invalid --limit '$LIMIT'. Must be a non-negative integer." >&2
  exit 1
fi

if [[ -z "$TELEMETRY_PATH" ]]; then
  BASE_DIR="${XDG_CACHE_HOME:-${HOME:-.}/.cache}/agent-skills"
  TELEMETRY_PATH="${BASE_DIR}/telemetry.jsonl"
fi

if [[ ! -f "$TELEMETRY_PATH" ]]; then
  if [[ "$JSON_OUTPUT" == "true" ]]; then
    echo '{"total_records": 0, "records": []}'
  else
    echo "No telemetry records found at: $TELEMETRY_PATH"
  fi
  exit 0
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$TELEMETRY_PATH" "$SESSION_ID" "$LIMIT" "$JSON_OUTPUT" << 'EOF'
import json, sys

telemetry_path = sys.argv[1]
session_id = sys.argv[2]
limit = int(sys.argv[3])
json_output = sys.argv[4] == 'true'

records = []
with open(telemetry_path, 'r', encoding='utf-8') as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            r = json.loads(line)
            if not session_id or r.get('session_id') == session_id:
                records.append(r)
        except Exception:
            pass

recent = records[-limit:] if limit > 0 else []

if json_output:
    print(json.dumps({'total_records': len(records), 'displayed_records': len(recent), 'records': recent}, indent=2))
else:
    print('=============================================')
    print('ask-skills Lifecycle Telemetry Dashboard')
    print(f'Log: {telemetry_path}')
    print(f'Total Records: {len(records)} | Showing: {len(recent)}')
    print('=============================================')
    for r in recent:
        ts = r.get('timestamp') or ''
        phase = r.get('phase') or ''
        ev = r.get('event') or ''
        st = r.get('status') or ''
        dur = r.get('duration_ms')
        dur_val = int(dur) if isinstance(dur, (int, float)) else 0
        prof = r.get('profile') or '-'
        print(f'{ts} | {phase:<22} | {ev:<14} | {st:<10} | {dur_val:>6}ms | {prof}')

    phase_groups = {}
    for r in records:
        dur = r.get('duration_ms')
        if isinstance(dur, (int, float)) and dur > 0:
            p = r.get('phase') or 'unknown'
            phase_groups.setdefault(p, []).append(int(dur))
    if phase_groups:
        print('\n--- Phase Duration Metrics ---')
        print(f"{'Phase':<24} | {'Executions':>10} | {'AvgDurationMs':>13} | {'TotalDurationMs':>15}")
        for p, durs in phase_groups.items():
            avg = round(sum(durs) / len(durs))
            tot = sum(durs)
            print(f'{p:<24} | {len(durs):>10} | {avg:>13} | {tot:>15}')
EOF
else
  echo "python3 required for telemetry display" >&2
  exit 1
fi
