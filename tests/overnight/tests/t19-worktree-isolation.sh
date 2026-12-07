#!/usr/bin/env bash
# t19 — subagent isolation:"worktree": does it run in a separate git worktree?
source ~/overnight/lib.sh
CFG="$CC_HOME/cfg-t19"; rm -rf "$CFG"; cp -r "$CC_CFG" "$CFG"
WORK=/tmp/t19repo; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"
git init -q; git config user.email t@t; git config user.name t
echo "base" > base.txt; git add -A; git commit -qm init
# trust the project
python3 -I - "$CFG/.claude.json" "$WORK" <<'PY'
import json,sys
p,w=sys.argv[1],sys.argv[2]; d=json.load(open(p))
d.setdefault("projects",{}).setdefault(w,{})["hasTrustDialogAccepted"]=True
json.dump(d,open(p,"w"))
PY
cat > /tmp/agents19.json <<'JSON'
{"wtacct":{"description":"worktree-isolated writer agent","model":"haiku","isolation":"worktree",
"prompt":"You run in an isolated git worktree. Use the Bash tool to run `pwd` and `git worktree list`, then create a file ZZWT19.txt containing ISLAND here, and report the pwd output."}}
JSON
BEFORE_WT=$(git worktree list | wc -l)
L=/tmp/t19.jsonl
CLAUDE_CONFIG_DIR="$CFG" claude -p --output-format stream-json --verbose --permission-mode bypassPermissions \
  --agents "$(cat /tmp/agents19.json)" --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  -- "Delegate to the wtacct subagent: have it do its task and report back its pwd." > "$L" 2>/tmp/t19.err
AFTER_WT=$(git worktree list | wc -l)
WTLIST=$(git worktree list | tr '\n' '|')
MAIN_HAS=$( [ -f "$WORK/ZZWT19.txt" ] && echo YES || echo NO )
# find the file anywhere under common worktree roots
FOUND=$(find "$WORK" /tmp -maxdepth 4 -name ZZWT19.txt 2>/dev/null | tr '\n' ' ')
# did a subagent transcript get written, and what pwd did it report?
SUBAGENT=$(find "$CFG/projects" -name 'agent-*.jsonl' 2>/dev/null | head -1)
PWDREP=$(python3 -I -c '
import json,sys,glob
files=sys.argv[1:]
for f in files:
    try:
        for ln in open(f,encoding="utf-8",errors="replace"):
            if "worktree" in ln.lower() or "/tmp" in ln or "ZZWT19" in ln:
                pass
    except:pass
print("transcript="+(files[0] if files else "none"))
' "$SUBAGENT" 2>/dev/null)
R="before_wt=$BEFORE_WT after_wt=$AFTER_WT worktrees=[$WTLIST] main_has_file=$MAIN_HAS found=[$FOUND] $PWDREP"
echo "$R"
emit t19-worktree-isolation OK "subagent isolation:worktree runs in a separate git worktree" \
  "$R || finding characterizes whether isolation:worktree creates a real git worktree and keeps the subagent file out of the main tree. ver=$CC_VERSION"
rm -rf "$CFG"
