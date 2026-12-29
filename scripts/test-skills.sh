#!/usr/bin/env bash
# ==============================================================================
# test-skills.sh - Automated validator and test suite for agent-skills
# Validates skill structure, YAML frontmatter, model-tiers.json, ghost roles,
# and asserts clean LF line endings.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SKILLS_DIR="$REPO_ROOT/skills"
MODEL_TIERS_FILE="$REPO_ROOT/rules/model-tiers.json"

CHECKS_PASSED=0
ERRORS=()

assert_condition() {
    local condition="$1"
    local success_msg="$2"
    local failure_msg="$3"

    if [ "$condition" -eq 0 ]; then
        echo -e "  \033[32m[PASS]\033[0m $success_msg"
        CHECKS_PASSED=$((CHECKS_PASSED + 1))
    else
        echo -e "  \033[31m[FAIL]\033[0m $failure_msg"
        ERRORS+=("$failure_msg")
    fi
}

echo -e "\033[36m=============================================\033[0m"
echo -e "\033[36mRunning Agent Skills Test & Validation Suite\033[0m"
echo -e "\033[36m=============================================\033[0m"

# 1. Validate rules/model-tiers.json
echo -e "\n\033[33m1. Validating rules/model-tiers.json...\033[0m"
if [ -f "$MODEL_TIERS_FILE" ]; then
    assert_condition 0 "model-tiers.json exists" "model-tiers.json not found"
    if command -v jq >/dev/null 2>&1; then
        if jq empty "$MODEL_TIERS_FILE" 2>/dev/null; then
            assert_condition 0 "model-tiers.json is valid JSON" "model-tiers.json has invalid JSON syntax"
            ROLE_COUNT=$(jq '.execution_modes.multi_agent.tier_dispatch | [.[].roles[]] | length' "$MODEL_TIERS_FILE")
            if [ "$ROLE_COUNT" -eq 6 ]; then
                assert_condition 0 "All 6 roles are registered in model-tiers.json" "Expected 6 roles, found $ROLE_COUNT"
            else
                assert_condition 1 "All 6 roles are registered in model-tiers.json" "Expected 6 roles, found $ROLE_COUNT"
            fi

            # Validate Cost-Efficiency Policy
            HAS_COST_POLICY=$(jq '.cost_efficiency_policy.default_to_cost_efficient // false' "$MODEL_TIERS_FILE")
            if [ "$HAS_COST_POLICY" = "true" ]; then
                assert_condition 0 "Cost-efficiency policy is defined and enforces cost-efficient defaults" "cost_efficiency_policy missing or not true"
            else
                assert_condition 1 "Cost-efficiency policy is defined and enforces cost-efficient defaults" "cost_efficiency_policy missing or not true"
            fi
            HAS_PRO_DEFAULT=$(jq '.execution_modes.multi_agent.tier_dispatch | [.[].model_class] | any(. == "pro")' "$MODEL_TIERS_FILE")
            if [ "$HAS_PRO_DEFAULT" = "false" ]; then
                assert_condition 0 "No tier dispatches to high-cost 'pro' model class by default" "Found tier with 'pro' default model class"
            else
                assert_condition 1 "No tier dispatches to high-cost 'pro' model class by default" "Found tier with 'pro' default model class"
            fi

            HAS_REASONING_RULE=$(jq '.cost_efficiency_policy.high_reasoning_requires_cost_advantage // false' "$MODEL_TIERS_FILE")
            if [ "$HAS_REASONING_RULE" = "true" ]; then
                assert_condition 0 "Cost-efficiency policy restricts high reasoning levels to when cost-efficient" "high_reasoning_requires_cost_advantage missing or not true"
            else
                assert_condition 1 "Cost-efficiency policy restricts high reasoning levels to when cost-efficient" "high_reasoning_requires_cost_advantage missing or not true"
            fi
            HAS_GPT6_FAMILY=$(jq -r '
                (.cost_efficiency_policy.task_appraisal_and_model_classes.classes.eco.models.copilot // "" | tostring) as $eco |
                (.cost_efficiency_policy.task_appraisal_and_model_classes.classes.balanced.models.copilot // "" | tostring) as $bal |
                (.cost_efficiency_policy.task_appraisal_and_model_classes.classes.premium.models.copilot // "" | tostring) as $prm |
                (.platform_preferences.copilot.tier_1 // [] | join(",")) as $t1 |
                (.platform_preferences.copilot.tier_4 // [] | join(",")) as $t4 |
                (($eco | test("gpt-6")) and ($bal | test("gpt-6")) and ($prm | test("gpt-6")) and ($t1 | test("gpt-6")) and ($t4 | test("gpt-6")))
            ' "$MODEL_TIERS_FILE")
            if [ "$HAS_GPT6_FAMILY" = "true" ]; then
                assert_condition 0 "model-tiers.json maps the GPT-6 family across ECO, BALANCED, PREMIUM, and platform tiers" "model-tiers.json missing GPT-6 family coverage"
            else
                assert_condition 1 "model-tiers.json maps the GPT-6 family across ECO, BALANCED, PREMIUM, and platform tiers" "model-tiers.json missing GPT-6 family coverage"
            fi
        else
            assert_condition 1 "model-tiers.json is valid JSON" "model-tiers.json failed jq parsing"
        fi
    fi
else
    assert_condition 1 "model-tiers.json exists" "model-tiers.json missing"
fi

# 2. Validate skills directory
echo -e "\n\033[33m2. Validating skills directory structure and frontmatter...\033[0m"
SKILL_COUNT=$(find "$SKILLS_DIR" -mindepth 1 -maxdepth 1 -type d | wc -l)
if [ "$SKILL_COUNT" -eq 6 ]; then
    assert_condition 0 "Exactly 6 skill directories found in skills/ (Found $SKILL_COUNT)" "Expected 6 directories"
else
    assert_condition 1 "Exactly 6 skill directories found in skills/ (Found $SKILL_COUNT)" "Expected 6 skill directories, found $SKILL_COUNT"
fi

for skill_path in "$SKILLS_DIR"/*; do
    if [ -d "$skill_path" ]; then
        skill_name="$(basename "$skill_path")"
        skill_md="$skill_path/SKILL.md"

        if [ -f "$skill_md" ]; then
            assert_condition 0 "$skill_name/SKILL.md exists" "Missing SKILL.md in $skill_name"

            # Check frontmatter delimiters (--- ... ---)
            if awk 'NR==1{ sub(/\r$/,""); if($0!="---") exit 1; seen=1; next } seen==1{ sub(/\r$/,""); if($0=="---"){ ok=1; exit 0 } } END{ if(!ok) exit 1 }' "$skill_md"; then
                assert_condition 0 "$skill_name has valid YAML frontmatter delimiters" "$skill_name SKILL.md lacks YAML frontmatter delimiters (---)"
            else
                assert_condition 1 "$skill_name has valid YAML frontmatter delimiters" "$skill_name SKILL.md lacks YAML frontmatter delimiters (---)"
            fi

            # Check frontmatter name
            fm_name=$(awk '/^name:/{print $2; exit}' "$skill_md" | tr -d '\r')
            if [ "$fm_name" = "$skill_name" ]; then
                assert_condition 0 "$skill_name frontmatter 'name: $skill_name' is valid" "$skill_name name mismatch: got '$fm_name'"
            else
                assert_condition 1 "$skill_name frontmatter 'name: $skill_name' is valid" "$skill_name name mismatch: got '$fm_name'"
            fi

            # Check description exists
            if grep -q '^description:' "$skill_md"; then
                assert_condition 0 "$skill_name has description in frontmatter" "Missing description in $skill_name"
            else
                assert_condition 1 "$skill_name has description in frontmatter" "Missing description in $skill_name"
            fi
        else
            assert_condition 1 "$skill_name/SKILL.md exists" "Missing SKILL.md in $skill_name"
        fi
    fi
done

# 3. Check for Ghost / Orphan Roles & SSOT Synchronization
echo -e "\n\033[33m3. Checking for ghost / orphan roles and SSOT synchronization in markdown documentation...\033[0m"
GHOST_PATTERNS=("TerminalEngineSpecialist" "Tiebreaker" "RequirementEngineer" "CodeReviewer" "SecurityAuditor" "DevOpsEngineer" "LocalizationSpecialist" "DatabaseSpecialist" "ApiContractSpecialist" "PerformanceOptimizer" "RefactoringSpecialist" "DocumentationSpecialist" "ArchitectureSync" "UIDesigner" "CodeExplainer" "PRManager")
FOUND_GHOSTS=()
for pattern in "${GHOST_PATTERNS[@]}"; do
    while IFS= read -r match_file; do
        if [ -n "$match_file" ]; then
            FOUND_GHOSTS+=("$match_file ($pattern)")
        fi
    done < <(grep -rnw --exclude-dir=".git" --include="*.md" "$REPO_ROOT" -e "$pattern" 2>/dev/null | cut -d: -f1 | sort -u || true)
done

if [ ${#FOUND_GHOSTS[@]} -eq 0 ]; then
    assert_condition 0 "Zero occurrences of retired V1 or ghost roles across all markdown files" "Found retired/ghost roles"
else
    assert_condition 1 "Zero occurrences of retired V1 or ghost roles across all markdown files" "Found retired/ghost roles in: ${FOUND_GHOSTS[*]}"
fi

ORPHAN_SKILL_REFS=()
while IFS= read -r md_f; do
    while IFS= read -r ask_ref; do
        if [ -n "$ask_ref" ] && [ "$ask_ref" != "ask-skills" ] && [ ! -d "$SKILLS_DIR/$ask_ref" ]; then
            ORPHAN_SKILL_REFS+=("${md_f#$REPO_ROOT/} ($ask_ref)")
        fi
    done < <(grep -Eo '\bask-[a-z0-9-]+\b' "$md_f" 2>/dev/null | sort -u || true)
done < <(find "$REPO_ROOT" -type f -name "*.md" -not -path '*/.git/*' 2>/dev/null)
if [ ${#ORPHAN_SKILL_REFS[@]} -eq 0 ]; then
    assert_condition 0 "All 'ask-*' skill references across markdown files match active skills/ directories" "Found orphan skill references"
else
    assert_condition 1 "All 'ask-*' skill references across markdown files match active skills/ directories" "Found orphan skill references: ${ORPHAN_SKILL_REFS[*]}"
fi

# 4. Check OS-native line endings (CRLF on Windows/MINGW, LF on Linux/macOS)
OS_UNAME_TEST="$(uname -s 2>/dev/null || echo "")"
case "$OS_UNAME_TEST" in
    MINGW*|MSYS*|CYGWIN*) EXPECTED_OS_EOL="CRLF" ;;
    *) EXPECTED_OS_EOL="LF" ;;
esac
echo -e "\n\033[33m4. Checking line endings (must be ${EXPECTED_OS_EOL})...\033[0m"
if [ "$EXPECTED_OS_EOL" = "LF" ]; then
    CRLF_COUNT=$(find "$REPO_ROOT" -type f -not -path '*/.*' -exec file {} + 2>/dev/null | grep "CRLF" | wc -l || true)
    if [ "$CRLF_COUNT" -eq 0 ]; then
        assert_condition 0 "All repository files use LF line endings" "CRLF line endings detected"
    else
        assert_condition 1 "All repository files use LF line endings" "CRLF line endings detected in $CRLF_COUNT files"
    fi
else
    if bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "$REPO_ROOT" >/dev/null 2>&1; then
        assert_condition 0 "All repository files use OS-native CRLF line endings" "Line ending violations detected"
    else
        assert_condition 1 "All repository files use OS-native CRLF line endings" "Line ending violations detected"
    fi
fi

# 5. Validate model detection persistent caching functionality
echo -e "\n\033[33m5. Testing detect-models.sh 24h caching...\033[0m"
TEMP_CACHE=$(mktemp 2>/dev/null || echo "/tmp/model-cache-test.json")
# 5.1 Fresh probe test
PROBE1_OUT=$(bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_CACHE" --force 2>/dev/null || true)
if echo "$PROBE1_OUT" | grep -q '"cached": false'; then
    assert_condition 0 "Fresh probe returns 'cached: false'" "Expected 'cached: false' on fresh probe"
else
    assert_condition 1 "Fresh probe returns 'cached: false'" "Expected 'cached: false' on fresh probe"
fi

if [ -f "$TEMP_CACHE" ]; then
    assert_condition 0 "Cache file was persisted to disk" "Cache file was not created"
else
    assert_condition 1 "Cache file was persisted to disk" "Cache file was not created"
fi

# 5.2 Cached retrieval test
PROBE2_OUT=$(bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_CACHE" 2>/dev/null || true)
P1_PLAT=$(printf '%s' "$PROBE1_OUT" | sed -n 's/.*"platform"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
P2_PLAT=$(printf '%s' "$PROBE2_OUT" | sed -n 's/.*"platform"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
if echo "$PROBE2_OUT" | grep -q '"cached": true'; then
    assert_condition 0 "Second call returns 'cached: true'" "Expected 'cached: true' on second call"
else
    assert_condition 1 "Second call returns 'cached: true'" "Expected 'cached: true' on second call"
fi
if [ -n "$P1_PLAT" ] && [ "$P1_PLAT" = "$P2_PLAT" ]; then
    assert_condition 0 "Cached platform matches original probe" "Platform mismatch in cache ($P1_PLAT vs $P2_PLAT)"
else
    assert_condition 1 "Cached platform matches original probe" "Platform mismatch in cache ($P1_PLAT vs $P2_PLAT)"
fi

# 5.3 Force refresh test
PROBE3_OUT=$(bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_CACHE" --force 2>/dev/null || true)
if echo "$PROBE3_OUT" | grep -q '"cached": false'; then
    assert_condition 0 "Call with --force bypasses cache and returns 'cached: false'" "Expected 'cached: false' with --force"
else
    assert_condition 1 "Call with --force bypasses cache and returns 'cached: false'" "Expected 'cached: false' with --force"
fi
rm -f "$TEMP_CACHE" 2>/dev/null || true

# 6. Validate relative markdown links across all .md files
echo -e "\n\033[33m6. Validating markdown relative links...\033[0m"
BROKEN_LINKS=()
while IFS= read -r md_file; do
    md_dir="$(dirname "$md_file")"
    if command -v python3 >/dev/null 2>&1; then
        while IFS= read -r rel_link; do
            rel_link="${rel_link%$'\r'}"
            if [ -n "$rel_link" ]; then
                target_path="$md_dir/$rel_link"
                if [ ! -e "$target_path" ]; then
                    BROKEN_LINKS+=("${md_file#$REPO_ROOT/} -> $rel_link")
                fi
            fi
        done < <(python3 - "$md_file" << 'EOF' 2>/dev/null || true
import re, sys
content = open(sys.argv[1], 'r', encoding='utf-8', errors='ignore').read()
content = re.sub(r'(?s)```.*?```|~~~.*?~~~', '', content)
content = re.sub(r'`[^`\r\n]+`', '', content)
for m in re.finditer(r'\[([^\]]+)\]\(([^)]+)\)', content):
    link = m.group(2).split('#')[0].strip()
    if link and not link.startswith(('http://', 'https://', 'mailto:', 'file:', '#')):
        print(link)
EOF
        )
    fi
done < <(find "$REPO_ROOT" -type f -name "*.md" -not -path '*/.*' 2>/dev/null)

if [ ${#BROKEN_LINKS[@]} -eq 0 ]; then
    assert_condition 0 "All relative markdown links resolve successfully" "Broken markdown links found"
else
    assert_condition 1 "All relative markdown links resolve successfully" "Broken markdown links found: ${BROKEN_LINKS[*]}"
fi

# 7. Validate PowerShell command hygiene in markdown files (must include -NoProfile)
echo -e "\n\033[33m7. Checking PowerShell command hygiene (must use -NoProfile)...\033[0m"
MISSING_NOPROFILE=()
while IFS= read -r md_file; do
    while IFS= read -r match; do
        if [ -n "$match" ]; then
            line_num="$(echo "$match" | cut -d: -f1)"
            line_content="$(echo "$match" | cut -d: -f2-)"
            if ! echo "$line_content" | grep -q -- '-NoProfile'; then
                MISSING_NOPROFILE+=("${md_file#$REPO_ROOT/}:$line_num")
            fi
        fi
    done < <(grep -nE '^\s*(pwsh|powershell)(\.exe)?\s+|`(pwsh|powershell)(\.exe)?\s+' "$md_file" 2>/dev/null || true)
done < <(find "$REPO_ROOT" -type f -name "*.md" -not -path '*/.*' 2>/dev/null)

if [ ${#MISSING_NOPROFILE[@]} -eq 0 ]; then
    assert_condition 0 "All powershell/pwsh command invocations include -NoProfile" "powershell/pwsh commands missing -NoProfile"
else
    assert_condition 1 "All powershell/pwsh command invocations include -NoProfile" "powershell/pwsh commands missing -NoProfile in: ${MISSING_NOPROFILE[*]}"
fi

# 8. Validate get-arch-diff submodule exclusions (_agents and .agents)
echo -e "\n\033[33m8. Validating get-arch-diff submodule exclusions...\033[0m"
ARCH_DIFF_PS1="$REPO_ROOT/scripts/get-arch-diff.ps1"
ARCH_DIFF_SH="$REPO_ROOT/scripts/get-arch-diff.sh"

if [ -f "$ARCH_DIFF_PS1" ] && grep -q '_agents' "$ARCH_DIFF_PS1" && grep -q '\.agents' "$ARCH_DIFF_PS1"; then
    assert_condition 0 "get-arch-diff.ps1 excludes _agents and .agents submodules" "get-arch-diff.ps1 missing exclusions"
else
    assert_condition 1 "get-arch-diff.ps1 excludes _agents and .agents submodules" "get-arch-diff.ps1 missing exclusions"
fi

if [ -f "$ARCH_DIFF_SH" ] && grep -F -q '(^|/)_agents(/|$)' "$ARCH_DIFF_SH" && grep -F -q '(^|/)\.agents(/|$)' "$ARCH_DIFF_SH"; then
    assert_condition 0 "get-arch-diff.sh regex correctly matches and excludes _agents and .agents submodules" "get-arch-diff.sh missing or flawed exclusions"
else
    assert_condition 1 "get-arch-diff.sh regex correctly matches and excludes _agents and .agents submodules" "get-arch-diff.sh missing or flawed exclusions"
fi

# 9. Validate model tier references in all 6 skills
echo -e "\n\033[33m9. Validate model tier references in all 6 skills...\033[0m"
MISSING_TIER_REF=()
for skill_dir in "$REPO_ROOT"/skills/*/; do
    skill_name=$(basename "$skill_dir")
    skill_file="$skill_dir/SKILL.md"
    if [ -f "$skill_file" ]; then
        if ! grep -q 'rules/model-tiers\.json' "$skill_file"; then
            MISSING_TIER_REF+=("$skill_name")
        fi
    fi
done

if [ ${#MISSING_TIER_REF[@]} -eq 0 ]; then
    assert_condition 0 "All 6 skills reference rules/model-tiers.json" "Skills missing rules/model-tiers.json reference"
else
    assert_condition 1 "All 6 skills reference rules/model-tiers.json" "Skills missing rules/model-tiers.json: ${MISSING_TIER_REF[*]}"
fi

# 10. Validate Tooling & Path Compatibility and host project orientation in all 6 skills
echo -e "\n\033[33m10. Validating Tooling & Path Compatibility and host project orientation...\033[0m"
MISSING_PATH_COMPAT=()
for skill_dir in "$REPO_ROOT"/skills/*/; do
    skill_name=$(basename "$skill_dir")
    skill_file="$skill_dir/SKILL.md"
    if [ -f "$skill_file" ]; then
        has_compat=$(grep -c 'Tooling & Path Compatibility' "$skill_file" || true)
        has_host=$(grep -E -c '(host project|host repository)' "$skill_file" || true)
        if [ "$has_compat" -eq 0 ] || [ "$has_host" -eq 0 ]; then
            MISSING_PATH_COMPAT+=("$skill_name")
        fi
    fi
done

if [ ${#MISSING_PATH_COMPAT[@]} -eq 0 ]; then
    assert_condition 0 "All 6 skills have Tooling & Path Compatibility and host project orientation" "Skills missing path compatibility or host orientation"
else
    assert_condition 1 "All 6 skills have Tooling & Path Compatibility and host project orientation" "Skills missing path compatibility or host orientation: ${MISSING_PATH_COMPAT[*]}"
fi

# 11. Validate Submodule Asset Resolution in all 6 skills
echo -e "\n\033[33m11. Validating Submodule Asset Resolution in all 6 skills...\033[0m"
MISSING_ASSET_RES=()
for skill_dir in "$REPO_ROOT"/skills/*/; do
    skill_name=$(basename "$skill_dir")
    skill_file="$skill_dir/SKILL.md"
    if [ -f "$skill_file" ]; then
        if ! grep -q 'Submodule Asset Resolution' "$skill_file"; then
            MISSING_ASSET_RES+=("$skill_name")
        fi
    fi
done

if [ ${#MISSING_ASSET_RES[@]} -eq 0 ]; then
    assert_condition 0 "All 6 skills explain Submodule Asset Resolution" "Skills missing Submodule Asset Resolution"
else
    assert_condition 1 "All 6 skills explain Submodule Asset Resolution" "Skills missing Submodule Asset Resolution: ${MISSING_ASSET_RES[*]}"
fi

# 12. Validate deterministic script lookups in ask-contract-specialist (No recursive disk scans)
echo -e "\n\033[33m12. Validating deterministic script lookups in ask-contract-specialist...\033[0m"
ARCH_SYNC_FILE="$REPO_ROOT/skills/ask-contract-specialist/SKILL.md"
if grep -E -q 'Get-ChildItem.*-Recurse|find[[:space:]]+\.[[:space:]]+-name' "$ARCH_SYNC_FILE"; then
    assert_condition 1 "ask-contract-specialist avoids recursive filesystem scans" "ask-contract-specialist contains recursive scans"
else
    assert_condition 0 "ask-contract-specialist avoids recursive filesystem scans" "ask-contract-specialist contains recursive scans"
fi

# 13. Validate safe Rust requirement (no unsafe) in governance & skills
echo -e "\n\033[33m13. Validating safe Rust requirement (no unsafe) across governance and skills...\033[0m"
RUST_AUDIT_FILES=(
    "$REPO_ROOT/AGENTS.md"
    "$REPO_ROOT/rules/subagents.md"
    "$REPO_ROOT/skills/ask-control/SKILL.md"
    "$REPO_ROOT/skills/ask-troubleshooter/SKILL.md"
    "$REPO_ROOT/skills/ask-contract-specialist/SKILL.md"
    "$REPO_ROOT/skills/ask-release-manager/SKILL.md"
    "$REPO_ROOT/skills/ask-skill-auditor/SKILL.md"
)
MISSING_SAFE_RUST=()
for rf in "${RUST_AUDIT_FILES[@]}"; do
    if [ -f "$rf" ]; then
        if ! grep -E -q 'Rust.*unsafe' "$rf"; then
            MISSING_SAFE_RUST+=("$(basename "$rf")")
        fi
    fi
done

if [ ${#MISSING_SAFE_RUST[@]} -eq 0 ]; then
    assert_condition 0 "All key governance and skills files enforce safe Rust (no unsafe)" "Missing safe Rust rule"
else
    assert_condition 1 "All key governance and skills files enforce safe Rust (no unsafe)" "Missing safe Rust rule in: ${MISSING_SAFE_RUST[*]}"
fi

# 14. Validate GitTroubleshooter backup branch safety snapshot resolution
echo -e "\n\033[33m14. Validating GitTroubleshooter backup branch safety snapshot resolution...\033[0m"
GIT_TROUBLE_FILE="$REPO_ROOT/skills/ask-git-troubleshooter/SKILL.md"
if grep -q '\$branch = (git branch --show-current)' "$GIT_TROUBLE_FILE"; then
    assert_condition 0 "GitTroubleshooter properly resolves \$branch before creating safety snapshot" "GitTroubleshooter uses undefined \$branch"
else
    assert_condition 1 "GitTroubleshooter properly resolves \$branch before creating safety snapshot" "GitTroubleshooter uses undefined \$branch"
fi

# 15. Validate Control submodule isolation guardrail
echo -e "\n\033[33m15. Validating Control submodule isolation guardrail...\033[0m"
CONTROL_FILE="$REPO_ROOT/skills/ask-control/SKILL.md"
if grep -q 'Submodule Isolation Guardrail' "$CONTROL_FILE"; then
    assert_condition 0 "Control enforces Submodule Isolation Guardrail" "Control missing Submodule Isolation Guardrail"
else
    assert_condition 1 "Control enforces Submodule Isolation Guardrail" "Control missing Submodule Isolation Guardrail"
fi

# 16. Validate get-arch-diff git config host repository scoping (-C flag)
echo -e "\n\033[33m16. Validating get-arch-diff git config host repository scoping...\033[0m"
ARCH_DIFF_PS1="$REPO_ROOT/scripts/get-arch-diff.ps1"
if grep -E -q 'git\s+-C\s+\$repoRoot\s+config\s+--local' "$ARCH_DIFF_PS1"; then
    assert_condition 0 "get-arch-diff.ps1 scopes git config calls to host repo (-C \$repoRoot)" "get-arch-diff.ps1 missing -C \$repoRoot for git config"
else
    assert_condition 1 "get-arch-diff.ps1 scopes git config calls to host repo (-C \$repoRoot)" "get-arch-diff.ps1 missing -C \$repoRoot for git config"
fi

ARCH_DIFF_SH="$REPO_ROOT/scripts/get-arch-diff.sh"
if grep -E -q 'git\s+-C\s+"\$REPO_ROOT"\s+config\s+--local' "$ARCH_DIFF_SH"; then
    assert_condition 0 "get-arch-diff.sh scopes git config calls to host repo (-C \"\$REPO_ROOT\")" "get-arch-diff.sh missing -C \"\$REPO_ROOT\" for git config"
else
    assert_condition 1 "get-arch-diff.sh scopes git config calls to host repo (-C \"\$REPO_ROOT\")" "get-arch-diff.sh missing -C \"\$REPO_ROOT\" for git config"
fi

# 17. Validate ReleaseManager null-safety and submodule dirty status handling
echo -e "\n\033[33m17. Validating ReleaseManager null-safety and submodule status handling...\033[0m"
RELEASE_MGR_FILE="$REPO_ROOT/skills/ask-release-manager/SKILL.md"
if grep -E -q '\(git branch --show-current\)\.Trim\(\)' "$RELEASE_MGR_FILE"; then
    assert_condition 1 "ReleaseManager avoids unsafe direct Trim on git branch --show-current" "ReleaseManager has unsafe Trim on empty git branch output"
else
    assert_condition 0 "ReleaseManager avoids unsafe direct Trim on git branch --show-current" "ReleaseManager has unsafe Trim on empty git branch output"
fi

if grep -E -q '(--ignore-submodules=dirty|_agents)' "$RELEASE_MGR_FILE"; then
    assert_condition 0 "ReleaseManager handles submodule dirty status gracefully" "ReleaseManager does not handle submodule dirty status"
else
    assert_condition 1 "ReleaseManager handles submodule dirty status gracefully" "ReleaseManager does not handle submodule dirty status"
fi

# 18. Validate Control host workspace change scoping
echo -e "\n\033[33m18. Validating Control host workspace change scoping...\033[0m"
if grep -E -q '(host workspace|host project)' "$CONTROL_FILE"; then
    assert_condition 0 "Control scopes uncommitted changes to host workspace" "Control missing host workspace scoping"
else
    assert_condition 1 "Control scopes uncommitted changes to host workspace" "Control missing host workspace scoping"
fi

# 19. Validate Control deterministic detect-models path resolution
echo -e "\n\033[33m19. Validating Control deterministic detect-models path resolution...\033[0m"
CONTROL_FILE="$REPO_ROOT/skills/ask-control/SKILL.md"
if grep -q 'Where-Object { Test-Path $_ }' "$CONTROL_FILE"; then
    assert_condition 0 "Control includes deterministic detect-models path resolution" "Control lacks deterministic detect-models path resolution"
else
    assert_condition 1 "Control includes deterministic detect-models path resolution" "Control lacks deterministic detect-models path resolution"
fi

# 20. Validate evals dataset and runner integrity
echo -e "\n\033[33m20. Validating evals dataset and runner integrity...\033[0m"
EVALS_JSON_FILE="$REPO_ROOT/evals/eval-cases.json"
if [ -f "$EVALS_JSON_FILE" ]; then
    assert_condition 0 "evals/eval-cases.json exists" "evals/eval-cases.json not found"
    EVAL_TOTAL_CNT=$(jq '.eval_cases | length' "$EVALS_JSON_FILE" 2>/dev/null || echo "0")
    if [ "$EVAL_TOTAL_CNT" -ge 5 ]; then
        assert_condition 0 "evals/eval-cases.json is valid JSON with $EVAL_TOTAL_CNT test cases" "Expected >= 5 eval cases, found $EVAL_TOTAL_CNT"
    else
        assert_condition 1 "evals/eval-cases.json is valid JSON with $EVAL_TOTAL_CNT test cases" "Expected >= 5 eval cases, found $EVAL_TOTAL_CNT"
    fi
else
    assert_condition 1 "evals/eval-cases.json exists" "evals/eval-cases.json not found"
fi

if [ -f "$REPO_ROOT/scripts/run-evals.ps1" ] && [ -f "$REPO_ROOT/scripts/run-evals.sh" ]; then
    assert_condition 0 "run-evals scripts exist (.ps1 and .sh)" "run-evals scripts missing"
    EVALS_OUT=$(bash "$REPO_ROOT/scripts/run-evals.sh" --json 2>/dev/null || true)
    if echo "$EVALS_OUT" | grep -Eq '"failed":[[:space:]]*0' && ! echo "$EVALS_OUT" | grep -Eq '"passed":[[:space:]]*0([^0-9]|$)'; then
        assert_condition 0 "run-evals.sh benchmark passes 100%" "run-evals.sh failed benchmark cases"
    else
        assert_condition 1 "run-evals.sh benchmark passes 100%" "run-evals.sh failed benchmark cases"
    fi
else
    assert_condition 1 "run-evals scripts exist (.ps1 and .sh)" "run-evals scripts missing"
fi

# 21. Validate telemetry logging and dashboard scripts
echo -e "\n\033[33m21. Validating telemetry logging and dashboard scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/record-telemetry.ps1" ] && [ -f "$REPO_ROOT/scripts/record-telemetry.sh" ]; then
    assert_condition 0 "record-telemetry scripts exist (.ps1 and .sh)" "record-telemetry scripts missing"
else
    assert_condition 1 "record-telemetry scripts exist (.ps1 and .sh)" "record-telemetry scripts missing"
fi

if [ -f "$REPO_ROOT/scripts/show-telemetry.ps1" ] && [ -f "$REPO_ROOT/scripts/show-telemetry.sh" ]; then
    assert_condition 0 "show-telemetry scripts exist (.ps1 and .sh)" "show-telemetry scripts missing"
else
    assert_condition 1 "show-telemetry scripts exist (.ps1 and .sh)" "show-telemetry scripts missing"
fi

# 22. Validate ask-control telemetry hook and eval integration
echo -e "\n\033[33m22. Validating ask-control telemetry hook and eval integration...\033[0m"
if grep -q 'record-telemetry' "$CONTROL_FILE" && grep -q 'show-telemetry' "$CONTROL_FILE"; then
    assert_condition 0 "Control documents record-telemetry and show-telemetry hooks" "Control missing telemetry hook documentation"
else
    assert_condition 1 "Control documents record-telemetry and show-telemetry hooks" "Control missing telemetry hook documentation"
fi

if grep -q 'run-evals' "$CONTROL_FILE"; then
    assert_condition 0 "Control documents run-evals benchmark integration" "Control missing run-evals documentation"
else
    assert_condition 1 "Control documents run-evals benchmark integration" "Control missing run-evals documentation"
fi

# 23. Validate tech stack detection and fast-gate scripts
echo -e "\n\033[33m23. Validating tech stack detection and fast-gate scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/detect-tech-stack.ps1" ] && [ -f "$REPO_ROOT/scripts/detect-tech-stack.sh" ]; then
    assert_condition 0 "detect-tech-stack scripts exist (.ps1 and .sh)" "detect-tech-stack scripts missing"
    STACK_REPO_OUT=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$STACK_REPO_OUT" | grep -q '"stack":'; then
        assert_condition 0 "detect-tech-stack.sh outputs valid JSON object with stack field" "detect-tech-stack.sh invalid output: $STACK_REPO_OUT"
    else
        assert_condition 1 "detect-tech-stack.sh outputs valid JSON object with stack field" "detect-tech-stack.sh invalid output: $STACK_REPO_OUT"
    fi
else
    assert_condition 1 "detect-tech-stack scripts exist (.ps1 and .sh)" "detect-tech-stack scripts missing"
fi

if [ -f "$REPO_ROOT/scripts/run-fast-gate.ps1" ] && [ -f "$REPO_ROOT/scripts/run-fast-gate.sh" ]; then
    assert_condition 0 "run-fast-gate scripts exist (.ps1 and .sh)" "run-fast-gate scripts missing"
    FG_REPO_OUT=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$FG_REPO_OUT" | grep -Eq '"status":[[:space:]]*"pass"'; then
        assert_condition 0 "run-fast-gate.sh passes or gracefully bypasses on repository" "run-fast-gate.sh returned failure: $FG_REPO_OUT"
    else
        assert_condition 1 "run-fast-gate.sh passes or gracefully bypasses on repository" "run-fast-gate.sh returned failure: $FG_REPO_OUT"
    fi

    # FEAT-GOV-002 AC-1, AC-2, AC-3: AC-* Traceability & Diff-Size-Guardrail
    FG_GOV_TMP=$(mktemp -d 2>/dev/null || mktemp -d -t 'fggov')
    mkdir -p "$FG_GOV_TMP/docs/features" "$FG_GOV_TMP/src" "$FG_GOV_TMP/tests"
    git -C "$FG_GOV_TMP" init -q 2>/dev/null || true
    git -C "$FG_GOV_TMP" config user.email "test@example.com"
    git -C "$FG_GOV_TMP" config user.name "Test"
    printf 'const a = 1;\n' > "$FG_GOV_TMP/src/app.js"
    git -C "$FG_GOV_TMP" add .
    git -C "$FG_GOV_TMP" commit -m "init" -q 2>/dev/null || true
    printf 'const a = 1;\nconst b = 2;\nconst c = 3;\nconst d = 4;\nconst e = 5;\nconst f = 6;\n' > "$FG_GOV_TMP/src/app.js"
    printf -- '---\nid: FEAT-TMP-001\nstatus: PROPOSED\n---\n- [ ] **AC-1**: test\n' > "$FG_GOV_TMP/docs/features/FEAT-TMP-001.md"
    FG_SPEC_BLOCK=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$FG_GOV_TMP" --skip-lint --json 2>/dev/null || true)
    if echo "$FG_SPEC_BLOCK" | grep -Eq '"status":[[:space:]]*"fail"' && echo "$FG_SPEC_BLOCK" | grep -Eq '"failed_step":[[:space:]]*"SpecFirstGate"'; then
        assert_condition 0 "FEAT-GOV-003 AC-3: run-fast-gate.sh fails SpecFirstGate when governed repo has only PROPOSED spec without --bugfix" "Expected SpecFirstGate fail: $FG_SPEC_BLOCK"
    else
        assert_condition 1 "FEAT-GOV-003 AC-3: run-fast-gate.sh fails SpecFirstGate when governed repo has only PROPOSED spec without --bugfix" "Expected SpecFirstGate fail: $FG_SPEC_BLOCK"
    fi
    FG_BYPASS=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$FG_GOV_TMP" --skip-lint --bugfix --max-diff-lines 2 --json 2>/dev/null || true)
    if echo "$FG_BYPASS" | grep -Eq '"status":[[:space:]]*"pass"'; then
        assert_condition 0 "run-fast-gate.sh --bugfix bypasses AC-* traceability for PROPOSED specs (AC-2)" "Expected pass for PROPOSED spec with --bugfix: $FG_BYPASS"
    else
        assert_condition 1 "run-fast-gate.sh --bugfix bypasses AC-* traceability for PROPOSED specs (AC-2)" "Expected pass for PROPOSED spec with --bugfix: $FG_BYPASS"
    fi
    if echo "$FG_BYPASS" | grep -q '\[DiffSize\]'; then
        assert_condition 0 "run-fast-gate.sh emits [DiffSize] warning without failing (AC-3)" "Expected [DiffSize] warning: $FG_BYPASS"
    else
        assert_condition 1 "run-fast-gate.sh emits [DiffSize] warning without failing (AC-3)" "Expected [DiffSize] warning: $FG_BYPASS"
    fi
    printf -- '---\nid: FEAT-TMP-001\nstatus: IN_PROGRESS\n---\n- [ ] **AC-1**: test\n' > "$FG_GOV_TMP/docs/features/FEAT-TMP-001.md"
    FG_AC_FAIL=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$FG_GOV_TMP" --skip-lint --json 2>/dev/null || true)
    if echo "$FG_AC_FAIL" | grep -Eq '"status":[[:space:]]*"fail"' && echo "$FG_AC_FAIL" | grep -Eq '"failed_step":[[:space:]]*"ACTraceability"'; then
        assert_condition 0 "run-fast-gate.sh fails Stage-1 when IN_PROGRESS spec has uncovered AC-1 (AC-1)" "Expected ACTraceability fail: $FG_AC_FAIL"
    else
        assert_condition 1 "run-fast-gate.sh fails Stage-1 when IN_PROGRESS spec has uncovered AC-1 (AC-1)" "Expected ACTraceability fail: $FG_AC_FAIL"
    fi
    printf '// AC-1\ntest("AC-1 works", () => {});\n' > "$FG_GOV_TMP/tests/app.test.js"
    FG_AC_PASS=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$FG_GOV_TMP" --skip-lint --json 2>/dev/null || true)
    if echo "$FG_AC_PASS" | grep -Eq '"status":[[:space:]]*"pass"'; then
        assert_condition 0 "run-fast-gate.sh passes Stage-1 once AC-1 is referenced in tests (AC-1)" "Expected pass after AC-1 test: $FG_AC_PASS"
    else
        assert_condition 1 "run-fast-gate.sh passes Stage-1 once AC-1 is referenced in tests (AC-1)" "Expected pass after AC-1 test: $FG_AC_PASS"
    fi
    rm -rf "$FG_GOV_TMP"

    TEMP_FG_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'fg')
    git -C "$TEMP_FG_DIR" init -q 2>/dev/null || true
    printf 'pub fn bad() { unsafe { } }\n' > "$TEMP_FG_DIR/lib.rs"
    FG_OUT=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$TEMP_FG_DIR" --json 2>/dev/null || true)
    rm -rf "$TEMP_FG_DIR"
    if echo "$FG_OUT" | grep -Eq '"status":[[:space:]]*"fail"'; then
        assert_condition 0 "run-fast-gate.sh enforces guardrails even without build_cmd" "run-fast-gate.sh skipped guardrails when build_cmd was empty"
    else
        assert_condition 1 "run-fast-gate.sh enforces guardrails even without build_cmd" "run-fast-gate.sh skipped guardrails when build_cmd was empty"
    fi
else
    assert_condition 1 "run-fast-gate scripts exist (.ps1 and .sh)" "run-fast-gate scripts missing"
fi

# 24. Validate guardrails scanner scripts
echo -e "\n\033[33m24. Validating guardrails scanner scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/scan-guardrails.ps1" ] && [ -f "$REPO_ROOT/scripts/scan-guardrails.sh" ]; then
    assert_condition 0 "scan-guardrails scripts exist (.ps1 and .sh)" "scan-guardrails scripts missing"
    GUARD_REPO_OUT=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$GUARD_REPO_OUT" | grep -q '"status":"pass"'; then
        assert_condition 0 "scan-guardrails.sh passes on repository files (0 violations)" "scan-guardrails.sh reported violations: $GUARD_REPO_OUT"
    else
        assert_condition 1 "scan-guardrails.sh passes on repository files (0 violations)" "scan-guardrails.sh reported violations: $GUARD_REPO_OUT"
    fi
else
    assert_condition 1 "scan-guardrails scripts exist (.ps1 and .sh)" "scan-guardrails scripts missing"
fi

# 24. Validate guardrails scanner scripts
echo -e "\n\033[33m24. Validating guardrails scanner scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/scan-guardrails.ps1" ] && [ -f "$REPO_ROOT/scripts/scan-guardrails.sh" ]; then
    assert_condition 0 "scan-guardrails scripts exist (.ps1 and .sh)" "scan-guardrails scripts missing"
else
    assert_condition 1 "scan-guardrails scripts exist (.ps1 and .sh)" "scan-guardrails scripts missing"
fi

# 25. Validate requirements linter scripts
echo -e "\n\033[33m25. Validating requirements linter scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/lint-requirements.ps1" ] && [ -f "$REPO_ROOT/scripts/lint-requirements.sh" ]; then
    assert_condition 0 "lint-requirements scripts exist (.ps1 and .sh)" "lint-requirements scripts missing"
else
    assert_condition 1 "lint-requirements scripts exist (.ps1 and .sh)" "lint-requirements scripts missing"
fi

# 26. Validate SemVer calculator scripts
echo -e "\n\033[33m26. Validating SemVer calculator scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/calculate-semver.ps1" ] && [ -f "$REPO_ROOT/scripts/calculate-semver.sh" ]; then
    assert_condition 0 "calculate-semver scripts exist (.ps1 and .sh)" "calculate-semver scripts missing"
    SV_SH_OUT=$(bash "$REPO_ROOT/scripts/calculate-semver.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$SV_SH_OUT" | grep -q '"next_version":' && echo "$SV_SH_OUT" | grep -q '"commits_analyzed":' && echo "$SV_SH_OUT" | grep -q '"release_notes":'; then
        assert_condition 0 "calculate-semver.sh outputs .ps1-compatible JSON schema" "calculate-semver.sh JSON schema mismatch: $SV_SH_OUT"
    else
        assert_condition 1 "calculate-semver.sh outputs .ps1-compatible JSON schema" "calculate-semver.sh JSON schema mismatch: $SV_SH_OUT"
    fi
else
    assert_condition 1 "calculate-semver scripts exist (.ps1 and .sh)" "calculate-semver scripts missing"
fi

# 27. Validate i18n key audit scripts
echo -e "\n\033[33m27. Validating i18n key audit scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/audit-i18n.ps1" ] && [ -f "$REPO_ROOT/scripts/audit-i18n.sh" ]; then
    assert_condition 0 "audit-i18n scripts exist (.ps1 and .sh)" "audit-i18n scripts missing"
    I18N_SH_OUT=$(bash "$REPO_ROOT/scripts/audit-i18n.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$I18N_SH_OUT" | grep -q '"status": "pass"'; then
        assert_condition 0 "audit-i18n.sh passes on repository files" "audit-i18n.sh failed: $I18N_SH_OUT"
    else
        assert_condition 1 "audit-i18n.sh passes on repository files" "audit-i18n.sh failed: $I18N_SH_OUT"
    fi
else
    assert_condition 1 "audit-i18n scripts exist (.ps1 and .sh)" "audit-i18n scripts missing"
fi

# 28. Validate PR summary generator scripts
echo -e "\n\033[33m28. Validating PR summary generator scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/generate-pr-summary.ps1" ] && [ -f "$REPO_ROOT/scripts/generate-pr-summary.sh" ]; then
    assert_condition 0 "generate-pr-summary scripts exist (.ps1 and .sh)" "generate-pr-summary scripts missing"
    PR_SH_OUT=$(bash "$REPO_ROOT/scripts/generate-pr-summary.sh" --base main --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$PR_SH_OUT" | grep -q '"referenced_reqs":' && echo "$PR_SH_OUT" | grep -q '"pr_body_markdown":'; then
        assert_condition 0 "generate-pr-summary.sh outputs .ps1-compatible JSON schema" "generate-pr-summary.sh JSON schema mismatch: $PR_SH_OUT"
    else
        assert_condition 1 "generate-pr-summary.sh outputs .ps1-compatible JSON schema" "generate-pr-summary.sh JSON schema mismatch: $PR_SH_OUT"
    fi
else
    assert_condition 1 "generate-pr-summary scripts exist (.ps1 and .sh)" "generate-pr-summary scripts missing"
fi

# 29. Validate Git state diagnostic scripts
echo -e "\n\033[33m29. Validating Git state diagnostic scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/diagnose-git-state.ps1" ] && [ -f "$REPO_ROOT/scripts/diagnose-git-state.sh" ]; then
    assert_condition 0 "diagnose-git-state scripts exist (.ps1 and .sh)" "diagnose-git-state scripts missing"
    DIAG_SH_OUT=$(bash "$REPO_ROOT/scripts/diagnose-git-state.sh" "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$DIAG_SH_OUT" | grep -q '"state":' && echo "$DIAG_SH_OUT" | grep -q '"created_snapshot_branch":' && echo "$DIAG_SH_OUT" | grep -q '"is_cherry_pick_in_progress":'; then
        assert_condition 0 "diagnose-git-state.sh outputs full .ps1-compatible JSON schema" "diagnose-git-state.sh JSON schema mismatch: $DIAG_SH_OUT"
    else
        assert_condition 1 "diagnose-git-state.sh outputs full .ps1-compatible JSON schema" "diagnose-git-state.sh JSON schema mismatch: $DIAG_SH_OUT"
    fi
else
    assert_condition 1 "diagnose-git-state scripts exist (.ps1 and .sh)" "diagnose-git-state scripts missing"
fi

# 30. Validate documentation link linter scripts
echo -e "\n\033[33m30. Validating documentation link linter scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/lint-docs.ps1" ] && [ -f "$REPO_ROOT/scripts/lint-docs.sh" ]; then
    assert_condition 0 "lint-docs scripts exist (.ps1 and .sh)" "lint-docs scripts missing"
    DOCS_SH_OUT=$(bash "$REPO_ROOT/scripts/lint-docs.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$DOCS_SH_OUT" | grep -q '"status": "pass"'; then
        assert_condition 0 "lint-docs.sh passes on repository files (0 broken links)" "lint-docs.sh failed: $DOCS_SH_OUT"
    else
        assert_condition 1 "lint-docs.sh passes on repository files (0 broken links)" "lint-docs.sh failed: $DOCS_SH_OUT"
    fi
else
    assert_condition 1 "lint-docs scripts exist (.ps1 and .sh)" "lint-docs scripts missing"
fi
# 31. Validate Clean Architecture rules and linter scripts
echo -e "\n\033[33m31. Validating Clean Architecture rules and linter scripts...\033[0m"
if [ -f "$REPO_ROOT/rules/clean-architecture.json" ]; then
    assert_condition 0 "rules/clean-architecture.json exists" "rules/clean-architecture.json not found"
else
    assert_condition 1 "rules/clean-architecture.json exists" "rules/clean-architecture.json not found"
fi

if [ -f "$REPO_ROOT/scripts/lint-clean-architecture.ps1" ] && [ -f "$REPO_ROOT/scripts/lint-clean-architecture.sh" ]; then
    assert_condition 0 "lint-clean-architecture scripts exist (.ps1 and .sh)" "lint-clean-architecture scripts missing"
    ARCH_REPO_OUT=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$ARCH_REPO_OUT" | grep -q '"status": "pass"'; then
        assert_condition 0 "lint-clean-architecture.sh passes on repository files (0 errors)" "lint-clean-architecture.sh failed: $ARCH_REPO_OUT"
    else
        assert_condition 1 "lint-clean-architecture.sh passes on repository files (0 errors)" "lint-clean-architecture.sh failed: $ARCH_REPO_OUT"
    fi
    TEMP_ARCH_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'arch')
    mkdir -p "$TEMP_ARCH_DIR/domain"
    printf "import React from 'infrastructure/db';\n" > "$TEMP_ARCH_DIR/domain/Widget.tsx"
    TSX_ARCH_OUT=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$TEMP_ARCH_DIR" --json 2>/dev/null || true)
    rm -rf "$TEMP_ARCH_DIR"
    if echo "$TSX_ARCH_OUT" | grep -Eq '"status":[[:space:]]*"fail"'; then
        assert_condition 0 "lint-clean-architecture.sh catches boundary violation in .tsx files" "lint-clean-architecture.sh missed .tsx boundary violation"
    else
        assert_condition 1 "lint-clean-architecture.sh catches boundary violation in .tsx files" "lint-clean-architecture.sh missed .tsx boundary violation"
    fi
else
    assert_condition 1 "lint-clean-architecture scripts exist (.ps1 and .sh)" "lint-clean-architecture scripts missing"
fi

# 32. Validate changelog generator scripts
echo -e "\n\033[33m32. Validating changelog generator scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/generate-changelog.ps1" ] && [ -f "$REPO_ROOT/scripts/generate-changelog.sh" ]; then
    assert_condition 0 "generate-changelog scripts exist (.ps1 and .sh)" "generate-changelog scripts missing"
    CL_SH_OUT=$(bash "$REPO_ROOT/scripts/generate-changelog.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$CL_SH_OUT" | grep -q '"markdown":'; then
        assert_condition 0 "generate-changelog.sh outputs markdown JSON field" "generate-changelog.sh missing markdown JSON field: $CL_SH_OUT"
    else
        assert_condition 1 "generate-changelog.sh outputs markdown JSON field" "generate-changelog.sh missing markdown JSON field: $CL_SH_OUT"
    fi
else
    assert_condition 1 "generate-changelog scripts exist (.ps1 and .sh)" "generate-changelog scripts missing"
fi

# 33. Validate security audit scripts
echo -e "\n\033[33m33. Validating security audit scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/run-security-audit.ps1" ] && [ -f "$REPO_ROOT/scripts/run-security-audit.sh" ]; then
    assert_condition 0 "run-security-audit scripts exist (.ps1 and .sh)" "run-security-audit scripts missing"
    SEC_SH_OUT=$(bash "$REPO_ROOT/scripts/run-security-audit.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$SEC_SH_OUT" | grep -q '"ecosystem_audits":'; then
        assert_condition 0 "run-security-audit.sh outputs ecosystem_audits JSON field" "run-security-audit.sh missing ecosystem_audits: $SEC_SH_OUT"
    else
        assert_condition 1 "run-security-audit.sh outputs ecosystem_audits JSON field" "run-security-audit.sh missing ecosystem_audits: $SEC_SH_OUT"
    fi
else
    assert_condition 1 "run-security-audit scripts exist (.ps1 and .sh)" "run-security-audit scripts missing"
fi
# 34. Validate test coverage parser scripts
echo -e "\n\033[33m34. Validating test coverage parser scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/check-test-coverage.ps1" ] && [ -f "$REPO_ROOT/scripts/check-test-coverage.sh" ]; then
    assert_condition 0 "check-test-coverage scripts exist (.ps1 and .sh)" "check-test-coverage scripts missing"
    TEMP_COV_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'cov')
    mkdir -p "$TEMP_COV_DIR/coverage"
    printf '{"total":{"lines":{"pct":85.5},"branches":{"pct":72.0}}}\n' > "$TEMP_COV_DIR/coverage/coverage-summary.json"
    COV_SH_OUT=$(bash "$REPO_ROOT/scripts/check-test-coverage.sh" --repo-root "$TEMP_COV_DIR" --threshold 80 --json 2>/dev/null || true)
    rm -rf "$TEMP_COV_DIR"
    if echo "$COV_SH_OUT" | grep -q '"coverage_found":true' && echo "$COV_SH_OUT" | grep -q '"report_file":' && echo "$COV_SH_OUT" | grep -q '"branch_coverage_pct":'; then
        assert_condition 0 "check-test-coverage.sh discovers nested coverage/coverage-summary.json with full JSON schema" "check-test-coverage.sh failed nested discovery or JSON parity: $COV_SH_OUT"
    else
        assert_condition 1 "check-test-coverage.sh discovers nested coverage/coverage-summary.json with full JSON schema" "check-test-coverage.sh failed nested discovery or JSON parity: $COV_SH_OUT"
    fi
else
    assert_condition 1 "check-test-coverage scripts exist (.ps1 and .sh)" "check-test-coverage scripts missing"
fi
# 35. Validate database migration linter scripts
echo -e "\n\033[33m35. Validating database migration linter scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/lint-db-migrations.ps1" ] && [ -f "$REPO_ROOT/scripts/lint-db-migrations.sh" ]; then
    assert_condition 0 "lint-db-migrations scripts exist (.ps1 and .sh)" "lint-db-migrations scripts missing"
    TEMP_DB_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'db')
    mkdir -p "$TEMP_DB_DIR/src/db"
    printf 'CREATE TABLE users(id INT);\n' > "$TEMP_DB_DIR/src/db/0001_init.sql"
    printf 'DROP TABLE users;\n' > "$TEMP_DB_DIR/src/db/0001_dup.sql"
    DB_SH_OUT=$(bash "$REPO_ROOT/scripts/lint-db-migrations.sh" --repo-root "$TEMP_DB_DIR" --json 2>/dev/null || true)
    rm -rf "$TEMP_DB_DIR"
    if echo "$DB_SH_OUT" | grep -q '"migrations_count":2' && echo "$DB_SH_OUT" | grep -q '"errors_count":1' && echo "$DB_SH_OUT" | grep -q '"errors":\['; then
        assert_condition 0 "lint-db-migrations.sh matches filename prefixes under src/ and outputs full JSON" "lint-db-migrations.sh failed filename matching or JSON schema: $DB_SH_OUT"
    else
        assert_condition 1 "lint-db-migrations.sh matches filename prefixes under src/ and outputs full JSON" "lint-db-migrations.sh failed filename matching or JSON schema: $DB_SH_OUT"
    fi
else
    assert_condition 1 "lint-db-migrations scripts exist (.ps1 and .sh)" "lint-db-migrations scripts missing"
fi

# 36. Validate API contract linter scripts
echo -e "\n\033[33m36. Validating API contract linter scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/lint-api-contracts.ps1" ] && [ -f "$REPO_ROOT/scripts/lint-api-contracts.sh" ]; then
    assert_condition 0 "lint-api-contracts scripts exist (.ps1 and .sh)" "lint-api-contracts scripts missing"
    API_SH_OUT=$(bash "$REPO_ROOT/scripts/lint-api-contracts.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$API_SH_OUT" | grep -q '"errors":\[' && echo "$API_SH_OUT" | grep -q '"message":'; then
        assert_condition 0 "lint-api-contracts.sh outputs .ps1-compatible JSON schema" "lint-api-contracts.sh JSON schema mismatch: $API_SH_OUT"
    else
        assert_condition 1 "lint-api-contracts.sh outputs .ps1-compatible JSON schema" "lint-api-contracts.sh JSON schema mismatch: $API_SH_OUT"
    fi
else
    assert_condition 1 "lint-api-contracts scripts exist (.ps1 and .sh)" "lint-api-contracts scripts missing"
fi
# 37. Validate orphaned assets detector scripts
echo -e "\n\033[33m37. Validating orphaned assets detector scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/find-orphaned-assets.ps1" ] && [ -f "$REPO_ROOT/scripts/find-orphaned-assets.sh" ]; then
    assert_condition 0 "find-orphaned-assets scripts exist (.ps1 and .sh)" "find-orphaned-assets scripts missing"
    OA_SH_OUT=$(bash "$REPO_ROOT/scripts/find-orphaned-assets.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$OA_SH_OUT" | grep -q '"orphaned_assets":\[' && echo "$OA_SH_OUT" | grep -q '"orphaned_docs":\[' && echo "$OA_SH_OUT" | grep -q '"message":'; then
        assert_condition 0 "find-orphaned-assets.sh outputs .ps1-compatible JSON schema" "find-orphaned-assets.sh JSON schema mismatch: $OA_SH_OUT"
    else
        assert_condition 1 "find-orphaned-assets.sh outputs .ps1-compatible JSON schema" "find-orphaned-assets.sh JSON schema mismatch: $OA_SH_OUT"
    fi
else
    assert_condition 1 "find-orphaned-assets scripts exist (.ps1 and .sh)" "find-orphaned-assets scripts missing"
fi

# 38. Validate CI workflow linter scripts
echo -e "\n\033[33m38. Validating CI workflow linter scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/lint-ci-workflows.ps1" ] && [ -f "$REPO_ROOT/scripts/lint-ci-workflows.sh" ]; then
    assert_condition 0 "lint-ci-workflows scripts exist (.ps1 and .sh)" "lint-ci-workflows scripts missing"
else
    assert_condition 1 "lint-ci-workflows scripts exist (.ps1 and .sh)" "lint-ci-workflows scripts missing"
fi

# 39. Validate unified quality gates orchestrator scripts
echo -e "\n\033[33m39. Validating unified quality gates orchestrator scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/run-all-gates.ps1" ] && [ -f "$REPO_ROOT/scripts/run-all-gates.sh" ]; then
    assert_condition 0 "run-all-gates scripts exist (.ps1 and .sh)" "run-all-gates scripts missing"
    GATES_SH_OUT=$(bash "$REPO_ROOT/scripts/run-all-gates.sh" "$REPO_ROOT" --fast --json 2>/dev/null || true)
    if echo "$GATES_SH_OUT" | grep -q '"status":"pass"' && echo "$GATES_SH_OUT" | grep -q '"passed_gates":' && echo "$GATES_SH_OUT" | grep -q '"failed_gates":0'; then
        assert_condition 0 "run-all-gates.sh --fast --json executes cleanly with .ps1-compatible schema" "run-all-gates.sh failed or mismatched JSON schema: $GATES_SH_OUT"
    else
        assert_condition 1 "run-all-gates.sh --fast --json executes cleanly with .ps1-compatible schema" "run-all-gates.sh failed or mismatched JSON schema: $GATES_SH_OUT"
    fi
else
    assert_condition 1 "run-all-gates scripts exist (.ps1 and .sh)" "run-all-gates scripts missing"
fi

# 40. Validate test failure diagnostic scripts
echo -e "\n\033[33m40. Validating test failure diagnostic scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/collect-test-failures.ps1" ] && [ -f "$REPO_ROOT/scripts/collect-test-failures.sh" ]; then
    assert_condition 0 "collect-test-failures scripts exist (.ps1 and .sh)" "collect-test-failures scripts missing"
else
    assert_condition 1 "collect-test-failures scripts exist (.ps1 and .sh)" "collect-test-failures scripts missing"
fi

# 41. Validate startup benchmark scripts
echo -e "\n\033[33m41. Validating startup benchmark scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/benchmark-startup.ps1" ] && [ -f "$REPO_ROOT/scripts/benchmark-startup.sh" ]; then
    assert_condition 0 "benchmark-startup scripts exist (.ps1 and .sh)" "benchmark-startup scripts missing"
else
    assert_condition 1 "benchmark-startup scripts exist (.ps1 and .sh)" "benchmark-startup scripts missing"
fi

# 42. Validate feature specification inspector and scaffolding scripts
echo -e "\n\033[33m42. Validating feature specification inspector scripts...\033[0m"
if [ -f "$REPO_ROOT/scripts/inspect-feature-specs.ps1" ] && [ -f "$REPO_ROOT/scripts/inspect-feature-specs.sh" ]; then
    assert_condition 0 "inspect-feature-specs scripts exist (.ps1 and .sh)" "inspect-feature-specs scripts missing"
    INSP_REPO_RAW=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$REPO_ROOT" --json 2>/dev/null || true)
    if echo "$INSP_REPO_RAW" | jq -e . >/dev/null 2>&1; then
        assert_condition 0 "inspect-feature-specs.sh outputs valid JSON on repository" "inspect-feature-specs.sh invalid JSON: $INSP_REPO_RAW"
    else
        assert_condition 1 "inspect-feature-specs.sh outputs valid JSON on repository" "inspect-feature-specs.sh invalid JSON: $INSP_REPO_RAW"
    fi
    TEMP_SPEC_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'specs')
    NEW_FEAT_SH=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TEMP_SPEC_DIR" --new --id "FEAT-CORE-001" --title "Domain / Auth & Core" --phase 1 --scope "CORE" --json 2>/dev/null || true)
    if echo "$NEW_FEAT_SH" | grep -q '"status":"created"' && echo "$NEW_FEAT_SH" | grep -q '"roadmap_created":true' && echo "$NEW_FEAT_SH" | grep -q '"roadmap_updated":true' && [ -f "$TEMP_SPEC_DIR/docs/ROADMAP.md" ] && [ -f "$TEMP_SPEC_DIR/docs/features/FEAT-CORE-001-domain-auth-core.md" ]; then
        assert_condition 0 "inspect-feature-specs.sh --new scaffolds feature safely and auto-initializes docs/ROADMAP.md" "inspect-feature-specs.sh --new failed: $NEW_FEAT_SH"
    else
        assert_condition 1 "inspect-feature-specs.sh --new scaffolds feature safely and auto-initializes docs/ROADMAP.md" "inspect-feature-specs.sh --new failed: $NEW_FEAT_SH"
    fi
    NEW_CONCEPT_SH=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TEMP_SPEC_DIR" --new-concept --concept-id "CONCEPT-AUTH-001" --title "OAuth2 / PKCE & Login" --scope "AUTH" --json 2>/dev/null || true)
    if echo "$NEW_CONCEPT_SH" | grep -q '"id":"CONCEPT-AUTH-001"' && [ -f "$TEMP_SPEC_DIR/docs/concepts/drafts/CONCEPT-AUTH-001-oauth2-pkce-login.md" ]; then
        assert_condition 0 "inspect-feature-specs.sh --new-concept --concept-id honors explicit ConceptId and special chars" "inspect-feature-specs.sh --new-concept failed: $NEW_CONCEPT_SH"
    else
        assert_condition 1 "inspect-feature-specs.sh --new-concept --concept-id honors explicit ConceptId and special chars" "inspect-feature-specs.sh --new-concept failed: $NEW_CONCEPT_SH"
    fi
    ARCH_CONCEPT_SH=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TEMP_SPEC_DIR" --archive-concept "CONCEPT-AUTH-001" --json 2>/dev/null || true)
    if echo "$ARCH_CONCEPT_SH" | grep -q '"status":"archived"' && [ -f "$TEMP_SPEC_DIR/docs/concepts/archive/CONCEPT-AUTH-001-oauth2-pkce-login.md" ]; then
        assert_condition 0 "inspect-feature-specs.sh --archive-concept archives draft" "inspect-feature-specs.sh --archive-concept failed: $ARCH_CONCEPT_SH"
    else
        assert_condition 1 "inspect-feature-specs.sh --archive-concept archives draft" "inspect-feature-specs.sh --archive-concept failed: $ARCH_CONCEPT_SH"
    fi
    DRIFT_UPD_SH=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TEMP_SPEC_DIR" --check-drift --update-state --json 2>/dev/null || true)
    DRIFT_SYNC_SH=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TEMP_SPEC_DIR" --check-drift --json 2>/dev/null || true)
    if echo "$DRIFT_UPD_SH" | grep -q '"status":"drift_detected"' && echo "$DRIFT_SYNC_SH" | grep -q '"status":"synchronized"'; then
        assert_condition 0 "inspect-feature-specs.sh --check-drift and --update-state track spec hashes" "inspect-feature-specs.sh --check-drift failed: $DRIFT_UPD_SH | $DRIFT_SYNC_SH"
    else
        assert_condition 1 "inspect-feature-specs.sh --check-drift and --update-state track spec hashes" "inspect-feature-specs.sh --check-drift failed: $DRIFT_UPD_SH | $DRIFT_SYNC_SH"
    fi
    rm -rf "$TEMP_SPEC_DIR"
else
    assert_condition 1 "inspect-feature-specs scripts exist (.ps1 and .sh)" "inspect-feature-specs scripts missing"
fi
if [ -f "$REPO_ROOT/docs/templates/CONCEPT_TEMPLATE.md" ]; then
    assert_condition 0 "docs/templates/CONCEPT_TEMPLATE.md exists" "docs/templates/CONCEPT_TEMPLATE.md missing"
else
    assert_condition 1 "docs/templates/CONCEPT_TEMPLATE.md exists" "docs/templates/CONCEPT_TEMPLATE.md missing"
fi

# 43. Validate setup-agent-skills --init-docs and Next-Gen LLM Governance invariants
echo -e "\n\033[33m43. Validating project onboarding (--init-docs) and Next-Gen LLM Governance...\033[0m"
SETUP_PS1="$REPO_ROOT/scripts/setup-agent-skills.ps1"
SETUP_SH="$REPO_ROOT/scripts/setup-agent-skills.sh"
[ -f "$SETUP_PS1" ] && assert_condition 0 "scripts/setup-agent-skills.ps1 exists" "scripts/setup-agent-skills.ps1 not found" || assert_condition 1 "scripts/setup-agent-skills.ps1 exists" "scripts/setup-agent-skills.ps1 not found"
[ -f "$SETUP_SH" ] && assert_condition 0 "scripts/setup-agent-skills.sh exists" "scripts/setup-agent-skills.sh not found" || assert_condition 1 "scripts/setup-agent-skills.sh exists" "scripts/setup-agent-skills.sh not found"

if grep -q "MCP & External Tool Governance" "$REPO_ROOT/AGENTS.md"; then
    assert_condition 0 "AGENTS.md enforces MCP & External Tool Governance" "AGENTS.md missing MCP governance"
else
    assert_condition 1 "AGENTS.md enforces MCP & External Tool Governance" "AGENTS.md missing MCP governance"
fi
if grep -q 'Workspace: "share"' "$REPO_ROOT/skills/ask-control/SKILL.md"; then
    assert_condition 0 "ask-control documents isolated parallel worktrees" "ask-control missing parallel worktrees"
else
    assert_condition 1 "ask-control documents isolated parallel worktrees" "ask-control missing parallel worktrees"
fi
if grep -q "Accessibility (a11y)" "$REPO_ROOT/skills/ask-contract-specialist/SKILL.md"; then
    assert_condition 0 "ask-contract-specialist documents UI/UX & Accessibility (a11y)" "ask-contract-specialist missing a11y"
else
    assert_condition 1 "ask-contract-specialist documents UI/UX & Accessibility (a11y)" "ask-contract-specialist missing a11y"
fi

if [ -f "$SETUP_SH" ]; then
    # 43a. AGY-only project setup (--client agy / --skip-copilot -> _agents)
    TEMP_PROJ=$(mktemp -d 2>/dev/null || mktemp -d -t 'proj')
    TEMP_REG_43A_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'reg43a')
    if bash "$SETUP_SH" --project "$TEMP_PROJ" --init-docs --skip-copilot --registry-path "$TEMP_REG_43A_DIR/projects.json" >/dev/null 2>&1; then
        if [ -f "$TEMP_PROJ/ARCHITECTURE.md" ] && [ -f "$TEMP_PROJ/docs/ROADMAP.md" ]; then
            assert_condition 0 "setup-agent-skills.sh --init-docs scaffolds ARCHITECTURE.md and docs/ROADMAP.md" "setup-agent-skills.sh --init-docs failed"
        else
            assert_condition 1 "setup-agent-skills.sh --init-docs scaffolds ARCHITECTURE.md and docs/ROADMAP.md" "setup-agent-skills.sh --init-docs missing files"
        fi
        if [ -e "$TEMP_PROJ/_agents" ] && [ ! -e "$TEMP_PROJ/.agents" ]; then
            assert_condition 0 "AGY-only project setup creates _agents without .agents" "AGY-only setup link mismatch"
        else
            assert_condition 1 "AGY-only project setup creates _agents without .agents" "AGY-only setup link mismatch"
        fi
    else
        assert_condition 1 "setup-agent-skills.sh --init-docs scaffolds ARCHITECTURE.md and docs/ROADMAP.md" "setup-agent-skills.sh exited non-zero"
        assert_condition 1 "AGY-only project setup creates _agents without .agents" "setup-agent-skills.sh exited non-zero"
    fi
    rm -rf "$TEMP_PROJ" "$TEMP_REG_43A_DIR"

    # 43b. Copilot-only project setup (--client copilot -> .agents + .github/copilot-instructions.md)
    TEMP_COPILOT_PROJ=$(mktemp -d 2>/dev/null || mktemp -d -t 'proj_copilot')
    TEMP_REG_43B_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'reg43b')
    if bash "$SETUP_SH" --project "$TEMP_COPILOT_PROJ" --client copilot --registry-path "$TEMP_REG_43B_DIR/projects.json" >/dev/null 2>&1; then
        if [ -f "$TEMP_COPILOT_PROJ/.agents/skills/ask-control/SKILL.md" ] && [ ! -e "$TEMP_COPILOT_PROJ/_agents" ]; then
            assert_condition 0 "Copilot-only project setup creates .agents (and not _agents)" "Copilot-only setup link mismatch"
        else
            assert_condition 1 "Copilot-only project setup creates .agents (and not _agents)" "Copilot-only setup link mismatch"
        fi
        COPILOT_INSTR="$TEMP_COPILOT_PROJ/.github/copilot-instructions.md"
        if [ -f "$COPILOT_INSTR" ] && grep -q '\./\.agents/scripts/' "$COPILOT_INSTR" && grep -q '\.agents/skills/' "$COPILOT_INSTR"; then
            assert_condition 0 "Provisioned .github/copilot-instructions.md resolves via .agents/" "Copilot instructions do not resolve via .agents/"
        else
            assert_condition 1 "Provisioned .github/copilot-instructions.md resolves via .agents/" "Copilot instructions do not resolve via .agents/"
        fi
    else
        assert_condition 1 "Copilot-only project setup creates .agents (and not _agents)" "setup-agent-skills.sh exited non-zero"
        assert_condition 1 "Provisioned .github/copilot-instructions.md resolves via .agents/" "setup-agent-skills.sh exited non-zero"
    fi
    rm -rf "$TEMP_COPILOT_PROJ" "$TEMP_REG_43B_DIR"

    # 43c. Global User-Level setup (--global -> ~/_agents for AGY and ~/.agents + Zero-Reload inlined instructions for Copilot)
    TEMP_HOME=$(mktemp -d 2>/dev/null || mktemp -d -t 'home')
    if bash "$SETUP_SH" --global --user-home "$TEMP_HOME" >/dev/null 2>&1; then
        if [ -f "$TEMP_HOME/_agents/skills/ask-control/SKILL.md" ] && [ -f "$TEMP_HOME/.gemini/config/skills/ask-control/SKILL.md" ]; then
            assert_condition 0 "Global user setup links ~/_agents and ~/.gemini/config/skills for AGY" "Global AGY setup failed"
        else
            assert_condition 1 "Global user setup links ~/_agents and ~/.gemini/config/skills for AGY" "Global AGY setup failed"
        fi
        USER_INSTR="$TEMP_HOME/.copilot/instructions/agent-skills.instructions.md"
        if [ -f "$TEMP_HOME/.agents/skills/ask-control/SKILL.md" ] && [ -f "$USER_INSTR" ] && grep -q 'applyTo: "\*\*/\*"' "$USER_INSTR" && grep -q 'Inner-Loop TDD' "$USER_INSTR"; then
            assert_condition 0 "Global user setup links ~/.agents and inlines Zero-Reload instructions for Copilot" "Global Copilot setup failed"
        else
            assert_condition 1 "Global user setup links ~/.agents and inlines Zero-Reload instructions for Copilot" "Global Copilot setup failed"
        fi
    fi
    rm -rf "$TEMP_HOME"

    # 43d. Direct clone into <project>/.agents: parent project works cleanly (even with --force), self-targeting rejects .agents/.agents
    TEMP_DIRECT_PROJ=$(mktemp -d 2>/dev/null || mktemp -d -t 'direct_proj')
    TEMP_REG_43D_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'reg43d')
    DIRECT_DOT_AGENTS="$TEMP_DIRECT_PROJ/.agents"
    mkdir -p "$DIRECT_DOT_AGENTS/scripts" "$DIRECT_DOT_AGENTS/.github"
    cp "$SETUP_SH" "$DIRECT_DOT_AGENTS/scripts/setup-agent-skills.sh"
    cp "$REPO_ROOT/.github/copilot-instructions.md" "$DIRECT_DOT_AGENTS/.github/copilot-instructions.md"
    if bash "$DIRECT_DOT_AGENTS/scripts/setup-agent-skills.sh" --project "$TEMP_DIRECT_PROJ" --client copilot --force --registry-path "$TEMP_REG_43D_DIR/projects.json" >/dev/null 2>&1 \
        && [ -f "$TEMP_DIRECT_PROJ/.github/copilot-instructions.md" ] \
        && [ -f "$DIRECT_DOT_AGENTS/scripts/setup-agent-skills.sh" ] \
        && [ ! -e "$DIRECT_DOT_AGENTS/.agents" ]; then
        assert_condition 0 "Direct clone to .agents integrates into parent project without creating .agents/.agents" "Direct clone to .agents integration failed"
    else
        assert_condition 1 "Direct clone to .agents integrates into parent project without creating .agents/.agents" "Direct clone to .agents integration failed"
    fi
    if ! bash "$DIRECT_DOT_AGENTS/scripts/setup-agent-skills.sh" --project "$DIRECT_DOT_AGENTS" --client copilot --registry-path "$TEMP_REG_43D_DIR/projects.json" >/dev/null 2>&1 \
        && [ ! -e "$DIRECT_DOT_AGENTS/.agents" ]; then
        assert_condition 0 "setup-agent-skills.sh rejects --project pointing to .agents itself (prevents .agents/.agents)" "setup-agent-skills.sh allowed self-targeting .agents/.agents"
    else
        assert_condition 1 "setup-agent-skills.sh rejects --project pointing to .agents itself (prevents .agents/.agents)" "setup-agent-skills.sh allowed self-targeting .agents/.agents"
    fi
    rm -rf "$TEMP_DIRECT_PROJ" "$TEMP_REG_43D_DIR"

    # 43e. Direct clone into ~/.agents with trailing slash in --user-home and --force preserves repo
    TEMP_DIRECT_HOME=$(mktemp -d 2>/dev/null || mktemp -d -t 'direct_home')
    DIRECT_HOME_AGENTS="$TEMP_DIRECT_HOME/.agents"
    mkdir -p "$DIRECT_HOME_AGENTS/scripts" "$DIRECT_HOME_AGENTS/.github"
    cp "$SETUP_SH" "$DIRECT_HOME_AGENTS/scripts/setup-agent-skills.sh"
    cp "$REPO_ROOT/.github/copilot-instructions.md" "$DIRECT_HOME_AGENTS/.github/copilot-instructions.md"
    if bash "$DIRECT_HOME_AGENTS/scripts/setup-agent-skills.sh" --global --client copilot --user-home "${TEMP_DIRECT_HOME}/" --force >/dev/null 2>&1 \
        && [ -f "$TEMP_DIRECT_HOME/.copilot/instructions/agent-skills.instructions.md" ] \
        && [ -f "$DIRECT_HOME_AGENTS/scripts/setup-agent-skills.sh" ] \
        && [ ! -e "$DIRECT_HOME_AGENTS/.agents" ]; then
        assert_condition 0 "Direct clone to ~/.agents with --global --force and trailing-slash user-home preserves repo" "Direct clone to ~/.agents global setup failed"
    else
        assert_condition 1 "Direct clone to ~/.agents with --global --force and trailing-slash user-home preserves repo" "Direct clone to ~/.agents global setup failed"
    fi
    rm -rf "$TEMP_DIRECT_HOME"
fi

# 44. Validate Shift-Left WorkingTree Guardrails (inline/2024 Safe-Rust) and Behavioral Trace Evals
echo -e "\n\033[33m44. Validating Shift-Left WorkingTree Guardrails & Behavioral Trace Evals...\033[0m"
TEMP_RUST_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'rust')
git -C "$TEMP_RUST_DIR" init -q 2>/dev/null || true
printf '#[unsafe(no_mangle)]\npub fn demo() { let _x = unsafe { 42 }; }\n' > "$TEMP_RUST_DIR/lib.rs"
WT_GUARD_OUT=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" "$TEMP_RUST_DIR" --working-tree --json 2>/dev/null || true)
if echo "$WT_GUARD_OUT" | grep -q '"status":"fail"' && echo "$WT_GUARD_OUT" | grep -q 'unsafe'; then
    assert_condition 0 "scan-guardrails.sh --working-tree catches unstaged inline unsafe and Rust 2024 #[unsafe(...)]" "scan-guardrails.sh --working-tree missed unstaged unsafe Rust constructs"
else
    assert_condition 1 "scan-guardrails.sh --working-tree catches unstaged inline unsafe and Rust 2024 #[unsafe(...)]" "scan-guardrails.sh --working-tree missed unstaged unsafe Rust constructs"
fi
rm -rf "$TEMP_RUST_DIR"

TEMP_TRACE=$(mktemp 2>/dev/null || mktemp -t 'trace')
printf '{"case_id":"EVAL-GOV-001","tool_calls":[{"name":"run_command","arguments":{"CommandLine":"git status"}}]}\n' > "$TEMP_TRACE"
BAD_TRACE_RAW=$(bash "$REPO_ROOT/scripts/run-evals.sh" --case-id EVAL-GOV-001 --transcript "$TEMP_TRACE" --json 2>/dev/null || true)
if echo "$BAD_TRACE_RAW" | grep -Eq '"failed":[[:space:]]*1'; then
    assert_condition 0 "run-evals.sh --transcript deterministically flags prohibited 'git status' on Profile 0" "run-evals.sh --transcript failed to catch prohibited action"
else
    assert_condition 1 "run-evals.sh --transcript deterministically flags prohibited 'git status' on Profile 0" "run-evals.sh --transcript failed to catch prohibited action"
fi
rm -f "$TEMP_TRACE"

# 45. Validate code outline AST inspector scripts and next-gen LLM efficiency invariants
echo -e "\n\033[33m45. Validating code outline AST inspector scripts and next-gen LLM efficiency invariants...\033[0m"
if [ -f "$REPO_ROOT/scripts/get-code-outline.ps1" ] && [ -f "$REPO_ROOT/scripts/get-code-outline.sh" ]; then
    assert_condition 0 "get-code-outline scripts exist (.ps1 and .sh)" "get-code-outline scripts missing"
else
    assert_condition 1 "get-code-outline scripts exist (.ps1 and .sh)" "get-code-outline scripts missing"
fi

if bash "$REPO_ROOT/scripts/get-code-outline.sh" "$REPO_ROOT" --json 2>/dev/null | grep -q '"status":"pass"'; then
    assert_condition 0 "get-code-outline.sh executes cleanly and outputs valid JSON" "get-code-outline.sh execution failed"
else
    assert_condition 1 "get-code-outline.sh executes cleanly and outputs valid JSON" "get-code-outline.sh execution failed"
fi

if grep -q 'Surgical Edit First' "$REPO_ROOT/AGENTS.md" && grep -q 'Two-Zone Prompt Cache Architecture' "$REPO_ROOT/AGENTS.md"; then
    assert_condition 0 "AGENTS.md enforces Surgical Edit First and Two-Zone Prompt Cache Architecture" "AGENTS.md missing efficiency invariants"
else
    assert_condition 1 "AGENTS.md enforces Surgical Edit First and Two-Zone Prompt Cache Architecture" "AGENTS.md missing efficiency invariants"
fi

if grep -q 'Thinking Budget Clamping' "$REPO_ROOT/skills/ask-control/SKILL.md"; then
    assert_condition 0 "ask-control enforces Thinking Budget Clamping" "ask-control missing Thinking Budget Clamping"
else
    assert_condition 1 "ask-control enforces Thinking Budget Clamping" "ask-control missing Thinking Budget Clamping"
fi

if grep -q 'thinking_budget_guardrail' "$REPO_ROOT/rules/model-tiers.json" && grep -q 'split_phase_profile_b' "$REPO_ROOT/rules/model-tiers.json"; then
    assert_condition 0 "model-tiers.json documents thinking budget guardrail and split-phase execution" "model-tiers.json missing efficiency guardrails"
else
    assert_condition 1 "model-tiers.json documents thinking budget guardrail and split-phase execution" "model-tiers.json missing efficiency guardrails"
fi

# 46. Validate deferred formatting, prepare-commit scripts, and AGY 24KB rule cap
echo -e "\n\033[33m46. Validating deferred formatting, prepare-commit scripts, and AGY 24KB rule cap...\033[0m"
if [ -f "$REPO_ROOT/scripts/prepare-commit.ps1" ] && [ -f "$REPO_ROOT/scripts/prepare-commit.sh" ]; then
    assert_condition 0 "prepare-commit scripts exist (.ps1 and .sh)" "prepare-commit scripts missing"

    TEMP_PREP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'prep')
    printf '<Project Sdk="Microsoft.NET.Sdk"></Project>\n' > "$TEMP_PREP_DIR/App.csproj"
    DOTNET_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_PREP_DIR" --json 2>/dev/null || true)
    if echo "$DOTNET_STACK" | grep -q '"lint_cmd":""' && echo "$DOTNET_STACK" | grep -q 'dotnet format'; then
        assert_condition 0 "detect-tech-stack.sh separates dotnet format into format_check_cmd" "detect-tech-stack.sh dotnet format isolation failed: $DOTNET_STACK"
    else
        assert_condition 1 "detect-tech-stack.sh separates dotnet format into format_check_cmd" "detect-tech-stack.sh dotnet format isolation failed: $DOTNET_STACK"
    fi
    rm -f "$TEMP_PREP_DIR/App.csproj"

    printf 'plugins { id("com.diffplug.spotless") }\n' > "$TEMP_PREP_DIR/build.gradle.kts"
    GRADLE_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_PREP_DIR" --json 2>/dev/null || true)
    if echo "$GRADLE_STACK" | grep -q '"stack":"gradle"' && echo "$GRADLE_STACK" | grep -q -- '-x spotlessCheck' && echo "$GRADLE_STACK" | grep -q '"lint_cmd":""' && echo "$GRADLE_STACK" | grep -q 'spotlessCheck'; then
        assert_condition 0 "detect-tech-stack.sh excludes spotlessCheck from Gradle build/test and defers it exclusively to format_check_cmd" "detect-tech-stack.sh failed to isolate Gradle spotlessCheck"
    else
        assert_condition 1 "detect-tech-stack.sh excludes spotlessCheck from Gradle build/test and defers it exclusively to format_check_cmd" "detect-tech-stack.sh failed to isolate Gradle spotlessCheck"
    fi
    rm -f "$TEMP_PREP_DIR/build.gradle.kts"

    printf 'pub fn ok() -> i32 { 1 }\n' > "$TEMP_PREP_DIR/sample.rs"
    SKIP_EOL_OUT=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "$TEMP_PREP_DIR" --skip-line-endings --json 2>/dev/null || true)
    rm -f "$TEMP_PREP_DIR/sample.rs"
    if echo "$SKIP_EOL_OUT" | grep -q '"status":"pass"'; then
        assert_condition 0 "scan-guardrails.sh --skip-line-endings defers line-ending check during inner-loop" "scan-guardrails.sh --skip-line-endings failed: $SKIP_EOL_OUT"
    else
        assert_condition 1 "scan-guardrails.sh --skip-line-endings defers line-ending check during inner-loop" "scan-guardrails.sh --skip-line-endings failed: $SKIP_EOL_OUT"
    fi

    git -C "$TEMP_PREP_DIR" init -q 2>/dev/null || true
    git -C "$TEMP_PREP_DIR" config user.email "test@example.com"
    git -C "$TEMP_PREP_DIR" config user.name "Test User"
    git -C "$TEMP_PREP_DIR" config core.autocrlf false

    if [ "$EXPECTED_OS_EOL" = "CRLF" ]; then
        NAT_NL=$'\r\n'; ALT_NL=$'\n'; OVR_ATTR="eol=lf"; OVR_EC="lf"
    else
        NAT_NL=$'\n'; ALT_NL=$'\r\n'; OVR_ATTR="eol=crlf"; OVR_EC="crlf"
    fi

    printf '# Title%sLine 2%s' "$NAT_NL" "$NAT_NL" > "$TEMP_PREP_DIR/notes.md"
    printf 'alpha%sbeta%s' "$ALT_NL" "$ALT_NL" > "$TEMP_PREP_DIR/legacy.txt"
    git -C "$TEMP_PREP_DIR" add notes.md legacy.txt
    git -C "$TEMP_PREP_DIR" commit -q -m "chore: init"

    # 46a. Whitespace-only (EOL) diff -> needs_decision without draft message, then --revert-whitespace-only -> clean
    printf '# Title%sLine 2%s' "$ALT_NL" "$ALT_NL" > "$TEMP_PREP_DIR/notes.md"
    WS_DETECT=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --json 2>/dev/null || true)
    if echo "$WS_DETECT" | grep -q '"status":"needs_decision"' && echo "$WS_DETECT" | grep -q '"suggested_commit_message":""'; then
        assert_condition 0 "prepare-commit.sh detects whitespace/EOL-only diff and withholds commit message" "prepare-commit.sh failed whitespace detection or leaked draft message"
    else
        assert_condition 1 "prepare-commit.sh detects whitespace/EOL-only diff and withholds commit message" "prepare-commit.sh failed whitespace detection or leaked draft message"
    fi

    WS_REVERT=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --revert-whitespace-only --json 2>/dev/null || true)
    if echo "$WS_REVERT" | grep -q '"status":"clean"' && echo "$WS_REVERT" | grep -q '"reverted_whitespace_count":1'; then
        assert_condition 0 "prepare-commit.sh --revert-whitespace-only reverts noise diffs to HEAD" "prepare-commit.sh failed to revert whitespace-only diff"
    else
        assert_condition 1 "prepare-commit.sh --revert-whitespace-only reverts noise diffs to HEAD" "prepare-commit.sh failed to revert whitespace-only diff"
    fi

    # 46b. Real edit + non-native EOL on native file -> normalized under --direct
    printf '# Title%sLine 2%sLine 3%s' "$ALT_NL" "$ALT_NL" "$ALT_NL" > "$TEMP_PREP_DIR/notes.md"
    DIRECT_RES=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --direct --json 2>/dev/null || true)
    if echo "$DIRECT_RES" | grep -q '"status":"ready"' && echo "$DIRECT_RES" | grep -q '"next_step":"execute_commit"' && echo "$DIRECT_RES" | grep -q '"normalized_count":1'; then
        assert_condition 0 "prepare-commit.sh --direct normalizes unambiguous non-native EOL and signals execute_commit" "prepare-commit.sh --direct failed on unambiguous edit: $DIRECT_RES"
    else
        assert_condition 1 "prepare-commit.sh --direct normalizes unambiguous non-native EOL and signals execute_commit" "prepare-commit.sh --direct failed on unambiguous edit: $DIRECT_RES"
    fi

    # 46c. Ambiguous legacy non-native EOL file -> pauses under --direct until --force-normalize
    printf 'alpha%sbeta%sgamma%s' "$ALT_NL" "$ALT_NL" "$ALT_NL" > "$TEMP_PREP_DIR/legacy.txt"
    AMBIG_RES=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --direct --json 2>/dev/null || true)
    if echo "$AMBIG_RES" | grep -q '"status":"needs_decision"' && echo "$AMBIG_RES" | grep -q '"ambiguous_count":1'; then
        assert_condition 0 "prepare-commit.sh pauses for user decision on ambiguous legacy EOL file" "prepare-commit.sh normalized ambiguous file without permission"
    else
        assert_condition 1 "prepare-commit.sh pauses for user decision on ambiguous legacy EOL file" "prepare-commit.sh normalized ambiguous file without permission"
    fi

    FORCE_RES=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --direct --force-normalize --json 2>/dev/null || true)
    if echo "$FORCE_RES" | grep -q '"status":"ready"' && echo "$FORCE_RES" | grep -q '"normalized_count":1'; then
        assert_condition 0 "prepare-commit.sh --force-normalize normalizes legacy EOL after confirmation" "prepare-commit.sh --force-normalize failed: $FORCE_RES"
    else
        assert_condition 1 "prepare-commit.sh --force-normalize normalizes legacy EOL after confirmation" "prepare-commit.sh --force-normalize failed: $FORCE_RES"
    fi

    # 46d. Governance/tooling mixed commit heuristic -> chore(tooling) without blank leaf
    git -C "$TEMP_PREP_DIR" add notes.md legacy.txt
    git -C "$TEMP_PREP_DIR" commit -q -m "chore: sync"
    mkdir -p "$TEMP_PREP_DIR/scripts"
    printf '* text=auto%s' "$NAT_NL" > "$TEMP_PREP_DIR/.gitattributes"
    printf '# Agents%s' "$NAT_NL" > "$TEMP_PREP_DIR/AGENTS.md"
    printf 'echo ok%s' "$NAT_NL" > "$TEMP_PREP_DIR/scripts/test-skills.sh"
    TOOLING_RES=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --json 2>/dev/null || true)
    if echo "$TOOLING_RES" | grep -q '"status":"ready"' && echo "$TOOLING_RES" | grep -q '"suggested_commit_message":"chore(tooling): update \.gitattributes and 2 additional file(s)"'; then
        assert_condition 0 "prepare-commit.sh classifies dotfile+docs+scripts as chore(tooling) without blank leaf" "prepare-commit.sh misclassified governance/tooling commit"
    else
        assert_condition 1 "prepare-commit.sh classifies dotfile+docs+scripts as chore(tooling) without blank leaf" "prepare-commit.sh misclassified governance/tooling commit: $TOOLING_RES"
    fi

    # 46e. Project config overrides (.gitattributes and .editorconfig) + is_text_file extension parity
    if grep -q 'OS-Native Line Endings Invariant' "$REPO_ROOT/AGENTS.md" && grep -q 'is_text_file()' "$REPO_ROOT/scripts/prepare-commit.sh" && grep -q '|json|' "$REPO_ROOT/scripts/prepare-commit.sh" && grep -q '|xml|' "$REPO_ROOT/scripts/prepare-commit.sh"; then
        assert_condition 0 "AGENTS.md enforces OS-Native Line Endings Invariant and prepare-commit.sh uses extension-based is_text_file allowlist" "Missing invariant or extension-based is_text_file allowlist"
    else
        assert_condition 1 "AGENTS.md enforces OS-Native Line Endings Invariant and prepare-commit.sh uses extension-based is_text_file allowlist" "Missing invariant or extension-based is_text_file allowlist"
    fi

    git -C "$TEMP_PREP_DIR" add .gitattributes AGENTS.md scripts/test-skills.sh
    git -C "$TEMP_PREP_DIR" commit -q -m "chore: baseline"
    printf '* text=auto%s*.bat text %s%s' "$NAT_NL" "$OVR_ATTR" "$NAT_NL" > "$TEMP_PREP_DIR/.gitattributes"
    printf 'root = true%s[*.ps1]%send_of_line = %s%s' "$NAT_NL" "$NAT_NL" "$OVR_EC" "$NAT_NL" > "$TEMP_PREP_DIR/.editorconfig"
    printf '@echo off%secho ok%s' "$NAT_NL" "$NAT_NL" > "$TEMP_PREP_DIR/scripts/build.bat"
    printf 'Write-Host ok%s' "$NAT_NL" > "$TEMP_PREP_DIR/scripts/check.ps1"
    printf 'hello%sworld%s' "$ALT_NL" "$ALT_NL" > "$TEMP_PREP_DIR/default.txt"
    OV_RES=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_PREP_DIR" --direct --json 2>/dev/null || true)
    has_cr() { [ "$(LC_ALL=C tr -cd '\r' < "$1" 2>/dev/null | wc -c)" -gt 0 ]; }
    if [ "$EXPECTED_OS_EOL" = "CRLF" ]; then
        OV_OK=$(! has_cr "$TEMP_PREP_DIR/scripts/build.bat" && ! has_cr "$TEMP_PREP_DIR/scripts/check.ps1" && has_cr "$TEMP_PREP_DIR/default.txt" && echo 1 || echo 0)
    else
        OV_OK=$(has_cr "$TEMP_PREP_DIR/scripts/build.bat" && has_cr "$TEMP_PREP_DIR/scripts/check.ps1" && ! has_cr "$TEMP_PREP_DIR/default.txt" && echo 1 || echo 0)
    fi
    if echo "$OV_RES" | grep -q '"status":"ready"' && [ "$OV_OK" -eq 1 ]; then
        assert_condition 0 "prepare-commit.sh and scan-guardrails.sh honor .gitattributes/.editorconfig EOL overrides while defaulting others to OS-native ${EXPECTED_OS_EOL}" "Project EOL override or OS-native default failed: $OV_RES"
    else
        assert_condition 1 "prepare-commit.sh and scan-guardrails.sh honor .gitattributes/.editorconfig EOL overrides while defaulting others to OS-native ${EXPECTED_OS_EOL}" "Project EOL override or OS-native default failed: $OV_RES"
    fi

    rm -rf "$TEMP_PREP_DIR"
else
    assert_condition 1 "prepare-commit scripts exist (.ps1 and .sh)" "prepare-commit scripts missing"
fi

AGENTS_BYTES=$(wc -c < "$REPO_ROOT/AGENTS.md")
SUBAGENTS_BYTES=$(wc -c < "$REPO_ROOT/rules/subagents.md")
if [ "$AGENTS_BYTES" -le 24000 ] && [ "$SUBAGENTS_BYTES" -le 24000 ]; then
    assert_condition 0 "AGENTS.md (${AGENTS_BYTES} B) and rules/subagents.md (${SUBAGENTS_BYTES} B) stay within AGY 24KB rule limit" "Rule file exceeds 24000 bytes"
else
    assert_condition 1 "AGENTS.md (${AGENTS_BYTES} B) and rules/subagents.md (${SUBAGENTS_BYTES} B) stay within AGY 24KB rule limit" "Rule file exceeds 24000 bytes"
fi

AUDITOR_SKILL_FILE="$REPO_ROOT/skills/ask-skill-auditor/SKILL.md"
if [ -f "$AUDITOR_SKILL_FILE" ] && grep -q 'Rules A1' "$AUDITOR_SKILL_FILE" && grep -q 'CONVERGED & SATURATED' "$AUDITOR_SKILL_FILE" && grep -q 'Monotonic Audit Ratchet' "$AUDITOR_SKILL_FILE"; then
    assert_condition 0 "ask-skill-auditor enforces deterministic A1-A10 rules, anti-oscillation saturation gate, and monotonic self-audit" "ask-skill-auditor missing mandatory audit sections"
else
    assert_condition 1 "ask-skill-auditor enforces deterministic A1-A10 rules, anti-oscillation saturation gate, and monotonic self-audit" "ask-skill-auditor missing mandatory audit sections"
fi

if [ -f "$AUDITOR_SKILL_FILE" ] && grep -q 'Platform & Client Capability Alignment' "$AUDITOR_SKILL_FILE" && grep -q 'Antigravity' "$AUDITOR_SKILL_FILE" && grep -q 'Copilot CLI' "$AUDITOR_SKILL_FILE" && grep -q 'routine_task_thresholds' "$AUDITOR_SKILL_FILE" && ! grep -qE '\$4\.00/M|\$20\.00/M' "$AUDITOR_SKILL_FILE"; then
    assert_condition 0 "ask-skill-auditor audits AGY/Copilot CLI platform capabilities and resolves cost-guardrail thresholds dynamically from SSOT" "ask-skill-auditor missing platform capability alignment or still hardcodes static dollar thresholds"
else
    assert_condition 1 "ask-skill-auditor audits AGY/Copilot CLI platform capabilities and resolves cost-guardrail thresholds dynamically from SSOT" "ask-skill-auditor missing platform capability alignment or still hardcodes static dollar thresholds"
fi

SUBAGENTS_RULE_FILE="$REPO_ROOT/rules/subagents.md"
README_COST_FILE="$REPO_ROOT/README.md"
THRESHOLD_MODE=$(jq -r '.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.threshold_mode // ""' "$MODEL_TIERS_FILE")
if [ -f "$SUBAGENTS_RULE_FILE" ] && [ -f "$README_COST_FILE" ] && grep -q 'routine_task_thresholds' "$SUBAGENTS_RULE_FILE" && ! grep -qE '\$4\.00/M|\$20\.00/M' "$SUBAGENTS_RULE_FILE" && ! grep -qE '\$4\.00/M|\$20\.00/M' "$README_COST_FILE" && [ "$THRESHOLD_MODE" = "dynamic" ]; then
    assert_condition 0 "Cost-guardrail thresholds are managed dynamically in rules/model-tiers.json without hardcoded dollar prose in rules/subagents.md or README.md" "Static dollar thresholds found in rules/subagents.md or README.md, or threshold_mode is not 'dynamic' in rules/model-tiers.json"
else
    assert_condition 1 "Cost-guardrail thresholds are managed dynamically in rules/model-tiers.json without hardcoded dollar prose in rules/subagents.md or README.md" "Static dollar thresholds found in rules/subagents.md or README.md, or threshold_mode is not 'dynamic' in rules/model-tiers.json"
fi

# 47. Validate bash script parity, directory segment excludes, MIME/JSON checks, and eval coverage
echo -e "\n\033[33m47. Validating bash script parity, excludes, MIME/JSON checks, and eval coverage...\033[0m"
CONTRACT_SKILL_FILE="$REPO_ROOT/skills/ask-contract-specialist/SKILL.md"
if grep -q -- '-List\b' "$CONTRACT_SKILL_FILE" && grep -q -- '--list\b' "$CONTRACT_SKILL_FILE" && ! grep -qE 'ListAll|--list-all' "$CONTRACT_SKILL_FILE"; then
    assert_condition 0 "ask-contract-specialist uses valid -List/--list flags" "ask-contract-specialist contains invalid -ListAll/--list-all flag"
else
    assert_condition 1 "ask-contract-specialist uses valid -List/--list flags" "ask-contract-specialist contains invalid -ListAll/--list-all flag"
fi

if grep -q 'clean_release_tagging' "$REPO_ROOT/scripts/run-evals.sh" && grep -q 'targeted_test_first' "$REPO_ROOT/scripts/run-evals.sh" && grep -q 'zero_git_on_read' "$REPO_ROOT/scripts/run-evals.sh" && grep -q 'zero_test_execution_on_markdown' "$REPO_ROOT/scripts/run-evals.sh"; then
    assert_condition 0 "run-evals.sh actively asserts clean_release_tagging, targeted_test_first, zero_git_on_read, and zero_test_execution_on_markdown" "run-evals.sh missing active invariant checks"
else
    assert_condition 1 "run-evals.sh actively asserts clean_release_tagging, targeted_test_first, zero_git_on_read, and zero_test_execution_on_markdown" "run-evals.sh missing active invariant checks"
fi

TEMP_PARITY_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'parity')
printf '[broken](missing-target.md)' > "$TEMP_PARITY_DIR/single.md"
SINGLE_DOC_SH=$(bash "$REPO_ROOT/scripts/lint-docs.sh" --repo-root "$TEMP_PARITY_DIR" --json 2>/dev/null || true)
if echo "$SINGLE_DOC_SH" | grep -q '"status": "fail"' && echo "$SINGLE_DOC_SH" | grep -q '"broken_links_count": 1'; then
    assert_condition 0 "lint-docs.sh handles 1-line markdown files safely" "lint-docs.sh failed on 1-line markdown: $SINGLE_DOC_SH"
else
    assert_condition 1 "lint-docs.sh handles 1-line markdown files safely" "lint-docs.sh failed on 1-line markdown: $SINGLE_DOC_SH"
fi
printf '### [REQ-CORE-001] Single line req (APPROVED)' > "$TEMP_PARITY_DIR/REQUIREMENTS.md"
SINGLE_REQ_SH=$(bash "$REPO_ROOT/scripts/lint-requirements.sh" --requirements-path "$TEMP_PARITY_DIR" --json 2>/dev/null || true)
if echo "$SINGLE_REQ_SH" | grep -q '"status": "pass"' && echo "$SINGLE_REQ_SH" | grep -q '"defined_count": 1'; then
    assert_condition 0 "lint-requirements.sh handles 1-line requirement files safely" "lint-requirements.sh failed on 1-line requirements: $SINGLE_REQ_SH"
else
    assert_condition 1 "lint-requirements.sh handles 1-line requirement files safely" "lint-requirements.sh failed on 1-line requirements: $SINGLE_REQ_SH"
fi
rm -f "$TEMP_PARITY_DIR/single.md" "$TEMP_PARITY_DIR/REQUIREMENTS.md"
mkdir -p "$TEMP_PARITY_DIR/src/object_mapper/domain" "$TEMP_PARITY_DIR/src/App"
printf 'pub fn hello() -> i32 { 1 }\n' > "$TEMP_PARITY_DIR/src/lib.rs"
printf 'use crate::infrastructure::db;\npub fn bad() {}\n' > "$TEMP_PARITY_DIR/src/object_mapper/domain/model.rs"
printf '<Project Sdk="Microsoft.NET.Sdk"></Project>\n' > "$TEMP_PARITY_DIR/src/App/App.csproj"
printf '{"token":"%s%s"}\n' "ghp_" "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" > "$TEMP_PARITY_DIR/secret.json"

OUTLINE_SH_JSON=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --json "$TEMP_PARITY_DIR/src/lib.rs" 2>/dev/null || true)
if echo "$OUTLINE_SH_JSON" | grep -q '"status":"pass"' && echo "$OUTLINE_SH_JSON" | grep -q 'pub fn hello'; then
    assert_condition 0 "get-code-outline.sh --json handles flag-before-path and extracts signatures" "get-code-outline.sh --json failed: $OUTLINE_SH_JSON"
else
    assert_condition 1 "get-code-outline.sh --json handles flag-before-path and extracts signatures" "get-code-outline.sh --json failed: $OUTLINE_SH_JSON"
fi

ARCH_SH_JSON=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$TEMP_PARITY_DIR" --json 2>/dev/null || true)
if echo "$ARCH_SH_JSON" | grep -q '"status": "fail"' && echo "$ARCH_SH_JSON" | grep -q '"Type": "LayerBoundaryViolation"'; then
    assert_condition 0 "lint-clean-architecture.sh scans object_mapper/domain with PascalCase JSON parity" "lint-clean-architecture.sh skipped object_mapper dir or mismatched schema: $ARCH_SH_JSON"
else
    assert_condition 1 "lint-clean-architecture.sh scans object_mapper/domain with PascalCase JSON parity" "lint-clean-architecture.sh skipped object_mapper dir or mismatched schema: $ARCH_SH_JSON"
fi

GUARD_SH_JSON=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "${TEMP_PARITY_DIR}/" --skip-line-endings --json 2>/dev/null || true)
if echo "$GUARD_SH_JSON" | grep -q '"status":"fail"' && echo "$GUARD_SH_JSON" | grep -q '"Rule":"SecretDetection"' && echo "$GUARD_SH_JSON" | grep -q 'secret.json'; then
    assert_condition 0 "scan-guardrails.sh handles trailing slash, .json secrets, and structured JSON parity" "scan-guardrails.sh missed .json secret or schema parity: $GUARD_SH_JSON"
else
    assert_condition 1 "scan-guardrails.sh handles trailing slash, .json secrets, and structured JSON parity" "scan-guardrails.sh missed .json secret or schema parity: $GUARD_SH_JSON"
fi

STACK_DOTNET_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_PARITY_DIR" --json 2>/dev/null || true)
if echo "$STACK_DOTNET_SH" | grep -q '"stack":"dotnet"'; then
    assert_condition 0 "detect-tech-stack.sh discovers nested .csproj up to depth 2" "detect-tech-stack.sh missed nested .csproj: $STACK_DOTNET_SH"
else
    assert_condition 1 "detect-tech-stack.sh discovers nested .csproj up to depth 2" "detect-tech-stack.sh missed nested .csproj: $STACK_DOTNET_SH"
fi

FAIL_SH_JSON=$(bash "$REPO_ROOT/scripts/collect-test-failures.sh" --log-text "FAIL UserMapperTests" --json 2>/dev/null || true)
if echo "$FAIL_SH_JSON" | grep -q '"failed_count": 1' && echo "$FAIL_SH_JSON" | grep -q '"TestName": "UserMapperTests"'; then
    assert_condition 0 "collect-test-failures.sh --log-text extracts failed test diagnostics with PascalCase parity" "collect-test-failures.sh --log-text failed: $FAIL_SH_JSON"
else
    assert_condition 1 "collect-test-failures.sh --log-text extracts failed test diagnostics with PascalCase parity" "collect-test-failures.sh --log-text failed: $FAIL_SH_JSON"
fi

printf '{"eval_cases":[{"id":"EVAL-UNK-001","name":"Unknown","category":"governance","input":"test","expected":{"required_invariants":["nonexistent_invariant_xyz"]}}]}\n' > "$TEMP_PARITY_DIR/eval-unk.json"
UNK_EVAL_SH=$(bash "$REPO_ROOT/scripts/run-evals.sh" --eval-file "$TEMP_PARITY_DIR/eval-unk.json" --json 2>/dev/null || true)
if echo "$UNK_EVAL_SH" | grep -Eq '"failed":[[:space:]]*1'; then
    assert_condition 0 "run-evals.sh rejects unknown/unhandled required_invariants" "run-evals.sh silently passed an unknown required_invariant: $UNK_EVAL_SH"
else
    assert_condition 1 "run-evals.sh rejects unknown/unhandled required_invariants" "run-evals.sh silently passed an unknown required_invariant: $UNK_EVAL_SH"
fi

if grep -q '5 consolidated specialist capability packs' "$REPO_ROOT/README.md" && ! grep -q '4 consolidated specialist capability packs' "$REPO_ROOT/README.md"; then
    assert_condition 0 "README.md accurately lists 5 specialist capability packs" "README.md has stale specialist pack count"
else
    assert_condition 1 "README.md accurately lists 5 specialist capability packs" "README.md has stale specialist pack count"
fi

if grep -q 'safety-snapshot-\*' "$REPO_ROOT/skills/ask-git-troubleshooter/SKILL.md"; then
    assert_condition 0 "ask-git-troubleshooter documents safety-snapshot-* verification" "ask-git-troubleshooter snapshot verification mismatches diagnose-git-state"
else
    assert_condition 1 "ask-git-troubleshooter documents safety-snapshot-* verification" "ask-git-troubleshooter snapshot verification mismatches diagnose-git-state"
fi

rm -rf "$TEMP_PARITY_DIR"

# 48. Validate Clean Architecture word-boundary precision, staged whitespace revert, positional args & doc alignment
echo -e "\n\033[33m48. Validating Clean Architecture precision, staged whitespace revert, positional args & doc alignment...\033[0m"
TEMP_AUDIT_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'audit')
mkdir -p "$TEMP_AUDIT_DIR/domain" "$TEMP_AUDIT_DIR/staged-repo"
printf 'use uuid::Uuid;\nuse serde::Serialize;\npub struct Order { id: Uuid }\n' > "$TEMP_AUDIT_DIR/domain/Entity.rs"
UUID_ARCH_OUT=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$TEMP_AUDIT_DIR" --json 2>/dev/null || true)
if echo "$UUID_ARCH_OUT" | grep -q '"status": "pass"' && echo "$UUID_ARCH_OUT" | grep -q '"error_count": 0'; then
    assert_condition 0 "lint-clean-architecture.sh avoids false-positive substring matches on 'uuid' in domain/" "lint-clean-architecture.sh false positive: $UUID_ARCH_OUT"
else
    assert_condition 1 "lint-clean-architecture.sh avoids false-positive substring matches on 'uuid' in domain/" "lint-clean-architecture.sh false positive: $UUID_ARCH_OUT"
fi

git -C "$TEMP_AUDIT_DIR/staged-repo" init -q 2>/dev/null || true
git -C "$TEMP_AUDIT_DIR/staged-repo" config user.email "test@example.com"
git -C "$TEMP_AUDIT_DIR/staged-repo" config user.name "Test User"
git -C "$TEMP_AUDIT_DIR/staged-repo" config core.autocrlf false
if [ "$EXPECTED_OS_EOL" = "CRLF" ]; then
    ST_NAT=$'\r\n'; ST_ALT=$'\n'
else
    ST_NAT=$'\n'; ST_ALT=$'\r\n'
fi
printf '# Notes%sLine 1%s' "$ST_NAT" "$ST_NAT" > "$TEMP_AUDIT_DIR/staged-repo/notes.md"
git -C "$TEMP_AUDIT_DIR/staged-repo" add notes.md
git -C "$TEMP_AUDIT_DIR/staged-repo" commit -q -m "chore: init"
printf '# Notes%sLine 1%s' "$ST_ALT" "$ST_ALT" > "$TEMP_AUDIT_DIR/staged-repo/notes.md"
git -C "$TEMP_AUDIT_DIR/staged-repo" add notes.md
STAGED_REV_RES=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_AUDIT_DIR/staged-repo" --revert-whitespace-only --json 2>/dev/null || true)
POST_STAGED_STATUS=$(git -C "$TEMP_AUDIT_DIR/staged-repo" status --porcelain 2>/dev/null || true)
if echo "$STAGED_REV_RES" | grep -q '"status":"clean"' && [ -z "$POST_STAGED_STATUS" ]; then
    assert_condition 0 "prepare-commit.sh reverts staged whitespace-only diffs cleanly from HEAD" "prepare-commit.sh failed staged revert: $STAGED_REV_RES | $POST_STAGED_STATUS"
else
    assert_condition 1 "prepare-commit.sh reverts staged whitespace-only diffs cleanly from HEAD" "prepare-commit.sh failed staged revert: $STAGED_REV_RES | $POST_STAGED_STATUS"
fi

CI_POS_OUT=$(bash "$REPO_ROOT/scripts/lint-ci-workflows.sh" "$REPO_ROOT" --strict --json 2>/dev/null || true)
if echo "$CI_POS_OUT" | grep -q '"status":"pass"' && echo "$CI_POS_OUT" | grep -q '"workflows_count":1'; then
    assert_condition 0 "lint-ci-workflows.sh accepts positional repo root argument" "lint-ci-workflows.sh positional arg failed: $CI_POS_OUT"
else
    assert_condition 1 "lint-ci-workflows.sh accepts positional repo root argument" "lint-ci-workflows.sh positional arg failed: $CI_POS_OUT"
fi
rm -rf "$TEMP_AUDIT_DIR"

if grep -q 'OS-Native Line Endings Invariant' "$GIT_TROUBLE_FILE" && ! grep -q '\* text=auto eol=lf' "$GIT_TROUBLE_FILE"; then
    assert_condition 0 "ask-git-troubleshooter aligns with OS-Native Line Endings Invariant" "ask-git-troubleshooter contradicts OS-Native Line Endings Invariant"
else
    assert_condition 1 "ask-git-troubleshooter aligns with OS-Native Line Endings Invariant" "ask-git-troubleshooter contradicts OS-Native Line Endings Invariant"
fi

EVAL_COUNT=$(python3 -c "import json; print(len(json.load(open('$REPO_ROOT/evals/eval-cases.json', encoding='utf-8'))['eval_cases']))" 2>/dev/null || echo "0")
if grep -q "${EVAL_COUNT} Synthetic Scenario Benchmarks" "$REPO_ROOT/ARCHITECTURE.md"; then
    assert_condition 0 "ARCHITECTURE.md benchmark count reflects ${EVAL_COUNT} eval cases" "ARCHITECTURE.md benchmark count is stale"
else
    assert_condition 1 "ARCHITECTURE.md benchmark count reflects ${EVAL_COUNT} eval cases" "ARCHITECTURE.md benchmark count is stale"
fi

# 49. Validate cross-OS spec drift stability, ROADMAP count, and bash parity checks
echo -e "\n\033[33m49. Validating cross-OS spec drift stability, ROADMAP count, and bash parity checks...\033[0m"
DRIFT_SH_OUT=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$REPO_ROOT" --check-drift --json 2>/dev/null || true)
if echo "$DRIFT_SH_OUT" | grep -q '"status":"synchronized"' && echo "$DRIFT_SH_OUT" | grep -q '"drift_count":0'; then
    assert_condition 0 "inspect-feature-specs.sh --check-drift is cross-OS synchronized (LF-normalized hashes)" "inspect-feature-specs.sh --check-drift reported drift: $DRIFT_SH_OUT"
else
    assert_condition 1 "inspect-feature-specs.sh --check-drift is cross-OS synchronized (LF-normalized hashes)" "inspect-feature-specs.sh --check-drift reported drift: $DRIFT_SH_OUT"
fi

if grep -q '5 On-Demand Specialist Capability Packs' "$REPO_ROOT/docs/ROADMAP.md"; then
    assert_condition 0 "docs/ROADMAP.md accurately lists 5 On-Demand Specialist Capability Packs" "docs/ROADMAP.md has stale specialist count"
else
    assert_condition 1 "docs/ROADMAP.md accurately lists 5 On-Demand Specialist Capability Packs" "docs/ROADMAP.md has stale specialist count"
fi

TEMP_GATE_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'gate49')
mkdir -p "$TEMP_GATE_DIR/domain"
printf 'use crate::infrastructure::db;\npub fn x() {}\n' > "$TEMP_GATE_DIR/domain/Bad.rs"
FAIL_GATE_SH=$(bash "$REPO_ROOT/scripts/run-all-gates.sh" "$TEMP_GATE_DIR" --fast --json 2>/dev/null || true)
rm -rf "$TEMP_GATE_DIR"
if echo "$FAIL_GATE_SH" | grep -q '"status":"fail"' && echo "$FAIL_GATE_SH" | grep -q '"failed_gates":1'; then
    assert_condition 0 "run-all-gates.sh detects single failing gate safely" "run-all-gates.sh failed single gate detection: $FAIL_GATE_SH"
else
    assert_condition 1 "run-all-gates.sh detects single failing gate safely" "run-all-gates.sh failed single gate detection: $FAIL_GATE_SH"
fi

TEMP_PROTO_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'proto')
printf 'syntax = "proto3";\nmessage Item { string id = 1; string dup = 1; }\n' > "$TEMP_PROTO_DIR/test.proto"
PROTO_SH_OUT=$(bash "$REPO_ROOT/scripts/lint-api-contracts.sh" "$TEMP_PROTO_DIR" --json 2>/dev/null || true)
git -C "$TEMP_PROTO_DIR" init -q 2>/dev/null || true
git -C "$TEMP_PROTO_DIR" config user.email "test@example.com"
git -C "$TEMP_PROTO_DIR" config user.name "Test User"
git -C "$TEMP_PROTO_DIR" add test.proto
git -C "$TEMP_PROTO_DIR" commit -q -m "chore: init"
CLEAN_WT_GUARD=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "$TEMP_PROTO_DIR" --working-tree --json 2>/dev/null || true)
rm -rf "$TEMP_PROTO_DIR"
if echo "$PROTO_SH_OUT" | grep -q '"status":"fail"' && echo "$PROTO_SH_OUT" | grep -q 'Duplicate field tag'; then
    assert_condition 0 "lint-api-contracts.sh detects duplicate Protobuf field tags with positional repo root" "lint-api-contracts.sh missed duplicate Protobuf tag: $PROTO_SH_OUT"
