#!/usr/bin/env bash
# ==============================================================================
# Deterministic zero-token commit preparation:
# - Detects & optionally reverts whitespace/CRLF-only diffs against HEAD
# - Distinguishes unambiguous CRLF regressions from legacy CRLF files
# - Runs deferred tech-stack format check and final guardrails/Clean Arch
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT=""
REVERT_WS=false
FIX_EOL=false
FORMAT_FIX=false
FORCE_NORMALIZE=false
DIRECT_MODE=false
BUGFIX=false
SKIP_DOC_SYNC=false
RECORD_TELEMETRY=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-root)
      if [[ $# -lt 2 ]]; then echo "Error: --repo-root requires a value" >&2; exit 1; fi
      REPO_ROOT="$2"
      shift 2
      ;;
    --revert-whitespace-only)
      REVERT_WS=true
      shift
      ;;
    --fix-line-endings)
      FIX_EOL=true
      shift
      ;;
    --format)
      FORMAT_FIX=true
      shift
      ;;
    --force-normalize)
      FORCE_NORMALIZE=true
      shift
      ;;
    --direct)
      DIRECT_MODE=true
      shift
      ;;
    --bugfix)
      BUGFIX=true
      shift
      ;;
    --skip-doc-sync)
      SKIP_DOC_SYNC=true
      shift
      ;;
    --record-telemetry)
      RECORD_TELEMETRY=true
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
  SUPERPROJECT=$(git rev-parse --show-superproject-working-tree 2>/dev/null || true)
  if [[ -n "$SUPERPROJECT" ]]; then
    REPO_ROOT="$SUPERPROJECT"
  else
    TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null || true)
    if [[ -n "$TOPLEVEL" ]]; then
      REPO_ROOT="$TOPLEVEL"
      [[ "$REPO_ROOT" =~ /(_agents|\.agents)$ ]] && REPO_ROOT="$(dirname "$REPO_ROOT")"
    else
      REPO_ROOT="$(pwd)"
    fi
  fi
fi

if [[ -d "$REPO_ROOT" ]]; then
  REPO_ROOT="$(cd "$REPO_ROOT" && pwd)"
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

DO_REVERT_WS=false
DO_FIX_EOL=false
if [[ "$REVERT_WS" == "true" || "$DIRECT_MODE" == "true" ]]; then DO_REVERT_WS=true; fi
if [[ "$FIX_EOL" == "true" || "$DIRECT_MODE" == "true" ]]; then DO_FIX_EOL=true; fi

OS_UNAME="$(uname -s 2>/dev/null || echo "")"
case "$OS_UNAME" in
  MINGW*|MSYS*|CYGWIN*) DEFAULT_TARGET_EOL="CRLF" ;;
  *) DEFAULT_TARGET_EOL="LF" ;;
esac

HAS_HEAD=false
if git -C "$REPO_ROOT" rev-parse --verify HEAD >/dev/null 2>&1; then
  HAS_HEAD=true
fi

HOST_FILES=()
SUBMODULE_FILES=()
WS_ONLY_FILES=()
REVERTED_WS_FILES=()
CRLF_FILES=()
AMBIGUOUS_FILES=()
NORMALIZED_FILES=()

UNTRACKED_LIST=$(git -C "$REPO_ROOT" ls-files --others --exclude-standard 2>/dev/null || true)

CANDIDATES_LIST=$( {
  git -C "$REPO_ROOT" diff --name-only --cached 2>/dev/null || true
  git -C "$REPO_ROOT" diff --name-only 2>/dev/null || true
  printf '%s\n' "$UNTRACKED_LIST"
} | awk 'NF && !seen[tolower($0)]++' )

# Resolve project-level EOL overrides (.gitattributes / .editorconfig) in a single batch
EOL_SKIP_LIST=""
EOL_LF_LIST=""
EOL_CRLF_LIST=""

