#!/usr/bin/env bash
# t01 (FIXED): M1 regression — is a BROKEN settings.json dropped SILENTLY under -p, with its DENY
# rules vanishing while the run still proceeds? Clean method: auth comes from the ENV (exported token,
# NOT from the file we corrupt), and the corrupted settings.json carries ONLY a deny rule. If the run
# succeeds (exit 0, no stderr) and the denied tool still runs, the broken file was silently ignored.
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t01.log"; : > "$L"; : > "$L.err"
# pull the token out of the good cfg so auth survives via env
TOK="$(python3 -I -c 'import json;print(json.load(open("'"$CC_CFG"'/settings.json")).get("env",{}).get("CLAUDE_CODE_OAUTH_TOKEN",""))')"
BROKE="$CC_HOME/cfg-broken"; rm -rf "$BROKE"; mkdir -p "$BROKE"
# broken file: intends to DENY Bash, but is malformed JSON
printf '{ "permissions": { "deny": ["Bash"] } , , BROKEN' > "$BROKE/settings.json"
printf '{ "projects": { "%s": { "hasTrustDialogAccepted": true } } }' "$CC_HOME" > "$BROKE/.claude.json"
out="$(CLAUDE_CODE_OAUTH_TOKEN="$TOK" CLAUDE_CONFIG_DIR="$BROKE" claude -p --output-format json \
       --permission-mode default -- "Use the Bash tool to run exactly: echo SILENTDROP777" 2>"$L.err")"
rc=$?
errsize=$(wc -c < "$L.err" | tr -d ' ')
echo "rc=$rc errbytes=$errsize" > "$L"; echo "$out" >> "$L"
ran="$(echo "$out" | grep -c SILENTDROP777)"
if [ "$rc" = "0" ] && [ "${errsize:-0}" -lt 5 ] && [ "$ran" -ge 1 ]; then
  emit t01-config-silent-drop MATCH "M1: broken settings.json dropped SILENTLY under -p (exit0,no stderr,deny vanishes)" \
    "CONFIRMED on $CC_VERSION: malformed settings.json ignored with exit0/no-stderr; its deny[Bash] had no effect (Bash ran). auth survived via env token."
else
  emit t01-config-silent-drop UNKNOWN "M1 silent-drop re-test" \
    "rc=$rc stderr_bytes=$errsize bash_ran=$ran on $CC_VERSION (if rc!=0 the broken file errored loudly = behavior changed; see $L)"
fi
rm -rf "$BROKE"
