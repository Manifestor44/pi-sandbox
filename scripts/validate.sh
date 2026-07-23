#!/bin/bash
set -euo pipefail

# Smoke test: verify the stack is healthy
echo "=== Checking proxy health ==="
podman exec pi-sandbox-build_proxy_1 nc -z localhost 8080 && echo "  proxy: OK" || echo "  proxy: FAIL"

echo "=== Checking pi-agent ==="
podman exec pi-sandbox-build_agent_1 which pi >/dev/null && echo "  pi: OK" || echo "  pi: FAIL"

echo "=== Checking firewall ==="
podman exec pi-sandbox-build_agent_1 iptables -S OUTPUT | grep -q "^-P OUTPUT DROP" && echo "  firewall: OK" || echo "  firewall: FAIL"

echo "=== Checking proxy CA ==="
podman exec pi-sandbox-build_agent_1 ls /etc/ssl/certs/mitmproxy-ca.pem >/dev/null 2>&1 && echo "  CA: OK" || echo "  CA: FAIL"

echo "=== Done ==="
