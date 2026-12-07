#!/usr/bin/env bash
# MODEL — alias resolution, [1m] context, invalid id. (Limit behavior tested separately via the parser unit test.)
set -u; cd "$(dirname "$0")"; source ./lib.sh
tok(){ echo "\"env\":{\"CLAUDE_CODE_OAUTH_TOKEN\":\"$VALID_OAUTH\"}"; }
BASE="{$(tok),\"permissions\":{\"defaultMode\":\"bypassPermissions\"}}"

echo "## MODEL"
canon(){ python3 -c "import json;mu=json.load(open('$1')).get('modelUsage',{});print([ (k,v.get('contextWindow')) for k,v in mu.items()])"; }

for alias in sonnet opus haiku; do
  C=$(mkcfg "m_$alias" "$BASE")
  CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --output-format json --model "$alias" </dev/null >"m_$alias.json" 2>"m_$alias.err"
  row "M-$alias" "alias '$alias' -> $(canon "m_$alias.json" 2>/dev/null)"
done

# opus[1m] and sonnet[1m]
for alias in "opus[1m]" "sonnet[1m]"; do
  safe=$(echo "$alias" | tr -d '[]')
  C=$(mkcfg "m_$safe" "$BASE")
  CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --output-format json --model "$alias" </dev/null >"m_$safe.json" 2>"m_$safe.err"
  row "M-$safe" "'$alias' -> $(canon "m_$safe.json" 2>/dev/null)"
done

# full id pin
C=$(mkcfg m_full "$BASE")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 120 claude -p "hi" --output-format json --model "claude-sonnet-5-5" </dev/null >m_full.json 2>m_full.err
row M-full "full-id claude-sonnet-5-5 -> $(canon m_full.json 2>/dev/null)"

# invalid id (also covered in headless H9; capture error shape here)
C=$(mkcfg m_bad "$BASE")
CLAUDE_CONFIG_DIR="$C" CLAUDE_CODE_OAUTH_TOKEN="$VALID_OAUTH" tmo 60 claude -p "hi" --output-format json --model "claude-does-not-exist" </dev/null >m_bad.json 2>m_bad.err; E=$?
row M-bad "invalid id: exit=$E is_error=$(jget m_bad.json is_error 2>/dev/null) status=$(jget m_bad.json api_error_status 2>/dev/null) err=$(head -c 160 m_bad.err|tr '\n' ' ')"
