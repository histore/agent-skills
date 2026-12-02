#!/usr/bin/env bash
# ==============================================================================
# Deterministic code guardrails scanner (Safe-Rust, Secrets, CRLF, Submodule leakage).
# ==============================================================================
set -euo pipefail

SCAN_PATH=""
STAGED_ONLY=false
WORKING_TREE=false
FIX=false
SKIP_LINE_ENDINGS=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --path)
      if [[ $# -lt 2 ]]; then echo "Error: --path requires a value" >&2; exit 1; fi
      SCAN_PATH="$2"
      shift 2
      ;;
    --staged)
      STAGED_ONLY=true
      shift
      ;;
    --working-tree)
      WORKING_TREE=true
      shift
      ;;
    --fix|-f)
      FIX=true
      shift
      ;;
    --skip-line-endings)
      SKIP_LINE_ENDINGS=true
      shift
      ;;
    --json|-j)
      JSON_OUTPUT=true
      shift
      ;;
    *)
      if [[ -z "$SCAN_PATH" ]]; then
        SCAN_PATH="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$SCAN_PATH" ]]; then
  SCAN_PATH="$(pwd)"
fi
if [[ "$SCAN_PATH" != "/" ]]; then
  SCAN_PATH="${SCAN_PATH%/}"
fi

VIOLATIONS=()
VIOLATION_JSON_ITEMS=()
FIXED_JSON_ITEMS=()
FIXED_TEXT_ITEMS=()

guard_json_esc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

add_violation() {
  local rule="$1"
  local file="$2"
  local line_num="$3"
  local msg="$4"
  local loc=""
  if [[ "$line_num" -gt 0 ]]; then
    loc=":${line_num}"
  fi
  VIOLATIONS+=("[${rule}] ${file}${loc}: ${msg}")
  VIOLATION_JSON_ITEMS+=("{\"Rule\":\"$(guard_json_esc "$rule")\",\"File\":\"$(guard_json_esc "$file")\",\"Line\":${line_num},\"Message\":\"$(guard_json_esc "$msg")\"}")
}

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

OS_UNAME="$(uname -s 2>/dev/null || echo "")"
case "$OS_UNAME" in
  MINGW*|MSYS*|CYGWIN*) DEFAULT_TARGET_EOL="CRLF" ;;
  *) DEFAULT_TARGET_EOL="LF" ;;
esac

# 1. Collect files
FILES=()
if [[ "$STAGED_ONLY" == "true" ]]; then
  while IFS= read -r f; do
    [[ -n "$f" && -f "${SCAN_PATH}/$f" ]] && FILES+=("${SCAN_PATH}/$f")
  done < <(git -C "$SCAN_PATH" diff --name-only --cached 2>/dev/null || true)
elif [[ "$WORKING_TREE" == "true" ]]; then
  if [[ "$(git -C "$SCAN_PATH" rev-parse --is-inside-work-tree 2>/dev/null || true)" == "true" ]]; then
    while IFS= read -r f; do
      if [[ -n "$f" && ! "$f" =~ ^(\.agents|_agents)/ && -f "${SCAN_PATH}/$f" ]]; then
        FILES+=("${SCAN_PATH}/$f")
      fi
    done < <({
      git -C "$SCAN_PATH" diff --name-only --cached 2>/dev/null || true
      git -C "$SCAN_PATH" diff --name-only 2>/dev/null || true
      git -C "$SCAN_PATH" ls-files --others --exclude-standard 2>/dev/null || true
    } | sort -u)
  else
    while IFS= read -r f; do
      FILES+=("$f")
    done < <(find "$SCAN_PATH" -type f \
      -not -path '*/\.git/*' \
      -not -path '*/_agents/*' \
      -not -path '*/\.agents/*' \
      -not -path '*/node_modules/*' \
      -not -path '*/target/*' \
      -not -path '*/bin/*' \
      -not -path '*/obj/*')
  fi
