#!/usr/bin/env bash
# Lints API contract specifications (OpenAPI/Swagger, Protobuf, GraphQL) for syntax and broken references.
set -euo pipefail

REPO_ROOT=""
STRICT=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo-root)
            if [[ $# -lt 2 ]]; then echo "Error: --repo-root requires a value" >&2; exit 1; fi
            REPO_ROOT="$2"
            shift 2
            ;;
        --strict)
            STRICT=true
            shift
            ;;
        --json)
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

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
    PY_BIN="python"
fi

CONTRACT_FILES=()
while IFS= read -r f; do
    [ -n "$f" ] && CONTRACT_FILES+=("$f")
done < <(find "$REPO_ROOT" -type f \( -iname "*openapi.json" -o -iname "*openapi.yaml" -o -iname "*openapi.yml" -o -iname "*swagger.json" -o -iname "*swagger.yaml" -o -iname "*swagger.yml" -o -iname "*.proto" -o -iname "*.graphql" -o -iname "*.gql" \) -not -path "*/.git/*" -not -path "*/_agents/*" -not -path "*/.agents/*" -not -path "*/node_modules/*" -not -path "*/target/*" -not -path "*/bin/*" -not -path "*/obj/*" 2>/dev/null || true)

ERRORS=()
WARNINGS=()

for file in "${CONTRACT_FILES[@]:-}"; do
    [ -z "$file" ] && continue
    [ ! -s "$file" ] && continue
    base=$(basename "$file")
    base_lc=$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')

    # 1. OpenAPI JSON
    if [[ "$base_lc" =~ (openapi|swagger).*\.json$ ]]; then
        if [[ -n "$PY_BIN" ]]; then
            while IFS=$'\t' read -r lvl msg; do
                [ -z "$msg" ] && continue
                if [ "$lvl" = "ERR" ]; then ERRORS+=("$msg"); else WARNINGS+=("$msg"); fi
            done < <("$PY_BIN" - "$file" "$base" << 'PYEOF' 2>/dev/null | tr -d '\r' || true
import json, re, sys
fp, name = sys.argv[1], sys.argv[2]
try:
    with open(fp, 'r', encoding='utf-8-sig') as f:
        raw = f.read()
    data = json.loads(raw)
    if not isinstance(data, dict) or not (data.get('openapi') or data.get('swagger')):
        print(f"ERR\tOpenAPI file '{name}' missing root 'openapi' or 'swagger' version specification.")
    if isinstance(data, dict) and data.get('info') is None:
        print(f"WARN\tOpenAPI file '{name}' missing 'info' section.")
    if isinstance(data, dict) and data.get('paths') is None:
        print(f"WARN\tOpenAPI file '{name}' missing 'paths' section.")
    for m in re.finditer(r'"\$ref"\s*:\s*"#/([^"]+)"', raw):
        curr = data
        valid = True
        for seg in m.group(1).split('/'):
            if isinstance(curr, dict) and seg in curr:
                curr = curr[seg]
            else:
                valid = False
                break
        if not valid:
            print(f"ERR\tBroken $ref '#/{m.group(1)}' in '{name}'")
except Exception as ex:
    print(f"ERR\tInvalid JSON in OpenAPI contract '{name}': {ex}")
PYEOF
            )
        elif command -v jq &>/dev/null; then
            if ! jq empty "$file" 2>/dev/null; then
                ERRORS+=("Invalid JSON in OpenAPI contract '$base'")
            else
                has_ver=$(jq -r '.openapi // .swagger // empty' "$file")
                if [ -z "$has_ver" ]; then
                    ERRORS+=("OpenAPI file '$base' missing root 'openapi' or 'swagger' version specification.")
                fi
            fi
        fi
    # 2. Protobuf (.proto)
    elif [[ "$base_lc" == *.proto ]]; then
        if ! grep -qE 'syntax[[:space:]]*=[[:space:]]*"proto[23]";' "$file"; then
            WARNINGS+=("Protobuf file '$base' missing explicit 'syntax = \"proto3\";' declaration.")
        fi
        if [[ -n "$PY_BIN" ]]; then
            while IFS= read -r dup_err; do
                [ -n "$dup_err" ] && ERRORS+=("$dup_err")
            done < <("$PY_BIN" - "$file" "$base" << 'PYEOF' 2>/dev/null | tr -d '\r' || true
import re, sys
fp, name = sys.argv[1], sys.argv[2]
with open(fp, 'r', encoding='utf-8', errors='ignore') as f:
    content = f.read()
for m in re.finditer(r'message\s+(\w+)\s*\{([^}]+)\}', content):
    msg_name, body = m.group(1), m.group(2)
    seen = set()
    for fm in re.finditer(r'=\s*(\d+)\s*;', body):
        tag = int(fm.group(1))
        if tag in seen:
            print(f"Duplicate field tag '{tag}' in Protobuf message '{msg_name}' in '{name}'")
        else:
            seen.add(tag)
PYEOF
            )
        fi
    # 3. GraphQL
    elif [[ "$base_lc" == *.graphql ]] || [[ "$base_lc" == *.gql ]]; then
        if ! grep -qE '(^|[^[:alnum:]_])(type|schema|query|mutation|input|interface|enum)([^[:alnum:]_]|$)' "$file"; then
            WARNINGS+=("GraphQL file '$base' contains no standard GraphQL type declarations.")
        fi
    fi
done

STATUS="pass"
if [ ${#ERRORS[@]} -gt 0 ]; then
    STATUS="fail"
elif [ ${#WARNINGS[@]} -gt 0 ]; then
    STATUS="warning"
fi

api_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

api_json_arr() {
    local out="" item
    for item in "$@"; do
        [ -z "$item" ] && continue
        [ -n "$out" ] && out+=","
        out+="\"$(api_json_esc "$item")\""
    done
    printf '[%s]' "$out"
}

if [ ${#CONTRACT_FILES[@]} -eq 0 ]; then
    MSG="No API contract files detected in workspace."
else
    MSG="Linted ${#CONTRACT_FILES[@]} contract files with ${#ERRORS[@]} errors and ${#WARNINGS[@]} warnings."
fi

if [ "$JSON_OUTPUT" = true ]; then
    ERR_JSON=$(api_json_arr "${ERRORS[@]:-}")
    WARN_JSON=$(api_json_arr "${WARNINGS[@]:-}")
    echo "{\"status\":\"$STATUS\",\"contracts_count\":${#CONTRACT_FILES[@]},\"errors_count\":${#ERRORS[@]},\"warnings_count\":${#WARNINGS[@]},\"errors\":$ERR_JSON,\"warnings\":$WARN_JSON,\"message\":\"$(api_json_esc "$MSG")\"}"
else
    echo "============================================="
    echo "API Contract Lint Summary"
    echo "============================================="
    echo "Status: $STATUS"
    echo "Contracts Scanned: ${#CONTRACT_FILES[@]}"
    echo "Errors: ${#ERRORS[@]}, Warnings: ${#WARNINGS[@]}"
    for err in "${ERRORS[@]:-}"; do [ -n "$err" ] && echo "  [ERROR] $err"; done
    for warn in "${WARNINGS[@]:-}"; do [ -n "$warn" ] && echo "  [WARN] $warn"; done
fi

if [ "$STRICT" = true ] && [ "$STATUS" != "pass" ]; then
    exit 1
else
    exit 0
fi
