## 1. Rewritten `spec.md`

```markdown
# Pi Sandbox — Specification

> **Purpose:** Authoritative specification for the Pi Sandbox project.
> **Scope:** Defines what the project is, how it should work, and the contracts between components.
> **Audience:** Developers, LLMs, and contributors who need to understand the project's design.

## 1. Project Identity

**Name:** pi-sandbox-build
**Purpose:** Reproducible, local AI development environment for `pi-code-agent` (`@earendil-works/pi-coding-agent`).
**Approach:** Hybrid — consume selected patterns from upstream Agent Sandbox, but build a thin local project.

### Constraints

- Single agent (pi-code-agent only)
- Single machine, single developer
- Podman-based (not Docker)
- No Go CLI (shell scripts)
- No templates (direct compose files)
- No devcontainer mode

## 2. Architecture

### 2.1 High-Level Design

The Pi Sandbox consists of three container images orchestrated by Podman Compose:

1. **Base image** (`localhost/pi-base`) — Debian Bookworm rootfs with common dev tools, firewall, and proxy CA
2. **Proxy image** (`localhost/pi-proxy`) — mitmproxy-based network enforcement sidecar
3. **Pi agent image** (`localhost/pi-agent`) — Extends base image with pi-code-agent installed

### 2.2 Runtime Topology
```

┌─────────────────────────────────────────────────┐
│ Podman (rootless) │
│ │
│ ┌──────────────┐ ┌──────────────┐ │
│ │ proxy │ │ pi-agent │ │
│ │ (mitmproxy) │◀──────▶│ (pi CLI) │ │
│ │ port 8080 │ │ │ │
│ └──────────────┘ └──────────────┘ │
│ │ │ │
│ │ iptables: │ workspace │
│ │ DROP all │ + pi-state │
│ │ except → │ + dotfiles │
│ │ proxy + │ │
│ │ loopback │ │
└─────────────────────────────────────────────────┘

````

### 2.3 Component Responsibilities

| Component | Responsibility |
|-----------|----------------|
| Base image | Debian rootfs, dev tools, firewall, proxy CA, dotfiles/skills linking |
| Proxy image | Network enforcement, policy matching, credential shimming, hot reload |
| Pi agent image | pi-code-agent installation, persistent state, workspace mount |
| Compose | 4-layer orchestration (base, agent, user override, active target) |
| Scripts | Lifecycle management (build, up, down, shell, logs, validate) |

## 3. Design Decisions

### 3.1 Why Podman, Not Docker

- **Rootless by default** — no daemon, no root required
- **Docker-compatible** — compose files work with `podman-compose`
- **Systemd integration** — better for local development on Linux

### 3.2 Why Shell Scripts, Not Go CLI

- **Simplicity** — no compilation, no binary distribution
- **Transparency** — scripts are readable and modifiable
- **Local-only** — no need for cross-platform CLI

### 3.3 Why Direct Compose Files, Not Templates

- **Visibility** — compose files are the source of truth
- **No generation step** — what you see is what runs
- **Easier debugging** — no template variables to resolve

### 3.4 Why Single Agent, Not Multi-Agent

- **Focused scope** — pi-code-agent only
- **Simpler policy** — no agent-specific overrides
- **Easier maintenance** — one agent to support

### 3.5 Why No Devcontainer Mode

- **Local-only** — no VS Code or JetBrains integration needed
- **Simpler compose** — no devcontainer-specific services
- **Direct shell access** — `scripts/shell.sh` is sufficient

## 4. Contracts

### 4.1 Base Image Contract

**Summary:** Debian Bookworm rootfs with 6-phase entrypoint (firewall → proxy CA → APT proxy → dotfiles → skills → shell init).

**Reference:** [docs/contracts/base-image.md](docs/contracts/base-image.md)

### 4.2 Proxy Contract

**Summary:** mitmproxy-based enforcement with CONNECT fast-path (host-only) and request-phase MITM (services with auth/transforms). SIGHUP hot reload.

**Reference:** [docs/contracts/proxy.md](docs/contracts/proxy.md)

### 4.3 Policy Contract

**Summary:** Layered YAML policy (baseline → shared → agent → extra) with services, domains, transforms, and credential shim.

**Reference:** [docs/contracts/policy.md](docs/contracts/policy.md)

### 4.4 Pi Agent Contract

**Summary:** Provider-agnostic pi-code-agent with persistent `~/.pi` state, no permission system (yolo mode).

**Reference:** [docs/contracts/pi.md](docs/contracts/pi.md)

## 5. Technical Specifications

### 5.1 Versions

| Component | Version | Override |
|-----------|---------|----------|
| Debian | Bookworm | — |
| pi-code-agent | 0.80.6 | `PI_VERSION` build arg |
| mitmproxy | upstream | — |
| Podman | 4.x+ | — |

### 5.2 Ports

| Port | Service | Purpose |
|------|---------|---------|
| 8080 | proxy | mitmproxy HTTP proxy |

### 5.3 Volumes

| Host path | Container path | Purpose |
|-----------|----------------|---------|
| `./volumes/workspace` | `/home/dev/workspace` | User workspace |
| `./volumes/pi` | `/home/dev/.pi` | Pi persistent state |
| `./volumes/dotfiles` | `/home/dev/.dotfiles` | User dotfiles |

### 5.4 Environment Variables

| Variable | Purpose | Default |
|----------|---------|---------|
| `STACKS` | Language stacks to install | (empty) |
| `PI_VERSION` | Pi version pin | `0.80.6` |
| `GODEBUG` | HTTP/2 disable for gh CLI | `http2client=0` |
| `AGENTBOX_CREDENTIAL_SHIM_INIT_PATH` | Credential shim init | `/etc/agent-sandbox/shell-init.sh` |

## 6. Lifecycle Commands

| Command | Action |
|---------|--------|
| `./scripts/build.sh` | Build all 3 images |
| `./scripts/build.sh base` | Build only base image |
| `./scripts/build.sh pi` | Build only pi image |
| `./scripts/up.sh` | Start the stack |
| `./scripts/down.sh` | Stop and remove |
| `./scripts/shell.sh` | Attach to pi container |
| `./scripts/logs.sh` | View all logs |
| `./scripts/logs.sh proxy` | View only proxy logs |
| `./scripts/validate.sh` | Run smoke tests |
| `./scripts/proxy-reload.sh` | Reload policy (SIGHUP) |

## 7. Podman Adaptations

The upstream `build.sh` uses `docker build`. For Podman:

1. **Shell alias (simplest):**
   ```bash
   alias docker=podman
````

2. **Wrapper script (recommended):**
   ```bash
   #!/bin/bash
   # scripts/podman-build.sh
   exec podman build "$@"
   ```

Compose files work with `podman-compose` out of the box.

```

```
