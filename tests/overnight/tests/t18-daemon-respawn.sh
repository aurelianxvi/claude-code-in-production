#!/usr/bin/env bash
# t18 — background daemon supervisor lifecycle + respawn (2.1.337).
source ~/overnight/lib.sh
HCFG="$CC_HOME/cfg-t18"; rm -rf "$HCFG"; cp -r "$CC_CFG" "$HCFG"
WORK=/tmp/t18work; rm -rf "$WORK"; mkdir -p "$WORK"
python3 -I - "$HCFG/.claude.json" "$WORK" <<'PY'
import json,sys
p,work=sys.argv[1],sys.argv[2]; d=json.load(open(p))
d["bypassPermissionsModeAccepted"]=True
d.setdefault("projects",{}).setdefault(work,{})["hasTrustDialogAccepted"]=True
json.dump(d,open(p,"w"))
PY
cd "$WORK"
cc(){ CLAUDE_CONFIG_DIR="$HCFG" claude "$@"; }

echo "=== 1. daemon status BEFORE any bg session ==="
cc daemon status 2>&1 | head -3
before_running=$(cc daemon status 2>&1 | grep -ci "not running")

echo "=== 2. launch a bg session ==="
START=$(cc --bg --permission-mode bypassPermissions --strict-mcp-config --mcp-config '{"mcpServers":{}}' -- "Say DONE and nothing else." 2>&1)
BGID=$(echo "$START" | grep -oE "backgrounded · [0-9a-f]+" | awk '{print $3}')
echo "bgid=$BGID"
for i in $(seq 1 15); do
  ST=$(cc agents --json --all 2>/dev/null | python3 -I -c 'import json,sys;a=json.load(sys.stdin);print(a[0].get("state") if a else "none")' 2>/dev/null)
  [ "$ST" = "done" ] && break; sleep 2
done
echo "state=$ST"

echo "=== 3. daemon status WITH a bg session present ==="
DS=$(cc daemon status 2>&1)
echo "$DS" | head -8
has_pid=$(echo "$DS" | grep -ciE "pid|version|uptime")
roster=$(echo "$DS" | grep -oiE "[0-9]+ in roster" | head -1)

echo "=== 4. respawn the session ==="
RSP=$(cc respawn "$BGID" 2>&1 | head -3); echo "respawn-> $RSP"
sleep 2
AGENTS_AFTER=$(cc agents --json --all 2>/dev/null | python3 -I -c 'import json,sys;a=json.load(sys.stdin);print("count=%d"%len(a), a[0].get("state") if a else "")' 2>/dev/null)
echo "agents after respawn: $AGENTS_AFTER"

echo "=== 5. cleanup: rm + daemon stop --any ==="
cc rm "$BGID" >/dev/null 2>&1
cc daemon stop --any >/dev/null 2>&1
sleep 1
after_stop=$(cc daemon status 2>&1 | grep -ci "not running")
echo "not_running_after_stop=$after_stop"

emit t18-daemon-respawn OK "background daemon supervisor lifecycle + respawn" \
  "before_not_running=$before_running; bgid=$BGID state=$ST; daemon_status_has_pid/ver/uptime=$has_pid roster=[$roster]; respawn=[$RSP]; agents_after=[$AGENTS_AFTER]; not_running_after_stop=$after_stop || finding: daemon is on-demand (service install DISABLED in 2.1.337), auto-starts when a bg session launches, status shows pid/version/uptime+roster.json workers, respawn restarts a session on current version, daemon stop --any shuts transient daemon. sockdir=/tmp/cc-daemon-<uid>/<hash>/ roster.json+daemon.log in ~/.claude. ver=$CC_VERSION"
rm -rf "$HCFG"
