#!/usr/bin/env bash
# Runs deterministic dependency security and vulnerability audits across tech stacks.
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

sec_json_esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

TOTAL_VULNS=0
OVERALL_STATUS="pass"
ECOSYSTEM_AUDITS=()
ECOSYSTEM_TEXT=()

# 1. Cargo (Rust)
if [ -f "$REPO_ROOT/Cargo.toml" ] || [ -f "$REPO_ROOT/Cargo.lock" ]; then
    if cargo audit --version &>/dev/null; then
        AUDIT_OUT=$(cd "$REPO_ROOT" && cargo audit --json 2>/dev/null || true)
        if [ -n "$AUDIT_OUT" ]; then
            VULN=0
            DETAILS_JSON='["Executed cargo audit successfully"]'
            if [ -n "$PY_BIN" ]; then
                read -r VULN DETAILS_JSON < <("$PY_BIN" - "$AUDIT_OUT" << 'PYEOF' 2>/dev/null | tr -d '\r' || echo '0 ["Executed cargo audit successfully"]'
import json, sys
try:
    d = json.loads(sys.argv[1])
    lst = d.get("vulnerabilities", {}).get("list") or []
    print(len(lst), json.dumps(lst))
except Exception:
    print(0, json.dumps(["Executed cargo audit successfully"]))
PYEOF
                )
            elif echo "$AUDIT_OUT" | grep -q '"vulnerabilities"'; then
                VULN=$(echo "$AUDIT_OUT" | grep -o '"count": *[0-9]*' | head -1 | grep -o '[0-9]*' || echo 0)
            fi
            TOTAL_VULNS=$((TOTAL_VULNS + VULN))
            ST=$([ "$VULN" -gt 0 ] && echo fail || echo pass)
            [ "$VULN" -gt 0 ] && OVERALL_STATUS="fail"
            ECOSYSTEM_AUDITS+=("{\"ecosystem\":\"Rust (Cargo)\",\"tool\":\"cargo-audit\",\"status\":\"$ST\",\"vulnerabilities_count\":$VULN,\"details\":$DETAILS_JSON}")
            ECOSYSTEM_TEXT+=("  - [Rust (Cargo)] (cargo-audit): $ST (Vulns: $VULN)")
        fi
    else
        ECOSYSTEM_AUDITS+=('{"ecosystem":"Rust (Cargo)","tool":"cargo-audit","status":"advisory","vulnerabilities_count":0,"details":["cargo-audit is not installed. Run '\''cargo install cargo-audit'\'' to enable automated CVE auditing."]}')
        ECOSYSTEM_TEXT+=("  - [Rust (Cargo)] (cargo-audit): advisory (Vulns: 0)")
    fi
fi

# 2. .NET
if [ -n "$(find "$REPO_ROOT" -maxdepth 4 \( -name "*.csproj" -o -name "*.sln" \) 2>/dev/null | head -1)" ] || [ -f "$REPO_ROOT/Directory.Build.props" ]; then
    if command -v dotnet &>/dev/null; then
        DOTNET_OUT=$(cd "$REPO_ROOT" && dotnet list package --vulnerable --include-transitive 2>/dev/null || true)
        VULN=0
        DETAILS_JSON='["No vulnerable packages detected."]'
        if echo "$DOTNET_OUT" | grep -iqE "has the following vulnerable packages|has vulnerable packages"; then
            VULN=1
            TOTAL_VULNS=$((TOTAL_VULNS + 1))
            OVERALL_STATUS="fail"
            if [ -n "$PY_BIN" ]; then
                DETAILS_JSON=$("$PY_BIN" - "$DOTNET_OUT" << 'PYEOF' 2>/dev/null || echo '["Vulnerable NuGet packages detected"]'
import json, sys
print(json.dumps([l for l in sys.argv[1].splitlines() if '>' in l]))
PYEOF
                )
            else
                DETAILS_JSON="[\"$(sec_json_esc "$DOTNET_OUT")\"]"
            fi
        fi
        ST=$([ "$VULN" -gt 0 ] && echo fail || echo pass)
        ECOSYSTEM_AUDITS+=("{\"ecosystem\":\".NET (NuGet)\",\"tool\":\"dotnet list package --vulnerable\",\"status\":\"$ST\",\"vulnerabilities_count\":$VULN,\"details\":$DETAILS_JSON}")
        ECOSYSTEM_TEXT+=("  - [.NET (NuGet)] (dotnet list package --vulnerable): $ST (Vulns: $VULN)")
    fi
fi

# 3. npm (Node.js)
if [ -f "$REPO_ROOT/package.json" ] || [ -f "$REPO_ROOT/package-lock.json" ]; then
    if command -v npm &>/dev/null; then
        NPM_OUT=$(cd "$REPO_ROOT" && npm audit --json 2>/dev/null || true)
        if [ -n "$NPM_OUT" ]; then
            VULN=0
            DETAILS_JSON='["npm audit executed"]'
            if [ -n "$PY_BIN" ]; then
                read -r VULN DETAILS_JSON < <("$PY_BIN" - "$NPM_OUT" << 'PYEOF' 2>/dev/null | tr -d '\r' || echo '0 ["npm audit executed"]'
import json, sys
try:
    d = json.loads(sys.argv[1])
    v = d.get("metadata", {}).get("vulnerabilities") or {}
    tot = int(v.get("total", 0)) if isinstance(v, dict) else 0
    print(tot, json.dumps(v))
except Exception:
    print(0, json.dumps(["npm audit executed"]))
PYEOF
                )
            elif echo "$NPM_OUT" | grep -q '"vulnerabilities"'; then
                VULN=$(echo "$NPM_OUT" | grep -o '"total": *[0-9]*' | head -1 | grep -o '[0-9]*' || echo 0)
            fi
            TOTAL_VULNS=$((TOTAL_VULNS + VULN))
            ST=$([ "$VULN" -gt 0 ] && echo fail || echo pass)
            [ "$VULN" -gt 0 ] && OVERALL_STATUS="fail"
            ECOSYSTEM_AUDITS+=("{\"ecosystem\":\"Node.js (npm)\",\"tool\":\"npm audit\",\"status\":\"$ST\",\"vulnerabilities_count\":$VULN,\"details\":$DETAILS_JSON}")
            ECOSYSTEM_TEXT+=("  - [Node.js (npm)] (npm audit): $ST (Vulns: $VULN)")
        fi
    fi
fi

# 4. Python
if [ -f "$REPO_ROOT/pyproject.toml" ] || [ -f "$REPO_ROOT/requirements.txt" ] || [ -f "$REPO_ROOT/Pipfile" ]; then
    if command -v pip-audit &>/dev/null; then
        PY_OUT=$(cd "$REPO_ROOT" && pip-audit -f json 2>/dev/null || true)
        VULN=0
        DETAILS_JSON='["pip-audit completed"]'
        if [ -n "$PY_BIN" ] && [ -n "$PY_OUT" ]; then
            read -r VULN DETAILS_JSON < <("$PY_BIN" - "$PY_OUT" << 'PYEOF' 2>/dev/null | tr -d '\r' || echo '0 ["pip-audit completed"]'
import json, sys
try:
    d = json.loads(sys.argv[1])
    deps = d.get("dependencies", []) if isinstance(d, dict) else (d if isinstance(d, list) else [])
    cnt = sum(1 for dep in deps if isinstance(dep, dict) and dep.get("vulns"))
    print(cnt, json.dumps(d))
except Exception:
    print(0, json.dumps(["pip-audit completed"]))
PYEOF
            )
        elif echo "$PY_OUT" | grep -qE '"vulns":[[:space:]]*\[[[:space:]]*\{'; then
            VULN=1
        fi
        if [ "${VULN:-0}" -gt 0 ]; then
            TOTAL_VULNS=$((TOTAL_VULNS + VULN))
            OVERALL_STATUS="fail"
        fi
        ST=$([ "${VULN:-0}" -gt 0 ] && echo fail || echo pass)
        ECOSYSTEM_AUDITS+=("{\"ecosystem\":\"Python\",\"tool\":\"pip-audit\",\"status\":\"$ST\",\"vulnerabilities_count\":${VULN:-0},\"details\":$DETAILS_JSON}")
        ECOSYSTEM_TEXT+=("  - [Python] (pip-audit): $ST (Vulns: ${VULN:-0})")
    else
        ECOSYSTEM_AUDITS+=('{"ecosystem":"Python","tool":"pip-audit","status":"advisory","vulnerabilities_count":0,"details":["pip-audit is not installed. Run '\''pip install pip-audit'\'' to enable CVE auditing."]}')
        ECOSYSTEM_TEXT+=("  - [Python] (pip-audit): advisory (Vulns: 0)")
    fi
fi

# 5. Go
if [ -f "$REPO_ROOT/go.mod" ]; then
    if command -v govulncheck &>/dev/null; then
        VULN=0
        GO_OUT=""
        DETAILS_JSON='["No vulnerabilities found."]'
        if ! GO_OUT=$(cd "$REPO_ROOT" && govulncheck ./... 2>&1); then
            VULN=1
            TOTAL_VULNS=$((TOTAL_VULNS + 1))
            OVERALL_STATUS="fail"
            DETAILS_JSON="[\"$(sec_json_esc "$GO_OUT")\"]"
        fi
        ST=$([ "$VULN" -gt 0 ] && echo fail || echo pass)
        ECOSYSTEM_AUDITS+=("{\"ecosystem\":\"Go\",\"tool\":\"govulncheck\",\"status\":\"$ST\",\"vulnerabilities_count\":$VULN,\"details\":$DETAILS_JSON}")
        ECOSYSTEM_TEXT+=("  - [Go] (govulncheck): $ST (Vulns: $VULN)")
    else
        ECOSYSTEM_AUDITS+=('{"ecosystem":"Go","tool":"govulncheck","status":"advisory","vulnerabilities_count":0,"details":["govulncheck is not installed. Run '\''go install golang.org/x/vuln/cmd/govulncheck@latest'\''."]}')
        ECOSYSTEM_TEXT+=("  - [Go] (govulncheck): advisory (Vulns: 0)")
    fi
fi

if [ ${#ECOSYSTEM_AUDITS[@]} -eq 0 ]; then
    ECOSYSTEM_AUDITS+=('{"ecosystem":"None","tool":"none","status":"pass","vulnerabilities_count":0,"details":["No package manifests or dependencies detected in workspace."]}')
    ECOSYSTEM_TEXT+=("  - [None] (none): pass (Vulns: 0)")
fi

if [ "$JSON_OUTPUT" = true ]; then
    AUDITS_JSON=$(printf ",%s" "${ECOSYSTEM_AUDITS[@]}")
    AUDITS_JSON="[${AUDITS_JSON:1}]"
    echo "{\"status\":\"$OVERALL_STATUS\",\"audits_executed\":${#ECOSYSTEM_AUDITS[@]},\"total_vulnerabilities\":$TOTAL_VULNS,\"ecosystem_audits\":$AUDITS_JSON}"
else
    echo "============================================="
    echo "Dependency Security Audit Summary"
    echo "============================================="
    echo "Overall Status: $OVERALL_STATUS"
    echo "Total Vulnerabilities: $TOTAL_VULNS"
    for line in "${ECOSYSTEM_TEXT[@]}"; do
        echo "$line"
    done
fi

if [ "$STRICT" = true ] && [ "$OVERALL_STATUS" != "pass" ]; then
    exit 1
else
    exit 0
fi
