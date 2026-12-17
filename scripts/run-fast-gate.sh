#!/usr/bin/env bash
# ==============================================================================
# Executes a Stage-1 deterministic Fast-Gate (build, test, lint) with log compaction.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT=""
TEST_FILTER=""
SKIP_LINT=false
SKIP_GUARDRAILS=false
FORCE=false
MAX_DIFF_LINES=400
SPEC_ID=""
BUGFIX=false
RECORD_TELEMETRY=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json|-j)
      JSON_OUTPUT=true
      shift
      ;;
    --skip-lint)
      SKIP_LINT=true
      shift
      ;;
    --skip-guardrails)
      SKIP_GUARDRAILS=true
      shift
      ;;
    --force|-f)
      FORCE=true
      shift
      ;;
    --bugfix)
      BUGFIX=true
      shift
      ;;
    --record-telemetry)
      RECORD_TELEMETRY=true
      shift
      ;;
    --spec-id)
      SPEC_ID="${2:-}"
      shift 2
      ;;
    --spec-id=*)
      SPEC_ID="${1#*=}"
      shift
      ;;
    --max-diff-lines)
      MAX_DIFF_LINES="${2:-400}"
      shift 2
      ;;
    --max-diff-lines=*)
      MAX_DIFF_LINES="${1#*=}"
      shift
      ;;
    --filter)
      TEST_FILTER="${2:-}"
      shift 2
      ;;
    --filter=*)
      TEST_FILTER="${1#*=}"
      shift
      ;;
    --project-root)
      PROJECT_ROOT="${2:-}"
      shift 2
      ;;
    --project-root=*)
      PROJECT_ROOT="${1#*=}"
      shift
      ;;
    -*)
      shift
      ;;
    *)
      if [[ -z "$PROJECT_ROOT" ]]; then
        PROJECT_ROOT="$1"
      elif [[ -z "$TEST_FILTER" ]]; then
        TEST_FILTER="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$PROJECT_ROOT" ]]; then
  PROJECT_ROOT="$(pwd)"
fi

DETECT_SCRIPT="${SCRIPT_DIR}/detect-tech-stack.sh"
STACK="unknown"
LANG="unknown"
BUILD_CMD=""
TEST_CMD=""
FILTER_SYNTAX=""
LINT_CMD=""
SUPPORT_LEVEL="full"
SUPPORT_GAPS=""

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -f "$DETECT_SCRIPT" ]]; then
  STACK_JSON=$(bash "$DETECT_SCRIPT" "$PROJECT_ROOT" --json 2>/dev/null || echo '{}')
  if [[ -n "$PY_BIN" ]]; then
    {
      IFS= read -r STACK || true
      IFS= read -r LANG || true
      IFS= read -r BUILD_CMD || true
      IFS= read -r TEST_CMD || true
      IFS= read -r FILTER_SYNTAX || true
      IFS= read -r LINT_CMD || true
      IFS= read -r SUPPORT_LEVEL || true
      IFS= read -r SUPPORT_GAPS || true
    } < <("$PY_BIN" - "$STACK_JSON" << 'EOF' 2>/dev/null | tr -d '\r' || true
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(d.get('stack', 'unknown'))
    print(d.get('language', 'unknown'))
    print(d.get('build_cmd', ''))
    print(d.get('test_cmd', ''))
    print(d.get('test_filter_syntax', ''))
    print(d.get('lint_cmd', ''))
    print(d.get('support_level', 'full'))
    print(', '.join(d.get('support_gaps', [])))
except Exception:
    print('unknown\nunknown\n\n\n\n\nfull\n')
EOF
    )
  else
    extract_json_str() {
      printf '%s' "$STACK_JSON" | sed -nE "s/.*\"$1\":\"([^\"]*)\".*/\1/p" | head -n 1
    }
    STACK=$(extract_json_str "stack"); STACK="${STACK:-unknown}"
    LANG=$(extract_json_str "language"); LANG="${LANG:-unknown}"
    BUILD_CMD=$(extract_json_str "build_cmd")
    TEST_CMD=$(extract_json_str "test_cmd")
    FILTER_SYNTAX=$(extract_json_str "test_filter_syntax")
    LINT_CMD=$(extract_json_str "lint_cmd")
    SUPPORT_LEVEL=$(extract_json_str "support_level"); SUPPORT_LEVEL="${SUPPORT_LEVEL:-full}"
    SUPPORT_GAPS=$(printf '%s' "$STACK_JSON" | sed -nE 's/.*"support_gaps":\[([^]]*)\].*/\1/p' | tr -d '"' | sed 's/,/, /g')
  fi
fi

