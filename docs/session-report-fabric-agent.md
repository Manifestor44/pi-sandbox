---
id: session-report-fabric-agent
aliases: []
tags: []
---
# Session Report: Fabric + Agent-Sandbox Proxy Debugging

## Objective

Run `fabric` CLI inside the agent-sandbox container, routing API calls through the mitmproxy-based proxy to OpenRouter.

## Environment

- **Container orchestration:** Podman Compose
- **Network:** Custom bridge (`10.89.0.0/24`)
  - Proxy container: `10.89.0.2`
  - Agent container: `10.89.0.3`
  - DNS resolver: `10.89.0.1:53` (refusing connections)
- **Proxy:** mitmproxy-based, with host allowlist (openrouter.ai, api.openai.com, github.com, etc.)
- **Fabric config:** `~/.config/fabric/.env` with `DEFAULT_VENDOR=OpenRouter`, `OPENROUTER_API_KEY=dummy-proxy-injected`, `OPENROUTER_API_BASE_URL=https://openrouter.ai/api/v1`
- **Fabric binary:** `/usr/local/bin/fabric` (Go binary)

## Problem Summary

Fabric cannot reach OpenRouter. The error chain:

1. **DNS resolution failure:** `HTTP_PROXY=http://proxy:8080` is set in the agent container's environment (via `base.yml`), but the hostname `proxy` cannot be resolved because the DNS server at `10.89.0.1:53` refuses connections:

   ```
   dial tcp: lookup proxy on 10.89.0.1:53: read udp 10.89.0.3:51287->10.89.0.1:53: read: connection refused
   ```

2. **Workaround attempt — IP substitution:** Setting `HTTP_PROXY=http://10.89.0.2:8080` bypasses DNS, the proxy receives the request, but returns **"Bad Gateway"**. This suggests the proxy can't complete the upstream TLS connection (likely a CA cert trust issue on the proxy side, or the proxy's own upstream connectivity is broken).

3. **CA cert mismatch:** The agent container has `NODE_EXTRA_CA_CERTS=/etc/mitmproxy/ca.crt` set, but `fabric` is a **Go binary** — it ignores Node.js env vars. Go requires `SSL_CERT_FILE` or `SSL_CERT_DIR`. Setting `SSL_CERT_FILE=/etc/mitmproxy/ca.crt` was attempted but the DNS error persisted (env vars not persisting across shell invocations).

4. **Env var persistence:** Shell exports in the agent container don't persist between commands (each command runs in a fresh shell). Prefixing the command directly (`HTTP_PROXY=... fabric ...`) was the correct approach.

## Root Cause Analysis

### Primary Issue: DNS Resolution of "proxy" Hostname

The agent container cannot resolve the hostname `proxy` because:

- The DNS resolver at `10.89.0.1:53` is **refusing connections** (not timing out — actively refused)
- This suggests the DNS service is either not running, not listening on port 53, or is a different service than expected

**Possible causes:**

- Podman's built-in DNS resolver isn't enabled or is misconfigured
- The containers may not be on the same user-defined network (Podman only provides DNS resolution for containers on user-defined networks, not the default bridge)
- The `10.89.0.1` address may be the host's network interface, not a DNS resolver

### Secondary Issue: Bad Gateway When Using IP

When DNS is bypassed by using the IP directly, the proxy returns "Bad Gateway". This could be:

- The proxy's own TLS trust chain to upstream (openrouter.ai) is broken
- The proxy's policy file path was changed in the user's `base.yml` (see below), possibly causing the proxy to not load the correct policy or CA configuration

### Tertiary Issue: CA Cert for Go Binary

Even if DNS and proxy connectivity are fixed, `fabric` (Go binary) needs `SSL_CERT_FILE=/etc/mitmproxy/ca.crt` to trust the mitmproxy's TLS interception. This env var is **not set** in `base.yml`.

## Configuration Diff: Original vs. User's `base.yml`

