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
TARGET_PROJECT_EXPLICIT=false
CLIENT="all"
FOLDER_TYPE=""
FOLDER_TYPE_EXPLICIT=false
CLIENT_EXPLICIT=false
GLOBAL_MODE=false
SKIP_COPILOT=false
INIT_DOCS=false
WITH_HOOKS=false
WITH_HOOKS_EXPLICIT=false
USER_HOME="${HOME}"
UPDATE_MODE=false
DRY_RUN=false
FORCE=false
ALL_PROJECTS=false
LIST_PROJECTS=false
PRUNE_MODE=false
REGISTRY_PATH=""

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
  echo "  -u, --update             Safely update toolkit-managed files without overwriting customized files or project docs"
  echo "  -n, --dry-run            Inspect installation state and report pending updates/conflicts without writing"
  echo "  -f, --force              Overwrite existing links or files (creates .bak backup when combined with --update)"
  echo "  --all                    When combined with --update (without --project), update all registered projects"
  echo "  --list-projects          List all registered projects from projects.json with live existence status"
  echo "  --prune                  Remove stale registry entries whose paths no longer exist on disk"
  echo "  --registry-path <path>   Override central project registry JSON path"
  echo "  -h, --help               Show this help message"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--project)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      TARGET_PROJECT="$2"
      TARGET_PROJECT_EXPLICIT=true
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
      WITH_HOOKS_EXPLICIT=true
      shift
      ;;
    --user-home)
      if [[ $# -lt 2 ]]; then echo "Error: --user-home requires a value" >&2; exit 1; fi
      USER_HOME="$2"
      shift 2
      ;;
    -u|--update)
      UPDATE_MODE=true
      shift
      ;;
    -n|--dry-run)
      DRY_RUN=true
      shift
      ;;
    -f|--force)
      FORCE=true
      shift
      ;;
    --all)
      ALL_PROJECTS=true
      shift
      ;;
    --list-projects)
      LIST_PROJECTS=true
      shift
      ;;
    --prune)
      PRUNE_MODE=true
      shift
      ;;
    --registry-path)
      if [[ $# -lt 2 ]]; then echo "Error: --registry-path requires a value" >&2; exit 1; fi
      REGISTRY_PATH="$2"
      shift 2
      ;;
    -h|--help)
      print_usage
      exit 0
      ;;
    *)
      if [[ -z "$TARGET_PROJECT" && ! "$1" =~ ^- ]]; then
        TARGET_PROJECT="$1"
        TARGET_PROJECT_EXPLICIT=true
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
if [[ -n "$REGISTRY_PATH" ]]; then
  EFFECTIVE_REGISTRY_PATH="$(normalize_path_string "$REGISTRY_PATH")"
elif [[ -n "${AGENT_SKILLS_REGISTRY_PATH:-}" ]]; then
  EFFECTIVE_REGISTRY_PATH="$(normalize_path_string "$AGENT_SKILLS_REGISTRY_PATH")"
else
  EFFECTIVE_REGISTRY_PATH="${USER_HOME}/.config/agent-skills/projects.json"
fi

PY_BIN=""
if command -v python3 >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python >/dev/null 2>&1; then
  PY_BIN="python"
fi

resolve_client_settings() {
  local c_name="$1"
  local f_type="$2"
  local f_explicit="$3"
  local c_explicit="$4"
  local s_skip="$5"

  SETUP_AGY=false
  SETUP_COPILOT=false
  if [[ "$c_name" == "all" || "$c_name" == "agy" ]]; then SETUP_AGY=true; fi
  if [[ ("$c_name" == "all" || "$c_name" == "copilot") && "$s_skip" != true ]]; then SETUP_COPILOT=true; fi

  if [[ "$f_explicit" == true ]]; then
    if [[ "$f_type" == "_agents" ]]; then
      SETUP_AGY=true
      [[ "$s_skip" == true ]] && SETUP_COPILOT=false
    elif [[ "$f_type" == ".agents" ]]; then
      [[ "$c_explicit" != true ]] && SETUP_AGY=false
      [[ "$s_skip" != true ]] && SETUP_COPILOT=true
    else
      SETUP_AGY=true
      [[ "$s_skip" != true ]] && SETUP_COPILOT=true
    fi
    FOLDER_TYPE="$f_type"
  else
    if [[ "$SETUP_AGY" == true && "$SETUP_COPILOT" == true ]]; then
      FOLDER_TYPE="both"
    elif [[ "$SETUP_COPILOT" == true ]]; then
      FOLDER_TYPE=".agents"
    else
      FOLDER_TYPE="_agents"
    fi
  fi
}

resolve_client_settings "$CLIENT" "$FOLDER_TYPE" "$FOLDER_TYPE_EXPLICIT" "$CLIENT_EXPLICIT" "$SKIP_COPILOT"

SUMMARY_UPDATED=()
SUMMARY_UP_TO_DATE=()
SUMMARY_CUSTOMIZED=()
SUMMARY_PENDING=()
SUMMARY_PROTECTED=()
MANIFEST_TMP_DIR=$(mktemp -d)
trap 'rm -rf "$MANIFEST_TMP_DIR"' EXIT
MANIFEST_MAP_FILE="${MANIFEST_TMP_DIR}/manifest.tsv"
: > "$MANIFEST_MAP_FILE"

