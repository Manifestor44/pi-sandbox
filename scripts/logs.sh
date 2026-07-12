#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

cd "$REPO_ROOT"

SERVICE="${1:-}"

if [ -n "$SERVICE" ]; then
	podman-compose \
		-f compose/base.yml \
		-f compose/agent.pi.yml \
		-f compose/user.agent.pi.override.yml \
		-f compose/user.override.yml \
		logs -f "$SERVICE"
else
	podman-compose \
		-f compose/base.yml \
		-f compose/agent.pi.yml \
		-f compose/user.agent.pi.override.yml \
		-f compose/user.override.yml \
		logs -f
fi
