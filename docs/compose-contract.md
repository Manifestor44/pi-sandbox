# Compose Contract

**Status:** Draft v0.1

---

# Purpose

The Compose layer is responsible exclusively for runtime orchestration.

It assembles the sandbox from independent components without implementing application logic.

Compose is the integration layer between:

- images
- policy
- persistent state
- host configuration
- runtime networking

It does **not** implement security, agent behavior, or proxy functionality.

---

# Design Principles

## Declarative

Compose describes the desired runtime.

It contains no business logic.

---

## Layered

Configuration is separated into logical layers.

Each layer owns one responsibility.

---

## Explicit

Every mount, volume, environment variable, capability, and dependency must be explicitly declared.

Avoid implicit runtime behavior.

---

## Minimal

Compose should only orchestrate containers.

Anything that belongs inside a container belongs inside its image.

---

# Responsibilities

The Compose layer owns exactly five responsibilities.

---

## 1. Container Lifecycle

Compose is responsible for:

- build
- create
- start
- stop
- restart
- remove
- logs
- exec

Lifecycle automation is implemented through shell scripts that wrap `podman-compose`.

---

## 2. Networking

Compose creates and connects the runtime network.

Responsibilities include:

- container communication
- service discovery
- startup dependencies

Compose does **not** configure firewall rules.

Firewall enforcement belongs to the Base Image.

---

## 3. Mounts

Compose defines:

- bind mounts
- named volumes
- read-only mounts

Compose never interprets their contents.

---

## 4. Runtime Environment

Compose injects runtime configuration.

Examples include:

- HTTP_PROXY
- HTTPS_PROXY
- NO_PROXY
- TZ

Compose never consumes these variables.

---

## 5. Startup Dependencies

Compose defines service startup order.

Example:

```text
proxy
    │
healthy
    │
starts
    │
pi
```

Compose never implements health logic.

Only health dependencies.

---

# Compose Layers

The runtime is divided into four configuration layers.

Each layer owns a distinct responsibility.

---

## Layer 1 — base.yml

### Purpose

Shared infrastructure.

### Owns

- proxy service
- common runtime
- common environment
- common mounts
- networking
- health checks
- shared volumes

### Must Not Own

- Pi-specific configuration
- personal configuration
- user customization

---

## Layer 2 — agent.pi.yml

### Purpose

Pi runtime configuration.

### Owns

- Pi image
- Pi runtime volumes
- Pi-specific policy
- Pi runtime environment

### Must Not Own

- proxy implementation
- user configuration
- global runtime configuration

---

## Layer 3 — user.agent.pi.override.yml

### Purpose

Pi user customization.

### Owns

Examples:

- ~/.config/pi
- ~/.config/agents

### Must Not Own

- infrastructure
- networking
- proxy configuration

---

## Layer 4 — user.override.yml

### Purpose

Global user customization.

### Owns

Examples:

- shell.d
- dotfiles
- development caches

### Must Not Own

- Pi-specific configuration
- runtime infrastructure

---

# Service Contracts

## proxy

### Purpose

Provide the network security boundary.

### Owns

- outbound proxy
- policy loading
- certificate export
- credential shims
- proxy runtime state

### Depends On

Nothing.

The proxy starts first.

### Must Not Own

- workspace
- agent execution
- shell configuration

---

## pi

### Purpose

Execute the Pi coding agent.

### Owns

- workspace
- shell
- agent runtime
- runtime firewall
- Pi configuration
- agent state

### Depends On

- healthy proxy

### Must Not Own

- proxy policy
- certificate generation
- outbound filtering

---

# Storage Model

The runtime uses three storage classes.

---

## Runtime State

Managed by Podman.

Examples:

- proxy-state
- proxy-ca
- proxy-credential-shims

Characteristics:

- persistent
- internal
- managed automatically

---

## Agent State

Persistent application data.

Examples:

- pi-state
- pi-history

Characteristics:

- survives container recreation
- owned by the Pi runtime

---

## Host Configuration

Read-only bind mounts.

Examples:

- ~/.config/pi
- ~/.config/agents
- ~/.config/agent-sandbox/shell.d
- ~/.dotfiles

Characteristics:

- user managed
- never modified by containers

---

# Runtime Flow

```text
Host Repository
        │
        ▼
podman-compose
        │
        ▼
Create Network
        │
        ▼
Start Proxy
        │
        ▼
Proxy Healthy
        │
        ▼
Start Pi
        │
        ▼
Mount Workspace
        │
        ▼
Load Skills
        │
        ▼
Start Agent
```

---

# Ownership Matrix

| Component  | Owns                  | Must Not Own        |
| ---------- | --------------------- | ------------------- |
| Compose    | Runtime orchestration | Business logic      |
| Base Image | OS runtime            | Agent configuration |
| Proxy      | Network enforcement   | Agent execution     |
| Pi Image   | Agent runtime         | Networking          |
| Policy     | Declarative rules     | Executable logic    |
| Skills     | Operational knowledge | Runtime state       |

---

# Source of Truth

The Compose layer is the authoritative definition of:

- runtime topology
- service dependencies
- container mounts
- runtime environment
- persistent storage

Container behavior is implemented by the images.

Policy behavior is implemented by the proxy.

Compose only assembles the runtime.

---

# Future Simplifications

The following upstream features are intentionally excluded from Pi Sandbox v1:

- runtime file generation
- Go CLI integration
- template expansion
- multi-agent support
- generated compose files

Compose files are maintained directly and are version-controlled.

They are the canonical source of truth.

---

# Validation Criteria

The Compose layer is considered valid when:

- Images build successfully.
- Proxy starts successfully.
- Pi starts after the proxy becomes healthy.
- Workspace mounts correctly.
- Named volumes persist data.
- Read-only mounts remain read-only.
- Environment variables are injected correctly.
- The sandbox shuts down cleanly without manual intervention.
