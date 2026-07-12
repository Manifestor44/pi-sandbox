# Architecture

**Project:** Pi Sandbox

**Status:** Draft v0.1

---

# Purpose

Pi Sandbox provides a reproducible, local AI development environment for a single coding agent (`pi-code-agent`) running inside an isolated Podman-based sandbox.

The project prioritizes:

- simplicity
- reproducibility
- transparency
- maintainability

over flexibility or support for multiple agents.

The sandbox is designed exclusively for one machine and one developer.

---

# Design Principles

## Single Responsibility

Each component has exactly one responsibility.

Examples:

- Compose orchestrates containers.
- The proxy enforces network policy.
- The agent executes work.
- Skills provide operational knowledge.
- Scripts automate lifecycle operations.

No component performs multiple unrelated tasks.

---

## Explicit Configuration

All configuration is stored as files inside the repository.

No hidden runtime configuration.

No generated configuration required for normal operation.

---

## Platform First

Prefer existing platform capabilities over custom software.

Examples:

- Podman
- podman-compose
- bind mounts
- Linux networking
- shell scripts

Avoid implementing features already provided by the operating system or container runtime.

---

## Minimal Surface Area

Every file must justify its existence.

New abstractions require a concrete problem they solve.

Future possibilities are not sufficient justification.

---

## Reproducibility

A fresh clone of the repository should be sufficient to recreate the complete sandbox.

The repository itself is the source of truth.

---

# High-Level Architecture

```text
Host
│
├── Repository
│
├── Compose
│
├── Scripts
│
└── Podman
      │
      ├── Proxy Container
      │
      └── Pi Agent Container
```

---

# Components

## Repository

Contains:

- configuration
- documentation
- scripts
- images
- policies
- skills

Acts as the canonical project state.

---

## Compose

Responsible only for:

- container lifecycle
- networking
- mounts
- environment variables

Compose contains no business logic.

---

## Base Image

Provides the common runtime environment.

Responsibilities include:

- shell
- common packages
- shared configuration
- entrypoint
- runtime initialization

Agent-specific behavior is excluded.

---

## Pi Agent Image

Provides only what is required to execute `pi-code-agent`.

Responsibilities:

- install agent
- agent configuration
- agent entrypoint

No infrastructure logic belongs here.

---

## Proxy

Acts as the network security boundary.

Responsibilities:

- outbound allowlist
- optional credential handling
- optional request rewriting

The proxy should be configured before it is modified.

Changes to proxy code require clear justification.

---

## Policy

Defines permitted network behavior.

Policy is declarative.

The proxy enforces policy but does not define it.

---

## Skills

Skills describe the operating environment to the AI agent.

They are documentation consumed by the agent rather than executable code.

They include:

- filesystem conventions
- host/container separation
- workspace layout
- operational procedures
- troubleshooting workflow
- project conventions

---

## Scripts

Scripts automate common lifecycle operations.

Typical responsibilities include:

- build
- start
- stop
- shell access
- logs
- validation

Scripts remain small wrappers around platform commands.

---

# Lifecycle

```text
Edit Configuration
        │
        ▼
Build Images
        │
        ▼
Start Sandbox
        │
        ▼
Validate Runtime
        │
        ▼
Use Agent
        │
        ▼
Stop Sandbox
```

Every stage must be independently repeatable.

---

# Source of Truth

| Component             | Source of Truth        |
| --------------------- | ---------------------- |
| Architecture          | `docs/architecture.md` |
| Decisions             | `docs/decisions.md`    |
| Runtime Configuration | Repository files       |
| Network Policy        | `policy/`              |
| Skills                | `skills/`              |
| Container Layout      | `compose/`             |
| Images                | `images/`              |

---

# Out of Scope (v1)

The following are intentionally excluded:

- multi-agent support
- runtime code generation
- template engines
- Go CLI
- plugin systems
- dynamic sandbox generation
- cloud deployment
- Kubernetes
- distributed execution
- automatic project scaffolding

These may be reconsidered only after a concrete requirement emerges.

---

# Validation Criteria

The architecture is considered complete when the following workflow succeeds without manual intervention:

1. Build the images.
2. Start the sandbox.
3. Verify proxy policy enforcement.
4. Enter the agent container.
5. Execute the agent.
6. Shut down the environment cleanly.

If these steps are reproducible, the architecture is considered valid.
