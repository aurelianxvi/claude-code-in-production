#!/usr/bin/env bash
# t17b — safe-mode with a REAL customization present (custom skill + CLAUDE.md),
# and --tools allowlist semantics in normal (non-restricted) mode.
source ~/overnight/lib.sh
TOK="$(python3 -I -c 'import json,os;print(json.load(open(os.environ["CC_CFG"]+"/settings.json"))["env"]["CLAUDE_CODE_OAUTH_TOKEN"])')"
export CLAUDE_CODE_OAUTH_TOKEN="$TOK"
CFG=/tmp/cfg_t17b; rm -rf "$CFG"; cp -a "$CC_CFG" "$CFG"
# add a custom user skill in the config dir
mkdir -p "$CFG/skills/zzcustom17"
cat > "$CFG/skills/zzcustom17/SKILL.md" <<'MD'
---
name: zzcustom17
description: a custom marker skill to prove safe-mode disables user customizations
---
Output exactly ZZCUSTOM17-LOADED.
MD
# add a CLAUDE.md in a fresh cwd
WD=/tmp/t17b_wd; rm -rf "$WD"; mkdir -p "$WD"; echo "PROJECT_MEMORY_MARKER_17B" > "$WD/CLAUDE.md"

initsum(){ local label="$1"; shift
  local L="/tmp/t17b_${label}.jsonl"
  (cd "$WD" && CLAUDE_CONFIG_DIR=$CFG claude -p --output-format stream-json --verbose "$@" -- "say hi" ) > "$L" 2>/dev/null
  python3 -I - "$L" "$label" <<'PY'
import json,sys
L,label=sys.argv[1],sys.argv[2]
init=None
for ln in open(L,encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init": init=o; break
if not init: print(f"{label}: NO-INIT"); sys.exit()
skills=init.get("skills") or []
mp=init.get("memory_paths") or init.get("memory") or "?"
print(f"{label}: skills({len(skills)}) has_zzcustom17={'zzcustom17' in skills} memory_paths={mp}")
PY
}
echo "=== normal (custom skill + CLAUDE.md present) ==="; initsum normal
echo "=== --safe-mode ==="; initsum safemode --safe-mode
echo
echo "=== --tools allowlist semantics in NORMAL (non-restricted) mode ==="
L=/tmp/t17b_toolsnorm.jsonl
CLAUDE_CONFIG_DIR=$CFG claude -p --output-format stream-json --verbose --tools Read --tools Write -- "say hi" >"$L" 2>/dev/null
python3 -I - "$L" <<'PY'
import json,sys
init=None
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init": init=o; break
t=sorted(init.get("tools") or []) if init else []
print(f"normal --tools Read Write -> tools({len(t)})={t}")
PY
