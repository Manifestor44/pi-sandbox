#!/bin/bash
set -euo pipefail

# Build all pi-sandbox images locally with Podman
#
# Usage: ./scripts/build.sh [base|proxy|pi|all] [podman build options...]
#
# Environment:
#   PI_VERSION       Pi version (default: latest)
#   STACKS           Comma-separated stacks (e.g. "python,node")
#   TAG              Image tag (default: local)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

: "${PI_VERSION:=latest}"
: "${STACKS:=}"
: "${TAG:=local}"

TARGET="${1:-all}"
[ "$#" -gt 0 ] && shift

# Image names — must match what compose files reference
BASE_IMAGE="agent-sandbox-base:${TAG}"
PROXY_IMAGE="pi-proxy:${TAG}" # was: localhost/pi-proxy:${TAG}
AGENT_IMAGE="pi-agent:${TAG}" # was: localhost/pi-agent:${TAG}

build_base() {
	echo "Building $BASE_IMAGE..."
	[ -n "$STACKS" ] && echo "  STACKS=$STACKS"
	podman build \
		--build-arg STACKS="$STACKS" \
		"$@" \
		-t "$BASE_IMAGE" \
		"$REPO_ROOT/images/base"
}

build_proxy() {
	echo "Building $PROXY_IMAGE..."
	podman build \
		"$@" \
		-t "$PROXY_IMAGE" \
		"$REPO_ROOT/images/proxy"
}

build_pi() {
	echo "Building $AGENT_IMAGE..."
	podman build \
		--build-arg BASE_IMAGE="$BASE_IMAGE" \
		--build-arg PI_VERSION="$PI_VERSION" \
		"$@" \
		-t "$AGENT_IMAGE" \
		"$REPO_ROOT/images/agents/pi"
}

case "$TARGET" in
base)
	build_base "$@"
	;;
proxy)
	build_base "$@"
	build_proxy "$@"
	;;
pi)
	build_base "$@"
	build_proxy "$@"
	build_pi "$@"
	;;
all)
	build_base "$@"
	build_proxy "$@"
	build_pi "$@"
	;;
*)
	echo "Usage: $0 [base|proxy|pi|all] [podman build options...]"
	exit 1
	;;
esac

echo "Done."