get_time_ns() {
  local d
  d=$(date +%s%N 2>/dev/null || true)
  if [[ "$d" =~ ^[0-9]+$ ]]; then
    echo "$d"
  elif [[ -n "$PY_BIN" ]]; then
    "$PY_BIN" -c 'import time; print(int(time.time()*1e9))'
  else
    echo "$(( $(date +%s) * 1000000000 ))"
  fi
}

START_TIME=$(get_time_ns)
FAILED_STEP=""
ERROR_LOG=""
WARNINGS_LOG=""

run_step() {
  local step_name="$1"
  local cmd="$2"
  if [[ -z "$cmd" ]]; then return 0; fi

  local tmp_out
  tmp_out=$(mktemp)
  if ! (cd "$PROJECT_ROOT" && eval "$cmd" </dev/null) >"$tmp_out" 2>&1; then
    FAILED_STEP="$step_name"
    local matched
    matched=$(grep -iE -C 2 "error|failed|exception|assert|fatal|panicked" "$tmp_out" | grep -vE '^[[:space:]]*--[[:space:]]*$' || true)
    if [[ -n "$matched" ]]; then
      ERROR_LOG=$(printf '%s\n' "$matched" | awk 'NF' | head -n 12)
    else
      ERROR_LOG=$(awk 'NF' "$tmp_out" | tail -n 8)
    fi
    rm -f "$tmp_out"
    return 1
  fi
  rm -f "$tmp_out"
  return 0
}

BYPASSED_NO_CODE=false
IS_GIT_REPO=false
WT_FILES=""
if command -v git &>/dev/null && [[ "$(git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree 2>/dev/null || true)" == "true" ]]; then
  IS_GIT_REPO=true
  GIT_STATUS=$(git -C "$PROJECT_ROOT" status --porcelain -uall 2>/dev/null || true)
  if [[ -n "$GIT_STATUS" ]]; then
    WT_FILES=$(while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      fp="${line:3}"
      [[ "$fp" =~ "->" ]] && fp="${fp##*-> }"
      fp="${fp%\"}"
      fp="${fp#\"}"
      fp="${fp//\\//}"
      [[ -n "$fp" && ! "$fp" =~ ^(\.agents|_agents)/ ]] && printf '%s\n' "$fp"
    done <<< "$GIT_STATUS" | awk '!seen[$0]++')
  fi
fi

if [[ "$FORCE" != "true" && -z "${CI:-}" && -z "${GITHUB_ACTIONS:-}" && "$STACK" != "unknown" && "$IS_GIT_REPO" == "true" ]]; then
  if [[ -z "$WT_FILES" ]]; then
    BYPASSED_NO_CODE=true
  else
    HAS_CODE=false
    while IFS= read -r FILE_PATH; do
      [[ -z "$FILE_PATH" ]] && continue
      FILE_NAME="$(basename "$FILE_PATH")"
      if [[ "$FILE_NAME" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$ ]] || \
         [[ "$FILE_NAME" =~ ^(Cargo\.(toml|lock)|package\.json|package-lock\.json|pnpm-lock\.yaml|yarn\.lock|.*\.csproj|.*\.fsproj|.*\.sln|Directory\.Build\.(props|targets)|pyproject\.toml|requirements\.txt|Pipfile|go\.(mod|sum)|pom\.xml|(build|settings)\.gradle(\.kts)?|libs\.versions\.toml|AndroidManifest\.xml|CMakeLists\.txt|CMakePresets\.json|meson\.build|.*\.vcxproj|Makefile|GNUmakefile|qmldir|.*\.qmlproject)$ ]]; then
        HAS_CODE=true
        break
      fi
    done <<< "$WT_FILES"
    if [[ "$HAS_CODE" != "true" ]]; then
      BYPASSED_NO_CODE=true
    fi
  fi
fi

OVERALL_PASS=true

resolve_governance_strictness() {
  local root="$1"
  local cfg="${root}/.agent-lint.json"
  if [[ -f "$cfg" ]]; then
    local raw_val=""
    if [[ -n "$PY_BIN" ]]; then
      raw_val=$("$PY_BIN" -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); print(str(d.get("governance_strictness","")).strip())' "$cfg" 2>/dev/null || true)
    else
      raw_val=$(grep -oE '"governance_strictness"[[:space:]]*:[[:space:]]*"[^"]*"' "$cfg" 2>/dev/null | head -n 1 | sed -E 's/.*"([^"]*)"$/\1/' || true)
    fi
    case "$(printf '%s' "$raw_val" | tr '[:upper:]' '[:lower:]')" in
      enterprise) echo "Enterprise"; return ;;
      standard)   echo "Standard"; return ;;
      legacy)     echo "Legacy"; return ;;
      prototype)  echo "Prototype"; return ;;
    esac
  fi
  if [[ -d "${root}/docs/features" || -f "${root}/REQUIREMENTS.md" ]]; then
    echo "Standard"
  else
    echo "Legacy"
  fi
}

