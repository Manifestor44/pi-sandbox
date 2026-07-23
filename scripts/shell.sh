#!/bin/bash
set -euo pipefail

# Attach to the pi-agent container
podman exec -it -u dev -w /workspace pi-sandbox-build_agent_1 zsh "$@"