if [[ -n "$CANDIDATES_LIST" ]]; then
  if [[ -f "${REPO_ROOT}/.gitattributes" ]]; then
    CUR_SKIP="" ; CUR_EOL="" ; CUR_PATH=""
    while IFS= read -r -d '' p && IFS= read -r -d '' attr && IFS= read -r -d '' val; do
      if [[ "$p" != "$CUR_PATH" ]]; then
        if [[ -n "$CUR_PATH" ]]; then
          if [[ "$CUR_SKIP" == "true" ]]; then EOL_SKIP_LIST+="${CUR_PATH}"$'\n'
          elif [[ "$CUR_EOL" == "LF" ]]; then EOL_LF_LIST+="${CUR_PATH}"$'\n'
          elif [[ "$CUR_EOL" == "CRLF" ]]; then EOL_CRLF_LIST+="${CUR_PATH}"$'\n'
          fi
        fi
        CUR_PATH="$p"; CUR_SKIP="false"; CUR_EOL=""
      fi
      if [[ "$attr" == "text" && "$val" == "unset" ]]; then
        CUR_SKIP="true"
      elif [[ "$attr" == "eol" ]]; then
        if [[ "$val" == "lf" ]]; then CUR_EOL="LF"
        elif [[ "$val" == "crlf" ]]; then CUR_EOL="CRLF"
        fi
      fi
    done < <(printf '%s\n' "$CANDIDATES_LIST" | tr '\n' '\0' | git -C "$REPO_ROOT" check-attr --stdin -z text eol 2>/dev/null || true)
    if [[ -n "$CUR_PATH" ]]; then
      if [[ "$CUR_SKIP" == "true" ]]; then EOL_SKIP_LIST+="${CUR_PATH}"$'\n'
      elif [[ "$CUR_EOL" == "LF" ]]; then EOL_LF_LIST+="${CUR_PATH}"$'\n'
      elif [[ "$CUR_EOL" == "CRLF" ]]; then EOL_CRLF_LIST+="${CUR_PATH}"$'\n'
      fi
    fi
  fi

  if [[ -f "${REPO_ROOT}/.editorconfig" && -n "$PY_BIN" ]]; then
    while IFS=$'\t' read -r ov_rel ov_eol; do
      [[ -z "$ov_rel" ]] && continue
      if [[ $'\n'"$EOL_SKIP_LIST"$'\n' == *$'\n'"$ov_rel"$'\n'* || $'\n'"$EOL_LF_LIST"$'\n' == *$'\n'"$ov_rel"$'\n'* || $'\n'"$EOL_CRLF_LIST"$'\n' == *$'\n'"$ov_rel"$'\n'* ]]; then
        continue
      fi
      case "$ov_eol" in
        LF)   EOL_LF_LIST+="${ov_rel}"$'\n' ;;
        CRLF) EOL_CRLF_LIST+="${ov_rel}"$'\n' ;;
      esac
    done < <(printf '%s\n' "$CANDIDATES_LIST" | "$PY_BIN" -c '
import re, sys

ec_path = sys.argv[1]
def glob_to_regex(pat):
    has_slash = "/" in pat
    p = pat.lstrip("/")
    out = ["^" if has_slash else "(?:^|/)"]
    i = 0
    while i < len(p):
        if p.startswith("**/", i):
            out.append("(?:.*/)?")
            i += 3
            continue
        c = p[i]
        if c == "*":
            if i + 1 < len(p) and p[i + 1] == "*":
                out.append(".*")
                i += 2
                continue
            out.append("[^/]*")
        elif c == "?":
            out.append("[^/]")
        elif c == "{" and "}" in p[i+1:]:
            close = p.index("}", i + 1)
            alts = [re.escape(x) for x in p[i+1:close].split(",")]
            out.append("(?:" + "|".join(alts) + ")")
            i = close + 1
            continue
        else:
            out.append(re.escape(c))
        i += 1
    out.append("$")
    return re.compile("".join(out))

ec_rules = []
cur_rx = None
with open(ec_path, "r", encoding="utf-8", errors="ignore") as f:
    for raw in f:
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith(";"): continue
        m = re.match(r"^\[(.+)\]$", line)
        if m:
            cur_rx = glob_to_regex(m.group(1).strip())
        elif cur_rx is not None:
            m2 = re.match(r"^end_of_line\s*=\s*(lf|crlf)\b", line, re.I)
            if m2:
                ec_rules.append((cur_rx, m2.group(1).upper()))

for rel in sys.stdin:
    rel = rel.rstrip("\r\n")
    if not rel: continue
    res = None
    for rx, val in ec_rules:
        if rx.search(rel): res = val
    if res:
        print(f"{rel}\t{res}")
' "${REPO_ROOT}/.editorconfig" 2>/dev/null | tr -d '\r' || true)
  fi
fi

needs_eol_norm() {
  local target_file="$1"
  local expected="$2"
  if [[ -n "$PY_BIN" ]]; then
    "$PY_BIN" - "$target_file" "$expected" << 'PYEOF'
import sys
fp, exp = sys.argv[1], sys.argv[2]
data = open(fp, 'rb').read()
if not data:
    sys.exit(1)
if exp == 'CRLF':
    bad = False
    n = len(data)
    for i, b in enumerate(data):
        if b == 10 and (i == 0 or data[i - 1] != 13):
            bad = True; break
        if b == 13 and (i + 1 >= n or data[i + 1] != 10):
            bad = True; break
    sys.exit(0 if bad else 1)
else:
    sys.exit(0 if b'\r' in data else 1)
PYEOF
    return $?
  fi
  if [[ "$expected" == "CRLF" ]]; then
    awk -v BINMODE=3 '{ if (/\r[^\r]/ || !/\r$/) { found=1; exit } } END { exit !found }' "$target_file" 2>/dev/null
  else
    [ "$(LC_ALL=C tr -cd '\r' < "$target_file" 2>/dev/null | wc -c)" -gt 0 ]
  fi
}

normalize_eol_file() {
  local target_file="$1"
  local expected="$2"
  if [[ -n "$PY_BIN" ]]; then
    "$PY_BIN" - "$target_file" "$expected" << 'PYEOF'
import sys
fp, exp = sys.argv[1], sys.argv[2]
data = open(fp, 'rb').read()
if data.startswith(b'\xef\xbb\xbf'):
    data = data[3:]
lf = data.replace(b'\r\n', b'\n').replace(b'\r', b'\n')
out = lf.replace(b'\n', b'\r\n') if exp == 'CRLF' else lf
with open(fp, 'wb') as f:
    f.write(out)
PYEOF
    return $?
  fi
  if [[ "$expected" == "CRLF" ]]; then
    awk -v BINMODE=3 'BEGIN{ORS=""} { if (NR==1) sub(/^\xef\xbb\xbf/, ""); sub(/\r$/, ""); printf "%s\r\n", $0 }' "$target_file" > "${target_file}.tmp" && mv "${target_file}.tmp" "$target_file"
  else
    LC_ALL=C sed '1s/^\xef\xbb\xbf//' "$target_file" | tr -d '\r' > "${target_file}.tmp" && mv "${target_file}.tmp" "$target_file"
  fi
}

is_text_file() {
  local target_file="$1"
  [[ -s "$target_file" ]] || return 1
  local file_name
  file_name="$(basename "$target_file")"
  local file_lc
  file_lc="$(printf '%s' "$file_name" | tr '[:upper:]' '[:lower:]')"
  if [[ "$file_lc" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|json|md|yml|yaml|toml|ps1|psm1|psd1|sh|bash|bat|cmd|axaml|props|targets|xml|txt|csproj|fsproj|vcxproj|config|sln|editorconfig|gitattributes|gitignore|manifest)$ ]] || \
     [[ "$file_name" =~ ^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)$ ]]; then
    return 0
  fi
  return 1
}

