#!/usr/bin/env bash
# load.sh - background load on the app during benchmarks. Ctrl+C stops everything.
set -u

URL=${URL:-http://localhost:8080}
SECS=${SECS:-60}
THREADS=${THREADS:-4}
CLIENTS=${CLIENTS:-8}
LOGIN_SLEEP=${LOGIN_SLEEP:-0}

JARS_FILE=$(mktemp)

cleanup() {
  trap '' INT TERM EXIT
  if [[ -s "$JARS_FILE" ]]; then
    while IFS= read -r jar; do
      [[ -n "$jar" ]] && rm -f "$jar"
    done < "$JARS_FILE"
  fi
  rm -f "$JARS_FILE"
  kill 0 2>/dev/null || true
}

trap cleanup EXIT INT TERM

# CPU: re-trigger /stressing so it never runs out (no login needed)
(
  while true; do
    curl -s -o /dev/null -X POST "$URL/stressing" -d "seconds=$SECS&threads=$THREADS"
    sleep "$SECS"
  done
) &

# Web + DB: each client logs in over and over (2 MySQL queries per request)
for i in $(seq "$CLIENTS"); do
  jar=$(mktemp)
  printf '%s\n' "$jar" >> "$JARS_FILE"
  (
    while true; do
      curl -s -o /dev/null -c "$jar" -b "$jar" -X POST "$URL/login" \
           -d "username=admin&password=vcd2026!"
      if [[ "$LOGIN_SLEEP" != "0" ]]; then
        sleep "$LOGIN_SLEEP"
      fi
    done
  ) &
done

wait