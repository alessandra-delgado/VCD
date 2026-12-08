#!/usr/bin/env bash
set -euo pipefail

MODE="${BENCH_MODE:-azure}"
LABEL="${1:-local}"
IPERF_HOST="${2:-}"

if [ "${MODE}" = "iperf" ]; then
  : "${IPERF_HOST:?IPERF_SERVER not set}"
  mkdir -p /bench/results
  echo "Running local iperf3 client (label=${LABEL}) against ${IPERF_HOST}..."
  iperf3 -c "${IPERF_HOST}" | tee "/bench/results/iperf_${LABEL}.txt"
  exit 0
fi

if [ "${MODE}" = "local" ] || [ "${MODE}" = "full" ]; then
  mkdir -p /bench/results "${TESTDIR:-/bench/bench_data}"
  echo "Running full bench.sh suite (label=${LABEL}, server=${IPERF_HOST:-none}, tests=${TESTS:-default})..."
  exec ./bench.sh "${LABEL}" ${IPERF_HOST:+"${IPERF_HOST}"}
fi

# --- Azure Container Instances (ACI) mode: Tailscale + iperf3 server ---
mkdir -p /var/run/tailscale /var/lib/tailscale
tailscaled --tun=userspace-networking --state=/var/lib/tailscale/tailscaled.state >/tmp/tailscaled.log 2>&1 &
sleep 2
tailscale up --authkey="$TS_AUTHKEY" --hostname="aci-bench"
echo "=== ACI_TAILSCALE_IP: $(tailscale ip -4) ==="

# Inicia o servidor iperf3 e mantém o contentor vivo enquanto os testes correm
exec iperf3 -s