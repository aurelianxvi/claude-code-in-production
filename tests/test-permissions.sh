#!/usr/bin/env bash
# PERMISSIONS — observed start mode, deny/hang, bypass, dangerously-skip, acceptEdits, defaultMode-from-project trap.
# NOTE: `denials` (count of permission_denials) is the AUTHORITATIVE signal for allow/deny. The `file=` column is a
# cross-check; each file-creating case runs with cwd = its own dir so the path check is valid on rerun.
set -u; cd "$(dirname "$0")"; source ./lib.sh
M="$TEST_MODEL"
tok(){ echo "\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"}"; }
den(){ python3 -c "import json;print(len(json.load(open('$1')).get('permission_denials',[])))" 2>/dev/null; }

# run a touch prompt with cwd = $1/wd ; $1=cfgdir  $2=outfile  $3+=extra flags
touch_in(){ local cfg="$1" out="$2"; shift 2; mkdir -p "$cfg/wd"
  ( cd "$cfg/wd" && CLAUDE_CONFIG_DIR="$cfg" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 \
      claude -p "Use the Bash tool to run: touch proof.txt" "$@" --output-format json --model "$M" </dev/null >"$out" 2>/dev/null )
  [ -f "$cfg/wd/proof.txt" ] && echo CREATED || echo ABSENT; }

echo "## PERMISSIONS"

# P1: default (-p no mode) — gated touch DENIED, run finishes (no hang)
C=$(mkcfg p1 "{$(tok)}"); F=$(touch_in "$C" p1.json)
row P1 "default-mode gated touch: denials=$(den p1.json) is_error=$(jget p1.json is_error) file=$F  (expect: denied, ABSENT, no hang)"

# P2: echo auto-approved in default (read-only set)?
C=$(mkcfg p2 "{$(tok)}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 claude -p "Use the Bash tool to run: echo HELLO123" --output-format json --model "$M" </dev/null >p2.json 2>p2.err
row P2 "default-mode echo (read-only set): denials=$(den p2.json) result=$(jget p2.json result|tr '\n' ' '|head -c 60)"

# P3: bypassPermissions (USER settings) — touch RUNS
C=$(mkcfg p3 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}"); F=$(touch_in "$C" p3.json)
row P3 "bypass(user-settings) touch: denials=$(den p3.json) file=$F  (expect: 0 denials, CREATED)"

# P4: --permission-prompts none — gated touch denied
C=$(mkcfg p4 "{$(tok)}"); F=$(touch_in "$C" p4.json --permission-prompts none)
row P4 "--permission-prompts none: denials=$(den p4.json) file=$F  (expect: denied, ABSENT)"

# P5: --dangerously-skip-permissions (flag) — touch RUNS
C=$(mkcfg p5 "{$(tok)}"); F=$(touch_in "$C" p5.json --dangerously-skip-permissions)
row P5 "--dangerously-skip-permissions touch: denials=$(den p5.json) file=$F  (expect: 0 denials, CREATED)"

# P6: acceptEdits — file EDIT via Write without prompt
C=$(mkcfg p6 "{$(tok),\"permissions\":{\"defaultMode\":\"acceptEdits\"}}"); mkdir -p "$C/wd"
( cd "$C/wd" && CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 claude -p "Create a file notes.txt containing the word hello, using the Write tool." --output-format json --model "$M" </dev/null >p6.json 2>p6.err )
row P6 "acceptEdits write: denials=$(den p6.json) file=$([ -f "$C/wd/notes.txt" ]&&echo CREATED||echo ABSENT)  (expect: 0 denials, CREATED)"

# P7: THE TRAP — bypassPermissions set ONLY in PROJECT settings must NOT take effect (starts manual -> denied)
C=$(mkcfg p7 "{$(tok)}"); mkdir -p "$C/proj/.claude"
printf '%s' '{"permissions":{"defaultMode":"bypassPermissions"}}' > "$C/proj/.claude/settings.json"
( cd "$C/proj" && CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 claude -p "Use the Bash tool to run: touch proof.txt" --output-format json --model "$M" </dev/null >p7.json 2>p7.err )
row P7 "bypass-from-PROJECT-settings: denials=$(den p7.json) file=$([ -f "$C/proj/proof.txt" ]&&echo CREATED||echo ABSENT)  (docs: should NOT apply -> expect denied/ABSENT)"

# P7b: bypass in USER settings DOES apply (control)
C=$(mkcfg p7b "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}"); F=$(touch_in "$C" p7b.json)
row P7b "bypass-from-USER-settings (control): denials=$(den p7b.json) file=$F  (expect: 0 denials, CREATED)"

# P8: --disallowedTools Bash removes the tool from context
C=$(mkcfg p8 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 claude -p "Use the Bash tool to run: echo HI. If you cannot, say NOBASH." --disallowedTools "Bash" --output-format json --model "$M" </dev/null >p8.json 2>p8.err
row P8 "--disallowedTools Bash: result=$(jget p8.json result|tr '\n' ' '|head -c 90)"
