#!/usr/bin/env bash
# inspect-feature-specs.sh - Inspects, queries, and scaffolds modular living feature specifications with zero token overhead.
set -euo pipefail

REPO_ROOT=""
ACTION="list"
FILTER_PHASE=""
FILTER_ID=""
CONCEPT_ID=""
NEW_TITLE=""
NEW_SCOPE="CORE"
NEW_RELEASE="v0.1.0"
JSON_OUTPUT=0
CHECK_DRIFT=0
UPDATE_STATE=0
CHECK_CONCEPT_READINESS=0
VALIDATE_FEATURE=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo-root|--RepoRoot|-RepoRoot)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            REPO_ROOT="$2"
            shift 2
            ;;
        --list|-List|-l)
            ACTION="list"
            shift
            ;;
        --phase|-Phase|-p)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            FILTER_PHASE="$2"
            shift 2
            ;;
        --id|-Id|-i)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            FILTER_ID="$2"
            shift 2
            ;;
        --concept-id|-ConceptId)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            CONCEPT_ID="$2"
            shift 2
            ;;
        --concept-id=*|-ConceptId=*)
            CONCEPT_ID="${1#*=}"
            shift
            ;;
        --new|-New|-n)
            ACTION="new"
            shift
            ;;
        --new-concept|-NewConcept|--concept|-Concept)
            ACTION="new-concept"
            shift
            ;;
        --archive-concept|-ArchiveConcept)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            ACTION="archive-concept"
            FILTER_ID="$2"
            shift 2
            ;;
        --check-concept-readiness|-CheckConceptReadiness)
            CHECK_CONCEPT_READINESS=1
            shift
            ;;
        --validate-feature|-ValidateFeature)
            VALIDATE_FEATURE=1
            shift
            ;;
        --title|-Title|-t)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            NEW_TITLE="$2"
            shift 2
            ;;
        --scope|-Scope|-s)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            NEW_SCOPE="$2"
            shift 2
            ;;
        --target-release|-TargetRelease|-r)
            if [[ $# -lt 2 ]]; then echo "Error: $1 requires a value" >&2; exit 1; fi
            NEW_RELEASE="$2"
            shift 2
            ;;
        --check-drift|-CheckDrift|-d)
            CHECK_DRIFT=1
            shift
            ;;
        --update-state|-UpdateState|-u)
            UPDATE_STATE=1
            shift
            ;;
        --json|-JsonOutput|-j)
            JSON_OUTPUT=1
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

if [ -z "$REPO_ROOT" ]; then
    REPO_ROOT="$(pwd)"
fi

PY_BIN=""
if command -v python3 &>/dev/null && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY_BIN="python3"
elif command -v python &>/dev/null && python -c 'import sys; sys.exit(0 if sys.version_info[0]>=3 else 1)' >/dev/null 2>&1; then
    PY_BIN="python"
fi

FEATURES_DIR="$REPO_ROOT/docs/features"
ROADMAP_FILE="$REPO_ROOT/docs/ROADMAP.md"
STATE_FILE="$REPO_ROOT/docs/.spec-state.json"

# Template resolution
TEMPLATE_PATH=""
for t in "$REPO_ROOT/docs/templates/FEATURE_SPEC_TEMPLATE.md" \
         "$REPO_ROOT/_agents/docs/templates/FEATURE_SPEC_TEMPLATE.md" \
         "$REPO_ROOT/.agents/docs/templates/FEATURE_SPEC_TEMPLATE.md"; do
    if [ -f "$t" ]; then
        TEMPLATE_PATH="$t"
        break
    fi
done

CONCEPT_TEMPLATE_PATH=""
for t in "$REPO_ROOT/docs/templates/CONCEPT_TEMPLATE.md" \
         "$REPO_ROOT/_agents/docs/templates/CONCEPT_TEMPLATE.md" \
         "$REPO_ROOT/.agents/docs/templates/CONCEPT_TEMPLATE.md"; do
    if [ -f "$t" ]; then
        CONCEPT_TEMPLATE_PATH="$t"
        break
    fi
done

CONCEPTS_DIR_NAME="concepts"
if [ -d "$REPO_ROOT/docs/concept" ] && [ ! -d "$REPO_ROOT/docs/concepts" ]; then
    CONCEPTS_DIR_NAME="concept"
fi
CONCEPTS_DRAFT_DIR="$REPO_ROOT/docs/$CONCEPTS_DIR_NAME/drafts"
CONCEPTS_ARCHIVE_DIR="$REPO_ROOT/docs/$CONCEPTS_DIR_NAME/archive"

