# Canonical Current State

> **Purpose:** Snapshot of what is true right now in the Pi Sandbox repository.
> **Audience:** LLMs and developers who need the current state without reading the full specification.
> **Last updated:** 2026-07-14

## 1. Project Identity

**Name:** `pi-sandbox-build`
**Purpose:** Reproducible, local AI development environment for `pi-code-agent` (`@earendil-works/pi-coding-agent`).
**Scope:** Single agent, single machine, single developer.

### Constraints

- Single agent only (`pi-code-agent`)
- Single machine, single developer
- Podman-based, not Docker-based
- Shell scripts instead of a Go CLI
- Direct compose files, no templates
- No devcontainer mode

## 2. Current Runtime

### 2.1 Platform

- **OS:** Linux (Arch)
- **Container runtime:** Podman (rootless)
- **Compose:** `podman-compose`

### 2.2 Containers

| Container  | Image                | Port   | Purpose                 |
| ---------- | -------------------- | ------ | ----------------------- |
| `pi-proxy` | `localhost/pi-proxy` | `8080` | mitmproxy enforcement   |
| `pi-agent` | `localhost/pi-agent` | —      | `pi-code-agent` runtime |

### 2.3 Network

- **Firewall:** `iptables` drops all traffic except proxy (`8080`) and loopback
- **Proxy mode:** mitmproxy with `--set http2=false`
- **Agent env:** `GODEBUG=http2client=0`

### 2.4 Mounted State

| Host path             | Container path        | Purpose             |
| --------------------- | --------------------- | ------------------- |
| `./volumes/workspace` | `/home/dev/workspace` | User workspace      |
| `./volumes/pi`        | `/home/dev/.pi`       | Pi persistent state |
| `./volumes/dotfiles`  | `/home/dev/.dotfiles` | User dotfiles       |

## 3. Repository Layout

- `compose/`
- `images/`
- `policy/`
- `scripts/`
- `docs/`
- `skills/`

### Responsibilities

| Directory  | Purpose                                                                 |
| ---------- | ----------------------------------------------------------------------- |
| `compose/` | 4-layer compose files for base, agent, user override, and active target |
| `images/`  | Dockerfiles and build context for base, proxy, and Pi images            |
| `policy/`  | Layered YAML policy files                                               |
| `scripts/` | Lifecycle scripts: build, up, down, shell, logs, validate               |
| `docs/`    | Documentation: spec, contracts, notes, current state                    |
| `skills/`  | Agent skills: `operating-in-pi-sandbox`, `browser-grill-with-docs`      |

**Reference:** [`docs/repo-layout.md`](docs/repo-layout.md) for the full tree.

## 4. Active Components

### Base Image

- **Status:** Implemented
- **Purpose:** Debian Bookworm rootfs with dev tools, firewall, and proxy CA
- **Primary files:** `images/base/`
- **Verification:** Builds successfully; 6-phase entrypoint runs

### Proxy Image

- **Status:** Implemented
- **Purpose:** Network enforcement sidecar
- **Primary files:** `images/proxy/`
- **Verification:** Unit tests passing; hot reload script missing

### Pi Agent Image

- **Status:** Implemented
- **Purpose:** `pi-code-agent` runtime
- **Primary files:** `images/agents/pi/`
- **Verification:** Builds successfully; `pi` CLI runs

### Compose

- **Status:** Implemented
- **Purpose:** 4-layer orchestration
- **Primary files:** `compose/`
- **Verification:** Stack starts; containers communicate

### Scripts

- **Status:** Mostly implemented
- **Purpose:** Lifecycle management
- **Primary files:** `scripts/`
- **Verification:** `build`, `up`, `down`, `shell`, `logs`, and `validate` work; `proxy-reload` is missing

### Policy

- **Status:** Implemented
- **Purpose:** Network policy enforcement
- **Primary files:** `policy/`
- **Verification:** Layered merge works; hot reload works

### Skills

- **Status:** Implemented
- **Purpose:** Agent skills
- **Primary files:** `skills/`
- **Verification:** Skills are linked into the container

## 5. Runtime Contracts

### Base Image

- **Current:** Implemented
- **Reference:** [`docs/contracts/base-image.md`](docs/contracts/base-image.md)

### Proxy

- **Current:** Implemented
- **Reference:** [`docs/contracts/proxy.md`](docs/contracts/proxy.md)

### Policy

- **Current:** Implemented
- **Reference:** [`docs/contracts/policy.md`](docs/contracts/policy.md)

### Pi Agent

- **Current:** Implemented
- **Reference:** [`docs/contracts/pi.md`](docs/contracts/pi.md)

## 6. Implementation Status

| Component            | State           | Evidence              | Notes                  |
| -------------------- | --------------- | --------------------- | ---------------------- |
| Base image           | Complete        | `images/base/`        | 6-phase entrypoint     |
| Proxy image          | Complete        | `images/proxy/`       | Unit tests passing     |
| Pi agent image       | Complete        | `images/agents/pi/`   | `pi` CLI runs          |
| Compose              | Complete        | `compose/`            | 4 layers               |
| Scripts              | Mostly complete | `scripts/`            | `proxy-reload` missing |
| Policy               | Complete        | `policy/`             | Layered merge          |
| Skills               | Complete        | `skills/`             | Linked into container  |
| Lifecycle scripts    | Complete        | `scripts/up.sh`, etc. | All working            |
| Pi-specific docs     | Missing         | —                     | Not created yet        |
| Repo layout docs     | Missing         | —                     | Not created yet        |
| Troubleshooting docs | Missing         | —                     | Not created yet        |
| Contract docs        | Missing         | —                     | Not created yet        |

## 7. Upstream Deviations

### Removed

- Go CLI
- Template generation
- Devcontainer mode
- Multi-agent support

### Adapted

- Docker → Podman
- Single-agent focus
- Shell lifecycle scripts
- Direct compose files without templates

### Inherited

- Proxy enforcement
- Firewall
- Policy renderer
- Credential shim

**Reference:** [`docs/upstream-differences.md`](docs/upstream-differences.md) for the full table.

## 8. Current Gaps

### Runtime and tooling gaps

- `scripts/proxy-reload.sh`
- Fabric integration
- Full persistence
- Policy hot reload
- Git auth flow

### Documentation gaps

- `docs/agents/pi.md`
- `docs/repo-layout.md`
- `docs/troubleshooting.md`
- `docs/contracts/`

### Deferred items

- Provider env shim (`m17`)
- Host credential service (`m20`)
- `m18`–`m19` are not needed for the Pi basic path

### Not supported

- Devcontainers
- Multi-agent workflows
- Docker CLI

## 9. Verification Status

### Verified

- Images build
- Runtime starts
- Proxy starts
- Pi starts

### Not verified

- Fabric integration
- Proxy reload
- Full persistence
- Policy hot reload
- Git auth flow

## 10. Verification Commands

```bash
# Build
./scripts/build.sh

# Run
./scripts/up.sh

# Attach
./scripts/shell.sh

# Logs
./scripts/logs.sh
./scripts/logs.sh proxy

# Stop
./scripts/down.sh

# Validate
./scripts/validate.sh
```

## 11. Source of Truth

Priority order for resolving conflicts:

1. Running implementation — what actually works
2. Dockerfiles — `images/*/Dockerfile`
3. Scripts — `scripts/*.sh`
4. Compose — `compose/*.yml`
5. Current-state document — this file
6. README — quick reference

Planning documents, including `ROADMAP` and the specification, are not authoritative for current state.
