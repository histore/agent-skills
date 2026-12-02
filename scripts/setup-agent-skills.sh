#!/usr/bin/env bash
# ==============================================================================
# Sets up agent-skills in a target project or globally in the user configuration.
# ==============================================================================
set -euo pipefail

normalize_path_string() {
  local p="$1"
  if [[ "$p" == "/" ]]; then
    echo "/"
  else
    echo "${p%/}"
  fi
}

resolve_physical_dir() {
  local dir_path="$1"
  (cd "$dir_path" 2>/dev/null && pwd -P)
}

is_same_or_subpath() {
  local candidate
  local base
  candidate="$(normalize_path_string "$1")"
  base="$(normalize_path_string "$2")"
  [[ -n "$candidate" && -n "$base" ]] || return 1
  [[ "$candidate" == "$base" || "$candidate" == "$base/"* ]]
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(normalize_path_string "$(cd "${SCRIPT_DIR}/.." && pwd -P)")"
COPILOT_TEMPLATE="${REPO_ROOT}/.github/copilot-instructions.md"

TARGET_PROJECT=""
CLIENT="all"
FOLDER_TYPE=""
FOLDER_TYPE_EXPLICIT=false
CLIENT_EXPLICIT=false
GLOBAL_MODE=false
SKIP_COPILOT=false
INIT_DOCS=false
WITH_HOOKS=false
USER_HOME="${HOME}"
FORCE=false

print_usage() {
  echo "Usage: $0 [OPTIONS]"
  echo ""
  echo "Options:"
  echo "  -p, --project <dir>      Path to target project to integrate into"
  echo "  -c, --client <type>      Target client: 'all' (default), 'agy' (_agents), or 'copilot' (.agents)"
  echo "  -g, --global             Install globally in user home (~/_agents for AGY, ~/.agents for Copilot)"
  echo "  -t, --folder-type <type> Explicit link override: '_agents', '.agents', or 'both'"
  echo "  --skip-copilot           Skip Copilot (.agents and .github/copilot-instructions.md)"
  echo "  --init-docs              Scaffold initial ARCHITECTURE.md and docs/ROADMAP.md in target project"
  echo "  --with-hooks             Provision deterministic PreToolUse guardrail hooks for Copilot CLI & AGY"
  echo "  --user-home <dir>        Override user HOME directory (for isolated testing)"
  echo "  -f, --force              Overwrite existing links or files"
  echo "  -h, --help               Show this help message"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--project)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      TARGET_PROJECT="$2"
      shift 2
      ;;
    -c|--client)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      CLIENT="$2"
      CLIENT_EXPLICIT=true
      shift 2
      ;;
    -g|--global)
      GLOBAL_MODE=true
      shift
      ;;
    -t|--folder-type)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      FOLDER_TYPE="$2"
      FOLDER_TYPE_EXPLICIT=true
      shift 2
      ;;
    --skip-copilot)
      SKIP_COPILOT=true
      shift
      ;;
    --init-docs)
      INIT_DOCS=true
      shift
      ;;
    --with-hooks)
      WITH_HOOKS=true
      shift
      ;;
    --user-home)
      if [[ $# -lt 2 ]]; then echo "Error: --user-home requires a value" >&2; exit 1; fi
      USER_HOME="$2"
      shift 2
      ;;
    -f|--force)
      FORCE=true
      shift
      ;;
    -h|--help)
      print_usage
      exit 0
      ;;
    *)
      if [[ -z "$TARGET_PROJECT" && ! "$1" =~ ^- ]]; then
        TARGET_PROJECT="$1"
        shift
      else
        echo "Unknown option: $1" >&2
        print_usage
        exit 1
      fi
      ;;
  esac
done

case "$CLIENT" in
  all|agy|copilot) ;;
  *) echo "Invalid --client '$CLIENT'. Allowed: all, agy, copilot" >&2; exit 1 ;;
esac
if [[ "$FOLDER_TYPE_EXPLICIT" == true ]]; then
  case "$FOLDER_TYPE" in
    _agents|.agents|both) ;;
    *) echo "Invalid --folder-type '$FOLDER_TYPE'. Allowed: _agents, .agents, both" >&2; exit 1 ;;
  esac
fi

USER_HOME="$(normalize_path_string "$USER_HOME")"

