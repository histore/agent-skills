#!/usr/bin/env bash
# ==============================================================================
# Lints documentation integrity, validates internal relative links, and checks architecture parity.
# ==============================================================================
set -euo pipefail

REPO_ROOT=""
CHECK_PARITY=false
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
    --parity|--check-parity)
      CHECK_PARITY=true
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
  REPO_ROOT="$(pwd)"
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
  PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
  PY_BIN="python"
fi

if [[ -n "$PY_BIN" ]]; then
  "$PY_BIN" - "$REPO_ROOT" "$CHECK_PARITY" "$JSON_OUTPUT" << 'EOF'
import os, re, json, sys

repo_root = os.path.abspath(sys.argv[1])
check_parity = sys.argv[2] == 'true'
json_output = sys.argv[3] == 'true'

ignored_dirs = {'.git', '_agents', '.agents', 'node_modules', 'target', 'bin', 'obj', '.venv'}
md_files = []
for root, dirs, files in os.walk(repo_root):
    dirs[:] = [d for d in dirs if d not in ignored_dirs]
    for f in files:
        if f.lower().endswith('.md'):
            md_files.append(os.path.join(root, f))

link_pattern = re.compile(r'\[([^\]]+)\]\(([^)]+)\)')
fence_pattern = re.compile(r'^\s*(```|~~~)')
inline_code_pattern = re.compile(r'`[^`]+`')
broken_links = []
absolute_violations = []
total_checked = 0

for file_path in md_files:
    file_dir = os.path.dirname(file_path)
    rel_source = os.path.relpath(file_path, repo_root)
    in_code_block = False
    with open(file_path, 'r', encoding='utf-8', errors='ignore') as fp:
        for idx, line in enumerate(fp, 1):
            if fence_pattern.match(line):
                in_code_block = not in_code_block
                continue
            if in_code_block:
                continue
            clean_line = inline_code_pattern.sub('', line)
            for match in link_pattern.finditer(clean_line):
                target = match.group(2).strip()
                if re.match(r'^(https?://|mailto:|#)', target):
                    continue
                if target.startswith('file://') or re.match(r'^[A-Za-z]:[\\/]', target) or (target.startswith('/') and not target.startswith('//')):
                    absolute_violations.append({'SourceFile': rel_source, 'Line': idx, 'Target': target})
                    continue
                target_path = target.split('#')[0].split('?')[0]
                if not target_path:
                    continue
                total_checked += 1
                resolved = os.path.normpath(os.path.join(file_dir, target_path))
                if not os.path.exists(resolved):
                    broken_links.append({'SourceFile': rel_source, 'Line': idx, 'Target': target, 'Resolved': resolved})

parity_mismatches = []
roadmap_missing = False
unregistered_features = []
if check_parity:
    src_dir = os.path.join(repo_root, 'src')
    arch_mod_dir = os.path.join(repo_root, 'docs', 'architecture', 'modules')
    if os.path.isdir(src_dir) and os.path.isdir(arch_mod_dir):
        for entry in sorted(os.listdir(src_dir)):
            mod_path = os.path.join(src_dir, entry)
            if os.path.isdir(mod_path):
                expected_spec = os.path.join(arch_mod_dir, f'{entry}.md')
                if not os.path.isfile(expected_spec):
                    parity_mismatches.append(f"Module 'src/{entry}' missing spec in docs/architecture/modules/{entry}.md")

    # Deterministic Roadmap & Feature Registry parity check (no code-to-feature heuristics)
    features_dir = os.path.join(repo_root, 'docs', 'features')
    roadmap_file = os.path.join(repo_root, 'docs', 'ROADMAP.md')
    if os.path.isdir(features_dir):
        feat_files = sorted(f for f in os.listdir(features_dir) if f.startswith('FEAT-') and f.lower().endswith('.md') and os.path.isfile(os.path.join(features_dir, f)))
        if feat_files:
            if not os.path.isfile(roadmap_file):
                roadmap_missing = True
                parity_mismatches.append(f"Missing docs/ROADMAP.md while {len(feat_files)} feature spec(s) exist in docs/features/")
                unregistered_features.extend(f"docs/features/{f}" for f in feat_files)
            else:
                with open(roadmap_file, 'r', encoding='utf-8', errors='ignore') as rfp:
                    roadmap_text = rfp.read()
                for f in feat_files:
                    if f not in roadmap_text:
                        unregistered_features.append(f"docs/features/{f}")
                        parity_mismatches.append(f"Feature spec 'docs/features/{f}' is not registered in docs/ROADMAP.md")

is_pass = len(broken_links) == 0 and len(absolute_violations) == 0 and len(parity_mismatches) == 0

if json_output:
    print(json.dumps({
        'status': 'pass' if is_pass else 'fail',
        'scanned_markdowns': len(md_files),
        'links_checked': total_checked,
        'broken_links_count': len(broken_links),
        'broken_links': broken_links,
        'absolute_violations_count': len(absolute_violations),
        'absolute_violations': absolute_violations,
        'roadmap_missing': roadmap_missing,
        'unregistered_features': unregistered_features,
        'parity_mismatches': parity_mismatches
    }))
else:
    print('=============================================')
    print('Deterministic Documentation & Link Integrity Linter')
    print(f'Markdown Files: {len(md_files)} | Links Checked: {total_checked}')
    print('=============================================')
    if is_pass:
        print('Documentation Status: PASS (0 broken relative links, 0 absolute path violations)')
    else:
        print(f'Documentation Status: FAIL ({len(broken_links)} broken links, {len(absolute_violations)} absolute violations, {len(parity_mismatches)} parity gaps)')
        for av in absolute_violations:
            print(f"  [Absolute Path Violation] {av['SourceFile']}:{av['Line']} -> {av['Target']} (must use relative path)")
        for bl in broken_links:
            print(f"  [Broken Link] {bl['SourceFile']}:{bl['Line']} -> {bl['Target']}")
        for pm in parity_mismatches:
            print(f"  [Parity Gap] {pm}")
    print('=============================================')

if not is_pass:
    sys.exit(1)
EOF
else
  if [[ "$JSON_OUTPUT" == "true" ]]; then
    echo '{"status":"fail","scanned_markdowns":0,"links_checked":0,"broken_links_count":0,"broken_links":[],"absolute_violations_count":0,"absolute_violations":[],"parity_mismatches":["python3 required for docs linting"]}'
  else
    echo "python3 required for docs linting" >&2
  fi
  exit 1
fi
