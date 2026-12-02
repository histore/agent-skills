#!/usr/bin/env bash
# Identifies unreferenced media assets and orphaned modular documentation files deterministically.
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
if [[ "$REPO_ROOT" != "/" ]]; then
    REPO_ROOT="${REPO_ROOT%/}"
fi

ORPHANED_ASSETS=()
ORPHANED_DOCS=()
ASSET_COUNT=0

TEXT_CORPUS_LIST=$(mktemp)
trap 'rm -f "$TEXT_CORPUS_LIST"' EXIT
find "$REPO_ROOT" -type f \
    \( -iname "*.md" -o -iname "*.html" -o -iname "*.htm" -o -iname "*.json" -o -iname "*.xml" -o -iname "*.yaml" -o -iname "*.yml" -o -iname "*.cs" -o -iname "*.rs" -o -iname "*.ts" -o -iname "*.js" -o -iname "*.py" -o -iname "*.go" -o -iname "*.css" \) \
    -not -path "*/.git/*" -not -path "*/_agents/*" -not -path "*/.agents/*" -not -path "*/node_modules/*" -not -path "*/bin/*" -not -path "*/obj/*" -not -path "*/target/*" \
    -print0 2>/dev/null > "$TEXT_CORPUS_LIST" || true

# 1. Collect asset files
while IFS= read -r -d '' asset; do
    [ -z "$asset" ] && continue
    ASSET_COUNT=$((ASSET_COUNT + 1))
    base=$(basename "$asset")
    found=""
    if [ -s "$TEXT_CORPUS_LIST" ]; then
        found=$(xargs -0 grep -Fil -- "$base" < "$TEXT_CORPUS_LIST" 2>/dev/null | head -n 1 || true)
    fi
    if [ -z "$found" ]; then
        rel="${asset#"${REPO_ROOT}/"}"
        ORPHANED_ASSETS+=("$rel")
    fi
done < <(find "$REPO_ROOT" -type f \( -iname "*.png" -o -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.svg" -o -iname "*.gif" -o -iname "*.webp" -o -iname "*.ico" \) -not -path "*/.git/*" -not -path "*/_agents/*" -not -path "*/.agents/*" -not -path "*/node_modules/*" -not -path "*/bin/*" -not -path "*/obj/*" -not -path "*/target/*" -print0 2>/dev/null || true)

# 2. Check modular docs
ARCH_INDEX="$REPO_ROOT/ARCHITECTURE.md"
REQ_INDEX="$REPO_ROOT/REQUIREMENTS.md"

if [ -d "$REPO_ROOT/docs/architecture/modules" ]; then
    while IFS= read -r -d '' mf; do
        [ -z "$mf" ] && continue
        base=$(basename "$mf")
        if [ ! -f "$ARCH_INDEX" ] || ! grep -Fiq -- "$base" "$ARCH_INDEX" 2>/dev/null; then
            rel="${mf#"${REPO_ROOT}/"}"
            ORPHANED_DOCS+=("$rel")
        fi
    done < <(find "$REPO_ROOT/docs/architecture/modules" -maxdepth 1 -type f -iname "*.md" -print0 2>/dev/null || true)
fi

if [ -d "$REPO_ROOT/docs/requirements/modules" ]; then
    while IFS= read -r -d '' rf; do
        [ -z "$rf" ] && continue
        base=$(basename "$rf")
        if [ ! -f "$REQ_INDEX" ] || ! grep -Fiq -- "$base" "$REQ_INDEX" 2>/dev/null; then
            rel="${rf#"${REPO_ROOT}/"}"
            ORPHANED_DOCS+=("$rel")
        fi
    done < <(find "$REPO_ROOT/docs/requirements/modules" -maxdepth 1 -type f -iname "*.md" -print0 2>/dev/null || true)
fi

oa_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

oa_json_arr() {
    local out="" item
    for item in "$@"; do
        [ -z "$item" ] && continue
        [ -n "$out" ] && out+=","
        out+="\"$(oa_json_esc "$item")\""
    done
    printf '[%s]' "$out"
}

TOTAL_ORPHANS=$((${#ORPHANED_ASSETS[@]} + ${#ORPHANED_DOCS[@]}))
STATUS="pass"
if [ "$TOTAL_ORPHANS" -gt 0 ]; then
    STATUS="warning"
fi

if [ "$TOTAL_ORPHANS" -eq 0 ]; then
    MSG="No orphaned assets or modular documentation files detected."
else
    MSG="Found $TOTAL_ORPHANS orphaned file(s)."
fi

if [ "$JSON_OUTPUT" = true ]; then
    ASSETS_JSON=$(oa_json_arr "${ORPHANED_ASSETS[@]:-}")
    DOCS_JSON=$(oa_json_arr "${ORPHANED_DOCS[@]:-}")
    echo "{\"status\":\"$STATUS\",\"assets_scanned\":$ASSET_COUNT,\"orphaned_assets\":$ASSETS_JSON,\"orphaned_docs\":$DOCS_JSON,\"total_orphaned_count\":$TOTAL_ORPHANS,\"message\":\"$(oa_json_esc "$MSG")\"}"
else
    STATUS_UP=$(printf '%s' "$STATUS" | tr '[:lower:]' '[:upper:]')
    echo "Asset Audit: ${STATUS_UP} (Scanned: ${ASSET_COUNT}, Orphans: ${TOTAL_ORPHANS})"
    for oa in "${ORPHANED_ASSETS[@]:-}"; do
        [ -n "$oa" ] && echo "  [Asset] $oa"
    done
    for od in "${ORPHANED_DOCS[@]:-}"; do
        [ -n "$od" ] && echo "  [Doc] $od"
    done
fi

if [ "$STRICT" = true ] && [ "$TOTAL_ORPHANS" -gt 0 ]; then
    exit 1
else
    exit 0
fi
