#!/usr/bin/env bash
# ==============================================================================
# Lints Clean Architecture layer boundaries and Clean Code metrics deterministically.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

TARGET_PATH=""
RULES_FILE=""
STAGED_ONLY=false
WORKING_TREE=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rules|--rules-path)
      if [[ $# -lt 2 ]]; then echo "Error: --rules requires a value" >&2; exit 1; fi
      RULES_FILE="$2"
      shift 2
      ;;
    --rules=*|--rules-path=*)
      RULES_FILE="${1#*=}"
      shift
      ;;
    --target)
      if [[ $# -lt 2 ]]; then echo "Error: --target requires a value" >&2; exit 1; fi
      TARGET_PATH="$2"
      shift 2
      ;;
    --target=*)
      TARGET_PATH="${1#*=}"
      shift
      ;;
    --staged)
      STAGED_ONLY=true
      shift
      ;;
    --working-tree)
      WORKING_TREE=true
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
      if [[ -z "$TARGET_PATH" ]]; then
        TARGET_PATH="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$TARGET_PATH" ]]; then
  TARGET_PATH="$(pwd)"
fi

if [[ -z "$RULES_FILE" ]]; then
  for candidate in \
    "${TARGET_PATH}/.agent-lint.json" \
    "${TARGET_PATH}/rules/clean-architecture.json" \
    "${REPO_ROOT}/.agent-lint.json" \
    "${REPO_ROOT}/rules/clean-architecture.json" \
    "${REPO_ROOT}/_agents/rules/clean-architecture.json" \
    "${REPO_ROOT}/.agents/rules/clean-architecture.json"; do
    if [[ -f "$candidate" ]]; then
      RULES_FILE="$candidate"
      break
    fi
  done
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$RULES_FILE" "$TARGET_PATH" "$STAGED_ONLY" "$WORKING_TREE" "$JSON_OUTPUT" << 'EOF'
import os, re, json, sys, subprocess

rules_file = sys.argv[1]
target_path = os.path.abspath(sys.argv[2])
staged_only = sys.argv[3] == 'true'
working_tree = sys.argv[4] == 'true'
json_output = sys.argv[5] == 'true'

rules = {}
if rules_file and os.path.isfile(rules_file):
    try:
        with open(rules_file, 'r', encoding='utf-8') as f:
            rules = json.load(f)
    except Exception:
        pass

metrics = rules.get('metrics', {})
max_file_lines = int(metrics.get('max_file_lines', 500))
max_func_lines = int(metrics.get('max_function_lines', 60))
max_nesting = int(metrics.get('max_nesting_depth', 4))
layer_boundaries = rules.get('layer_boundaries', [])

src_exts = ('.rs', '.cs', '.ts', '.tsx', '.js', '.jsx', '.py', '.go', '.kt', '.kts', '.java', '.c', '.cpp', '.cc', '.cxx', '.h', '.hpp', '.hxx', '.qml')
files_to_scan = []

if staged_only:
    res = subprocess.run(['git', '-C', target_path, 'diff', '--name-only', '--cached'], capture_output=True, text=True)
    for line in res.stdout.splitlines():
        if line.lower().endswith(src_exts) and os.path.isfile(os.path.join(target_path, line)):
            files_to_scan.append(os.path.join(target_path, line))
elif working_tree:
    is_git = subprocess.run(['git', '-C', target_path, 'rev-parse', '--is-inside-work-tree'], capture_output=True, text=True)
    if is_git.stdout.strip() == 'true':
        seen = set()
        for cmd in [
            ['git', '-C', target_path, 'diff', '--name-only', '--cached'],
            ['git', '-C', target_path, 'diff', '--name-only'],
            ['git', '-C', target_path, 'ls-files', '--others', '--exclude-standard']
        ]:
            r = subprocess.run(cmd, capture_output=True, text=True)
            for line in r.stdout.splitlines():
                if line and not re.match(r'^(\.agents|_agents)/', line) and line.lower().endswith(src_exts):
                    fp = os.path.join(target_path, line)
                    if os.path.isfile(fp) and fp not in seen:
                        seen.add(fp)
                        files_to_scan.append(fp)
    else:
        ignored_dirs = {'.git', '.gradle', 'build', '_agents', '.agents', 'node_modules', 'target', 'bin', 'obj'}
        for root, dirs, files in os.walk(target_path):
            dirs[:] = [d for d in dirs if d not in ignored_dirs]
            for f in files:
                if f.lower().endswith(src_exts):
                    files_to_scan.append(os.path.join(root, f))
