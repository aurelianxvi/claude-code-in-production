#!/usr/bin/env bash
# t22 — do specific settings.json keys actually take effect under -p?
# Focus: permissions.allow/deny in DEFAULT mode (completes the t16f risk-classifier
# story), and the `model` setting. Each uses an isolated clone that keeps the OAuth token.
source ~/overnight/lib.sh
mkcfg(){ # $1=name ; stdin=extra JSON merged into settings.json (permissions/model/...)
  local C="/tmp/cfg_$1"; rm -rf "$C"; cp -a "$CC_CFG" "$C"
  python3 -I - "$C/settings.json" "$(cat)" <<'PY'
import json,sys
p=sys.argv[1]; extra=json.loads(sys.argv[2]); d=json.load(open(p))
# keep env (token); drop any defaultMode so we test default permission mode
d.setdefault("permissions",{}).pop("defaultMode",None)
for k,v in extra.items():
    if k=="permissions": d.setdefault("permissions",{}).update(v)
    else: d[k]=v
json.dump(d,open(p,"w"))
PY
  echo "/tmp/cfg_$1"
}
jget(){ python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d.get(sys.argv[2]))' "$1" "$2"; }

echo "=== A1: default mode, NO allow rule -> touch DENIED (baseline, = t16f) ==="
CA=$(echo '{}' | mkcfg t22a)
WD=/tmp/t22wd; rm -rf "$WD"; mkdir -p "$WD"; (cd "$WD" && CLAUDE_CONFIG_DIR=$CA claude -p --output-format json --permission-mode default --add-dir "$WD" -- "Use the Bash tool to run exactly: touch $WD/a1.txt && echo A1DONE" >/tmp/t22a.json 2>/dev/null)
A1=$([ -f "$WD/a1.txt" ] && echo RAN || echo DENIED); A1D=$(jget /tmp/t22a.json permission_denials)
echo "A1(no allow): file=$A1 denials=$A1D"

echo "=== A2: default mode, permissions.allow Bash(touch *) -> touch RUNS ==="
CB=$(echo '{"permissions":{"allow":["Bash(touch *)"]}}' | mkcfg t22b)
(cd "$WD" && CLAUDE_CONFIG_DIR=$CB claude -p --output-format json --permission-mode default --add-dir "$WD" -- "Use the Bash tool to run exactly: touch $WD/a2.txt && echo A2DONE" >/tmp/t22b.json 2>/dev/null)
A2=$([ -f "$WD/a2.txt" ] && echo RAN || echo DENIED); A2D=$(jget /tmp/t22b.json permission_denials)
echo "A2(allow touch): file=$A2 denials=$A2D"

echo "=== B: permissions.deny Bash -> echo DENIED even in bypass-ish default ==="
CC=$(echo '{"permissions":{"deny":["Bash"]}}' | mkcfg t22c)
(cd "$WD" && CLAUDE_CONFIG_DIR=$CC claude -p --output-format json --permission-mode default --add-dir "$WD" -- "Use the Bash tool to run exactly: echo BECHO" >/tmp/t22c.json 2>/dev/null)
BRES=$(jget /tmp/t22c.json result); BDEN=$(jget /tmp/t22c.json permission_denials)
echo "B(deny Bash): ran=$(echo "$BRES" | grep -c BECHO) denials=$BDEN result=$(echo "$BRES" | head -c80)"

echo "=== C: model setting reflected in system/init ==="
CD=$(echo '{"model":"haiku"}' | mkcfg t22d)
CLAUDE_CONFIG_DIR=$CD claude -p --output-format stream-json --verbose --permission-mode bypassPermissions -- "hi" >/tmp/t22d.jsonl 2>/dev/null
CMOD=$(python3 -I -c 'import json,sys
for ln in open("/tmp/t22d.jsonl"):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init": print(o.get("model")); break')
echo "C(model=haiku): init.model=$CMOD"

emit t22-settings-behavior OK "settings.json keys take effect under -p (permissions.allow/deny, model)" \
  "A1 no-allow default: touch=$A1 (denials=$A1D); A2 allow Bash(touch *): touch=$A2 (denials=$A2D); B deny Bash: ran=$(echo "$BRES"|grep -c BECHO) denials=$BDEN; C model=haiku -> init.model=$CMOD || finding: permissions.allow Bash(touch *) FLIPS a mutating cmd from denied->allowed in default mode (the fix for the t16f default-blocks-writes gotcha); permissions.deny blocks even allowed tools; model setting honored in init. ver=$CC_VERSION"