GOVERNANCE_STRICTNESS=$(resolve_governance_strictness "$PROJECT_ROOT")

if [[ "$STACK" != "unknown" && "$BYPASSED_NO_CODE" != "true" ]]; then
  if [[ -n "$BUILD_CMD" ]]; then
    if ! run_step "Build" "$BUILD_CMD"; then
      OVERALL_PASS=false
    fi
  fi

  if [[ "$OVERALL_PASS" == "true" && -n "$TEST_CMD" ]]; then
    CMD="$TEST_CMD"
    if [[ -n "$TEST_FILTER" && -n "$FILTER_SYNTAX" ]]; then
      CMD="${FILTER_SYNTAX//\{filter\}/$TEST_FILTER}"
    fi
    if ! run_step "Test" "$CMD"; then
      OVERALL_PASS=false
    fi
  fi

  if [[ "$OVERALL_PASS" == "true" && "$SKIP_LINT" == "false" && -n "$LINT_CMD" ]]; then
    if ! run_step "Lint" "$LINT_CMD"; then
      OVERALL_PASS=false
    fi
  fi
elif [[ "${SUPPORT_LEVEL:-full}" == "unsupported" ]]; then
  WARNINGS_LOG+="[ToolchainGap] Stack '${STACK}' / Language '${LANG:-unknown}' is unsupported (${SUPPORT_GAPS:-no_build_or_test_runner}). Automated Build/Test/Architecture gates were skipped."$'\n'
fi