# Helper: safe literal template substitution (avoids sed '/' and '&' delimiter collisions)
render_template() {
    local tmpl="$1"
    local dest="$2"
    shift 2
    if [ -n "$PY_BIN" ]; then
        "$PY_BIN" - "$tmpl" "$dest" "$@" << 'PYEOF'
import sys
tmpl_path, dest_path = sys.argv[1], sys.argv[2]
pairs = sys.argv[3:]
with open(tmpl_path, 'r', encoding='utf-8', errors='ignore') as f:
    text = f.read()
for i in range(0, len(pairs) - 1, 2):
    text = text.replace(pairs[i], pairs[i + 1])
with open(dest_path, 'w', encoding='utf-8', newline='\n') as f:
    f.write(text)
PYEOF
    else
        cp -f "$tmpl" "$dest"
        while [[ $# -ge 2 ]]; do
            local key="$1"
            local val="$2"
            shift 2
            python_free_val=$(printf '%s' "$val" | sed 's/[&|\\]/\\&/g')
            local esc_key
            esc_key=$(printf '%s' "$key" | sed 's/[.[\*^$()+?{|]/\\&/g')
            sed "s|${esc_key}|${python_free_val}|g" "$dest" > "${dest}.tmp" && mv "${dest}.tmp" "$dest"
        done
    fi
}

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

check_concept_readiness() {
    local cid_raw="$1"
    local cid
    cid=$(printf '%s' "$cid_raw" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
    if [ -n "$PY_BIN" ]; then
        "$PY_BIN" - "$CONCEPTS_DRAFT_DIR" "$CONCEPTS_DIR_NAME" "$cid" "$JSON_OUTPUT" << 'PYEOF'
import json, os, re, sys

drafts_dir, concepts_dir_name, cid, json_str = sys.argv[1:5]
json_out = json_str == "1"

def emit(res):
    if json_out:
        print(json.dumps(res, separators=(",", ":")))
    else:
        print(f"Concept Readiness ({res['concept_id']}): {res['status'].upper()}")
        if res["file"]:
            print(f"  File: {res['file']}")
        print(f"  Open Questions: {res['open_questions_count']} | Unchecked Readiness: {res['unchecked_readiness_count']} | Placeholders: {res['placeholder_count']}")
        for iss in res["issues"]:
            print(f"  - {iss}")

def line_placeholder_count(line, in_yaml_fence=False):
    count = 0
    if in_yaml_fence:
        if re.search(r'\b(?:TBD|TODO|FIXME|TBA)\b', line, re.I) or re.search(r'\b(?:FEAT|CONCEPT)-[A-Z0-9]+-XXX\b', line) or re.search(r'<[A-Za-z][^<>=\r\n]{0,60}>', line):
            count += 1
        return count
    clean = re.sub(r'`[^`]*`', '', line)
    count += len(tbd_re.findall(clean))
    count += len(re.findall(r'\b(?:OPEN|TO\s+CLARIFY)\b', clean))
    count += len(re.findall(r'\b(?:FEAT|CONCEPT)-[A-Z0-9]+-XXX\b', clean))
    for am in angle_re.finditer(clean):
        inner = am.group(1).strip()
        if re.match(r'^(https?://|mailto:)', inner, re.I):
            continue
        tag_word = inner.split()[0].lower()
        if tag_word in allowed_html:
            continue
        count += 1
    return count

def check_markdown_links(file_path):
    file_dir = os.path.dirname(file_path)
    broken = []
    absolute = []
    with open(file_path, "r", encoding="utf-8", errors="ignore") as f:
        flines = f.read().splitlines()
    in_c = False
    for idx, fl in enumerate(flines, 1):
        if re.match(r'^\s*(```|~~~)', fl):
            in_c = not in_c
            continue
        if in_c:
            continue
        clean = re.sub(r'`[^`]*`', '', fl)
        for lm in re.finditer(r'\[([^\]]+)\]\(([^)]+)\)', clean):
            raw_t = lm.group(2).strip()
            if re.match(r'^(https?://|mailto:|#)', raw_t, re.I):
                continue
            if re.match(r'^file://', raw_t, re.I) or re.match(r'^[A-Za-z]:[\\/]', raw_t) or (raw_t.startswith('/') and not raw_t.startswith('//')):
                absolute.append(f"Line {idx}: {raw_t}")
                continue
            tp = raw_t.split('#')[0].split('?')[0]
            if not tp.strip():
                continue
            resolved = os.path.normpath(os.path.join(file_dir, tp))
            if not os.path.exists(resolved):
                broken.append(f"Line {idx}: {raw_t}")
    return broken, absolute

if not cid or not os.path.isdir(drafts_dir):
    emit({
        "status": "not_found",
        "concept_id": cid,
        "file": "",
        "open_questions_count": 0,
        "unchecked_readiness_count": 0,
        "placeholder_count": 0,
        "broken_links_count": 0,
        "absolute_violations_count": 0,
        "issues": [f"Concept draft '{cid}' not found in docs/{concepts_dir_name}/drafts"],
    })
    sys.exit(1)

drafts = sorted(f for f in os.listdir(drafts_dir) if f.endswith(".md") and os.path.isfile(os.path.join(drafts_dir, f)))
matched_name = None
id_re = re.compile(rf'^\s*id:\s*["\']?{re.escape(cid)}["\']?\s*$', re.M)
for fname in drafts:
    fpath = os.path.join(drafts_dir, fname)
    with open(fpath, "r", encoding="utf-8", errors="ignore") as f:
        if id_re.search(f.read()):
            matched_name = fname
            break
if not matched_name:
    for fname in drafts:
        if cid in fname:
            matched_name = fname
            break

if not matched_name:
    emit({
        "status": "not_found",
        "concept_id": cid,
        "file": "",
        "open_questions_count": 0,
        "unchecked_readiness_count": 0,
        "placeholder_count": 0,
        "broken_links_count": 0,
        "absolute_violations_count": 0,
        "issues": [f"Concept draft '{cid}' not found in docs/{concepts_dir_name}/drafts"],
    })
    sys.exit(1)

rel_path = f"docs/{concepts_dir_name}/drafts/{matched_name}"
full_path = os.path.join(drafts_dir, matched_name)
with open(full_path, "r", encoding="utf-8", errors="ignore") as f:
    raw_content = f.read()
lines = raw_content.splitlines()

m_status = re.search(r'^\s*status:\s*["\']?([A-Za-z_]+)["\']?', raw_content, re.M)
concept_status = m_status.group(1).upper() if m_status else ""

has_non_goals = False
has_readiness = False
total_readiness_boxes = 0
open_q_count = 0
unchecked_readiness_count = 0
placeholder_count = 0

in_code = False
is_yaml_fence = False
in_readiness = False
in_open_q = False
allowed_html = {
    "br", "hr", "p", "b", "i", "u", "em", "strong", "code", "pre",
    "ul", "ol", "li", "details", "summary", "sup", "sub", "kbd", "a",
    "img", "div", "span", "table", "tr", "td", "th", "h1", "h2", "h3", "h4", "blockquote"
}

fence_re = re.compile(r'^\s*(```|~~~)(.*)$')
tbd_re = re.compile(r'\b(?:TBD|TODO|FIXME|TBA|WIP)\b', re.I)
angle_re = re.compile(r'(?<!\w)<(?![\s=!/])([A-Za-z][^<>=\r\n]{0,60})(?<!\s)>')

for line in lines:
    fm = fence_re.match(line)
    if fm:
        if not in_code:
            in_code = True
            is_yaml_fence = bool(re.match(r'^ya?ml$', fm.group(2).strip(), re.I))
        else:
            in_code = False
            is_yaml_fence = False
        continue

    if in_code:
        if is_yaml_fence:
            placeholder_count += line_placeholder_count(line, True)
        continue

    if re.match(r'^\s*---\s*$', line):
        in_readiness = False
        in_open_q = False
        continue

    if re.match(r'^\s*(?:#{1,4}\s+.*(?:Non-Goals|Out of Scope)|[-*]\s+\*\*Non-Goals)', line, re.I):
        has_non_goals = True
    if re.match(r'^\s*#{1,4}\s+.*Pre-Distillation Readiness Checklist', line, re.I):
        has_readiness = True
        in_readiness = True
        in_open_q = False
        continue
    if re.match(r'^\s*#{1,4}\s+.*(?:Deferred|Safe Defaults|Low-Priority|Non-Blocking)', line, re.I):
        in_open_q = False
        in_readiness = False
    elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Open Questions|Open Points|Unresolved|Clarifications)', line, re.I):
        in_open_q = True
        in_readiness = False
    elif re.match(r'^\s*#{1,2}\s+', line):
        in_readiness = False
        in_open_q = False

    if in_readiness:
        if re.match(r'^\s*[-*]\s+\[\s\]', line):
            unchecked_readiness_count += 1
            total_readiness_boxes += 1
        elif re.match(r'^\s*[-*]\s+\[[xX]\]', line):
            total_readiness_boxes += 1
    elif re.match(r'^\s*[-*]\s+\[\s\]\s+\*{0,2}Q-\d+', line) or (in_open_q and re.match(r'^\s*[-*]\s+\[\s\]', line)) or re.match(r'^\s*[-*]\s+\*{0,2}Q-\d+\*{0,2}\s*:.*\b(?:OPEN|TBD|TO\s+CLARIFY)\b', line):
        open_q_count += 1

    placeholder_count += line_placeholder_count(line, False)

broken_links, abs_violations = check_markdown_links(full_path)

issues = []
if concept_status == "ARCHIVED":
    issues.append(f"Concept '{cid}' has status ARCHIVED and cannot be distilled from drafts")
if not has_non_goals:
    issues.append("Missing 'Non-Goals / Out of Scope' section")
if not has_readiness:
    issues.append("Missing 'Pre-Distillation Readiness Checklist' section")
elif total_readiness_boxes < 7:
    issues.append(f"Pre-Distillation Readiness Checklist must cover all 7 dimensions (found {total_readiness_boxes} item(s))")
if open_q_count > 0:
    issues.append(f"Found {open_q_count} unchecked open question(s) ([ ] Q-*)")
if unchecked_readiness_count > 0:
    issues.append(f"Found {unchecked_readiness_count} unchecked item(s) in Pre-Distillation Readiness Checklist")
if placeholder_count > 0:
    issues.append(f"Found {placeholder_count} unresolved TBD/placeholder token(s) outside code spans")
for bl in broken_links:
    issues.append(f"Broken relative link ({bl})")
for av in abs_violations:
    issues.append(f"Absolute path violation ({av})")

status_val = "blocked" if issues else "ready"
res = {
    "status": status_val,
    "concept_id": cid,
    "file": rel_path,
    "open_questions_count": open_q_count,
    "unchecked_readiness_count": unchecked_readiness_count,
    "placeholder_count": placeholder_count,
    "broken_links_count": len(broken_links),
    "absolute_violations_count": len(abs_violations),
    "issues": issues,
}
emit(res)
sys.exit(0 if status_val == "ready" else 1)
PYEOF
        return $?
    else
        echo '{"status":"not_found","concept_id":"'"$(json_escape "$cid")"'","file":"","open_questions_count":0,"unchecked_readiness_count":0,"placeholder_count":0,"issues":["python3 required for concept readiness check"]}'
        return 1
    fi
}

# Action: Concept Pre-Distillation Readiness Check (--check-concept-readiness)
if [ "$CHECK_CONCEPT_READINESS" -eq 1 ]; then
    TARGET_CID="$CONCEPT_ID"
    if [ -z "$TARGET_CID" ] && [[ "$FILTER_ID" =~ ^CONCEPT- ]]; then
        TARGET_CID="$FILTER_ID"
    fi
    check_concept_readiness "$TARGET_CID"
    exit $?
fi

validate_feature_specs() {
    local target_id="$1"
    if [ -n "$PY_BIN" ]; then
        "$PY_BIN" - "$FEATURES_DIR" "$ROADMAP_FILE" "$target_id" "$JSON_OUTPUT" << 'PYEOF'
import json, os, re, sys

features_dir, roadmap_file, target_id, json_str = sys.argv[1:5]
json_out = json_str == "1"
target_id = target_id.strip()

tbd_re = re.compile(r'\b(?:TBD|TODO|FIXME|TBA|WIP)\b', re.I)
angle_re = re.compile(r'(?<!\w)<(?![\s=!/])([A-Za-z][^<>=\r\n]{0,60})(?<!\s)>')
allowed_html = {
    "br", "hr", "p", "b", "i", "u", "em", "strong", "code", "pre",
    "ul", "ol", "li", "details", "summary", "sup", "sub", "kbd", "a",
    "img", "div", "span", "table", "tr", "td", "th", "h1", "h2", "h3", "h4", "blockquote"
}

def line_placeholder_count(line, in_yaml_fence=False):
    count = 0
    if in_yaml_fence:
        if tbd_re.search(line) or re.search(r'\b(?:FEAT|CONCEPT)-[A-Z0-9]+-XXX\b', line) or re.search(r'<[A-Za-z][^<>=\r\n]{0,60}>', line):
            count += 1
        return count
    clean = re.sub(r'`[^`]*`', '', line)
    count += len(tbd_re.findall(clean))
    count += len(re.findall(r'\b(?:OPEN|TO\s+CLARIFY)\b', clean))
    count += len(re.findall(r'\b(?:FEAT|CONCEPT)-[A-Z0-9]+-XXX\b', clean))
    for am in angle_re.finditer(clean):
        inner = am.group(1).strip()
        if re.match(r'^(https?://|mailto:)', inner, re.I):
            continue
        if inner.split()[0].lower() in allowed_html:
            continue
        count += 1
    return count

def check_links(fpath):
    fdir = os.path.dirname(fpath)
    broken, absolute = [], []
    with open(fpath, "r", encoding="utf-8", errors="ignore") as f:
        flines = f.read().splitlines()
    in_c = False
    for idx, fl in enumerate(flines, 1):
        if re.match(r'^\s*(```|~~~)', fl):
            in_c = not in_c
            continue
        if in_c:
            continue
        clean = re.sub(r'`[^`]*`', '', fl)
        for lm in re.finditer(r'\[([^\]]+)\]\(([^)]+)\)', clean):
            raw_t = lm.group(2).strip()
            if re.match(r'^(https?://|mailto:|#)', raw_t, re.I):
                continue
            if re.match(r'^file://', raw_t, re.I) or re.match(r'^[A-Za-z]:[\\/]', raw_t) or (raw_t.startswith('/') and not raw_t.startswith('//')):
                absolute.append(f"Line {idx}: {raw_t}")
                continue
            tp = raw_t.split('#')[0].split('?')[0]
            if not tp.strip():
                continue
            if not os.path.exists(os.path.normpath(os.path.join(fdir, tp))):
                broken.append(f"Line {idx}: {raw_t}")
    return broken, absolute

if not os.path.isdir(features_dir):
    res = {"status": "not_found", "feature_id": target_id, "file": "", "issues": ["docs/features directory not found"]}
    print(json.dumps(res, separators=(",", ":")) if json_out else "docs/features directory not found.")
    sys.exit(1)

feat_files = sorted(f for f in os.listdir(features_dir) if f.startswith("FEAT-") and f.endswith(".md"))
known_ids = set()
meta_map = {}
for fname in feat_files:
    fp = os.path.join(features_dir, fname)
    with open(fp, "r", encoding="utf-8", errors="ignore") as f:
        txt = f.read()
    m = re.search(r'^\s*id:\s*["\']?([A-Za-z0-9_-]+)["\']?', txt, re.M)
    fid = m.group(1) if m else os.path.splitext(fname)[0]
    known_ids.add(fid)
    meta_map[fname] = (fid, txt)

roadmap_txt = ""
if os.path.isfile(roadmap_file):
    with open(roadmap_file, "r", encoding="utf-8", errors="ignore") as rf:
        roadmap_txt = rf.read()

def validate_one(fname):
    fid, raw = meta_map[fname]
    fp = os.path.join(features_dir, fname)
    lines = raw.splitlines()
    has_exec = has_story = has_ac = has_ng = has_arch = has_trace = False
    concrete_ac = open_q = placeholders = 0
    in_code = is_yaml = in_open_q = in_ac = in_ac_block = False
    ac_given = ac_when = ac_then = False

    def flush_ac():
        nonlocal concrete_ac, in_ac_block, ac_given, ac_when, ac_then
        if in_ac_block and ac_given and ac_when and ac_then:
            concrete_ac += 1
        in_ac_block = ac_given = ac_when = ac_then = False

    for line in lines:
        fm = re.match(r'^\s*(```|~~~)(.*)$', line)
        if fm:
            if not in_code:
                in_code = True
                is_yaml = bool(re.match(r'^ya?ml$', fm.group(2).strip(), re.I))
            else:
                in_code = False
                is_yaml = False
            continue
        if in_code:
            if is_yaml:
                placeholders += line_placeholder_count(line, True)
            continue
        if re.match(r'^\s*---\s*$', line):
            flush_ac()
            in_open_q = False
            continue
        if re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Executive Summary|Summary)', line, re.I):
            flush_ac(); has_exec = True; in_ac = False; in_open_q = False
        elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?User Story', line, re.I):
            flush_ac(); has_story = True; in_ac = False; in_open_q = False
        elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?Acceptance Criteria', line, re.I):
            flush_ac(); has_ac = True; in_ac = True; in_open_q = False
        elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Non-Goals|Out of Scope)', line, re.I):
            flush_ac(); has_ng = True; in_ac = False; in_open_q = False
        elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Architecture|Technical Constraints)', line, re.I):
            flush_ac(); has_arch = True; in_ac = False; in_open_q = False
        elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Traceability|Verification)', line, re.I):
            flush_ac(); has_trace = True; in_ac = False; in_open_q = False
        elif re.match(r'^\s*#{1,4}\s+.*(?:Deferred|Safe Defaults|Low-Priority|Non-Blocking)', line, re.I):
            flush_ac(); in_open_q = False; in_ac = False
        elif re.match(r'^\s*#{1,3}\s+(?:\d+\.\s*)?(?:Open Questions|Open Points|Unresolved|Clarifications)', line, re.I):
            flush_ac(); in_open_q = True; in_ac = False
        elif re.match(r'^\s*#{1,2}\s+', line):
            flush_ac(); in_open_q = False; in_ac = False

        if (in_open_q and re.match(r'^\s*[-*]\s+\[\s\]', line)) or re.match(r'^\s*[-*]\s+\[\s\]\s+\*{0,2}Q-\d+', line) or re.match(r'^\s*[-*]\s+\*{0,2}Q-\d+\*{0,2}\s*:.*\b(?:OPEN|TBD|TO\s+CLARIFY)\b', line):
            open_q += 1
        if in_ac:
            if re.match(r'^\s*[-*]\s+\[[ xX]\]\s+\*{0,2}AC-\d+', line):
                flush_ac()
                in_ac_block = True
                ac_given = bool(re.search(r'\bGiven\b', line, re.I))
                ac_when = bool(re.search(r'\bWhen\b', line, re.I))
                ac_then = bool(re.search(r'\bThen\b', line, re.I))
            elif in_ac_block and re.match(r'^\s+[-*]?\s*\S', line):
                if re.search(r'\bGiven\b', line, re.I): ac_given = True
                if re.search(r'\bWhen\b', line, re.I): ac_when = True
                if re.search(r'\bThen\b', line, re.I): ac_then = True
            elif in_ac_block and re.match(r'^\s*[-*]\s+\[[ xX]\]', line):
                flush_ac()
        placeholders += line_placeholder_count(line, False)
    flush_ac()

    missing = []
    if not has_exec: missing.append("Executive Summary")
    if not has_story: missing.append("User Story")
    if not has_ac: missing.append("Acceptance Criteria")
    if not has_ng: missing.append("Non-Goals / Out of Scope")
    if not has_arch: missing.append("Architecture & Technical Constraints")
    if not has_trace: missing.append("Traceability & Verification")

    issues = []
    for req_f in ("id", "title", "phase", "status", "scope", "target_release"):
        if not re.search(rf'^\s*{req_f}\s*:\s*\S+', raw, re.M):
            issues.append(f"Missing frontmatter field '{req_f}'")
    if missing:
        issues.append("Missing required section(s): " + ", ".join(missing))
    if has_ac and concrete_ac == 0:
        issues.append("No concrete Given-When-Then acceptance criterion (AC-*) found")
    if open_q > 0:
        issues.append(f"Found {open_q} open question(s) in feature specification")
    if placeholders > 0:
        issues.append(f"Found {placeholders} unresolved TBD/placeholder token(s) outside code spans")

    broken, absolute = check_links(fp)
    for bl in broken:
        issues.append(f"Broken relative link ({bl})")
    for av in absolute:
        issues.append(f"Absolute path violation ({av})")

    broken_deps = 0
    dep_ids = []
    dm = re.search(r'^\s*depends_on:\s*\[([^\]]*)\]', raw, re.M)
    if dm:
        dep_ids = re.findall(r'FEAT-[A-Za-z0-9_-]+', dm.group(1))
    else:
        in_dep_list = False
        for dl in lines:
            if re.match(r'^\s*depends_on:\s*(?:#.*)?$', dl):
                in_dep_list = True
                continue
            if in_dep_list:
                lm = re.match(r'^\s+[-*]\s+["\']?(FEAT-[A-Za-z0-9_-]+)["\']?', dl)
                if lm:
                    dep_ids.append(lm.group(1))
                elif re.match(r'^\s*$', dl) or re.match(r'^\s+#', dl):
                    continue
                else:
                    in_dep_list = False
    for dep in dict.fromkeys(dep_ids):
        if dep not in known_ids:
            broken_deps += 1
            issues.append(f"Broken depends_on reference: '{dep}' does not exist in docs/features/")

    if roadmap_txt and (fname not in roadmap_txt) and (fid not in roadmap_txt):
        issues.append(f"Feature '{fid}' ({fname}) is not registered in docs/ROADMAP.md")

    return {
        "status": "blocked" if issues else "ready",
        "feature_id": fid,
        "file": f"docs/features/{fname}",
        "open_questions_count": open_q,
        "placeholder_count": placeholders,
        "broken_links_count": len(broken),
        "absolute_violations_count": len(absolute),
        "broken_depends_count": broken_deps,
        "missing_sections": missing,
        "issues": issues,
    }

