#!/usr/bin/env bash
# ==============================================================================
# hook-pre-tool-guard.sh - Deterministic zero-token PreToolUse guardrail hook
# for both Antigravity (AGY) and GitHub Copilot CLI.
#
# Enforces:
#   1. Destructive Git Guard (blocks git push --force/-f and git reset --hard)
#   2. Submodule Isolation Guard (blocks staging/committing _agents or .agents)
#   3. Safe Rust Guard (blocks unsafe constructs and #[unsafe(...)] in *.rs)
# ==============================================================================
set -euo pipefail

FORMAT="auto"
PAYLOAD_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --format|-Format|-f)
      FORMAT="${2:-auto}"
      shift 2
      ;;
    --format=*|-Format=*)
      FORMAT="${1#*=}"
      shift
      ;;
    --payload-file|-PayloadFile|-p)
      PAYLOAD_FILE="${2:-}"
      shift 2
      ;;
    --payload-file=*|-PayloadFile=*)
      PAYLOAD_FILE="${1#*=}"
      shift
      ;;
    *)
      shift
      ;;
  esac
done

case "$FORMAT" in
  auto|agy|copilot) ;;
  *) echo "Invalid --format '$FORMAT'. Allowed: auto, agy, copilot" >&2; exit 1 ;;
esac

RAW_PAYLOAD=""
if [[ -n "$PAYLOAD_FILE" && -f "$PAYLOAD_FILE" ]]; then
  RAW_PAYLOAD="$(cat "$PAYLOAD_FILE")"
elif [[ ! -t 0 ]]; then
  RAW_PAYLOAD="$(cat)"
fi

if [[ -z "${RAW_PAYLOAD//[[:space:]]/}" ]]; then
  if [[ "$FORMAT" == "copilot" ]]; then
    echo '{}'
  else
    echo '{"decision":"allow"}'
  fi
  exit 0
fi

PY_BIN=""
if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python >/dev/null 2>&1 && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  TMP_PAYLOAD_FILE=""
  if [[ -n "$PAYLOAD_FILE" && -f "$PAYLOAD_FILE" ]]; then
    INPUT_FILE="$PAYLOAD_FILE"
  else
    TMP_PAYLOAD_FILE=$(mktemp)
    trap 'rm -f "$TMP_PAYLOAD_FILE"' EXIT
    printf '%s' "$RAW_PAYLOAD" > "$TMP_PAYLOAD_FILE"
    INPUT_FILE="$TMP_PAYLOAD_FILE"
  fi
  "$PY_BIN" - "$FORMAT" "$INPUT_FILE" <<'PYEOF'
import json, re, sys

fmt = sys.argv[1]
with open(sys.argv[2], "r", encoding="utf-8", errors="ignore") as pf:
    raw = pf.read()

def emit(resolved_fmt, deny, reason=""):
    if resolved_fmt == "copilot":
        if deny:
            print(json.dumps({"permissionDecision": "deny", "permissionDecisionReason": reason, "reason": reason}, separators=(",", ":")))
        else:
            print("{}")
    else:
        if deny:
            print(json.dumps({"decision": "deny", "reason": reason}, separators=(",", ":")))
        else:
            print('{"decision":"allow"}')

try:
    payload = json.loads(raw)
except Exception:
    emit("agy" if fmt == "auto" else fmt, False)
    sys.exit(0)

if fmt == "auto":
    if isinstance(payload, dict) and (payload.get("toolCall") is not None or payload.get("hookEventName") is not None):
        resolved_fmt = "agy"
    elif isinstance(payload, dict) and (payload.get("toolName") is not None or payload.get("toolArgs") is not None):
        resolved_fmt = "copilot"
    else:
        resolved_fmt = "agy"
else:
    resolved_fmt = fmt

args = {}
if isinstance(payload, dict):
    tc = payload.get("toolCall")
    if isinstance(tc, dict) and tc.get("args") is not None:
        raw_args = tc["args"]
    else:
        raw_args = payload.get("toolArgs")
    if isinstance(raw_args, str) and raw_args.strip():
        try:
            raw_args = json.loads(raw_args)
        except Exception:
            raw_args = {}
    if isinstance(raw_args, dict):
        args = raw_args

cmd = str(args.get("CommandLine") or args.get("command") or "")
path = str(args.get("Path") or args.get("path") or args.get("file_path") or "")
written_parts = [
    str(args[k]) for k in ("Replacement", "Content", "new_str", "file_text", "content")
    if args.get(k)
]
for edits_key in ("Edits", "edits"):
    edits_val = args.get(edits_key)
    if isinstance(edits_val, list):
        for item in edits_val:
            if isinstance(item, dict):
                for k in ("Replacement", "replacement", "new_str", "Content", "content", "file_text"):
                    if item.get(k):
                        written_parts.append(str(item[k]))
            elif isinstance(item, str) and item:
                written_parts.append(item)
