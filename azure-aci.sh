#!/usr/bin/env bash
# azure-aci.sh - the 3 benchmark scenarios on Azure Container Instances.
#
#   ./azure-aci.sh run load|app|solo   create the containers and run ONE test (COSTS MONEY); QUICK=1 = short trial
#        load: app + db + load.sh    app: app + db, no load    solo: app + db created but stopped
#   ./azure-aci.sh run all  the 3 tests in sequence
#   ./azure-aci.sh status   progress
#   ./azure-aci.sh fetch    copy the results to ./results
#   ./azure-aci.sh down     delete everything on Azure (fetch first!)
#
# Group vcd-bench (5 vCPU, 12.5 GB): bench (4) + app + db + load. Group vcd-iperf (1 vCPU): iperf3 server.
# Both are in a private network because ACI public IPs cannot have port 5201 in TCP and UDP.
set -euo pipefail
cd "$(dirname "$0")"
export RG="${RG:-rg-vcd-aci-bench}" LOC="${LOC:-spaincentral}" PREFIX="${PREFIX:-aci}"
export BENCH_IMAGE="${BENCH_IMAGE:-matilde05/vcd-bench:latest}" APP_IMAGE="${APP_IMAGE:-matilde05/vcd-app:latest}"

account() { az storage account list -g "$RG" --query '[0].name' -o tsv; }
key() { az storage account keys list -g "$RG" -n "$1" --query '[0].value' -o tsv; }

case "${1:-}" in
run)
  case "${2:-}" in
    load|app|solo) export SCENARIOS="$2" ;;
    all) export SCENARIOS="load app solo" ;;
    *) echo "which test? $0 run load|app|solo|all"; exit 1 ;;
  esac
  state=$(az container show -g "$RG" -n vcd-bench --query "containers[?name=='bench'].instanceView.currentState.state | [0]" -o tsv 2>/dev/null || true)
  [ "$state" != Running ] || { echo "already running: ./azure-aci.sh status"; exit 1; }
  az group create -n "$RG" -l "$LOC" -o none
  if ! az network vnet show -g "$RG" -n vcd-vnet -o none 2>/dev/null; then
    az network vnet create -g "$RG" -n vcd-vnet --address-prefix 10.20.0.0/16 --subnet-name aci --subnet-prefix 10.20.0.0/24 -o none
    az network vnet subnet update -g "$RG" --vnet-name vcd-vnet -n aci \
      --delegations Microsoft.ContainerInstance/containerGroups --service-endpoints Microsoft.Storage -o none
  fi
  SA=$(account)
  if [ -z "$SA" ]; then
    SA="vcdbench$(openssl rand -hex 4)"
    az storage account create -g "$RG" -n "$SA" -l "$LOC" --sku Standard_LRS --min-tls-version TLS1_2 --allow-blob-public-access false -o none
    az storage share-rm create -g "$RG" --storage-account "$SA" -n results --quota 10 -o none
  fi
  SA_KEY=$(key "$SA"); SUBNET=$(az network vnet subnet show -g "$RG" --vnet-name vcd-vnet -n aci --query id -o tsv)
  export SA SA_KEY SUBNET
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT      # holds the storage key: private and deleted at the end
  az container delete -g "$RG" -n vcd-bench --yes -o none 2>/dev/null || true
  az container delete -g "$RG" -n vcd-iperf --yes -o none 2>/dev/null || true
  python3 aci/groups.py iperf > "$tmp/iperf.yml"
  az container create -g "$RG" -f "$tmp/iperf.yml" -o none
  IPERF_SERVER=$(az container show -g "$RG" -n vcd-iperf --query ipAddress.ip -o tsv); export IPERF_SERVER
  python3 aci/groups.py bench > "$tmp/bench.yml"
  az container create -g "$RG" -f "$tmp/bench.yml" -o none
  echo "Started test: $SCENARIOS (iperf3 server $IPERF_SERVER). The computer can be turned off. Progress: $0 status"
  ;;
status)
  az container show -g "$RG" -n vcd-bench --query 'containers[].{container:name,state:instanceView.currentState.state,exit:instanceView.currentState.exitCode}' -o table
  logs=$(az container logs -g "$RG" -n vcd-bench --container-name bench); echo "$logs"
  last=$(grep '===' <<< "$logs" | tail -1 || true)
  if [[ "$last" =~ ^\[(.*)\]\ ===\ (.*):\ start ]]; then      # a test is under way: show how far it is
    began="${BASH_REMATCH[1]}"; label="${BASH_REMATCH[2]}"; SA=$(account); tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    AZURE_STORAGE_KEY=$(key "$SA") az storage file download --account-name "$SA" -s results -p "${label}_console.txt" \
      --dest "$tmp/c.txt" --no-progress -o none
    mins=$(( ($(date -u +%s) - $(date -u -d "$began" +%s)) / 60 ))
    echo "--- $label: running for $((mins / 60))h$(printf %02d $((mins % 60)))"
    grep '>> Repetition' "$tmp/c.txt" | tail -1 || echo ">> still preparing"
    echo "now: $(grep -v '^ *$' "$tmp/c.txt" | tail -1)"
    grep '   !' "$tmp/c.txt" || true
  fi
  ;;
fetch)
  SA=$(account); mkdir -p results
  AZURE_STORAGE_KEY=$(key "$SA") az storage file download-batch --account-name "$SA" -s results -d results --no-progress -o none
  ls -d results/*
  ;;
down) az group delete -n "$RG" ;;
*)    sed -n '2,12p' "$0"; exit 1 ;;
esac
