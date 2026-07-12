#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

cd "$REPO_ROOT"

# Layered compose: base + pi + user overrides
podman-compose \
	-f compose/base.yml \
	-f compose/agent.pi.yml \
	-f compose/user.agent.pi.override.yml \
	-f compose/user.override.yml \
	up -d

echo "Stack is up. Run ./scripts/shell.sh to attach."
