#!/usr/bin/env bash
# ==============================================================================
# Lints requirements files, validates unique scoped IDs, and allocates next IDs deterministically.
# ==============================================================================
set -euo pipefail

REQ_PATH=""
NEXT_ID=false
SCOPE=""
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --requirements-path)
      if [[ $# -lt 2 ]]; then echo "Error: --requirements-path requires a value" >&2; exit 1; fi
      REQ_PATH="$2"
      shift 2
      ;;
    --requirements-path=*)
      REQ_PATH="${1#*=}"
      shift
      ;;
    --next-id)
      NEXT_ID=true
      shift
      ;;
    --scope)
      SCOPE="${2:-}"
      shift 2
      ;;
    --scope=*)
      SCOPE="${1#*=}"
      shift
      ;;
    --json|-j)
      JSON_OUTPUT=true
      shift
      ;;
    -*)
      shift
      ;;
    *)
      if [[ -z "$REQ_PATH" ]]; then
        REQ_PATH="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$REQ_PATH" ]]; then
  REQ_PATH="$(pwd)"
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$REQ_PATH" "$NEXT_ID" "$SCOPE" "$JSON_OUTPUT" << 'EOF'
import os, re, json, sys

base_dir = sys.argv[1]
next_id = sys.argv[2] == 'true'
target_scope = sys.argv[3].upper()
json_out = sys.argv[4] == 'true'

files = []
root_req = os.path.join(base_dir, 'REQUIREMENTS.md')
if os.path.isfile(root_req):
    files.append(root_req)

modules_dir = os.path.join(base_dir, 'docs', 'requirements', 'modules')
if os.path.isdir(modules_dir):
    for f in os.listdir(modules_dir):
        if f.lower().endswith('.md'):
            files.append(os.path.join(modules_dir, f))

id_pattern = re.compile(r'REQ-([A-Za-z0-9_]+)-([0-9]{3,})')
def_pattern = re.compile(r'^\s*#{2,4}\s+.*?(REQ-([A-Za-z0-9_]+)-([0-9]{3,}))')
defined_ids = {}
all_found_ids = {}
duplicates = []
scope_max = {}

for f in files:
    rel = os.path.relpath(f, base_dir)
    with open(f, 'r', encoding='utf-8', errors='ignore') as fp:
        for idx, line in enumerate(fp, 1):
            loc = f'{rel}:{idx}'
            def_m = def_pattern.match(line)
            if def_m:
                full_id = def_m.group(1).upper()
                if full_id in defined_ids:
                    duplicates.append({'Id': full_id, 'FirstFile': defined_ids[full_id], 'SecondFile': loc})
                else:
                    defined_ids[full_id] = loc

            for match in id_pattern.finditer(line):
                full_id = match.group(0).upper()
                sc = match.group(1).upper()
                num = int(match.group(2))

                if full_id not in all_found_ids:
                    all_found_ids[full_id] = loc

                scope_max[sc] = max(scope_max.get(sc, 0), num)

if next_id:
    if not target_scope:
        print('Error: --scope is required with --next-id', file=sys.stderr)
        sys.exit(1)
    cur_max = scope_max.get(target_scope, 0)
    nxt = cur_max + 1
    new_id = f'REQ-{target_scope}-{nxt:03d}'
    if json_out:
        print(json.dumps({'scope': target_scope, 'next_id': new_id, 'current_max': cur_max}))
    else:
        print(new_id)
    sys.exit(0)

is_pass = len(duplicates) == 0
total_reqs = len(defined_ids) if len(defined_ids) > 0 else len(all_found_ids)
if json_out:
    print(json.dumps({
        'status': 'pass' if is_pass else 'fail',
        'scanned_files': len(files),
        'total_requirements_found': total_reqs,
        'defined_count': len(defined_ids),
        'scopes_tracked': len(scope_max),
        'duplicates_count': len(duplicates),
        'duplicates': duplicates
    }))
else:
    if is_pass:
        print(f'Requirements Linter: PASS (0 duplicate IDs, {total_reqs} requirements in {len(files)} files)')
    else:
        print(f'Requirements Linter: FAIL ({len(duplicates)} duplicate IDs detected in {len(files)} files)')
        for d in duplicates:
            print(f"  Collision on {d['Id']}: first seen in {d['FirstFile']}, duplicate in {d['SecondFile']}")

if not is_pass:
    sys.exit(1)
EOF
else
  if [[ "$JSON_OUTPUT" == "true" ]]; then
    echo '{"status":"fail","scanned_files":0,"total_requirements_found":0,"defined_count":0,"scopes_tracked":0,"duplicates_count":0,"duplicates":[],"error":"python3 required for requirements linting"}'
  else
    echo "python3 required for requirements linting" >&2
  fi
  exit 1
fi