if target_id:
    matched = None
    for fname in feat_files:
        if meta_map[fname][0] == target_id:
            matched = fname
            break
    if not matched:
        for fname in feat_files:
            if target_id in fname:
                matched = fname
                break
    if not matched:
        nf = {"status": "not_found", "feature_id": target_id, "file": "", "open_questions_count": 0, "placeholder_count": 0, "broken_links_count": 0, "absolute_violations_count": 0, "broken_depends_count": 0, "missing_sections": [], "issues": [f"Feature specification '{target_id}' not found in docs/features/"]}
        print(json.dumps(nf, separators=(",", ":")) if json_out else f"Feature '{target_id}' not found.")
        sys.exit(1)
    r = validate_one(matched)
    if json_out:
        print(json.dumps(r, separators=(",", ":")))
    else:
        print(f"Feature Validation ({r['feature_id']}): {r['status'].upper()}")
        print(f"  File: {r['file']}")
        for iss in r["issues"]:
            print(f"  - {iss}")
    sys.exit(0 if r["status"] == "ready" else 1)
else:
    results = [validate_one(fn) for fn in feat_files]
    blocked_cnt = sum(1 for r in results if r["status"] != "ready")
    agg_status = "blocked" if blocked_cnt > 0 else "ready"
    agg = {"status": agg_status, "total": len(results), "ready_count": len(results) - blocked_cnt, "blocked_count": blocked_cnt, "features": results}
    if json_out:
        print(json.dumps(agg, separators=(",", ":")))
    else:
        print(f"Feature Validation Summary: {agg_status.upper()} ({agg['ready_count']}/{agg['total']} ready, {blocked_cnt} blocked)")
        for r in results:
            if r["status"] != "ready":
                print(f"  [{r['feature_id']}] {r['file']}")
                for iss in r["issues"]:
                    print(f"    - {iss}")
    sys.exit(0 if agg_status == "ready" else 1)
