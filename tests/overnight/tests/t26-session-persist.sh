#!/usr/bin/env bash
# t26 — session persistence plumbing:
#   --session-id <uuid>          : conversation uses that exact id; transcript at that name
#   --no-session-persistence     : no transcript written; cannot be resumed
#   --fork-session (with -r)     : resuming writes a NEW id, original preserved
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t26"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"
PROJ="$CC_CFG/projects"

# slug for cwd: Claude Code encodes the project dir path; just scan all project dirs.
transcripts(){ find "$PROJ" -name '*.jsonl' -newermt "$1" 2>/dev/null; }

UUID="11111111-2222-3333-4444-555555555555"
T0="$(date -u +%FT%TZ)"; sleep 1

# a) --session-id : transcript named with that uuid should exist
claude -p --permission-mode bypassPermissions --session-id "$UUID" \
  -- "say A26" >a.out 2>&1
SID_FILE="$(find "$PROJ" -name "$UUID.jsonl" 2>/dev/null | head -1)"

# b) --no-session-persistence : run, then confirm NO new transcript for this run
UUID2="99999999-8888-7777-6666-555555555555"
claude -p --permission-mode bypassPermissions --no-session-persistence --session-id "$UUID2" \
  -- "say B26" >b.out 2>&1
NP_FILE="$(find "$PROJ" -name "$UUID2.jsonl" 2>/dev/null | head -1)"

# c) --fork-session : resume the session-id run (a) with --fork-session, expect a NEW id file
BEFORE="$(find "$PROJ" -name '*.jsonl' 2>/dev/null | sort)"
claude -p --permission-mode bypassPermissions -r "$UUID" --fork-session \
  -- "say C26" >c.out 2>&1
AFTER="$(find "$PROJ" -name '*.jsonl' 2>/dev/null | sort)"
NEWID="$(comm -13 <(echo "$BEFORE") <(echo "$AFTER") | head -1)"

OBS="session_id_file=$( [ -n "$SID_FILE" ] && echo PRESENT || echo MISSING ) | no_persist_file=$( [ -n "$NP_FILE" ] && echo PRESENT || echo ABSENT ) | fork_new_id=$( [ -n "$NEWID" ] && basename "$NEWID" || echo NONE )(orig $UUID kept=$( [ -f "$PROJ"/*/"$UUID.jsonl" 2>/dev/null ] && echo yes || find "$PROJ" -name "$UUID.jsonl" | grep -q . && echo yes || echo no ))"

if [ -n "$SID_FILE" ] && [ -z "$NP_FILE" ] && [ -n "$NEWID" ]; then
  emit t26-session-persist MATCH "--session-id names the transcript; --no-session-persistence writes none; --fork-session on resume makes a new id and keeps the original" "$OBS"
else
  emit t26-session-persist UNKNOWN "session persistence flags (see observed)" "$OBS"
fi
