#!/bin/bash
set -euo pipefail

# Attach to the pi-agent container
podman exec -it -u dev -w /workspace agent-sandbox_agent_1 zsh "$@"
