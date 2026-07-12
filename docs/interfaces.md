# Interfaces

**Status:** Draft v0.1

---

# Purpose

This document defines the boundaries between components.

Each component exposes a small, stable interface and does not rely on the internal implementation of other components.

---

# System Overview

```text
Repository
│
├── Scripts
│      │
│      ▼
├── Compose
│      │
│      ├──────────────┐
│      ▼              ▼
│   Proxy         Pi Agent
│      │              │
│      ▼              ▼
│   Policy        Skills
```

---

# Repository → Scripts

## Repository provides

- project structure
- configuration files
- documentation

## Scripts consume

- compose files
- image definitions
- policy files

Scripts must never modify documentation.

---

# Scripts → Compose

## Scripts may

- build
- start
- stop
- restart
- inspect
- validate

Scripts must remain thin wrappers around `podman-compose`.

Compose owns runtime orchestration.

---

# Compose → Images

Compose defines:

- networking
- bind mounts
- environment variables
- restart policy
- container lifecycle

Compose does not install software.

---

# Base Image → Agent Image

The base image provides:

- operating system
- common packages
- shell environment
- entrypoint foundation

The agent image extends the base image with:

- agent installation
- agent configuration
- agent startup

---

# Compose → Proxy

Compose provides:

- network attachment
- mounted policy
- environment

The proxy exposes:

- HTTP proxy endpoint
- policy enforcement

Compose does not implement proxy logic.

---

# Proxy → Policy

The policy defines:

- allowed hosts
- optional services
- request rules

The proxy enforces the policy.

Policy contains no executable logic.

---

# Agent → Skills

The agent reads skills as operational documentation.

Skills define:

- environment conventions
- workflows
- repository conventions
- troubleshooting procedures

Skills never modify the runtime.

---

# Agent → Workspace

The workspace is writable.

The repository is the source of truth.

Generated files should remain inside the workspace unless explicitly committed.

---

# Documentation

Documentation defines expected behavior.

Documentation never depends on implementation details.

Implementation must follow documentation.

---

# Dependency Rules

```text
Scripts
    ↓
Compose
    ↓
Containers
    ↓
Proxy / Agent
    ↓
Policy / Skills
```

Dependencies only flow downward.

Lower layers must never invoke higher layers.

---

# Stability

The interfaces in this document are intended to remain stable throughout the lifetime of version 1.x.

Implementation may change as long as these interfaces remain unchanged.
