#!/bin/bash
# install-proxy-ca.sh - Rootless-compliant CA certificate installer
set -e

MITMPROXY_CA="/etc/mitmproxy/ca.crt"

if [ ! -f "$MITMPROXY_CA" ]; then
	echo "ERROR: mitmproxy CA certificate not found at $MITMPROXY_CA"
	echo "Check if the proxy container volume mount is correctly aligned in Podman."
	exit 1
fi

# Ensure the certificate is readable before attempting to copy
if [ ! -r "$MITMPROXY_CA" ]; then
	echo "ERROR: Certificate exists but is unreadable due to rootless UID mapping issues."
	exit 1
fi

# OS-agnostic certificate store detection
if [ -x "$(command -v update-ca-certificates)" ]; then
	# Debian / Ubuntu base
	DEST="/usr/local/share/ca-certificates/mitmproxy-ca.crt"
	cp "$MITMPROXY_CA" "$DEST"
	update-ca-certificates --fresh >/dev/null 2>&1
elif [ -x "$(command -v update-ca-trust)" ]; then
	# Arch Linux / RHEL base
	DEST="/etc/ca-certificates/trust-source/anchors/mitmproxy-ca.crt"
	cp "$MITMPROXY_CA" "$DEST"
	update-ca-trust extract
else
	echo "ERROR: No supported CA trust management utility found in this image."
	exit 1
fi

echo "mitmproxy CA certificate installed successfully."
