#!/usr/bin/env bash
# Generates or updates CHANGELOG.md deterministically from git commits.
set -euo pipefail

REPO_ROOT=""
VERSION=""
RELEASE_DATE="$(date +%Y-%m-%d)"
OUTPUT_FILE=""
PREPEND=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo-root)
            if [[ $# -lt 2 ]]; then echo "Error: --repo-root requires a value" >&2; exit 1; fi
            REPO_ROOT="$2"
            shift 2
            ;;
        --version)
            if [[ $# -lt 2 ]]; then echo "Error: --version requires a value" >&2; exit 1; fi
            VERSION="$2"
            shift 2
            ;;
        --date|--release-date)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            RELEASE_DATE="$2"
            shift 2
            ;;
        --output)
            if [[ $# -lt 2 ]]; then echo "Error: --output requires a value" >&2; exit 1; fi
            OUTPUT_FILE="$2"
            shift 2
            ;;
        --prepend)
            PREPEND=true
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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 1. Determine tag range
LATEST_TAG=$(git -C "$REPO_ROOT" describe --tags --abbrev=0 2>/dev/null || echo "")
if [ -z "$LATEST_TAG" ]; then
    COMMITS=$(git -C "$REPO_ROOT" log --oneline --no-merges 2>/dev/null || echo "")
else
    COMMITS=$(git -C "$REPO_ROOT" log "${LATEST_TAG}..HEAD" --oneline --no-merges 2>/dev/null || echo "")
fi

# 2. Determine version if not given
if [ -z "$VERSION" ]; then
    if [ -f "$SCRIPT_DIR/calculate-semver.sh" ]; then
        VERSION=$(bash "$SCRIPT_DIR/calculate-semver.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null | grep -o '"next_version": *"[^"]*"' | cut -d'"' -f4 || echo "v0.1.0")
    fi
    if [ -z "$VERSION" ]; then
        VERSION="v0.1.0"
    fi
fi

# 3. Categorize commits
BREAKING=()
FEATURES=()
FIXES=()
PERF=()
REFACTOR=()
DOCS=()
CHORES=()
COUNT=0

if [ -n "$COMMITS" ]; then
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        COUNT=$((COUNT + 1))
        # strip hash
        msg="${line#* }"

        if echo "$msg" | grep -iqE "BREAKING[[:space:]]+CHANGE|!:"; then
            BREAKING+=("$msg")
        elif echo "$msg" | grep -qE "^feat(\([^)]+\))?:"; then
            clean=$(echo "$msg" | sed -E 's/^feat(\([^)]+\))?:[[:space:]]*//')
            FEATURES+=("$clean")
        elif echo "$msg" | grep -qE "^fix(\([^)]+\))?:"; then
            clean=$(echo "$msg" | sed -E 's/^fix(\([^)]+\))?:[[:space:]]*//')
            FIXES+=("$clean")
        elif echo "$msg" | grep -qE "^perf(\([^)]+\))?:"; then
            clean=$(echo "$msg" | sed -E 's/^perf(\([^)]+\))?:[[:space:]]*//')
            PERF+=("$clean")
        elif echo "$msg" | grep -qE "^refactor(\([^)]+\))?:"; then
            clean=$(echo "$msg" | sed -E 's/^refactor(\([^)]+\))?:[[:space:]]*//')
            REFACTOR+=("$clean")
        elif echo "$msg" | grep -qE "^docs(\([^)]+\))?:"; then
            clean=$(echo "$msg" | sed -E 's/^docs(\([^)]+\))?:[[:space:]]*//')
            DOCS+=("$clean")
        else
            clean=$(echo "$msg" | sed -E 's/^(chore|build|ci|test)(\([^)]+\))?:[[:space:]]*//')
            CHORES+=("$clean")
        fi
    done <<< "$COMMITS"
fi

# 4. Build Markdown (using literal newlines, never printf '%b' / echo -e)
NL=$'\n'
MD="## [$VERSION] - $RELEASE_DATE"

if [ ${#BREAKING[@]} -gt 0 ]; then
    MD+="${NL}${NL}### ⚠️ Breaking Changes"
    for item in "${BREAKING[@]}"; do
        MD+="${NL}- $item"
    done
fi

if [ ${#FEATURES[@]} -gt 0 ]; then
    MD+="${NL}${NL}### Added"
    for item in "${FEATURES[@]}"; do
        MD+="${NL}- $item"
    done
fi

if [ ${#FIXES[@]} -gt 0 ]; then
    MD+="${NL}${NL}### Fixed"
    for item in "${FIXES[@]}"; do
        MD+="${NL}- $item"
    done
fi

if [ ${#PERF[@]} -gt 0 ]; then
    MD+="${NL}${NL}### Performance"
    for item in "${PERF[@]}"; do
        MD+="${NL}- $item"
    done
fi

if [ ${#REFACTOR[@]} -gt 0 ]; then
    MD+="${NL}${NL}### Refactored"
    for item in "${REFACTOR[@]}"; do
        MD+="${NL}- $item"
    done
fi

if [ ${#DOCS[@]} -gt 0 ]; then
    MD+="${NL}${NL}### Documentation"
    for item in "${DOCS[@]}"; do
        MD+="${NL}- $item"
    done
fi

if [ ${#CHORES[@]} -gt 0 ]; then
    MD+="${NL}${NL}### Maintenance & Chores"
    for item in "${CHORES[@]}"; do
        MD+="${NL}- $item"
    done
fi

# 5. Handle output file
if [ -n "$OUTPUT_FILE" ]; then
    if [[ "$OUTPUT_FILE" = /* ]]; then
        OUT_PATH="$OUTPUT_FILE"
    else
        OUT_PATH="$REPO_ROOT/$OUTPUT_FILE"
    fi

    if [ -f "$OUT_PATH" ] && [ "$PREPEND" = true ]; then
        EXISTING=$(cat "$OUT_PATH")
        FIRST_LINE=$(printf '%s\n' "$EXISTING" | head -n 1 | tr -d '\r')
        if [[ "$FIRST_LINE" =~ ^#[[:space:]]+Changelog ]]; then
            REST=$(printf '%s\n' "$EXISTING" | tail -n +2 | sed -e '/./,$!d')
            printf '%s\n\n%s\n\n%s\n' "$FIRST_LINE" "$MD" "$REST" > "$OUT_PATH"
        else
            printf '%s\n\n%s\n' "$MD" "$EXISTING" > "$OUT_PATH"
        fi
    else
        printf '# Changelog\n\nAll notable changes to this project will be documented in this file.\n\n%s\n' "$MD" > "$OUT_PATH"
    fi
fi

cl_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

if [ "$JSON_OUTPUT" = true ]; then
    MD_ESC=$(cl_json_esc "$MD")
    echo "{\"version\":\"$(cl_json_esc "$VERSION")\",\"release_date\":\"$(cl_json_esc "$RELEASE_DATE")\",\"commits_analyzed\":$COUNT,\"breaking_count\":${#BREAKING[@]},\"features_count\":${#FEATURES[@]},\"fixes_count\":${#FIXES[@]},\"markdown\":\"$MD_ESC\"}"
else
    printf '%s\n' "$MD"
fi
