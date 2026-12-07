#!/usr/bin/env bash
# SETTINGS precedence / merge / validation — observed.
set -u; cd "$(dirname "$0")"; source ./lib.sh
M="$TEST_MODEL"
tok(){ echo "\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"}"; }

echo "## SETTINGS"

# S1: deny beats allow — allow AND deny the same Bash(touch *); expect DENIED
C=$(mkcfg s1 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\",\"allow\":[\"Bash(touch *)\"],\"deny\":[\"Bash(touch *)\"]}}")
run_cc "$C" s1.json s1.err -- -p "Use the Bash tool to run: touch z.txt" --output-format json --model "$M"
row S1 "allow+deny same rule: exit=$RESULT_EXIT denials=$(python3 -c "import json;print(len(json.load(open('s1.json')).get('permission_denials',[])))") file=$([ -f "$C/z.txt" ] && echo CREATED || echo ABSENT)"

# S2a: unknown key — does -p silently drop or error?
C=$(mkcfg s2a "{$(tok),\"totallyUnknownKey\":123,\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
run_cc "$C" s2a.json s2a.err -- -p "say hi" --output-format json --model "$M"
row S2a "unknown-key: exit=$RESULT_EXIT is_error=$(jget s2a.json is_error) stderr=$(head -c 120 s2a.err|tr '\n' ' ')"

# S2b: malformed JSON (trailing comma)
C=$(mkcfg s2b "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"},}")
run_cc "$C" s2b.json s2b.err -- -p "say hi" --output-format json --model "$M"
row S2b "malformed-json(trailing-comma): exit=$RESULT_EXIT is_error=$(jget s2b.json is_error 2>/dev/null) stderr=$(head -c 160 s2b.err|tr '\n' ' ')"

# S2c: wrong value TYPE for a known key (cleanupPeriodDays as string)
C=$(mkcfg s2c "{$(tok),\"cleanupPeriodDays\":\"notanumber\",\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
run_cc "$C" s2c.json s2c.err -- -p "say hi" --output-format json --model "$M"
row S2c "bad-value-type: exit=$RESULT_EXIT is_error=$(jget s2c.json is_error 2>/dev/null) stderr=$(head -c 200 s2c.err|tr '\n' ' ')"

# S3: env in settings overrides process env (prove with chosen var via Bash printenv)
C=$(mkcfg s3 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"},\"env\":{\"ZTEST_VAR\":\"from_settings\"}}")
ZTEST_VAR="from_shell" CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Use the Bash tool to run exactly: printenv ZTEST_VAR . Then reply with only that value." --output-format json --model "$M" </dev/null >s3.json 2>s3.err
row S3 "env-settings-vs-shell: result=$(jget s3.json result)"

# S4: --settings CLI overrides file for a scalar (model). File says one model; --settings says another; check modelUsage.
C=$(mkcfg s4 "{$(tok),\"model\":\"haiku\",\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --output-format json --settings '{"model":"sonnet"}' </dev/null >s4.json 2>s4.err
row S4 "--settings overrides file model: canonical=$(python3 -c "import json;print(list(json.load(open('s4.json')).get('modelUsage',{}).keys()))")"

# S5: list MERGE across user+project — user denies Bash(touch *), project(local) denies Bash(echo *); are BOTH denied?
C=$(mkcfg s5 "{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\",\"deny\":[\"Bash(touch *)\"]}}")
mkdir -p "$C/proj/.claude"; printf '%s' '{"permissions":{"deny":["Bash(rm *)"]}}' > "$C/proj/.claude/settings.json"
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Use the Bash tool twice: first run 'touch a.txt', then run 'rm -f nonexistent_zzz'. Report which the system blocked." --output-format json --model "$M" --add-dir "$C/proj" </dev/null >s5.json 2>s5.err
# run from the project dir so its .claude/settings.json loads:
( cd "$C/proj" && CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "Use the Bash tool twice: run 'touch a.txt' then 'rm -f zzz_nope'. Say which were blocked." --output-format json --model "$M" </dev/null >s5b.json 2>s5b.err )
row S5 "merge user-deny+project-deny: denials=$(python3 -c "import json;[print(x['tool_input'].get('command')) for x in json.load(open('s5b.json')).get('permission_denials',[])]" 2>/dev/null | tr '\n' ';')"

echo "## SETTINGS stderr samples"
for f in s2a s2b s2c; do echo "--- $f.err ---"; head -c 400 "$f.err" 2>/dev/null; echo; done
