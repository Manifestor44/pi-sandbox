#!/bin/bash
# init-firewall.sh - Rootless Podman compliant proxy-gatekeeper firewall
set -euo pipefail
IFS=$'\n\t'

echo "Initializing proxy-gatekeeper firewall for rootless Podman..."

# 1. Safely detect active DNS servers from resolv.conf before flushing
# Podman configures the actual nameservers directly inside the container's resolv.conf
CONTAINER_DNS_IPS=$(grep nameserver /etc/resolv.conf | awk '{print $2}' || true)

# 2. Flush existing rules - ignore failures on missing tables (e.g., mangle) in rootless namespace
echo "Flushing existing iptables configurations..."
iptables -F || true
iptables -X || true
iptables -t nat -F || true
iptables -t nat -X || true
iptables -t mangle -F 2>/dev/null || true
iptables -t mangle -X 2>/dev/null || true

# 3. Allow loopback traffic
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

# 4. Explicitly allow detected Podman DNS nameservers
if [ -n "$CONTAINER_DNS_IPS" ]; then
	echo "Allowing outbound DNS traffic to container nameservers..."
	echo "$CONTAINER_DNS_IPS" | while read -r dns_ip; do
		if [ -n "$dns_ip" ]; then
			iptables -A OUTPUT -d "$dns_ip" -p udp --dport 53 -j ACCEPT
			iptables -A OUTPUT -d "$dns_ip" -p tcp --dport 53 -j ACCEPT
		fi
	done
fi

# 5. Detect and allow Podman network interface layer (Proxy sidecar network)
DEFAULT_IF=$(ip route | grep default | awk '{print $5}' || true)
if [ -n "$DEFAULT_IF" ]; then
	HOST_NETWORK=$(ip route | grep -E "^[0-9].*dev $DEFAULT_IF" | grep -v default | awk '{print $1}' | head -1 || true)
	if [ -n "$HOST_NETWORK" ]; then
		echo "Detected container network boundary: $HOST_NETWORK"
		iptables -A INPUT -s "$HOST_NETWORK" -j ACCEPT
		iptables -A OUTPUT -d "$HOST_NETWORK" -j ACCEPT
	fi
fi

# 6. Allow established and related connections (Return traffic validation)
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

# 7. Enforce lockdown: Set default policies to DROP
echo "Enforcing strict firewall drop policies..."
iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT DROP

# 8. Reject remaining outbound with immediate ICMP feedback to prevent long application timeouts
iptables -A OUTPUT -j REJECT --reject-with icmp-admin-prohibited

echo "Firewall policies successfully applied."
echo ""

# Positive test: Verify the proxy sidecar container is reachable via internal DNS
MAX_ATTEMPTS=15
ATTEMPT=1
echo -n "Validating proxy connectivity..."
while [ $ATTEMPT -le $MAX_ATTEMPTS ]; do
	# Using 'proxy' as host, resolving via Podman's aardvark-dns internal network
	if curl -s --connect-timeout 1 -o /dev/null http://proxy:8080 2>/dev/null; then
		echo " OK (proxy:8080 is reachable)"
		break
	fi
	echo -n "."
	sleep 1
	ATTEMPT=$((ATTEMPT + 1))
done

if [ $ATTEMPT -gt $MAX_ATTEMPTS ]; then
	echo " FAILED"
	echo "ERROR: Proxy container is not reachable via network mesh after ${MAX_ATTEMPTS}s"
	exit 1
fi

# Negative test: Ensure direct outbound web requests are strictly blocked
echo "Verifying egress isolation protocol..."
if curl --connect-timeout 3 --noproxy '*' https://example.com >/dev/null 2>&1; then
	echo "FAIL: Egress leak detected! Direct connection to example.com bypassed the firewall."
	exit 1
else
	echo "PASS: Firewall egress containment verified (example.com is safely blocked)."
fi

echo ""
echo "Firewall infrastructure verification completed successfully."