hash_text_sha256() {
  local txt="$1"
  local norm
  norm=$(printf '%s' "$txt" | tr -d '\r')
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s' "$norm" | sha256sum | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    printf '%s' "$norm" | shasum -a 256 | awk '{print $1}'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())' <<< "$norm"
  else
    printf '%s' "$norm" | cksum | awk '{print $1}'
  fi
}

hash_file_sha256() {
  local fpath="$1"
  [[ -f "$fpath" ]] || { echo ""; return; }
  local raw
  raw=$(tr -d '\r' < "$fpath")
  hash_text_sha256 "$raw"
}

load_manifest() {
  local mpath="$1"
  : > "$MANIFEST_MAP_FILE"
  if [[ -f "$mpath" ]] && command -v python3 >/dev/null 2>&1; then
    python3 - "$mpath" "$MANIFEST_MAP_FILE" << 'PYEOF' 2>/dev/null || true
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        d = json.load(f)
    with open(sys.argv[2], "w", encoding="utf-8") as out:
        for k, v in sorted((d.get("files") or {}).items()):
            out.write(f"{k}\t{v}\n")
except Exception:
    pass
PYEOF
  fi
}

get_manifest_hash() {
  local key="$1"
  awk -F '\t' -v k="$key" '$1 == k { print $2; exit }' "$MANIFEST_MAP_FILE" 2>/dev/null || true
}

set_manifest_hash() {
  local key="$1"
  local val="$2"
  local tmpf="${MANIFEST_MAP_FILE}.tmp"
  awk -F '\t' -v k="$key" '$1 != k { print $0 }' "$MANIFEST_MAP_FILE" > "$tmpf" 2>/dev/null || true
  printf '%s\t%s\n' "$key" "$val" >> "$tmpf"
  mv "$tmpf" "$MANIFEST_MAP_FILE"
}

save_manifest() {
  local mpath="$1"
  [[ "$DRY_RUN" == true ]] && return 0
  if command -v python3 >/dev/null 2>&1; then
    mkdir -p "$(dirname "$mpath")"
    python3 - "$MANIFEST_MAP_FILE" "$mpath" << 'PYEOF' 2>/dev/null || true
import json, sys, datetime
files = {}
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if "\t" in line:
                k, v = line.split("\t", 1)
                files[k] = v
except Exception:
    pass
payload = {
    "version": 1,
    "updated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "files": dict(sorted(files.items())),
}
with open(sys.argv[2], "w", encoding="utf-8") as out:
    json.dump(payload, out, indent=2)
    out.write("\n")
PYEOF
  fi
}

sync_managed_file() {
  local dest_path="$1"
  local content="$2"
  local label="$3"
  local new_hash
  new_hash=$(hash_text_sha256 "$content")

  if [[ ! -f "$dest_path" ]]; then
    if [[ "$DRY_RUN" == true ]]; then
      SUMMARY_PENDING+=("$label")
      echo "  [DRY-RUN: CREATE] ${label}"
      return 0
    fi
    mkdir -p "$(dirname "$dest_path")"
    printf '%s' "$content" > "$dest_path"
    set_manifest_hash "$label" "$new_hash"
    SUMMARY_UPDATED+=("$label")
    echo "  [OK] Provisioned ${label}"
    return 0
  fi

  local cur_hash
  cur_hash=$(hash_file_sha256 "$dest_path")
  if [[ "$cur_hash" == "$new_hash" ]]; then
    set_manifest_hash "$label" "$new_hash"
    SUMMARY_UP_TO_DATE+=("$label")
    if [[ "$UPDATE_MODE" == true || "$DRY_RUN" == true ]]; then
      echo "  [OK] Up-to-date: ${label}"
    else
      echo "  [SKIP] ${label} already exists (up-to-date)"
    fi
    return 0
  fi

  local tracked_hash
  tracked_hash=$(get_manifest_hash "$label")
  local is_unmodified_managed=false
  if [[ -n "$tracked_hash" && "$cur_hash" == "$tracked_hash" ]]; then
    is_unmodified_managed=true
  fi

  if [[ "$UPDATE_MODE" != true && "$FORCE" != true ]]; then
    if [[ "$DRY_RUN" == true ]]; then
      SUMMARY_CUSTOMIZED+=("$label")
      echo "  [DRY-RUN: DIFF] ${label} differs from current toolkit template (use --update or --update --force)"
    else
      echo "  [SKIP] ${label} already exists (use --update or --force to overwrite)"
    fi
    return 0
  fi

  if [[ "$UPDATE_MODE" == true && "$is_unmodified_managed" != true && "$FORCE" != true ]]; then
    SUMMARY_CUSTOMIZED+=("$label")
    echo "  [CUSTOMIZED] ${label} has local edits or pre-manifest drift; preserved (re-run with --update --force to backup .bak & overwrite)"
    return 0
  fi

  if [[ "$DRY_RUN" == true ]]; then
    SUMMARY_PENDING+=("$label")
    local tag="UPDATE"
    [[ "$is_unmodified_managed" != true ]] && tag="BACKUP+OVERWRITE"
    echo "  [DRY-RUN: ${tag}] ${label}"
    return 0
  fi

  if [[ "$UPDATE_MODE" == true && "$is_unmodified_managed" != true && "$FORCE" == true ]]; then
    cp -f "$dest_path" "${dest_path}.bak"
    echo "  [BACKUP] Saved local copy to ${dest_path}.bak"
  fi

  printf '%s' "$content" > "$dest_path"
  set_manifest_hash "$label" "$new_hash"
  SUMMARY_UPDATED+=("$label")
  echo "  [UPDATED] ${label}"
}