| Item                       | Original                                     | User's Version                                       | Impact                                                                                                                                                                |
| -------------------------- | -------------------------------------------- | ---------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Policy mount (source)**  | `../policy/user.policy.yaml`                 | `../images/proxy/policy.yaml`                        | Proxy may load wrong/different policy file                                                                                                                            |
| **Policy mount (target)**  | `/etc/agent-sandbox/policy/user.policy.yaml` | `/etc/mitmproxy/policy.yaml`                         | Proxy binary may look for policy at a different path — if it expects `/etc/agent-sandbox/policy/user.policy.yaml`, it won't find it                                   |
| **proxy-ca mount**         | `proxy-ca:/ca-export`                        | `proxy-ca:/ca-export:rw`                             | Shouldn't cause issues (rw vs default)                                                                                                                                |
| **TZ**                     | `America/Los_Angeles`                        | `Europa/Berlin` ❌                                   | Typo — should be `Europe/Berlin`. Invalid TZ may cause unexpected behavior in time-sensitive operations                                                               |
| **`.agent-sandbox` mount** | `..:/workspace/.agent-sandbox:ro`            | Same, but user notes it may be a stale/useless layer | If the auto-generation of compose/policy files isn't implemented, this mount may point to a non-existent or empty directory. Not directly related to the proxy issue. |

## What Was Fixed

1. **Identified** that `HTTP_PROXY=http://proxy:8080` fails due to DNS resolution
2. **Identified** that using IP `10.89.0.2:8080` bypasses DNS but hits "Bad Gateway"
3. **Identified** that `NODE_EXTRA_CA_CERTS` is ineffective for Go binaries; `SSL_CERT_FILE` is needed
4. **Identified** TZ typo (`Europa` → `Europe`)
5. **Identified** policy file path discrepancy between original and user's version

## What Was NOT Fixed

- DNS resolution of `proxy` hostname (root cause unresolved)
- "Bad Gateway" when using IP directly (root cause unresolved)
- CA cert trust for Go binary (not yet validated end-to-end)

## Recommended Next Steps for New Session

### Step 1: Fix DNS Resolution

Check if Podman DNS is working for the custom network:

```bash
# On the host
podman network inspect <network-name>
podman exec agent-sandbox_agent_1 cat /etc/resolv.conf
```

If `resolv.conf` points to `10.89.0.1` but no DNS service runs there, either:

- Enable Podman's DNS plugin (`aardvark-dns` or `dnsname`)
- Or add `dns: [10.89.0.2]` to the agent service in compose (pointing to the proxy if it has DNS, or to a working resolver)
- Or add `extra_hosts: ["proxy:10.89.0.2"]` to the agent service in `base.yml` as a quick fix

### Step 2: Fix Policy File Path

Revert the policy mount to match the original, or verify the proxy binary reads from the path you're mounting to:

```yaml
# Original (correct):
- type: bind
  source: ../policy/user.policy.yaml
  target: /etc/agent-sandbox/policy/user.policy.yaml
```

If using a custom policy, verify the proxy binary's expected path by checking its docs or source.

### Step 3: Add SSL_CERT_FILE for Go Binaries

Add to the agent service environment in `base.yml`:

```yaml
- SSL_CERT_FILE=/etc/mitmproxy/ca.crt
- SSL_CERT_DIR=/etc/mitmproxy
```

### Step 4: Fix TZ Typo

```yaml
- TZ=Europe/Berlin
```

### Step 5: Rebuild and Test

```bash
podman compose down
podman compose up -d
podman exec -it agent-sandbox_agent_1 bash
# Inside agent container:
echo "The quick brown fox." | fabric -p summarize
```

### Step 6: If "Bad Gateway" Persists

Check proxy logs for upstream TLS errors:

```bash
podman logs agent-sandbox_proxy_1 --tail 50
```

The proxy may need its own CA bundle or upstream TLS configuration fixed. Check if the proxy can reach `openrouter.ai` directly from the proxy container:

```bash
podman exec agent-sandbox_proxy_1 curl -v https://openrouter.ai/api/v1/chat/completions
```

## Key Files

| File          | Location                                                                          | Purpose                      |
| ------------- | --------------------------------------------------------------------------------- | ---------------------------- |
| `base.yml`    | `images/compose/base.yml` (assumed)                                               | Container compose definition |
| Fabric `.env` | `~/.config/fabric/.env` (inside agent container)                                  | Fabric model/API config      |
| Proxy policy  | `../policy/user.policy.yaml` (original) or `../images/proxy/policy.yaml` (user's) | Host allowlist for proxy     |
| mitmproxy CA  | `/etc/mitmproxy/ca.crt` (inside agent container, from `proxy-ca` volume)          | TLS interception CA cert     |