SETUP_AGY=false
SETUP_COPILOT=false
if [[ "$CLIENT" == "all" || "$CLIENT" == "agy" ]]; then SETUP_AGY=true; fi
if [[ ("$CLIENT" == "all" || "$CLIENT" == "copilot") && "$SKIP_COPILOT" != true ]]; then SETUP_COPILOT=true; fi

if [[ "$FOLDER_TYPE_EXPLICIT" == true ]]; then
  if [[ "$FOLDER_TYPE" == "_agents" ]]; then
    SETUP_AGY=true
    [[ "$SKIP_COPILOT" == true ]] && SETUP_COPILOT=false
  elif [[ "$FOLDER_TYPE" == ".agents" ]]; then
    [[ "$CLIENT_EXPLICIT" != true ]] && SETUP_AGY=false
    [[ "$SKIP_COPILOT" != true ]] && SETUP_COPILOT=true
  else
    SETUP_AGY=true
    [[ "$SKIP_COPILOT" != true ]] && SETUP_COPILOT=true
  fi
else
  if [[ "$SETUP_AGY" == true && "$SETUP_COPILOT" == true ]]; then
    FOLDER_TYPE="both"
  elif [[ "$SETUP_COPILOT" == true ]]; then
    FOLDER_TYPE=".agents"
  else
    FOLDER_TYPE="_agents"
  fi
fi

create_symlink() {
  local link_path
  local target_path
  link_path="$(normalize_path_string "$1")"
  target_path="$(normalize_path_string "$2")"

  if [[ "$link_path" == "$target_path" ]]; then
    echo "  [OK] Path is already the source repository: ${link_path}"
    return 0
  fi

  local phys_target
  phys_target="$(resolve_physical_dir "$target_path" || true)"
  if [[ -d "$link_path" && ! -L "$link_path" ]]; then
    local phys_link
    phys_link="$(resolve_physical_dir "$link_path" || true)"
    if [[ -n "$phys_link" && -n "$phys_target" && "$phys_link" == "$phys_target" ]]; then
      echo "  [OK] Path is already the source repository: ${link_path}"
      return 0
    fi
  elif [[ -L "$link_path" && -d "$link_path" ]]; then
    local phys_link
    phys_link="$(resolve_physical_dir "$link_path" || true)"
    if [[ -n "$phys_link" && -n "$phys_target" && "$phys_link" == "$phys_target" ]]; then
      echo "  [OK] Link already points to target: ${link_path} -> ${target_path}"
      return 0
    fi
  fi

  if [[ -L "$link_path" || -e "$link_path" ]]; then
    if [[ "$FORCE" != true ]]; then
      echo "  [SKIP] Link already exists: ${link_path} (use --force to overwrite)"
      return 0
    fi
    echo "  [REMOVE] Existing link/directory: ${link_path}"
    rm -rf "$link_path"
  fi

  ln -sfn "$target_path" "$link_path"
  echo "  [OK] Created Symlink: ${link_path} -> ${target_path}"
}

echo "============================================="
echo "Agent Skills Setup & Integration Helper"
echo "============================================="

