#!/usr/bin/env bash
# ==============================================================================
# Deterministic test failure diagnostics and stack trace extractor.
# ==============================================================================
set -euo pipefail

REPO_ROOT=""
RESULTS_PATH=""
LOG_FILE=""
LOG_TEXT=""
RUN_TESTS=false
JSON_OUTPUT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-root)
      if [[ $# -lt 2 ]]; then echo "Error: --repo-root requires a value" >&2; exit 1; fi
      REPO_ROOT="$2"
      shift 2
      ;;
    --repo-root=*)
      REPO_ROOT="${1#*=}"
      shift
      ;;
    --results|-r)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      RESULTS_PATH="$2"
      shift 2
      ;;
    --results=*|-r=*)
      RESULTS_PATH="${1#*=}"
      shift
      ;;
    --log-file|-l)
      if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
      LOG_FILE="$2"
      shift 2
      ;;
    --log-file=*|-l=*)
      LOG_FILE="${1#*=}"
      shift
      ;;
    --log-text)
      if [[ $# -lt 2 ]]; then echo "Error: --log-text requires a value" >&2; exit 1; fi
      LOG_TEXT="$2"
      shift 2
      ;;
    --log-text=*)
      LOG_TEXT="${1#*=}"
      shift
      ;;
    --run)
      RUN_TESTS=true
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
      if [[ -z "$REPO_ROOT" ]]; then
        REPO_ROOT="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$REPO_ROOT" ]]; then
  SUPERPROJECT=$(git rev-parse --show-superproject-working-tree 2>/dev/null || true)
  if [[ -n "$SUPERPROJECT" ]]; then
    REPO_ROOT="$SUPERPROJECT"
  else
    TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null || true)
    if [[ -n "$TOPLEVEL" ]]; then
      REPO_ROOT="$TOPLEVEL"
      if [[ "$REPO_ROOT" =~ /(_agents|\.agents)$ ]]; then
        REPO_ROOT="$(dirname "$REPO_ROOT")"
      fi
    else
      REPO_ROOT="$(pwd)"
    fi
  fi
fi

if [[ "$RUN_TESTS" == "true" ]]; then
  if [[ -n "$(find "$REPO_ROOT" -maxdepth 3 \( -name "*.sln" -o -name "*.csproj" \) -type f 2>/dev/null | head -n 1)" ]]; then
    TRX_DIR="${REPO_ROOT}/TestResults"
    mkdir -p "$TRX_DIR"
    TRX_FILE="${TRX_DIR}/run_diagnostics.trx"
    rm -f "$TRX_FILE"
    (cd "$REPO_ROOT" && dotnet test --logger "trx;LogFileName=run_diagnostics.trx" --verbosity quiet) >/dev/null 2>&1 || true
    RESULTS_PATH="$TRX_FILE"
  fi
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$REPO_ROOT" "$RESULTS_PATH" "$LOG_FILE" "$LOG_TEXT" "$JSON_OUTPUT" << 'EOF'
import os, re, sys, glob, json
import xml.etree.ElementTree as ET

repo_root, custom_path, log_file, log_text, json_out_s = sys.argv[1:6]
json_out = json_out_s == 'true'

def clean_stack_trace(raw_stack):
    if not raw_stack:
        return ''
    filtered = []
    skip_re = re.compile(r'System\.Runtime\.|Microsoft\.VisualStudio\.TestPlatform\.|Xunit\.Sdk\.|NUnit\.Framework\.Internal\.')
    for line in raw_stack.splitlines():
        trimmed = line.strip()
        if not trimmed or skip_re.search(trimmed):
            continue
        filtered.append(trimmed)
        if len(filtered) >= 8:
            break
    return '\n'.join(filtered)

files = []
if custom_path:
    if os.path.exists(custom_path):
        if os.path.isdir(custom_path):
            files.extend(glob.glob(os.path.join(custom_path, '**/*.trx'), recursive=True))
            files.extend(glob.glob(os.path.join(custom_path, '**/*junit*.xml'), recursive=True))
            files.extend(glob.glob(os.path.join(custom_path, '**/*test*.xml'), recursive=True))
        else:
            files.append(os.path.abspath(custom_path))
else:
    candidates = [
        os.path.join(repo_root, 'TestResults'),
        os.path.join(repo_root, 'test-results'),
        os.path.join(repo_root, 'target/surefire-reports'),
        os.path.join(repo_root, 'build/test-results'),
        os.path.join(repo_root, 'Testing'),
        os.path.join(repo_root, 'build/Testing'),
        os.path.join(repo_root, '.pytest_cache')
    ]
    for c in candidates:
        if os.path.isdir(c):
            found = glob.glob(os.path.join(c, '**/*.trx'), recursive=True) + glob.glob(os.path.join(c, '**/*.xml'), recursive=True)
            found.sort(key=lambda p: os.path.getmtime(p), reverse=True)
            files.extend(found[:3])
    if not files:
        gradle_xmls = []
        for p in glob.glob(os.path.join(repo_root, '**/build/test-results/**/TEST-*.xml'), recursive=True):
            rel_parts = os.path.relpath(p, repo_root).split(os.sep)
            if len(rel_parts) <= 7:
                gradle_xmls.append(p)
        gradle_xmls.sort(key=lambda p: os.path.getmtime(p), reverse=True)
        files.extend(gradle_xmls[:5])

