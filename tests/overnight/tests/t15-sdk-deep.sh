#!/usr/bin/env bash
# t15 — deeper Claude Agent SDK surface (Python SDK over the installed CLI).
# Verifies: in-process MCP tools, ClaudeSDKClient multi-turn, PreToolUse hook deny,
# and the can_use_tool trigger rule (built-in auto-allow headless vs MCP-tool gating).
source ~/overnight/lib.sh
VENV=/tmp/sdkenv
PY="$VENV/bin/python3"
[ -x "$PY" ] || { emit t15 ERROR "SDK deep surface" "venv missing at $VENV"; exit 1; }

# self-contained non-bypass config clone (the live battery cfg forces defaultMode:bypassPermissions,
# which would shadow can_use_tool; strip it so permission routing is observable).
CFG=/tmp/cfg_t15 ; rm -rf "$CFG"; cp -a "$CC_CFG" "$CFG"
python3 -I - "$CFG/settings.json" <<'PY'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d.get("permissions",{}).pop("defaultMode",None)
json.dump(d,open(p,"w"))
PY

OUT="$(CLAUDE_CONFIG_DIR=$CFG "$PY" /tmp/t15_all.py 2>/tmp/t15_all.err)"
echo "$OUT"
echo "$OUT" | grep '^SUBTEST|' | while IFS='|' read -r _ id verdict detail; do
  case "$verdict" in PASS) v=PASS;; FAIL) v=FAIL;; *) v=ERROR;; esac
  emit "$id" "$v" "SDK deep surface" "$detail"
done