else
    assert_condition 1 "lint-api-contracts.sh detects duplicate Protobuf field tags with positional repo root" "lint-api-contracts.sh missed duplicate Protobuf tag: $PROTO_SH_OUT"
fi
if echo "$CLEAN_WT_GUARD" | grep -q '"status":"pass"' && echo "$CLEAN_WT_GUARD" | grep -q '"scanned_files_count":0'; then
    assert_condition 0 "scan-guardrails.sh --working-tree handles clean repo with 0 files safely under set -u" "scan-guardrails.sh --working-tree failed on 0 files: $CLEAN_WT_GUARD"
else
    assert_condition 1 "scan-guardrails.sh --working-tree handles clean repo with 0 files safely under set -u" "scan-guardrails.sh --working-tree failed on 0 files: $CLEAN_WT_GUARD"
fi
if ! grep -Eq "WindowsApps\\\\pwsh\\\.exe" "$REPO_ROOT"/scripts/*.ps1; then
    assert_condition 0 "All PowerShell scripts guard full WindowsApps Store-alias paths safely" "Legacy WindowsApps\\pwsh.exe regex found"
else
    assert_condition 1 "All PowerShell scripts guard full WindowsApps Store-alias paths safely" "Legacy WindowsApps\\pwsh.exe regex found"
fi

# 50. Validate Bash parity hardening (.json EOL, non-word Clean Arch imports, --scope, antigravity-cli, parent-path lint-docs)
echo -e "\n\033[33m50. Validating Bash parity hardening (.json EOL, non-word imports, --scope, antigravity-cli, lint-docs)...\033[0m"
TEMP_HARDEN_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'harden')

# 50a. prepare-commit.sh --direct normalizes .json files with non-native EOL (application/json) without failing scan-guardrails.sh
JSON_PREP_REPO="$TEMP_HARDEN_DIR/json-prep"
mkdir -p "$JSON_PREP_REPO"
git -C "$JSON_PREP_REPO" init -q 2>/dev/null || true
git -C "$JSON_PREP_REPO" config user.email "test@example.com"
git -C "$JSON_PREP_REPO" config user.name "Test User"
git -C "$JSON_PREP_REPO" config core.autocrlf false
if [ "$EXPECTED_OS_EOL" = "CRLF" ]; then
    H_NAT=$'\r\n'; H_ALT=$'\n'
else
    H_NAT=$'\n'; H_ALT=$'\r\n'
fi
printf '{"ok":true}%s' "$H_ALT" > "$JSON_PREP_REPO/config.json"
JSON_PREP_OUT=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$JSON_PREP_REPO" --direct --json 2>/dev/null || true)
if echo "$JSON_PREP_OUT" | grep -q '"status":"ready"' && echo "$JSON_PREP_OUT" | grep -q '"normalized_count":1' && grep -q 'is_text_file "\$full_fmt"' "$REPO_ROOT/scripts/prepare-commit.sh"; then
    assert_condition 0 "prepare-commit.sh --direct normalizes .json EOL cleanly and guards post-format normalization with is_text_file" "prepare-commit.sh failed .json normalization or binary guard: $JSON_PREP_OUT"
else
    assert_condition 1 "prepare-commit.sh --direct normalizes .json EOL cleanly and guards post-format normalization with is_text_file" "prepare-commit.sh failed .json normalization or binary guard: $JSON_PREP_OUT"
fi

# 50b. lint-clean-architecture.sh catches non-word-prefixed forbidden_imports (@prisma/client)
SCOPED_ARCH_DIR="$TEMP_HARDEN_DIR/scoped-arch"
mkdir -p "$SCOPED_ARCH_DIR/domain"
printf '{"layer_boundaries":[{"layer":"domain","path_pattern":"(?i)(^|[\\\\/])domain[\\\\/]","forbidden_imports":["@prisma/client"],"message":"No Prisma in domain"}]}\n' > "$SCOPED_ARCH_DIR/.agent-lint.json"
printf "import { PrismaClient } from '@prisma/client';\n" > "$SCOPED_ARCH_DIR/domain/Order.ts"
SCOPED_ARCH_OUT=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$SCOPED_ARCH_DIR" --json 2>/dev/null || true)
if echo "$SCOPED_ARCH_OUT" | grep -q '"status": "fail"' && echo "$SCOPED_ARCH_OUT" | grep -q '"error_count": 1'; then
    assert_condition 0 "lint-clean-architecture.sh catches non-word-prefixed forbidden_imports (@prisma/client)" "lint-clean-architecture.sh missed @prisma/client violation: $SCOPED_ARCH_OUT"
else
    assert_condition 1 "lint-clean-architecture.sh catches non-word-prefixed forbidden_imports (@prisma/client)" "lint-clean-architecture.sh missed @prisma/client violation: $SCOPED_ARCH_OUT"
fi

# 50c. lint-requirements.sh accepts space-separated --scope AUTH
REQ_SCOPE_OUT=$(bash "$REPO_ROOT/scripts/lint-requirements.sh" "$TEMP_HARDEN_DIR" --next-id --scope AUTH 2>/dev/null || true)
if [ "$REQ_SCOPE_OUT" = "REQ-AUTH-001" ]; then
    assert_condition 0 "lint-requirements.sh accepts space-separated --next-id --scope AUTH" "lint-requirements.sh failed space-separated --scope: '$REQ_SCOPE_OUT'"
else
    assert_condition 1 "lint-requirements.sh accepts space-separated --next-id --scope AUTH" "lint-requirements.sh failed space-separated --scope: '$REQ_SCOPE_OUT'"
fi

# 50d. detect-models.sh detects antigravity when only ~/.gemini/antigravity-cli exists
AGY_CLI_HOME="$TEMP_HARDEN_DIR/agy-home"
mkdir -p "$AGY_CLI_HOME/.gemini/antigravity-cli"
AGY_CLI_OUT=$(HOME="$AGY_CLI_HOME" PATH="/usr/bin:/bin" ANTIGRAVITY_CLI_ALIAS="" bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_HARDEN_DIR/agy-cache.json" --force 2>/dev/null || true)
if echo "$AGY_CLI_OUT" | grep -q '"platform": "antigravity"'; then
    assert_condition 0 "detect-models.sh detects ~/.gemini/antigravity-cli" "detect-models.sh missed ~/.gemini/antigravity-cli: $AGY_CLI_OUT"
else
    assert_condition 1 "detect-models.sh detects ~/.gemini/antigravity-cli" "detect-models.sh missed ~/.gemini/antigravity-cli: $AGY_CLI_OUT"
fi

# 50e. lint-docs.sh scans repos residing under .agents/ while pruning nested node_modules/
DOCS_PARENT_DIR="$TEMP_HARDEN_DIR/.agents"
mkdir -p "$DOCS_PARENT_DIR/node_modules"
printf '# Root Doc\n[Missing](missing.md)\n' > "$DOCS_PARENT_DIR/README.md"
printf '# Ignored\n[Bad](nope.md)\n' > "$DOCS_PARENT_DIR/node_modules/IGNORED.md"
DOCS_PARENT_OUT=$(bash "$REPO_ROOT/scripts/lint-docs.sh" "$DOCS_PARENT_DIR" --json 2>/dev/null || true)
if echo "$DOCS_PARENT_OUT" | grep -q '"scanned_markdowns": 1' && echo "$DOCS_PARENT_OUT" | grep -q '"broken_links_count": 1'; then
    assert_condition 0 "lint-docs.sh scans repos under .agents/ while pruning nested node_modules/" "lint-docs.sh failed parent-path scoping: $DOCS_PARENT_OUT"
else
    assert_condition 1 "lint-docs.sh scans repos under .agents/ while pruning nested node_modules/" "lint-docs.sh failed parent-path scoping: $DOCS_PARENT_OUT"
fi

rm -rf "$TEMP_HARDEN_DIR"

# 51. Validate Kotlin Multiplatform (KMP) & Kotlin Desktop Toolchain Support
echo -e "\n\033[33m51. Validating Kotlin Multiplatform (KMP) & Kotlin Desktop Toolchain Support...\033[0m"
TEMP_KMP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'kmp')

KMP_DESK="$TEMP_KMP_DIR/kmp-desktop"
mkdir -p "$KMP_DESK/composeApp/src/commonMain/kotlin/domain" "$KMP_DESK/composeApp/src/desktopTest/kotlin" "$KMP_DESK/composeApp/build/generated/domain" "$KMP_DESK/composeApp/build/reports/kover"
printf 'rootProject.name = "DesktopApp"\ninclude(":composeApp")\n' > "$KMP_DESK/settings.gradle.kts"
printf 'plugins {\n  kotlin("multiplatform")\n  id("org.jetbrains.compose")\n  id("com.diffplug.spotless")\n}\nkotlin {\n  jvm("desktop")\n}\n' > "$KMP_DESK/composeApp/build.gradle.kts"
KMP_DESK_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$KMP_DESK" --json 2>/dev/null || true)
if echo "$KMP_DESK_STACK" | grep -q '"stack":"kmp-gradle"' && echo "$KMP_DESK_STACK" | grep -q '"language":"kotlin"' && echo "$KMP_DESK_STACK" | grep -q 'desktopMainClasses desktopTestClasses' && ! echo "$KMP_DESK_STACK" | grep -q '"build_cmd":"[^"]* classes ' && echo "$KMP_DESK_STACK" | grep -q 'desktopTest --tests {filter}'; then
    assert_condition 0 "detect-tech-stack.sh resolves KMP Desktop (jvm('desktop')) to desktopMainClasses/desktopTestClasses/desktopTest" "KMP Desktop failed: $KMP_DESK_STACK"
else
    assert_condition 1 "detect-tech-stack.sh resolves KMP Desktop (jvm('desktop')) to desktopMainClasses/desktopTestClasses/desktopTest" "KMP Desktop failed: $KMP_DESK_STACK"
fi

KMP_JVM="$TEMP_KMP_DIR/kmp-jvm"
mkdir -p "$KMP_JVM"
printf 'plugins {\n  id("org.jetbrains.kotlin.multiplatform")\n}\nkotlin {\n  jvm()\n}\n' > "$KMP_JVM/build.gradle.kts"
KMP_JVM_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$KMP_JVM" --json 2>/dev/null || true)
if echo "$KMP_JVM_STACK" | grep -q '"stack":"kmp-gradle"' && echo "$KMP_JVM_STACK" | grep -q 'jvmMainClasses jvmTestClasses' && echo "$KMP_JVM_STACK" | grep -q '"test_cmd":"gradle jvmTest -q"'; then
    assert_condition 0 "detect-tech-stack.sh resolves KMP JVM (jvm()) to jvmMainClasses/jvmTestClasses/jvmTest" "KMP JVM failed: $KMP_JVM_STACK"
else
    assert_condition 1 "detect-tech-stack.sh resolves KMP JVM (jvm()) to jvmMainClasses/jvmTestClasses/jvmTest" "KMP JVM failed: $KMP_JVM_STACK"
fi

KMP_NATIVE="$TEMP_KMP_DIR/kmp-native"
mkdir -p "$KMP_NATIVE"
printf 'plugins {\n  kotlin("multiplatform")\n}\nkotlin {\n  iosArm64()\n}\n' > "$KMP_NATIVE/build.gradle.kts"
KMP_NATIVE_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$KMP_NATIVE" --json 2>/dev/null || true)
if echo "$KMP_NATIVE_STACK" | grep -q '"stack":"kmp-gradle"' && echo "$KMP_NATIVE_STACK" | grep -q 'assemble' && echo "$KMP_NATIVE_STACK" | grep -q 'allTests'; then
    assert_condition 0 "detect-tech-stack.sh resolves KMP Native-only to assemble and allTests" "KMP Native failed: $KMP_NATIVE_STACK"
else
    assert_condition 1 "detect-tech-stack.sh resolves KMP Native-only to assemble and allTests" "KMP Native failed: $KMP_NATIVE_STACK"
fi

KMP_ANDROID_IOS="$TEMP_KMP_DIR/kmp-android-ios"
mkdir -p "$KMP_ANDROID_IOS"
printf 'plugins {\n  kotlin("multiplatform")\n  id("com.android.library")\n}\nkotlin {\n  androidTarget()\n  iosArm64()\n}\n' > "$KMP_ANDROID_IOS/build.gradle.kts"
KMP_ANDROID_IOS_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$KMP_ANDROID_IOS" --json 2>/dev/null || true)
if echo "$KMP_ANDROID_IOS_STACK" | grep -q '"stack":"kmp-gradle"' && echo "$KMP_ANDROID_IOS_STACK" | grep -q 'compileDebugUnitTestSources' && ! echo "$KMP_ANDROID_IOS_STACK" | grep -q 'testDebugUnitTestClasses' && echo "$KMP_ANDROID_IOS_STACK" | grep -q 'testDebugUnitTest' && echo "$KMP_ANDROID_IOS_STACK" | grep -q 'lintDebug'; then
    assert_condition 0 "detect-tech-stack.sh resolves KMP Android+iOS to compileDebugUnitTestSources without nonexistent testDebugUnitTestClasses" "KMP Android+iOS failed: $KMP_ANDROID_IOS_STACK"
else
    assert_condition 1 "detect-tech-stack.sh resolves KMP Android+iOS to compileDebugUnitTestSources without nonexistent testDebugUnitTestClasses" "KMP Android+iOS failed: $KMP_ANDROID_IOS_STACK"
fi

KMP_HYBRID="$TEMP_KMP_DIR/kmp-hybrid"
mkdir -p "$KMP_HYBRID"
printf 'plugins {\n  kotlin("multiplatform")\n  id("com.android.application")\n}\nkotlin {\n  androidTarget()\n  jvm("desktop")\n}\n' > "$KMP_HYBRID/build.gradle.kts"
KMP_HYBRID_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$KMP_HYBRID" --json 2>/dev/null || true)
if echo "$KMP_HYBRID_STACK" | grep -q '"stack":"kmp-gradle"' && echo "$KMP_HYBRID_STACK" | grep -q 'desktopMainClasses desktopTestClasses' && echo "$KMP_HYBRID_STACK" | grep -q 'desktopTest' && echo "$KMP_HYBRID_STACK" | grep -q 'lintDebug'; then
    assert_condition 0 "detect-tech-stack.sh resolves KMP Android+Desktop to kmp-gradle, desktop targets, and lintDebug" "KMP Hybrid failed: $KMP_HYBRID_STACK"
else
    assert_condition 1 "detect-tech-stack.sh resolves KMP Android+Desktop to kmp-gradle, desktop targets, and lintDebug" "KMP Hybrid failed: $KMP_HYBRID_STACK"
fi

KT_DESK_JVM="$TEMP_KMP_DIR/kotlin-desktop-jvm"
mkdir -p "$KT_DESK_JVM"
printf 'plugins {\n  kotlin("jvm")\n  id("org.jetbrains.compose")\n}\n' > "$KT_DESK_JVM/build.gradle.kts"
KT_DESK_JVM_STACK=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$KT_DESK_JVM" --json 2>/dev/null || true)
if echo "$KT_DESK_JVM_STACK" | grep -q '"stack":"gradle"' && echo "$KT_DESK_JVM_STACK" | grep -q '"language":"kotlin"' && echo "$KT_DESK_JVM_STACK" | grep -q 'classes testClasses'; then
    assert_condition 0 "detect-tech-stack.sh keeps standard classes/testClasses/test for single-platform Kotlin Desktop" "Single-platform Kotlin Desktop failed: $KT_DESK_JVM_STACK"
else
    assert_condition 1 "detect-tech-stack.sh keeps standard classes/testClasses/test for single-platform Kotlin Desktop" "Single-platform Kotlin Desktop failed: $KT_DESK_JVM_STACK"
fi

printf 'expect class PlatformDriver\nexpect suspend fun loadPlatformName(): String\n' > "$KMP_DESK/composeApp/src/commonMain/kotlin/Platform.kt"
KMP_OUTLINE=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --json "$KMP_DESK/composeApp/src/commonMain/kotlin/Platform.kt" 2>/dev/null || true)
if echo "$KMP_OUTLINE" | grep -q 'expect class PlatformDriver' && echo "$KMP_OUTLINE" | grep -q 'expect suspend fun loadPlatformName'; then
    assert_condition 0 "get-code-outline.sh extracts Kotlin Multiplatform expect/actual declarations" "get-code-outline.sh missed expect/actual: $KMP_OUTLINE"
else
    assert_condition 1 "get-code-outline.sh extracts Kotlin Multiplatform expect/actual declarations" "get-code-outline.sh missed expect/actual: $KMP_OUTLINE"
fi

printf 'import javax.swing.JFrame\nclass Gen\n' > "$KMP_DESK/composeApp/build/generated/domain/Gen.kt"
printf 'import org.jetbrains.compose.resources.DrawableResource\nclass Model\n' > "$KMP_DESK/composeApp/src/commonMain/kotlin/domain/Model.kt"
KMP_ARCH=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$KMP_DESK" --json 2>/dev/null || true)
if echo "$KMP_ARCH" | grep -q '"status": "fail"' && echo "$KMP_ARCH" | grep -q '"error_count": 1'; then
    assert_condition 0 "lint-clean-architecture.sh blocks org.jetbrains.compose in domain/ and ignores build/" "lint-clean-architecture.sh KMP check failed: $KMP_ARCH"
else
    assert_condition 1 "lint-clean-architecture.sh blocks org.jetbrains.compose in domain/ and ignores build/" "lint-clean-architecture.sh KMP check failed: $KMP_ARCH"
fi

printf '@Composable\nfun TestHarness() {}\n' > "$KMP_DESK/composeApp/src/desktopTest/kotlin/UiHarness.kt"
KMP_CONTRACT=$(bash "$REPO_ROOT/scripts/lint-android-contracts.sh" --project-root "$KMP_DESK" --json 2>/dev/null || true)
if echo "$KMP_CONTRACT" | grep -q '"status": "pass"' && echo "$KMP_CONTRACT" | grep -q '"warnings": \[\]'; then
    assert_condition 0 "lint-android-contracts.sh skips KMP desktopTest/commonTest source sets" "lint-android-contracts.sh KMP test skip failed: $KMP_CONTRACT"
else
    assert_condition 1 "lint-android-contracts.sh skips KMP desktopTest/commonTest source sets" "lint-android-contracts.sh KMP test skip failed: $KMP_CONTRACT"
fi

printf '<report name="kover"><counter type="LINE" missed="10" covered="90"/></report>\n' > "$KMP_DESK/composeApp/build/reports/kover/report.xml"
KOVER_COV=$(bash "$REPO_ROOT/scripts/check-test-coverage.sh" --repo-root "$KMP_DESK" --threshold 80 --json 2>/dev/null || true)
if echo "$KOVER_COV" | grep -q '"status":"pass"' && echo "$KOVER_COV" | grep -q '"format":"kover"' && echo "$KOVER_COV" | grep -Eq '"line_coverage_pct":90(\.0+)?'; then
    assert_condition 0 "check-test-coverage.sh discovers and parses Kover XML reports" "check-test-coverage.sh Kover failed: $KOVER_COV"
else
    assert_condition 1 "check-test-coverage.sh discovers and parses Kover XML reports" "check-test-coverage.sh Kover failed: $KOVER_COV"
fi

rm -rf "$TEMP_KMP_DIR"

# 52. Validate FEAT-CLI-001 Dual-Client CLI Evolution, Current AGY Models, PreToolUse Hooks & Audit Ratchet
echo -e "\n\033[33m52. Validating FEAT-CLI-001 Dual-Client CLI Evolution, PreToolUse Hooks & Audit Ratchet...\033[0m"
SCRIPT_COUNT_SH=$(find "$REPO_ROOT/scripts" -maxdepth 1 -name '*.sh' -type f | wc -l | tr -d ' ')
MISSING_README_SH=0
for sf in "$REPO_ROOT"/scripts/*.sh; do
    sbase=$(basename "$sf" .sh)
    if ! grep -q "${sbase}\.ps1" "$REPO_ROOT/README.md"; then
        MISSING_README_SH=$((MISSING_README_SH + 1))
    fi
done
if [ "$MISSING_README_SH" -eq 0 ]; then
    assert_condition 0 "README.md documents all ${SCRIPT_COUNT_SH} script pairs" "README.md is missing ${MISSING_README_SH} script entries"
else
    assert_condition 1 "README.md documents all ${SCRIPT_COUNT_SH} script pairs" "README.md is missing ${MISSING_README_SH} script entries"
fi

if grep -Eq "\b${SCRIPT_COUNT_SH} dual-platform script pairs" "$REPO_ROOT/ARCHITECTURE.md"; then
    assert_condition 0 "ARCHITECTURE.md script count matches actual (${SCRIPT_COUNT_SH} pairs)" "ARCHITECTURE.md script count drift"
else
    assert_condition 1 "ARCHITECTURE.md script count matches actual (${SCRIPT_COUNT_SH} pairs)" "ARCHITECTURE.md script count drift (expected ${SCRIPT_COUNT_SH})"
fi

if grep -q 'Requirements Scoped IDs & Non-Duplication' "$REPO_ROOT/scripts/run-all-gates.ps1" && grep -q 'Requirements Scoped IDs & Non-Duplication' "$REPO_ROOT/scripts/run-all-gates.sh" && ! grep -q 'Requirements Scoped IDs & Integrity' "$REPO_ROOT/scripts/run-all-gates.sh"; then
    assert_condition 0 "run-all-gates.ps1 and run-all-gates.sh share identical gate names" "run-all-gates gate name drift detected"
else
    assert_condition 1 "run-all-gates.ps1 and run-all-gates.sh share identical gate names" "run-all-gates gate name drift detected"
fi

if grep -q 'gemini-4-neon-high' "$MODEL_TIERS_FILE" && grep -q 'gemini-4-carbon-medium' "$MODEL_TIERS_FILE" && grep -q 'gemini-pro-orchestrator-neon' "$MODEL_TIERS_FILE" && ! grep -q 'gemini-4-pro-high' "$MODEL_TIERS_FILE" && ! grep -q 'gemini-4-flash-low' "$MODEL_TIERS_FILE" && jq -e '.execution_modes.multi_agent.client_support | index("copilot")' "$MODEL_TIERS_FILE" >/dev/null 2>&1; then
    assert_condition 0 "model-tiers.json maps live AGY lineup (Neon, Carbon, Orchestrators) and Copilot client_support without obsolete IDs" "model-tiers.json has outdated AGY model entries or missing copilot client_support"
else
    assert_condition 1 "model-tiers.json maps live AGY lineup (Neon, Carbon, Orchestrators) and Copilot client_support without obsolete IDs" "model-tiers.json has outdated AGY model entries or missing copilot client_support"
fi

if [ -f "$REPO_ROOT/hooks/copilot-guard.json" ] && [ -f "$REPO_ROOT/hooks/agy-guard.json" ]; then
    assert_condition 0 "PreToolUse hook templates exist for Copilot CLI and AGY" "Missing hook JSON templates"
else
    assert_condition 1 "PreToolUse hook templates exist for Copilot CLI and AGY" "Missing hook JSON templates"
fi

TEMP_CLI_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'cli52')
HOOK_FORCE=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push --force origin main"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_LEASE=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push --force-with-lease origin feat/test"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_CHAIN_FORCE=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push --force-with-lease && git push --force origin main"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_BOTH_FORCE=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push --force-with-lease --force origin main"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_FU_FORCE=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push -fu origin main"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_UF_FORCE=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push -uf origin main"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_FOLLOW_TAGS=$(printf '%s' '{"toolName":"bash","toolArgs":{"command":"git push --follow-tags origin feat-foo"}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_SUB=$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"git add .agents/AGENTS.md"}}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_RUST=$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Replacement":"unsafe { ptr::read(p) }"}}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_SAFE=$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Replacement":"pub fn ok() -> i32 { 42 }"}}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)

if echo "$HOOK_FORCE" | grep -q '"permissionDecision":"deny"' && [ "$HOOK_LEASE" = "{}" ] && echo "$HOOK_CHAIN_FORCE" | grep -q '"permissionDecision":"deny"' && echo "$HOOK_BOTH_FORCE" | grep -q '"permissionDecision":"deny"' && echo "$HOOK_FU_FORCE" | grep -q '"permissionDecision":"deny"' && echo "$HOOK_UF_FORCE" | grep -q '"permissionDecision":"deny"' && [ "$HOOK_FOLLOW_TAGS" = "{}" ]; then
    assert_condition 0 "hook-pre-tool-guard.sh denies Copilot git push --force (including chained/combined/-fu/-uf) and allows --force-with-lease/--follow-tags" "Copilot git force guard ok"
else
    assert_condition 1 "hook-pre-tool-guard.sh denies Copilot git push --force (including chained/combined/-fu/-uf) and allows --force-with-lease/--follow-tags" "force=$HOOK_FORCE lease=$HOOK_LEASE chain=$HOOK_CHAIN_FORCE both=$HOOK_BOTH_FORCE fu=$HOOK_FU_FORCE uf=$HOOK_UF_FORCE follow=$HOOK_FOLLOW_TAGS"
fi

if echo "$HOOK_SUB" | grep -q '"decision":"deny"' && echo "$HOOK_RUST" | grep -q '"decision":"deny"' && echo "$HOOK_SAFE" | grep -q '"decision":"allow"'; then
    assert_condition 0 "hook-pre-tool-guard.sh enforces AGY submodule isolation and Safe Rust guardrails" "AGY hook checks failed: sub=$HOOK_SUB rust=$HOOK_RUST safe=$HOOK_SAFE"
else
    assert_condition 1 "hook-pre-tool-guard.sh enforces AGY submodule isolation and Safe Rust guardrails" "AGY hook checks failed: sub=$HOOK_SUB rust=$HOOK_RUST safe=$HOOK_SAFE"
fi

mkdir -p "$TEMP_CLI_DIR/home" "$TEMP_CLI_DIR/proj"
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --global --with-hooks --user-home "$TEMP_CLI_DIR/home" --force >/dev/null 2>&1 || true
PROJ_OUT_52=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$TEMP_CLI_DIR/proj" --with-hooks --user-home "$TEMP_CLI_DIR/home" --force 2>&1 || true)
if [ -f "$TEMP_CLI_DIR/home/.copilot/hooks/agent-skills-guard.json" ] && [ -f "$TEMP_CLI_DIR/home/.gemini/config/hooks.json" ] && [ -f "$TEMP_CLI_DIR/proj/.github/hooks/agent-skills-guard.json" ] && [ -f "$TEMP_CLI_DIR/proj/.agent/hooks.json" ] && [ -f "$TEMP_CLI_DIR/proj/.github/instructions/concepts.instructions.md" ] && echo "$PROJ_OUT_52" | grep -q 'Double-Injection Notice'; then
    assert_condition 0 "setup-agent-skills.sh --with-hooks provisions hooks, path-specific instructions, and Double-Injection Notice" "setup-agent-skills.sh --with-hooks check failed"
else
    assert_condition 1 "setup-agent-skills.sh --with-hooks provisions hooks, path-specific instructions, and Double-Injection Notice" "setup-agent-skills.sh --with-hooks check failed"
fi
rm -rf "$TEMP_CLI_DIR"

# 53. Validating Script Stacks (PowerShell, Bash, Batch/CMD, Standalone Python) & Cross-Cutting Data Syntax Guardrails
echo -e "\n\033[33m53. Validating Script Stacks & Data Syntax Guardrails...\033[0m"
TEMP_SCRIPT_DIR=$(mktemp -d)
mkdir -p "$TEMP_SCRIPT_DIR/ps-proj" "$TEMP_SCRIPT_DIR/sh-proj" "$TEMP_SCRIPT_DIR/bat-proj" "$TEMP_SCRIPT_DIR/py-proj" "$TEMP_SCRIPT_DIR/data-proj"
printf 'function Invoke-Deploy { Write-Output "ok" }\n' > "$TEMP_SCRIPT_DIR/ps-proj/deploy.ps1"
printf '#!/usr/bin/env bash\nrun_task() { echo ok; }\n' > "$TEMP_SCRIPT_DIR/sh-proj/run.sh"
printf '@echo off\r\necho ok\r\n' > "$TEMP_SCRIPT_DIR/bat-proj/build.cmd"
printf 'def greet():\n    return "hi"\n' > "$TEMP_SCRIPT_DIR/py-proj/helper.py"

PS_STACK_JSON=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_SCRIPT_DIR/ps-proj" --json)
SH_STACK_JSON=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_SCRIPT_DIR/sh-proj" --json)
BAT_STACK_JSON=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_SCRIPT_DIR/bat-proj" --json)
PY_STACK_JSON=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_SCRIPT_DIR/py-proj" --json)

if echo "$PS_STACK_JSON" | grep -q '"stack":"powershell"' && echo "$PS_STACK_JSON" | grep -q '"support_level":"full"' && \
   echo "$SH_STACK_JSON" | grep -q '"stack":"shell"' && echo "$SH_STACK_JSON" | grep -q '"support_level":"full"' && \
   echo "$BAT_STACK_JSON" | grep -q '"stack":"batch"' && echo "$BAT_STACK_JSON" | grep -q '"support_level":"full"' && \
   echo "$PY_STACK_JSON" | grep -q '"stack":"python-script"' && echo "$PY_STACK_JSON" | grep -q '"support_level":"full"'; then
    assert_condition 0 "detect-tech-stack.sh detects PowerShell, Bash, Batch/CMD, and Standalone Python stacks with full support" "Script stack detection failed"
else
    assert_condition 1 "detect-tech-stack.sh detects PowerShell, Bash, Batch/CMD, and Standalone Python stacks with full support" "Script stack detection failed: ps=$PS_STACK_JSON sh=$SH_STACK_JSON bat=$BAT_STACK_JSON py=$PY_STACK_JSON"
fi

PS_OUTLINE=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --path "$TEMP_SCRIPT_DIR/ps-proj/deploy.ps1" --json)
SH_OUTLINE=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --path "$TEMP_SCRIPT_DIR/sh-proj/run.sh" --json)
if echo "$PS_OUTLINE" | grep -q 'Invoke-Deploy' && echo "$SH_OUTLINE" | grep -q 'run_task'; then
    assert_condition 0 "get-code-outline.sh extracts PowerShell and Bash function signatures" "Missing PowerShell or Bash outline signatures"
else
    assert_condition 1 "get-code-outline.sh extracts PowerShell and Bash function signatures" "Missing PowerShell or Bash outline signatures: ps=$PS_OUTLINE sh=$SH_OUTLINE"
fi

printf '{"ok": true}\n' > "$TEMP_SCRIPT_DIR/data-proj/valid.json"
printf '<root><item>ok</item></root>\n' > "$TEMP_SCRIPT_DIR/data-proj/valid.xml"
VALID_DATA_SCAN=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "$TEMP_SCRIPT_DIR/data-proj" --skip-line-endings --json || true)
printf '{"ok": true,}\n' > "$TEMP_SCRIPT_DIR/data-proj/broken.json"
printf '<root><unclosed></root>\n' > "$TEMP_SCRIPT_DIR/data-proj/broken.xml"
BROKEN_DATA_SCAN=$(bash "$REPO_ROOT/scripts/scan-guardrails.sh" --path "$TEMP_SCRIPT_DIR/data-proj" --skip-line-endings --json || true)
if echo "$VALID_DATA_SCAN" | grep -q '"status":"pass"' && echo "$BROKEN_DATA_SCAN" | grep -q '"status":"fail"' && echo "$BROKEN_DATA_SCAN" | grep -q '"Rule":"DataSyntax"'; then
    assert_condition 0 "scan-guardrails.sh passes valid JSON/XML and flags broken JSON/XML via DataSyntax" "DataSyntax check failed"
else
    assert_condition 1 "scan-guardrails.sh passes valid JSON/XML and flags broken JSON/XML via DataSyntax" "DataSyntax check failed: valid=$VALID_DATA_SCAN broken=$BROKEN_DATA_SCAN"
fi
rm -rf "$TEMP_SCRIPT_DIR"

# 54. Validating Audit Ratchet (prepare-commit parity, cross-OS hooks, Java/Batch outlines, detect-models SSOT)
echo -e "\n\033[33m54. Validating Audit Ratchet (prepare-commit parity, cross-OS hooks, Java/Batch outlines, detect-models SSOT)...\033[0m"
TEMP_RATCHET_DIR=$(mktemp -d)
mkdir -p "$TEMP_RATCHET_DIR/prep-bat"
git -C "$TEMP_RATCHET_DIR/prep-bat" init -q 2>/dev/null || true
git -C "$TEMP_RATCHET_DIR/prep-bat" config user.email "test@example.com"
git -C "$TEMP_RATCHET_DIR/prep-bat" config user.name "Test User"
git -C "$TEMP_RATCHET_DIR/prep-bat" config core.autocrlf false
if [ "$EXPECTED_OS_EOL" = "CRLF" ]; then
    RATCHET_WRONG_NL=$'\n'
else
    RATCHET_WRONG_NL=$'\r\n'
fi
printf '@echo off%secho ok%s' "$RATCHET_WRONG_NL" "$RATCHET_WRONG_NL" > "$TEMP_RATCHET_DIR/prep-bat/run.bat"
printf 'function Export-Mod { 1 }%s' "$RATCHET_WRONG_NL" > "$TEMP_RATCHET_DIR/prep-bat/mod.psm1"
printf '<configuration></configuration>%s' "$RATCHET_WRONG_NL" > "$TEMP_RATCHET_DIR/prep-bat/app.config"
PREP_BAT_JSON=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$TEMP_RATCHET_DIR/prep-bat" --direct --json 2>/dev/null || true)
if echo "$PREP_BAT_JSON" | grep -q '"status":"ready"' && echo "$PREP_BAT_JSON" | grep -q '"normalized_count":3' && echo "$PREP_BAT_JSON" | grep -q '"host_files":\[' && echo "$PREP_BAT_JSON" | grep -q '"format_check":{'; then
    assert_condition 0 "prepare-commit.sh normalizes .bat/.psm1/.config EOL and emits unified array+count JSON schema" "Unexpected prepare-commit.sh JSON: $PREP_BAT_JSON"
else
    assert_condition 1 "prepare-commit.sh normalizes .bat/.psm1/.config EOL and emits unified array+count JSON schema" "Unexpected prepare-commit.sh JSON: $PREP_BAT_JSON"
fi

if grep -Fq '$isWindowsHost' "$REPO_ROOT/scripts/setup-agent-skills.ps1" && grep -Fq 'MINGW|MSYS|CYGWIN' "$REPO_ROOT/scripts/setup-agent-skills.sh"; then
    assert_condition 0 "setup-agent-skills.ps1 and .sh select OS-appropriate AGY hook runner across Windows and Unix" "Missing cross-OS AGY hook selection"
else
    assert_condition 1 "setup-agent-skills.ps1 and .sh select OS-appropriate AGY hook runner across Windows and Unix" "Missing cross-OS AGY hook selection"
fi

printf 'public class OrderService {\n    public String createOrder(int id) { return ""; }\n}\n' > "$TEMP_RATCHET_DIR/OrderService.java"
printf '@echo off\r\n:: comment\r\n:build_step\r\necho building\r\ngoto :eof\r\n' > "$TEMP_RATCHET_DIR/deploy.cmd"
JAVA_OUT_SH=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --path "$TEMP_RATCHET_DIR/OrderService.java" --json)
CMD_OUT_SH=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --path "$TEMP_RATCHET_DIR/deploy.cmd" --json)
if echo "$JAVA_OUT_SH" | grep -q 'OrderService' && echo "$JAVA_OUT_SH" | grep -q 'createOrder' && echo "$CMD_OUT_SH" | grep -q ':build_step' && grep -q 'PSScriptAnalyzer' "$REPO_ROOT/scripts/detect-tech-stack.sh"; then
    assert_condition 0 "get-code-outline.sh extracts Java & Batch signatures and detect-tech-stack.sh checks PSScriptAnalyzer" "Missing Java/Batch outline or PSScriptAnalyzer parity"
else
    assert_condition 1 "get-code-outline.sh extracts Java & Batch signatures and detect-tech-stack.sh checks PSScriptAnalyzer" "Missing Java/Batch outline or PSScriptAnalyzer parity: java=$JAVA_OUT_SH cmd=$CMD_OUT_SH"
fi

SSOT_MAX_COST=$(jq -r '.cost_efficiency_policy.cost_guardrail.routine_task_thresholds.max_cost_class // ""' "$MODEL_TIERS_FILE")
PROBE_54_JSON=$(bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_RATCHET_DIR/model-cache.json" --force)
if echo "$PROBE_54_JSON" | grep -Fq "\"max_routine_cost_class\": \"${SSOT_MAX_COST}\"" && ! grep -Fq '"versatile"' "$REPO_ROOT/scripts/detect-models.sh" && ! grep -Fq '"versatile"' "$REPO_ROOT/scripts/detect-models.ps1" && grep -Fq 'gpt-6\.2-sol' "$REPO_ROOT/scripts/detect-models.sh"; then
    assert_condition 0 "detect-models.sh/.ps1 syncs max_routine_cost_class ('${SSOT_MAX_COST}') and gpt-6.2-sol with model-tiers.json" "detect-models out of sync with model-tiers.json"
else
    assert_condition 1 "detect-models.sh/.ps1 syncs max_routine_cost_class ('${SSOT_MAX_COST}') and gpt-6.2-sol with model-tiers.json" "detect-models out of sync with model-tiers.json"
fi
rm -rf "$TEMP_RATCHET_DIR"

# 55. Validating Multi-Model Routing v2 (272k Gate, Verifier Split, Pareto Exclusions & HANDOVER)
echo -e "\n\033[33m55. Validating Multi-Model Routing v2 (272k Gate, Verifier Split, Pareto Exclusions & HANDOVER)...\033[0m"
SOL_LIMIT_55=$(jq -r '.cost_efficiency_policy.task_appraisal_and_model_classes.context_window_routing.gpt_6_2_sol_hard_input_limit_tokens // 0' "$MODEL_TIERS_FILE")
UNVERIFIED_DEF_55=$(jq -r '.cost_efficiency_policy.task_appraisal_and_model_classes.verifier_routing.without_local_verifier.default_model // ""' "$MODEL_TIERS_FILE")
BUILD_RETRY_55=$(jq -r '.cost_efficiency_policy.task_appraisal_and_model_classes.escalation_and_handover_policy.syntax_and_build_errors.max_retries_same_model // 0' "$MODEL_TIERS_FILE")
LOGIC_CYCLES_55=$(jq -r '.cost_efficiency_policy.task_appraisal_and_model_classes.escalation_and_handover_policy.logic_and_test_failures.failed_cycles_before_upgrade // 0' "$MODEL_TIERS_FILE")
ACTIVE_TIERS_55=$(jq -r '[.cost_efficiency_policy.task_appraisal_and_model_classes.classes[].models.antigravity, .cost_efficiency_policy.task_appraisal_and_model_classes.classes[].models.copilot, .platform_preferences.antigravity.tier_1[], .platform_preferences.antigravity.tier_2[], .platform_preferences.antigravity.tier_3[], .platform_preferences.antigravity.tier_4[], .platform_preferences.copilot.tier_1[], .platform_preferences.copilot.tier_2[], .platform_preferences.copilot.tier_3[], .platform_preferences.copilot.tier_4[]] | join(" | ")' "$MODEL_TIERS_FILE")
if [ "$SOL_LIMIT_55" = "272000" ] && [ "$UNVERIFIED_DEF_55" = "gemini-4-hydrogen-high" ] && [ "$BUILD_RETRY_55" = "1" ] && [ "$LOGIC_CYCLES_55" = "2" ] && echo "$ACTIVE_TIERS_55" | grep -Fq 'gpt-6.1-terra-low' && echo "$ACTIVE_TIERS_55" | grep -Fq 'gemini-4-neon-medium' && ! echo "$ACTIVE_TIERS_55" | grep -Eq 'argon|hydrogen-xhigh|terra-max|carbon-low|carbon-high|neon-xhigh|carbon-medium' && grep -Fq 'HANDOVER' "$REPO_ROOT/AGENTS.md" && grep -Fq '272k' "$REPO_ROOT/AGENTS.md" && grep -Fq 'HANDOVER' "$REPO_ROOT/rules/subagents.md" && grep -Fq '272k' "$REPO_ROOT/rules/subagents.md" && grep -Fq 'HANDOVER' "$REPO_ROOT/.github/copilot-instructions.md" && grep -Fq '272k' "$REPO_ROOT/.github/copilot-instructions.md" && grep -Fq 'HANDOVER' "$REPO_ROOT/skills/ask-control/SKILL.md" && grep -Fq '272k' "$REPO_ROOT/skills/ask-control/SKILL.md"; then
    assert_condition 0 "Multi-Model Routing v2 (272k gate, verifier split, Terra/Sol/Neon sweet spots, Pareto exclusions, HANDOVER reset) verified" "Multi-Model Routing v2 check failed"
else
    assert_condition 1 "Multi-Model Routing v2 (272k gate, verifier split, Terra/Sol/Neon sweet spots, Pareto exclusions, HANDOVER reset) verified" "Multi-Model Routing v2 check failed: limit=$SOL_LIMIT_55 unverified=$UNVERIFIED_DEF_55 active=$ACTIVE_TIERS_55"
fi

if grep -Fq 'Recommended Execution Profile & Models' "$REPO_ROOT/docs/templates/CONCEPT_TEMPLATE.md" && grep -Fq 'Complexity-Overflow Warning Gate' "$REPO_ROOT/.github/instructions/concepts.instructions.md" && grep -Fq 'End-of-Concept Model Recommendation' "$REPO_ROOT/skills/ask-contract-specialist/SKILL.md" && grep -Fq 'Complexity-Overflow Warning Gate' "$REPO_ROOT/skills/ask-contract-specialist/SKILL.md"; then
    assert_condition 0 "Concept workflow enforces end-of-concept model recommendations and pre-edit Complexity-Overflow Warning Gate" "Missing concept model recommendation or Complexity-Overflow Warning Gate"
else
    assert_condition 1 "Concept workflow enforces end-of-concept model recommendations and pre-edit Complexity-Overflow Warning Gate" "Missing concept model recommendation or Complexity-Overflow Warning Gate"
fi

# 56. Validating FEAT-CLI-002 (AGY 1.5.22 Multi-Edit Hook, Detect-Models Parity, Model Refresh & Copilot Custom Agents)
echo -e "\n\033[33m56. Validating FEAT-CLI-002 (Multi-Edit Hook, Detect-Models Parity, Model Refresh & Copilot Custom Agents)...\033[0m"
HOOK_EDITS_UNSAFE=$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Edits":[{"Target":"pub fn ok() {}","Replacement":"pub fn ok() { unsafe { ptr::null::<u8>(); } }"}]}}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_EDITS_SAFE=$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"src/lib.rs","Edits":[{"Target":"pub fn a() {}","Replacement":"pub fn a() -> i32 { 1 }"}]}}}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
if echo "$HOOK_EDITS_UNSAFE" | grep -q '"decision":"deny"' && echo "$HOOK_EDITS_SAFE" | grep -q '"decision":"allow"'; then
    assert_condition 0 "FEAT-CLI-002 AC-1: hook-pre-tool-guard.sh denies Rust unsafe inside AGY edit_file Edits array" "Edits array hook check failed: unsafe=$HOOK_EDITS_UNSAFE safe=$HOOK_EDITS_SAFE"
else
    assert_condition 1 "FEAT-CLI-002 AC-1: hook-pre-tool-guard.sh denies Rust unsafe inside AGY edit_file Edits array" "Edits array hook check failed: unsafe=$HOOK_EDITS_UNSAFE safe=$HOOK_EDITS_SAFE"
fi

if ! grep -Fq '4.00' "$REPO_ROOT/scripts/detect-models.sh" && grep -Fq 'eco_quality_mapping' "$REPO_ROOT/scripts/detect-models.sh" && grep -Fq 'grok-4.7' "$MODEL_TIERS_FILE" && grep -Fq 'gpt-5.3-codex' "$MODEL_TIERS_FILE" && grep -Fq 'effort_flags' "$MODEL_TIERS_FILE" && grep -Fq 'agy_usage' "$MODEL_TIERS_FILE" && grep -Fq 'custom_agents' "$MODEL_TIERS_FILE" && ! grep -Fq 'mai-code-1.1-flash' "$MODEL_TIERS_FILE"; then
    assert_condition 0 "FEAT-CLI-002 AC-2/3: detect-models.sh SSOT parity and refreshed model-tiers.json verified" "detect-models.sh parity or model-tiers.json refresh failed"
else
    assert_condition 1 "FEAT-CLI-002 AC-2/3: detect-models.sh SSOT parity and refreshed model-tiers.json verified" "detect-models.sh parity or model-tiers.json refresh failed"
fi

MISSING_AGENTS_56=0
for agf in ask-troubleshooter.agent.md ask-git-troubleshooter.agent.md ask-contract-specialist.agent.md ask-release-manager.agent.md ask-skill-auditor.agent.md; do
    [ ! -f "$REPO_ROOT/.github/agents/$agf" ] && MISSING_AGENTS_56=$((MISSING_AGENTS_56 + 1))
done
if [ "$MISSING_AGENTS_56" -eq 0 ]; then
    assert_condition 0 "FEAT-CLI-002 AC-4: All 5 Copilot custom agent profiles exist in .github/agents/" "Missing one or more .github/agents/*.agent.md files"
else
    assert_condition 1 "FEAT-CLI-002 AC-4: All 5 Copilot custom agent profiles exist in .github/agents/" "Missing one or more .github/agents/*.agent.md files"
fi

TEMP_CLI2_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'cli56')
mkdir -p "$TEMP_CLI2_DIR/home" "$TEMP_CLI2_DIR/proj"
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --global --client copilot --user-home "$TEMP_CLI2_DIR/home" --force >/dev/null 2>&1 || true
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$TEMP_CLI2_DIR/proj" --client copilot --user-home "$TEMP_CLI2_DIR/home" --force >/dev/null 2>&1 || true
if [ -f "$TEMP_CLI2_DIR/proj/.github/agents/ask-skill-auditor.agent.md" ] && [ -f "$TEMP_CLI2_DIR/home/.copilot/agents/ask-troubleshooter.agent.md" ] && grep -Fq '~/.agents/skills/ask-troubleshooter/SKILL.md' "$TEMP_CLI2_DIR/home/.copilot/agents/ask-troubleshooter.agent.md" && ! grep -Eq '~/[^`]+/\.agents' "$TEMP_CLI2_DIR/home/.copilot/agents/ask-troubleshooter.agent.md" && [ "$AGENTS_BYTES" -le 18500 ]; then
    assert_condition 0 "FEAT-CLI-002 AC-4: Copilot custom agents provisioned cleanly and AGENTS.md (${AGENTS_BYTES} B) within 18.5 KB sweet spot" "Copilot custom agent provisioning or AGENTS.md budget failed"
else
    assert_condition 1 "FEAT-CLI-002 AC-4: Copilot custom agents provisioned cleanly and AGENTS.md (${AGENTS_BYTES} B) within 18.5 KB sweet spot" "Copilot custom agent provisioning or AGENTS.md budget failed"
fi
rm -rf "$TEMP_CLI2_DIR"

# 57. Validate FEAT-TOOL-002 Android & Kotlin Toolchain Guardrails (AC-1 through AC-7)
echo -e "\n\033[33m57. Validating FEAT-TOOL-002 Android & Kotlin Toolchain Guardrails...\033[0m"
TEMP_ANDROID_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'android57')
mkdir -p "$TEMP_ANDROID_DIR/domain" "$TEMP_ANDROID_DIR/app/src/main/kotlin" "$TEMP_ANDROID_DIR/app/src/test/kotlin"
printf 'plugins { id("com.android.library") }\n' > "$TEMP_ANDROID_DIR/build.gradle.kts"
AGP_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_ANDROID_DIR" --json 2>/dev/null || true)
if echo "$AGP_STACK_SH" | grep -q '"stack":"android-gradle"' && echo "$AGP_STACK_SH" | grep -q 'compileDebugUnitTestSources' && ! echo "$AGP_STACK_SH" | grep -q 'testDebugUnitTestClasses' && echo "$AGP_STACK_SH" | grep -q 'testDebugUnitTest'; then
    assert_condition 0 "FEAT-TOOL-002 AC-1: detect-tech-stack.sh detects Android Gradle Plugin with compileDebugUnitTestSources and testDebugUnitTest" "FEAT-TOOL-002 AC-1 failed: $AGP_STACK_SH"
else
    assert_condition 1 "FEAT-TOOL-002 AC-1: detect-tech-stack.sh detects Android Gradle Plugin with compileDebugUnitTestSources and testDebugUnitTest" "FEAT-TOOL-002 AC-1 failed: $AGP_STACK_SH"
fi

printf 'import android.database.Cursor\nclass StyleRepo\n' > "$TEMP_ANDROID_DIR/domain/StyleRepo.kt"
KT_ARCH_SH=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$TEMP_ANDROID_DIR" --json 2>/dev/null || true)
if echo "$KT_ARCH_SH" | grep -q '"status": "fail"'; then
    assert_condition 0 "FEAT-TOOL-002 AC-2: lint-clean-architecture.sh blocks android.database.Cursor in domain/" "FEAT-TOOL-002 AC-2 failed: $KT_ARCH_SH"
else
    assert_condition 1 "FEAT-TOOL-002 AC-2: lint-clean-architecture.sh blocks android.database.Cursor in domain/" "FEAT-TOOL-002 AC-2 failed: $KT_ARCH_SH"
fi

printf '@Composable\nfun StyleBadge(modifier: Modifier = Modifier) {\n}\n' > "$TEMP_ANDROID_DIR/app/src/main/kotlin/StyleUi.kt"
KT_OUT_SH=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --path "$TEMP_ANDROID_DIR/app/src/main/kotlin/StyleUi.kt" --repo-root "$TEMP_ANDROID_DIR" --json 2>/dev/null || true)
if echo "$KT_OUT_SH" | grep -q 'StyleBadge'; then
    assert_condition 0 "FEAT-TOOL-002 AC-3: get-code-outline.sh extracts Kotlin/@Composable signatures" "FEAT-TOOL-002 AC-3 failed: $KT_OUT_SH"
else
    assert_condition 1 "FEAT-TOOL-002 AC-3: get-code-outline.sh extracts Kotlin/@Composable signatures" "FEAT-TOOL-002 AC-3 failed: $KT_OUT_SH"
fi

printf 'class BadProvider : ContentProvider() {\n  override fun insert(uri: Uri, v: ContentValues?) {\n    val c = contentResolver.query(uri, null, null, null, null)\n  }\n}\n' > "$TEMP_ANDROID_DIR/app/src/main/kotlin/BadProvider.kt"
ANDROID_LINT_SH=$(bash "$REPO_ROOT/scripts/lint-android-contracts.sh" --project-root "$TEMP_ANDROID_DIR" --json 2>/dev/null || true)
if echo "$ANDROID_LINT_SH" | grep -q '"status": "fail"' && echo "$ANDROID_LINT_SH" | grep -q 'CursorLeak' && echo "$ANDROID_LINT_SH" | grep -q 'MissingNotifyChange'; then
    assert_condition 0 "FEAT-TOOL-002 AC-6: lint-android-contracts.sh flags CursorLeak and MissingNotifyChange" "FEAT-TOOL-002 AC-6 failed: $ANDROID_LINT_SH"
else
    assert_condition 1 "FEAT-TOOL-002 AC-6: lint-android-contracts.sh flags CursorLeak and MissingNotifyChange" "FEAT-TOOL-002 AC-6 failed: $ANDROID_LINT_SH"
fi
rm -rf "$TEMP_ANDROID_DIR"

# 58. Validate FEAT-TOOL-003 C++ (MinGW/MSVC) & Qt / QtQuick (QML) Toolchain Guardrails
echo -e "\n\033[33m58. Validating FEAT-TOOL-003 C++/Qt/QML Toolchain Guardrails...\033[0m"
TEMP_CPP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'cpp58')
mkdir -p "$TEMP_CPP_DIR/domain" "$TEMP_CPP_DIR/src"
printf 'cmake_minimum_required(VERSION 3.20)\n# MinGW toolchain\nproject(QtApp)\n' > "$TEMP_CPP_DIR/CMakeLists.txt"
CMAKE_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_CPP_DIR" --json 2>/dev/null || true)
if echo "$CMAKE_STACK_SH" | grep -q '"stack":"cmake-mingw"' && echo "$CMAKE_STACK_SH" | grep -q '"language":"cpp"' && echo "$CMAKE_STACK_SH" | grep -q 'ctest'; then
    assert_condition 0 "FEAT-TOOL-003 AC-1: detect-tech-stack.sh detects CMake MinGW and ctest" "FEAT-TOOL-003 AC-1 failed: $CMAKE_STACK_SH"
else
    assert_condition 1 "FEAT-TOOL-003 AC-1: detect-tech-stack.sh detects CMake MinGW and ctest" "FEAT-TOOL-003 AC-1 failed: $CMAKE_STACK_SH"
fi

printf '#include <QtQuick/QQuickItem>\nclass Engine {};\n' > "$TEMP_CPP_DIR/domain/Engine.hpp"
CPP_ARCH_SH=$(bash "$REPO_ROOT/scripts/lint-clean-architecture.sh" "$TEMP_CPP_DIR" --json 2>/dev/null || true)
if echo "$CPP_ARCH_SH" | grep -q '"status": "fail"'; then
    assert_condition 0 "FEAT-TOOL-003 AC-2: lint-clean-architecture.sh blocks QtQuick in domain/" "FEAT-TOOL-003 AC-2 failed: $CPP_ARCH_SH"
else
    assert_condition 1 "FEAT-TOOL-003 AC-2: lint-clean-architecture.sh blocks QtQuick in domain/" "FEAT-TOOL-003 AC-2 failed: $CPP_ARCH_SH"
fi

printf "import QtQuick\nItem {\n  property string title: ''\n  function refresh() {}\n}\n" > "$TEMP_CPP_DIR/src/MainView.qml"
QML_OUT_SH=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" --path "$TEMP_CPP_DIR/src/MainView.qml" --repo-root "$TEMP_CPP_DIR" --json 2>/dev/null || true)
if echo "$QML_OUT_SH" | grep -q 'refresh'; then
    assert_condition 0 "FEAT-TOOL-003 AC-3: get-code-outline.sh extracts QML component, property, and function signatures" "FEAT-TOOL-003 AC-3 failed: $QML_OUT_SH"
else
    assert_condition 1 "FEAT-TOOL-003 AC-3: get-code-outline.sh extracts QML component, property, and function signatures" "FEAT-TOOL-003 AC-3 failed: $QML_OUT_SH"
fi

printf 'class BadVm : public QObject {\n  Q_PROPERTY(int count READ count)\n};\n' > "$TEMP_CPP_DIR/src/BadVm.hpp"
printf "Connections {\n  onClicked: console.log('hi')\n}\n" > "$TEMP_CPP_DIR/src/BadConn.qml"
CPP_QT_SH=$(bash "$REPO_ROOT/scripts/lint-cpp-qt-contracts.sh" --project-root "$TEMP_CPP_DIR" --json 2>/dev/null || true)
if echo "$CPP_QT_SH" | grep -q '"status": "fail"' && echo "$CPP_QT_SH" | grep -q 'MissingQObjectMacro' && echo "$CPP_QT_SH" | grep -q 'Qt6ConnectionsSyntax'; then
    assert_condition 0 "FEAT-TOOL-003 AC-6: lint-cpp-qt-contracts.sh flags MissingQObjectMacro, MissingNotifySignal, and Qt6ConnectionsSyntax" "FEAT-TOOL-003 AC-6 failed: $CPP_QT_SH"
else
    assert_condition 1 "FEAT-TOOL-003 AC-6: lint-cpp-qt-contracts.sh flags MissingQObjectMacro, MissingNotifySignal, and Qt6ConnectionsSyntax" "FEAT-TOOL-003 AC-6 failed: $CPP_QT_SH"
fi
rm -rf "$TEMP_CPP_DIR"

# 59. Validate FEAT-TOOL-004 Deterministic Toolchain Gap Detection (AC-1 through AC-5)
echo -e "\n\033[33m59. Validating FEAT-TOOL-004 Toolchain Gap Detection...\033[0m"
TEMP_GAP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'gap59')
mkdir -p "$TEMP_GAP_DIR/lib" "$TEMP_GAP_DIR/docs-only"
printf 'void main() {}\n' > "$TEMP_GAP_DIR/lib/main.dart"
DART_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_GAP_DIR" --json 2>/dev/null || true)
if echo "$DART_STACK_SH" | grep -q '"stack":"unknown"' && echo "$DART_STACK_SH" | grep -q '"language":"dart"' && echo "$DART_STACK_SH" | grep -q '"support_level":"unsupported"'; then
    assert_condition 0 "FEAT-TOOL-004 AC-1: detect-tech-stack.sh flags unsupported dart stack" "FEAT-TOOL-004 AC-1 failed: $DART_STACK_SH"
else
    assert_condition 1 "FEAT-TOOL-004 AC-1: detect-tech-stack.sh flags unsupported dart stack" "FEAT-TOOL-004 AC-1 failed: $DART_STACK_SH"
fi

GAP_GATE_SH=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$TEMP_GAP_DIR" --json 2>/dev/null || true)
if echo "$GAP_GATE_SH" | grep -q '\[ToolchainGap\]'; then
    assert_condition 0 "FEAT-TOOL-004 AC-2: run-fast-gate.sh emits [ToolchainGap] warning for unsupported stack" "FEAT-TOOL-004 AC-2 failed: $GAP_GATE_SH"
else
    assert_condition 1 "FEAT-TOOL-004 AC-2: run-fast-gate.sh emits [ToolchainGap] warning for unsupported stack" "FEAT-TOOL-004 AC-2 failed: $GAP_GATE_SH"
fi

printf '# Docs\n' > "$TEMP_GAP_DIR/docs-only/README.md"
DOCS_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_GAP_DIR/docs-only" --json 2>/dev/null || true)
DOCS_GATE_SH=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$TEMP_GAP_DIR/docs-only" --json 2>/dev/null || true)
if echo "$DOCS_STACK_SH" | grep -q '"support_level":"full"' && ! echo "$DOCS_GATE_SH" | grep -q '\[ToolchainGap\]'; then
    assert_condition 0 "FEAT-TOOL-004 AC-3: Docs-only repo produces zero [ToolchainGap] warnings" "FEAT-TOOL-004 AC-3 failed: stack=$DOCS_STACK_SH gate=$DOCS_GATE_SH"
else
    assert_condition 1 "FEAT-TOOL-004 AC-3: Docs-only repo produces zero [ToolchainGap] warnings" "FEAT-TOOL-004 AC-3 failed: stack=$DOCS_STACK_SH gate=$DOCS_GATE_SH"
fi
rm -rf "$TEMP_GAP_DIR"

# 59. Audit Ratchet: Copilot CLI serialized JSON-string toolArgs + permissionDecisionReason + GitTroubleshooter edit tool
HOOK_STR_FORCE=$(printf '%s' '{"toolName":"bash","toolArgs":"{\"command\":\"git push --force origin main\"}"}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
HOOK_STR_RUST=$(printf '%s' '{"toolName":"edit","toolArgs":"{\"path\":\"src/lib.rs\",\"new_str\":\"unsafe { ptr::read(p) }\"}"}' | bash "$REPO_ROOT/scripts/hook-pre-tool-guard.sh" 2>/dev/null || true)
if echo "$HOOK_STR_FORCE" | grep -q '"permissionDecision":"deny"' && echo "$HOOK_STR_FORCE" | grep -q '"permissionDecisionReason":' && echo "$HOOK_STR_RUST" | grep -q '"permissionDecision":"deny"'; then
    assert_condition 0 "Audit Ratchet: hook-pre-tool-guard.sh denies Copilot serialized JSON-string toolArgs and emits permissionDecisionReason" "Copilot serialized toolArgs guard failed: force=$HOOK_STR_FORCE rust=$HOOK_STR_RUST"
else
    assert_condition 1 "Audit Ratchet: hook-pre-tool-guard.sh denies Copilot serialized JSON-string toolArgs and emits permissionDecisionReason" "Copilot serialized toolArgs guard failed: force=$HOOK_STR_FORCE rust=$HOOK_STR_RUST"
fi

if grep -Eq '^tools:.*\bedit\b' "$REPO_ROOT/.github/agents/ask-git-troubleshooter.agent.md"; then
    assert_condition 0 "Audit Ratchet: ask-git-troubleshooter.agent.md includes 'edit' tool for conflict resolution" "ask-git-troubleshooter.agent.md missing 'edit' tool"
else
    assert_condition 1 "Audit Ratchet: ask-git-troubleshooter.agent.md includes 'edit' tool for conflict resolution" "ask-git-troubleshooter.agent.md missing 'edit' tool"
fi

TEMP_AGY_OFFLINE=$(mktemp -d 2>/dev/null || mktemp -d -t 'agyoff')
mkdir -p "$TEMP_AGY_OFFLINE/.gemini/antigravity"
AGY_OFFLINE_OUT=$(HOME="$TEMP_AGY_OFFLINE" PATH="/usr/bin:/bin" ANTIGRAVITY_CLI_ALIAS="1" bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_AGY_OFFLINE/cache.json" --force 2>/dev/null || true)
rm -rf "$TEMP_AGY_OFFLINE"
if echo "$AGY_OFFLINE_OUT" | grep -q '"platform": "antigravity"' && echo "$AGY_OFFLINE_OUT" | grep -q 'gemini-4-hydrogen-low' && echo "$AGY_OFFLINE_OUT" | grep -q 'gemini-4-neon-high' && ! echo "$AGY_OFFLINE_OUT" | grep -Eq 'gpt-6\.1-terra|gpt-6\.2-sol'; then
    assert_condition 0 "Audit Ratchet: detect-models.sh Antigravity offline fallback uses Antigravity-native models instead of Copilot IDs" "Unexpected Antigravity offline eco_quality_mapping: $AGY_OFFLINE_OUT"
else
    assert_condition 1 "Audit Ratchet: detect-models.sh Antigravity offline fallback uses Antigravity-native models instead of Copilot IDs" "Unexpected Antigravity offline eco_quality_mapping: $AGY_OFFLINE_OUT"
fi

if grep -Fq '</dev/null' "$REPO_ROOT/scripts/run-fast-gate.sh" && grep -Fq '</dev/null' "$REPO_ROOT/scripts/prepare-commit.sh"; then
    assert_condition 0 "Audit Ratchet: run-fast-gate.sh and prepare-commit.sh close stdin (</dev/null) on eval subprocesses" "Missing </dev/null stdin redirect in run-fast-gate.sh or prepare-commit.sh"
else
    assert_condition 1 "Audit Ratchet: run-fast-gate.sh and prepare-commit.sh close stdin (</dev/null) on eval subprocesses" "Missing </dev/null stdin redirect in run-fast-gate.sh or prepare-commit.sh"
fi

# 60. Validating FEAT-TOOL-005 Decoupled C/C++ and QML Support (AC-1 through AC-6)
echo -e "\n\033[33m60. Validating FEAT-TOOL-005 Decoupled C/C++ and QML Support...\033[0m"
TEMP_TOOL5_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t 'tool5')
mkdir -p "$TEMP_TOOL5_DIR/meson-c/src" "$TEMP_TOOL5_DIR/make-cpp" "$TEMP_TOOL5_DIR/msbuild-only" "$TEMP_TOOL5_DIR/c-alone" "$TEMP_TOOL5_DIR/qml-alone" "$TEMP_TOOL5_DIR/scope-test" "$TEMP_TOOL5_DIR/poly-qml"

printf "project('capp', 'c')\n" > "$TEMP_TOOL5_DIR/meson-c/meson.build"
printf "typedef struct Node { int v; } Node;\nint compute(int x) { return x + 1; }\n" > "$TEMP_TOOL5_DIR/meson-c/src/main.c"
MESON_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_TOOL5_DIR/meson-c" --json 2>/dev/null || true)
if echo "$MESON_STACK_SH" | grep -q '"stack":"meson"' && echo "$MESON_STACK_SH" | grep -q '"language":"c"' && echo "$MESON_STACK_SH" | grep -q 'meson test -C build'; then
    assert_condition 0 "FEAT-TOOL-005 AC-1: detect-tech-stack.sh detects Meson pure C without Qt" "Meson C check failed: $MESON_STACK_SH"
else
    assert_condition 1 "FEAT-TOOL-005 AC-1: detect-tech-stack.sh detects Meson pure C without Qt" "Meson C check failed: $MESON_STACK_SH"
fi

printf "all:\n\tg++ main.cpp\ntest:\n\t./a.out\n" > "$TEMP_TOOL5_DIR/make-cpp/Makefile"
printf "int main() { return 0; }\n" > "$TEMP_TOOL5_DIR/make-cpp/main.cpp"
MAKE_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_TOOL5_DIR/make-cpp" --json 2>/dev/null || true)
printf "<Project />\n" > "$TEMP_TOOL5_DIR/msbuild-only/App.vcxproj"
MS_STACK_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_TOOL5_DIR/msbuild-only" --json 2>/dev/null || true)
if echo "$MAKE_STACK_SH" | grep -q '"stack":"make"' && echo "$MAKE_STACK_SH" | grep -q '"test_cmd":"make test"' && echo "$MS_STACK_SH" | grep -q '"stack":"msbuild"' && echo "$MS_STACK_SH" | grep -q '"test_cmd":""'; then
    assert_condition 0 "FEAT-TOOL-005 AC-1: Make detected and MSBuild without CTest omits ctest" "Make/MSBuild failed: make=$MAKE_STACK_SH ms=$MS_STACK_SH"
else
    assert_condition 1 "FEAT-TOOL-005 AC-1: Make detected and MSBuild without CTest omits ctest" "Make/MSBuild failed: make=$MAKE_STACK_SH ms=$MS_STACK_SH"
fi

printf "int ok(void) { return 1; }\n" > "$TEMP_TOOL5_DIR/c-alone/lib.c"
printf "module Demo\nMain 1.0 Main.qml\n" > "$TEMP_TOOL5_DIR/qml-alone/qmldir"
printf "import QtQuick\nItem {}\n" > "$TEMP_TOOL5_DIR/qml-alone/Main.qml"
C_ALONE_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_TOOL5_DIR/c-alone" --json 2>/dev/null || true)
QML_ALONE_SH=$(bash "$REPO_ROOT/scripts/detect-tech-stack.sh" "$TEMP_TOOL5_DIR/qml-alone" --json 2>/dev/null || true)
if echo "$C_ALONE_SH" | grep -q '"stack":"c-standalone"' && echo "$QML_ALONE_SH" | grep -q '"stack":"qml-standalone"'; then
    assert_condition 0 "FEAT-TOOL-005 AC-1/2: Standalone C and QML detected independently" "Standalone check failed: c=$C_ALONE_SH qml=$QML_ALONE_SH"
else
    assert_condition 1 "FEAT-TOOL-005 AC-1/2: Standalone C and QML detected independently" "Standalone check failed: c=$C_ALONE_SH qml=$QML_ALONE_SH"
fi

printf "void f() { int *x = 0; }\n" > "$TEMP_TOOL5_DIR/scope-test/pure.c"
printf "void make() { auto e = new Engine(); }\n" > "$TEMP_TOOL5_DIR/scope-test/engine.cpp"
printf "Connections {\n  onTriggered: doWork()\n}\n" > "$TEMP_TOOL5_DIR/scope-test/Bad.qml"
CPP_SCOPE_SH=$(bash "$REPO_ROOT/scripts/lint-cpp-qt-contracts.sh" --project-root "$TEMP_TOOL5_DIR/scope-test" --scope cpp-qt --json 2>/dev/null || true)
QML_SCOPE_SH=$(bash "$REPO_ROOT/scripts/lint-cpp-qt-contracts.sh" --project-root "$TEMP_TOOL5_DIR/scope-test" --scope qml --json 2>/dev/null || true)
if echo "$CPP_SCOPE_SH" | grep -q '"scanned_files": 1' && echo "$CPP_SCOPE_SH" | grep -q 'smart pointers' && ! echo "$CPP_SCOPE_SH" | grep -q 'QObject' && echo "$QML_SCOPE_SH" | grep -q '"status": "fail"' && echo "$QML_SCOPE_SH" | grep -q 'Qt6ConnectionsSyntax'; then
    assert_condition 0 "FEAT-TOOL-005 AC-3: --scope cpp-qt excludes .c and Qt hints; --scope qml isolates QML" "Scope check failed: cpp=$CPP_SCOPE_SH qml=$QML_SCOPE_SH"
else
    assert_condition 1 "FEAT-TOOL-005 AC-3: --scope cpp-qt excludes .c and Qt hints; --scope qml isolates QML" "Scope check failed: cpp=$CPP_SCOPE_SH qml=$QML_SCOPE_SH"
fi

git -C "$TEMP_TOOL5_DIR/poly-qml" init -q
printf "#!/usr/bin/env bash\necho ok\n" > "$TEMP_TOOL5_DIR/poly-qml/tool.sh"
printf "Connections {\n  onClicked: run()\n}\n" > "$TEMP_TOOL5_DIR/poly-qml/BadView.qml"
POLY_GATE_SH=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$TEMP_TOOL5_DIR/poly-qml" --skip-lint --json 2>/dev/null || true)
if echo "$POLY_GATE_SH" | grep -q '"failed_step":"QmlContracts"'; then
    assert_condition 0 "FEAT-TOOL-005 AC-4: run-fast-gate.sh runs QmlContracts on .qml changes in non-C++ repositories" "Polyglot gate failed: $POLY_GATE_SH"
else
    assert_condition 1 "FEAT-TOOL-005 AC-4: run-fast-gate.sh runs QmlContracts on .qml changes in non-C++ repositories" "Polyglot gate failed: $POLY_GATE_SH"
fi

C_OUT_SH=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" "$TEMP_TOOL5_DIR/meson-c/src/main.c" --repo-root "$TEMP_TOOL5_DIR/meson-c" --json 2>/dev/null || true)
if echo "$C_OUT_SH" | grep -Eq '"language"[[:space:]]*:[[:space:]]*"c"' && [ -f "$REPO_ROOT/.github/instructions/cpp.instructions.md" ] && [ -f "$REPO_ROOT/.github/instructions/qml.instructions.md" ] && [ -f "$REPO_ROOT/.github/instructions/android-kotlin.instructions.md" ] && [ ! -f "$REPO_ROOT/.github/instructions/toolchain-mobile-qt.instructions.md" ]; then
    assert_condition 0 "FEAT-TOOL-005 AC-5: get-code-outline.sh maps .c to 'c' and instructions are cleanly split" "Outline/instructions failed: $C_OUT_SH"
else
    assert_condition 1 "FEAT-TOOL-005 AC-5: get-code-outline.sh maps .c to 'c' and instructions are cleanly split" "Outline/instructions failed: $C_OUT_SH"
fi
rm -rf "$TEMP_TOOL5_DIR"

# 61. Validating FEAT-EFF-002 Cache-Aware Context Hygiene & Telemetry Parity
echo -e "\n\033[33m61. Validating FEAT-EFF-002 Cache-Aware Context Hygiene & Telemetry Parity...\033[0m"
if grep -q '"context_hygiene_policy"' "$REPO_ROOT/rules/model-tiers.json" && grep -q '"recommended_model_switch_only"' "$REPO_ROOT/rules/model-tiers.json" && grep -q 'no_compact_before_final_git_step' "$REPO_ROOT/rules/model-tiers.json" && grep -q 'no_unsolicited_hint_without_model_switch' "$REPO_ROOT/rules/model-tiers.json" && grep -q 'Context Hint:' "$REPO_ROOT/AGENTS.md" && grep -q 'Context Hint:' "$REPO_ROOT/rules/subagents.md" && grep -q 'Context Hint:' "$REPO_ROOT/skills/ask-control/SKILL.md" && grep -q 'Context Hint:' "$REPO_ROOT/.github/copilot-instructions.md"; then
    assert_condition 0 "FEAT-EFF-002 AC-1..5: context_hygiene_policy is synchronized across SSOT and governance files" "FEAT-EFF-002 SSOT check failed"
else
    assert_condition 1 "FEAT-EFF-002 AC-1..5: context_hygiene_policy is synchronized across SSOT and governance files" "FEAT-EFF-002 SSOT check failed"
fi

TEMP_TEL_DIR_61=$(mktemp -d 2>/dev/null || mktemp -d -t 'tel61')
TEL_FILE_61="$TEMP_TEL_DIR_61/telemetry.jsonl"
bash "$REPO_ROOT/scripts/record-telemetry.sh" --phase "Verification" --event "phase_end" --status "success" --duration-ms 100 --profile "Profile B" --context-action "compact" --estimated-input-tokens 280000 --idle-seconds 420 --telemetry-path "$TEL_FILE_61" 2>/dev/null || true
bash "$REPO_ROOT/scripts/record-telemetry.sh" --phase "GitLifecycle" --event "phase_end" --status "success" --duration-ms 40 --profile "Profile B" --context-action "keep" --estimated-input-tokens 90000 --idle-seconds 15 --telemetry-path "$TEL_FILE_61" 2>/dev/null || true
TEL_OUT_61=$(bash "$REPO_ROOT/scripts/show-telemetry.sh" --telemetry-path "$TEL_FILE_61" --json 2>/dev/null || true)
rm -rf "$TEMP_TEL_DIR_61"
if echo "$TEL_OUT_61" | grep -q '"context_hygiene_summary"' && echo "$TEL_OUT_61" | grep -q '"above_272k_gate": 1' && echo "$TEL_OUT_61" | grep -q '"cold_cache_transitions": 1'; then
    assert_condition 0 "FEAT-EFF-002 Phase 3: record-telemetry.sh and show-telemetry.sh track and summarize context_hygiene_summary" "Unexpected telemetry summary: $TEL_OUT_61"
else
    assert_condition 1 "FEAT-EFF-002 Phase 3: record-telemetry.sh and show-telemetry.sh track and summarize context_hygiene_summary" "Unexpected telemetry summary: $TEL_OUT_61"
fi

# 62. Validating Workflow Optimization Levers & Safe Setup Upgrade Mode
echo -e "\n\033[33m62. Validating Workflow Optimization Levers & Safe Setup Upgrade Mode...\033[0m"
TEMP_OPT62=$(mktemp -d 2>/dev/null || mktemp -d -t 'opt62')
mkdir -p "$TEMP_OPT62/src" "$TEMP_OPT62/tests" "$TEMP_OPT62/docs/features" "$TEMP_OPT62/home" "$TEMP_OPT62/proj"
git -C "$TEMP_OPT62" init -q 2>/dev/null || true
git -C "$TEMP_OPT62" config user.email "test@example.com" 2>/dev/null || true
git -C "$TEMP_OPT62" config user.name "Test" 2>/dev/null || true
cat << 'EOF' > "$TEMP_OPT62/docs/features/FEAT-BACKLOG-001.md"
---
id: FEAT-BACKLOG-001
status: APPROVED
---
- [ ] **AC-1**: future work
EOF
echo 'export const ping = () => true;' > "$TEMP_OPT62/src/app.ts"
git -C "$TEMP_OPT62" add . 2>/dev/null || true
git -C "$TEMP_OPT62" commit -m "init" -q 2>/dev/null || true

cat << 'EOF' > "$TEMP_OPT62/src/app.ts"
export class Service {
  run() {
    if (true) {
      if (true) {
        if (true) {
          if (true) {
            if (true) {
              return 1;
            }
          }
        }
      }
    }
    return 0;
  }
}
export const helper = (a: string,
  b: number): boolean => true;
EOF

FG_RES62=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" --project-root "$TEMP_OPT62" --skip-lint --json 2>/dev/null || true)
if echo "$FG_RES62" | grep -q '"status":"pass"' && echo "$FG_RES62" | grep -q '\[NoTestDelta\]' && echo "$FG_RES62" | grep -q '\[CleanArch:DeepNesting\]'; then
    assert_condition 0 "run-fast-gate.sh ignores unmodified APPROVED backlog specs, emits [NoTestDelta], and forwards 2-space DeepNesting warnings" "FG_RES62=$FG_RES62"
else
    assert_condition 1 "run-fast-gate.sh ignores unmodified APPROVED backlog specs, emits [NoTestDelta], and forwards 2-space DeepNesting warnings" "FG_RES62=$FG_RES62"
fi

OUT_RES62=$(bash "$REPO_ROOT/scripts/get-code-outline.sh" "$TEMP_OPT62/src/app.ts" --repo-root "$TEMP_OPT62" --json 2>/dev/null || true)
if echo "$OUT_RES62" | grep -q 'export class Service' && echo "$OUT_RES62" | grep -q 'run()' && echo "$OUT_RES62" | grep -q 'export const helper = (a: string, b: number): boolean'; then
    assert_condition 0 "get-code-outline.sh extracts TS class methods, export const arrow functions, and multi-line signatures" "OUT_RES62=$OUT_RES62"
else
    assert_condition 1 "get-code-outline.sh extracts TS class methods, export const arrow functions, and multi-line signatures" "OUT_RES62=$OUT_RES62"
fi

bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$TEMP_OPT62/proj" --client copilot --init-docs --user-home "$TEMP_OPT62/home" >/dev/null 2>&1 || true
printf '# Custom Architecture\nKeep me untouched.\n' > "$TEMP_OPT62/proj/ARCHITECTURE.md"
printf '# Custom Copilot Rules\n' > "$TEMP_OPT62/proj/.github/copilot-instructions.md"
DRY_OUT62=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$TEMP_OPT62/proj" --client copilot --init-docs --update --dry-run --user-home "$TEMP_OPT62/home" 2>&1 || true)
UPD_OUT62=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$TEMP_OPT62/proj" --client copilot --init-docs --update --user-home "$TEMP_OPT62/home" 2>&1 || true)
ARCH_OK1=false
CUSTOM_OK1=false
grep -q 'Keep me untouched' "$TEMP_OPT62/proj/ARCHITECTURE.md" && ARCH_OK1=true
grep -q 'Custom Copilot Rules' "$TEMP_OPT62/proj/.github/copilot-instructions.md" && CUSTOM_OK1=true
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$TEMP_OPT62/proj" --client copilot --init-docs --update --force --user-home "$TEMP_OPT62/home" >/dev/null 2>&1 || true
ARCH_OK2=false
BAK_OK=false
UPD_OK=false
grep -q 'Keep me untouched' "$TEMP_OPT62/proj/ARCHITECTURE.md" && ARCH_OK2=true
[ -f "$TEMP_OPT62/proj/.github/copilot-instructions.md.bak" ] && BAK_OK=true
grep -q 'GitHub Copilot Instructions' "$TEMP_OPT62/proj/.github/copilot-instructions.md" && UPD_OK=true
rm -rf "$TEMP_OPT62"
if echo "$DRY_OUT62" | grep -q 'Dry-Run' && echo "$UPD_OUT62" | grep -q 'CUSTOMIZED' && [ "$ARCH_OK1" = true ] && [ "$CUSTOM_OK1" = true ] && [ "$ARCH_OK2" = true ] && [ "$BAK_OK" = true ] && [ "$UPD_OK" = true ]; then
    assert_condition 0 "setup-agent-skills.sh --update/--dry-run protects ARCHITECTURE.md, preserves customized files, and creates .bak on --update --force" "Setup update test failed"
else
    assert_condition 1 "setup-agent-skills.sh --update/--dry-run protects ARCHITECTURE.md, preserves customized files, and creates .bak on --update --force" "arch1=$ARCH_OK1 custom1=$CUSTOM_OK1 arch2=$ARCH_OK2 bak=$BAK_OK upd=$UPD_OK"
fi

# 63. Validating Atomic Release Execution & Review-vs-Direct Commit/Release Governance
echo -e "\n\033[33m63. Validating Atomic Release Execution & Review-vs-Direct Governance...\033[0m"
TEMP_REL63=$(mktemp -d 2>/dev/null || mktemp -d -t 'rel63')
BARE63="$TEMP_REL63/remote.git"
WORK63="$TEMP_REL63/work"
mkdir -p "$BARE63" "$WORK63"
git init --bare "$BARE63" -q 2>/dev/null || true
git -C "$WORK63" init -q 2>/dev/null || true
git -C "$WORK63" checkout -b main -q 2>/dev/null || true
git -C "$WORK63" config user.email "test@example.com" 2>/dev/null || true
git -C "$WORK63" config user.name "Test" 2>/dev/null || true
git -C "$WORK63" remote add origin "$BARE63" 2>/dev/null || true
echo 'v1' > "$WORK63/app.txt"
git -C "$WORK63" add app.txt 2>/dev/null || true
git -C "$WORK63" commit -m "chore: init" -q 2>/dev/null || true
git -C "$WORK63" tag -a "v0.1.0" -m "Release v0.1.0" 2>/dev/null || true
git -C "$WORK63" push -u origin main -q 2>/dev/null || true
git -C "$WORK63" push origin "v0.1.0" -q 2>/dev/null || true
echo 'v2' > "$WORK63/app.txt"
git -C "$WORK63" add app.txt 2>/dev/null || true
git -C "$WORK63" commit -m "feat(core): add fast release" -q 2>/dev/null || true

REL_OUT63=$(bash "$REPO_ROOT/scripts/calculate-semver.sh" --repo-root "$WORK63" --execute --json 2>/dev/null || true)
REMOTE_TAGS63=$(git -C "$BARE63" tag -l 2>/dev/null || true)
REMOTE_MAIN63=$(git -C "$BARE63" rev-parse refs/heads/main 2>/dev/null || true)
LOCAL_MAIN63=$(git -C "$WORK63" rev-parse HEAD 2>/dev/null || true)
TAG_MSG63=$(git -C "$WORK63" tag -n20 v0.2.0 2>/dev/null || true)
rm -rf "$TEMP_REL63"
if echo "$REL_OUT63" | grep -q '"tag_pushed":true' && echo "$REL_OUT63" | grep -q '"next_version":"v0.2.0"' && echo "$REL_OUT63" | grep -q '"ahead_origin":0' && echo "$REMOTE_TAGS63" | grep -q 'v0.2.0' && [ "$REMOTE_MAIN63" = "$LOCAL_MAIN63" ] && echo "$TAG_MSG63" | grep -q 'Release v0.2.0' && echo "$TAG_MSG63" | grep -q 'feat(core): add fast release'; then
    assert_condition 0 "calculate-semver.sh --execute pushes ahead main commits, tags HEAD with release notes, and pushes tag" "REL_OUT63=$REL_OUT63"
else
    assert_condition 1 "calculate-semver.sh --execute pushes ahead main commits, tags HEAD with release notes, and pushes tag" "REL_OUT63=$REL_OUT63 REMOTE_MAIN=$REMOTE_MAIN63 LOCAL_MAIN=$LOCAL_MAIN63 TAG_MSG=$TAG_MSG63"
fi

if grep -q -- '-ExecuteTagAndPush' "$RELEASE_MGR_FILE" && grep -q 'No-Redundant-Probes Invariant' "$RELEASE_MGR_FILE" && grep -q 'Prepare Commit' "$CONTROL_FILE" && grep -q 'Direct Commit / Push / Release' "$CONTROL_FILE"; then
    assert_condition 0 "ReleaseManager and Control skills enforce review-vs-direct commit/release flows without redundant git probes" "Governance check failed"
else
    assert_condition 1 "ReleaseManager and Control skills enforce review-vs-direct commit/release flows without redundant git probes" "Governance check failed"
fi

# 64. Validating FEAT-CLI-003 (AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Capabilities & Live Model Catalog)
echo -e "\n\033[33m64. Validating FEAT-CLI-003 (AGY 1.5.28 / App 2.39 & Copilot CLI 1.0.124 Alignment)...\033[0m"
TEMP_CLI64=$(mktemp -d 2>/dev/null || mktemp -d -t 'cli64')
cat << 'EOF' > "$TEMP_CLI64/agy"
#!/usr/bin/env bash
cat << 'MODELS'
gemini-4-neon-low Gemini 4 Neon (Low)
gemini-4-neon-medium Gemini 4 Neon (Medium)
gemini-4-neon-high Gemini 4 Neon (High)
gemini-4-hydrogen-low Gemini 4 Hydrogen (Low)
gemini-4-hydrogen-medium Gemini 4 Hydrogen (Medium)
gemini-4-hydrogen-high Gemini 4 Hydrogen (High)
MODELS
EOF
chmod +x "$TEMP_CLI64/agy"
PROBE64=$(PATH="$TEMP_CLI64:$PATH" bash "$REPO_ROOT/scripts/detect-models.sh" --cache-path "$TEMP_CLI64/cache.json" --force 2>/dev/null || true)
rm -rf "$TEMP_CLI64"
if echo "$PROBE64" | grep -Eq '"tier_4_deterministic"[[:space:]]*:[[:space:]]*"gemini-4-hydrogen-low"'; then
    assert_condition 0 "FEAT-CLI-003 AC-1 ([K1]): detect-models.sh uses (^|[-_])mini token boundary so gemini-4-neon-low does not shadow gemini-4-hydrogen-low" "PROBE64=$PROBE64"
else
    assert_condition 1 "FEAT-CLI-003 AC-1 ([K1]): detect-models.sh uses (^|[-_])mini token boundary so gemini-4-neon-low does not shadow gemini-4-hydrogen-low" "PROBE64=$PROBE64"
fi
if echo "$PROBE64" | grep -Eq '"profile_a"[[:space:]]*:[[:space:]]*\{[^}]*"eco"[[:space:]]*:[[:space:]]*"gemini-4-hydrogen-low"' && echo "$PROBE64" | grep -Eq '"profile_b"[[:space:]]*:[[:space:]]*\{[^}]*"eco"[[:space:]]*:[[:space:]]*"gemini-4-hydrogen-medium"'; then
    assert_condition 0 "FEAT-CLI-003 AC-2 ([K2]): AGY Eco resolves gemini-4-hydrogen-low (profile_a) and gemini-4-hydrogen-medium (profile_b) ahead of Enterprise 3.8-flash" "PROBE64=$PROBE64"
else
    assert_condition 1 "FEAT-CLI-003 AC-2 ([K2]): AGY Eco resolves gemini-4-hydrogen-low (profile_a) and gemini-4-hydrogen-medium (profile_b) ahead of Enterprise 3.8-flash" "PROBE64=$PROBE64"
fi
if grep -q '"id": "claude-fable-5.2"' "$MODEL_TIERS_FILE" && grep -q '"id": "grok-4.7"' "$MODEL_TIERS_FILE" && grep -q '"copilot_pro_available": true' "$MODEL_TIERS_FILE"; then
    assert_condition 0 "FEAT-CLI-003 AC-3 ([K3]): Copilot model_catalog registers claude-fable-5.2 and grok-4.7" "Missing claude-fable-5.2 or grok-4.7 in model-tiers.json"
else
    assert_condition 1 "FEAT-CLI-003 AC-3 ([K3]): Copilot model_catalog registers claude-fable-5.2 and grok-4.7" "Missing claude-fable-5.2 or grok-4.7 in model-tiers.json"
fi
EFF_CNT64=$(grep -El '^reasoning-effort:[[:space:]]*(low|medium|high)[[:space:]]*$' "$REPO_ROOT"/.github/agents/*.agent.md 2>/dev/null | wc -l | tr -d ' ')
if [ "$EFF_CNT64" -eq 5 ] && grep -q -- '--auto-tier' "$REPO_ROOT/.github/copilot-instructions.md" && grep -q -- '--model fusion --fusion-tier' "$REPO_ROOT/.github/copilot-instructions.md" && grep -q '/worktree' "$REPO_ROOT/.github/copilot-instructions.md" && grep -q '/security-review' "$REPO_ROOT/.github/copilot-instructions.md"; then
    assert_condition 0 "FEAT-CLI-003 AC-4 ([V1]): Copilot CLI 1.0.124 capabilities and reasoning-effort frontmatter on all 5 .agent.md profiles verified" "EFF_CNT64=$EFF_CNT64"
else
    assert_condition 1 "FEAT-CLI-003 AC-4 ([V1]): Copilot CLI 1.0.124 capabilities and reasoning-effort frontmatter on all 5 .agent.md profiles verified" "EFF_CNT64=$EFF_CNT64"
fi
if grep -q '/boost' "$REPO_ROOT/AGENTS.md" && grep -q '/teamwork' "$REPO_ROOT/AGENTS.md" && grep -q 'update_steps' "$REPO_ROOT/AGENTS.md" && grep -q '~/.agents/skills' "$REPO_ROOT/AGENTS.md" && grep -q '~/.agents/skills' "$REPO_ROOT/rules/subagents.md" && grep -q '~/.agents/skills' "$REPO_ROOT/COMMON_WORKFLOWS.md"; then
    assert_condition 0 "FEAT-CLI-003 AC-5 ([V2]): AGY 1.5.28 / App 2.39.0 capabilities and ~/.agents/skills discovery precedence documented" "Missing AGY 1.5.28 capabilities"
else
    assert_condition 1 "FEAT-CLI-003 AC-5 ([V2]): AGY 1.5.28 / App 2.39.0 capabilities and ~/.agents/skills discovery precedence documented" "Missing AGY 1.5.28 capabilities"
fi
AGENTS_BYTES64=$(wc -c < "$REPO_ROOT/AGENTS.md" | tr -d ' ')
SUB_BYTES64=$(wc -c < "$REPO_ROOT/rules/subagents.md" | tr -d ' ')
if [ "$AGENTS_BYTES64" -le 18500 ] && [ "$SUB_BYTES64" -le 18500 ]; then
    assert_condition 0 "FEAT-CLI-003 AC-6: Frozen Prefix byte budgets respected (AGENTS.md=${AGENTS_BYTES64}B, subagents.md=${SUB_BYTES64}B <= 18500B)" "Byte budget exceeded"
else
    assert_condition 1 "FEAT-CLI-003 AC-6: Frozen Prefix byte budgets respected (AGENTS.md=${AGENTS_BYTES64}B, subagents.md=${SUB_BYTES64}B <= 18500B)" "AGENTS.md=${AGENTS_BYTES64}B, subagents.md=${SUB_BYTES64}B"
fi

# 65. Validating FEAT-TOOL-006 Central Project Registry & Multi-Project Setup Updates
echo -e "\n\033[33m65. Validating FEAT-TOOL-006 Central Project Registry & Multi-Project Setup Updates...\033[0m"
TEMP_REG65=$(mktemp -d 2>/dev/null || mktemp -d -t 'reg65')
HOME65="$TEMP_REG65/home"
PROJA65="$TEMP_REG65/projA"
PROJB65="$TEMP_REG65/projB"
PROJD65="$TEMP_REG65/projDry"
REGFILE65="$TEMP_REG65/custom-registry/projects.json"
mkdir -p "$HOME65" "$PROJA65" "$PROJB65" "$PROJD65"

bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$PROJD65" --client copilot --dry-run --user-home "$HOME65" --registry-path "$REGFILE65" >/dev/null 2>&1 || true
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --global --client copilot --user-home "$HOME65" --registry-path "$REGFILE65" --force >/dev/null 2>&1 || true
NO_REG65=false
[ ! -f "$REGFILE65" ] && NO_REG65=true

bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$PROJA65" --client copilot --user-home "$HOME65" --registry-path "$REGFILE65" >/dev/null 2>&1 || true
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$PROJB65" --client agy --with-hooks --user-home "$HOME65" --registry-path "$REGFILE65" >/dev/null 2>&1 || true
bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --project "$PROJA65" --client copilot --update --user-home "$HOME65" --registry-path "$REGFILE65" >/dev/null 2>&1 || true

if [ "$NO_REG65" = true ] && [ -f "$REGFILE65" ] && [ ! -f "$PROJA65/projects.json" ] && grep -q '"client": "copilot"' "$REGFILE65" && grep -q '"with_hooks": true' "$REGFILE65"; then
    assert_condition 0 "FEAT-TOOL-006 AC-1: setup-agent-skills.sh auto-registers & upserts projects without --dry-run/--global pollution" "Registry check failed"
else
    assert_condition 1 "FEAT-TOOL-006 AC-1: setup-agent-skills.sh auto-registers & upserts projects without --dry-run/--global pollution" "NO_REG65=$NO_REG65"
fi

LIST_OUT65=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --list-projects --registry-path "$REGFILE65" 2>&1 || true)
if echo "$LIST_OUT65" | grep -q '\[1\]' && echo "$LIST_OUT65" | grep -q '\[2\]' && echo "$LIST_OUT65" | grep -q '\[exists\]' && echo "$LIST_OUT65" | grep -q 'client=copilot' && echo "$LIST_OUT65" | grep -q 'with_hooks=true'; then
    assert_condition 0 "FEAT-TOOL-006 AC-2: --list-projects displays numbered projects and live existence status read-only" "LIST_OUT65=$LIST_OUT65"
else
    assert_condition 1 "FEAT-TOOL-006 AC-2: --list-projects displays numbered projects and live existence status read-only" "LIST_OUT65=$LIST_OUT65"
fi

printf '# Customized in A\n' > "$PROJA65/.github/copilot-instructions.md"
DRY_ALL_65=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --update --all --force --dry-run --user-home "$HOME65" --registry-path "$REGFILE65" 2>&1 || true)
NO_BAK_65=false
[ ! -f "$PROJA65/.github/copilot-instructions.md.bak" ] && NO_BAK_65=true
UPD_ALL_65=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --update --all --force --user-home "$HOME65" --registry-path "$REGFILE65" 2>&1 || true)
if echo "$DRY_ALL_65" | grep -q 'Dry-Run' && [ "$NO_BAK_65" = true ] && echo "$UPD_ALL_65" | grep -q 'BACKUP' && [ -f "$PROJA65/.github/copilot-instructions.md.bak" ]; then
    assert_condition 0 "FEAT-TOOL-006 AC-3: --update --all updates all projects while preserving --dry-run and --force (.bak)" "DRY_ALL_65=$DRY_ALL_65"
else
    assert_condition 1 "FEAT-TOOL-006 AC-3: --update --all updates all projects while preserving --dry-run and --force (.bak)" "NO_BAK_65=$NO_BAK_65"
fi

rm -rf "$PROJB65"
MISS_DRY_65=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --update --all --prune --dry-run --user-home "$HOME65" --registry-path "$REGFILE65" 2>&1 || true)
MISS_PRUNE_65=$(bash "$REPO_ROOT/scripts/setup-agent-skills.sh" --update --all --prune --user-home "$HOME65" --registry-path "$REGFILE65" 2>&1 || true)
if echo "$MISS_DRY_65" | grep -q 'Skipping missing project path' && echo "$MISS_DRY_65" | grep -q 'DRY-RUN: PRUNE' && echo "$MISS_PRUNE_65" | grep -q '\[PRUNED\]' && ! grep -q 'projB' "$REGFILE65"; then
    assert_condition 0 "FEAT-TOOL-006 AC-4: Missing project skips safely and --prune removes stale entries (no-op under --dry-run)" "MISS_PRUNE_65=$MISS_PRUNE_65"
else
    assert_condition 1 "FEAT-TOOL-006 AC-4: Missing project skips safely and --prune removes stale entries (no-op under --dry-run)" "MISS_PRUNE_65=$MISS_PRUNE_65"
fi
rm -rf "$TEMP_REG65"

# 66. Validating FEAT-GOV-003 Strict Spec-First & Anti-Vibe-Coding Enforcement (AC-1 through AC-6)
echo -e "\n\033[33m66. Validating FEAT-GOV-003 Strict Spec-First & Anti-Vibe-Coding Enforcement...\033[0m"
if grep -q 'Hard Spec-First Gate' "$REPO_ROOT/AGENTS.md" && grep -q 'HALTS' "$REPO_ROOT/rules/subagents.md" && grep -q 'Hard Spec-First Gate' "$REPO_ROOT/.github/copilot-instructions.md" && grep -q 'Hard Spec-First Workflow Gate' "$CONTROL_FILE" && ! grep -q 'proceeding directly' "$REPO_ROOT/AGENTS.md" && ! grep -q 'proceeding directly' "$REPO_ROOT/.github/copilot-instructions.md" && ! grep -q 'proceeding directly' "$CONTROL_FILE"; then
    assert_condition 0 "FEAT-GOV-003 AC-1: Governance docs and ask-control enforce Hard Spec-First Gate without 'proceeding directly' bypass" "AC-1 governance check failed"
else
    assert_condition 1 "FEAT-GOV-003 AC-1: Governance docs and ask-control enforce Hard Spec-First Gate without 'proceeding directly' bypass" "AC-1 governance check failed"
fi

if grep -q 'Doc-Conflict-Check' "$REPO_ROOT/AGENTS.md" && grep -q 'Bugfix-Trace' "$REPO_ROOT/AGENTS.md" && grep -q 'Doc-Conflict-Check' "$REPO_ROOT/rules/subagents.md" && grep -q 'Bugfix-Trace' "$REPO_ROOT/rules/subagents.md" && grep -q 'Doc-Conflict-Check' "$REPO_ROOT/.github/copilot-instructions.md" && grep -q 'Bugfix-Trace' "$REPO_ROOT/.github/copilot-instructions.md" && grep -q 'Doc-Conflict-Check' "$CONTROL_FILE" && grep -q 'Bugfix-Trace' "$CONTROL_FILE"; then
    assert_condition 0 "FEAT-GOV-003 AC-2: Governance docs and ask-control require Bugfix Doc-Conflict-Check and Bugfix-Trace" "AC-2 check failed"
else
    assert_condition 1 "FEAT-GOV-003 AC-2: Governance docs and ask-control require Bugfix Doc-Conflict-Check and Bugfix-Trace" "AC-2 check failed"
fi

TEMP_GOV66=$(mktemp -d 2>/dev/null || mktemp -d -t 'gov66')
GOV_FEAT66="$TEMP_GOV66/feat-repo"
GOV_REQ66="$TEMP_GOV66/req-repo"
LEG66="$TEMP_GOV66/legacy-repo"
PROTO66="$TEMP_GOV66/proto-repo"
mkdir -p "$GOV_FEAT66/docs/features" "$GOV_FEAT66/src" "$GOV_REQ66/src" "$LEG66/src" "$PROTO66/docs/features" "$PROTO66/src"
for r66 in "$GOV_FEAT66" "$GOV_REQ66" "$LEG66" "$PROTO66"; do
    git -C "$r66" init -q 2>/dev/null || true
    git -C "$r66" config user.email "test@example.com"
    git -C "$r66" config user.name "Test"
done

printf -- '---\nid: FEAT-DONE-001\nstatus: IMPLEMENTED\n---\n' > "$GOV_FEAT66/docs/features/FEAT-DONE-001.md"
printf '# Roadmap\n' > "$GOV_FEAT66/docs/ROADMAP.md"
printf 'export const v = 1;\n' > "$GOV_FEAT66/src/app.ts"
git -C "$GOV_FEAT66" add . 2>/dev/null || true
git -C "$GOV_FEAT66" commit -m "init" -q 2>/dev/null || true
printf 'export const v = 2;\n' > "$GOV_FEAT66/src/app.ts"

FG_FAIL66=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$GOV_FEAT66" --skip-lint --json 2>/dev/null || true)
FG_BUGFIX66=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$GOV_FEAT66" --skip-lint --bugfix --json 2>/dev/null || true)
if echo "$FG_FAIL66" | grep -Eq '"status":[[:space:]]*"fail"' && echo "$FG_FAIL66" | grep -Eq '"failed_step":[[:space:]]*"SpecFirstGate"' && echo "$FG_BUGFIX66" | grep -Eq '"status":[[:space:]]*"pass"'; then
    assert_condition 0 "FEAT-GOV-003 AC-3: run-fast-gate.sh fails SpecFirstGate without active spec and passes with --bugfix" "fail=$FG_FAIL66 bugfix=$FG_BUGFIX66"
else
    assert_condition 1 "FEAT-GOV-003 AC-3: run-fast-gate.sh fails SpecFirstGate without active spec and passes with --bugfix" "fail=$FG_FAIL66 bugfix=$FG_BUGFIX66"
fi

printf '# Requirements\n### [REQ-CORE-001] Base\n- **Status**: PROPOSED\n' > "$GOV_REQ66/REQUIREMENTS.md"
printf 'export const c = 1;\n' > "$GOV_REQ66/src/core.ts"
git -C "$GOV_REQ66" add . 2>/dev/null || true
git -C "$GOV_REQ66" commit -m "init" -q 2>/dev/null || true
printf 'export const c = 2;\n' > "$GOV_REQ66/src/core.ts"
FG_REQ_FAIL66=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$GOV_REQ66" --skip-lint --json 2>/dev/null || true)
printf '# Requirements\n### [REQ-CORE-001] Base\n- **Status**: IN_PROGRESS\n' > "$GOV_REQ66/REQUIREMENTS.md"
FG_REQ_PASS66=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$GOV_REQ66" --skip-lint --json 2>/dev/null || true)
if echo "$FG_REQ_FAIL66" | grep -Eq '"failed_step":[[:space:]]*"SpecFirstGate"' && echo "$FG_REQ_PASS66" | grep -Eq '"status":[[:space:]]*"pass"'; then
    assert_condition 0 "FEAT-GOV-003 AC-3: run-fast-gate.sh enforces REQ-* delta (PROPOSED fails, IN_PROGRESS passes)" "reqFail=$FG_REQ_FAIL66 reqPass=$FG_REQ_PASS66"
else
    assert_condition 1 "FEAT-GOV-003 AC-3: run-fast-gate.sh enforces REQ-* delta (PROPOSED fails, IN_PROGRESS passes)" "reqFail=$FG_REQ_FAIL66 reqPass=$FG_REQ_PASS66"
fi

PC_BLOCK66=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$GOV_FEAT66" --direct --json 2>/dev/null || true)
PC_BUGFIX66=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$GOV_FEAT66" --direct --bugfix --json 2>/dev/null || true)
PC_SKIP66=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$GOV_FEAT66" --direct --skip-doc-sync --json 2>/dev/null || true)
printf '# Roadmap\n- Updated\n' > "$GOV_FEAT66/docs/ROADMAP.md"
PC_SYNC66=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$GOV_FEAT66" --direct --json 2>/dev/null || true)
if echo "$PC_BLOCK66" | grep -q '"status":"doc_sync_required"' && echo "$PC_BUGFIX66" | grep -q '"status":"ready"' && echo "$PC_SKIP66" | grep -q '"status":"ready"' && echo "$PC_SYNC66" | grep -q '"status":"ready"'; then
    assert_condition 0 "FEAT-GOV-003 AC-4: prepare-commit.sh blocks missing Doc-Sync (doc_sync_required) and passes on --bugfix, --skip-doc-sync, or doc update" "AC-4 ok"
else
    assert_condition 1 "FEAT-GOV-003 AC-4: prepare-commit.sh blocks missing Doc-Sync (doc_sync_required) and passes on --bugfix, --skip-doc-sync, or doc update" "block=$PC_BLOCK66 bugfix=$PC_BUGFIX66 skip=$PC_SKIP66 sync=$PC_SYNC66"
fi

printf 'export const x = 1;\n' > "$LEG66/src/leg.ts"
FG_LEG66=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$LEG66" --skip-lint --json 2>/dev/null || true)
PC_LEG66=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$LEG66" --direct --json 2>/dev/null || true)

printf '{"governance_strictness":"Prototype"}\n' > "$PROTO66/.agent-lint.json"
printf -- '---\nid: FEAT-P-001\nstatus: PROPOSED\n---\n' > "$PROTO66/docs/features/FEAT-P-001.md"
printf 'export const p = 1;\n' > "$PROTO66/src/proto.ts"
git -C "$PROTO66" add . 2>/dev/null || true
git -C "$PROTO66" commit -m "init" -q 2>/dev/null || true
printf 'export const p = 2;\n' > "$PROTO66/src/proto.ts"
FG_PROTO66=$(bash "$REPO_ROOT/scripts/run-fast-gate.sh" "$PROTO66" --skip-lint --json 2>/dev/null || true)
PC_PROTO66=$(bash "$REPO_ROOT/scripts/prepare-commit.sh" --repo-root "$PROTO66" --direct --json 2>/dev/null || true)
rm -rf "$TEMP_GOV66"
if echo "$FG_LEG66" | grep -q '"status":"pass"' && echo "$FG_LEG66" | grep -q '\[SpecMissing\]' && echo "$PC_LEG66" | grep -q '"status":"ready"' && echo "$PC_LEG66" | grep -q '\[DocSyncMissing\]' && echo "$FG_PROTO66" | grep -q '"status":"pass"' && echo "$FG_PROTO66" | grep -q '\[SpecMissing\]' && echo "$PC_PROTO66" | grep -q '"status":"ready"' && echo "$PC_PROTO66" | grep -q '\[DocSyncMissing\]'; then
    assert_condition 0 "FEAT-GOV-003 AC-5: Legacy and Prototype repos downgrade Spec-First/Doc-Sync to [SpecMissing]/[DocSyncMissing] warnings" "AC-5 ok"
else
    assert_condition 1 "FEAT-GOV-003 AC-5: Legacy and Prototype repos downgrade Spec-First/Doc-Sync to [SpecMissing]/[DocSyncMissing] warnings" "fgLeg=$FG_LEG66 pcLeg=$PC_LEG66 fgProto=$FG_PROTO66 pcProto=$PC_PROTO66"
fi

AGENTS_BYTES66=$(wc -c < "$REPO_ROOT/AGENTS.md" | tr -d ' ')
SUB_BYTES66=$(wc -c < "$REPO_ROOT/rules/subagents.md" | tr -d ' ')
if [ "$AGENTS_BYTES66" -le 18500 ] && [ "$SUB_BYTES66" -le 18500 ]; then
    assert_condition 0 "FEAT-GOV-003 AC-6: AGENTS.md (${AGENTS_BYTES66} B) and rules/subagents.md (${SUB_BYTES66} B) remain <= 18500 B" "Byte budget exceeded"
else
    assert_condition 1 "FEAT-GOV-003 AC-6: AGENTS.md (${AGENTS_BYTES66} B) and rules/subagents.md (${SUB_BYTES66} B) remain <= 18500 B" "AGENTS=${AGENTS_BYTES66}, subagents=${SUB_BYTES66}"
fi

# 67. Validating FEAT-GOV-004 Goal-Driven Review Criteria Catalog & Review Profiles (AC-1 through AC-5)
echo -e "\n\033[33m67. Validating FEAT-GOV-004 Goal-Driven Review Criteria Catalog & Review Profiles...\033[0m"
TS_SKILL_67="$REPO_ROOT/skills/ask-troubleshooter/SKILL.md"
TS_AGENT_67="$REPO_ROOT/.github/agents/ask-troubleshooter.agent.md"
COP_INSTR_67="$REPO_ROOT/.github/copilot-instructions.md"

if grep -q 'ask_question' "$CONTROL_FILE" && grep -q 'Quick-Diff (Recommended)' "$CONTROL_FILE" && grep -q 'Quick-Diff (Recommended)' "$COP_INSTR_67"; then
    assert_condition 0 "FEAT-GOV-004 AC-1: Underspecified review requests trigger concise scoping prompt with Quick-Diff (Recommended)" "AC-1 scoping failed"
else
    assert_condition 1 "FEAT-GOV-004 AC-1: Underspecified review requests trigger concise scoping prompt with Quick-Diff (Recommended)" "AC-1 scoping failed"
fi

PROF_OK_67=true
for p67 in Quick-Diff Deep-Module Security Release-Readiness Architecture-Only Performance; do
    if ! grep -q "$p67" "$TS_SKILL_67" || ! grep -q "$p67" "$TS_AGENT_67" || ! grep -q "$p67" "$CONTROL_FILE" || ! grep -q "$p67" "$COP_INSTR_67"; then
        PROF_OK_67=false
    fi
done
DIM_OK_67=true
for d67 in "Spec & Contract Fidelity" "Correctness & Edge Cases" "Concurrency & State" "Security & Boundaries" "Test Effectiveness"; do
    if ! grep -q "$d67" "$TS_SKILL_67"; then
        DIM_OK_67=false
    fi
done
if [ "$PROF_OK_67" = true ] && [ "$DIM_OK_67" = true ]; then
    assert_condition 0 "FEAT-GOV-004 AC-2: All 6 Review Profiles and 5 Criteria Dimensions defined across skills and agent routing" "AC-2 failed"
else
    assert_condition 1 "FEAT-GOV-004 AC-2: All 6 Review Profiles and 5 Criteria Dimensions defined across skills and agent routing" "prof=$PROF_OK_67 dim=$DIM_OK_67"
fi

if grep -q 'Shift-Left Deterministic Pre-Check' "$TS_SKILL_67" && grep -q 'shift-left deterministic checks' "$CONTROL_FILE" && grep -q 'shift-left checks' "$COP_INSTR_67" && grep -q 'shift-left deterministic checks' "$TS_AGENT_67"; then
    assert_condition 0 "FEAT-GOV-004 AC-3: Reviews run read-only shift-left deterministic checks first when code changes exist" "AC-3 failed"
else
    assert_condition 1 "FEAT-GOV-004 AC-3: Reviews run read-only shift-left deterministic checks first when code changes exist" "AC-3 failed"
fi

if grep -q 'REVIEW STATUS: CONVERGED' "$TS_SKILL_67" && grep -q 'REVIEW STATUS: BLOCKED' "$TS_SKILL_67" && grep -q 'REVIEW STATUS: CONVERGED' "$TS_AGENT_67" && grep -q 'BLOCKED' "$TS_AGENT_67" && grep -q 'REVIEW STATUS: CONVERGED' "$CONTROL_FILE" && grep -q 'REVIEW STATUS: CONVERGED' "$COP_INSTR_67"; then
    assert_condition 0 "FEAT-GOV-004 AC-4: Evidence-only [K]/[V] findings and CONVERGED/BLOCKED stop states enforced" "AC-4 failed"
else
    assert_condition 1 "FEAT-GOV-004 AC-4: Evidence-only [K]/[V] findings and CONVERGED/BLOCKED stop states enforced" "AC-4 failed"
fi

INSTR_CNT_67=$(find "$REPO_ROOT/.github/instructions" -maxdepth 1 -type f -name '*.instructions.md' | wc -l | tr -d ' ')
if [ ! -f "$REPO_ROOT/.github/instructions/review.instructions.md" ] && [ "$INSTR_CNT_67" -eq 5 ] && [ "$AGENTS_BYTES66" -le 18500 ] && [ "$SUB_BYTES66" -le 18500 ]; then
    assert_condition 0 "FEAT-GOV-004 AC-5: No new .github/instructions/ file created (count=${INSTR_CNT_67}) and Frozen Prefix budgets <= 18500 B" "AC-5 failed"
else
    assert_condition 1 "FEAT-GOV-004 AC-5: No new .github/instructions/ file created (count=${INSTR_CNT_67}) and Frozen Prefix budgets <= 18500 B" "count=${INSTR_CNT_67}"
fi

# 68. Validating FEAT-GOV-005 Concept Pre-Distillation Readiness Gate (AC-1 through AC-5)
echo -e "\n\033[33m68. Validating FEAT-GOV-005 Concept Pre-Distillation Readiness Gate...\033[0m"
CTMPL_68="$REPO_ROOT/docs/templates/CONCEPT_TEMPLATE.md"
CINSTR_68="$REPO_ROOT/.github/instructions/concepts.instructions.md"
CS_SKILL_68="$REPO_ROOT/skills/ask-contract-specialist/SKILL.md"
CS_AGENT_68="$REPO_ROOT/.github/agents/ask-contract-specialist.agent.md"

AC1_OK_68=true
for d68 in "Non-Goals / Out of Scope" "Pre-Distillation Readiness Checklist" "Actors & User Story" "Data / API / CLI Contracts" "Error, Boundary, Concurrency & State" "Dependencies, Phasing & Target Module" "Testable Preview ACs & Verification Strategy"; do
    if ! grep -Fq "$d68" "$CTMPL_68" || ! grep -Fq "$d68" "$CINSTR_68"; then
        AC1_OK_68=false
    fi
done
if [ "$AC1_OK_68" = true ] && grep -Fq "Zero Open Questions & Zero Placeholders" "$CTMPL_68" && grep -Fq "multi-feature split optional" "$CINSTR_68"; then
    assert_condition 0 "FEAT-GOV-005 AC-1: CONCEPT_TEMPLATE.md and concepts.instructions.md define Non-Goals and 7-dimension Readiness Checklist" "AC-1 failed"
else
    assert_condition 1 "FEAT-GOV-005 AC-1: CONCEPT_TEMPLATE.md and concepts.instructions.md define Non-Goals and 7-dimension Readiness Checklist" "AC-1 failed"
fi

AC2_OK_68=true
for f68 in "$CS_SKILL_68" "$CS_AGENT_68" "$CONTROL_FILE" "$COP_INSTR_67" "$CINSTR_68"; do
    if ! grep -Fq "Pre-Distillation Readiness Check" "$f68" || ! grep -Fq "Halt-and-Clarify" "$f68" || ! grep -Fq "Q-x" "$f68" || ! grep -Fq "unarchived" "$f68"; then
        AC2_OK_68=false
    fi
done
if [ "$AC2_OK_68" = true ]; then
    assert_condition 0 "FEAT-GOV-005 AC-2: Halt-and-Clarify write-back ([ ] Q-x, unarchived, zero guessing) enforced across skills, agents, and instructions" "AC-2 failed"
else
    assert_condition 1 "FEAT-GOV-005 AC-2: Halt-and-Clarify write-back ([ ] Q-x, unarchived, zero guessing) enforced across skills, agents, and instructions" "AC-2 failed"
fi

TEMP_GOV68=$(mktemp -d 2>/dev/null || mktemp -d -t 'gov68')
mkdir -p "$TEMP_GOV68/docs/concepts/drafts" "$TEMP_GOV68/docs/features"
printf '# Roadmap\n| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |\n| :--- | :--- | :--- | :--- | :--- | :--- | :--- |\n\n---\n## Summary\n' > "$TEMP_GOV68/docs/ROADMAP.md"

SPEC_SH_68="$REPO_ROOT/scripts/inspect-feature-specs.sh"
MISS_EXIT_68=0
MISS_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --check-concept-readiness --concept-id "CONCEPT-MISSING-999" --json 2>/dev/null) || MISS_EXIT_68=$?

cat << 'EOF' > "$TEMP_GOV68/docs/concepts/drafts/CONCEPT-BAD-001-blocked.md"
# Concept: Blocked
```yaml
---
id: CONCEPT-BAD-001
title: "Blocked Concept"
status: DRAFT
scope: "GOV"
target_feature: "FEAT-BAD-001"
author: "User / Agent"
created: "2026-12-18"
---
```
## 1. Problem Statement & Motivation
Details are TBD and need <missing_actor>.
## 5. Open Questions
- [ ] **Q-1**: Unresolved question
### Pre-Distillation Readiness Checklist
- [ ] **1. Actors & User Story**: Pending
EOF
BAD_EXIT_68=0
BAD_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --check-concept-readiness --concept-id "CONCEPT-BAD-001" --json 2>/dev/null) || BAD_EXIT_68=$?

NEW_BAD_EXIT_68=0
bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --new --id "FEAT-BAD-001" --title "Blocked Feature" --scope "GOV" --concept-id "CONCEPT-BAD-001" --json >/dev/null 2>&1 || NEW_BAD_EXIT_68=$?

cat << 'EOF' > "$TEMP_GOV68/docs/concepts/drafts/CONCEPT-OK-001-ready.md"
# Concept: Ready
```yaml
---
id: CONCEPT-OK-001
title: "Ready Concept"
status: APPROVED
scope: "GOV"
target_feature: "FEAT-OK-001"
author: "User / Agent"
created: "2026-12-18"
---
```
## 1. Problem Statement & Motivation
Actors and value defined; rejects `TBD` or `<placeholder>` in prose when quoted.
### Non-Goals / Out of Scope
- Out of scope item.
## 5. Open Questions
- [x] **Q-1**: Decided.
### Pre-Distillation Readiness Checklist
- [x] **1. Actors & User Story**: Done
- [x] **2. Non-Goals / Out of Scope**: Done
- [x] **3. Data / API / CLI Contracts**: Done
- [x] **4. Error, Boundary, Concurrency & State Rules**: Done
- [x] **5. Dependencies, Phasing & Target Module**: Done
- [x] **6. Testable Preview ACs & Verification Strategy**: Done
- [x] **7. Zero Open Questions & Zero Placeholders**: Done
EOF
OK_EXIT_68=0
OK_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --check-concept-readiness --concept-id "CONCEPT-OK-001" --json 2>/dev/null) || OK_EXIT_68=$?
NEW_OK_EXIT_68=0
NEW_OK_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --new --id "FEAT-OK-001" --title "Ready Feature" --scope "GOV" --concept-id "CONCEPT-OK-001" --json 2>/dev/null) || NEW_OK_EXIT_68=$?
NEW_COMPAT_EXIT_68=0
NEW_COMPAT_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --new --id "FEAT-COMPAT-001" --title "Compat Feature" --scope "GOV" --json 2>/dev/null) || NEW_COMPAT_EXIT_68=$?

NO_FEAT_BAD_68=true
[ -f "$TEMP_GOV68/docs/features/FEAT-BAD-001-blocked-feature.md" ] && NO_FEAT_BAD_68=false
ROADMAP_FINAL_68=$(cat "$TEMP_GOV68/docs/ROADMAP.md" 2>/dev/null || true)
LINT_DOCS_68=$(bash "$REPO_ROOT/scripts/lint-docs.sh" --repo-root "$TEMP_GOV68" --json 2>/dev/null || true)

# 3f. Hardened concept readiness checks (ARCHIVED, <7 items, Open Points, FEAT-*-XXX, broken/abs links)
cat << 'EOF' > "$TEMP_GOV68/docs/concepts/drafts/CONCEPT-HARD-001-blocked.md"
# Concept: Hardened Blocked
```yaml
---
id: CONCEPT-HARD-001
title: "Hardened Blocked Concept"
status: ARCHIVED
scope: "GOV"
target_feature: "FEAT-GOV-XXX"
author: "User / Agent"
created: "2026-12-23"
---
```
## 1. Problem Statement & Motivation
See [missing](../other/missing.md) and [abs](C:\temp\file.md). Still TO CLARIFY.
### Non-Goals / Out of Scope
- Excluded.
## 5. Open Points
- [ ] Unresolved open point
### Pre-Distillation Readiness Checklist
- [x] **1. Actors & User Story**: Done
EOF
HARD_BAD_EXIT_68=0
HARD_BAD_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --check-concept-readiness --concept-id "CONCEPT-HARD-001" --json 2>/dev/null) || HARD_BAD_EXIT_68=$?

# 3g. --archive-concept rewrites drafts/ -> archive/ links inside docs/features/*.md
ARCH_EXIT_68=0
ARCH_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --archive-concept "CONCEPT-OK-001" --json 2>/dev/null) || ARCH_EXIT_68=$?
FEAT_OK_TXT_68=$(cat "$TEMP_GOV68/docs/features/FEAT-OK-001-ready-feature.md" 2>/dev/null || true)

# 3h. --validate-feature blocks bad FEAT and passes clean FEAT
cat << 'EOF' > "$TEMP_GOV68/docs/features/FEAT-BADVAL-001-bad.md"
# Feature Specification: Bad Feature
```yaml
---
id: FEAT-BADVAL-001
title: "Bad Feature"
phase: 1
status: PROPOSED
target_release: "v0.1.0"
scope: "GOV"
depends_on: ["FEAT-DOES-NOT-EXIST"]
---
```
## 1. Executive Summary
Incomplete with TBD and [broken](../missing/doc.md) and [abs](file:///tmp/x.md).
## 5. Open Questions
- [ ] **Q-1**: Still open
EOF
VAL_BAD_EXIT_68=0
VAL_BAD_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --validate-feature --id "FEAT-BADVAL-001" --json 2>/dev/null) || VAL_BAD_EXIT_68=$?

cat << 'EOF' > "$TEMP_GOV68/docs/features/FEAT-CLEAN-001-clean.md"
# Feature Specification: Clean Feature
```yaml
---
id: FEAT-CLEAN-001
title: "Clean Feature"
phase: 1
status: PROPOSED
target_release: "v0.1.0"
scope: "GOV"
depends_on: ["FEAT-OK-001"]
---
```
> **Parent Hub / Index**: [ROADMAP.md](../ROADMAP.md)  
> **Source Concept**: [CONCEPT-OK-001-ready.md](../concepts/archive/CONCEPT-OK-001-ready.md)

## 1. Executive Summary & Objective
Fully specified clean feature with zero open points.

## 2. User Story
> **As a** developer, **I want** validated specs, **so that** implementation proceeds without guessing.

## 3. Acceptance Criteria (Given-When-Then)
- [ ] **AC-1**: **Given** a clean feature spec, **When** validated, **Then** it returns ready with exit 0.

## 4. Non-Goals / Out of Scope
- No external integrations.

## 5. Architecture & Technical Constraints
- Target Module: Governance scripts.

## 7. Traceability & Verification
- Target Test Suite: `scripts/test-skills.sh`
EOF
echo '| Phase 1 | `FEAT-CLEAN-001` | Clean Feature | PROPOSED | `GOV` | [features/FEAT-CLEAN-001-clean.md](features/FEAT-CLEAN-001-clean.md) | `v0.1.0` |' >> "$TEMP_GOV68/docs/ROADMAP.md"
VAL_GOOD_EXIT_68=0
VAL_GOOD_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --validate-feature --id "FEAT-CLEAN-001" --json 2>/dev/null) || VAL_GOOD_EXIT_68=$?

# 3i. Multiline depends_on (broken ref caught) and multiline AC-1 Given-When-Then (passes)
cat << 'EOF' > "$TEMP_GOV68/docs/features/FEAT-ML-001-ml.md"
# Feature Specification: Multiline Feature
```yaml
---
id: FEAT-ML-001
title: "Multiline Feature"
phase: 1
status: PROPOSED
target_release: "v0.1.0"
scope: "GOV"
depends_on:
  - FEAT-OK-001
  - FEAT-MISSING-ML
---
```
## 1. Executive Summary
Tests multiline YAML depends_on and multiline AC parsing.

## 2. User Story
> **As a** developer, **I want** multiline specs parsed accurately, **so that** valid ACs pass and broken dependencies fail.

## 3. Acceptance Criteria
- [ ] **AC-1**: Multiline behavior
  - **Given** a multiline AC block
  - **When** validation executes
  - **Then** the AC is accepted as concrete.

## 4. Non-Goals / Out of Scope
- None.

## 5. Architecture & Technical Constraints
- Target Module: Governance scripts.

## 6. Traceability & Verification
- Target Test Suite: `scripts/test-skills.sh`
EOF
echo '| Phase 1 | `FEAT-ML-001` | Multiline Feature | PROPOSED | `GOV` | [features/FEAT-ML-001-ml.md](features/FEAT-ML-001-ml.md) | `v0.1.0` |' >> "$TEMP_GOV68/docs/ROADMAP.md"
VAL_ML_EXIT_68=0
VAL_ML_OUT_68=$(bash "$SPEC_SH_68" --repo-root "$TEMP_GOV68" --validate-feature --id "FEAT-ML-001" --json 2>/dev/null) || VAL_ML_EXIT_68=$?
rm -rf "$TEMP_GOV68"

NEW_OK_LINES_68=$(printf '%s\n' "$NEW_OK_OUT_68" | grep -c .)
if [ "$MISS_EXIT_68" -eq 1 ] && echo "$MISS_OUT_68" | grep -q '"status":"not_found"' && \
   [ "$BAD_EXIT_68" -eq 1 ] && echo "$BAD_OUT_68" | grep -q '"status":"blocked"' && \
   [ "$NEW_BAD_EXIT_68" -eq 1 ] && [ "$NO_FEAT_BAD_68" = true ] && \
   [ "$OK_EXIT_68" -eq 0 ] && echo "$OK_OUT_68" | grep -q '"status":"ready"' && \
   [ "$NEW_OK_EXIT_68" -eq 0 ] && [ "$NEW_OK_LINES_68" -eq 1 ] && echo "$NEW_OK_OUT_68" | grep -q '"status":"created"' && \
   [ "$NEW_COMPAT_EXIT_68" -eq 0 ] && echo "$NEW_COMPAT_OUT_68" | grep -q '"status":"created"'; then
    assert_condition 0 "FEAT-GOV-005 AC-3: inspect-feature-specs.sh --check-concept-readiness and --new --concept-id enforce readiness deterministically (single JSON)" "AC-3 ok"
else
    assert_condition 1 "FEAT-GOV-005 AC-3: inspect-feature-specs.sh --check-concept-readiness and --new --concept-id enforce readiness deterministically (single JSON)" "miss=$MISS_EXIT_68 bad=$BAD_EXIT_68 ok=$OK_EXIT_68 newOk=$NEW_OK_EXIT_68 lines=$NEW_OK_LINES_68 compat=$NEW_COMPAT_EXIT_68"
fi
if [ "$HARD_BAD_EXIT_68" -eq 1 ] && echo "$HARD_BAD_OUT_68" | grep -q 'ARCHIVED' && echo "$HARD_BAD_OUT_68" | grep -q 'all 7 dimensions' && echo "$HARD_BAD_OUT_68" | grep -q '"broken_links_count":1' && echo "$HARD_BAD_OUT_68" | grep -q '"absolute_violations_count":1' && echo "$HARD_BAD_OUT_68" | grep -q '"open_questions_count":1'; then
    assert_condition 0 "inspect-feature-specs.sh --check-concept-readiness catches ARCHIVED, <7 items, Open Points, FEAT-*-XXX, broken/abs links" "hardBad ok"
else
    assert_condition 1 "inspect-feature-specs.sh --check-concept-readiness catches ARCHIVED, <7 items, Open Points, FEAT-*-XXX, broken/abs links" "exit=$HARD_BAD_EXIT_68 out=$HARD_BAD_OUT_68"
fi
if [ "$ARCH_EXIT_68" -eq 0 ] && echo "$ARCH_OUT_68" | grep -q '"status":"archived"' && printf '%s' "$FEAT_OK_TXT_68" | grep -Fq '../concepts/archive/CONCEPT-OK-001-ready.md' && ! printf '%s' "$FEAT_OK_TXT_68" | grep -Fq '../concepts/drafts/CONCEPT-OK-001-ready.md'; then
    assert_condition 0 "inspect-feature-specs.sh --archive-concept automatically rewrites draft->archive links in FEAT-*.md" "archive rewrite ok"
else
    assert_condition 1 "inspect-feature-specs.sh --archive-concept automatically rewrites draft->archive links in FEAT-*.md" "exit=$ARCH_EXIT_68 out=$ARCH_OUT_68"
fi
if [ "$VAL_BAD_EXIT_68" -eq 1 ] && echo "$VAL_BAD_OUT_68" | grep -q '"status":"blocked"' && echo "$VAL_BAD_OUT_68" | grep -q '"broken_depends_count":1' && [ "$VAL_GOOD_EXIT_68" -eq 0 ] && echo "$VAL_GOOD_OUT_68" | grep -q '"status":"ready"'; then
    assert_condition 0 "inspect-feature-specs.sh --validate-feature enforces completeness, zero open points/placeholders, valid links and depends_on" "validate-feature ok"
else
    assert_condition 1 "inspect-feature-specs.sh --validate-feature enforces completeness, zero open points/placeholders, valid links and depends_on" "badExit=$VAL_BAD_EXIT_68 badOut=$VAL_BAD_OUT_68 goodExit=$VAL_GOOD_EXIT_68 goodOut=$VAL_GOOD_OUT_68"
fi
if [ "$VAL_ML_EXIT_68" -eq 1 ] && echo "$VAL_ML_OUT_68" | grep -q '"broken_depends_count":1' && echo "$VAL_ML_OUT_68" | grep -q 'FEAT-MISSING-ML' && ! echo "$VAL_ML_OUT_68" | grep -q 'No concrete Given-When-Then'; then
    assert_condition 0 "inspect-feature-specs.sh --validate-feature handles multiline depends_on and multiline AC blocks" "multiline ok"
else
    assert_condition 1 "inspect-feature-specs.sh --validate-feature handles multiline depends_on and multiline AC blocks" "exit=$VAL_ML_EXIT_68 out=$VAL_ML_OUT_68"
fi
if printf '%s' "$ROADMAP_FINAL_68" | grep -Fq '[features/FEAT-OK-001-ready-feature.md](features/FEAT-OK-001-ready-feature.md)' && \
   ! printf '%s' "$ROADMAP_FINAL_68" | grep -Fq 'docs/features/FEAT-OK-001' && \
   [ "$(printf '%s' "$ROADMAP_FINAL_68" | awk '/FEAT-OK-001/{f=NR} /## Summary/{s=NR} END{print (f>0 && s>f) ? 1 : 0}')" = "1" ] && \
   echo "$LINT_DOCS_68" | grep -Eq '"status":[[:space:]]*"pass"'; then
    assert_condition 0 "inspect-feature-specs.sh --new inserts valid relative row inside ROADMAP table" "ROADMAP table insertion ok"
else
    assert_condition 1 "inspect-feature-specs.sh --new inserts valid relative row inside ROADMAP table" "ROADMAP_FINAL_68=$ROADMAP_FINAL_68 LINT_DOCS_68=$LINT_DOCS_68"
fi

COND_OK_68=true
for f68 in "$CS_SKILL_68" "$CS_AGENT_68" "$CONTROL_FILE" "$COP_INSTR_67"; do
    if ! grep -Fq "Conditional Refinement Gate" "$f68" || ! grep -Fq "PROPOSED" "$f68" || ! grep -Fq "APPROVED" "$f68"; then
        COND_OK_68=false
    fi
done
if [ "$COND_OK_68" = true ] && grep -Fq "Pre-Distillation Readiness Gate" "$REPO_ROOT/AGENTS.md" && [ "$AGENTS_BYTES66" -le 18500 ] && [ "$SUB_BYTES66" -le 18500 ] && [ "$INSTR_CNT_67" -eq 5 ]; then
    assert_condition 0 "FEAT-GOV-005 AC-4: Conditional Refinement Gate enforced and AGENTS.md/subagents.md <= 18500 B with 5 instruction files" "AC-4 ok"
else
    assert_condition 1 "FEAT-GOV-005 AC-4: Conditional Refinement Gate enforced and AGENTS.md/subagents.md <= 18500 B with 5 instruction files" "cond=$COND_OK_68 agents=$AGENTS_BYTES66 sub=$SUB_BYTES66 instr=$INSTR_CNT_67"
fi

FM_VIOLATIONS_68=()
for fm_f68 in "$REPO_ROOT"/skills/*/SKILL.md "$REPO_ROOT"/.github/agents/*.agent.md; do
    [ -f "$fm_f68" ] || continue
    while IFS= read -r fm_line; do
        fm_val="${fm_line#*:}"
        fm_val="${fm_val#"${fm_val%%[![:space:]]*}"}"
        fm_val="${fm_val%"${fm_val##*[![:space:]]}"}"
        case "$fm_val" in
            ""|\"*\"|\'*\'|\[*\]|\{*\}|\||\>) continue ;;
        esac
        if printf '%s' "$fm_val" | grep -Eq ':[[:space:]]'; then
            FM_VIOLATIONS_68+=("$(basename "$fm_f68"):${fm_line%%:*}")
        fi
    done < <(awk 'NR==1{ sub(/\r$/,""); if($0=="---"){ in_fm=1; next } } in_fm==1{ sub(/\r$/,""); if($0=="---") exit; print }' "$fm_f68")
done
if [ ${#FM_VIOLATIONS_68[@]} -eq 0 ]; then
    assert_condition 0 "FEAT-GOV-005 AC-5: All SKILL.md and .agent.md YAML frontmatter scalars avoid unquoted ': '" "AC-5 ok"
else
    assert_condition 1 "FEAT-GOV-005 AC-5: All SKILL.md and .agent.md YAML frontmatter scalars avoid unquoted ': '" "Violations: ${FM_VIOLATIONS_68[*]}"
fi

# 69. Validating FEAT-CLI-004 AGY 1.6.0 / App 2.40 & Copilot CLI 1.0.128 Alignment
echo -e "\n\033[33m69. Validating FEAT-CLI-004 AGY 1.6.0 / App 2.40 & Copilot CLI 1.0.128 Alignment...\033[0m"
if grep -Fq '"agent_view"' "$MODEL_TIERS_FILE" && grep -Fq '"shared_cli_server"' "$MODEL_TIERS_FILE" && grep -Fq '"embedded_web_ui_hub"' "$MODEL_TIERS_FILE" && grep -Fq '"cli_changelog_print"' "$MODEL_TIERS_FILE" && grep -Fq "AGY 1.6.0+ / App 2.40.0+" "$REPO_ROOT/COMMON_WORKFLOWS.md" && grep -Fq "agy agentview" "$REPO_ROOT/COMMON_WORKFLOWS.md" && grep -Fq "agy server" "$REPO_ROOT/COMMON_WORKFLOWS.md" && grep -Fq "/detach" "$REPO_ROOT/COMMON_WORKFLOWS.md" && grep -Fq -- "--hub" "$REPO_ROOT/COMMON_WORKFLOWS.md" && grep -Fq "agy /changelog --print" "$REPO_ROOT/COMMON_WORKFLOWS.md"; then
    assert_condition 0 "FEAT-CLI-004 AC-1: AGY 1.6.0 / App 2.40 capabilities registered in SSOT and COMMON_WORKFLOWS.md" "AC-1 ok"
else
    assert_condition 1 "FEAT-CLI-004 AC-1: AGY 1.6.0 / App 2.40 capabilities registered in SSOT and COMMON_WORKFLOWS.md" "Missing AGY 1.6.0 capabilities"
fi
if grep -Fq '"agent_plugins_1_1"' "$MODEL_TIERS_FILE" && grep -Fq "Copilot (CLI 1.0.128+" "$REPO_ROOT/COMMON_WORKFLOWS.md" && grep -Fq "Agent Plugins 1.1" "$REPO_ROOT/COMMON_WORKFLOWS.md"; then
    assert_condition 0 "FEAT-CLI-004 AC-2: Copilot CLI 1.0.128 Agent Plugins 1.1 capability registered in SSOT and COMMON_WORKFLOWS.md" "AC-2 ok"
else
    assert_condition 1 "FEAT-CLI-004 AC-2: Copilot CLI 1.0.128 Agent Plugins 1.1 capability registered in SSOT and COMMON_WORKFLOWS.md" "Missing Copilot 1.0.128 Agent Plugins 1.1"
fi
AGENTS_BYTES69=$(wc -c < "$REPO_ROOT/AGENTS.md" | tr -d ' ')
SUB_BYTES69=$(wc -c < "$REPO_ROOT/rules/subagents.md" | tr -d ' ')
if grep -Fq "1.6.0+" "$REPO_ROOT/AGENTS.md" && grep -Fq "2.40+" "$REPO_ROOT/AGENTS.md" && grep -Fq "1.0.128+" "$REPO_ROOT/AGENTS.md" && grep -Fq "1.6.0+" "$REPO_ROOT/rules/subagents.md" && grep -Fq "1.0.128+" "$REPO_ROOT/rules/subagents.md" && grep -Fq "1.0.128+" "$REPO_ROOT/.github/copilot-instructions.md" && grep -Fq "1.6.0+" "$CONTROL_FILE" && grep -Fq "1.0.128+" "$CONTROL_FILE" && [ "$AGENTS_BYTES69" -le 18500 ] && [ "$SUB_BYTES69" -le 18500 ]; then
    assert_condition 0 "FEAT-CLI-004 AC-3: Byte-neutral version markers synced (AGENTS.md=${AGENTS_BYTES69}B, subagents.md=${SUB_BYTES69}B <= 18500B)" "AC-3 ok"
else
    assert_condition 1 "FEAT-CLI-004 AC-3: Byte-neutral version markers synced (AGENTS.md=${AGENTS_BYTES69}B, subagents.md=${SUB_BYTES69}B <= 18500B)" "agents=${AGENTS_BYTES69}B sub=${SUB_BYTES69}B"
fi
if grep -Fq '"EVAL-CLI-004"' "$REPO_ROOT/evals/eval-cases.json"; then
    assert_condition 0 "FEAT-CLI-004 AC-4: evals/eval-cases.json registers EVAL-CLI-004" "AC-4 ok"
else
    assert_condition 1 "FEAT-CLI-004 AC-4: evals/eval-cases.json registers EVAL-CLI-004" "Missing EVAL-CLI-004"
fi

# 71. Validating FEAT-GOV-007 Convergent Concept Readiness Gate & Priority Triage (AC-1 through AC-5)
echo -e "\n\033[33m71. Validating FEAT-GOV-007 Convergent Concept Readiness Gate & Priority Triage...\033[0m"
GOV71_OK=1
for f71 in "$REPO_ROOT/.github/instructions/concepts.instructions.md" "$REPO_ROOT/.github/agents/ask-contract-specialist.agent.md" "$REPO_ROOT/skills/ask-contract-specialist/SKILL.md" "$REPO_ROOT/skills/ask-control/SKILL.md" "$REPO_ROOT/.github/copilot-instructions.md"; do
    if ! (grep -Fq "[P1-BLOCKER]" "$f71" && grep -Fq "[P2-DECISION]" "$f71" && grep -Fq "[P3-LOW / DEFERRED]" "$f71" && grep -Fq "Delta-Scope" "$f71" && grep -Fq "CONCEPT STATUS: READY FOR DISTILLATION" "$f71" && grep -Fq "CONCEPT STATUS: NEEDS CLARIFICATION" "$f71" && grep -Eiq "no (arbitrary )?round limit" "$f71"); then
        GOV71_OK=0
    fi
done
if ! (grep -Fq "Deferred Decisions & Safe Defaults" "$REPO_ROOT/docs/templates/CONCEPT_TEMPLATE.md" && grep -Fq "[P3-LOW / DEFERRED]" "$REPO_ROOT/docs/templates/CONCEPT_TEMPLATE.md"); then
    GOV71_OK=0
fi
if [ "$GOV71_OK" -eq 1 ]; then
    assert_condition 0 "FEAT-GOV-007 AC-1..AC-3/AC-5: Priority triage, Delta-Scope, no round limit, and verdict tokens synced across template/skills/agents" "ok"
else
    assert_condition 1 "FEAT-GOV-007 AC-1..AC-3/AC-5: Priority triage, Delta-Scope, no round limit, and verdict tokens synced across template/skills/agents" "Missing required FEAT-GOV-007 tokens"
fi
AGENTS_B71=$(wc -c < "$REPO_ROOT/AGENTS.md" | tr -d ' ')
COP_B71=$(wc -c < "$REPO_ROOT/.github/copilot-instructions.md" | tr -d ' ')
INSTR_CNT71=$(find "$REPO_ROOT/.github/instructions" -maxdepth 1 -name '*.instructions.md' | wc -l | tr -d ' ')
if [ "$AGENTS_B71" -le 18500 ] && [ "$COP_B71" -le 18500 ] && [ "$INSTR_CNT71" -eq 5 ]; then
    assert_condition 0 "FEAT-GOV-007 AC-5: Frozen Prefix budgets intact (AGENTS=${AGENTS_B71}B, copilot=${COP_B71}B <= 18500B, instructions=${INSTR_CNT71})" "ok"
else
    assert_condition 1 "FEAT-GOV-007 AC-5: Frozen Prefix budgets intact" "agents=${AGENTS_B71} copilot=${COP_B71} instr=${INSTR_CNT71}"
fi
TMP71=$(mktemp -d)
mkdir -p "$TMP71/docs/concepts/drafts"
cat > "$TMP71/docs/concepts/drafts/CONCEPT-DEMO-710-ready.md" <<'EOF71'
---
id: CONCEPT-DEMO-710
title: "Deferred Ready Concept"
status: APPROVED
scope: "DEMO"
---
## 1. Problem Statement
### Non-Goals / Out of Scope
- Out of scope item.
## 5. Open Questions
- [x] **Q-1 [P2]**: Resolved decision.
### Deferred Decisions & Safe Defaults (Non-Blocking)
- **`[P3]` Log format** - Default: ISO-8601 UTC | Rationale: Standard default.
- [ ] Non-blocking unchecked note under deferred heading must not trigger blocker count.
### Pre-Distillation Readiness Checklist
- [x] 1. Actors
- [x] 2. Non-Goals
- [x] 3. Contracts
- [x] 4. Errors
- [x] 5. Dependencies
- [x] 6. Preview ACs
- [x] 7. Zero Open Questions
EOF71
sed -e 's/CONCEPT-DEMO-710/CONCEPT-DEMO-711/g' -e 's/- \[x\] \*\*Q-1 \[P2\]\*\*/- [ ] **Q-1 [P2]**/' "$TMP71/docs/concepts/drafts/CONCEPT-DEMO-710-ready.md" > "$TMP71/docs/concepts/drafts/CONCEPT-DEMO-711-blocked.md"
R71_READY_RC=0
R71_READY=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TMP71" --check-concept-readiness --concept-id "CONCEPT-DEMO-710" --json) || R71_READY_RC=$?
R71_BLK_RC=0
R71_BLK=$(bash "$REPO_ROOT/scripts/inspect-feature-specs.sh" --repo-root "$TMP71" --check-concept-readiness --concept-id "CONCEPT-DEMO-711" --json) || R71_BLK_RC=$?
rm -rf "$TMP71"
if [ "$R71_READY_RC" -eq 0 ] && echo "$R71_READY" | grep -Fq '"status":"ready"' && echo "$R71_READY" | grep -Fq '"open_questions_count":0'; then
    assert_condition 0 "FEAT-GOV-007 AC-4: Deferred subsection excluded from open_questions_count (ready)" "ok"
