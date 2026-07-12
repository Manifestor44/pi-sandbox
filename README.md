# Pi Sandbox

> A locked-down local sandbox for running [Pi](https://github.com/badlogic/pi-mono), an AI coding agent, with network egress policy enforcement and filesystem isolation.

## Features

- **Minimal filesystem access** — read/write only your repository directory
- **Configurable network egress policy** — enforced by a mitmproxy sidecar (restrict by hostname, scheme, method, path, query)
- **Secret injection in the proxy** — the agent container never sees API keys
- **Iptables firewall** — blocks all direct outbound; all traffic must go through the proxy
- **Reproducible environments** — Debian container with pinned dependencies
- **Persistent agent state** — auth and config preserved across container restarts
- **Podman-based** — rootless, no daemon, no Docker required

Target platform: **Linux + Podman** (rootless).

## Quick Start

### 1. Install prerequisites

```bash
# Debian/Ubuntu
sudo apt install podman podman-compose

# Fedora
sudo dnf install podman podman-compose

# Arch
sudo pacman -S podman podman-compose
```

### 2. Clone and build

```bash
git clone <repo-url> ~/pi-sandbox
cd ~/pi-sandbox

# Build all images (~5 minutes)
./scripts/build.sh
```

### 3. Start the sandbox

```bash
./scripts/up.sh
```

### 4. Attach to the agent container

```bash
./scripts/shell.sh
```

Inside the container:

```bash
pi                  # start the Pi coding agent
exit                # leave container (it keeps running)
```

### 5. View logs

```bash
./scripts/logs.sh           # all services
./scripts/logs.sh proxy     # proxy only
./scripts/logs.sh agent     # agent only
```

### 6. Stop the sandbox

```bash
./scripts/down.sh
```

## Build Options

```bash
# Build all images
./scripts/build.sh

# Build only the base image
./scripts/build.sh base

# Build only the proxy
./scripts/build.sh proxy

# Build only the Pi agent
./scripts/build.sh pi

# Pin Pi version
PI_VERSION=0.80.6 ./scripts/build.sh pi

# Include language stacks
STACKS="python,node" ./scripts/build.sh

# Pass extra args to podman build
./scripts/build.sh pi --no-cache
```

## Architecture

```
┌─────────────────────────────────────────────────┐
│  Podman (rootless)                              │
│                                                 │
│  ┌──────────────┐        ┌──────────────┐       │
│  │   proxy      │        │   pi-agent   │       │
│  │ (mitmproxy)  │◀──────▶│  (pi CLI)    │       │
│  │  port 8080   │        │              │       │
│  └──────────────┘        └──────────────┘       │
│        │                          │             │
│        │ iptables:                │ workspace   │
│        │ DROP all                 │ + pi-state  │
│        │ except →                 │ + dotfiles  │
│        │   proxy +                │             │
│        │   loopback               │             │
└─────────────────────────────────────────────────┘
```

### Components

| Component | Image                      | Purpose                            |
| --------- | -------------------------- | ---------------------------------- |
| Base      | `agent-sandbox-base:local` | Debian + dev tools + non-root user |
| Proxy     | `pi-proxy:local`           | mitmproxy + policy enforcement     |
| Agent     | `pi-agent:local`           | Pi coding agent (npm)              |

### Compose layers

| File                                 | Purpose                                 |
| ------------------------------------ | --------------------------------------- |
| `compose/base.yml`                   | Shared: proxy + networks                |
| `compose/agent.pi.yml`               | Pi-specific service definition          |
| `compose/user.override.yml`          | User customizations (dotfiles, shell.d) |
| `compose/user.agent.pi.override.yml` | User + Pi overrides (config mounts)     |

## Network Policy

Network enforcement has two layers:

1. **Proxy** (mitmproxy sidecar) — Enforces allowed hosts plus optional request-aware rules. Blocks non-matching traffic with 403.
2. **Firewall** (iptables) — Blocks all direct outbound from the agent container. Only the Podman bridge network is reachable, where the proxy sidecar runs.

The agent container has `HTTP_PROXY`/`HTTPS_PROXY` set to point at the proxy sidecar. The proxy runs a mitmproxy addon that checks HTTPS CONNECT tunnels against the host policy, then checks decrypted HTTP/HTTPS requests against any scheme, method, path, or query rules.

The agent's iptables firewall blocks all direct outbound except to the Podman bridge network. Even if an application ignores the proxy env vars, it cannot reach the internet directly.

The proxy's CA certificate is shared via a Podman volume and automatically installed into the agent's system trust store at startup.

### Policy files

| File                               | Purpose                 |
| ---------------------------------- | ----------------------- |
| `policy/default.yaml`              | Baseline (active agent) |
| `policy/user.yaml`                 | Shared user policy      |
| `policy/pi.yaml`                   | Pi-specific             |
| `policy/user.agent.pi.policy.yaml` | User + Pi overrides     |

### Default allowlist

The shipped policy includes:

- `github.com`, `*.github.com` (git operations)
- `api.github.com`, `*.githubusercontent.com` (GitHub API)
- `registry.npmjs.org` (npm install)
- `pi.dev` (Pi updates)
- `chatgpt.com`, `*.chatgpt.com` (if using OpenAI provider)
- `api.openai.com`, `*.openai.com` (if using OpenAI provider)
- `openrouter.ai` (if using OpenRouter)

### Customizing the policy

Edit `policy/user.yaml` (shared across agents) or `policy/user.agent.pi.policy.yaml` (Pi-specific).

After editing, reload the proxy without restarting:

```bash
./scripts/proxy-reload.sh   # (when implemented)
# Or manually:
podman kill --signal=HUP agent-sandbox_proxy_1
```

### Example policy entry

```yaml
services:
  - github

domains:
  - registry.npmjs.org
  - host: api.example.com
    rules:
      - schemes: [https]
        methods: [GET]
        path:
          prefix: /v1/public/
```

## Customization

### Dotfiles and shell

Mount your dotfiles and shell scripts:

```bash
mkdir -p ~/.config/agent-sandbox/dotfiles
mkdir -p ~/.config/agent-sandbox/shell.d
```

These are mounted into the agent container at startup.

### Pi configuration

Mount your Pi config:

```bash
mkdir -p ~/.config/pi
mkdir -p ~/.config/agents
```

### Secrets (for proxy-side injection)

```bash
mkdir -p ~/.config/agent-sandbox/secrets
chmod 700 ~/.config/agent-sandbox/secrets
```

Store API keys here; the proxy injects them into matched requests. The agent container never sees the raw secrets.

## Scripts Reference

| Script               | Purpose                          |
| -------------------- | -------------------------------- |
| `scripts/build.sh`   | Build images (base/proxy/pi/all) |
| `scripts/up.sh`      | Start the stack                  |
| `scripts/down.sh`    | Stop and remove containers       |
| `scripts/shell.sh`   | Attach to agent container        |
| `scripts/logs.sh`    | View logs (all or by service)    |
| `scripts/cleanup.sh` | Remove stale images and volumes  |

## Troubleshooting

### Stack won't start

```bash
# Check if images exist
podman images | grep -E 'pi-proxy|pi-agent|agent-sandbox-base'

# If missing, rebuild
./scripts/build.sh
```

### Proxy blocks a needed host

1. Add the host to `policy/user.yaml` or `policy/user.agent.pi.policy.yaml`
2. Reload the proxy: `podman kill --signal=HUP agent-sandbox_proxy_1`

### Agent can't reach the internet

The firewall blocks all direct outbound. All traffic must go through the proxy. If a host is blocked, add it to the policy.

### Image pull errors

If you see `dial tcp [::1]:443: connect: connection refused`, the image name has a `localhost/` prefix that podman-compose interprets as a registry. Use plain names like `pi-proxy:local` (not `localhost/pi-proxy:local`).

### Cleanup stale resources

```bash
./scripts/cleanup.sh
```

## Security

This project reduces risk but does not eliminate it. Local dev is inherently best-effort sandboxing.

Key principles:

- **Minimal mounts** — only the repo workspace + project-scoped agent state
- **Network egress is tightly controlled** — sidecar proxy with default deny policy
- **Secrets are mounted into the proxy only** — not the agent container
- **Firewall verification runs at every container start**

### API keys

If you store API keys inside the container, they grant access to whatever account issued them. The network policy limits which hosts and URL shapes traffic can use, but it does not inspect request bodies or response content.

For defense in depth:

- **Use proxy-side credential injection** — keep keys on the host (`~/.config/agent-sandbox/secrets`) and let the proxy attach them at request time
- **Use fine-grained API keys** — scope to specific permissions
- **Use a separate account** — isolate sandboxed work entirely

## Future Scaling

This project is designed for a single agent (Pi), but the architecture supports adding more agents without restructuring:

- Add `images/agents/<name>/` for a new agent
- Add `compose/agent.<name>.yml` for its service definition
- Add `policy/<name>.yaml` for its network policy
- Update `scripts/build.sh` to include the new agent

The 4-layer compose structure (base + agent + user + user.agent) and the policy layering (default + user + agent + user.agent) are designed to scale to multiple agents.

## License

MIT
