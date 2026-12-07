#!/usr/bin/env bash
# run-matrix.sh — deterministic per-release re-verification pass.
#
# Runs the FAST, self-contained, verdict-emitting tests (not the long statistical
# TTL/idle ones) against whatever `claude` is installed, then runs the version
# drift detector. This is the job a CI runner invokes on each new release:
#   - a new cc_version appends fresh records to results.jsonl
#   - version-delta.py compares it to the prior version and flags CHANGED rows
#   - a CHANGED row (or any FAIL/ERROR) fails the job so a human re-confirms
#
# Works two ways:
#   VM / local:  source overnight/lib.sh env already present (CC_CFG has the token)
#   CI:          export CLAUDE_CODE_OAUTH_TOKEN=... ; this script bootstraps CC_CFG
#
# Usage:  bash run-matrix.sh [--only "t08 t15-sdk-deep"]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/lib.sh"
TDIR="$HERE/tests"

# CI bootstrap: if the isolated config has no token but the env does, seed it.
if [ ! -f "$CC_CFG/settings.json" ] && [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then
  mkdir -p "$CC_CFG"
  python3 -I - "$CC_CFG/settings.json" "$CLAUDE_CODE_OAUTH_TOKEN" <<'PY'
import json,sys
json.dump({"env":{"CLAUDE_CODE_OAUTH_TOKEN":sys.argv[2]},
           "permissions":{"defaultMode":"bypassPermissions"}}, open(sys.argv[1],"w"))
PY
fi

# deterministic, fast, verdict-emitting set (order = cheap first)
QUEUE="t00-smoke t01-config-silent-drop t02b-hook-events-full t02c-hook-triggers \
t08-mcp-init t09-skills-p t10-plugins t12-subagent-model t13-bare-skills \
t14-agent-sdk t15-sdk-deep t16-io-flags t11-bg-lifecycle \
t17-safe-restricted t18-daemon-respawn t19-worktree-isolation t20-mcp-timeout \
t23-disallowed-tools t24-setting-sources t25-strict-mcp t26-session-persist \
t27-system-prompt t28-bare t29-cli-commands t30-init-reflects-flags t31-stream-event-flags t32-agent-select t33-purge t34-bg-attach-env"
# NOTE: t21-mcp-http is excluded from the default queue — it needs an external
# FastMCP server running (tests/overnight/tests/http_mcp_server.py on :8765).
# Start that first, then: run-matrix.sh --only "t21-mcp-http".

# optional subset: --only "t00-smoke t08-mcp-init"
if [ "${1:-}" = "--only" ] && [ -n "${2:-}" ]; then QUEUE="$2"; fi

echo "== run-matrix: version=$CC_VERSION =="
fails=0
for t in $QUEUE; do
  if [ ! -f "$TDIR/$t.sh" ]; then echo "SKIP $t (no script)"; continue; fi
  [ -f "$CC_HOME/.limit_backoff" ] && { echo "limit backoff; sleeping 900s"; sleep 900; rm -f "$CC_HOME/.limit_backoff"; }
  echo "-- RUN $t --"
  if bash "$TDIR/$t.sh" >>"$LOGDIR/$t.matrix" 2>&1; then echo "   ok"; else echo "   $t exited non-zero (recorded)"; fails=$((fails+1)); fi
done

echo
echo "== drift check (version-delta) =="
# version-delta.py lives one dir up (tests/), beside this battery
DELTA="$(cd "$HERE/.." && pwd)/version-delta.py"
if [ -f "$DELTA" ]; then
  python3 "$DELTA" "$RESULTS_DIR/results.jsonl"
  drift=$?
else
  echo "version-delta.py not found at $DELTA"; drift=0
fi

echo
echo "== summary: $fails test scripts exited non-zero; drift exit=$drift =="
# non-zero if any test crashed or drift was detected
[ "$fails" -eq 0 ] && [ "$drift" -eq 0 ]
