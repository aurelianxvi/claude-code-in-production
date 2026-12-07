#!/usr/bin/env bash
# t29 — non-session CLI subcommands that run without a model turn:
#   claude doctor          : health check; reads settings in cwd with no trust prompt
#   claude auto-mode       : inspect auto-mode configuration
#   claude accept-program  : with no path, lists what changed (program trust ledger)
# These are cheap, deterministic, and never hit the API — pure surface mapping.
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t29"; rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

run(){ local lbl="$1"; shift; timeout 60 claude "$@" >"$lbl.out" 2>&1; echo "rc=$?"; }

DOC_RC="$(run doctor doctor)"
DOC_HEAD="$(tr -d '\r' < doctor.out | grep -iE 'claude code|version|health|ok|settings|install' | head -3 | tr '\n' '|')"

# auto-mode needs a subcommand: `config` prints the effective auto-mode classifier
# config as JSON (user settings over defaults). `defaults` prints the shipped baseline.
AM_RC="$(run am auto-mode config)"
AM_KEYS="$(python3 -I -c 'import json,sys
try: d=json.load(open("am.out")); print("keys="+",".join(d.keys()),"allow="+str(len(d.get("allow",[]))),"soft="+str(len(d.get("soft_deny",[]))),"hard="+str(len(d.get("hard_deny",[]))),"env="+str(len(d.get("environment",[]))))
except Exception as e: print("parse_err:"+str(e))' 2>&1)"

AP_RC="$(run ap accept-program)"
AP_HEAD="$(tr -d '\r' < ap.out | head -2 | tr '\n' '|')"

OBS="doctor($DOC_RC):[$DOC_HEAD] || auto-mode-config($AM_RC): $AM_KEYS || accept-program($AP_RC):[$AP_HEAD]"
# PASS if all three ran (rc 0) and auto-mode config parsed to the 4-section classifier
if echo "$DOC_RC" | grep -q 'rc=0' && echo "$AM_RC" | grep -q 'rc=0' \
   && echo "$AM_KEYS" | grep -q 'hard=' && echo "$AP_RC" | grep -q 'rc=0'; then
  emit t29-cli-commands MATCH "doctor/accept-program run turnless; auto-mode config emits the AI-judged classifier (allow/soft_deny/hard_deny/environment)" "$OBS"
else
  emit t29-cli-commands UNKNOWN "doctor/auto-mode/accept-program (see observed)" "$OBS"
fi
