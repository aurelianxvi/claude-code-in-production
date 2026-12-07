#!/usr/bin/env bash
# t06 (HARDENED, OVERNIGHT): measure prompt-cache TTL. Resume one session at growing idle gaps, record
# cache_read each turn; the gap where cache_read collapses to ~0 ON A SUCCESSFUL TURN brackets the TTL.
# Hardening: UNIQUE per-run cfg dir (mktemp, no cross-run collision) + a seed-success guard (abort if the
# seed turn fails, so we never log a run of "No conversation found" artifacts).
source "$(dirname "$0")/../lib.sh"
L="$LOGDIR/t06"; : > "$L.trace"
cfg="$(mktemp -d "$CC_HOME/cfg-ttl.XXXXXX")"; cp -r "$CC_CFG"/. "$cfg"/
python3 -I - "$cfg/settings.json" <<'PY'
import json,sys
p=sys.argv[1]
try:c=json.load(open(p))
except:c={}
c["idleCompaction"]=False
json.dump(c,open(p,"w"),indent=2)
PY
SEED="$(yes 'padding token stream for cache measurement. ' | head -300 | tr -d '\n')"
sid="$(python3 -I -c 'import uuid;print(uuid.uuid4())')"
CLAUDE_CONFIG_DIR="$cfg" claude -p --output-format json --verbose --session-id "$sid" \
  --permission-mode bypassPermissions --model sonnet -- "Reference: $SEED . Reply: SEEDED" </dev/null >"$L-seed.json" 2>&1
# seed-success guard
if ! grep -q '"is_error":false' "$L-seed.json" && ! grep -q 'SEEDED' "$L-seed.json"; then
  emit t06-cache-ttl SKIP "prompt-cache TTL (resample)" "seed turn failed; aborted run (no TTL data). head: $(head -c 160 "$L-seed.json" | tr -d '\n')"
  rm -rf "$cfg"; exit 0
fi
resume_at(){ local tag="$1"
  CLAUDE_CONFIG_DIR="$cfg" claude -p --output-format json --verbose --resume "$sid" \
    --permission-mode bypassPermissions --model sonnet -- "Reply: R$tag" </dev/null >"$L-$tag.json" 2>&1
  local cr inp ie
  cr="$(grep -oE '"cache_read_input_tokens":[0-9]+' "$L-$tag.json" | head -1 | grep -oE '[0-9]+')"
  inp="$(grep -oE '"input_tokens":[0-9]+' "$L-$tag.json" | head -1 | grep -oE '[0-9]+')"
  ie="$(grep -oE '"is_error":(true|false)' "$L-$tag.json" | head -1)"
  echo "gap=${tag}min cache_read=${cr:-?} input=${inp:-?} ${ie}" | tee -a "$L.trace"
}
GAPS="${GAPS_OVERRIDE:-5 20 40 55 70 85}"   # must cross the ~1h (ephemeral_1h) tier to find TTL expiry
prev=0
for g in $GAPS; do
  nap $(( (g-prev)*60 )) "t06 to ${g}min"; prev=$g
  resume_at "$g"
done
emit t06-cache-ttl UNKNOWN "prompt-cache TTL — clean 1st pass showed warm through 21min (ephemeral_1h tier)" \
  "cache_read by idle gap (is_error shown; a TRUE TTL drop = cache_read~0 on an is_error:false turn): $(tr '\n' ' ' <"$L.trace") ver=$CC_VERSION"
rm -rf "$cfg"
