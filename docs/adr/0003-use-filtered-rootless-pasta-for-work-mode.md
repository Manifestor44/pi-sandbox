# Use filtered rootless pasta for Work Mode networking

For the first networked Work Mode release, use direct rootless Podman `pasta` with IPv4 only and keep IPv6 disabled. `pasta` opens outbound sockets on the host without global IP forwarding, so this avoids a separate routed uplink, an additional proxy, and TLS interception. The [online launcher](../work-online.md) is opt-in. The offline default and workspace-specific Pi state from [ADR 0002](0002-separate-offline-work-mode.md) and the existing [Strict runtime](0001-use-an-owned-pi-only-shared-runtime.md) remain unchanged.

## Startup and failure behavior

A trusted host-side startup path initializes the container network and installs `nftables` and `tc` in the container network namespace before the agent can run. It verifies the namespace and both filters before container start and again before launching the agent; a new namespace requires fresh setup and verification. The agent gets no additional capabilities or filter administration access. `nftables` marks permitted IPv4 traffic, and an independent `tc` gate on the `pasta` TAP drops unmarked IP traffic. Losing the `nftables` table therefore blocks new IP egress while the `tc` gate remains installed.

The guard compares the site policy, host IPv4 addresses, routes, routing rules and configured uplink against startup, and rechecks the namespace, `pasta` identity and both filters before renewing the lease. A Netlink notification triggers readback rather than invalidating the session on its own. A relevant change or an unverifiable state stops renewal; the guard does not adapt an active session to a new network.

## Site responsibility for WAN hairpin

The namespace filters see destinations before `pasta` opens host sockets. Keep known internal public prefixes and static hairpin destinations in the site block lists. For dynamic WAN addresses that can translate back inside, enforce the denial at the gateway using a policy that follows its current WAN addressing. The launcher neither discovers those addresses nor configures or monitors gateway policy. If the operator cannot verify coverage of the relevant paths, retain the offline default. See the [runbook](../work-online.md#site-network-boundary) for configuration and verification.

## Host evidence and limits

The operator completed host acceptance of the launcher: public IPv4 HTTPS and DNS worked, container privilege restrictions held, the lease renewed, and the tested host and LAN destinations were blocked. For the accepted site, dynamic WAN hairpin protection was confirmed at the gateway, independently of the launcher's static block list. This result applies to the tested site and paths, not to arbitrary routers or public destinations.

The earlier IPv4 PoC allowed exactly one HTTPS endpoint and one resolver. Removing the `nftables` table blocked a new HTTPS connection and Strict continued running unchanged in that PoC. That earlier result alone did not establish general public egress or WAN hairpin isolation.

IPv6 and dual-stack are outside this release and acceptance. The launcher cannot infer unknown internal public targets or detect every upstream NAT, redirect or routing change. Public IPv4 egress still permits data export and public relays. The design trusts the host and runtime and does not provide atomic revocation with network changes. Provider integration was not part of acceptance.