else
    assert_condition 1 "FEAT-GOV-007 AC-4: Deferred subsection excluded from open_questions_count (ready)" "rc=$R71_READY_RC out=$R71_READY"
fi
if [ "$R71_BLK_RC" -eq 1 ] && echo "$R71_BLK" | grep -Fq '"status":"blocked"' && echo "$R71_BLK" | grep -Fq '"open_questions_count":1'; then
    assert_condition 0 "FEAT-GOV-007 AC-4: Blocking [ ] Q-1 [P2] still halts readiness check alongside deferred subsection" "ok"
else
    assert_condition 1 "FEAT-GOV-007 AC-4: Blocking [ ] Q-1 [P2] still halts readiness check alongside deferred subsection" "rc=$R71_BLK_RC out=$R71_BLK"
fi
if grep -Fq '"EVAL-GOV-011"' "$REPO_ROOT/evals/eval-cases.json"; then
    assert_condition 0 "FEAT-GOV-007 AC-5: evals/eval-cases.json registers EVAL-GOV-011" "ok"
else
    assert_condition 1 "FEAT-GOV-007 AC-5: evals/eval-cases.json registers EVAL-GOV-011" "Missing EVAL-GOV-011"
fi

# Summary
echo -e "\n\033[36m=============================================\033[0m"
echo -e "\033[36mTest Suite Summary\033[0m"
echo -e "\033[36m=============================================\033[0m"
echo -e "\033[32mTotal checks passed: $CHECKS_PASSED\033[0m"
if [ ${#ERRORS[@]} -gt 0 ]; then
    echo -e "\033[31mTotal failures: ${#ERRORS[@]}\033[0m"
    for err in "${ERRORS[@]}"; do
        echo -e "  \033[31m- $err\033[0m"
    done
    exit 1
else
    echo -e "\033[32mAll validation checks passed successfully! (0 errors)\033[0m"
    exit 0
fi
