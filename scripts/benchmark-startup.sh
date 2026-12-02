#!/usr/bin/env bash
# ==============================================================================
# Deterministic benchmark tool measuring application startup times.
# ==============================================================================
set -euo pipefail

REPO_ROOT=""
EXECUTABLE_PATH=""
ITERATIONS=3
TIMEOUT_SECONDS=15
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-root|-r)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      REPO_ROOT="$2"
      shift 2
      ;;
    --repo-root=*|-r=*)
      REPO_ROOT="${1#*=}"
      shift
      ;;
    --exec|-e)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      EXECUTABLE_PATH="$2"
      shift 2
      ;;
    --exec=*|-e=*)
      EXECUTABLE_PATH="${1#*=}"
      shift
      ;;
    --iterations|-i)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      ITERATIONS="$2"
      shift 2
      ;;
    --iterations=*|-i=*)
      ITERATIONS="${1#*=}"
      shift
      ;;
    --timeout|-t)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      TIMEOUT_SECONDS="$2"
      shift 2
      ;;
    --timeout=*|-t=*)
      TIMEOUT_SECONDS="${1#*=}"
      shift
      ;;
    --json|-j)
      JSON_OUTPUT=true
      shift
      ;;
    -*)
      shift
      ;;
    *)
      if [[ -z "$REPO_ROOT" ]]; then
        REPO_ROOT="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$REPO_ROOT" ]]; then
  SUPERPROJECT=$(git rev-parse --show-superproject-working-tree 2>/dev/null || true)
  if [[ -n "$SUPERPROJECT" ]]; then
    REPO_ROOT="$SUPERPROJECT"
  else
    TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null || true)
    if [[ -n "$TOPLEVEL" ]]; then
      REPO_ROOT="$TOPLEVEL"
      if [[ "$REPO_ROOT" =~ /(_agents|\.agents)$ ]]; then
        REPO_ROOT="$(dirname "$REPO_ROOT")"
      fi
    else
      REPO_ROOT="$(pwd)"
    fi
  fi
fi

if ! [[ "$ITERATIONS" =~ ^[0-9]+$ ]] || [[ "$ITERATIONS" -lt 1 ]]; then
  ITERATIONS=3
