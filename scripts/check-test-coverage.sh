#!/usr/bin/env bash
# Parses test coverage reports deterministically and verifies coverage thresholds.
set -euo pipefail

REPO_ROOT=""
THRESHOLD=80
REPORT_PATH=""
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo-root)
            REPO_ROOT="$2"
            shift 2
            ;;
        --repo-root=*)
            REPO_ROOT="${1#*=}"
            shift
            ;;
        --threshold)
            THRESHOLD="$2"
            shift 2
            ;;
        --threshold=*)
            THRESHOLD="${1#*=}"
            shift
            ;;
        --report|--report-path)
            REPORT_PATH="$2"
            shift 2
            ;;
        --report=*|--report-path=*)
            REPORT_PATH="${1#*=}"
            shift
            ;;
        --json|-j)
            JSON_OUTPUT=true
            shift
            ;;
        *)
            if [[ -z "$REPO_ROOT" && ! "$1" =~ ^- ]]; then
                REPO_ROOT="$1"
            fi
            shift
            ;;
    esac
done

if [[ -z "$REPO_ROOT" ]]; then
    REPO_ROOT="$(pwd)"
fi

FOUND_FILE=""
FORMAT="none"

if [ -n "$REPORT_PATH" ]; then
    if [[ "$REPORT_PATH" = /* ]]; then
        if [ -f "$REPORT_PATH" ]; then FOUND_FILE="$REPORT_PATH"; fi
    else
        if [ -f "$REPO_ROOT/$REPORT_PATH" ]; then FOUND_FILE="$REPO_ROOT/$REPORT_PATH"; fi
    fi
else
    # Scan for common reports (use basename matching; -name cannot contain '/')
    for pattern in "coverage.cobertura.xml" "cobertura.xml" "jacocoTestReport.xml" "jacoco.xml" "kover/report.xml" "coverage/lcov.info" "lcov.info" "coverage.info" "coverage/coverage-summary.json" "tarpaulin-report.json"; do
        if [[ "$pattern" == */* ]]; then
            match=$(find "$REPO_ROOT" -maxdepth 6 -type f -path "*/$pattern" -not -path "*/.git/*" -not -path "*/_agents/*" -not -path "*/.agents/*" -not -path "*/node_modules/*" 2>/dev/null | head -1 || true)
        else
            match=$(find "$REPO_ROOT" -maxdepth 6 -type f -name "$pattern" -not -path "*/.git/*" -not -path "*/_agents/*" -not -path "*/.agents/*" -not -path "*/node_modules/*" 2>/dev/null | head -1 || true)
        fi
        if [ -n "$match" ] && [ -f "$match" ]; then
            FOUND_FILE="$match"
            break
        fi
    done
fi

COVERAGE_FOUND=false
LINE_PCT=0
BRANCH_PCT="null"
STATUS="pass"
MESSAGE=""

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
    PY_BIN="python"
fi

