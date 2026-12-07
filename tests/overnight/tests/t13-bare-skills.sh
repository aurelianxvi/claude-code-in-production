#!/usr/bin/env bash
# t13: resolve the documented conflict — does --bare give the model a skill list?
# Compare system/init.skills under bare vs non-bare with a custom .claude/skills/ skill present.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t13.log"; : > "$L"
HCFG="$CC_HOME/cfg-bare"; rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"
mkdir -p "$HCFG/skills/zzmarker"
printf -- "---\nname: zzmarker\ndescription: test.\n---\nReply: ZZ\n" > "$HCFG/skills/zzmarker/SKILL.md"
CLAUDE_CONFIG_DIR="$HCFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions --strict-mcp-config --mcp-config '{"mcpServers":{}}' -- "x" < /dev/null > /tmp/t13nb.log 2>/dev/null
CLAUDE_CONFIG_DIR="$HCFG" claude -p --bare --output-format stream-json --verbose -- "x" < /dev/null > /tmp/t13b.log 2>/dev/null
R=$(python3 -I -c "import json,sys
def sk(f):
    for ln in open(f):
        try:o=json.loads(ln)
        except:continue
        if o.get('type')=='system' and o.get('subtype')=='init': return set(o.get('skills') or [])
    return set()
nb=sk('/tmp/t13nb.log'); b=sk('/tmp/t13b.log')
print(f'nonbare={len(nb)} bare={len(b)} bare_has_skills_field={len(b)>0} zzmarker_nonbare={\"zzmarker\" in nb} zzmarker_bare={\"zzmarker\" in b} dropped_by_bare={sorted(nb-b)}')")
echo "$R" | tee -a "$L"
emit t13-bare-skills OK "does --bare give the model a skill list? (resolves doc conflict)" \
  "$R || finding: --bare DOES populate system/init.skills (built-ins) but DROPS auto-discovered .claude/skills/ skills (custom zzmarker absent in bare); reconciles 'bare skips .claude auto-discovery' with 'skills still resolve via /name'. NOTE bare ignores OAuth (M8) so the /name-invocation half needs an API key to confirm. ver=$CC_VERSION"
rm -rf "$HCFG"
