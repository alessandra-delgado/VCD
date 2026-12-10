#!/usr/bin/env bash
# Runs inside the db, app and load containers on ACI: sidecar.sh <db|app|load>
# Waits for what it depends on, starts the service, and ends the container when /ctl/stop-* appears.
MAX=$((16 * 3600))     # never outlive this, even if the bench container crashes
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
# in the solo test the app, db and load containers exist but never start their service
if [ "${SCENARIOS:-}" = solo ]; then echo "$1 not started: solo test"; exit 0; fi
case "$1" in
  db)   stop=/ctl/stop-app;  docker-entrypoint.sh mysqld & ;;      # no setsid in the mysql image
  app)  stop=/ctl/stop-app;  until port_open 3306; do sleep 2; done
        setsid java -XX:MaxRAMPercentage=75 -jar /app/app.jar & ;;
  load) stop=/ctl/stop-load; until [ -e /ctl/start-load ] || [ -e "$stop" ]; do sleep 2; done
        [ -e "$stop" ] && { echo "load not used in this test"; exit 0; }
        curl -s -o /dev/null -w 'login: HTTP %{http_code} -> %{redirect_url}\n' \
          -X POST http://localhost:8080/login -d 'username=admin&password=vcd2026!'
        setsid bash /scripts/load.sh & ;;
esac
pid=$!
while [ ! -e "$stop" ] && [ $SECONDS -lt $MAX ]; do
  kill -0 $pid 2>/dev/null || { echo "$1 ended unexpectedly"; exit 1; }
  sleep 5
done
kill -TERM -- -$pid 2>/dev/null || kill -TERM $pid; wait $pid
echo "$1 stopped"; exit 0