if [[ "$OVERALL_PASS" == "true" && "$SKIP_GUARDRAILS" == "false" ]]; then
  if [[ "$BYPASSED_NO_CODE" != "true" && "${SUPPORT_LEVEL:-full}" == "partial" && -n "${SUPPORT_GAPS:-}" ]]; then
    WARNINGS_LOG+="[ToolchainGap] Partial support for '${STACK}': ${SUPPORT_GAPS}."$'\n'
  fi
  if [[ -f "${SCRIPT_DIR}/lint-clean-architecture.sh" ]]; then
    ARCH_OUT=""
    ARCH_RC=0
    ARCH_OUT=$(bash "${SCRIPT_DIR}/lint-clean-architecture.sh" "$PROJECT_ROOT" --working-tree --json 2>&1) || ARCH_RC=$?
    if [[ -n "$PY_BIN" && -n "$ARCH_OUT" ]]; then
      ARCH_WARNS=$("$PY_BIN" - "$ARCH_OUT" << 'EOF' 2>/dev/null || true
import json, sys
try:
    d = json.loads(sys.argv[1])
    warns = [f"[CleanArch:{v.get('Type', v.get('type', 'Warning'))}] {v.get('File', v.get('file', ''))}:{v.get('Line', v.get('line', 0))} - {v.get('Message', v.get('message', ''))}" for v in d.get('violations', []) if v.get('Severity', v.get('severity')) == 'Warning']
    for w in warns[:5]:
        print(w)
except Exception:
    pass
EOF
      )
      [[ -n "$ARCH_WARNS" ]] && WARNINGS_LOG+="${ARCH_WARNS}"$'\n'
    fi
    if [[ $ARCH_RC -ne 0 ]]; then
      OVERALL_PASS=false
      FAILED_STEP="CleanArchitecture"
      if [[ -n "$PY_BIN" ]]; then
        ERROR_LOG=$("$PY_BIN" - "$ARCH_OUT" << 'EOF' 2>/dev/null || printf '%s\n' "$ARCH_OUT"
import json, sys
try:
    d = json.loads(sys.argv[1])
    lines = [f"[{v.get('Type', v.get('type', 'Error'))}] {v.get('File', v.get('file', ''))}:{v.get('Line', v.get('line', 0))} - {v.get('Message', v.get('message', ''))}" for v in d.get('violations', []) if v.get('Severity', v.get('severity')) == 'Error']
    print('\n'.join(lines) if lines else sys.argv[1])
except Exception:
    print(sys.argv[1])
EOF
        )
      else
        ERROR_LOG="$ARCH_OUT"
      fi
    fi
  fi
  if [[ "$OVERALL_PASS" == "true" && -f "${SCRIPT_DIR}/scan-guardrails.sh" ]]; then
    SCAN_OUT=""
    if ! SCAN_OUT=$(bash "${SCRIPT_DIR}/scan-guardrails.sh" --path "$PROJECT_ROOT" --working-tree --skip-line-endings --json 2>&1); then
      OVERALL_PASS=false
      FAILED_STEP="Guardrails"
      if [[ -n "$PY_BIN" ]]; then
        ERROR_LOG=$("$PY_BIN" - "$SCAN_OUT" << 'EOF' 2>/dev/null || printf '%s\n' "$SCAN_OUT"
import json, sys
try:
    d = json.loads(sys.argv[1])
    lines = []
    for v in d.get('violations', []):
        if isinstance(v, dict):
            lines.append(f"[{v.get('Rule', 'Guardrail')}] {v.get('File', '')}:{v.get('Line', 0)} - {v.get('Message', '')}")
        else:
            lines.append(str(v))
    print('\n'.join(lines) if lines else sys.argv[1])
except Exception:
    print(sys.argv[1])
EOF
        )
      else
        ERROR_LOG="$SCAN_OUT"
      fi
    fi
  fi
  if [[ "$OVERALL_PASS" == "true" && ( "$STACK" == "android-gradle" || "$LANG" == "kotlin" ) && -f "${SCRIPT_DIR}/lint-android-contracts.sh" ]]; then
    ANDROID_OUT=""
    ANDROID_RC=0
    ANDROID_OUT=$(bash "${SCRIPT_DIR}/lint-android-contracts.sh" --project-root "$PROJECT_ROOT" --working-tree --json 2>&1) || ANDROID_RC=$?
    if [[ -n "$PY_BIN" ]]; then
      ANDROID_WARNS=$("$PY_BIN" - "$ANDROID_OUT" << 'EOF' 2>/dev/null || true
import json, sys
try:
    d = json.loads(sys.argv[1])
    for w in d.get('warnings', []):
        print(f"[{w.get('Rule', 'AndroidContracts')}] {w.get('File', '')}:{w.get('Line', 0)} - {w.get('Message', '')}")
except Exception:
    pass
EOF
      )
      [[ -n "$ANDROID_WARNS" ]] && WARNINGS_LOG+="${ANDROID_WARNS}"$'\n'
    fi
    if [[ $ANDROID_RC -ne 0 ]]; then
      OVERALL_PASS=false
      FAILED_STEP="AndroidContracts"
      if [[ -n "$PY_BIN" ]]; then
        ERROR_LOG=$("$PY_BIN" - "$ANDROID_OUT" << 'EOF' 2>/dev/null || printf '%s\n' "$ANDROID_OUT"
import json, sys
try:
    d = json.loads(sys.argv[1])
    lines = [f"[{v.get('Rule', 'AndroidContracts')}] {v.get('File', '')}:{v.get('Line', 0)} - {v.get('Message', '')}" for v in d.get('errors', [])]
    print('\n'.join(lines) if lines else sys.argv[1])
except Exception:
    print(sys.argv[1])
EOF
        )
      else
        ERROR_LOG="$ANDROID_OUT"
      fi
    fi
  fi
  run_cpp_qt_lint() {
    local lint_scope="$1"
    local step_name="$2"
    local out=""
    local rc=0
    out=$(bash "${SCRIPT_DIR}/lint-cpp-qt-contracts.sh" --project-root "$PROJECT_ROOT" --scope "$lint_scope" --working-tree --json 2>&1) || rc=$?
    if [[ -n "$PY_BIN" ]]; then
      local warns=""
      warns=$("$PY_BIN" - "$out" "$step_name" << 'EOF' 2>/dev/null || true
import json, sys
try:
    d = json.loads(sys.argv[1])
    for w in d.get('warnings', []):
        print(f"[{w.get('Rule', sys.argv[2])}] {w.get('File', '')}:{w.get('Line', 0)} - {w.get('Message', '')}")
except Exception:
    pass
EOF
      )
      [[ -n "$warns" ]] && WARNINGS_LOG+="${warns}"$'\n'
    fi
    if [[ $rc -ne 0 ]]; then
      OVERALL_PASS=false
      FAILED_STEP="$step_name"
      if [[ -n "$PY_BIN" ]]; then
        ERROR_LOG=$("$PY_BIN" - "$out" "$step_name" << 'EOF' 2>/dev/null || printf '%s\n' "$out"
import json, sys
try:
    d = json.loads(sys.argv[1])
    lines = [f"[{v.get('Rule', sys.argv[2])}] {v.get('File', '')}:{v.get('Line', 0)} - {v.get('Message', '')}" for v in d.get('errors', [])]
    print('\n'.join(lines) if lines else sys.argv[1])
except Exception:
    print(sys.argv[1])
EOF
        )
      else
        ERROR_LOG="$out"
      fi
    fi
  }

  if [[ "$OVERALL_PASS" == "true" && -f "${SCRIPT_DIR}/lint-cpp-qt-contracts.sh" ]]; then
    HAS_QML_SCOPE=false
    if [[ "$LANG" == "qml" ]] || echo "$WT_FILES" | grep -qiE '\.qml$'; then
      HAS_QML_SCOPE=true
      run_cpp_qt_lint "qml" "QmlContracts"
    fi

    if [[ "$OVERALL_PASS" == "true" && "$LANG" != "c" ]] && [[ "$LANG" == "cpp" || "$STACK" =~ cmake|msbuild|meson|make|cpp-standalone ]]; then
      HAS_QT_CPP=false
      [[ "$HAS_QML_SCOPE" == "true" ]] && HAS_QT_CPP=true
      if [[ "$HAS_QT_CPP" != "true" ]]; then
        for mf in CMakeLists.txt CMakePresets.json meson.build; do
          if [[ -f "${PROJECT_ROOT}/${mf}" ]] && grep -qiE 'find_package[[:space:]]*\([[:space:]]*Qt|\bQt[56]?::|\bqt_add_|\bqt6_add_|Q_OBJECT' "${PROJECT_ROOT}/${mf}" 2>/dev/null; then
            HAS_QT_CPP=true
            break
          fi
        done
      fi
      if [[ "$HAS_QT_CPP" != "true" && -n "$WT_FILES" ]]; then
        while IFS= read -r wf; do
          [[ -z "$wf" ]] && continue
          if [[ "$wf" =~ \.(cpp|cc|cxx|h|hpp|hxx|CPP|CC|CXX|H|HPP|HXX)$ ]] && [[ -f "${PROJECT_ROOT}/${wf}" ]]; then
            if grep -qE '\b(QObject|QWidget|QQuickItem|Q_OBJECT|Q_PROPERTY|QPointer)\b|#include[[:space:]]*[<"]Q' "${PROJECT_ROOT}/${wf}" 2>/dev/null; then
              HAS_QT_CPP=true
              break
            fi
          fi
        done <<< "$WT_FILES"
      fi
      if [[ "$HAS_QT_CPP" == "true" ]]; then
        run_cpp_qt_lint "cpp-qt" "CppQtContracts"
      fi
    fi
  fi
  # 3b. Diff-Size & No-Test-Delta Guardrails (FEAT-GOV-002 AC-3 + Zero-Token TDD delta check)
  PROD_COUNT=0
  if [[ "$BYPASSED_NO_CODE" != "true" && -n "$WT_FILES" ]]; then
    TEST_COUNT=0
    while IFS= read -r wf; do
      [[ -z "$wf" ]] && continue
      if [[ "$wf" =~ (^|/)(tests?|androidTest|commonTest|jvmTest|desktopTest|androidUnitTest|androidInstrumentedTest|iosTest|jsTest|wasmJsTest|nativeTest|specs?|__tests__|evals)/ ]] || \
         [[ "$wf" =~ ((test|spec)\.[a-zA-Z0-9]+$|Test\.(kt|java|cpp|cc|cxx|cs)$|tst_.*\.(cpp|qml)$|_test\.[a-zA-Z0-9]+$|eval-cases\.json$|test-skills\.(ps1|sh)$) ]]; then
        TEST_COUNT=$(( TEST_COUNT + 1 ))
      elif [[ "$wf" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|c|cpp|cc|cxx|h|hpp|hxx|qml|swift|rb|php|scala|dart|zig|ps1|psm1|sh)$ ]]; then
        PROD_COUNT=$(( PROD_COUNT + 1 ))
      fi
    done <<< "$WT_FILES"
    if [[ $PROD_COUNT -gt 0 && $TEST_COUNT -eq 0 ]]; then
      WARNINGS_LOG+="[NoTestDelta] Production code modified without corresponding test file changes in working tree (${PROD_COUNT} file(s))."$'\n'
    fi
  fi
  if [[ "$BYPASSED_NO_CODE" != "true" && "$MAX_DIFF_LINES" -gt 0 ]] && command -v git &>/dev/null; then
    NUMSTAT_OUT=$(git -C "$PROJECT_ROOT" diff --numstat HEAD 2>/dev/null || true)
    if [[ -n "$NUMSTAT_OUT" ]]; then
      TOTAL_DIFF_LINES=0
      while IFS=$'\t' read -r added deleted diff_file; do
        [[ -z "$added" || "$added" == "-" || "$deleted" == "-" ]] && continue
        if [[ "$diff_file" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$ ]]; then
          TOTAL_DIFF_LINES=$(( TOTAL_DIFF_LINES + added + deleted ))
        fi
      done <<< "$NUMSTAT_OUT"
      if [[ "$TOTAL_DIFF_LINES" -gt "$MAX_DIFF_LINES" ]]; then
        WARNINGS_LOG+="[DiffSize] $TOTAL_DIFF_LINES executable code lines changed in working tree (threshold: $MAX_DIFF_LINES). Consider splitting into smaller atomic commits."$'\n'
      fi
    fi
  fi

  # 3b-spec. Deterministic Spec-First Gate (FEAT-GOV-003 AC-3 & AC-5)
  if [[ "$OVERALL_PASS" == "true" && "$BYPASSED_NO_CODE" != "true" && $PROD_COUNT -gt 0 ]]; then
    HAS_SPEC_COVERAGE=false
    if [[ "$BUGFIX" == "true" ]]; then
      HAS_SPEC_COVERAGE=true
    fi
    if [[ "$HAS_SPEC_COVERAGE" != "true" && -d "${PROJECT_ROOT}/docs/features" ]]; then
      while IFS= read -r -d '' fc; do
        if [[ -n "$SPEC_ID" ]]; then
          if ! grep -qE "^id:[[:space:]]*${SPEC_ID}\b" "$fc" 2>/dev/null && [[ "$(basename "$fc")" != "${SPEC_ID}"* ]]; then
            continue
          fi
        fi
        if grep -qE '^status:[[:space:]]*(APPROVED|IN_PROGRESS)\b' "$fc" 2>/dev/null; then
          HAS_SPEC_COVERAGE=true
          break
        fi
        REL_FC="${fc#${PROJECT_ROOT%/}/}"
        if printf '%s\n' "$WT_FILES" | grep -qxF "$REL_FC" && grep -qE '^status:[[:space:]]*IMPLEMENTED\b' "$fc" 2>/dev/null; then
          HEAD_FC=""
          if [[ "$IS_GIT_REPO" == "true" ]]; then
            HEAD_FC=$(git -C "$PROJECT_ROOT" show "HEAD:$REL_FC" 2>/dev/null || true)
          fi
          if [[ -z "$HEAD_FC" ]] || ! printf '%s\n' "$HEAD_FC" | grep -qE '^status:[[:space:]]*(IMPLEMENTED|VERIFIED|DEPRECATED)\b'; then
            HAS_SPEC_COVERAGE=true
            break
          fi
        fi
      done < <(find "${PROJECT_ROOT}/docs/features" -maxdepth 1 -type f -name 'FEAT-*.md' -print0 2>/dev/null)
    fi
    if [[ "$HAS_SPEC_COVERAGE" != "true" ]]; then
      REQ_CANDIDATES=()
      [[ -f "${PROJECT_ROOT}/REQUIREMENTS.md" ]] && REQ_CANDIDATES+=("${PROJECT_ROOT}/REQUIREMENTS.md")
      if [[ -d "${PROJECT_ROOT}/docs/requirements" ]]; then
        while IFS= read -r -d '' rf; do
          REQ_CANDIDATES+=("$rf")
        done < <(find "${PROJECT_ROOT}/docs/requirements" -type f -name '*.md' -print0 2>/dev/null)
      fi
      for rf in "${REQ_CANDIDATES[@]:-}"; do
        [[ -z "$rf" ]] && continue
        if ! grep -qE '\bREQ-[A-Za-z0-9_]+-[0-9]+\b' "$rf" 2>/dev/null; then
          continue
        fi
        if grep -qiE '(Status\**:[[:space:]]*`?IN_PROGRESS`?|\|[[:space:]]*IN_PROGRESS[[:space:]]*\|)' "$rf" 2>/dev/null; then
          HAS_SPEC_COVERAGE=true
          break
        fi
        REL_REQ="${rf#${PROJECT_ROOT%/}/}"
        if printf '%s\n' "$WT_FILES" | grep -qxF "$REL_REQ"; then
          DELTA_TEXT=""
          if [[ "$IS_GIT_REPO" == "true" ]]; then
            DELTA_TEXT=$(git -C "$PROJECT_ROOT" diff HEAD -- "$REL_REQ" 2>/dev/null | grep -E '^\+[^+]' || true)
          fi
          if [[ -z "$DELTA_TEXT" ]]; then
            DELTA_TEXT=$(cat "$rf" 2>/dev/null || true)
          fi
          if printf '%s\n' "$DELTA_TEXT" | grep -qiE '\b(IN_PROGRESS|IMPLEMENTED)\b' || { printf '%s\n' "$DELTA_TEXT" | grep -qE '\bREQ-[A-Za-z0-9_]+-[0-9]+\b' && printf '%s\n' "$DELTA_TEXT" | grep -qiE '\bAPPROVED\b'; }; then
            HAS_SPEC_COVERAGE=true
            break
          fi
        fi
      done
    fi
    if [[ "$HAS_SPEC_COVERAGE" != "true" ]]; then
      if [[ "$GOVERNANCE_STRICTNESS" == "Legacy" || "$GOVERNANCE_STRICTNESS" == "Prototype" ]]; then
        WARNINGS_LOG+="[SpecMissing] Executable production code modified (${PROD_COUNT} file(s)) without an active APPROVED/IN_PROGRESS FEAT-*.md, IN_PROGRESS/IMPLEMENTED REQ-* delta, or --bugfix."$'\n'
      else
        OVERALL_PASS=false
        FAILED_STEP="SpecFirstGate"
        ERROR_LOG+="[SpecFirstGate] Governed repository (${GOVERNANCE_STRICTNESS}): executable production code modified (${PROD_COUNT} file(s)) without an active APPROVED/IN_PROGRESS FEAT-*.md, IN_PROGRESS/IMPLEMENTED REQ-* delta, or --bugfix."$'\n'
      fi
    fi
  fi

  # 3c. AC-* Traceability Check (Scoped to IN_PROGRESS specs, working-tree-modified APPROVED specs, or explicit --spec-id)
  if [[ "$OVERALL_PASS" == "true" && "$BYPASSED_NO_CODE" != "true" && -d "${PROJECT_ROOT}/docs/features" ]]; then
    ACTIVE_SPECS=()
    while IFS= read -r -d '' sf; do
      REL_SPEC_CHK="${sf#${PROJECT_ROOT%/}/}"
      if [[ -n "$SPEC_ID" ]]; then
        if grep -qE "^id:[[:space:]]*${SPEC_ID}\b" "$sf" 2>/dev/null || [[ "$(basename "$sf")" == "${SPEC_ID}"* ]]; then
          ACTIVE_SPECS+=("$sf")
        fi
      elif grep -qE '^status:[[:space:]]*IN_PROGRESS\b' "$sf" 2>/dev/null; then
        ACTIVE_SPECS+=("$sf")
      elif grep -qE '^status:[[:space:]]*APPROVED\b' "$sf" 2>/dev/null; then
        if [[ "$IS_GIT_REPO" != "true" ]] || printf '%s\n' "$WT_FILES" | grep -qxF "$REL_SPEC_CHK"; then
          ACTIVE_SPECS+=("$sf")
        fi
      fi
    done < <(find "${PROJECT_ROOT}/docs/features" -maxdepth 1 -type f -name 'FEAT-*.md' -print0 2>/dev/null)

    if [[ ${#ACTIVE_SPECS[@]} -gt 0 ]]; then
      TEST_CORPUS_FILE=$(mktemp)
      while IFS= read -r -d '' tf; do
        cat "$tf" >> "$TEST_CORPUS_FILE" 2>/dev/null || true
        echo "" >> "$TEST_CORPUS_FILE"
      done < <(find "$PROJECT_ROOT" -type f \
        ! -path '*/node_modules/*' ! -path '*/target/*' ! -path '*/bin/*' ! -path '*/obj/*' \
        ! -path '*/.git/*' ! -path '*/_agents/*' ! -path '*/.agents/*' ! -path '*/dist/*' ! -path '*/build/*' \
        \( -ipath '*/tests/*' -o -ipath '*/test/*' -o -ipath '*/androidTest/*' -o -ipath '*/commonTest/*' -o -ipath '*/jvmTest/*' -o -ipath '*/desktopTest/*' -o -ipath '*/androidUnitTest/*' -o -ipath '*/androidInstrumentedTest/*' -o -ipath '*/iosTest/*' -o -ipath '*/jsTest/*' -o -ipath '*/wasmJsTest/*' -o -ipath '*/nativeTest/*' -o -ipath '*/specs/*' -o -ipath '*/__tests__/*' -o -ipath '*/evals/*' \
           -o -iname '*test.*' -o -iname '*Test.kt' -o -iname '*Test.java' -o -iname '*Test.cpp' -o -iname '*Test.cc' -o -iname '*Test.cxx' -o -iname 'tst_*.cpp' -o -iname 'tst_*.qml' -o -iname '*spec.*' -o -iname '*_test.*' -o -name 'eval-cases.json' -o -name 'test-skills.ps1' -o -name 'test-skills.sh' \) \
        -print0 2>/dev/null)

      for sf in "${ACTIVE_SPECS[@]}"; do
        REL_SPEC="${sf#${PROJECT_ROOT%/}/}"
        while IFS= read -r ac_id; do
          [[ -z "$ac_id" ]] && continue
          if ! grep -qE "\b${ac_id}\b" "$TEST_CORPUS_FILE" 2>/dev/null; then
            OVERALL_PASS=false
            FAILED_STEP="ACTraceability"
            ERROR_LOG+="[ACTraceability] ${REL_SPEC}: Missing test reference for ${ac_id} (reference ${ac_id} in a test name or comment)"$'\n'
          fi
        done < <(sed -nE 's/^[[:space:]]*-[[:space:]]*\[[ xX]\][[:space:]]*\*\*(AC-[0-9]+)\*\*.*/\1/p' "$sf" 2>/dev/null || true)
      done
      rm -f "$TEST_CORPUS_FILE"
    fi
  fi
fi

END_TIME=$(get_time_ns)
DURATION_MS=0
if [[ "$END_TIME" =~ ^[0-9]+$ && "$START_TIME" =~ ^[0-9]+$ && ${#END_TIME} -gt 10 ]]; then
  DURATION_MS=$(( (END_TIME - START_TIME) / 1000000 ))
fi

if [[ "$RECORD_TELEMETRY" == "true" && -f "${SCRIPT_DIR}/record-telemetry.sh" ]]; then
  TEL_STATUS="success"
  if [[ "$BYPASSED_NO_CODE" == "true" ]]; then
    TEL_STATUS="bypassed"
  elif [[ "$OVERALL_PASS" != "true" ]]; then
    TEL_STATUS="failed"
  fi
  bash "${SCRIPT_DIR}/record-telemetry.sh" --phase "FastGate" --event "phase_end" --status "$TEL_STATUS" --duration-ms "$DURATION_MS" >/dev/null 2>&1 || true
fi

if [[ "$JSON_OUTPUT" == "true" ]]; then
  if [[ -n "$PY_BIN" ]]; then
    "$PY_BIN" - "$OVERALL_PASS" "$FAILED_STEP" "$GOVERNANCE_STRICTNESS" "$DURATION_MS" "$BYPASSED_NO_CODE" "$ERROR_LOG" "$WARNINGS_LOG" << 'EOF'
import json, sys
ok_s, step, strictness, dur_s, byp_s, raw_err, raw_warn = sys.argv[1:8]
errs = [l.strip() for l in raw_err.splitlines() if l.strip()] if ok_s != "true" else []
warns = [l.strip() for l in raw_warn.splitlines() if l.strip()]
print(json.dumps({
    "status": "pass" if ok_s == "true" else "fail",
    "failed_step": None if ok_s == "true" else step,
    "governance_strictness": strictness,
    "duration_ms": int(dur_s),
    "bypassed_code_gate": byp_s == "true",
    "errors": errs,
    "warnings": warns,
}, separators=(",", ":")))
EOF
  else
    ERR_ARR=""
    if [[ "$OVERALL_PASS" != "true" ]]; then
      while IFS= read -r eline; do
        [[ -z "$eline" ]] && continue
        eline="${eline//\\/\\\\}"
        eline="${eline//\"/\\\"}"
        eline="${eline//$'\t'/\\t}"
        eline="${eline//$'\r'/}"
        [[ -n "$ERR_ARR" ]] && ERR_ARR+=","
        ERR_ARR+="\"$eline\""
      done <<< "$ERROR_LOG"
    fi
    WARN_ARR=""
    while IFS= read -r wline; do
      [[ -z "$wline" ]] && continue
      wline="${wline//\\/\\\\}"
      wline="${wline//\"/\\\"}"
      wline="${wline//$'\t'/\\t}"
      wline="${wline//$'\r'/}"
      [[ -n "$WARN_ARR" ]] && WARN_ARR+=","
      WARN_ARR+="\"$wline\""
    done <<< "$WARNINGS_LOG"
    if [[ "$OVERALL_PASS" == "true" ]]; then
      echo "{\"status\":\"pass\",\"failed_step\":null,\"governance_strictness\":\"$GOVERNANCE_STRICTNESS\",\"duration_ms\":$DURATION_MS,\"bypassed_code_gate\":$BYPASSED_NO_CODE,\"errors\":[],\"warnings\":[$WARN_ARR]}"
    else
      echo "{\"status\":\"fail\",\"failed_step\":\"$FAILED_STEP\",\"governance_strictness\":\"$GOVERNANCE_STRICTNESS\",\"duration_ms\":$DURATION_MS,\"bypassed_code_gate\":$BYPASSED_NO_CODE,\"errors\":[$ERR_ARR],\"warnings\":[$WARN_ARR]}"
    fi
  fi
else
  if [[ "$OVERALL_PASS" == "true" ]]; then
    if [[ "$BYPASSED_NO_CODE" == "true" ]]; then
      echo "Stage-1 Fast-Gate: PASS (${DURATION_MS}ms) - Bypassed (no executable code modified in working tree; use --force to override)"
    else
      echo "Stage-1 Fast-Gate: PASS (${DURATION_MS}ms) - Zero errors"
    fi
  else
    echo "Stage-1 Fast-Gate: FAIL at step '$FAILED_STEP' (${DURATION_MS}ms)"
    while IFS= read -r eline; do
      [[ -n "$eline" ]] && echo "  - $eline"
    done <<< "$ERROR_LOG"
  fi
  if [[ -n "$WARNINGS_LOG" ]]; then
    while IFS= read -r wline; do
      [[ -n "$wline" ]] && echo "  [WARN] $wline"
    done <<< "$WARNINGS_LOG"
  fi
fi

if [[ "$OVERALL_PASS" == "false" ]]; then
  exit 1
fi
