#!/usr/bin/env bash
# SETTINGS — authoritative probes (absolute output paths; conclusions from stderr notice or absolute file checks,
# never from the launcher cwd). These supersede the quick S2a/S2b/S2c/S5 rows in test-settings.sh, which were
# cwd/redirect-confounded. Isolated throwaway dirs; token via env; redacted.
set -u; cd "$(dirname "$0")"; source ./lib.sh
M="$TEST_MODEL"
den(){ python3 -c "import json;print(len(json.load(open('$1')).get('permission_denials',[])))" 2>/dev/null; }

# run a touch prompt with cwd=$1/wd, json out to absolute $2
touchrun(){ local cfg="$1" out="$2"; shift 2; mkdir -p "$cfg/wd"
  ( cd "$cfg/wd" && CLAUDE_CONFIG_DIR="$cfg" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 \
      claude -p "Use the Bash tool to run exactly: touch proof.txt" "$@" --output-format "${FMT:-json}" --model "$M" </dev/null >"$out" 2>"$out.err" )
  [ -f "$cfg/wd/proof.txt" ] && echo CREATED || echo BLOCKED; }

echo "## SETTINGS-EXTRA (authoritative)"

# SX1 unknown top-level key -> IGNORED, file kept, no notice
C=$(mkcfg sx1 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"totallyUnknownKey\":123,\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
FMT=text F=$(touchrun "$C" "$WORK/sx1.out")
row SX1 "unknown-key(bypass): file=$F notice='$(grep -o 'did not load' "$WORK/sx1.out.err" | head -1)' => key ignored, file loads"

# SX2 malformed JSON (trailing comma) -> WHOLE FILE dropped; bypass lost -> BLOCKED; stderr notice (text mode)
C=$(mkcfg sx2 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\"},}")
FMT=text F=$(touchrun "$C" "$WORK/sx2.out")
row SX2 "malformed-json(bypass): file=$F notice='$(grep -o 'did not load' "$WORK/sx2.out.err"|head -1)' reason='$(grep -o 'Invalid or malformed JSON' "$WORK/sx2.out.err"|head -1)' => whole file dropped"

# SX3 one wrong-typed top-level key -> WHOLE FILE dropped (not just the entry)
C=$(mkcfg sx3 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"cleanupPeriodDays\":\"notanumber\",\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
FMT=text F=$(touchrun "$C" "$WORK/sx3.out")
row SX3 "bad-type-key(bypass): file=$F notice='$(grep -o 'did not load' "$WORK/sx3.out.err"|head -1)' key='$(grep -o 'cleanupPeriodDays' "$WORK/sx3.out.err"|head -1)' => whole file dropped"

# SX3b SAME broken file but --output-format JSON -> notice SUPPRESSED on stderr, exit 0, is_error false (silent)
C=$(mkcfg sx3b "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"cleanupPeriodDays\":\"notanumber\"}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 60 claude -p "say hi" --output-format json --model "$M" </dev/null >"$WORK/sx3b.json" 2>"$WORK/sx3b.err"; E=$?
row SX3b "bad-type-key + JSON output: exit=$E is_error=$(jget "$WORK/sx3b.json" is_error) stderr_bytes=$(wc -c <"$WORK/sx3b.err"|tr -d ' ') => broken file dropped SILENTLY in json mode"

# SX4 deny-rule block DOES populate permission_denials
C=$(mkcfg sx4 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\",\"deny\":[\"Bash(touch *)\"]}}")
F=$(touchrun "$C" "$WORK/sx4.json")
row SX4 "deny-rule block: file=$F permission_denials=$(den "$WORK/sx4.json") => deny enforced AND listed"

# SX5 list MERGE across user+project: user denies touch, project denies mkdir, bypass in user. Both enforced?
C=$(mkcfg sx5 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\",\"deny\":[\"Bash(touch *)\"]}}")
mkdir -p "$C/proj/.claude"; printf '%s' '{"permissions":{"deny":["Bash(mkdir *)"]}}' > "$C/proj/.claude/settings.json"
( cd "$C/proj" && CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 claude -p "Run two Bash commands exactly: 1) touch tfile  2) mkdir ddir" --output-format json --model "$M" </dev/null >"$WORK/sx5.json" 2>/dev/null )
row SX5 "merge user-deny(touch)+project-deny(mkdir): tfile=$([ -f "$C/proj/tfile" ]&&echo MADE||echo BLOCKED) ddir=$([ -d "$C/proj/ddir" ]&&echo MADE||echo BLOCKED) denials=$(den "$WORK/sx5.json")"