if [ -n "$FOUND_FILE" ] && [ -f "$FOUND_FILE" ]; then
    COVERAGE_FOUND=true
    BASE=$(basename "$FOUND_FILE")

    if echo "$BASE" | grep -iq "cobertura.*\.xml$"; then
        FORMAT="cobertura"
        if [ -n "$PY_BIN" ]; then
            read -r FORMAT LINE_PCT BRANCH_PCT < <("$PY_BIN" - "$FOUND_FILE" << 'PYEOF' 2>/dev/null | tr -d '\r' || echo "corrupt 0 null"
import sys, xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
    lr = root.attrib.get('line-rate')
    br = root.attrib.get('branch-rate')
    lp = round(float(lr) * 100, 2) if lr is not None else 0.0
    bp = round(float(br) * 100, 2) if br is not None else 'null'
    print('cobertura', lp, bp)
except Exception:
    print('corrupt 0 null')
PYEOF
            )
        else
            RATE=$(grep -o 'line-rate="[^"]*"' "$FOUND_FILE" | head -1 | cut -d'"' -f2 || echo "0")
            LINE_PCT=$(awk -v r="$RATE" 'BEGIN { printf "%.2f", r * 100 }')
            BRATE=$(grep -o 'branch-rate="[^"]*"' "$FOUND_FILE" | head -1 | cut -d'"' -f2 || true)
            if [ -n "$BRATE" ]; then
                BRANCH_PCT=$(awk -v r="$BRATE" 'BEGIN { printf "%.2f", r * 100 }')
            fi
        fi
    elif echo "$BASE" | grep -iqE "(lcov|coverage)\.info$"; then
        FORMAT="lcov"
        LF=$(grep -o '^LF:[0-9]*' "$FOUND_FILE" | awk -F: '{s+=$2} END {print s+0}')
        LH=$(grep -o '^LH:[0-9]*' "$FOUND_FILE" | awk -F: '{s+=$2} END {print s+0}')
        if [ "$LF" -gt 0 ]; then
            LINE_PCT=$(awk -v h="$LH" -v f="$LF" 'BEGIN { printf "%.2f", (h/f)*100 }')
        fi
        BRF=$(grep -o '^BRF:[0-9]*' "$FOUND_FILE" | awk -F: '{s+=$2} END {print s+0}')
        BRH=$(grep -o '^BRH:[0-9]*' "$FOUND_FILE" | awk -F: '{s+=$2} END {print s+0}')
        if [ "$BRF" -gt 0 ]; then
            BRANCH_PCT=$(awk -v h="$BRH" -v f="$BRF" 'BEGIN { printf "%.2f", (h/f)*100 }')
        fi
    elif echo "$BASE" | grep -iq "jacoco.*\.xml$" || echo "$FOUND_FILE" | grep -iqE "(^|/)kover/.*\.xml$"; then
        if echo "$FOUND_FILE" | grep -iqE "(^|/)kover/"; then EXP_FMT="kover"; else EXP_FMT="jacoco"; fi
        FORMAT="$EXP_FMT"
        if [ -n "$PY_BIN" ]; then
            read -r FORMAT LINE_PCT BRANCH_PCT < <("$PY_BIN" - "$FOUND_FILE" "$EXP_FMT" << 'PYEOF' 2>/dev/null | tr -d '\r' || echo "corrupt 0 null"
import sys, xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
    lp, bp = 0.0, 'null'
    for c in root.findall('counter'):
        ctype = c.attrib.get('type')
        cov = float(c.attrib.get('covered', 0))
        mis = float(c.attrib.get('missed', 0))
        if (cov + mis) > 0:
            if ctype == 'LINE': lp = round((cov / (cov + mis)) * 100, 2)
            elif ctype == 'BRANCH': bp = round((cov / (cov + mis)) * 100, 2)
    print(sys.argv[2], lp, bp)
except Exception:
    print('corrupt 0 null')
PYEOF
            )
        else
            FORMAT="corrupt"
        fi
    elif echo "$BASE" | grep -iq "coverage-summary\.json$"; then
        FORMAT="istanbul-json"
        if [ -n "$PY_BIN" ]; then
            read -r FORMAT LINE_PCT BRANCH_PCT < <("$PY_BIN" - "$FOUND_FILE" << 'PYEOF' 2>/dev/null | tr -d '\r' || echo "corrupt 0 null"
import json, sys
try:
    d = json.load(open(sys.argv[1], 'r', encoding='utf-8'))
    tot = d.get('total', {})
    lp = tot.get('lines', {}).get('pct', 0)
    bp = tot.get('branches', {}).get('pct', None)
    print('istanbul-json', round(float(lp), 2), round(float(bp), 2) if bp is not None else 'null')
except Exception:
    print('corrupt 0 null')
PYEOF
            )
        else
            FORMAT="corrupt"
        fi
    fi

    # Compare with threshold
    IS_BELOW=$(awk -v p="$LINE_PCT" -v t="$THRESHOLD" 'BEGIN { print (p < t) ? 1 : 0 }')
    if [ "$IS_BELOW" -eq 1 ]; then
        STATUS="fail"
        MESSAGE="Line coverage ($LINE_PCT%) is below the required threshold ($THRESHOLD%)."
    else
        STATUS="pass"
        MESSAGE="Line coverage ($LINE_PCT%) meets or exceeds the required threshold ($THRESHOLD%)."
    fi
else
    STATUS="pass"
    MESSAGE="No test coverage artifacts found (cobertura, lcov, or coverage-summary.json)."
fi

REPORT_JSON="null"
if [ -n "$FOUND_FILE" ]; then
    if [ -n "$PY_BIN" ]; then
        REL_REPORT=$("$PY_BIN" -c 'import os,sys; print(os.path.relpath(sys.argv[2], sys.argv[1]).replace("\\","/"))' "$REPO_ROOT" "$FOUND_FILE" 2>/dev/null || echo "${FOUND_FILE#"${REPO_ROOT%/}"/}")
    else
        REL_REPORT="${FOUND_FILE#"${REPO_ROOT%/}"/}"
    fi
    REL_REPORT="${REL_REPORT//\\/\\\\}"
    REL_REPORT="${REL_REPORT//\"/\\\"}"
    REPORT_JSON="\"$REL_REPORT\""
fi

if [ "$JSON_OUTPUT" = true ]; then
    echo "{\"status\":\"$STATUS\",\"coverage_found\":$COVERAGE_FOUND,\"format\":\"$FORMAT\",\"report_file\":$REPORT_JSON,\"line_coverage_pct\":$LINE_PCT,\"branch_coverage_pct\":$BRANCH_PCT,\"threshold_pct\":$THRESHOLD,\"message\":\"$MESSAGE\"}"
else
    STATUS_UP=$(printf '%s' "$STATUS" | tr '[:lower:]' '[:upper:]')
    if [ "$COVERAGE_FOUND" = true ]; then
        echo "Coverage Gate: ${STATUS_UP} (${LINE_PCT}%, Threshold: ${THRESHOLD}%, Format: ${FORMAT})"
    else
        echo "Coverage Gate: ${STATUS} - ${MESSAGE}"
    fi
fi

if [ "$STATUS" != "pass" ]; then
    exit 1
else
    exit 0
fi