else:
    ignored_dirs = {'.git', '.gradle', 'build', '_agents', '.agents', 'node_modules', 'target', 'bin', 'obj'}
    for root, dirs, files in os.walk(target_path):
        dirs[:] = [d for d in dirs if d not in ignored_dirs]
        for f in files:
            if f.lower().endswith(src_exts):
                files_to_scan.append(os.path.join(root, f))

violations = []
import_pattern = re.compile(r'^\s*(#include\s+[<"]|use\s+|import\s+|using\s+|from\s+)([^;>"]+)', re.IGNORECASE)
func_pattern = re.compile(r'^\s*((pub(\([^)]+\))?\s+)?(async\s+)?fn\s+\w+|def\s+\w+|func\s+(\([^)]+\)\s*)?\w+|function\s+\w+\s*\(|(@Composable\s+)?((public|private|protected|internal)\s+)?(expect\s+|actual\s+|override\s+|inline\s+|suspend\s+)*fun\s+\w+|(public|private|protected|internal)\s+(static\s+|async\s+|virtual\s+|override\s+)*[\w<>[\],\s]+\s+\w+\s*\(|(virtual\s+|static\s+|inline\s+|explicit\s+)*[\w:<>~*&]+\s+[\w:~]+\s*\([^;]*$)', re.IGNORECASE)
ctrl_pattern = re.compile(r'^\s*(if|for|while|match|switch)\b', re.IGNORECASE)