written = "\n".join(written_parts)

deny_reason = ""
if cmd:
    if re.search(r'(?i)\bgit\b[^\r\n;|&]*\bpush\b[^\r\n;|&]*((?<![-\w])--force(?![-\w])|(?<![-\w])-f(?![-\w]))', cmd) and not re.search(r'(?i)--force-with-lease', cmd):
        deny_reason = "Destructive 'git push --force' is blocked by agent-skills PreToolUse guardrail. Use '--force-with-lease' only after explicit user confirmation."
    elif re.search(r'(?i)\bgit\b[^\r\n;|&]*\breset\b[^\r\n;|&]*--hard\b', cmd):
        deny_reason = "Destructive 'git reset --hard' is blocked by agent-skills PreToolUse guardrail. Create a safety snapshot via diagnose-git-state and confirm with the user first."
    elif re.search(r'(?i)\bgit\b[^\r\n;|&]*\b(add|stage|commit)\b[^\r\n;|&]*(^|[\s"\'/\\])(_agents|\.agents)($|[\s"\'/\\])', cmd):
        deny_reason = "Submodule Isolation Guardrail: staging or committing '_agents' or '.agents' submodule paths in host workspace commits is prohibited."

if not deny_reason and re.search(r'(?i)\.rs$', path) and written:
    if re.search(r'(?m)(^|[^\w])unsafe\s*(\{|fn\b|trait\b|impl\b|extern\b)|#\[unsafe\(', written):
        deny_reason = "Safe Rust Invariant: 'unsafe' constructs and Rust 2024 '#[unsafe(...)]' attributes are strictly prohibited in Rust codebases."

emit(resolved_fmt, bool(deny_reason), deny_reason)
PYEOF
  exit 0
fi

# Minimal shell fallback when python3 is unavailable
RESOLVED_FMT="$FORMAT"
if [[ "$RESOLVED_FMT" == "auto" ]]; then
  if echo "$RAW_PAYLOAD" | grep -qE '"(toolCall|hookEventName)"'; then
    RESOLVED_FMT="agy"
  elif echo "$RAW_PAYLOAD" | grep -qE '"(toolName|toolArgs)"'; then
    RESOLVED_FMT="copilot"
  else
    RESOLVED_FMT="agy"
  fi
fi

DENY_REASON=""
if echo "$RAW_PAYLOAD" | grep -Eqi '(^|[^[:alnum:]_])git[[:space:]].*push.*(--force|-f)([^[:alnum:]_-]|$)' && ! echo "$RAW_PAYLOAD" | grep -qi -- '--force-with-lease'; then
  DENY_REASON="Destructive 'git push --force' is blocked by agent-skills PreToolUse guardrail. Use '--force-with-lease' only after explicit user confirmation."
elif echo "$RAW_PAYLOAD" | grep -Eqi '(^|[^[:alnum:]_])git[[:space:]].*reset.*--hard([^[:alnum:]_]|$)'; then
  DENY_REASON="Destructive 'git reset --hard' is blocked by agent-skills PreToolUse guardrail. Create a safety snapshot via diagnose-git-state and confirm with the user first."
elif echo "$RAW_PAYLOAD" | grep -Eqi '(^|[^[:alnum:]_])git[[:space:]].*(add|stage|commit)[[:space:]].*(^|[[:space:]"'\''/\\])(_agents|\.agents)($|[[:space:]"'\''/\\])'; then
  DENY_REASON="Submodule Isolation Guardrail: staging or committing '_agents' or '.agents' submodule paths in host workspace commits is prohibited."
elif echo "$RAW_PAYLOAD" | grep -Eqi '\.rs\\?"' && echo "$RAW_PAYLOAD" | grep -Eq '(^|[^[:alnum:]_])unsafe[[:space:]]*(\{|fn([^[:alnum:]_]|$)|trait([^[:alnum:]_]|$)|impl([^[:alnum:]_]|$)|extern([^[:alnum:]_]|$))|#\[unsafe\('; then
  DENY_REASON="Safe Rust Invariant: 'unsafe' constructs and Rust 2024 '#[unsafe(...)]' attributes are strictly prohibited in Rust codebases."
fi

if [[ -n "$DENY_REASON" ]]; then
  if [[ "$RESOLVED_FMT" == "copilot" ]]; then
    echo "{\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"${DENY_REASON}\",\"reason\":\"${DENY_REASON}\"}"
  else
    echo "{\"decision\":\"deny\",\"reason\":\"${DENY_REASON}\"}"
  fi
else
  if [[ "$RESOLVED_FMT" == "copilot" ]]; then
    echo '{}'
  else
    echo '{"decision":"allow"}'
  fi
fi
exit 0
