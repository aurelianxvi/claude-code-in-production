#!/usr/bin/env bash
# Overnight battery driver — runs INSIDE the test VM. Cursor-resumable, limit-aware.
# A host-side watchdog keeps the VM + this driver alive; if it dies mid-run it resumes at the cursor.
source "$(dirname "$0")/lib.sh"
TDIR="$(cd "$(dirname "$0")/tests" && pwd)"
CURSOR="$CC_HOME/.cursor"
STOP="$CC_HOME/.stop"
HB="$LOGDIR/heartbeat.log"

# fast tests first (early results), then the long overnight ones
QUEUE="t00-smoke t01-config-silent-drop t02-hook-events-p t03-stream-json-in t04-managed-settings t07-token-rotation t05-idle-compaction t06-cache-ttl"

log(){ echo "$(date -u +%FT%TZ) driver: $*" | tee -a "$HB"; }
log "START pass; version=$CC_VERSION queue=[$QUEUE]"

idx=0; [ -f "$CURSOR" ] && idx="$(cat "$CURSOR")"
arr=($QUEUE); n=${#arr[@]}
while [ "$idx" -lt "$n" ]; do
  [ -f "$STOP" ] && { log "STOP file present; exiting"; exit 0; }
  # limit-aware: if a prior test hit a usage limit, back off before continuing
  if [ -f "$CC_HOME/.limit_backoff" ]; then
    log "limit backoff active; sleeping 900s then clearing"
    sleep 900; rm -f "$CC_HOME/.limit_backoff"
  fi
  t="${arr[$idx]}"
  log "RUN $t ($((idx+1))/$n)"
  bash "$TDIR/$t.sh" >>"$LOGDIR/$t.run" 2>&1 || log "$t exited non-zero (recorded anyway)"
  idx=$((idx+1)); echo "$idx" > "$CURSOR"
  log "DONE $t"
done
log "FULL PASS COMPLETE"

# Overnight resample loop: repeat the statistical tests to gather more samples until morning / STOP.
RESAMPLE="t06-cache-ttl t05-idle-compaction"   # long-wait tests: re-run overnight to pin the ~1h TTL + catch idle compaction
pass=1
while [ ! -f "$STOP" ]; do
  log "RESAMPLE pass $pass: $RESAMPLE"
  for t in $RESAMPLE; do
    [ -f "$STOP" ] && break
    [ -f "$CC_HOME/.limit_backoff" ] && { sleep 900; rm -f "$CC_HOME/.limit_backoff"; }
    bash "$TDIR/$t.sh" >>"$LOGDIR/$t.run" 2>&1 || true
  done
  pass=$((pass+1))
  sleep 300
done
log "driver exiting (STOP)"
