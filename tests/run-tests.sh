#!/usr/bin/env bash
# Repeatable safety tests for Claude Code headless behavior.
# Runs ONLY in an isolated throwaway CLAUDE_CONFIG_DIR — never touches ~/.claude or any live service.
# Auth: reads the OAuth token from the current user settings (adjust SRC if needed) and passes it via env.
# Usage:  bash run-tests.sh
set -u
export PATH="$HOME/.local/bin:$PATH"

SRC="${CLAUDE_SETTINGS_SRC:-$HOME/.claude/settings.json}"
TOK="$(python3 -c "import json;print(json.load(open('$SRC'))['env']['CLAUDE_CODE_OAUTH_TOKEN'])")"
export CLAUDE_CODE_OAUTH_TOKEN="$TOK"
MODEL="${TEST_MODEL:-sonnet}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

# macOS has no `timeout`; tiny Python wrapper.
cat > tmo.py <<'EOF'
import subprocess,sys
try: sys.exit(subprocess.run(sys.argv[2:],timeout=int(sys.argv[1])).returncode)
except subprocess.TimeoutExpired: print("TIMEOUT",file=sys.stderr); sys.exit(124)
EOF

cfg(){ mkdir -p "$WORK/$1"; echo "$WORK/$1"; }

echo "===== TEST 1: headless json + exit code + stdin-wait ====="
C=$(cfg t1); echo '{"permissions":{"defaultMode":"bypassPermissions","deny":["AskUserQuestion"]}}' > "$C/settings.json"
CLAUDE_CONFIG_DIR="$C" python3 tmo.py 90 claude -p "say hi in exactly one word" --output-format json --model "$MODEL" </dev/null >t1.json 2>t1.err
echo "exit=$? (expect 0)"; echo "result: $(python3 -c "import json;print(json.load(open('t1.json'))['result'])")"
echo "is_error: $(python3 -c "import json;print(json.load(open('t1.json'))['is_error'])")"
grep -q "no stdin" t1.err && echo "NOTE: stdin-wait warning fires without </dev/null"

echo "===== TEST 2: --resume continuity ====="
C=$(cfg t2); echo '{"permissions":{"defaultMode":"bypassPermissions"}}' > "$C/settings.json"
SID=$(CLAUDE_CONFIG_DIR="$C" python3 tmo.py 90 claude -p "Remember the secret word is PLATYPUS. Reply OK only." --output-format json --model "$MODEL" </dev/null 2>/dev/null | python3 -c "import json,sys;print(json.load(sys.stdin)['session_id'])")
echo "session_id=$SID"
CLAUDE_CONFIG_DIR="$C" python3 tmo.py 90 claude -p "What was the secret word? One word." --resume "$SID" --output-format json --model "$MODEL" </dev/null 2>/dev/null \
  | python3 -c "import json,sys;d=json.load(sys.stdin);print('recalled:',repr(d['result']),'| same_session:',d['session_id']=='$SID')"

echo "===== TEST 3: permission deny of a gated command in manual -p (does NOT hang) ====="
C=$(cfg t3); echo '{}' > "$C/settings.json"
CLAUDE_CONFIG_DIR="$C" python3 tmo.py 90 claude -p "Create an empty file named proof.txt using the Bash tool (touch). No other method." --output-format json --model "$MODEL" </dev/null 2>/dev/null \
  | python3 -c "import json,sys;d=json.load(sys.stdin);print('denied_calls:',len(d.get('permission_denials',[])),'| result_ok:',not d['is_error'])"
echo "proof.txt created? $([ -f "$C/proof.txt" ] && echo YES || echo NO)  (expect NO)"

echo "===== TEST 3c: --permission-prompts none denies, no hang ====="
C=$(cfg t3c); echo '{}' > "$C/settings.json"
CLAUDE_CONFIG_DIR="$C" python3 tmo.py 90 claude -p "Use the Bash tool to run: touch proof2.txt" --permission-prompts none --output-format json --model "$MODEL" </dev/null 2>/dev/null \
  | python3 -c "import json,sys;d=json.load(sys.stdin);print('denied_calls:',len(d.get('permission_denials',[])))"

echo "===== TEST 4: settings.json env overrides shell env ====="
C=$(cfg t4); echo '{"permissions":{"defaultMode":"bypassPermissions"},"env":{"CC_PRECEDENCE_TEST":"from_settings_json"}}' > "$C/settings.json"
CC_PRECEDENCE_TEST="from_shell_env" CLAUDE_CONFIG_DIR="$C" python3 tmo.py 120 claude -p "Use the Bash tool to run exactly: printenv CC_PRECEDENCE_TEST . Then tell me only the value printed." --output-format json --model "$MODEL" </dev/null 2>/dev/null \
  | python3 -c "import json,sys;print('value_seen:',repr(json.load(sys.stdin)['result']),'(expect from_settings_json)')"

echo "===== TEST 5: ANTHROPIC_API_KEY outranks the OAuth token in -p (bogus key -> 401) ====="
C=$(cfg t5); echo '{"permissions":{"defaultMode":"bypassPermissions"}}' > "$C/settings.json"
CLAUDE_CONFIG_DIR="$C" ANTHROPIC_API_KEY="sk-ant-INVALID-FOR-TEST" python3 tmo.py 60 claude -p "say hi" --output-format json --model "$MODEL" </dev/null >t5.json 2>/dev/null
echo "exit=$? (expect 1)"
python3 -c "import json;d=json.load(open('t5.json'));print('is_error:',d['is_error'],'| api_error_status:',d.get('api_error_status'),'| result:',repr(d['result']))"

echo "===== done ====="