for fp in files_to_scan:
    rel = os.path.relpath(fp, target_path).replace('\\', '/')
    try:
        with open(fp, 'r', encoding='utf-8', errors='ignore') as f:
            lines = f.readlines()
    except Exception:
        continue

    if len(lines) > max_file_lines:
        violations.append({
            'Type': 'FileSizeLimit',
            'File': rel,
            'Line': len(lines),
            'Severity': 'Warning',
            'Message': f'File exceeds {max_file_lines} lines ({len(lines)} lines); consider modular decomposition'
        })

    active_rules = [r for r in layer_boundaries if re.search(r.get('path_pattern', ''), rel, re.IGNORECASE)]
    is_test_file = bool(re.search(r'(test|spec|tests|benches)[\\/._-]', rel, re.IGNORECASE))
    is_python = rel.lower().endswith('.py')
    min_space_indent = 999
    for scan_line in lines:
        m_sp = re.match(r'^( +)\S', scan_line)
        if m_sp:
            sp_len = len(m_sp.group(1))
            if 2 <= sp_len < min_space_indent:
                min_space_indent = sp_len
    indent_unit = 2 if min_space_indent == 2 else 4

    current_func_start = 0
    func_entry_depth = 0
    func_saw_open_brace = False
    brace_depth = 0
    py_func_indent = -1
    last_non_empty_line = 0

    for idx, line in enumerate(lines, 1):
        trimmed_line = line.strip()
        if trimmed_line:
            last_non_empty_line = idx

        if is_python:
            if not is_test_file and current_func_start > 0 and trimmed_line and not trimmed_line.startswith('#'):
                cur_indent = len(line) - len(line.lstrip(' \t'))
                if cur_indent <= py_func_indent:
                    span = last_non_empty_line - current_func_start
                    if span > max_func_lines:
                        violations.append({
                            'Type': 'FunctionSizeLimit',
                            'File': rel,
                            'Line': current_func_start,
                            'Severity': 'Warning',
                            'Message': f'Function starting at line {current_func_start} spans {span} lines (exceeds recommended limit of {max_func_lines})'
                        })
                    current_func_start = 0
                    py_func_indent = -1
            if not is_test_file and current_func_start == 0 and func_pattern.match(line):
                current_func_start = idx
                py_func_indent = len(line) - len(line.lstrip(' \t'))
        else:
            depth_before = brace_depth
            code_no_comment = re.sub(r'//.*$', '', line)
            open_count = code_no_comment.count('{')
            close_count = code_no_comment.count('}')
            brace_depth = max(0, brace_depth + open_count - close_count)

            if not is_test_file:
                if current_func_start == 0 and func_pattern.match(line) and (not re.search(r';\s*$', trimmed_line) or open_count > 0):
                    current_func_start = idx
                    func_entry_depth = depth_before
                    func_saw_open_brace = open_count > 0
                elif current_func_start > 0:
                    if open_count > 0:
                        func_saw_open_brace = True
                    if not func_saw_open_brace and (re.search(r';\s*$', trimmed_line) or (idx - current_func_start) > 6):
                        current_func_start = 0
                if current_func_start > 0 and func_saw_open_brace and brace_depth <= func_entry_depth:
                    span = idx - current_func_start + 1
                    if span > max_func_lines:
                        violations.append({
                            'Type': 'FunctionSizeLimit',
                            'File': rel,
                            'Line': current_func_start,
                            'Severity': 'Warning',
                            'Message': f'Function starting at line {current_func_start} spans {span} lines (exceeds recommended limit of {max_func_lines})'
                        })
                    current_func_start = 0
                    func_saw_open_brace = False

        if ctrl_pattern.match(line):
            leading_ws = line[:len(line) - len(line.lstrip(' \t'))]
            tab_count = leading_ws.count('\t')
            space_count = len(leading_ws) - tab_count
            depth = tab_count + (space_count // indent_unit)
            if depth > max_nesting:
                violations.append({
                    'Type': 'DeepNesting',
                    'File': rel,
                    'Line': idx,
                    'Severity': 'Warning',
                    'Message': f'Control block nesting depth of {depth} exceeds recommended limit of {max_nesting}'
                })

        m = import_pattern.match(line)
        if m and active_rules:
            import_target = m.group(2).lower()
            for r in active_rules:
                for forbidden in r.get('forbidden_imports', []):
                    pat = (r'\b' + forbidden + r'\b') if (re.match(r'^\w', forbidden) and re.search(r'\w$', forbidden)) else forbidden
                    if re.search(pat, import_target, re.IGNORECASE):
                        violations.append({
                            'Type': 'LayerBoundaryViolation',
                            'File': rel,
                            'Line': idx,
                            'Severity': 'Error',
                            'Message': f"Layer '{r.get('layer')}' illegally imports '{forbidden}': {r.get('message')}"
                        })

    if is_python and not is_test_file and current_func_start > 0:
        span = len(lines) - current_func_start + 1
        if span > max_func_lines:
            violations.append({
                'Type': 'FunctionSizeLimit',
                'File': rel,
                'Line': current_func_start,
                'Severity': 'Warning',
                'Message': f'Function starting at line {current_func_start} spans {span} lines (exceeds recommended limit of {max_func_lines})'
            })

errors = [v for v in violations if v['Severity'] == 'Error']
warnings = [v for v in violations if v['Severity'] == 'Warning']
is_pass = len(errors) == 0

if json_output:
    print(json.dumps({
        'status': 'pass' if is_pass else 'fail',
        'scanned_source_files': len(files_to_scan),
        'violations_count': len(violations),
        'error_count': len(errors),
        'warning_count': len(warnings),
        'violations': violations
    }))
else:
    if is_pass:
        print(f'Clean Architecture Linter: PASS ({len(files_to_scan)} files, 0 boundary errors)')
    else:
        print(f'Clean Architecture Linter: FAIL ({len(errors)} errors, {len(warnings)} warnings in {len(files_to_scan)} files)')
        for v in violations:
            print(f"  [{v['Severity']}: {v['Type']}] {v['File']}:{v['Line']} - {v['Message']}")

if not is_pass:
    sys.exit(1)
EOF
else
  if [[ "$JSON_OUTPUT" == "true" ]]; then
    echo '{"status":"fail","scanned_source_files":0,"violations_count":1,"error_count":1,"warning_count":0,"violations":[{"Type":"RuntimeDependency","File":"","Line":0,"Severity":"Error","Message":"python3 required for clean architecture linting"}]}'
  else
    echo "python3 required for clean architecture linting" >&2
  fi
  exit 1
fi
