#!/bin/bash
set -euo pipefail

echo "=== Current images ==="
podman images

echo ""
echo "=== Removing untagged images ==="
podman image prune -f

echo ""
echo "=== Removing old :latest from previous builds ==="
podman image rm -f \
	localhost/pi-agent:latest \
	localhost/pi-proxy:latest \
	localhost/pi-base-agent:latest \
	localhost/agent-sandbox-pi:local \
	ghcr.io/mattolson/agent-sandbox-pi:latest \
	ghcr.io/mattolson/agent-sandbox-proxy:latest \
	2>/dev/null || true

echo ""
echo "=== Removing stale project volumes ==="
podman volume rm -f \
	pi-sandbox_proxy-agentbox-run \
	pi-sandbox_pi-state \
	pi-sandbox_pi-history \
	2>/dev/null || true

echo ""
echo "=== Remaining images ==="
podman images

echo ""
echo "=== Remaining volumes ==="
podman volume ls