while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  if [[ "$rel" =~ ^(\.agents|_agents)(/|$) ]]; then
    SUBMODULE_FILES+=("$rel")
    continue
  fi

  full="${REPO_ROOT}/${rel}"
  if [[ ! -f "$full" ]]; then
    HOST_FILES+=("$rel")
    continue
  fi

  is_untracked=false
  if printf '%s\n' "$UNTRACKED_LIST" | grep -Fxq "$rel"; then
    is_untracked=true
  fi

  if [[ "$is_untracked" == "false" && "$HAS_HEAD" == "true" ]]; then
    raw_diff=$(git -C "$REPO_ROOT" diff HEAD -- "$rel" 2>/dev/null || true)
    ws_diff=$(git -C "$REPO_ROOT" diff -w HEAD -- "$rel" 2>/dev/null || true)
    if [[ -n "$raw_diff" && -z "$ws_diff" ]]; then
      if [[ "$DO_REVERT_WS" == "true" ]]; then
        if git -C "$REPO_ROOT" checkout HEAD -- "$rel" 2>/dev/null; then
          REVERTED_WS_FILES+=("$rel")
          continue
        fi
      fi
      WS_ONLY_FILES+=("$rel")
    fi
  fi

  HOST_FILES+=("$rel")

  is_text=false
  if is_text_file "$full"; then
    is_text=true
  fi

  if [[ "$is_text" == "true" ]]; then
    eff_eol="$DEFAULT_TARGET_EOL"
    has_override=false
    if [[ $'\n'"$EOL_SKIP_LIST"$'\n' == *$'\n'"$rel"$'\n'* ]]; then
      eff_eol="SKIP"
      has_override=true
    elif [[ $'\n'"$EOL_LF_LIST"$'\n' == *$'\n'"$rel"$'\n'* ]]; then
      eff_eol="LF"
      has_override=true
    elif [[ $'\n'"$EOL_CRLF_LIST"$'\n' == *$'\n'"$rel"$'\n'* ]]; then
      eff_eol="CRLF"
      has_override=true
    fi

    needs_norm=false
    if [[ "$eff_eol" == "CRLF" || "$eff_eol" == "LF" ]]; then
      if needs_eol_norm "$full" "$eff_eol"; then
        needs_norm=true
      fi
    fi

    if [[ "$needs_norm" == "true" ]]; then
      is_ambiguous=false
      if [[ "$has_override" == "false" && "$is_untracked" == "false" ]]; then
        eol_info=$(git -C "$REPO_ROOT" ls-files --eol -- "$rel" 2>/dev/null || true)
        autocrlf_cfg=$(git -C "$REPO_ROOT" config --get core.autocrlf 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
        if [[ "$eff_eol" == "LF" ]]; then
          if [[ "$eol_info" =~ i/crlf && ! "$eol_info" =~ eol=lf ]]; then
            is_ambiguous=true
          fi
        else
          if [[ "$eol_info" =~ i/lf && ! "$eol_info" =~ eol=crlf ]] && { [[ "$eol_info" =~ eol=lf ]] || [[ "$autocrlf_cfg" != "true" && ! "$eol_info" =~ text=auto ]]; }; then
            is_ambiguous=true
          fi
        fi
      fi

      if [[ "$is_ambiguous" == "true" && "$FORCE_NORMALIZE" != "true" ]]; then
        AMBIGUOUS_FILES+=("$rel")
      elif [[ "$DO_FIX_EOL" == "true" || ( "$is_ambiguous" == "true" && "$FORCE_NORMALIZE" == "true" ) ]]; then
        if normalize_eol_file "$full" "$eff_eol"; then
          NORMALIZED_FILES+=("$rel")
        else
          CRLF_FILES+=("$rel")
        fi
      else
        CRLF_FILES+=("$rel")
      fi
    fi
  fi
done <<< "$CANDIDATES_LIST"

FORMAT_STATUS="skipped"
FORMAT_CMD=""
FORMAT_FIX_CMD=""
FORMAT_ERRORS=()
HAS_EXEC=false
for f in "${HOST_FILES[@]:-}"; do
  [[ -z "$f" ]] && continue
  if [[ "$f" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$ ]]; then
    HAS_EXEC=true
    break
  fi
done

HAS_DECISION_ITEMS=false
if [[ ${#WS_ONLY_FILES[@]} -gt 0 || ${#AMBIGUOUS_FILES[@]} -gt 0 || ${#CRLF_FILES[@]} -gt 0 ]]; then
  HAS_DECISION_ITEMS=true
fi

if [[ "$HAS_EXEC" == "true" && "$HAS_DECISION_ITEMS" == "false" && ${#SUBMODULE_FILES[@]} -eq 0 && -f "${SCRIPT_DIR}/detect-tech-stack.sh" ]]; then
  STACK_JSON=$(bash "${SCRIPT_DIR}/detect-tech-stack.sh" "$REPO_ROOT" --json 2>/dev/null || echo '{}')
  if [[ -n "$PY_BIN" ]]; then
    {
      IFS= read -r FORMAT_CMD || true
      IFS= read -r FORMAT_FIX_CMD || true
    } < <("$PY_BIN" - "$STACK_JSON" << 'EOF' 2>/dev/null | tr -d '\r' || true
import json, sys
d = json.loads(sys.argv[1])
print(d.get('format_check_cmd', ''))
print(d.get('format_fix_cmd', ''))
EOF
    )
  else
    FORMAT_CMD=$(printf '%s' "$STACK_JSON" | sed -nE 's/.*"format_check_cmd":"([^"]*)".*/\1/p' | head -n 1)
    FORMAT_FIX_CMD=$(printf '%s' "$STACK_JSON" | sed -nE 's/.*"format_fix_cmd":"([^"]*)".*/\1/p' | head -n 1)
  fi

  if [[ -n "$FORMAT_CMD" ]]; then
    LAST_FMT_OUT=""
    run_fmt_check() {
      local fmt_out=""
      local rc=0
      fmt_out=$(cd "$REPO_ROOT" && eval "$FORMAT_CMD" </dev/null 2>&1) || rc=$?
      LAST_FMT_OUT="$fmt_out"
      if [[ $rc -ne 0 ]]; then
        return 1
      fi
      if [[ "$FORMAT_CMD" =~ ^gofmt[[:space:]]+-l && -n "$fmt_out" ]]; then
        return 1
      fi
      return 0
    }

    if run_fmt_check; then
      FORMAT_STATUS="pass"
    else
      if [[ "$FORMAT_FIX" == "true" && -n "$FORMAT_FIX_CMD" && ${#AMBIGUOUS_FILES[@]} -eq 0 ]]; then
        FIX_OUT=""
        if FIX_OUT=$(cd "$REPO_ROOT" && eval "$FORMAT_FIX_CMD" </dev/null 2>&1); then
          for rel_fmt in "${HOST_FILES[@]:-}"; do
            [[ -z "$rel_fmt" ]] && continue
            full_fmt="${REPO_ROOT}/${rel_fmt}"
            [[ ! -f "$full_fmt" ]] && continue
            is_text_file "$full_fmt" || continue
            eff_fmt="$DEFAULT_TARGET_EOL"
            if [[ $'\n'"$EOL_SKIP_LIST"$'\n' == *$'\n'"$rel_fmt"$'\n'* ]]; then eff_fmt="SKIP"
            elif [[ $'\n'"$EOL_LF_LIST"$'\n' == *$'\n'"$rel_fmt"$'\n'* ]]; then eff_fmt="LF"
            elif [[ $'\n'"$EOL_CRLF_LIST"$'\n' == *$'\n'"$rel_fmt"$'\n'* ]]; then eff_fmt="CRLF"
            fi
            if [[ "$eff_fmt" == "CRLF" || "$eff_fmt" == "LF" ]]; then
              if needs_eol_norm "$full_fmt" "$eff_fmt"; then
                normalize_eol_file "$full_fmt" "$eff_fmt" || true
              fi
            fi
          done
          FORMAT_STATUS="pass"
        else
          LAST_FMT_OUT="$FIX_OUT"
          FORMAT_STATUS="fail"
        fi
      else
        FORMAT_STATUS="fail"
      fi
      if [[ "$FORMAT_STATUS" == "fail" && -n "$LAST_FMT_OUT" ]]; then
        while IFS= read -r line; do
          [[ -n "${line// /}" ]] && FORMAT_ERRORS+=("$line")
        done < <(printf '%s\n' "$LAST_FMT_OUT" | head -n 10)
      fi
    fi
  fi
fi

GUARDRAILS_STATUS="pass"
GUARDRAIL_ERRORS=()
if [[ ${#HOST_FILES[@]} -gt 0 && -f "${SCRIPT_DIR}/scan-guardrails.sh" ]]; then
  SCAN_ARGS=("--path" "$REPO_ROOT" "--working-tree" "--json")
  SCAN_OUT=""
  if ! SCAN_OUT=$(bash "${SCRIPT_DIR}/scan-guardrails.sh" "${SCAN_ARGS[@]}" 2>&1); then
    GUARDRAILS_STATUS="fail"
    if [[ -n "$PY_BIN" ]]; then
      HANDLED_EOL_LIST=$(printf '%s\n' "${AMBIGUOUS_FILES[@]:-}" "${CRLF_FILES[@]:-}" "${WS_ONLY_FILES[@]:-}")
      SCAN_PARSED=$("$PY_BIN" - "$SCAN_OUT" "$HANDLED_EOL_LIST" << 'EOF' 2>/dev/null || true
import json, sys
try:
    d = json.loads(sys.argv[1])
    handled = set(x.strip() for x in sys.argv[2].splitlines() if x.strip())
    for v in d.get('violations', []):
        rel_v = str(v.get('File', '')).replace('\\', '/')
        if v.get('Rule') == 'LineEndings' and rel_v in handled:
            continue
        print(f"[{v.get('Rule', 'Guardrail')}] {v.get('File', '')}: {v.get('Message', '')}")
except Exception:
    sys.exit(2)
EOF
      )
      if [[ -n "$SCAN_PARSED" ]]; then
        while IFS= read -r line; do
          [[ -n "${line// /}" ]] && GUARDRAIL_ERRORS+=("$line")
        done <<< "$SCAN_PARSED"
      else
        GUARDRAILS_STATUS="pass"
      fi
    else
      while IFS= read -r line; do
        [[ -n "${line// /}" ]] && GUARDRAIL_ERRORS+=("$line")
      done < <(printf '%s\n' "$SCAN_OUT" | grep -E 'FAIL|Violation|\[|Error' | head -n 10 || true)
      if [[ ${#GUARDRAIL_ERRORS[@]} -eq 0 && -n "$SCAN_OUT" ]]; then
        GUARDRAIL_ERRORS+=("scan-guardrails.sh failed")
      fi
    fi
  fi
fi

ARCH_STATUS="pass"
if [[ ${#HOST_FILES[@]} -gt 0 && -f "${SCRIPT_DIR}/lint-clean-architecture.sh" ]]; then
  ARCH_OUT=""
  if ! ARCH_OUT=$(bash "${SCRIPT_DIR}/lint-clean-architecture.sh" "$REPO_ROOT" --working-tree --json 2>&1); then
    ARCH_STATUS="fail"
    ARCH_ERR_LOCAL=()
    if [[ -n "$PY_BIN" ]]; then
      while IFS= read -r line; do
        [[ -n "${line// /}" ]] && ARCH_ERR_LOCAL+=("$line")
      done < <("$PY_BIN" - "$ARCH_OUT" << 'EOF' 2>/dev/null || true
import json, sys
try:
    d = json.loads(sys.argv[1])
    for v in d.get('violations', []):
        if v.get('Severity', v.get('severity')) == 'Error':
            print(f"[{v.get('Type', v.get('type', 'Error'))}] {v.get('File', v.get('file', ''))}:{v.get('Line', v.get('line', 0))} - {v.get('Message', v.get('message', ''))}")
except Exception:
    pass
EOF
      )
    else
      while IFS= read -r line; do
        [[ -n "${line// /}" ]] && ARCH_ERR_LOCAL+=("$line")
      done < <(printf '%s\n' "$ARCH_OUT" | grep -E 'Error|FAIL|Violation' | head -n 10 || true)
    fi
    if [[ ${#ARCH_ERR_LOCAL[@]} -eq 0 && -n "$ARCH_OUT" ]]; then
      ARCH_ERR_LOCAL+=("lint-clean-architecture.sh failed")
    fi
    for ae in "${ARCH_ERR_LOCAL[@]}"; do
      GUARDRAIL_ERRORS+=("$ae")
    done
  fi
fi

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

GOVERNANCE_STRICTNESS=$(resolve_governance_strictness "$REPO_ROOT")
WARNINGS=()
DOC_SYNC_REQUIRED=false
DOC_SYNC_STATUS="pass"
PROD_CODE_COUNT=0
HAS_DOC_SYNC=false
for f in "${HOST_FILES[@]:-}"; do
  [[ -z "$f" ]] && continue
  if [[ "$f" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|swift|rb|php|scala|dart|zig|sql|ps1|psm1|psd1|sh|bash|bat|cmd)$ ]]; then
    if [[ ! "$f" =~ (^|/)(tests?|androidTest|commonTest|jvmTest|desktopTest|androidUnitTest|androidInstrumentedTest|iosTest|jsTest|wasmJsTest|nativeTest|specs?|__tests__|evals)/ ]] && \
       [[ ! "$f" =~ ((test|spec)\.[a-zA-Z0-9]+$|Test\.(kt|java|cpp|cc|cxx|cs)$|tst_.*\.(cpp|qml)$|_test\.[a-zA-Z0-9]+$|eval-cases\.json$|test-skills\.(ps1|sh)$) ]]; then
      PROD_CODE_COUNT=$(( PROD_CODE_COUNT + 1 ))
    fi
  fi
  shopt -s nocasematch
  if [[ "$f" =~ ^(docs/features/FEAT-.*\.md|docs/ROADMAP\.md|REQUIREMENTS\.md|docs/requirements/.*\.md|ARCHITECTURE\.md|docs/architecture/.*\.md)$ ]]; then
    HAS_DOC_SYNC=true
  fi
  shopt -u nocasematch
done

if [[ $PROD_CODE_COUNT -gt 0 ]]; then
  if [[ "$BUGFIX" == "true" ]]; then
    DOC_SYNC_STATUS="bypassed_bugfix"
  elif [[ "$SKIP_DOC_SYNC" == "true" ]]; then
    DOC_SYNC_STATUS="skipped"
  elif [[ "$HAS_DOC_SYNC" != "true" ]]; then
    if [[ "$GOVERNANCE_STRICTNESS" == "Legacy" || "$GOVERNANCE_STRICTNESS" == "Prototype" ]]; then
      DOC_SYNC_STATUS="missing_warning"
      WARNINGS+=("[DocSyncMissing] Executable production code modified (${PROD_CODE_COUNT} file(s)) without corresponding doc update (docs/features/FEAT-*.md, docs/ROADMAP.md, REQUIREMENTS.md, docs/requirements/, or ARCHITECTURE.md/docs/architecture/).")
    else
      DOC_SYNC_REQUIRED=true
      DOC_SYNC_STATUS="required"
      GUARDRAIL_ERRORS+=("[DocSyncRequired] Governed repository (${GOVERNANCE_STRICTNESS}): executable production code modified (${PROD_CODE_COUNT} file(s)) without updating docs/features/FEAT-*.md, docs/ROADMAP.md, REQUIREMENTS.md, docs/requirements/, or ARCHITECTURE.md/docs/architecture/. Update specs/docs or pass --bugfix / --skip-doc-sync.")
    fi
  fi
fi

STATUS="ready"
if [[ ${#HOST_FILES[@]} -eq 0 && ${#REVERTED_WS_FILES[@]} -gt 0 ]]; then
  STATUS="clean"
elif [[ ${#HOST_FILES[@]} -eq 0 ]]; then
  STATUS="no_changes"
elif [[ "$GUARDRAILS_STATUS" == "fail" || "$ARCH_STATUS" == "fail" || "$FORMAT_STATUS" == "fail" || ${#SUBMODULE_FILES[@]} -gt 0 ]]; then
  STATUS="fail"
elif [[ ${#WS_ONLY_FILES[@]} -gt 0 || ${#AMBIGUOUS_FILES[@]} -gt 0 || ${#CRLF_FILES[@]} -gt 0 ]]; then
  STATUS="needs_decision"
elif [[ "$DOC_SYNC_REQUIRED" == "true" ]]; then
  STATUS="doc_sync_required"
fi

case "$STATUS" in
  clean) NEXT_STEP="nothing_to_commit_whitespace_reverted" ;;
  no_changes) NEXT_STEP="nothing_to_commit" ;;
  needs_decision) NEXT_STEP="ask_user_normalization" ;;
  doc_sync_required) NEXT_STEP="update_specs_or_architecture_docs" ;;
  fail) NEXT_STEP="resolve_format_or_guardrail_errors" ;;
  ready) NEXT_STEP=$([[ "$DIRECT_MODE" == "true" ]] && echo "execute_commit" || echo "present_commit_message") ;;
esac

SUGGESTED_COMMIT=""
if [[ "$STATUS" == "ready" && ${#HOST_FILES[@]} -gt 0 ]]; then
  all_docs=true
  all_meta=true
  has_tests=false
  for f in "${HOST_FILES[@]}"; do
    [[ ! "$f" =~ (\.(md|txt|rst)$|^docs/|^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)(\..*)?$) ]] && all_docs=false
    [[ ! "$f" =~ (\.(md|txt|rst)$|^(docs/|scripts/|rules/|skills/|evals/|\.github/)|^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)(\..*)?$|^\.(gitignore|gitattributes|editorconfig)$) ]] && all_meta=false
    [[ "$f" =~ (^|/)(tests?|specs?)/|(\.|_)(test|spec)\. ]] && has_tests=true
  done
  if [[ "$all_docs" == "true" ]]; then
    prefix="docs"; scope="docs"
  elif [[ "$all_meta" == "true" ]]; then
    prefix="chore"; scope="tooling"
  elif [[ "$has_tests" == "true" ]]; then
    prefix="test"; scope="tests"
  else
    prefix="feat"; scope="core"
  fi
  first_base=$(basename "${HOST_FILES[0]}")
  first_leaf="${first_base%.*}"
  if [[ -z "$first_leaf" ]]; then
    first_leaf="$first_base"
  fi
  if [[ ${#HOST_FILES[@]} -eq 1 ]]; then
    SUGGESTED_COMMIT="${prefix}(${scope}): update ${first_leaf}"
  else
    SUGGESTED_COMMIT="${prefix}(${scope}): update ${first_leaf} and $((${#HOST_FILES[@]} - 1)) additional file(s)"
  fi
fi

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

join_csv() {
  local out="" item
  for item in "$@"; do
    [[ -z "$item" ]] && continue
    if [[ -z "$out" ]]; then
      out="$item"
    else
      out="${out}, ${item}"
    fi
  done
  printf '%s' "$out"
}

json_array() {
  local out="" item
  for item in "$@"; do
    [[ -z "$item" ]] && continue
    [[ -n "$out" ]] && out+=","
    out+="\"$(json_escape "$item")\""
  done
  printf '[%s]' "$out"
}

MODE_NAME=$([[ "$DIRECT_MODE" == "true" ]] && echo "direct" || echo "prepare")

if [[ "$JSON_OUTPUT" == "true" ]]; then
  escaped_commit=$(json_escape "$SUGGESTED_COMMIT")
  escaped_fmt_cmd=$(json_escape "$FORMAT_CMD")
  can_auto_fmt=$([[ -n "$FORMAT_FIX_CMD" ]] && echo "true" || echo "false")
  host_json=$(json_array "${HOST_FILES[@]:-}")
  rev_ws_json=$(json_array "${REVERTED_WS_FILES[@]:-}")
  norm_json=$(json_array "${NORMALIZED_FILES[@]:-}")
  ws_json=$(json_array "${WS_ONLY_FILES[@]:-}")
  eol_json=$(json_array "${CRLF_FILES[@]:-}")
  ambig_json=$(json_array "${AMBIGUOUS_FILES[@]:-}")
  submod_json=$(json_array "${SUBMODULE_FILES[@]:-}")
  fmt_err_json=$(json_array "${FORMAT_ERRORS[@]:-}")
  err_json=$(json_array "${GUARDRAIL_ERRORS[@]:-}")
  warn_json=$(json_array "${WARNINGS[@]:-}")
  echo "{\"status\":\"$STATUS\",\"mode\":\"$MODE_NAME\",\"target_eol\":\"$DEFAULT_TARGET_EOL\",\"next_step\":\"$NEXT_STEP\",\"host_files\":$host_json,\"host_files_count\":${#HOST_FILES[@]},\"reverted_whitespace_files\":$rev_ws_json,\"reverted_whitespace_count\":${#REVERTED_WS_FILES[@]},\"normalized_files\":$norm_json,\"normalized_count\":${#NORMALIZED_FILES[@]},\"whitespace_only_files\":$ws_json,\"whitespace_only_count\":${#WS_ONLY_FILES[@]},\"eol_files\":$eol_json,\"eol_count\":${#CRLF_FILES[@]},\"crlf_files\":$eol_json,\"crlf_count\":${#CRLF_FILES[@]},\"ambiguous_files\":$ambig_json,\"ambiguous_count\":${#AMBIGUOUS_FILES[@]},\"submodule_files\":$submod_json,\"submodule_count\":${#SUBMODULE_FILES[@]},\"format_status\":\"$FORMAT_STATUS\",\"format_check\":{\"status\":\"$FORMAT_STATUS\",\"command\":\"$escaped_fmt_cmd\",\"can_auto_format\":$can_auto_fmt,\"errors\":$fmt_err_json},\"guardrails_status\":\"$GUARDRAILS_STATUS\",\"arch_status\":\"$ARCH_STATUS\",\"governance_strictness\":\"$GOVERNANCE_STRICTNESS\",\"doc_sync_status\":\"$DOC_SYNC_STATUS\",\"errors\":$err_json,\"warnings\":$warn_json,\"suggested_commit_message\":\"$escaped_commit\"}"
else
  echo "============================================="
  echo "Commit Preparation ($([[ "$DIRECT_MODE" == "true" ]] && echo "DIRECT" || echo "PREPARE")) [Target EOL: $DEFAULT_TARGET_EOL]"
  echo "============================================="
  echo "Status: $STATUS | Next Step: $NEXT_STEP"
  if [[ ${#REVERTED_WS_FILES[@]} -gt 0 ]]; then echo "Reverted whitespace-only files: $(join_csv "${REVERTED_WS_FILES[@]}")"; fi
  if [[ ${#NORMALIZED_FILES[@]} -gt 0 ]]; then echo "Normalized EOL: $(join_csv "${NORMALIZED_FILES[@]}")"; fi
  if [[ ${#WS_ONLY_FILES[@]} -gt 0 ]]; then echo "Whitespace-only diffs awaiting revert (--revert-whitespace-only): $(join_csv "${WS_ONLY_FILES[@]}")"; fi
  if [[ ${#CRLF_FILES[@]} -gt 0 ]]; then echo "Unambiguous non-target EOL files (--fix-line-endings): $(join_csv "${CRLF_FILES[@]}")"; fi
  if [[ ${#AMBIGUOUS_FILES[@]} -gt 0 ]]; then echo "Ambiguous legacy EOL files (user decision required, --force-normalize): $(join_csv "${AMBIGUOUS_FILES[@]}")"; fi
  if [[ ${#SUBMODULE_FILES[@]} -gt 0 ]]; then echo "Submodule changes detected (must not be committed in host repo): $(join_csv "${SUBMODULE_FILES[@]}")"; fi
  if [[ "$FORMAT_STATUS" == "fail" ]]; then echo "Format check failed ($FORMAT_CMD): $(join_csv "${FORMAT_ERRORS[@]:-}")"; fi
  if [[ ${#GUARDRAIL_ERRORS[@]} -gt 0 ]]; then echo "Errors: $(join_csv "${GUARDRAIL_ERRORS[@]}")"; fi
  if [[ ${#WARNINGS[@]} -gt 0 ]]; then for w in "${WARNINGS[@]}"; do echo "  [WARN] $w"; done; fi
  if [[ -n "$SUGGESTED_COMMIT" ]]; then echo "Suggested Commit: $SUGGESTED_COMMIT"; fi
fi

if [[ "$RECORD_TELEMETRY" == "true" && -f "${SCRIPT_DIR}/record-telemetry.sh" ]]; then
  TEL_STATUS="success"
  if [[ "$STATUS" == "fail" || "$STATUS" == "needs_decision" || "$STATUS" == "doc_sync_required" ]]; then
    TEL_STATUS="failed"
  fi
  bash "${SCRIPT_DIR}/record-telemetry.sh" --phase "GitLifecycle" --event "phase_end" --status "$TEL_STATUS" >/dev/null 2>&1 || true
fi

if [[ "$STATUS" == "fail" || "$STATUS" == "needs_decision" || "$STATUS" == "doc_sync_required" ]]; then
  exit 1
fi
