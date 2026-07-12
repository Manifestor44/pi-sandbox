# Base Image Contract

**Status:** Draft v0.1

---

# Purpose

The Base Image provides the common runtime environment shared by all sandbox agents.

It defines the operating system, common tooling, runtime initialization, filesystem layout, and security baseline.

The Base Image does **not** contain agent-specific logic.

---

# Design Principles

## Shared Runtime

The Base Image contains functionality required by every agent image.

Agent-specific software is installed by derived images.

---

## Immutable Foundation

The Base Image is considered infrastructure.

User configuration is injected through bind mounts.

---

## Security First

The image provides a secure default runtime.

Security-sensitive files are owned by root.

The runtime executes as an unprivileged user.

---

## Layered

The image separates:

- operating system
- runtime utilities
- initialization
- language stacks
- user customization

---

# Responsibilities

The Base Image owns:

- operating system
- common CLI utilities
- Git
- runtime entrypoint
- runtime helper scripts
- shell initialization
- security baseline
- filesystem layout
- CA trust store
- optional language stack installation

It does **not** own:

- Pi agent installation
- proxy implementation
- policy definition
- user configuration

---

# Build Pipeline

```text
Debian
    │
    ▼
System Packages
    │
    ▼
Git
    │
    ▼
Runtime Files
    │
    ▼
Security Configuration
    │
    ▼
Optional Language Stacks
    │
    ▼
Ready Base Image
```

---

# Build Stages

## Git Builder

Purpose:

Build a modern Git version independently of the Debian release.

Produces:

- Git installation

Consumes:

- Git source archive

---

## yq Builder

Purpose:

Provide the canonical mikefarah/yq binary.

Produces:

- yq executable

Consumes:

- official yq image

---

## Base Runtime

Purpose:

Assemble the complete runtime.

Consumes:

- Git
- yq
- helper scripts
- runtime configuration

Produces:

- reusable sandbox base image

---

# Filesystem Layout

## Runtime

```text
/etc/agent-sandbox/
```

Contains:

- runtime helpers
- stack installers

---

## Skills

```text
/usr/local/share/agent-sandbox/skills/
```

Static image-provided skills.

---

## Executables

```text
/usr/local/bin/
```

Contains runtime helper scripts.

---

## Workspace

```text
/workspace
```

Primary project directory.

---

## History

```text
/commandhistory
```

Persistent shell history.

---

## User Home

```text
/home/dev
```

Runtime user environment.

---

# Runtime Components

The image provides:

- entrypoint
- firewall initialization
- proxy CA installation
- package manager proxy configuration
- dotfile linking
- skill linking
- shell initialization
- Git AskPass helper

Each component owns one responsibility.

---

# User Model

The runtime executes as a non-root user.

Root privileges are granted only through tightly scoped sudo rules.

The runtime follows the principle of least privilege.

---

# Security Model

Root owns:

- runtime configuration
- shell initialization
- runtime helper scripts
- skills

The runtime user owns:

- workspace
- shell history
- user configuration

The runtime user must not modify infrastructure.

---

# Environment

The Base Image defines the default runtime environment.

Examples include:

- LANG
- SHELL
- EDITOR
- SSL_CERT_FILE
- REQUESTS_CA_BUNDLE

Runtime-specific variables such as proxy configuration are injected by Compose.

---

# Language Stacks

Language runtimes are optional.

Stack installation is controlled during image build.

Supported stacks may include:

- Go
- Python
- Node.js
- Rust

The Base Image provides the installation mechanism.

Derived images decide which stacks are required.

---

# Interfaces

## Consumes

- helper scripts
- runtime configuration
- build arguments
- language stack definitions

---

## Produces

- reusable runtime image
- initialized shell environment
- secure filesystem layout
- runtime helper binaries

---

# Ownership Matrix

| Component      | Owns                   | Must Not Own         |
| -------------- | ---------------------- | -------------------- |
| Base Image     | Common runtime         | Agent implementation |
| Helper Scripts | Runtime initialization | Agent logic          |
| Runtime User   | Workspace              | Infrastructure       |
| Root           | Infrastructure         | User data            |

---

# Validation Criteria

The Base Image is considered valid when:

- The image builds successfully.
- Runtime helper scripts are installed.
- The non-root user is created.
- The workspace is writable.
- Security ownership matches the documented model.
- The entrypoint initializes the runtime successfully.
- A derived agent image can be built without modifying the Base Image.
