#!/usr/bin/env bash
# fabric-init.sh — Idempotent Fabric CLI initialization
# Runs once per container start (guarded by /tmp flag file)
# Creates ~/.config/fabric/.env with dummy API keys (real keys injected by proxy)
# Downloads default patterns on first run

set -euo pipefail

FABRIC_CONFIG_DIR="${HOME}/.config/fabric"
FABRIC_PATTERNS_DIR="${FABRIC_CONFIG_DIR}/patterns"
FABRIC_ENV_FILE="${FABRIC_CONFIG_DIR}/.env"
FABRIC_INIT_FLAG="/tmp/.fabric-initialized"

# Skip if already initialized this container session
if [ -f "$FABRIC_INIT_FLAG" ]; then
	return 0 2>/dev/null || exit 0
fi

# Create config directory
mkdir -p "$FABRIC_CONFIG_DIR"

# Create .env with dummy API keys if missing
# Real keys are injected by the proxy sidecar via on_existing_header: replace
# Fabric sends: Authorization: Bearer dummy-proxy-injected
# Proxy replaces with: Authorization: Bearer <real-key-from-secrets>
if [ ! -f "$FABRIC_ENV_FILE" ]; then
	echo "[fabric-init] Creating default .env with proxy-injected dummy keys..."
	cat >"$FABRIC_ENV_FILE" <<'FABRIC_ENV'
# Fabric configuration — API keys are dummy values
# Real keys are injected by the proxy sidecar at request time
# Do NOT put real API keys here — they would be visible inside the container

# API keys (dummy — proxy replaces these with real values)
OPENROUTER_API_KEY=dummy-proxy-injected
OPENAI_API_KEY=dummy-proxy-injected

# Model configuration (all via OpenRouter)
DEFAULT_MODEL=deepseek/deepseek-v4-flash
FABRIC_MODEL_EXPLAIN_CODE=deepseek/deepseek-v4-pro
FABRIC_MODEL_ANALYZE_CODE=minimax/minimax-m3
FABRIC_ENV
	chmod 600 "$FABRIC_ENV_FILE"
fi

# Download default patterns if patterns directory is empty
if [ ! -d "$FABRIC_PATTERNS_DIR" ] || [ -z "$(ls -A "$FABRIC_PATTERNS_DIR" 2>/dev/null)" ]; then
	echo "[fabric-init] Downloading default Fabric patterns..."
	mkdir -p "$FABRIC_PATTERNS_DIR"
	# fabric --updatepatterns pulls from GitHub (github.com, raw.githubusercontent.com)
	# These must be in the proxy allowlist
	fabric --updatepatterns 2>/dev/null ||
		echo "[fabric-init] Warning: could not download patterns (check proxy allowlist for github.com)"
fi

touch "$FABRIC_INIT_FLAG"
echo "[fabric-init] Fabric ready. Run 'fabric --version' to verify."
