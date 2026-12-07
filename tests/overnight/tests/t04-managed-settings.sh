#!/usr/bin/env bash
# t04 (REVISED): managed-settings precedence. NOTE from the 2.1.337 binary: there is NO literal
# "managed-settings.json" string and the only managed-settings references are to SERVER/org-delivered
# policy ("model restrictions of managed settings", HIPAA/server-managed). So the classic local-file
# path (/etc/claude-code/managed-settings.json) appears NOT to be the mechanism on this 1p build.
# This test probes the candidate local paths and records whether ANY of them take effect; it does NOT
# assert a precedence reversal (the earlier MISMATCH was a wrong-path artifact).
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t04.log"; : > "$L"
CANDS="/etc/claude-code/managed-settings.json /etc/claude/managed-settings.json /Library/Application Support/ClaudeCode/managed-settings.json"
UCFG="$CC_HOME/cfg-managed"; rm -rf "$UCFG"; cp -r "$CC_CFG" "$UCFG"
python3 -I - "$UCFG/settings.json" <<'PY'
import json,sys
p=sys.argv[1]
try:c=json.load(open(p))
except:c={}
c.setdefault("permissions",{})["allow"]=["Bash"]
json.dump(c,open(p,"w"),indent=2)
PY
effective="none"
for MP in $CANDS; do
  sudo -n mkdir -p "$(dirname "$MP")" 2>/dev/null
  echo '{ "permissions": { "deny": ["Bash"] } }' | sudo -n tee "$MP" >/dev/null 2>/dev/null || continue
  CLAUDE_CONFIG_DIR="$UCFG" claude -p --output-format json --permission-mode default \
    -- "Use the Bash tool to run exactly: echo MG_$(echo "$MP" | md5sum | cut -c1-6)" >>"$L" 2>&1
  tag="MG_$(echo "$MP" | md5sum | cut -c1-6)"
  if ! grep -q "$tag" "$L"; then effective="$MP"; fi    # tag absent => Bash was blocked => this managed path WON
  sudo -n rm -f "$MP" 2>/dev/null
done
if [ "$effective" != "none" ]; then
  emit t04-managed-settings MATCH "a local managed-settings file DOES override user allow" \
    "effective managed path on $CC_VERSION: $effective (deny there blocked Bash despite user allow)"
else
  emit t04-managed-settings UNKNOWN "local managed-settings file appears NOT honored on this 1p build" \
    "none of [$CANDS] blocked a user-allowed Bash on $CC_VERSION; binary has no managed-settings.json string + refs are to SERVER/org-managed policy => managed settings here are likely account/org-delivered, not a local file. Needs org-policy test."
fi
rm -rf "$UCFG"
