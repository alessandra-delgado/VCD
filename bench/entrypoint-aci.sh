#!/usr/bin/env bash
set -e

mkdir -p /var/run/tailscale /var/lib/tailscale
tailscaled --tun=userspace-networking --state=/var/lib/tailscale/tailscaled.state >/tmp/tailscaled.log 2>&1 &
sleep 2
tailscale up --authkey="$TS_AUTHKEY" --hostname="aci-bench"
echo "=== ACI_TAILSCALE_IP: $(tailscale ip -4) ==="

# Inicia o servidor iperf3 e mantém o contentor vivo enquanto os testes correm
exec iperf3 -s