if [[ "$GLOBAL_MODE" == true ]]; then
  echo ""
  echo "Configuring Global User Mode (Home: ${USER_HOME}, Client: ${CLIENT})"

  if [[ "$SETUP_AGY" == true ]]; then
    # 1. Antigravity (AGY) User Level via ~/_agents + ~/.gemini/config
    AGY_USER_DIR="${USER_HOME}/_agents"
    create_symlink "$AGY_USER_DIR" "$REPO_ROOT"

    GEMINI_CONFIG_DIR="${USER_HOME}/.gemini/config"
    mkdir -p "${GEMINI_CONFIG_DIR}"
    create_symlink "${GEMINI_CONFIG_DIR}/skills" "${AGY_USER_DIR}/skills"
    create_symlink "${GEMINI_CONFIG_DIR}/rules" "${AGY_USER_DIR}/rules"

    if [[ "$WITH_HOOKS" == true ]]; then
      AGY_HOOK_FILE="${GEMINI_CONFIG_DIR}/hooks.json"
      if [[ -f "$AGY_HOOK_FILE" && "$FORCE" != true ]]; then
        echo "  [SKIP] AGY global hooks.json already exists: ${AGY_HOOK_FILE} (use --force to overwrite)"
      else
        OS_UNAME="$(uname -s 2>/dev/null || echo "")"
        case "$OS_UNAME" in
          MINGW*|MSYS*|CYGWIN*)
            AGY_GLOBAL_CMD="powershell -NoProfile -ExecutionPolicy Bypass -File \\\"${AGY_USER_DIR}/scripts/hook-pre-tool-guard.ps1\\\" -Format agy"
            ;;
          *)
            AGY_GLOBAL_CMD="bash \\\"${AGY_USER_DIR}/scripts/hook-pre-tool-guard.sh\\\" --format agy"
            ;;
        esac
        cat <<EOF > "$AGY_HOOK_FILE"
{
  "agent-skills-guard": {
    "PreToolUse": [
      {
        "matcher": "run_command|edit_file|write_file",
        "hooks": [
          {
            "type": "command",
            "command": "${AGY_GLOBAL_CMD}",
            "timeout": 10
          }
        ]
      }
    ]
  }
}
EOF
        echo "  [OK] Provisioned AGY PreToolUse guardrail hook: ${AGY_HOOK_FILE}"
      fi
    fi

    echo ""
    echo "Antigravity / Gemini Setup (~/_agents):"
    echo "  - User Root: ${AGY_USER_DIR}"
    echo "  - Auto-Discovery: ~/.gemini/config/skills & ~/.gemini/config/rules -> ~/_agents"
    if [[ "$WITH_HOOKS" == true ]]; then
      echo "  - PreToolUse Hook: ~/.gemini/config/hooks.json"
    fi
    echo "  - Optional Global Rules: Add Control orchestrator defaults to ~/.gemini/GEMINI.md (preserved if already present)"
  fi

  if [[ "$SETUP_COPILOT" == true ]]; then
    # 2. GitHub Copilot User Level via ~/.agents + inlined ~/.copilot/instructions/
    COPILOT_AGENTS_DIR="${USER_HOME}/.agents"
    create_symlink "$COPILOT_AGENTS_DIR" "$REPO_ROOT"

    COPILOT_INSTRUCTIONS_DIR="${USER_HOME}/.copilot/instructions"
    mkdir -p "${COPILOT_INSTRUCTIONS_DIR}"

    USER_INSTRUCTIONS_FILE="${COPILOT_INSTRUCTIONS_DIR}/agent-skills.instructions.md"
    INLINED_BODY=$(sed \
      -e "s|\./\.agents/scripts/|${COPILOT_AGENTS_DIR}/scripts/|g" \
      -e "s|\`\.agents/skills/|\`${COPILOT_AGENTS_DIR}/skills/|g" \
      -e "s|\`\.agents/docs/|\`${COPILOT_AGENTS_DIR}/docs/|g" \
      "$COPILOT_TEMPLATE")

    cat <<EOF > "$USER_INSTRUCTIONS_FILE"
---
applyTo: "**/*"
description: "Universal Clean Code, Clean Architecture, and Zero-Reload Copilot instructions (.agents)"
---

