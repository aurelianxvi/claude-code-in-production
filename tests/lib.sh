#!/usr/bin/env bash
# Shared helpers for the empirical test suite. Source this.
# Every test runs in an isolated throwaway CLAUDE_CONFIG_DIR under $WORK (mktemp). Never touches ~/.claude
# or any live service. Tokens are read from the user settings only to authenticate test runs; never printed.
export PATH="$HOME/.local/bin:$PATH"

: "${CLAUDE_SETTINGS_SRC:=$HOME/.claude/settings.json}"
TOK="$(python3 -c "import json;print(json.load(open('$CLAUDE_SETTINGS_SRC'))['env']['CLAUDE_CODE_OAUTH_TOKEN'])")"
export VALID_OAUTH="$TOK"
: "${TEST_MODEL:=sonnet}"

WORK="$(mktemp -d)"
cleanup(){ rm -rf "$WORK"; }
trap cleanup EXIT

# python timeout wrapper (macOS has no `timeout`); prints TIMEOUT and exits 124 on expiry.
cat > "$WORK/tmo.py" <<'EOF'
import subprocess,sys
try: sys.exit(subprocess.run(sys.argv[2:],timeout=int(sys.argv[1])).returncode)
except subprocess.TimeoutExpired: sys.stderr.write("TIMEOUT\n"); sys.exit(124)
EOF
tmo(){ python3 "$WORK/tmo.py" "$@"; }

# make an isolated config dir with the given settings.json content ($2); echoes its path
mkcfg(){ local name="$1"; local json="$2"; local d="$WORK/$name"; mkdir -p "$d"; printf '%s' "$json" > "$d/settings.json"; echo "$d"; }

# extract a field from a json result file via python
jget(){ python3 -c "import json;
try: print(json.load(open('$1')).get('$2'))
except Exception as e: print('<<unparseable:'+type(e).__name__+'>>')"; }

# run claude -p in config dir $1 with the token in env, remaining args passed through; stdout->$2 stderr->$3
# usage: run_cc <cfgdir> <outfile> <errfile> -- <extra claude args...>   (prompt + flags after --)
RESULT_EXIT=0
run_cc(){ local cfg="$1" out="$2" err="$3"; shift 3; [ "$1" = "--" ] && shift
  CLAUDE_CONFIG_DIR="$cfg" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude "$@" </dev/null >"$out" 2>"$err"
  RESULT_EXIT=$?; return 0; }

row(){ printf 'CASE|%s|%s\n' "$1" "$2"; }   # id | observation
