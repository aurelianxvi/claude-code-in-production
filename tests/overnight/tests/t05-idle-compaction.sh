#!/usr/bin/env bash
# t05 (OVERNIGHT, long waits): does idleCompaction cut the cost of a COLD resume?
# Build a sizable resumable session, resume warm (cache hit), then let it go idle long enough that the
# prompt cache expires; resume again and compare usage with idleCompaction default(on) vs idleCompaction:false.
# Also check continuity (recall a secret) and scan the transcript for a background/idle compact_boundary.
source "$(dirname "$0")/../lib.sh"
IDLE_WAIT="${IDLE_WAIT:-4200}"   # 70 min: cache TTL is the ~1h tier (t06), so must exceed it for the cache to go
                                 # cold and idle compaction to fire. 25min was too short (cache still warm -> no compaction).
SEED="$(head -c 6000 /usr/share/dict/words 2>/dev/null | tr '\n' ' ')"; [ -z "$SEED" ] && SEED="$(yes 'context padding line. ' | head -400 | tr -d '\n')"

run_variant(){  # $1 = label, $2 = idleCompaction setting (true/false)
  local label="$1" idle="$2"
  local cfg; cfg="$(mktemp -d "$CC_HOME/cfg-$label.XXXXXX")"; cp -r "$CC_CFG"/. "$cfg"/
  python3 -I - "$cfg/settings.json" "$idle" <<'PY'
import json,sys
p,idle=sys.argv[1],sys.argv[2]=='true'
try:c=json.load(open(p))
except:c={}
c["idleCompaction"]=idle
json.dump(c,open(p,"w"),indent=2)
PY
  local sid; sid="$(python3 -I -c 'import uuid;print(uuid.uuid4())')"
  local L="$LOGDIR/t05-$label"
  # seed turn (big context + a secret)
  CLAUDE_CONFIG_DIR="$cfg" claude -p --output-format stream-json --verbose --session-id "$sid" \
    --permission-mode bypassPermissions --model sonnet \
    -- "Here is reference text: $SEED . Remember the secret word GECKO42. Reply: SEEDED" </dev/null >"$L-seed.json" 2>&1
  # seed-success guard: don't waste the 70-min nap on a dead session
  if ! grep -q 'SEEDED' "$L-seed.json" && ! grep -q '"subtype":"success"' "$L-seed.json"; then
    echo "VARIANT $label(idleCompaction=$idle): SEED FAILED, skipped. head: $(head -c 140 "$L-seed.json" | tr -d '\n')"
    rm -rf "$cfg"; return
  fi
  # warm resume (immediate)
  CLAUDE_CONFIG_DIR="$cfg" claude -p --output-format stream-json --verbose --resume "$sid" \
    --permission-mode bypassPermissions --model sonnet -- "Reply: WARM" >"$L-warm.json" 2>&1
  local warm; warm="$(grep -oE '"cache_read_input_tokens":[0-9]+|"input_tokens":[0-9]+' "$L-warm.json" | tr '\n' ' ')"
  # go idle so cache expires (+ idle compaction may run)
  nap "$IDLE_WAIT" "t05-$label cold-wait"
  # cold resume
  CLAUDE_CONFIG_DIR="$cfg" claude -p --output-format stream-json --verbose --resume "$sid" \
    --permission-mode bypassPermissions --model sonnet -- "What is the secret word? Reply only the word." >"$L-cold.json" 2>&1
  local cold; cold="$(grep -oE '"cache_read_input_tokens":[0-9]+|"input_tokens":[0-9]+|"cache_creation_input_tokens":[0-9]+' "$L-cold.json" | tr '\n' ' ')"
  local recall; recall="$(python3 -I - "$L-cold.json" <<'PY'
import json,sys
r=""
for ln in open(sys.argv[1],encoding='utf-8',errors='replace'):
    try:o=json.loads(ln)
    except:continue
    if o.get("type")=="result": r=o.get("result","") or ""
print(r[:60])
PY
)"
  # did a background/idle compaction land in the transcript?
  local tx; tx="$(ls -t "$cfg"/projects/*/"$sid".jsonl 2>/dev/null | head -1)"
  local compacted="no"; [ -n "$tx" ] && grep -q 'compact_boundary' "$tx" 2>/dev/null && compacted="yes"
  echo "VARIANT $label(idleCompaction=$idle): warm[$warm] cold[$cold] recall='$recall' compact_boundary=$compacted"
  rm -rf "$cfg"
}

ON="$(run_variant on true)"
OFF="$(run_variant off false)"
emit t05-idle-compaction UNKNOWN "idleCompaction(default on) should make a COLD resume cheaper via a held summary" \
  "$ON || $OFF || (compare cold input_tokens on vs off; lower on-side input w/ compact_boundary=yes => idle compaction working) ver=$CC_VERSION idle_wait=${IDLE_WAIT}s"