else
  while IFS= read -r f; do
    FILES+=("$f")
  done < <(find "$SCAN_PATH" -type f \
    -not -path '*/\.git/*' \
    -not -path '*/_agents/*' \
    -not -path '*/\.agents/*' \
    -not -path '*/node_modules/*' \
    -not -path '*/target/*' \
    -not -path '*/bin/*' \
    -not -path '*/obj/*' \
    -not -path '*/publish/*' \
    -not -path '*/artifacts/*')
fi

# 1b. Resolve project-level EOL overrides (.gitattributes / .editorconfig) in a single batch
EOL_SKIP_LIST=""
EOL_LF_LIST=""
EOL_CRLF_LIST=""

if [[ "$SKIP_LINE_ENDINGS" != "true" && ${#FILES[@]} -gt 0 ]]; then
  REL_PATHS=()
  for file in "${FILES[@]}"; do
    REL_PATHS+=("${file#"${SCAN_PATH}/"}")
  done

  GIT_TOP=$(git -C "$SCAN_PATH" rev-parse --show-toplevel 2>/dev/null || true)
  EC_PATH="${SCAN_PATH}/.editorconfig"
  if [[ ! -f "$EC_PATH" && -n "$GIT_TOP" && -f "${GIT_TOP}/.editorconfig" ]]; then
    EC_PATH="${GIT_TOP}/.editorconfig"
  fi
  HAS_GITATTR=false
  if [[ -f "${SCAN_PATH}/.gitattributes" ]] || [[ -n "$GIT_TOP" && -f "${GIT_TOP}/.gitattributes" ]]; then
    HAS_GITATTR=true
  fi

  if [[ "$HAS_GITATTR" == "true" && -n "$GIT_TOP" ]]; then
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
    done < <(printf '%s\0' "${REL_PATHS[@]}" | git -C "$SCAN_PATH" check-attr --stdin -z text eol 2>/dev/null || true)
    if [[ -n "$CUR_PATH" ]]; then
      if [[ "$CUR_SKIP" == "true" ]]; then EOL_SKIP_LIST+="${CUR_PATH}"$'\n'
      elif [[ "$CUR_EOL" == "LF" ]]; then EOL_LF_LIST+="${CUR_PATH}"$'\n'
      elif [[ "$CUR_EOL" == "CRLF" ]]; then EOL_CRLF_LIST+="${CUR_PATH}"$'\n'
      fi
    fi
  fi

  if [[ (-f "$EC_PATH" || ("$HAS_GITATTR" == "true" && -z "$GIT_TOP")) && -n "$PY_BIN" ]]; then
    while IFS=$'\t' read -r ov_rel ov_eol; do
      [[ -z "$ov_rel" ]] && continue
      if [[ $'\n'"$EOL_SKIP_LIST"$'\n' == *$'\n'"$ov_rel"$'\n'* || $'\n'"$EOL_LF_LIST"$'\n' == *$'\n'"$ov_rel"$'\n'* || $'\n'"$EOL_CRLF_LIST"$'\n' == *$'\n'"$ov_rel"$'\n'* ]]; then
        continue
      fi
      case "$ov_eol" in
        SKIP) EOL_SKIP_LIST+="${ov_rel}"$'\n' ;;
        LF)   EOL_LF_LIST+="${ov_rel}"$'\n' ;;
        CRLF) EOL_CRLF_LIST+="${ov_rel}"$'\n' ;;
      esac
    done < <(printf '%s\n' "${REL_PATHS[@]}" | "$PY_BIN" -c '
import os, re, sys

ec_path, ga_path, has_ga, git_top = sys.argv[1], sys.argv[2], sys.argv[3] == "true", sys.argv[4]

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

ga_rules = []
if has_ga and not git_top and os.path.isfile(ga_path):
    with open(ga_path, "r", encoding="utf-8", errors="ignore") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#"): continue
            parts = line.split()
            if len(parts) < 2: continue
            rx = glob_to_regex(parts[0])
            attrs = parts[1:]
            if "-text" in attrs or "binary" in attrs: ga_rules.append((rx, "SKIP"))
            elif "eol=lf" in attrs: ga_rules.append((rx, "LF"))
            elif "eol=crlf" in attrs: ga_rules.append((rx, "CRLF"))

ec_rules = []
if os.path.isfile(ec_path):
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
    for rx, val in ga_rules:
        if rx.search(rel): res = val
    if not res:
        for rx, val in ec_rules:
            if rx.search(rel): res = val
    if res:
        print(f"{rel}\t{res}")
' "$EC_PATH" "${SCAN_PATH}/.gitattributes" "$HAS_GITATTR" "$GIT_TOP" 2>/dev/null | tr -d '\r' || true)
  fi
fi

has_wrong_eol() {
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

fix_file_eol() {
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

has_utf8_bom() {
  local target_file="$1"
  if [[ -n "$PY_BIN" ]]; then
    "$PY_BIN" -c 'import sys; b=open(sys.argv[1],"rb").read(3); sys.exit(0 if b==b"\xef\xbb\xbf" else 1)' "$target_file" 2>/dev/null
    return $?
  fi
  [[ "$(head -c 3 "$target_file" | od -An -tx1 2>/dev/null | tr -d ' \n')" == "efbbbf" ]]
}

# 2. Scan files
if [[ ${#FILES[@]} -gt 0 ]]; then
for file in "${FILES[@]}"; do
  rel_path="${file#"${SCAN_PATH}/"}"

  # Submodule leakage check
  if [[ "$STAGED_ONLY" == "true" && ("$rel_path" =~ ^\.agents/ || "$rel_path" =~ ^_agents/) ]]; then
    add_violation "SubmoduleIsolation" "$rel_path" 0 "Staged change originates inside submodule path '$rel_path'"
  fi

  # Text file check (extension/name allowlist matching .ps1, skipping 0-byte files)
  IS_TEXT=false
  if [[ -s "$file" ]]; then
    file_name="$(basename "$file")"
    file_name_lc="$(printf '%s' "$file_name" | tr '[:upper:]' '[:lower:]')"
    if [[ "$file_name_lc" =~ \.(rs|cs|fs|ts|tsx|js|jsx|mjs|cjs|py|go|java|kt|kts|gradle|c|cpp|cc|cxx|h|hpp|hxx|qml|qrc|ui|json|md|yml|yaml|toml|ps1|psm1|psd1|sh|bash|bat|cmd|axaml|props|targets|xml|txt|csproj|fsproj|vcxproj|config|sln|editorconfig|gitattributes|gitignore|manifest)$ ]] || \
       [[ "$file_name" =~ ^(LICENSE|NOTICE|AUTHORS|CODEOWNERS)$ ]]; then
      IS_TEXT=true
    fi
  fi

  # Line-ending check: OS-native unless overridden by project config (.gitattributes/.editorconfig); deferrable via --skip-line-endings
  if [[ "$IS_TEXT" == "true" ]]; then
    EFF_EOL="$DEFAULT_TARGET_EOL"
    if [[ $'\n'"$EOL_SKIP_LIST"$'\n' == *$'\n'"$rel_path"$'\n'* ]]; then
      EFF_EOL="SKIP"
    elif [[ $'\n'"$EOL_LF_LIST"$'\n' == *$'\n'"$rel_path"$'\n'* ]]; then
      EFF_EOL="LF"
    elif [[ $'\n'"$EOL_CRLF_LIST"$'\n' == *$'\n'"$rel_path"$'\n'* ]]; then
      EFF_EOL="CRLF"
    fi

    if [[ "$SKIP_LINE_ENDINGS" != "true" && "$EFF_EOL" != "SKIP" ]]; then
      HAS_WRONG_EOL=false
      if has_wrong_eol "$file" "$EFF_EOL"; then
        HAS_WRONG_EOL=true
      fi
      HAS_BOM=false
      if [[ "$FIX" == "true" ]] && has_utf8_bom "$file"; then
        HAS_BOM=true
      fi

      if [[ "$HAS_WRONG_EOL" == "true" || ( "$FIX" == "true" && "$HAS_BOM" == "true" ) ]]; then
        if [[ "$FIX" == "true" ]]; then
          fix_file_eol "$file" "$EFF_EOL"
          if [[ "$EFF_EOL" == "CRLF" ]]; then
            ACTION_MSG="Normalized LF to CRLF"
          else
            ACTION_MSG="Normalized CRLF to LF"
          fi
          if [[ "$STAGED_ONLY" == "true" ]]; then
            git -C "$SCAN_PATH" add "$file" 2>/dev/null || true
          fi
          FIXED_TEXT_ITEMS+=("[LineEndings] ${rel_path}: ${ACTION_MSG}")
          FIXED_JSON_ITEMS+=("{\"Rule\":\"LineEndings\",\"File\":\"$(guard_json_esc "$rel_path")\",\"Action\":\"${ACTION_MSG}\"}")
        else
          if [[ "$EFF_EOL" == "CRLF" ]]; then
            add_violation "LineEndings" "$rel_path" 0 "LF line endings detected (expected CRLF)"
          else
            add_violation "LineEndings" "$rel_path" 0 "CRLF line endings detected (expected LF)"
          fi
        fi
      fi
    fi

    # Safe-Rust check (blocks, pub/async unsafe fn, unsafe impl/trait/extern, Rust 2024 #[unsafe(...)])
    if [[ "${file_name_lc}" == *.rs ]]; then
      while IFS=: read -r unsafe_line _; do
        [[ -n "$unsafe_line" ]] && add_violation "SafeRust" "$rel_path" "$unsafe_line" "Forbidden 'unsafe' construct detected in safe-Rust codebase"
      done < <(sed -E 's#//.*$##; s#"((\\.)|[^"\\])*"#""#g' "$file" | grep -nE '((^|[^[:alnum:]_])unsafe[[:space:]]*(\{|fn([^[:alnum:]_]|$)|impl([^[:alnum:]_]|$)|trait([^[:alnum:]_]|$)|extern([^[:alnum:]_]|$))|#\[[[:space:]]*unsafe[[:space:]]*\()' || true)
    fi

    # Secret patterns
    if grep -nE -- '-----BEGIN (RSA|EC|DSA|OPENSSH)?[[:space:]]*PRIVATE KEY-----' "$file" >/dev/null 2>&1; then
      add_violation "SecretDetection" "$rel_path" 0 "Potential secret detected (Private Key)"
    fi
    if grep -nE -- '(A3T[A-Z0-9]|AKIA|AGPA|AIDA|AROA|AIPA|ANPA|ANVA|ASIA)[A-Z0-9]{16}' "$file" >/dev/null 2>&1; then
      add_violation "SecretDetection" "$rel_path" 0 "Potential secret detected (AWS Access Key)"
    fi
    if grep -nE -- 'gh[pousr]_[A-Za-z0-9_]{36,255}' "$file" >/dev/null 2>&1; then
      add_violation "SecretDetection" "$rel_path" 0 "Potential secret detected (GitHub Personal Token)"
    fi

    # Cross-Cutting Structured Data Syntax Check (JSON, XML, TOML, YAML)
    file_ext_lc="$(printf '%s' "${file_name##*.}" | tr '[:upper:]' '[:lower:]')"
    if [[ "$file_ext_lc" == "json" && ! "$file_name" =~ ^([Tt][Ss][Cc][Oo][Nn][Ff][Ii][Gg]|[Jj][Ss][Cc][Oo][Nn][Ff][Ii][Gg]|[Dd][Ee][Vv][Cc][Oo][Nn][Tt][Aa][Ii][Nn][Ee][Rr]).*\.json$ && ! "$rel_path" =~ (^|/)\.vscode/ ]]; then
      if [[ -n "$PY_BIN" ]]; then
        if ! JSON_ERR=$("$PY_BIN" -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8-sig"))' "$file" 2>&1); then
          add_violation "DataSyntax" "$rel_path" 0 "Invalid JSON syntax: ${JSON_ERR##*$'\n'}"
        fi
      elif command -v jq >/dev/null 2>&1; then
        JSON_ERR=$(jq empty "$file" 2>&1 || true)
        if ! jq empty "$file" >/dev/null 2>&1; then
          add_violation "DataSyntax" "$rel_path" 0 "Invalid JSON syntax: ${JSON_ERR%%$'\n'*}"
        fi
      fi
    elif [[ "$file_ext_lc" =~ ^(xml|csproj|fsproj|props|targets|vcxproj|config|axaml)$ ]]; then
      if [[ -n "$PY_BIN" ]]; then
        if ! XML_ERR=$("$PY_BIN" -c 'import xml.etree.ElementTree as ET, sys; ET.parse(sys.argv[1])' "$file" 2>&1); then
          add_violation "DataSyntax" "$rel_path" 0 "Invalid XML syntax: ${XML_ERR##*$'\n'}"
        fi
      fi
    elif [[ "$file_ext_lc" == "toml" ]]; then
      if [[ -n "$PY_BIN" ]]; then
        if ! TOML_ERR=$("$PY_BIN" -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$file" 2>&1); then
          if [[ "$TOML_ERR" != *"No module named"* ]]; then
            add_violation "DataSyntax" "$rel_path" 0 "Invalid TOML syntax: ${TOML_ERR##*$'\n'}"
          fi
        fi
      fi
    elif [[ "$file_ext_lc" == "yml" || "$file_ext_lc" == "yaml" ]]; then
      if [[ -n "$PY_BIN" ]]; then
        if ! YAML_ERR=$("$PY_BIN" -c 'import sys, yaml; list(yaml.safe_load_all(open(sys.argv[1], "r", encoding="utf-8-sig")))' "$file" 2>&1); then
          if [[ "$YAML_ERR" != *"No module named"* ]]; then
            add_violation "DataSyntax" "$rel_path" 0 "Invalid YAML syntax: ${YAML_ERR##*$'\n'}"
          fi
        fi
      fi
    fi
  fi
done
fi

TOTAL_VIOLATIONS=${#VIOLATIONS[@]}
TOTAL_FIXED=${#FIXED_JSON_ITEMS[@]}

if [[ "$JSON_OUTPUT" == "true" ]]; then
  VIOLATIONS_JSON=""
  for v in "${VIOLATION_JSON_ITEMS[@]:-}"; do
    [[ -z "$v" ]] && continue
    [[ -n "$VIOLATIONS_JSON" ]] && VIOLATIONS_JSON+=","
    VIOLATIONS_JSON+="$v"
  done
  FIXED_JSON=""
  for fx in "${FIXED_JSON_ITEMS[@]:-}"; do
    [[ -z "$fx" ]] && continue
    [[ -n "$FIXED_JSON" ]] && FIXED_JSON+=","
    FIXED_JSON+="$fx"
  done
  STATUS="pass"
  [[ $TOTAL_VIOLATIONS -gt 0 ]] && STATUS="fail"
  echo "{\"status\":\"${STATUS}\",\"scanned_files_count\":${#FILES[@]},\"violations_count\":${TOTAL_VIOLATIONS},\"fixed_count\":${TOTAL_FIXED},\"fixed\":[${FIXED_JSON}],\"violations\":[${VIOLATIONS_JSON}]}"
else
  if [[ $TOTAL_FIXED -gt 0 ]]; then
    echo "Auto-Remediation: ${TOTAL_FIXED} file(s) fixed"
    for fx_item in "${FIXED_TEXT_ITEMS[@]}"; do
      echo "  $fx_item"
    done
  fi
  if [[ $TOTAL_VIOLATIONS -eq 0 ]]; then
    echo "Deterministic Guardrails: PASS (${#FILES[@]} files, 0 violations)"
  else
    echo "Deterministic Guardrails: FAIL ($TOTAL_VIOLATIONS violations in ${#FILES[@]} files)"
    for v in "${VIOLATIONS[@]}"; do
      echo "  $v"
    done
  fi
fi

if [[ $TOTAL_VIOLATIONS -gt 0 ]]; then
  exit 1
fi
