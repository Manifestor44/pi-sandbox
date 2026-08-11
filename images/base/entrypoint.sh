#!/bin/bash
# entrypoint.sh - Initialize sandbox environment and execute runtime shell
set -e

# 1. Initialize firewall rules if not already applied
# Check if the OUTPUT policy is already set to DROP (configured by init-firewall.sh)
if iptables -S OUTPUT 2>/dev/null | grep -q "^-P OUTPUT DROP"; then
	echo "[Firewall] Packet filtering rules already active."
else
	echo "[Firewall] Applying internal container firewall policies..."
	# Execute with sudo as permitted by /etc/sudoers.d/firewall
	if ! sudo /usr/local/bin/init-firewall.sh; then
		echo "=================================================================" >&2
		echo "FATAL: Firewall initialization failed." >&2
		echo "The agent container will stop rather than run without egress controls." >&2
		echo "Check the errors above and the host's rootless Podman capabilities." >&2
		echo "=================================================================" >&2
		exit 1
	fi
fi

# 2. Install mitmproxy CA certificate if available
# This allows tools inside the sandbox to validate TLS traffic routed through the proxy sidecar
MITMPROXY_CA="/etc/mitmproxy/ca.crt"
if [ -f "$MITMPROXY_CA" ]; then
	INSTALLED_CA="/usr/local/share/ca-certificates/mitmproxy-ca.crt"
	# Only trigger installation if the certificate is missing or changed
	if [ ! -f "$INSTALLED_CA" ] || ! cmp -s "$MITMPROXY_CA" "$INSTALLED_CA"; then
		echo "[Proxy] Installing updated mitmproxy CA certificate..."
		sudo /usr/local/bin/install-proxy-ca.sh
	fi
fi

# 3. Configure persistent proxy routing for apt-get
# Required because 'sudo' env_reset strips runtime environment variables like HTTP_PROXY
if [ -n "$HTTP_PROXY" ]; then
	APT_PROXY_CONF="/etc/apt/apt.conf.d/99proxy"
	if [ ! -f "$APT_PROXY_CONF" ]; then
		echo "[Proxy] Persisting proxy architecture for package manager..."
		sudo /usr/local/bin/configure-apt-proxy.sh "${HTTPS_PROXY:-$HTTP_PROXY}"
	fi
fi

# 4. Auto-link user dotfiles if mounted to the designated path
if [ -x /usr/local/bin/link-dotfiles.sh ]; then
	echo "[Environment] Linking local user configurations..."
	/usr/local/bin/link-dotfiles.sh
fi

# 5. Inject static, image-baked skills into the agent runtime directory
if [ -x /usr/local/bin/link-skills.sh ]; then
	echo "[Environment] Surfacing available system skills to agent..."
	/usr/local/bin/link-skills.sh
fi

# 6. Execute runtime payload
# Hands over execution to the provided command, falling back to an interactive zsh shell
echo "[Sandbox] Initialization complete. Executing process..."
echo "------------------------------------------------------------------------------"
exec "${@:-zsh}"
