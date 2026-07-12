# Base Runtime Contract

**Status:** Draft v0.1

---

# Purpose

The Base Runtime initializes the sandbox environment before the Pi agent starts.

It prepares the runtime so the agent can execute in a secure, reproducible and fully configured environment.

The Base Runtime is shared by every container derived from the Base Image.

---

# Responsibilities

The Base Runtime owns environment initialization.

It is responsible for preparing the container runtime before control is handed to the agent.

It does **not** execute agent logic.

---

# Startup Sequence

The runtime executes the following phases in order.

```text
Container Starts
        │
        ▼
Firewall Initialization
        │
        ▼
Install Proxy CA
        │
        ▼
Configure Package Manager Proxy
        │
        ▼
Link User Dotfiles
        │
        ▼
Link System Skills
        │
        ▼
Launch Runtime Process
```

Every phase should be independently executable.

---

# Phase 1 — Firewall Initialization

## Purpose

Enable outbound network restrictions inside the container.

## Owns

- iptables initialization
- runtime packet filtering

## Depends On

- init-firewall.sh

## Must Not Own

- proxy configuration
- agent startup

Failure should be handled gracefully when running in environments that do not permit firewall modification (for example rootless Podman).

---

# Phase 2 — Proxy Certificate Installation

## Purpose

Install the proxy Certificate Authority into the system trust store.

This enables TLS validation for traffic intercepted by the proxy.

## Owns

- CA installation
- certificate updates

## Depends On

- install-proxy-ca.sh

## Must Not Own

- proxy policy
- network routing

Installation should occur only when the mounted certificate has changed.

---

# Phase 3 — Package Manager Proxy

## Purpose

Configure package managers to use the runtime proxy.

This exists because elevated commands may not inherit proxy environment variables.

## Owns

- APT proxy configuration

## Depends On

- configure-apt-proxy.sh

## Must Not Own

- package installation
- runtime networking

This phase is optional and only runs when proxy variables are available.

---

# Phase 4 — Dotfile Integration

## Purpose

Expose user configuration inside the container.

## Owns

- symbolic links
- user shell configuration

## Depends On

- link-dotfiles.sh

## Must Not Own

- editing user configuration
- generating configuration

The host remains the source of truth.

---

# Phase 5 — Skill Integration

## Purpose

Expose built-in operational skills to the agent.

## Owns

- skill discovery
- skill linking

## Depends On

- link-skills.sh

## Must Not Own

- skill generation
- runtime documentation

Skills remain static assets provided by the image.

---

# Phase 6 — Runtime Handoff

## Purpose

Transfer execution to the requested process.

If no command is supplied, an interactive shell is started.

## Owns

- final process execution

## Must Not Own

- runtime initialization
- environment configuration

This is the final responsibility of the Base Runtime.

---

# Interfaces

## Consumes

- Environment variables
- Mounted proxy certificate
- Mounted dotfiles
- Mounted skills
- Runtime helper scripts

---

## Produces

- Initialized runtime
- Trusted CA store
- Linked user configuration
- Linked skills
- Configured shell environment

---

# Failure Model

The runtime distinguishes between mandatory and optional initialization.

## Mandatory

- Runtime process execution

## Best Effort

- Firewall initialization
- Proxy CA installation
- Package manager proxy configuration
- Dotfile linking
- Skill linking

Optional phases should log failures without preventing container startup whenever safe to do so.

---

# Ownership Matrix

| Component              | Owns                     | Must Not Own         |
| ---------------------- | ------------------------ | -------------------- |
| entrypoint.sh          | Runtime orchestration    | Business logic       |
| init-firewall.sh       | Network isolation        | Proxy configuration  |
| install-proxy-ca.sh    | Trust store              | Policy               |
| configure-apt-proxy.sh | Package manager proxy    | Package installation |
| link-dotfiles.sh       | User configuration links | User configuration   |
| link-skills.sh         | Skill discovery          | Skill implementation |

---

# Validation Criteria

The Base Runtime is considered valid when:

- The startup sequence executes in the documented order.
- Firewall initialization succeeds or degrades gracefully.
- Proxy certificates are installed when present.
- Package manager proxy configuration is applied when required.
- User dotfiles are linked successfully.
- Skills are available to the agent.
- The requested runtime process starts successfully.
