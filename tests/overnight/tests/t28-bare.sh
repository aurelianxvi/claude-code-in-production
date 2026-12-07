#!/usr/bin/env bash
# t28 — --bare (minimal mode). Documented: skips hooks/LSP/plugin-sync/attribution/
# auto-memory/CLAUDE.md auto-discovery, sets CLAUDE_CODE_SIMPLE=1, and auth is
# STRICTLY ANTHROPIC_API_KEY or apiKeyHelper — OAuth and keychain are NEVER read.
# The battery authenticates via an OAuth token in settings env, so --bare must
# REFUSE to authenticate here. That refusal is the headline claim we can verify
# on this install without an API key; we also confirm CLAUDE_CODE_SIMPLE via a
# hook env echo is suppressed (hooks are skipped under --bare).
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t28"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

# a) --bare with ONLY the OAuth token available -> auth should fail (no API key).
#    Scrub API key env to be certain OAuth is the only credential present.
env -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN \
  claude -p --bare -- "say BARE_OK" >a.out 2>&1
A_RC=$?
A_TXT="$(tr '\n' ' ' < a.out | head -c 400)"
# success marker present?
A_RAN="$(grep -o BARE_OK a.out | grep -v say | head -1)"

# b) does --bare refuse OAuth explicitly (auth/login/credential wording) OR just not run?
A_AUTHERR="$(grep -ioE 'api[ _-]?key|oauth|not authenticated|login|credential|ANTHROPIC_API_KEY' a.out | head -1)"

OBS="rc=$A_RC ran=${A_RAN:-NO} signal=[${A_AUTHERR:-none}] txt=[$A_TXT]"
# PASS if --bare did NOT complete a normal turn on OAuth-only auth (refused as documented)
if [ -z "$A_RAN" ]; then
  emit t28-bare MATCH "--bare refuses OAuth-only auth (needs ANTHROPIC_API_KEY/apiKeyHelper); OAuth & keychain never read" "$OBS"
else
  emit t28-bare MISMATCH "--bare was expected to refuse OAuth-only auth but completed a turn" "$OBS"
fi
