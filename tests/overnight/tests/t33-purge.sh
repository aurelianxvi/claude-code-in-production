#!/usr/bin/env bash
# t33 — `claude purge [path]` : delete a project's CC data (transcripts, tasks,
# file history, ~/.claude.json entry) from this machine. --dry-run previews; -y skips confirm.
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t33proj"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"
PROJ="$CC_CFG/projects"
UUID="33333333-3333-3333-3333-333333333333"

# create a transcript for THIS project dir
claude -p --permission-mode bypassPermissions --session-id "$UUID" -- "say T33" >/dev/null 2>&1
BEFORE="$(find "$PROJ" -name "$UUID.jsonl" | head -1)"
CLAUDEJSON_BEFORE="$(python3 -I -c 'import json,sys
try: d=json.load(open(sys.argv[1])); print("yes" if any("t33proj" in k for k in d.get("projects",{}).keys()) else "no")
except Exception as e: print("err:"+str(e))' "$CC_CFG/.claude.json" 2>/dev/null)"

# dry-run first: should list, not delete
claude purge "$WORK" --dry-run >dry.out 2>&1
STILL_AFTER_DRY="$(find "$PROJ" -name "$UUID.jsonl" | head -1)"

# real purge
claude purge "$WORK" -y >purge.out 2>&1
PURGE_RC=$?
AFTER="$(find "$PROJ" -name "$UUID.jsonl" | head -1)"
CLAUDEJSON_AFTER="$(python3 -I -c 'import json,sys
try: d=json.load(open(sys.argv[1])); print("yes" if any("t33proj" in k for k in d.get("projects",{}).keys()) else "no")
except Exception as e: print("err:"+str(e))' "$CC_CFG/.claude.json" 2>/dev/null)"

OBS="transcript_before=$([ -n "$BEFORE" ] && echo PRESENT || echo MISSING) dry_run_kept=$([ -n "$STILL_AFTER_DRY" ] && echo YES || echo NO) purge_rc=$PURGE_RC transcript_after=$([ -n "$AFTER" ] && echo PRESENT || echo GONE) | claudejson_entry before=$CLAUDEJSON_BEFORE after=$CLAUDEJSON_AFTER"
if [ -n "$BEFORE" ] && [ -n "$STILL_AFTER_DRY" ] && [ -z "$AFTER" ]; then
  emit t33-purge MATCH "claude purge deletes a project's transcripts (and .claude.json entry); --dry-run previews without deleting" "$OBS"
else
  emit t33-purge UNKNOWN "claude purge behaviour (see observed)" "$OBS"
fi
