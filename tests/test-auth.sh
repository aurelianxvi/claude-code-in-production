#!/usr/bin/env bash
# AUTH precedence — observed, not assumed. Isolated config dirs; tokens never printed.
set -u; cd "$(dirname "$0")"; source ./lib.sh
M="$TEST_MODEL"
P="say hi in one word"

echo "## AUTH"

# A1: OAuth token only (via settings env), no API key in env
C=$(mkcfg a1 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
( unset ANTHROPIC_API_KEY; CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 120 claude -p "$P" --output-format json --model "$M" </dev/null >a1.json 2>a1.err ); E=$?
row A1 "OAuth-token-only: exit=$E is_error=$(jget a1.json is_error) result=$(jget a1.json result)"

# A2: bogus ANTHROPIC_API_KEY ONLY (no OAuth token anywhere) -> expect 401 (valid Console key not available to us)
C=$(mkcfg a2 '{"permissions":{"defaultMode":"bypassPermissions"}}')
CLAUDE_CONFIG_DIR="$C" ANTHROPIC_API_KEY="sk-ant-api03-BOGUS" tmo 60 claude -p "$P" --output-format json --model "$M" </dev/null >a2.json 2>a2.err; E=$?
row A2 "bogus-API-key-only: exit=$E is_error=$(jget a2.json is_error) status=$(jget a2.json api_error_status) result=$(jget a2.json result)"

# A3: valid OAuth token + bogus ANTHROPIC_API_KEY -> does API key really win (401)?
C=$(mkcfg a3 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
CLAUDE_CONFIG_DIR="$C" ANTHROPIC_API_KEY="sk-ant-api03-BOGUS" tmo 60 claude -p "$P" --output-format json --model "$M" </dev/null >a3.json 2>a3.err; E=$?
row A3 "valid-OAuth+bogus-APIkey: exit=$E is_error=$(jget a3.json is_error) status=$(jget a3.json api_error_status) result=$(jget a3.json result)"

# A4: token in settings env vs shell env — settings should win. VALID in settings, BOGUS in shell -> success proves settings wins.
C=$(mkcfg a4 "{\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
( unset ANTHROPIC_API_KEY; CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="sk-ant-oat01-BOGUS-SHELL" python3 "$WORK/tmo.py" 60 claude -p "$P" --output-format json --model "$M" </dev/null >a4.json 2>a4.err ); E=$?
row A4 "settings-token-vs-shell-token(valid-in-settings,bogus-in-shell): exit=$E is_error=$(jget a4.json is_error) result=$(jget a4.json result)"

# A4b: reverse — BOGUS in settings, VALID in shell -> if settings wins this should 401
C=$(mkcfg a4b '{"env":{"CLAUDE_CODE_OAUTH_TOKEN":"sk-ant-oat01-BOGUS-SETTINGS"},"permissions":{"defaultMode":"bypassPermissions"}}')
( unset ANTHROPIC_API_KEY; CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 60 claude -p "$P" --output-format json --model "$M" </dev/null >a4b.json 2>a4b.err ); E=$?
row A4b "settings-token-vs-shell-token(bogus-in-settings,valid-in-shell): exit=$E is_error=$(jget a4b.json is_error) status=$(jget a4b.json api_error_status)"

# A5: apiKeyHelper (ranks #4, above OAuth #5). Helper returns a BOGUS key + valid OAuth in env -> expect 401 if helper wins.
C=$(mkcfg a5 "{\"apiKeyHelper\":\"$WORK/a5/helper.sh\",\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"},\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}")
printf '#!/usr/bin/env bash\necho sk-ant-api03-BOGUS-FROM-HELPER\n' > "$C/helper.sh"; chmod +x "$C/helper.sh"
( unset ANTHROPIC_API_KEY; CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" python3 "$WORK/tmo.py" 60 claude -p "$P" --output-format json --model "$M" </dev/null >a5.json 2>a5.err ); E=$?
row A5 "apiKeyHelper(bogus)+valid-OAuth: exit=$E is_error=$(jget a5.json is_error) status=$(jget a5.json api_error_status) result=$(jget a5.json result)"

# A6: invalid-flag error path (not a run error) — exit code + stderr
C=$(mkcfg a6 '{}')
CLAUDE_CONFIG_DIR="$C" tmo 30 claude -p "$P" --totally-unknown-flag --model "$M" </dev/null >a6.out 2>a6.err; E=$?
row A6 "unknown-flag: exit=$E stderr_head=$(head -c 160 a6.err | tr '\n' ' ')"

echo "## AUTH stderr samples"
for f in a1 a2 a3 a4 a4b a5; do echo "--- $f.err ---"; head -c 300 "$f.err" 2>/dev/null; echo; done
