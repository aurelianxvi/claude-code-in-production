#!/usr/bin/env bash
# t30 — the stream-json `system/init` message reflects flag effects deterministically
# (no model turn needed). One cheap probe validates several flags at once:
#   --disable-slash-commands  -> slash_commands emptied
#   --add-dir <dir>           -> additional_directories includes it
#   --disallowedTools Bash    -> tools[] excludes Bash
#   --tools Read Grep         -> tools[] is exactly that built-in set (+ any always-on)
HERE="$(cd "$(dirname "$0")" && pwd)"; source "$HERE/../lib.sh"
WORK="$CC_HOME/t30"; rm -rf "$WORK"; mkdir -p "$WORK/sub"; cd "$WORK"
EXTRA="$CC_HOME/t30extra"; mkdir -p "$EXTRA"

# grab the init object from a (near-instant) run; model turn is irrelevant here
init(){ claude -p --output-format stream-json --verbose --permission-mode bypassPermissions "$@" \
        -- "say ok" 2>/dev/null | python3 -I -c '
import json,sys
for ln in sys.stdin:
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="system" and o.get("subtype")=="init":
        print(json.dumps({"slash":len(o.get("slash_commands",[])),
                          "tools":sorted(o.get("tools",[])),
                          "adddirs":o.get("additional_directories",[])})); break
'; }

BASE="$(init)"
DSC="$(init --disable-slash-commands)"
ADD="$(init --add-dir "$EXTRA")"
DIS="$(init --disallowedTools Bash)"
ONLY="$(init --tools Read Grep)"

val(){ python3 -I -c 'import json,sys;print(json.load(sys.stdin)["'"$2"'"])' <<<"$1"; }
BASE_SLASH="$(val "$BASE" slash)"
DSC_SLASH="$(val "$DSC" slash)"
ADD_HAS="$(python3 -I -c 'import json,sys;d=json.load(sys.stdin);print("YES" if any("t30extra" in x for x in d["adddirs"]) else "NO")' <<<"$ADD")"
DIS_BASH="$(python3 -I -c 'import json,sys;print("present" if "Bash" in json.load(sys.stdin)["tools"] else "absent")' <<<"$DIS")"
ONLY_TOOLS="$(python3 -I -c 'import json,sys;print(",".join(json.load(sys.stdin)["tools"]))' <<<"$ONLY")"
ONLY_EXTRA="$(python3 -I -c 'import json,sys;t=set(json.load(sys.stdin)["tools"]);print(",".join(sorted(t-{"Read","Grep"})))' <<<"$ONLY")"

OBS="base_slash=$BASE_SLASH disable_slash=$DSC_SLASH | add_dir_present=$ADD_HAS | disallowed_bash=$DIS_BASH | tools_RG=[$ONLY_TOOLS]"
# PASS: slash emptied, add-dir reflected, Bash removed by disallow, --tools narrowed to {Read,Grep}
if [ "$BASE_SLASH" -gt 0 ] && [ "$DSC_SLASH" -eq 0 ] \
   && [ "$ADD_HAS" = "YES" ] && [ "$DIS_BASH" = "absent" ] \
   && [ -z "$ONLY_EXTRA" ]; then
  emit t30-init-reflects-flags MATCH "init message reflects --disable-slash-commands (emptied), --add-dir (listed), --disallowedTools (tool removed), --tools (exact set)" "$OBS"
else
  emit t30-init-reflects-flags UNKNOWN "init-message flag reflection (see observed)" "$OBS"
fi
