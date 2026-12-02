#!/usr/bin/env bash
# Lints GitHub Actions CI/CD workflows for syntax, structure, permissions, and PowerShell hygiene.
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

WORKFLOW_FILES=()
if [ -d "$REPO_ROOT/.github/workflows" ]; then
    while IFS= read -r f; do
        [ -n "$f" ] && WORKFLOW_FILES+=("$f")
    done < <(find "$REPO_ROOT/.github/workflows" -maxdepth 1 -type f \( -iname "*.yml" -o -iname "*.yaml" \) 2>/dev/null || true)
fi

ERRORS=()
WARNINGS=()

for wf in "${WORKFLOW_FILES[@]:-}"; do
    [ -z "$wf" ] && continue
    base=$(basename "$wf")
    if [ ! -s "$wf" ]; then
        WARNINGS+=("Workflow file '$base' is empty.")
        continue
    fi

    if ! grep -qE '^name[[:space:]]*:' "$wf"; then
        WARNINGS+=("Workflow file '$base' missing top-level 'name:' attribute.")
    fi
    if ! grep -qE '^on[[:space:]]*:' "$wf"; then
        ERRORS+=("Workflow file '$base' missing mandatory 'on:' trigger definition.")
    fi
    if ! grep -qE '^jobs[[:space:]]*:' "$wf"; then
        ERRORS+=("Workflow file '$base' missing mandatory 'jobs:' section.")
    fi
    if ! grep -qE '^[[:space:]]*permissions[[:space:]]*:' "$wf"; then
        WARNINGS+=("Workflow file '$base' does not explicitly restrict GITHUB_TOKEN 'permissions:'.")
    fi

    line_no=0
    while IFS= read -r line || [ -n "$line" ]; do
        line_no=$((line_no + 1))
        if echo "$line" | grep -qE '^[[:space:]]*([-[:space:]]+)?run[[:space:]]*:.*(^|[^[:alnum:]_])(pwsh|powershell)(\.exe)?([^[:alnum:]_]|$)' && ! echo "$line" | grep -q -- '-NoProfile'; then
            WARNINGS+=("Workflow file '$base' line $line_no: PowerShell invocation without '-NoProfile' detected.")
        fi
    done < "$wf"
done

STATUS="pass"
if [ ${#ERRORS[@]} -gt 0 ]; then
    STATUS="fail"
elif [ ${#WARNINGS[@]} -gt 0 ]; then
    STATUS="warning"
fi

wf_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

wf_json_arr() {
    local out="" item
    for item in "$@"; do
        [ -z "$item" ] && continue
        [ -n "$out" ] && out+=","
        out+="\"$(wf_json_esc "$item")\""
    done
    printf '[%s]' "$out"
}

if [ ${#WORKFLOW_FILES[@]} -eq 0 ]; then
    MSG="No GitHub Actions workflows found in workspace."
else
    MSG="Linted ${#WORKFLOW_FILES[@]} workflow(s) with ${#ERRORS[@]} errors and ${#WARNINGS[@]} warnings."
fi

if [ "$JSON_OUTPUT" = true ]; then
    ERR_JSON=$(wf_json_arr "${ERRORS[@]:-}")
    WARN_JSON=$(wf_json_arr "${WARNINGS[@]:-}")
    echo "{\"status\":\"$STATUS\",\"workflows_count\":${#WORKFLOW_FILES[@]},\"errors_count\":${#ERRORS[@]},\"warnings_count\":${#WARNINGS[@]},\"errors\":$ERR_JSON,\"warnings\":$WARN_JSON,\"message\":\"$(wf_json_esc "$MSG")\"}"
else
    echo "============================================="
    echo "CI/CD Workflow Lint Summary"
    echo "============================================="
    echo "Status: $STATUS"
    echo "Workflows Scanned: ${#WORKFLOW_FILES[@]}"
    echo "Errors: ${#ERRORS[@]}, Warnings: ${#WARNINGS[@]}"
    for err in "${ERRORS[@]:-}"; do [ -n "$err" ] && echo "  [ERROR] $err"; done
    for warn in "${WARNINGS[@]:-}"; do [ -n "$warn" ] && echo "  [WARN] $warn"; done
fi

if [ "$STRICT" = true ] && [ ${#ERRORS[@]} -gt 0 ]; then
    exit 1
else
    exit 0
fi