PYEOF
        return $?
    else
        echo '{"status":"error","issues":["python3 required for feature validation"]}'
        return 1
    fi
}

# Action: Feature Specification Consistency & Readiness Check (--validate-feature)
if [ "$VALIDATE_FEATURE" -eq 1 ]; then
    validate_feature_specs "$FILTER_ID"
    exit $?
fi

# Action: Scaffolding a new concept draft
if [ "$ACTION" = "new-concept" ]; then
    if [ -n "$CONCEPT_ID" ]; then
        CID="$CONCEPT_ID"
    elif [ -n "$FILTER_ID" ] && [[ "$FILTER_ID" =~ ^CONCEPT- ]]; then
        CID="$FILTER_ID"
    else
        CID="CONCEPT-${NEW_SCOPE}-001"
    fi
    if [ -z "$NEW_TITLE" ]; then
        NEW_TITLE="Concept $CID"
    fi
    SLUG=$(echo "$NEW_TITLE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-zA-Z0-9]+/-/g' | sed -E 's/^-+|-+$//g')
    FILE_NAME="${CID}-${SLUG}.md"
    mkdir -p "$CONCEPTS_DRAFT_DIR"
    TARGET_FILE="$CONCEPTS_DRAFT_DIR/$FILE_NAME"

    if [ -f "$TARGET_FILE" ]; then
        echo "Error: Concept draft already exists: $TARGET_FILE" >&2
        exit 1
    fi

    TODAY=$(date +%Y-%m-%d)
    if [ -n "$CONCEPT_TEMPLATE_PATH" ] && [ -f "$CONCEPT_TEMPLATE_PATH" ]; then
        render_template "$CONCEPT_TEMPLATE_PATH" "$TARGET_FILE" \
            "CONCEPT-<SCOPE>-XXX" "$CID" \
            "<CONCEPT-ID>" "$CID" \
            "<Concept Title>" "$NEW_TITLE" \
            "<SCOPE>" "$NEW_SCOPE" \
            "<YYYY-MM-DD>" "$TODAY" \
            "<Author>" "User / Agent" \
            "<slug>" "$SLUG"
    else
        cat <<EOF > "$TARGET_FILE"
# Concept & RFC Draft: $NEW_TITLE

\`\`\`yaml
---
id: $CID
title: "$NEW_TITLE"
status: DRAFT
scope: "$NEW_SCOPE"
target_feature: "FEAT-${NEW_SCOPE}-001"
author: "User / Agent"
created: "$TODAY"
---
\`\`\`

## 1. Problem Statement & Motivation
<Context & Need>

## 2. Solution Approaches & Trade-Offs
- Approach A (Recommended)
- Approach B (Alternative)

## 3. High-Level Architecture
Target Layer: Core Domain / Application

## 4. Phased Implementation Plan
- Phase 1: Foundation & Core Contracts (MVP)
- Phase 2: Feature Integration & Adapters
- Phase 3: Rollout, Migration & Hardening

## 5. Open Questions & Review Checklist
- [ ] Q-1: <Clarification needed>

## 6. Distillation Target Preview
- Preview AC-1: Given, When, Then
EOF
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        echo "{\"status\":\"created\",\"id\":\"$(json_escape "$CID")\",\"title\":\"$(json_escape "$NEW_TITLE")\",\"file\":\"docs/$CONCEPTS_DIR_NAME/drafts/$(json_escape "$FILE_NAME")\"}"
    else
        echo "Created concept draft: docs/$CONCEPTS_DIR_NAME/drafts/$FILE_NAME"
    fi
    exit 0
fi

# Action: Archiving a distilled concept
if [ "$ACTION" = "archive-concept" ]; then
    if [ ! -d "$CONCEPTS_DRAFT_DIR" ]; then
        echo "Error: Drafts directory does not exist: $CONCEPTS_DRAFT_DIR" >&2
        exit 1
    fi
    MATCHING_FILE=$(find "$CONCEPTS_DRAFT_DIR" -maxdepth 1 -type f -name "*${FILTER_ID}*.md" | head -n 1 || true)
    if [ -z "$MATCHING_FILE" ]; then
        MATCHING_FILE=$(find "$CONCEPTS_DRAFT_DIR" -maxdepth 1 -type f -name "*.md" -exec grep -lE "id:[[:space:]]*['\"]?${FILTER_ID}['\"]?" {} + 2>/dev/null | head -n 1 || true)
    fi
    if [ -z "$MATCHING_FILE" ]; then
        echo "Error: No matching draft concept found for '$FILTER_ID' in $CONCEPTS_DRAFT_DIR" >&2
        exit 1
    fi
    mkdir -p "$CONCEPTS_ARCHIVE_DIR"
    BASE_NAME=$(basename "$MATCHING_FILE")
    DEST_FILE="$CONCEPTS_ARCHIVE_DIR/$BASE_NAME"

    sed -E 's/^([[:space:]]*)status:[[:space:]]*["'\'']?(DRAFT|UNDER_REVIEW|APPROVED)["'\'']?/\1status: ARCHIVED/' "$MATCHING_FILE" > "$DEST_FILE"
    rm -f "$MATCHING_FILE"

    # Rewrite draft->archive links in docs/features/*.md so archiving never breaks references
    UPDATED_JSON="[]"
    if [ -d "$FEATURES_DIR" ] && [ -n "$PY_BIN" ]; then
        UPDATED_JSON=$("$PY_BIN" - "$FEATURES_DIR" "$CONCEPTS_DIR_NAME" "$BASE_NAME" << 'PYEOF'
import json, os, sys
features_dir, cdir, bname = sys.argv[1:4]
src = f"{cdir}/drafts/{bname}"
dst = f"{cdir}/archive/{bname}"
updated = []
for fn in sorted(os.listdir(features_dir)):
    if not fn.endswith(".md"):
        continue
    fp = os.path.join(features_dir, fn)
    with open(fp, "r", encoding="utf-8", errors="ignore") as f:
        txt = f.read()
    if src in txt:
        with open(fp, "w", encoding="utf-8", newline="\n") as f:
            f.write(txt.replace(src, dst))
        updated.append(f"docs/features/{fn}")
print(json.dumps(updated, separators=(",", ":")))
PYEOF
        )
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        echo "{\"status\":\"archived\",\"id\":\"$(json_escape "$FILTER_ID")\",\"source\":\"docs/$CONCEPTS_DIR_NAME/drafts/$(json_escape "$BASE_NAME")\",\"destination\":\"docs/$CONCEPTS_DIR_NAME/archive/$(json_escape "$BASE_NAME")\",\"updated_links_files\":$UPDATED_JSON}"
    else
        echo "Archived concept: docs/$CONCEPTS_DIR_NAME/archive/$BASE_NAME"
    fi
    exit 0
fi

# Action: Scaffolding a new feature
if [ "$ACTION" = "new" ]; then
    SOURCE_CONCEPT_REL=""
    if [ -n "$CONCEPT_ID" ]; then
        READINESS_JSON=$(JSON_OUTPUT=1 check_concept_readiness "$CONCEPT_ID") || {
            if [ "$JSON_OUTPUT" -eq 1 ]; then
                echo "$READINESS_JSON"
            else
                check_concept_readiness "$CONCEPT_ID" >&2 || true
            fi
            exit 1
        }
        if [ -n "$PY_BIN" ]; then
            SOURCE_CONCEPT_REL=$(printf '%s' "$READINESS_JSON" | "$PY_BIN" -c 'import json,sys; print(json.load(sys.stdin).get("file",""))' 2>/dev/null || true)
        fi
    fi

    if [ -z "$FILTER_ID" ]; then
        echo "Error: -Id is required when creating a new feature specification." >&2
        exit 1
    fi
    if [ -z "$NEW_TITLE" ]; then
        NEW_TITLE="Feature $FILTER_ID"
    fi
    PHASE="${FILTER_PHASE:-1}"

    SLUG=$(echo "$NEW_TITLE" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-zA-Z0-9]+/-/g' | sed -E 's/^-+|-+$//g')
    FILE_NAME="${FILTER_ID}-${SLUG}.md"
    mkdir -p "$FEATURES_DIR"
    TARGET_FILE="$FEATURES_DIR/$FILE_NAME"

    if [ -f "$TARGET_FILE" ]; then
        echo "Error: Feature file already exists: $TARGET_FILE" >&2
        exit 1
    fi

    TODAY_FEAT=$(date +%Y-%m-%d)
    if [ -n "$TEMPLATE_PATH" ] && [ -f "$TEMPLATE_PATH" ]; then
        render_template "$TEMPLATE_PATH" "$TARGET_FILE" \
            "FEAT-<SCOPE>-XXX" "$FILTER_ID" \
            "<FEAT-ID>" "$FILTER_ID" \
            "<Feature Title>" "$NEW_TITLE" \
            "<SCOPE>" "$NEW_SCOPE" \
            "<PHASE>" "$PHASE" \
            "phase: 1" "phase: $PHASE" \
            "<TARGET_RELEASE>" "$NEW_RELEASE" \
            "<e.g. v0.1.0>" "$NEW_RELEASE" \
            "<slug>" "$SLUG" \
            "<FILE_NAME>" "$FILE_NAME" \
            "YYYY-MM-DD" "$TODAY_FEAT"
    else
        cat <<EOF > "$TARGET_FILE"
# Feature Specification: $NEW_TITLE

\`\`\`yaml
---
id: $FILTER_ID
title: "$NEW_TITLE"
phase: $PHASE
status: PROPOSED
target_release: "$NEW_RELEASE"
scope: "$NEW_SCOPE"
depends_on: []
---
\`\`\`

> **Specification Path**: docs/features/$FILE_NAME
> **Parent Hub**: docs/ROADMAP.md

## 1. Executive Summary
Specification for $NEW_TITLE.

## 2. User Story
> **As a** user, **I want** capability, **so that** value.

## 3. Acceptance Criteria
- [ ] **AC-1**: **Given** condition, **When** action, **Then** result.

## 4. Non-Goals
- Deferred to later phases.
EOF
    fi

    if [ -n "$SOURCE_CONCEPT_REL" ] && [ -n "$PY_BIN" ]; then
        "$PY_BIN" - "$TARGET_FILE" "$SOURCE_CONCEPT_REL" << 'PYEOF'
import os, re, sys
tf, crel = sys.argv[1:3]
cname = os.path.basename(crel)
clink = re.sub(r'^docs/', '../', crel)
with open(tf, "r", encoding="utf-8", errors="ignore") as f:
    txt = f.read()
updated = re.sub(r'(?m)^(> \*\*Parent Hub(?: / Index)?\*\*:.*)$', rf'\1  \n> **Source Concept**: [{cname}]({clink})', txt, count=1)
if updated != txt:
    with open(tf, "w", encoding="utf-8", newline="\n") as f:
        f.write(updated)
PYEOF
    fi

    ROADMAP_CREATED=false
    if [ ! -f "$ROADMAP_FILE" ]; then
        mkdir -p "$(dirname "$ROADMAP_FILE")"
        cat > "$ROADMAP_FILE" << 'RMEOF'
# Project Roadmap & Living Feature Index (`docs/ROADMAP.md`)

> **Role**: Central Hub, Phase Registry, and Lazy-Loading Gateway.
> **Protocol**: Downstream agents and developers read this lightweight index first to identify relevant features. Individual feature specifications are loaded **lazily and on-demand**.

---

## 1. Execution Phases

- **Phase 1: Foundation & Core Domain**: Minimal viable architecture and baseline features.

---

## 2. Feature Registry & Lifecycle Tracker

| Phase | Feature ID | Title | Status | Scope | Specification File | Target Release |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |

---

## 3. Context Isolation & Lazy Loading Guidelines

1. **Lazy Loading**: Read this `ROADMAP.md` table first to resolve the exact feature file needed for a task.
2. **Atomic Updates**: Add a new isolated file in `docs/features/` and append one row to the table above.
RMEOF
        ROADMAP_CREATED=true
    fi

    ROADMAP_UPDATED=false
    if [ -f "$ROADMAP_FILE" ] && grep -q '| :--- | :--- |' "$ROADMAP_FILE" 2>/dev/null; then
        REL_ROADMAP_PATH="features/$FILE_NAME"
        ROW="| Phase $PHASE | \`$FILTER_ID\` | $NEW_TITLE | PROPOSED | \`$NEW_SCOPE\` | [$REL_ROADMAP_PATH]($REL_ROADMAP_PATH) | \`$NEW_RELEASE\` |"
        TMP_RM=$(mktemp)
        awk -v row="$ROW" '
            BEGIN { in_tbl=0; inserted=0 }
            {
                if (!inserted && !in_tbl && $0 ~ /^[[:space:]]*\|[[:space:]:]*---/) {
                    in_tbl=1
                    print $0
                    next
                }
                if (in_tbl && !inserted && $0 !~ /^[[:space:]]*\|/) {
                    print row
                    inserted=1
                }
                print $0
            }
            END {
                if (!inserted) {
                    print row
                }
            }
        ' "$ROADMAP_FILE" > "$TMP_RM" && mv "$TMP_RM" "$ROADMAP_FILE"
        ROADMAP_UPDATED=true
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        echo "{\"status\":\"created\",\"id\":\"$(json_escape "$FILTER_ID")\",\"title\":\"$(json_escape "$NEW_TITLE")\",\"phase\":\"$(json_escape "$PHASE")\",\"file\":\"docs/features/$(json_escape "$FILE_NAME")\",\"roadmap_created\":$ROADMAP_CREATED,\"roadmap_updated\":$ROADMAP_UPDATED}"
    else
        echo "Created feature specification: docs/features/$FILE_NAME"
        if [ "$ROADMAP_CREATED" = true ]; then
            echo "Initialized roadmap index: docs/ROADMAP.md"
        fi
        if [ "$ROADMAP_UPDATED" = true ]; then
            echo "Appended feature entry to: docs/ROADMAP.md"
        fi
    fi
    exit 0
fi

# Action: Check hash-based drift (--check-drift / --update-state)
if [ "$CHECK_DRIFT" -eq 1 ]; then
    if [ -n "$PY_BIN" ]; then
        "$PY_BIN" - "$REPO_ROOT" "$STATE_FILE" "$UPDATE_STATE" "$JSON_OUTPUT" << 'PYEOF'
import hashlib, json, os, re, sys

repo_root, state_file, update_str, json_str = sys.argv[1:5]
update_state = update_str == "1"
json_out = json_str == "1"

spec_files = []
for rel_dir in ("docs/features", "docs/requirements/modules"):
    d = os.path.join(repo_root, rel_dir)
    if os.path.isdir(d):
        for fname in sorted(os.listdir(d)):
            if fname.endswith(".md"):
                spec_files.append((rel_dir + "/" + fname, os.path.join(d, fname)))

current_state = {}
for rel_path, full_path in spec_files:
    with open(full_path, "rb") as f:
        raw_bytes = f.read()
    if raw_bytes.startswith(b"\xef\xbb\xbf"):
        raw_bytes = raw_bytes[3:]
    digest = hashlib.sha256(raw_bytes.replace(b"\r\n", b"\n")).hexdigest()
    txt = raw_bytes.decode("utf-8", errors="ignore")
    m_id = re.search(r'^\s*id:\s*["\']?([A-Za-z0-9_-]+)["\']?', txt, re.M)
    feat_id = m_id.group(1) if m_id else os.path.splitext(os.path.basename(full_path))[0]
    m_phase = re.search(r'^\s*phase:\s*["\']?(.*?)["\']?\s*$', txt, re.M)
    feat_phase = m_phase.group(1).strip() if m_phase else "1"
    m_status = re.search(r'^\s*status:\s*["\']?([A-Za-z_]+)["\']?', txt, re.M)
    feat_status = m_status.group(1).strip() if m_status else "PROPOSED"
    current_state[rel_path] = {
        "id": feat_id,
        "hash": digest,
        "phase": feat_phase,
        "status": feat_status,
    }

drift_detected = False
changed_files = []
if os.path.isfile(state_file):
    try:
        with open(state_file, "r", encoding="utf-8") as sf:
            saved_state = json.load(sf)
    except Exception:
        saved_state = {}
    for key, val in current_state.items():
        prev = saved_state.get(key)
        if not prev or prev.get("hash") != val["hash"]:
            drift_detected = True
            changed_files.append(key)
else:
    drift_detected = len(current_state) > 0
    changed_files = list(current_state.keys())

if update_state:
    os.makedirs(os.path.dirname(state_file), exist_ok=True)
    with open(state_file, "w", encoding="utf-8", newline="\n") as sf:
        json.dump(current_state, sf, indent=2)

res = {
    "status": "drift_detected" if drift_detected else "synchronized",
    "drift_count": len(changed_files),
    "changed_files": changed_files,
    "total_specs": len(current_state),
}
if json_out:
    print(json.dumps(res, separators=(",", ":")))
else:
    print(f"Feature Spec State: {res['status']} ({res['drift_count']} modified, {res['total_specs']} total)")
PYEOF
        exit 0
    else
        if [ "$JSON_OUTPUT" -eq 1 ]; then
            echo '{"status":"error","drift_count":0,"changed_files":[],"total_specs":0,"error":"python3 required for drift detection"}'
        else
            echo "python3 required for drift detection" >&2
        fi
        exit 1
    fi
fi

# Parsing existing specs
SPECS_JSON="[]"
FOUND_COUNT=0
EXACT_MATCH_ITEM=""
EXACT_MATCH_VARS=""
FIRST_PATH_ITEM=""
FIRST_PATH_VARS=""
ALL_ITEMS=()

find_specs() {
    local dir="$1"
    if [ -d "$dir" ]; then
        for f in "$dir"/*.md; do
            [ -e "$f" ] || continue
            local rel_path="${f#"${REPO_ROOT%/}/"}"
            local content
            content=$(tr -d '\r' < "$f")
            local feat_id feat_title feat_phase feat_status feat_scope feat_release

            feat_id=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*id:' | sed -E 's/^[[:space:]]*id:[[:space:]]*["'\'']?([A-Za-z0-9_-]+)["'\'']?.*$/\1/' || true)
            if [ -z "$feat_id" ]; then
                feat_id=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*#{1,3}[[:space:]]+.*(FEAT-[A-Za-z0-9_-]+|REQ-[A-Za-z0-9_-]+)' | sed -E 's/.*(FEAT-[A-Za-z0-9_-]+|REQ-[A-Za-z0-9_-]+).*/\1/' || true)
            fi
            [ -z "$feat_id" ] && feat_id=$(basename "$f" .md)

            feat_title=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*title:' | sed -E 's/^[[:space:]]*title:[[:space:]]*//; s/^["'\'']//; s/["'\''][[:space:]]*$//' || true)
            if [ -z "$feat_title" ]; then
                feat_title=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*#' | sed -E 's/^[[:space:]]*#[[:space:]]+(Feature Specification:[[:space:]]*)?(`[^`]+`[[:space:]]*)?//' || true)
            fi
            [ -z "$feat_title" ] && feat_title=$(basename "$f" .md)

            feat_phase=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*phase:' | sed -E 's/^[[:space:]]*phase:[[:space:]]*//; s/^["'\'']//; s/["'\''][[:space:]]*$//' || true)
            if [ -z "$feat_phase" ]; then
                feat_phase=$(printf '%s\n' "$content" | grep -m1 -E '\*\*Phase\*\*:' | sed -E 's/.*\*\*Phase\*\*:[[:space:]]*`?([0-9A-Za-z_-]+)`?.*/\1/' || true)
            fi
            [ -z "$feat_phase" ] && feat_phase="1"

            feat_status=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*status:' | sed -E 's/^[[:space:]]*status:[[:space:]]*["'\'']?([A-Za-z_]+)["'\'']?.*$/\1/' || true)
            if [ -z "$feat_status" ]; then
                feat_status=$(printf '%s\n' "$content" | grep -m1 -E '\*\*Status\*\*:' | sed -E 's/.*\*\*Status\*\*:[[:space:]]*`?([A-Z_]+)`?.*/\1/' || true)
            fi
            [ -z "$feat_status" ] && feat_status="PROPOSED"

            feat_scope=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*scope:' | sed -E 's/^[[:space:]]*scope:[[:space:]]*["'\'']?([A-Za-z0-9_]+)["'\'']?.*$/\1/' || true)
            [ -z "$feat_scope" ] && feat_scope="CORE"

            feat_release=$(printf '%s\n' "$content" | grep -m1 -E '^[[:space:]]*target_release:' | sed -E 's/^[[:space:]]*target_release:[[:space:]]*//; s/^["'\'']//; s/["'\''][[:space:]]*$//' || true)
            [ -z "$feat_release" ] && feat_release="v0.1.0"

            local item="{\"Id\":\"$(json_escape "$feat_id")\",\"Title\":\"$(json_escape "$feat_title")\",\"Phase\":\"$(json_escape "$feat_phase")\",\"Status\":\"$(json_escape "$feat_status")\",\"Scope\":\"$(json_escape "$feat_scope")\",\"TargetRelease\":\"$(json_escape "$feat_release")\",\"FilePath\":\"$(json_escape "$rel_path")\"}"

            if [ -n "$FILTER_ID" ]; then
                local trimmed_id="${FILTER_ID#"${FILTER_ID%%[![:space:]]*}"}"
                trimmed_id="${trimmed_id%"${trimmed_id##*[![:space:]]}"}"
                if [ "$feat_id" = "$trimmed_id" ] && [ -z "$EXACT_MATCH_ITEM" ]; then
                    EXACT_MATCH_ITEM="$item"
                    EXACT_MATCH_VARS="${feat_id}"$'\t'"${feat_title}"$'\t'"${feat_phase}"$'\t'"${feat_status}"$'\t'"${feat_scope}"$'\t'"${rel_path}"
                elif [[ "$rel_path" == *"$FILTER_ID"* ]] && [ -z "$FIRST_PATH_ITEM" ]; then
                    FIRST_PATH_ITEM="$item"
                    FIRST_PATH_VARS="${feat_id}"$'\t'"${feat_title}"$'\t'"${feat_phase}"$'\t'"${feat_status}"$'\t'"${feat_scope}"$'\t'"${rel_path}"
                fi
                continue
            fi

            if [ -n "$FILTER_PHASE" ]; then
                local trimmed_phase="${FILTER_PHASE#"${FILTER_PHASE%%[![:space:]]*}"}"
                trimmed_phase="${trimmed_phase%"${trimmed_phase##*[![:space:]]}"}"
                if [ "$feat_phase" != "$trimmed_phase" ] && [[ "$feat_phase" != *"$FILTER_PHASE"* ]]; then
                    continue
                fi
            fi

            FOUND_COUNT=$((FOUND_COUNT + 1))
            ALL_ITEMS+=("$item")
            if [ "$JSON_OUTPUT" -eq 1 ]; then
                if [ "$SPECS_JSON" = "[]" ]; then
                    SPECS_JSON="[$item"
                else
                    SPECS_JSON="$SPECS_JSON,$item"
                fi
            else
                if [ -n "$FILTER_PHASE" ]; then
                    ALL_TEXT+=("  [$feat_id] $feat_title | Status: $feat_status | Path: $rel_path")
                else
                    ALL_TEXT+=("  [$feat_id] Phase $feat_phase | $feat_title | Status: $feat_status | Path: $rel_path")
                fi
            fi
        done
    fi
}

ALL_TEXT=()
find_specs "$FEATURES_DIR"
find_specs "$REPO_ROOT/docs/requirements/modules"

if [ -n "$FILTER_ID" ]; then
    CHOSEN_ITEM="${EXACT_MATCH_ITEM:-$FIRST_PATH_ITEM}"
    CHOSEN_VARS="${EXACT_MATCH_VARS:-$FIRST_PATH_VARS}"
    if [ -z "$CHOSEN_ITEM" ]; then
        if [ "$JSON_OUTPUT" -eq 1 ]; then
            echo "{\"status\":\"not_found\",\"id\":\"$(json_escape "$FILTER_ID")\"}"
        else
            echo "Feature '$FILTER_ID' not found."
        fi
        exit 1
    fi
    if [ "$JSON_OUTPUT" -eq 1 ]; then
        echo "$CHOSEN_ITEM"
    else
        IFS=$'\t' read -r m_id m_title m_phase m_status m_scope m_path <<< "$CHOSEN_VARS"
        echo "Feature: $m_id - $m_title"
        echo "  Phase:   $m_phase"
        echo "  Status:  $m_status"
        echo "  Scope:   $m_scope"
        echo "  Path:    $m_path"
    fi
    exit 0
fi

if [ "$JSON_OUTPUT" -eq 1 ]; then
    if [ "$SPECS_JSON" != "[]" ]; then
        SPECS_JSON="$SPECS_JSON]"
    fi
    echo "$SPECS_JSON"
else
    if [ -n "$FILTER_PHASE" ]; then
        echo "=== Features for Phase $FILTER_PHASE ($FOUND_COUNT found) ==="
    else
        echo "=== Discovered Feature Specifications ($FOUND_COUNT total) ==="
    fi
    if [ "$FOUND_COUNT" -eq 0 ]; then
        echo "  No feature specifications found in docs/features/ or docs/requirements/modules/."
    else
        for line in "${ALL_TEXT[@]}"; do
            echo "$line"
        done
    fi
fi
exit 0
