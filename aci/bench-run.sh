#!/usr/bin/env bash
# Runs inside the "bench" container on ACI: the scenarios in $SCENARIOS (load, app, solo), always in that order.
# The other containers of the group stop for good when the matching file shows up in /ctl.
set -u -o pipefail
cd /bench
BAD=""
log() { echo "[$(date -u '+%F %T')] $*" | tee -a "results/${PREFIX}_run.log"; }
# CPU in use on all the vCPUs of the group while the benchmark is NOT running: shows what the others are doing
background_cpu() {
  local a b; a=$(awk '/^cpu /{print $5+$6, $2+$3+$4+$5+$6+$7+$8+$9}' /proc/stat); sleep 30
  b=$(awk '/^cpu /{print $5+$6, $2+$3+$4+$5+$6+$7+$8+$9}' /proc/stat)
  echo "$a $b" | awk '{printf "%.1f%%", 100*(1-($3-$1)/($4-$2))}'
}
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
scenario() {   # name description
  local label="$PREFIX-$1" out="results/${PREFIX}-$1_console.txt"
  log "=== $label: start, background CPU $(background_cpu)"
  NOTES="$NOTES; $2" taskset -c 0-3 ./bench.sh "$label" "$IPERF_SERVER" > "$out" 2>&1
  local rc=$?
  grep -q 'sections with problems' "$out" && rc=1
  [ $rc -eq 0 ] || BAD="$BAD $label"
  log "=== $label: end (rc=$rc), background CPU $(background_cpu)"
}
trap 'touch /ctl/stop-load /ctl/stop-app' EXIT

want() { [[ " ${SCENARIOS:-load app solo} " == *" $1 "* ]]; }
if want load || want app; then      # solo alone: app and db are created already stopped, nothing to wait for
  for _ in $(seq 100); do port_open 8080 && break; sleep 3; done
  port_open 8080 || { log "ALL DONE, FAILED: the app never started"; exit 1; }
fi

if want load; then
  touch /ctl/start-load; sleep 60
  scenario load "app+db running, load.sh active"
fi

touch /ctl/stop-load
want load && sleep 120               # /stressing threads outlive load.sh by up to 60 s
if want app; then
  port_open 8080 || { log "app is not running"; BAD="$BAD app-died"; }
  scenario app "app+db running, no load"
fi

touch /ctl/stop-app
if want solo; then
  sleep 60
  port_open 8080 && { log "app is still up in the solo scenario"; BAD="$BAD app-still-up"; }
  scenario solo "benchmark container alone, app+db stopped"
fi

if [ -n "$BAD" ]; then log "ALL DONE, WITH PROBLEMS IN:$BAD"; else log "ALL DONE, OK"; fi
