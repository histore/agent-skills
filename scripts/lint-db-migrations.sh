#!/usr/bin/env bash
# Lints database migration scripts for naming conventions, duplicate versions, and dangerous DDL operations.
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

MIGRATION_FILES=()
for dir in "migrations" "db/migrations" "sql/migrations" "src" "prisma/migrations"; do
    if [ -d "$REPO_ROOT/$dir" ]; then
        while IFS= read -r f; do
            [ -z "$f" ] && continue
            bname=$(basename "$f")
            dname=$(dirname "$f")
            if echo "$dname" | grep -iqE 'migration|(^|/)(up|down)(/|$)' || [[ "$bname" =~ ^[0-9]{3,}_|^V[0-9]+__|\.[Uu][Pp]\.[Ss][Qq][Ll]$|\.[Dd][Oo][Ww][Nn]\.[Ss][Qq][Ll]$ ]]; then
                MIGRATION_FILES+=("$f")
            fi
        done < <(find "$REPO_ROOT/$dir" -type f \( -iname "*.sql" -o -iname "*.cs" -o -iname "*.py" \) -not -path "*/.git/*" -not -path "*/_agents/*" -not -path "*/.agents/*" -not -path "*/bin/*" -not -path "*/obj/*" -not -path "*/target/*" -not -path "*/node_modules/*" 2>/dev/null || true)
    fi
done

ERRORS=()
WARNINGS=()
SEEN_VERSIONS=""

for file in "${MIGRATION_FILES[@]:-}"; do
    [ -z "$file" ] && continue
    base=$(basename "$file")

    # Check version prefix
    if [[ "$base" =~ ^([Vv]?[0-9]+)[_-] ]]; then
        ver="${BASH_REMATCH[1]}"
        ver=$(echo "$ver" | tr '[:lower:]' '[:upper:]')
        if [[ $'\n'"$SEEN_VERSIONS"$'\n' == *$'\n'"$ver"$'\n'* ]]; then
            ERRORS+=("Duplicate migration version detected: '$ver' in file '$base'")
        else
            SEEN_VERSIONS+="${ver}"$'\n'
        fi
    fi

    # Check destructive SQL commands
    base_lc=$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')
    if [[ "$base_lc" == *.sql ]]; then
        if grep -iqE '(^|[^[:alnum:]_])DROP[[:space:]]+TABLE([^[:alnum:]_]|$)' "$file"; then
            WARNINGS+=("Destructive operation 'DROP TABLE' detected in '$base' without cascade safeguard.")
        fi
        if grep -iqE '(^|[^[:alnum:]_])TRUNCATE([[:space:]]+TABLE)?([^[:alnum:]_]|$)' "$file"; then
            WARNINGS+=("Destructive operation 'TRUNCATE' detected in '$base'.")
        fi
        if grep -iqE '(^|[^[:alnum:]_])ALTER[[:space:]]+TABLE[[:space:]]+.*(^|[^[:alnum:]_])DROP[[:space:]]+COLUMN([^[:alnum:]_]|$)' "$file"; then
            WARNINGS+=("Destructive operation 'DROP COLUMN' detected in '$base'.")
        fi

        # Rollback symmetry check for .up.sql
        if [[ "$base_lc" == *.up.sql ]]; then
            down_file="${file%.[Uu][Pp].[Ss][Qq][Ll]}.down.sql"
            if [ ! -f "$down_file" ]; then
                WARNINGS+=("Reversible migration missing matching down script: '$(basename "$down_file")' not found for '$base'")
            fi
        fi
    fi
done

STATUS="pass"
if [ ${#ERRORS[@]} -gt 0 ]; then
    STATUS="fail"
elif [ ${#WARNINGS[@]} -gt 0 ]; then
    STATUS="warning"
fi

db_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

db_json_arr() {
    local out="" item
    for item in "$@"; do
        [ -z "$item" ] && continue
        [ -n "$out" ] && out+=","
        out+="\"$(db_json_esc "$item")\""
    done
    printf '[%s]' "$out"
}

if [ ${#MIGRATION_FILES[@]} -eq 0 ]; then
    MSG="No database migration files detected in workspace."
else
    MSG="Linted ${#MIGRATION_FILES[@]} migration files with ${#ERRORS[@]} errors and ${#WARNINGS[@]} warnings."
fi

if [ "$JSON_OUTPUT" = true ]; then
    ERR_JSON=$(db_json_arr "${ERRORS[@]:-}")
    WARN_JSON=$(db_json_arr "${WARNINGS[@]:-}")
    echo "{\"status\":\"$STATUS\",\"migrations_count\":${#MIGRATION_FILES[@]},\"errors_count\":${#ERRORS[@]},\"warnings_count\":${#WARNINGS[@]},\"errors\":$ERR_JSON,\"warnings\":$WARN_JSON,\"message\":\"$(db_json_esc "$MSG")\"}"
else
    echo "============================================="
    echo "Database Migration Lint Summary"
    echo "============================================="
    echo "Status: $STATUS"
    echo "Migrations Scanned: ${#MIGRATION_FILES[@]}"
    echo "Errors: ${#ERRORS[@]}, Warnings: ${#WARNINGS[@]}"
    for err in "${ERRORS[@]:-}"; do [ -n "$err" ] && echo "  [ERROR] $err"; done
    for warn in "${WARNINGS[@]:-}"; do [ -n "$warn" ] && echo "  [WARN] $warn"; done
fi

if [ "$STRICT" = true ] && [ "$STATUS" != "pass" ]; then
    exit 1
else
    exit 0
fi
