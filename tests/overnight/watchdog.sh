#!/usr/bin/env bash
# host-side watchdog for the overnight battery. Keeps the test VM up and the in-VM driver running
# (cursor-resumes on crash), pulls results back to the repo, logs heartbeats. Runs in tmux `cc-battery`.
# Stop cleanly: touch the STOP file (local + in-VM) — see below.
set -uo pipefail
VM=testvm   # example Lima VM name
REPO="$(cd "$(dirname "$0")" && pwd)"   # this script's dir; override with REPO=
VMHOME=/home/appuser
VMDIR="$VMHOME/overnight"          # battery copied here in the VM
CC_HOME_VM="$VMHOME/ccbattery"
WLOG="$REPO/results/watchdog.log"
STOP_LOCAL="$REPO/.stop"
POLL="${POLL:-120}"

log(){ echo "$(date -u +%FT%TZ) wd: $*" >> "$WLOG"; }
vm_running(){ limactl list 2>/dev/null | awk -v v="$VM" '$1==v{print $2}' | grep -qi running; }

log "watchdog started (poll=${POLL}s)"
while true; do
  if [ -f "$STOP_LOCAL" ]; then
    log "STOP_LOCAL present -> signaling in-VM stop and exiting"
    limactl shell "$VM" -- bash -lc "touch $CC_HOME_VM/.stop" 2>/dev/null
    exit 0
  fi
  # 1) VM up?
  if ! vm_running; then
    log "VM not running -> starting"
    limactl start "$VM" >/dev/null 2>&1
    sleep 10
  fi
  # 2) driver alive in VM?
  if vm_running; then
    if ! limactl shell "$VM" -- pgrep -f '[r]un-battery' >/dev/null 2>&1; then
      if limactl shell "$VM" -- bash -lc "test -f $CC_HOME_VM/.stop" 2>/dev/null; then
        log "driver stopped by STOP file (done) -> exiting"; exit 0
      fi
      log "driver not running -> (re)launching (resumes at cursor)"
      limactl shell "$VM" -- bash -lc \
        "cd $VMDIR && nohup bash run-battery.sh >> $CC_HOME_VM/logs/driver.out 2>&1 &" 2>>"$WLOG"
    fi
    # 3) pull results back to the repo (best-effort)
    limactl shell "$VM" -- bash -lc "cat $CC_HOME_VM/results/results.jsonl 2>/dev/null" > "$REPO/results/results.jsonl.tmp" 2>/dev/null
    [ -s "$REPO/results/results.jsonl.tmp" ] && mv "$REPO/results/results.jsonl.tmp" "$REPO/results/results.jsonl"
    cnt=$(wc -l < "$REPO/results/results.jsonl" 2>/dev/null | tr -d ' ')
    log "heartbeat: VM up, driver ok, results=$cnt"
  fi
  sleep "$POLL"
done
