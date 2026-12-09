#!/usr/bin/env bash
# run-scenarios.sh - runs the 3 benchmark scenarios, one after the other, on THIS machine (local Docker).
#
# Usage:
#   ./run-scenarios.sh <prefix> [iperf_server_IP]
#
# Scenarios (results are named <prefix>-<scenario>):
#   <prefix>-load   app + database running, load.sh putting load on the app
#   <prefix>-app    app + database running, no load
#   <prefix>-solo   only the benchmark container (everything else stopped)
#
# Optional variables:
#   SCENARIOS="load app solo"  choose which scenarios to run (e.g. SCENARIOS=solo)
#   NOTES="..."                text saved in the info.txt of each result
#   RUNS, DUR, TESTS, QUICK... handed to bench.sh (QUICK=1 = short trial run)
set -u -o pipefail             # error on undefined variables; a pipe fails if any command in it fails
cd "$(dirname "$0")"           # always work from the project folder

# ---------- settings ----------
PREFIX="${1:?usage: $0 <label_prefix> [iperf_server_IP]}"   # 1st argument is required
SERVER="${2:-}"                                            # 2nd argument (iperf3 IP) is optional
SCENARIOS="${SCENARIOS:-load app solo}"                    # all 3 by default
BASE_NOTES="${NOTES:-}"
URL="${URL:-http://localhost:8080}"                        # address of the app
export IPERF_SERVER="${SERVER:-none}"      # docker-compose.yml refuses to start without it
LOAD_PID=""; STATS_PID=""; BAD=""          # background processes, and the scenarios that failed

# ---------- helper functions ----------
# print a message with the time (UTC)
log() { echo "[$(date -u '+%F %T')] $*"; }
# stop load.sh and every process it started (hence the "-" before the PID: the whole process group)
stop_load() { [ -n "$LOAD_PID" ] && kill -TERM -- "-$LOAD_PID" 2>/dev/null; LOAD_PID=""; }
# stop the docker stats collection
stop_stats() { [ -n "$STATS_PID" ] && kill "$STATS_PID" 2>/dev/null; STATS_PID=""; }
# on exit (normal or Ctrl+C), do not leave background processes running
trap 'stop_load; stop_stats' EXIT
trap 'exit 130' INT TERM

# start the database and the app, and wait until the app answers (max 60 x 3 s = 3 min)
start_app() {
  docker compose up -d db app || return 1
  for _ in $(seq 60); do
    curl -fs -o /dev/null "$URL/login" && return 0
    sleep 3
  done
  log "app did not answer on $URL"; return 1
}

# hand the bench.sh variables that are set (RUNS, DUR, ...) to the benchmark container
bench_args=()
for v in RUNS DUR TESTS QUICK FIO_SIZE IOZ_SIZE MIN_FREE_GB UB_ITER FORCE; do
  [ -n "${!v:-}" ] && bench_args+=(-e "$v=${!v}")
done

# ---------- preparation ----------
mkdir -p results
docker compose --profile bench build || exit 1   # build the images (app and bench) before starting

# optional (DRAIN_MIN > 0): write to disk for a few minutes and throw the result away.
# Spends the "burst credits" of cloud disks, so that the first scenario is not faster than the others.
if [ "${DRAIN_MIN:-0}" -gt 0 ]; then
  log "spending disk burst credits for $DRAIN_MIN min (discarded)"
  docker compose run --rm -T --entrypoint fio bench --name=drain --filename=/bench/bench_data/drain.dat \
    --size=8G --rw=write --bs=1M --iodepth=8 --ioengine=libaio --direct=1 --time_based \
    --runtime=$((DRAIN_MIN * 60)) --unlink=1 > results/drain.txt 2>&1 || log "drain failed (see results/drain.txt)"
fi

# ---------- the scenarios, one at a time ----------
for s in $SCENARIOS; do
  label="$PREFIX-$s"                     # name of the result, e.g. docker-load
  log "=== $label: preparing"
  # always start clean: stop every container (the /stressing threads
  # can keep running for up to 60 s after load.sh stops)
  docker compose --profile bench down --remove-orphans

  # start what each scenario needs
  case "$s" in
    load) note="app+db running, load.sh active"
          start_app || { BAD="$BAD $label"; continue; }        # if the app does not start, skip this scenario
          setsid ./load.sh > /dev/null 2>&1 & LOAD_PID=$! ;;   # load in the background (own process group, so it can be stopped as a whole)
    app)  note="app+db running, no load"
          start_app || { BAD="$BAD $label"; continue; } ;;
    solo) note="benchmark container alone" ;;                  # start nothing: benchmarks only
    *)    log "unknown scenario $s"; BAD="$BAD $label"; continue ;;
  esac
  sleep 60      # give Java / MySQL (or the load) 1 minute to settle

  # evidence of what was running: CPU and memory of each container, once a minute
  stats="results/${label}_docker-stats.csv"
  echo "time_utc,container,cpu,mem" > "$stats"
  ( while true; do
      docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' | sed "s/^/$(date -u +%FT%TZ),/" >> "$stats"
      sleep 60
    done ) & STATS_PID=$!

  # run the benchmarks (bench.sh inside the "bench" container); what shows on screen
  # is also saved in results/<label>_console.txt
  log "=== $label: running"
  docker compose run --rm -T -e BENCH_MODE=full -e NOTES="$BASE_NOTES; $note" \
    ${bench_args[@]+"${bench_args[@]}"} bench "$label" ${SERVER:+"$SERVER"} 2>&1 | tee "results/${label}_console.txt"
  rc=$?                                  # 0 = everything went well

  # in the load scenario, check that the load was active until the end
  [ "$s" = load ] && ! kill -0 "$LOAD_PID" 2>/dev/null && { log "load.sh died during the test"; rc=1; }
  stop_load; stop_stats
  # bench.sh prints "sections with problems" if any test failed
  grep -q 'sections with problems' "results/${label}_console.txt" && rc=1
  [ "$rc" -eq 0 ] || BAD="$BAD $label"
  log "=== $label: finished (rc=$rc)"
done

# ---------- end ----------
docker compose --profile bench down --remove-orphans     # stop everything
if [ -n "$BAD" ]; then log "ALL DONE, WITH PROBLEMS IN:$BAD"; exit 1; fi
log "ALL DONE, OK"