fi
if ! [[ "$TIMEOUT_SECONDS" =~ ^[0-9]+$ ]] || [[ "$TIMEOUT_SECONDS" -lt 1 ]]; then
  TIMEOUT_SECONDS=15
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -z "$EXECUTABLE_PATH" ]]; then
  CANDIDATES=()
  for dir_hint in "${REPO_ROOT}/publish" "${REPO_ROOT}/bin" "${REPO_ROOT}/target/release"; do
    if [[ -d "$dir_hint" ]]; then
      while IFS= read -r -d '' cand; do
        CANDIDATES+=("$cand")
      done < <(find "$dir_hint" -type f -executable -not -path '*testhost*' -not -name '*.sh' -not -name '*.ps1' -not -name '*.py' -print0 2>/dev/null || true)
    fi
  done
  while IFS= read -r -d '' cand; do
    CANDIDATES+=("$cand")
  done < <(find "$REPO_ROOT" -maxdepth 6 -type f -executable \
    -not -path '*/.git/*' -not -path '*/_agents/*' -not -path '*/.agents/*' \
    -not -path '*/node_modules/*' -not -path '*/obj/*' -not -path '*testhost*' \
    -not -name '*.sh' -not -name '*.ps1' -not -name '*.py' -print0 2>/dev/null || true)
  if [[ ${#CANDIDATES[@]} -gt 0 ]]; then
    if [[ -n "$PY_BIN" ]]; then
      EXECUTABLE_PATH=$("$PY_BIN" -c 'import os,sys; cs=[p for p in sys.argv[1:] if os.path.isfile(p)]; print(max(cs, key=os.path.getmtime) if cs else "")' "${CANDIDATES[@]}" 2>/dev/null || true)
    else
      EXECUTABLE_PATH=$(ls -1t "${CANDIDATES[@]}" 2>/dev/null | head -n 1 || true)
    fi
  fi
fi

if [[ -z "$EXECUTABLE_PATH" || ! -f "$EXECUTABLE_PATH" ]]; then
  if [[ "$JSON_OUTPUT" == "true" ]]; then
    echo '{"status":"skipped","message":"Executable not found. Build the project first.","executable":null}'
  else
    echo "Benchmark Startup: SKIPPED (No executable found in $REPO_ROOT. Please build the project first.)"
  fi
  exit 0
fi

if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$EXECUTABLE_PATH" "$ITERATIONS" "$TIMEOUT_SECONDS" "$JSON_OUTPUT" << 'PYEOF'
import json, os, shutil, subprocess, sys, time

exe_path = os.path.abspath(sys.argv[1])
iterations = int(sys.argv[2])
timeout_sec = int(sys.argv[3])
json_out = sys.argv[4] == 'true'
exe_name = os.path.basename(exe_path)
work_dir = os.path.dirname(exe_path) or '.'
has_xdotool = shutil.which('xdotool') is not None

runs = []
for i in range(1, iterations + 1):
    start = time.perf_counter()
    proc = None
    ready_ms = 0
    timed_out = False
    try:
        proc = subprocess.Popen([exe_path], cwd=work_dir, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + timeout_sec
        while time.monotonic() < deadline:
            time.sleep(0.05)
            if proc.poll() is not None:
                ready_ms = int(round((time.perf_counter() - start) * 1000))
                break
            if has_xdotool:
                xd = subprocess.run(['xdotool', 'search', '--pid', str(proc.pid)], capture_output=True)
                if xd.returncode == 0 and xd.stdout.strip():
                    ready_ms = int(round((time.perf_counter() - start) * 1000))
                    break
        if ready_ms == 0 and proc.poll() is None:
            timed_out = True
            ready_ms = int(round((time.perf_counter() - start) * 1000))
    finally:
        if proc is not None and proc.poll() is None:
            try:
                proc.terminate()
                time.sleep(0.2)
                if proc.poll() is None:
                    proc.kill()
            except Exception:
                pass
    runs.append({"Iteration": i, "DurationMs": ready_ms, "TimedOut": timed_out})
    time.sleep(0.3)

valid = [r["DurationMs"] for r in runs if not r["TimedOut"]]
min_ms = min(valid) if valid else 0
max_ms = max(valid) if valid else 0
avg_ms = round(sum(valid) / len(valid), 1) if valid else 0
status = "pass" if valid else "fail"

res = {
    "status": status,
    "executable": exe_name,
    "iterations": iterations,
    "avg_duration_ms": avg_ms,
    "min_duration_ms": min_ms,
    "max_duration_ms": max_ms,
    "runs": runs,
}
if json_out:
    print(json.dumps(res))
else:
    print("=============================================")
    print("Application Startup Benchmark")
    print(f"Target: {exe_name} | Iterations: {iterations}")
    print("=============================================")
    print(f"  Average Startup : {avg_ms} ms")
    print(f"  Min Duration    : {min_ms} ms")
    print(f"  Max Duration    : {max_ms} ms")
    print("---------------------------------------------")
    for r in runs:
        note = " (TIMED OUT)" if r["TimedOut"] else ""
        print(f"  Iteration {r['Iteration']}     : {r['DurationMs']} ms{note}")
    print("=============================================")

if not valid:
    sys.exit(1)
PYEOF
  exit $?
fi

get_time_ns() {
  local d
  d=$(date +%s%N 2>/dev/null || true)
  if [[ "$d" =~ ^[0-9]+$ ]]; then
    echo "$d"
  else
    echo "$(( $(date +%s) * 1000000000 ))"
  fi
}

json_esc_bm() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}

TOTAL_MS=0
MIN_MS=-1
MAX_MS=0
VALID_RUNS=0
RUNS_JSON=()
RUNS_TEXT=()

for ((i=1; i<=ITERATIONS; i++)); do
  START=$(get_time_ns)
  (cd "$(dirname "$EXECUTABLE_PATH")" && "$EXECUTABLE_PATH" >/dev/null 2>&1) &
  PID=$!
  TIMED_OUT=false
  ELAPSED_MS=0
  DEADLINE=$(( $(date +%s) + TIMEOUT_SECONDS ))
  while kill -0 "$PID" 2>/dev/null; do
    if [[ $(date +%s) -ge $DEADLINE ]]; then
      TIMED_OUT=true
      kill "$PID" 2>/dev/null || true
      sleep 0.2
      kill -9 "$PID" 2>/dev/null || true
      break
    fi
    sleep 0.05
  done
  wait "$PID" 2>/dev/null || true
  END=$(get_time_ns)
  ELAPSED_MS=$(( (END - START) / 1000000 ))
  if [[ "$TIMED_OUT" == "false" ]]; then
    VALID_RUNS=$((VALID_RUNS + 1))
    TOTAL_MS=$((TOTAL_MS + ELAPSED_MS))
    if [[ "$MIN_MS" -lt 0 || "$ELAPSED_MS" -lt "$MIN_MS" ]]; then
      MIN_MS="$ELAPSED_MS"
    fi
    if [[ "$ELAPSED_MS" -gt "$MAX_MS" ]]; then
      MAX_MS="$ELAPSED_MS"
    fi
    RUNS_TEXT+=("  Iteration $i     : ${ELAPSED_MS} ms")
  else
    RUNS_TEXT+=("  Iteration $i     : ${ELAPSED_MS} ms (TIMED OUT)")
  fi
  RUNS_JSON+=("{\"Iteration\":$i,\"DurationMs\":$ELAPSED_MS,\"TimedOut\":$TIMED_OUT}")
  sleep 0.3
done

[[ "$MIN_MS" -lt 0 ]] && MIN_MS=0
AVG_MS=0
STATUS="fail"
if [[ "$VALID_RUNS" -gt 0 ]]; then
  AVG_MS=$(( TOTAL_MS / VALID_RUNS ))
  STATUS="pass"
fi
RUNS_ARR=$(printf ",%s" "${RUNS_JSON[@]}")
RUNS_ARR="[${RUNS_ARR:1}]"
EXE_NAME=$(basename "$EXECUTABLE_PATH")

if [[ "$JSON_OUTPUT" == "true" ]]; then
  echo "{\"status\":\"$STATUS\",\"executable\":\"$(json_esc_bm "$EXE_NAME")\",\"iterations\":$ITERATIONS,\"avg_duration_ms\":$AVG_MS,\"min_duration_ms\":$MIN_MS,\"max_duration_ms\":$MAX_MS,\"runs\":$RUNS_ARR}"
else
  echo "============================================="
  echo "Application Startup Benchmark"
  echo "Target: $EXE_NAME | Iterations: $ITERATIONS"
  echo "============================================="
  echo "  Average Startup : ${AVG_MS} ms"
  echo "  Min Duration    : ${MIN_MS} ms"
  echo "  Max Duration    : ${MAX_MS} ms"
  echo "---------------------------------------------"
  for rt in "${RUNS_TEXT[@]}"; do
    echo "$rt"
  done
  echo "============================================="
fi

if [[ "$VALID_RUNS" -eq 0 ]]; then
  exit 1
fi
