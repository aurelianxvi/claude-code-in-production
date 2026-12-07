#!/usr/bin/env bash
# HEADLESS — output formats, exit codes, stdin wait, resume, system-prompt freeze, continue, concurrent resume.
set -u; cd "$(dirname "$0")"; source ./lib.sh
M="$TEST_MODEL"
tok(){ echo "\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"}"; }
BASE="{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}"

echo "## HEADLESS"

# H1: text output
C=$(mkcfg h1 "$BASE")
run_cc "$C" h1.txt h1.err -- -p "say hi in one word" --output-format text --model "$M"
row H1 "text-output: exit=$RESULT_EXIT body=$(tr -d '\n' <h1.txt | head -c 80)"

# H2: stream-json — count event types, confirm a result event
C=$(mkcfg h2 "$BASE")
run_cc "$C" h2.jsonl h2.err -- -p "say hi" --output-format stream-json --verbose --model "$M"
row H2 "stream-json types: $(python3 -c "import json,sys,collections;c=collections.Counter(json.loads(l).get('type') for l in open('h2.jsonl') if l.strip());print(dict(c))" 2>/dev/null)"

# H3: stdin wait — measure seconds WITHOUT </dev/null vs WITH. Use `true |` to give an immediately-closed stdin for the 'with' case.
C=$(mkcfg h3 "$BASE")
S=$(date +%s); CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" claude -p "hi" --output-format json --model "$M" </dev/null >/dev/null 2>h3a.err; A=$(( $(date +%s) - S ))
# 'without </dev/null': attach a pipe that stays open ~0s by closing immediately is still a pipe; to show the wait, leave stdin a tty-less open pipe via a sleep
S=$(date +%s); ( sleep 6; echo ) | ( CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" claude -p "hi" --output-format json --model "$M" >/dev/null 2>h3b.err ); B=$(( $(date +%s) - S ))
row H3 "stdin: with</dev/null=${A}s ; with-open-pipe(6s)=${B}s ; warn=$(grep -c 'no stdin' h3b.err 2>/dev/null)"

# H4: resume continuity
C=$(mkcfg h4 "$BASE")
SID=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Remember the secret word is PLATYPUS. Reply OK." --output-format json --model "$M" </dev/null 2>/dev/null | jget /dev/stdin session_id 2>/dev/null)
SID=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Remember the secret word is PLATYPUS. Reply OK." --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['session_id'])")
R=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "What was the secret word? One word." --resume "$SID" --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['result'])")
row H4 "resume-recall: word=$R"

# H5: changed --append-system-prompt on resume — frozen until compaction?
C=$(mkcfg h5 "$BASE")
SID=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Reply with just: ready" --append-system-prompt "End every reply with the token ZEBRA." --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['session_id'])")
R1=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Say the word apple." --resume "$SID" --append-system-prompt "End every reply with the token GIRAFFE." --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['result'])")
row H5 "resume-changed-append-sysprompt: reply=$(echo "$R1" | tr '\n' ' ' | head -c 120) (ZEBRA=frozen, GIRAFFE=changed)"

# H6: --continue vs --resume (continue most-recent in cwd)
C=$(mkcfg h6 "$BASE"); mkdir -p "$C/wd"
( cd "$C/wd" && CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Remember the number 4242. Reply OK." --output-format json --model "$M" </dev/null >/dev/null 2>/dev/null )
R=$( cd "$C/wd" && CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "What number did I give? digits only" --continue --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['result'])" )
row H6 "continue-recall(-p --continue): num=$(echo "$R"|tr -d '\n'|head -c 40)"

# H7: concurrent two -p --resume on ONE session id — are messages lost?
C=$(mkcfg h7 "$BASE")
SID=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "We will store facts. Reply OK." --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['session_id'])")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Fact A: the color is CRIMSON. Reply OK." --resume "$SID" --output-format json --model "$M" </dev/null >h7a.json 2>h7a.err &
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Fact B: the animal is OTTER. Reply OK." --resume "$SID" --output-format json --model "$M" </dev/null >h7b.json 2>h7b.err &
wait
SA=$(jget h7a.json session_id 2>/dev/null); SB=$(jget h7b.json session_id 2>/dev/null)
R=$(CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "What color and what animal did I tell you? Name both if known, or say which is missing." --resume "$SID" --output-format json --model "$M" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['result'])")
row H7 "concurrent-resume: sidA=$SA sidB=$SB base=$SID | final-recall=$(echo "$R"|tr '\n' ' '|head -c 200)"

# H8: --session-id with chosen UUID
C=$(mkcfg h8 "$BASE"); U="550e8400-e29b-41d4-a716-446655440000"
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --session-id "$U" --output-format json --model "$M" </dev/null >h8.json 2>h8.err
row H8 "chosen-session-id: requested=$U got=$(jget h8.json session_id)"

# H9: invalid model id
C=$(mkcfg h9 "$BASE")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 60 claude -p "hi" --model "claude-nonexistent-99" --output-format json </dev/null >h9.json 2>h9.err; E=$?
row H9 "invalid-model: exit=$E is_error=$(jget h9.json is_error 2>/dev/null) status=$(jget h9.json api_error_status 2>/dev/null) stderr=$(head -c 160 h9.err|tr '\n' ' ')"

# H10: --max-turns 1 on a task that needs tools
C=$(mkcfg h10 "$BASE")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Run three separate bash commands: echo 1; then echo 2; then echo 3." --max-turns 1 --output-format json --model "$M" </dev/null >h10.json 2>h10.err; E=$?
row H10 "max-turns=1: exit=$E num_turns=$(jget h10.json num_turns 2>/dev/null) subtype=$(jget h10.json subtype 2>/dev/null) is_error=$(jget h10.json is_error 2>/dev/null)"

# H11: --json-schema structured output
C=$(mkcfg h11 "$BASE")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Give the capital of France." --output-format json --json-schema '{"type":"object","properties":{"capital":{"type":"string"}},"required":["capital"]}' --model "$M" </dev/null >h11.json 2>h11.err; E=$?
row H11 "json-schema: exit=$E structured_output=$(python3 -c "import json;print(json.load(open('h11.json')).get('structured_output'))" 2>/dev/null)"

echo "## HEADLESS notes"
echo "h9.err:"; head -c 300 h9.err 2>/dev/null; echo