${INLINED_BODY}
EOF
    echo "  [OK] Generated Zero-Reload Copilot user instructions (inlined via .agents): ${USER_INSTRUCTIONS_FILE}"

    SRC_AGENTS_DIR="${REPO_ROOT}/.github/agents"
    if [[ -d "$SRC_AGENTS_DIR" ]]; then
      COPILOT_AGENTS_OUT_DIR="${USER_HOME}/.copilot/agents"
      mkdir -p "${COPILOT_AGENTS_OUT_DIR}"
      for agent_file in "${SRC_AGENTS_DIR}"/*.agent.md; do
        [[ -f "$agent_file" ]] || continue
        agent_name="$(basename "$agent_file")"
        sed \
          -e "s|\`\.agents/skills/|\`${COPILOT_AGENTS_DIR}/skills/|g" \
          -e "s|\`\.agents/scripts/|\`${COPILOT_AGENTS_DIR}/scripts/|g" \
          -e "s|\`rules/model-tiers\.json\`|\`${COPILOT_AGENTS_DIR}/rules/model-tiers.json\`|g" \
          "$agent_file" > "${COPILOT_AGENTS_OUT_DIR}/${agent_name}"
      done
      echo "  [OK] Provisioned Copilot CLI custom agents: ${COPILOT_AGENTS_OUT_DIR}"
    fi

    if [[ "$WITH_HOOKS" == true ]]; then
      COPILOT_HOOKS_DIR="${USER_HOME}/.copilot/hooks"
      mkdir -p "${COPILOT_HOOKS_DIR}"
      COPILOT_HOOK_FILE="${COPILOT_HOOKS_DIR}/agent-skills-guard.json"
      if [[ -f "$COPILOT_HOOK_FILE" && "$FORCE" != true ]]; then
        echo "  [SKIP] Copilot global hook already exists: ${COPILOT_HOOK_FILE} (use --force to overwrite)"
      else
        cat <<EOF > "$COPILOT_HOOK_FILE"
{
  "version": 1,
  "hooks": {
    "preToolUse": [
      {
        "type": "command",
        "bash": "bash \"${COPILOT_AGENTS_DIR}/scripts/hook-pre-tool-guard.sh\" --format copilot",
        "powershell": "powershell -NoProfile -ExecutionPolicy Bypass -File \"${COPILOT_AGENTS_DIR}/scripts/hook-pre-tool-guard.ps1\" -Format copilot",
        "timeoutSec": 10
      }
    ]
  }
}
EOF
        echo "  [OK] Provisioned Copilot CLI PreToolUse guardrail hook: ${COPILOT_HOOK_FILE}"
      fi
    fi

    echo ""
    echo "GitHub Copilot CLI Setup (~/.agents):"
    echo "  - User Root: ${COPILOT_AGENTS_DIR}"
    echo "  - Instructions (Zero-Reload inlined): ~/.copilot/instructions/agent-skills.instructions.md"
    echo "  - Custom Agents: ~/.copilot/agents/*.agent.md (invoke via '/agent')"
    echo "  - Skills: Auto-discovered from ~/.agents/skills"
    if [[ "$WITH_HOOKS" == true ]]; then
      echo "  - PreToolUse Hook: ~/.copilot/hooks/agent-skills-guard.json"
    fi
    echo "  - Double-Injection Note: Copilot CLI combines global + project instructions; use '/instructions' to disable duplicates in repos that also define .github/copilot-instructions.md or AGENTS.md."
    echo "  - Verification commands: 'copilot instruction list' and 'copilot skill list'"
    echo ""
    echo "GitHub Copilot (VS Code User Settings):"
    echo "  Add the following to your VS Code settings.json:"
    echo "  \"github.copilot.chat.codeGeneration.instructions\": ["
    echo "    {"
    echo "      \"file\": \"${USER_INSTRUCTIONS_FILE}\""
    echo "    }"
    echo "  ]"
  fi

else
  if [[ -z "$TARGET_PROJECT" ]]; then
    TARGET_PROJECT="$(pwd)"
  fi

  if [[ ! -d "$TARGET_PROJECT" ]]; then
    echo "Error: Target project directory does not exist: ${TARGET_PROJECT}" >&2
    exit 1
  fi

  TARGET_DIR="$(normalize_path_string "$(cd "$TARGET_PROJECT" && pwd)")"
  TARGET_PHYSICAL="$(resolve_physical_dir "$TARGET_PROJECT")"

  if is_same_or_subpath "$TARGET_DIR" "$REPO_ROOT" || is_same_or_subpath "$TARGET_PHYSICAL" "$REPO_ROOT"; then
    echo "Error: Target project '${TARGET_DIR}' points to (or inside) the agent-skills repository itself ('${REPO_ROOT}'). Specify the host project directory with --project (e.g. '..'), or use --global for user-level installation." >&2
    exit 1
  fi

  echo ""
  echo "Integrating into Project: ${TARGET_DIR} (Client: ${CLIENT}, Links: ${FOLDER_TYPE})"

  # 1. Create directory link(s): _agents for AGY, .agents for Copilot
  if [[ "$FOLDER_TYPE" == "_agents" || "$FOLDER_TYPE" == "both" ]]; then
    create_symlink "${TARGET_DIR}/_agents" "$REPO_ROOT"
  fi
  if [[ "$FOLDER_TYPE" == ".agents" || "$FOLDER_TYPE" == "both" ]]; then
    create_symlink "${TARGET_DIR}/.agents" "$REPO_ROOT"
  fi

  # 2. Setup .github/copilot-instructions.md, path-specific .github/instructions/, and optional hooks
  if [[ "$SETUP_COPILOT" == true ]]; then
    GLOBAL_COPILOT_INSTR="${USER_HOME}/.copilot/instructions/agent-skills.instructions.md"
    if [[ -f "$GLOBAL_COPILOT_INSTR" ]]; then
      echo "  [WARN] Double-Injection Notice: Global Copilot instructions also exist at '${GLOBAL_COPILOT_INSTR}'. Copilot CLI combines global + project instructions (and AGENTS.md); toggle duplicates with '/instructions' if needed."
    fi

    mkdir -p "${TARGET_DIR}/.github"
    DEST_COPILOT="${TARGET_DIR}/.github/copilot-instructions.md"
    if [[ -f "$DEST_COPILOT" && "$FORCE" != true ]]; then
      echo "  [SKIP] .github/copilot-instructions.md already exists (use --force to overwrite)"
    else
      cp -f "$COPILOT_TEMPLATE" "$DEST_COPILOT"
      echo "  [OK] Provisioned ${DEST_COPILOT} (configured for .agents/)"
    fi

    SRC_INSTR_DIR="${REPO_ROOT}/.github/instructions"
    if [[ -d "$SRC_INSTR_DIR" ]]; then
      mkdir -p "${TARGET_DIR}/.github/instructions"
      for instr_file in "${SRC_INSTR_DIR}"/*.instructions.md; do
        [[ -f "$instr_file" ]] || continue
        instr_name="$(basename "$instr_file")"
        dest_instr="${TARGET_DIR}/.github/instructions/${instr_name}"
        if [[ -f "$dest_instr" && "$FORCE" != true ]]; then
          echo "  [SKIP] .github/instructions/${instr_name} already exists"
        else
          cp -f "$instr_file" "$dest_instr"
          echo "  [OK] Provisioned path-specific instruction: .github/instructions/${instr_name}"
        fi
      done
    fi

    SRC_AGENTS_DIR="${REPO_ROOT}/.github/agents"
    if [[ -d "$SRC_AGENTS_DIR" ]]; then
      mkdir -p "${TARGET_DIR}/.github/agents"
      for agent_file in "${SRC_AGENTS_DIR}"/*.agent.md; do
        [[ -f "$agent_file" ]] || continue
        agent_name="$(basename "$agent_file")"
        dest_agent="${TARGET_DIR}/.github/agents/${agent_name}"
        if [[ -f "$dest_agent" && "$FORCE" != true ]]; then
          echo "  [SKIP] .github/agents/${agent_name} already exists"
        else
          cp -f "$agent_file" "$dest_agent"
          echo "  [OK] Provisioned Copilot custom agent: .github/agents/${agent_name}"
        fi
      done
    fi

    if [[ "$WITH_HOOKS" == true ]]; then
      SRC_COPILOT_HOOK="${REPO_ROOT}/hooks/copilot-guard.json"
      if [[ -f "$SRC_COPILOT_HOOK" ]]; then
        mkdir -p "${TARGET_DIR}/.github/hooks"
        DEST_HOOK="${TARGET_DIR}/.github/hooks/agent-skills-guard.json"
        if [[ -f "$DEST_HOOK" && "$FORCE" != true ]]; then
          echo "  [SKIP] .github/hooks/agent-skills-guard.json already exists (use --force to overwrite)"
        else
          cp -f "$SRC_COPILOT_HOOK" "$DEST_HOOK"
          echo "  [OK] Provisioned Copilot CLI PreToolUse guardrail hook: ${DEST_HOOK}"
        fi
      fi
    fi
  fi

  if [[ "$SETUP_AGY" == true && "$WITH_HOOKS" == true ]]; then
    mkdir -p "${TARGET_DIR}/.agent"
    DEST_AGY_HOOK="${TARGET_DIR}/.agent/hooks.json"
    OS_UNAME="$(uname -s 2>/dev/null || echo "")"
    if [[ -f "$DEST_AGY_HOOK" && "$FORCE" != true ]]; then
      echo "  [SKIP] .agent/hooks.json already exists (use --force to overwrite)"
    elif [[ "$OS_UNAME" =~ ^(MINGW|MSYS|CYGWIN) && -f "${REPO_ROOT}/hooks/agy-guard.json" ]]; then
      cp -f "${REPO_ROOT}/hooks/agy-guard.json" "$DEST_AGY_HOOK"
      echo "  [OK] Provisioned AGY PreToolUse guardrail hook: ${DEST_AGY_HOOK}"
    else
      cat <<EOF > "$DEST_AGY_HOOK"
{
  "agent-skills-guard": {
    "PreToolUse": [
      {
        "matcher": "run_command|edit_file|write_file",
        "hooks": [
          {
            "type": "command",
            "command": "bash ../_agents/scripts/hook-pre-tool-guard.sh --format agy",
            "timeout": 10
          }
        ]
      }
    ]
  }
}
EOF
      echo "  [OK] Provisioned AGY PreToolUse guardrail hook: ${DEST_AGY_HOOK}"
    fi
  fi

  # 3. Optional: Bootstrap Living Modular Documentation (--init-docs)
  if [[ "$INIT_DOCS" == true ]]; then
    echo ""
    echo "Bootstrapping Living Modular Documentation in Target Project..."
    PROJECT_NAME="$(basename "$TARGET_DIR")"
    DATE_STR="$(date +%Y-%m-%d)"
    DETECTED_STACKS="Auto-detected"
    DETECT_SCRIPT="${SCRIPT_DIR}/detect-tech-stack.sh"
    if [[ -f "$DETECT_SCRIPT" ]]; then
      STACK_JSON=$(bash "$DETECT_SCRIPT" "$TARGET_DIR" --json 2>/dev/null || echo '{}')
      PY_BIN=""
      if command -v python3 >/dev/null 2>&1; then PY_BIN="python3"; elif command -v python >/dev/null 2>&1; then PY_BIN="python"; fi
      if [[ -n "$PY_BIN" ]]; then
        DETECTED_STACKS=$("$PY_BIN" - "$STACK_JSON" << 'PYEOF' 2>/dev/null || echo "Auto-detected"
import json, sys
d = json.loads(sys.argv[1])
st, lg = d.get("stack", "unknown"), d.get("language", "unknown")
print(f"{st} ({lg})" if st and st != "unknown" else "Auto-detected")
PYEOF
        )
      fi
    fi
    mkdir -p "${TARGET_DIR}/docs/features" "${TARGET_DIR}/docs/concepts/drafts" "${TARGET_DIR}/docs/concepts/archive" "${TARGET_DIR}/docs/architecture/modules"

    ARCH_FILE="${TARGET_DIR}/ARCHITECTURE.md"
    if [[ -f "$ARCH_FILE" && "$FORCE" != true ]]; then
      echo "  [SKIP] ARCHITECTURE.md already exists"
    else
      cat <<EOF > "$ARCH_FILE"
# System Architecture Baseline: ${PROJECT_NAME}

> **Status**: APPROVED  
> **Last Synchronized**: ${DATE_STR}  
> **Detected Tech Stack**: ${DETECTED_STACKS}  

## 1. Clean Architecture & Layer Boundaries

Dependencies point strictly inward:
- **Domain Layer**: Entities, Value Objects, Domain Invariants (zero external framework dependencies).
- **Application Layer**: Use Cases, Service Contracts, DTOs, Port Interfaces.
- **Adapters / Presentation Layer**: Controllers, ViewModels, Presenters, Persistence Mappers.
- **Infrastructure / Drivers Layer**: UI Frameworks, Database Providers, External APIs, CLI/OS Drivers.

## 2. Modular Specifications
- Living Feature Specifications: [docs/ROADMAP.md](docs/ROADMAP.md)
- Module Architecture Specs: \`docs/architecture/modules/\`
EOF
      echo "  [OK] Scaffolded ARCHITECTURE.md (Stack: ${DETECTED_STACKS})"
    fi

    ROADMAP_FILE="${TARGET_DIR}/docs/ROADMAP.md"
    if [[ -f "$ROADMAP_FILE" && "$FORCE" != true ]]; then
      echo "  [SKIP] docs/ROADMAP.md already exists"
    else
      cat <<EOF > "$ROADMAP_FILE"
# Project Roadmap & Living Feature Index (\`docs/ROADMAP.md\`)

> **System Baseline**: ${PROJECT_NAME}  
> **Architecture Specification**: [ARCHITECTURE.md](../ARCHITECTURE.md)  

---

## 1. Feature Registry & Lifecycle Tracker

| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
EOF
      echo "  [OK] Scaffolded docs/ROADMAP.md"
    fi
  fi

  echo ""
  echo "Project Integration Complete!"
  if [[ "$FOLDER_TYPE" == "_agents" || "$FOLDER_TYPE" == "both" ]]; then
    echo "  - Antigravity (AGY): Discovers skills via _agents/skills and rules via _agents/rules"
  fi
  if [[ "$FOLDER_TYPE" == ".agents" || "$FOLDER_TYPE" == "both" ]]; then
    echo "  - GitHub Copilot: Discovers skills via .agents/skills and instructions via .github/copilot-instructions.md"
  fi
fi