def local_tag(tag):
    return tag.split('}', 1)[-1] if '}' in tag else tag

failures = []
total_tests = 0
total_passed = 0

for f in files:
    try:
        tree = ET.parse(f)
        root = tree.getroot()
        # JUnit (namespace-agnostic)
        for tc in root.iter():
            if local_tag(tc.tag) != 'testcase':
                continue
            total_tests += 1
            fail = next((ch for ch in tc if local_tag(ch.tag) == 'failure'), None)
            if fail is not None:
                fail_text = (fail.text or '').strip()
                err_msg = fail.attrib.get('message', fail_text).strip()
                failures.append({
                    'TestName': f"{tc.attrib.get('classname', '')}.{tc.attrib.get('name', '')}",
                    'Outcome': 'Failed',
                    'Duration': tc.attrib.get('time'),
                    'ErrorMessage': err_msg,
                    'StackTrace': clean_stack_trace(fail.text or ''),
                    'ReportFile': os.path.basename(f)
                })
            else:
                total_passed += 1
        # TRX (namespace-agnostic)
        for utr in root.iter():
            if local_tag(utr.tag) != 'UnitTestResult':
                continue
            total_tests += 1
            outcome = utr.attrib.get('outcome')
            if outcome == 'Passed':
                total_passed += 1
            elif outcome == 'Failed':
                err_msg = ''
                stack = ''
                err_info = next((el for el in utr.iter() if local_tag(el.tag) == 'ErrorInfo'), None)
                if err_info is not None:
                    msg = next((el for el in err_info if local_tag(el.tag) == 'Message'), None)
                    st = next((el for el in err_info if local_tag(el.tag) == 'StackTrace'), None)
                    if msg is not None and msg.text:
                        err_msg = msg.text.strip()
                    if st is not None and st.text:
                        stack = clean_stack_trace(st.text)
                failures.append({
                    'TestName': utr.attrib.get('testName', ''),
                    'Outcome': 'Failed',
                    'Duration': utr.attrib.get('duration'),
                    'ErrorMessage': err_msg,
                    'StackTrace': stack,
                    'ReportFile': os.path.basename(f)
                })
    except Exception:
        pass

raw_log = ''
if log_file and os.path.isfile(log_file):
    try:
        with open(log_file, 'r', encoding='utf-8', errors='ignore') as lf:
            raw_log = lf.read()
    except Exception:
        pass
elif log_text:
    raw_log = log_text

if raw_log:
    log_lines = raw_log.splitlines()
    for i, raw_line in enumerate(log_lines):
        l = raw_line.strip()
        m = re.search(r'(?:FAILED|FAIL)\s+([A-Za-z0-9_.:]+)', l, re.IGNORECASE) or re.search(r'Test\s+([A-Za-z0-9_.]+)\s+failed', l, re.IGNORECASE)
        if m:
            test_name = m.group(1) or 'UnknownTest'
            err_msg = ''
            for k in range(i + 1, min(len(log_lines), i + 6)):
                if re.search(r'assert|error|exception|expected', log_lines[k], re.IGNORECASE):
                    err_msg = log_lines[k].strip()
                    break
            total_tests += 1
            failures.append({
                'TestName': test_name,
                'Outcome': 'Failed',
                'Duration': '0s',
                'ErrorMessage': err_msg,
                'StackTrace': '',
                'ReportFile': os.path.basename(log_file) if log_file else 'log-stream'
            })

is_pass = len(failures) == 0

if json_out:
    print(json.dumps({
        'status': 'pass' if is_pass else 'fail',
        'reports_scanned': len(files),
        'total_tests': total_tests,
        'passed_count': total_passed,
        'failed_count': len(failures),
        'failures': failures
    }))
else:
    print('=============================================')
    print('Test Failure Diagnostics Collector')
    print(f'Reports: {len(files)} | Tests: {total_tests} | Failed: {len(failures)}')
    print('=============================================')
    if is_pass:
        print('Diagnostics Status: PASS (0 test failures detected)')
    else:
        print(f'Diagnostics Status: FAIL ({len(failures)} test failures detected)')
        for fail in failures:
            print(f"\n  [FAILED] {fail['TestName']}")
            if fail.get('ErrorMessage'):
                print(f"  Error : {fail['ErrorMessage']}")
            if fail.get('StackTrace'):
                print("  Stack :")
                for sl in fail['StackTrace'].splitlines():
                    print(f"    {sl}")
    print('\n=============================================')

if not is_pass:
    sys.exit(1)
EOF
else
  if [[ "$JSON_OUTPUT" == "true" ]]; then
    echo '{"status":"fail","reports_scanned":0,"total_tests":0,"passed_count":0,"failed_count":1,"failures":[{"TestName":"RuntimeDependency","Outcome":"Failed","Duration":null,"ErrorMessage":"python3 required for test failure collection","StackTrace":"","ReportFile":""}]}'
  else
    echo 'python3 required for test failure collection' >&2
  fi
  exit 1
fi