print_setup_summary() {
  local scope_mode="$1"
  local scope_target="$2"
  local has_double_inj="$3"
  local user_instr_path="$4"
  echo ""
  echo "---------------------------------------------"
  echo "Installation & Upgrade Summary (${scope_mode})"
  echo "---------------------------------------------"
  echo "  Up-to-date : ${#SUMMARY_UP_TO_DATE[@]}"
  echo "  Updated    : ${#SUMMARY_UPDATED[@]}"
  [[ "$DRY_RUN" == true ]] && echo "  Pending    : ${#SUMMARY_PENDING[@]}"
  if [[ ${#SUMMARY_CUSTOMIZED[@]} -gt 0 ]]; then
    echo "  Customized : ${#SUMMARY_CUSTOMIZED[@]} (preserved)"
    for item in "${SUMMARY_CUSTOMIZED[@]}"; do
      echo "    - ${item}"
    done
    local rerun_flag="--global"
    [[ "$scope_mode" != "Global" ]] && rerun_flag="--project \"${scope_target}\""
    echo "  -> Action: Inspect differences or run with '${rerun_flag} --update --force' to save .bak backups and overwrite."
  fi
  if [[ ${#SUMMARY_PROTECTED[@]} -gt 0 ]]; then
    echo "  Protected  : ${#SUMMARY_PROTECTED[@]} project-owned doc(s) untouched"
  fi
  if [[ "$has_double_inj" == "true" ]]; then
    echo "  [ACTION] Copilot Double-Injection detected (global + project instructions active)."
    echo "           In Copilot CLI run '/instructions' to disable duplicate rules or verify via 'copilot instruction list'."
  fi
  if [[ "$scope_mode" == "Global" && "$SETUP_COPILOT" == true && -n "$user_instr_path" ]]; then
    echo "  [Copilot VS Code] Ensure settings.json references: ${user_instr_path}"
  fi
  if [[ "$SETUP_AGY" == true ]]; then
    echo "  [AGY] Rules & skills resolve via _agents (project) / ~/.gemini/config (global)."
  fi
}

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

  if [[ -d "$link_path" && ! -L "$link_path" && ( "$UPDATE_MODE" == true || "$DRY_RUN" == true ) && "$FORCE" != true ]]; then
    SUMMARY_CUSTOMIZED+=("$link_path")
    echo "  [WARN] '${link_path}' is a static directory rather than a symlink; re-run with --update --force to refresh from '${target_path}'"
    return 0
  fi

  if [[ -L "$link_path" || -e "$link_path" ]]; then
    if [[ "$FORCE" != true ]]; then
      echo "  [SKIP] Link already exists: ${link_path} (use --force to overwrite)"
      return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
      SUMMARY_PENDING+=("$link_path")
      echo "  [DRY-RUN: RELINK] Would replace link/directory: ${link_path} -> ${target_path}"
      return 0
    fi
    echo "  [REMOVE] Existing link/directory: ${link_path}"
    rm -rf "$link_path"
  fi

  if [[ "$DRY_RUN" == true ]]; then
    SUMMARY_PENDING+=("$link_path")
    echo "  [DRY-RUN: LINK] Would link ${link_path} -> ${target_path}"
    return 0
  fi

  ln -sfn "$target_path" "$link_path"
  echo "  [OK] Created Symlink: ${link_path} -> ${target_path}"
}

echo "============================================="
echo "Agent Skills Setup & Integration Helper"
echo "============================================="

read_raw_file() {
  local fpath="$1"
  local content=""
  IFS= read -r -d '' content < "$fpath" || true
  printf '%s' "$content"
}

read_registry_tsv() {
  local rpath="$1"
  local out_tsv="$2"
  : > "$out_tsv"
  [[ -f "$rpath" ]] || return 0
  if [[ -z "$PY_BIN" ]]; then
    echo "Error: python3/python is required to parse project registry JSON: ${rpath}" >&2
    exit 1
  fi
  "$PY_BIN" - "$rpath" "$out_tsv" << 'PYEOF'
import json, sys
rpath, out_tsv = sys.argv[1], sys.argv[2]
try:
    with open(rpath, "r", encoding="utf-8") as f:
        raw = f.read()
    if not raw.strip():
        raise ValueError("file is empty")
    data = json.loads(raw)
    if not isinstance(data, dict) or not isinstance(data.get("projects"), list):
        raise ValueError("missing 'projects' array")
    with open(out_tsv, "w", encoding="utf-8") as out:
        for p in data["projects"]:
            if not isinstance(p, dict):
                continue
            path = str(p.get("path") or "").strip()
            if not path:
                continue
            client = str(p.get("client") or "all")
            ftype = str(p.get("folder_type") or "both")
            wh = "true" if bool(p.get("with_hooks", False)) else "false"
            lu = str(p.get("last_updated") or "")
            out.write(f"{path}\t{client}\t{ftype}\t{wh}\t{lu}\n")
except Exception as exc:
    sys.stderr.write(f"Error: Corrupt project registry JSON at '{rpath}': {exc}\n")
    sys.exit(1)
PYEOF
}

upsert_project_registry() {
  local rpath="$1"
  local proj_path="$2"
  local c_name="$3"
  local f_type="$4"
  local w_hooks="$5"
  local preserve_hooks="$6"
  [[ "$DRY_RUN" == true ]] && return 0
  if [[ -z "$PY_BIN" ]]; then
    echo "Warning: python3/python not found; skipping registry update." >&2
    return 0
  fi
  mkdir -p "$(dirname "$rpath")"
  "$PY_BIN" - "$rpath" "$proj_path" "$c_name" "$f_type" "$w_hooks" "$preserve_hooks" << 'PYEOF'
import datetime, json, os, sys
rpath, proj_path, c_name, f_type, w_hooks_str, preserve_str = sys.argv[1:7]
w_hooks = (w_hooks_str == "true")
preserve = (preserve_str == "true")
projects = []
if os.path.isfile(rpath):
    try:
        with open(rpath, "r", encoding="utf-8") as f:
            raw = f.read()
        if not raw.strip():
            raise ValueError("file is empty")
        data = json.loads(raw)
        if not isinstance(data, dict) or not isinstance(data.get("projects"), list):
            raise ValueError("missing 'projects' array")
        projects = list(data["projects"])
    except Exception as exc:
        sys.stderr.write(f"Error: Corrupt project registry JSON at '{rpath}': {exc}\n")
        sys.exit(1)

now_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
norm_target = proj_path.rstrip("/") or "/"
updated = []
matched = False
for p in projects:
    if not isinstance(p, dict):
        continue
    epath = str(p.get("path") or "").rstrip("/") or "/"
    if epath == norm_target:
        eff_hooks = (w_hooks or bool(p.get("with_hooks", False))) if preserve else w_hooks
        updated.append({
            "path": norm_target,
            "client": c_name,
            "folder_type": f_type,
            "with_hooks": eff_hooks,
            "last_updated": now_iso,
        })
        matched = True
    else:
        updated.append({
            "path": str(p.get("path") or ""),
            "client": str(p.get("client") or "all"),
            "folder_type": str(p.get("folder_type") or "both"),
            "with_hooks": bool(p.get("with_hooks", False)),
            "last_updated": str(p.get("last_updated") or ""),
        })
if not matched:
    updated.append({
        "path": norm_target,
        "client": c_name,
        "folder_type": f_type,
        "with_hooks": w_hooks,
        "last_updated": now_iso,
    })

with open(rpath, "w", encoding="utf-8") as out:
    json.dump({"version": 1, "projects": updated}, out, indent=2)
    out.write("\n")
PYEOF
}

show_project_registry() {
  local rpath="$1"
  local reg_tsv="${MANIFEST_TMP_DIR}/registry.tsv"
  read_registry_tsv "$rpath" "$reg_tsv"
  if [[ ! -s "$reg_tsv" ]]; then
    echo ""
    echo "No registered projects found (registry: ${rpath})."
    return 0
  fi
  echo ""
  echo "Registered Projects (${rpath}):"
  local idx=1
  while IFS=$'\t' read -r p_path p_client p_ftype p_hooks p_lu; do
    local p_status="missing"
    [[ -d "$p_path" ]] && p_status="exists"
    echo "  [${idx}] ${p_path} [${p_status}] (client=${p_client}, folder_type=${p_ftype}, with_hooks=${p_hooks}, last_updated=${p_lu})"
    idx=$((idx + 1))
  done < "$reg_tsv"
}

prune_project_registry() {
  local rpath="$1"
  local reg_tsv="${MANIFEST_TMP_DIR}/prune.tsv"
  read_registry_tsv "$rpath" "$reg_tsv"
  if [[ ! -s "$reg_tsv" ]]; then
    echo "No registered projects to prune."
    return 0
  fi
  local keep_paths=()
  local pruned_count=0
  while IFS=$'\t' read -r p_path _rest; do
    if [[ -d "$p_path" ]]; then
      keep_paths+=("$p_path")
    else
      pruned_count=$((pruned_count + 1))
      if [[ "$DRY_RUN" == true ]]; then
        echo "  [DRY-RUN: PRUNE] Would remove stale registry entry: ${p_path}"
      else
        echo "  [PRUNED] Removed stale registry entry: ${p_path}"
      fi
    fi
  done < "$reg_tsv"

  if [[ "$pruned_count" -gt 0 && "$DRY_RUN" != true ]]; then
    "$PY_BIN" - "$rpath" "${keep_paths[@]}" << 'PYEOF'
import json, sys
rpath = sys.argv[1]
keep = set(sys.argv[2:])
with open(rpath, "r", encoding="utf-8") as f:
    data = json.load(f)
kept = [p for p in (data.get("projects") or []) if isinstance(p, dict) and str(p.get("path") or "") in keep]
with open(rpath, "w", encoding="utf-8") as out:
    json.dump({"version": 1, "projects": kept}, out, indent=2)
    out.write("\n")
PYEOF
  fi
}

if [[ "$LIST_PROJECTS" == true ]]; then
  show_project_registry "$EFFECTIVE_REGISTRY_PATH"
  exit 0
fi

if [[ "$GLOBAL_MODE" == true ]]; then
  MODE_LABEL="Install"
  [[ "$UPDATE_MODE" == true ]] && MODE_LABEL="Update"
  [[ "$DRY_RUN" == true ]] && MODE_LABEL="Dry-Run"
  echo ""
  echo "Configuring Global User Mode [${MODE_LABEL}] (Home: ${USER_HOME}, Client: ${CLIENT})"
  GLOBAL_MANIFEST_PATH="${USER_HOME}/.agent-skills-manifest.json"
  load_manifest "$GLOBAL_MANIFEST_PATH"

  if [[ "$SETUP_AGY" == true ]]; then
    # 1. Antigravity (AGY) User Level via ~/_agents + ~/.gemini/config
    AGY_USER_DIR="${USER_HOME}/_agents"
    create_symlink "$AGY_USER_DIR" "$REPO_ROOT"

    GEMINI_CONFIG_DIR="${USER_HOME}/.gemini/config"
    [[ "$DRY_RUN" != true ]] && mkdir -p "${GEMINI_CONFIG_DIR}"
    create_symlink "${GEMINI_CONFIG_DIR}/skills" "${AGY_USER_DIR}/skills"
    create_symlink "${GEMINI_CONFIG_DIR}/rules" "${AGY_USER_DIR}/rules"

    AGY_HOOK_FILE="${GEMINI_CONFIG_DIR}/hooks.json"
    if [[ "$WITH_HOOKS" == true || ( ( "$UPDATE_MODE" == true || "$DRY_RUN" == true ) && -f "$AGY_HOOK_FILE" ) ]]; then
      OS_UNAME="$(uname -s 2>/dev/null || echo "")"
      case "$OS_UNAME" in
        MINGW*|MSYS*|CYGWIN*)
          AGY_GLOBAL_CMD="powershell -NoProfile -ExecutionPolicy Bypass -File \\\"${AGY_USER_DIR}/scripts/hook-pre-tool-guard.ps1\\\" -Format agy"
          ;;
        *)
          AGY_GLOBAL_CMD="bash \\\"${AGY_USER_DIR}/scripts/hook-pre-tool-guard.sh\\\" --format agy"
          ;;
      esac
      AGY_HOOK_CONTENT=$(cat <<EOF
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
)
      sync_managed_file "$AGY_HOOK_FILE" "${AGY_HOOK_CONTENT}"$'\n' "global/.gemini/config/hooks.json"
    fi

    echo ""
    echo "Antigravity / Gemini Setup (~/_agents):"
    echo "  - User Root: ${AGY_USER_DIR}"
    echo "  - Auto-Discovery: ~/.gemini/config/skills & ~/.gemini/config/rules -> ~/_agents"
    if [[ "$WITH_HOOKS" == true || -f "$AGY_HOOK_FILE" ]]; then
      echo "  - PreToolUse Hook: ~/.gemini/config/hooks.json"
    fi
    echo "  - Optional Global Rules: Add Control orchestrator defaults to ~/.gemini/GEMINI.md (preserved if already present)"
  fi

  USER_INSTRUCTIONS_FILE=""
  if [[ "$SETUP_COPILOT" == true ]]; then
    # 2. GitHub Copilot User Level via ~/.agents + inlined ~/.copilot/instructions/
    COPILOT_AGENTS_DIR="${USER_HOME}/.agents"
    create_symlink "$COPILOT_AGENTS_DIR" "$REPO_ROOT"

    COPILOT_INSTRUCTIONS_DIR="${USER_HOME}/.copilot/instructions"
    [[ "$DRY_RUN" != true ]] && mkdir -p "${COPILOT_INSTRUCTIONS_DIR}"

    USER_INSTRUCTIONS_FILE="${COPILOT_INSTRUCTIONS_DIR}/agent-skills.instructions.md"
    INLINED_BODY=$(sed \
      -e "s|\./\.agents/scripts/|${COPILOT_AGENTS_DIR}/scripts/|g" \
      -e "s|\`\.agents/skills/|\`${COPILOT_AGENTS_DIR}/skills/|g" \
      -e "s|\`\.agents/docs/|\`${COPILOT_AGENTS_DIR}/docs/|g" \
      "$COPILOT_TEMPLATE")

    INSTR_CONTENT=$(cat <<EOF
---
applyTo: "**/*"
description: "Universal Clean Code, Clean Architecture, and Zero-Reload Copilot instructions (.agents)"
---

${INLINED_BODY}
EOF
)
    sync_managed_file "$USER_INSTRUCTIONS_FILE" "${INSTR_CONTENT}"$'\n' "global/.copilot/instructions/agent-skills.instructions.md"

    SRC_AGENTS_DIR="${REPO_ROOT}/.github/agents"
    if [[ -d "$SRC_AGENTS_DIR" ]]; then
      COPILOT_AGENTS_OUT_DIR="${USER_HOME}/.copilot/agents"
      [[ "$DRY_RUN" != true ]] && mkdir -p "${COPILOT_AGENTS_OUT_DIR}"
      for agent_file in "${SRC_AGENTS_DIR}"/*.agent.md; do
        [[ -f "$agent_file" ]] || continue
        agent_name="$(basename "$agent_file")"
        agent_inlined=$(sed \
          -e "s|\`\.agents/skills/|\`${COPILOT_AGENTS_DIR}/skills/|g" \
          -e "s|\`\.agents/scripts/|\`${COPILOT_AGENTS_DIR}/scripts/|g" \
          -e "s|\`rules/model-tiers\.json\`|\`${COPILOT_AGENTS_DIR}/rules/model-tiers.json\`|g" \
          "$agent_file")
        sync_managed_file "${COPILOT_AGENTS_OUT_DIR}/${agent_name}" "${agent_inlined}"$'\n' "global/.copilot/agents/${agent_name}"
      done
    fi

    COPILOT_HOOKS_DIR="${USER_HOME}/.copilot/hooks"
    COPILOT_HOOK_FILE="${COPILOT_HOOKS_DIR}/agent-skills-guard.json"
    if [[ "$WITH_HOOKS" == true || ( ( "$UPDATE_MODE" == true || "$DRY_RUN" == true ) && -f "$COPILOT_HOOK_FILE" ) ]]; then
      COPILOT_HOOK_CONTENT=$(cat <<EOF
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
)
      sync_managed_file "$COPILOT_HOOK_FILE" "${COPILOT_HOOK_CONTENT}"$'\n' "global/.copilot/hooks/agent-skills-guard.json"
    fi

    echo ""
    echo "GitHub Copilot CLI Setup (~/.agents):"
    echo "  - User Root: ${COPILOT_AGENTS_DIR}"
    echo "  - Instructions (Zero-Reload inlined): ~/.copilot/instructions/agent-skills.instructions.md"
    echo "  - Custom Agents: ~/.copilot/agents/*.agent.md (invoke via '/agent')"
    echo "  - Skills: Auto-discovered from ~/.agents/skills"
    if [[ "$WITH_HOOKS" == true || -f "$COPILOT_HOOK_FILE" ]]; then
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

  save_manifest "$GLOBAL_MANIFEST_PATH"
  print_setup_summary "Global" "$USER_HOME" "false" "$USER_INSTRUCTIONS_FILE"

else
  run_project_integration() {
    local proj_input="$1"
    local proj_client="$2"
    local proj_folder_type="$3"
    local proj_setup_agy="$4"
    local proj_setup_copilot="$5"
    local proj_with_hooks="$6"
    local proj_preserve_hooks="$7"

    SUMMARY_UPDATED=()
    SUMMARY_UP_TO_DATE=()
    SUMMARY_CUSTOMIZED=()
    SUMMARY_PENDING=()
    SUMMARY_PROTECTED=()

    if [[ ! -d "$proj_input" ]]; then
      echo "Error: Target project directory does not exist: ${proj_input}" >&2
      return 1
    fi

    TARGET_DIR="$(normalize_path_string "$(cd "$proj_input" && pwd)")"
    TARGET_PHYSICAL="$(resolve_physical_dir "$proj_input")"

    if is_same_or_subpath "$TARGET_DIR" "$REPO_ROOT" || is_same_or_subpath "$TARGET_PHYSICAL" "$REPO_ROOT"; then
      echo "Error: Target project '${TARGET_DIR}' points to (or inside) the agent-skills repository itself ('${REPO_ROOT}'). Specify the host project directory with --project (e.g. '..'), or use --global for user-level installation." >&2
      return 1
    fi

    PROJ_MODE_LABEL="Install"
    [[ "$UPDATE_MODE" == true ]] && PROJ_MODE_LABEL="Update"
    [[ "$DRY_RUN" == true ]] && PROJ_MODE_LABEL="Dry-Run"
    echo ""
    echo "Integrating into Project [${PROJ_MODE_LABEL}]: ${TARGET_DIR} (Client: ${proj_client}, Links: ${proj_folder_type})"

    PROJ_KEY_HASH=$(hash_text_sha256 "$TARGET_DIR")
    PROJ_MANIFEST_PATH="${USER_HOME}/.agent-skills-manifests/${PROJ_KEY_HASH:0:16}.json"
    load_manifest "$PROJ_MANIFEST_PATH"

    # 1. Create directory link(s): _agents for AGY, .agents for Copilot
    if [[ "$proj_folder_type" == "_agents" || "$proj_folder_type" == "both" ]]; then
      create_symlink "${TARGET_DIR}/_agents" "$REPO_ROOT"
    fi
    if [[ "$proj_folder_type" == ".agents" || "$proj_folder_type" == "both" ]]; then
      create_symlink "${TARGET_DIR}/.agents" "$REPO_ROOT"
    fi

    HAS_GLOBAL_COPILOT_INSTR=false
    # 2. Setup .github/copilot-instructions.md, path-specific .github/instructions/, and optional hooks
    if [[ "$proj_setup_copilot" == true ]]; then
      GLOBAL_COPILOT_INSTR="${USER_HOME}/.copilot/instructions/agent-skills.instructions.md"
      if [[ -f "$GLOBAL_COPILOT_INSTR" ]]; then
        HAS_GLOBAL_COPILOT_INSTR=true
        echo "  [WARN] Double-Injection Notice: Global Copilot instructions also exist at '${GLOBAL_COPILOT_INSTR}'. Copilot CLI combines global + project instructions (and AGENTS.md); toggle duplicates with '/instructions' if needed."
      fi

      DEST_COPILOT="${TARGET_DIR}/.github/copilot-instructions.md"
      sync_managed_file "$DEST_COPILOT" "$(read_raw_file "$COPILOT_TEMPLATE")" ".github/copilot-instructions.md"

      SRC_INSTR_DIR="${REPO_ROOT}/.github/instructions"
      if [[ -d "$SRC_INSTR_DIR" ]]; then
        for instr_file in "${SRC_INSTR_DIR}"/*.instructions.md; do
          [[ -f "$instr_file" ]] || continue
          instr_name="$(basename "$instr_file")"
          sync_managed_file "${TARGET_DIR}/.github/instructions/${instr_name}" "$(read_raw_file "$instr_file")" ".github/instructions/${instr_name}"
        done
      fi

      SRC_AGENTS_DIR="${REPO_ROOT}/.github/agents"
      if [[ -d "$SRC_AGENTS_DIR" ]]; then
        for agent_file in "${SRC_AGENTS_DIR}"/*.agent.md; do
          [[ -f "$agent_file" ]] || continue
          agent_name="$(basename "$agent_file")"
          sync_managed_file "${TARGET_DIR}/.github/agents/${agent_name}" "$(read_raw_file "$agent_file")" ".github/agents/${agent_name}"
        done
      fi

      DEST_HOOK="${TARGET_DIR}/.github/hooks/agent-skills-guard.json"
      SRC_COPILOT_HOOK="${REPO_ROOT}/hooks/copilot-guard.json"
      if [[ ( "$proj_with_hooks" == true || ( ( "$UPDATE_MODE" == true || "$DRY_RUN" == true ) && -f "$DEST_HOOK" ) ) && -f "$SRC_COPILOT_HOOK" ]]; then
        sync_managed_file "$DEST_HOOK" "$(read_raw_file "$SRC_COPILOT_HOOK")" ".github/hooks/agent-skills-guard.json"
      fi
    fi

    DEST_AGY_HOOK="${TARGET_DIR}/.agent/hooks.json"
    if [[ "$proj_setup_agy" == true && ( "$proj_with_hooks" == true || ( ( "$UPDATE_MODE" == true || "$DRY_RUN" == true ) && -f "$DEST_AGY_HOOK" ) ) ]]; then
    OS_UNAME="$(uname -s 2>/dev/null || echo "")"
    if [[ "$OS_UNAME" =~ ^(MINGW|MSYS|CYGWIN) && -f "${REPO_ROOT}/hooks/agy-guard.json" ]]; then
      AGY_PROJ_CONTENT="$(read_raw_file "${REPO_ROOT}/hooks/agy-guard.json")"
    else
      AGY_PROJ_CONTENT=$(cat <<EOF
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
)
      AGY_PROJ_CONTENT="${AGY_PROJ_CONTENT}"$'\n'
    fi
    sync_managed_file "$DEST_AGY_HOOK" "$AGY_PROJ_CONTENT" ".agent/hooks.json"
  fi

  # 3. Optional: Bootstrap Living Modular Documentation (--init-docs, never overwritten in --update mode)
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
    [[ "$DRY_RUN" != true ]] && mkdir -p "${TARGET_DIR}/docs/features" "${TARGET_DIR}/docs/concepts/drafts" "${TARGET_DIR}/docs/concepts/archive" "${TARGET_DIR}/docs/architecture/modules"

    ARCH_FILE="${TARGET_DIR}/ARCHITECTURE.md"
    if [[ -f "$ARCH_FILE" && ( "$UPDATE_MODE" == true || "$FORCE" != true ) ]]; then
      [[ "$UPDATE_MODE" == true ]] && SUMMARY_PROTECTED+=("ARCHITECTURE.md")
      echo "  [PROTECTED] ARCHITECTURE.md already exists (project-owned doc preserved)"
    elif [[ "$DRY_RUN" != true ]]; then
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
    else
      echo "  [DRY-RUN: CREATE] ARCHITECTURE.md"
    fi

    ROADMAP_FILE="${TARGET_DIR}/docs/ROADMAP.md"
    if [[ -f "$ROADMAP_FILE" && ( "$UPDATE_MODE" == true || "$FORCE" != true ) ]]; then
      [[ "$UPDATE_MODE" == true ]] && SUMMARY_PROTECTED+=("docs/ROADMAP.md")
      echo "  [PROTECTED] docs/ROADMAP.md already exists (project-owned doc preserved)"
    elif [[ "$DRY_RUN" != true ]]; then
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
    else
      echo "  [DRY-RUN: CREATE] docs/ROADMAP.md"
    fi
  fi

    save_manifest "$PROJ_MANIFEST_PATH"

    if [[ "$DRY_RUN" != true ]]; then
      upsert_project_registry "$EFFECTIVE_REGISTRY_PATH" "$TARGET_PHYSICAL" "$proj_client" "$proj_folder_type" "$proj_with_hooks" "$proj_preserve_hooks"
    fi

    echo ""
    echo "Project Integration Complete!"
    if [[ "$proj_folder_type" == "_agents" || "$proj_folder_type" == "both" ]]; then
      echo "  - Antigravity (AGY): Discovers skills via _agents/skills and rules via _agents/rules"
    fi
    if [[ "$proj_folder_type" == ".agents" || "$proj_folder_type" == "both" ]]; then
      echo "  - GitHub Copilot: Discovers skills via .agents/skills and instructions via .github/copilot-instructions.md"
    fi
    HAS_PROJ_AGENTS_MD=false
    [[ -f "${TARGET_DIR}/AGENTS.md" ]] && HAS_PROJ_AGENTS_MD=true
    DOUBLE_INJ="false"
    [[ "$HAS_GLOBAL_COPILOT_INSTR" == true || "$HAS_PROJ_AGENTS_MD" == true ]] && DOUBLE_INJ="true"
    SETUP_AGY="$proj_setup_agy"
    SETUP_COPILOT="$proj_setup_copilot"
    print_setup_summary "Project" "$TARGET_DIR" "$DOUBLE_INJ" ""
  }

  if [[ "$UPDATE_MODE" == true && "$TARGET_PROJECT_EXPLICIT" != true ]]; then
    REG_TSV="${MANIFEST_TMP_DIR}/multi_reg.tsv"
    read_registry_tsv "$EFFECTIVE_REGISTRY_PATH" "$REG_TSV"
    if [[ ! -s "$REG_TSV" ]]; then
      echo ""
      echo "No registered projects found in registry: ${EFFECTIVE_REGISTRY_PATH}"
      exit 0
    fi
    show_project_registry "$EFFECTIVE_REGISTRY_PATH"

    REG_PATHS=()
    REG_CLIENTS=()
    REG_FTYPES=()
    REG_HOOKS=()
    while IFS=$'\t' read -r rp rc rf rh _rlu; do
      REG_PATHS+=("$rp")
      REG_CLIENTS+=("$rc")
      REG_FTYPES+=("$rf")
      REG_HOOKS+=("$rh")
    done < "$REG_TSV"

    TOTAL_REG=${#REG_PATHS[@]}
    SELECTED_INDICES=()
    if [[ "$ALL_PROJECTS" == true ]]; then
      for ((i=0; i<TOTAL_REG; i++)); do
        SELECTED_INDICES+=("$i")
      done
    else
      echo ""
      printf "Enter project numbers to update (comma-separated, e.g. 1,2) or 'all' (empty to cancel): "
      IFS= read -r SELECTION_INPUT || true
      SELECTION_TRIM="$(printf '%s' "$SELECTION_INPUT" | tr -d '[:space:]')"
      if [[ -z "$SELECTION_TRIM" ]]; then
        echo "Cancelled."
        exit 0
      fi
      SELECTION_LOWER="$(printf '%s' "$SELECTION_TRIM" | tr '[:upper:]' '[:lower:]')"
      if [[ "$SELECTION_LOWER" == "all" ]]; then
        for ((i=0; i<TOTAL_REG; i++)); do
          SELECTED_INDICES+=("$i")
        done
      else
        IFS=',' read -ra TOKENS <<< "$SELECTION_TRIM"
        for tok in "${TOKENS[@]}"; do
          [[ -z "$tok" ]] && continue
          if ! [[ "$tok" =~ ^[0-9]+$ ]] || [[ "$tok" -lt 1 || "$tok" -gt "$TOTAL_REG" ]]; then
            echo "Error: Invalid project selection '${tok}'. Expected 1..${TOTAL_REG} or 'all'." >&2
            exit 1
          fi
          SELECTED_INDICES+=("$((tok - 1))")
        done
      fi
    fi

    MISSING_SEEN=0
    for idx in "${SELECTED_INDICES[@]}"; do
      rp="${REG_PATHS[$idx]}"
      rc="${REG_CLIENTS[$idx]}"
      rf="${REG_FTYPES[$idx]}"
      rh="${REG_HOOKS[$idx]}"
      if [[ ! -d "$rp" ]]; then
        MISSING_SEEN=$((MISSING_SEEN + 1))
        echo ""
        echo "  [WARN] Skipping missing project path: ${rp}" >&2
        continue
      fi
      resolve_client_settings "$rc" "$rf" "true" "true" "false"
      run_project_integration "$rp" "$rc" "$FOLDER_TYPE" "$SETUP_AGY" "$SETUP_COPILOT" "$rh" "true"
    done

    ALL_MISSING=0
    for rp in "${REG_PATHS[@]}"; do
      [[ -d "$rp" ]] || ALL_MISSING=$((ALL_MISSING + 1))
    done
    if [[ "$ALL_MISSING" -gt 0 ]]; then
      if [[ "$PRUNE_MODE" == true ]]; then
        prune_project_registry "$EFFECTIVE_REGISTRY_PATH"
      elif [[ "$ALL_PROJECTS" != true && "$MISSING_SEEN" -gt 0 ]]; then
        echo ""
        printf "Remove %d stale missing entry(ies) from registry? [y/N]: " "$ALL_MISSING"
        IFS= read -r PRUNE_ANS || true
        PRUNE_LOWER="$(printf '%s' "$PRUNE_ANS" | tr '[:upper:]' '[:lower:]')"
        if [[ "$PRUNE_LOWER" == "y" || "$PRUNE_LOWER" == "yes" ]]; then
          prune_project_registry "$EFFECTIVE_REGISTRY_PATH"
        fi
      fi
    fi
  elif [[ "$PRUNE_MODE" == true && "$TARGET_PROJECT_EXPLICIT" != true ]]; then
    prune_project_registry "$EFFECTIVE_REGISTRY_PATH"
  else
    if [[ -z "$TARGET_PROJECT" ]]; then
      TARGET_PROJECT="$(pwd)"
    fi
    PRESERVE_HOOKS=false
    if [[ "$UPDATE_MODE" == true && "$WITH_HOOKS_EXPLICIT" != true ]]; then
      PRESERVE_HOOKS=true
    fi
    run_project_integration "$TARGET_PROJECT" "$CLIENT" "$FOLDER_TYPE" "$SETUP_AGY" "$SETUP_COPILOT" "$WITH_HOOKS" "$PRESERVE_HOOKS"
  fi
fi
