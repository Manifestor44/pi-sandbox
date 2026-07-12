# Pi Sandbox Build — Working Spec v0.1

## Goal

Build a **single-agent sandbox** (`pi-code-agent`) that is:

- easy to understand
- fast to assemble from the CLI
- reproducible
- minimally coupled to upstream
- small enough to debug without reverse engineering the full framework

## What the upstream repo is telling us

The maintainer repo is not “just Dockerfiles.” It is a layered system with:

- Go CLI
- image layers
- templates
- generated runtime files
- proxy enforcement
- tests and docs

The repo guidance says current behavior should be read in this order: `internal/` and `images/` first, then tests, then docs. It also says generated runtime files live under `.agent-sandbox/`, while templates are the source of truth for generated files. New agent support normally touches runtime code, image directories, templates, docs, and workflows.

The sandbox itself is deliberately locked down: outbound traffic goes through a proxy, direct outbound is blocked, and the read-only `.agent-sandbox/` directory is where the effective runtime constraints are described.

## Main recommendation

Do **not** rebuild the full upstream framework.

Use a **single-agent vertical slice**:

`spec -> compose -> base image -> proxy -> agent image -> validation`

That gives you control without recreating all upstream generality.

## Better options than “clone everything and prune later”

### Option A — Full fork, minimal edits

Clone the repo and only change agent/OS settings.

- Pro: closest to upstream
- Con: highest reverse-engineering burden
- Con: you keep carrying unused complexity

### Option B — From-scratch single-agent slice

Build only the parts needed for `pi-code-agent`.

- Pro: simplest mental model
- Pro: best for learning
- Con: you must define your own contract

### Option C — Hybrid vendor model

Keep the upstream repo as a reference/vendor, but create a thin local project that consumes only selected patterns.

- Pro: best balance
- Pro: avoids blind copying
- Pro: easier to evolve
- Con: requires discipline about what is “borrowed” vs “owned”

## Recommended choice

**Option C**.

Keep the upstream repo as a reference implementation, but define your own minimal project spec and generate only the artifacts you actually need.

## Minimum architecture for `pi-code-agent`

### 1. Spec layer

A small source-of-truth file that defines:

- agent name
- base image
- proxy policy
- mounts
- env
- shell entrypoints
- validation commands
- optional skills

### 2. Compose layer

One compose stack only, unless a second stack is strictly needed.

### 3. Image layer

Keep only:

- base image
- proxy image
- one agent image

### 4. Policy layer

Keep policy explicit and narrow.

Do not customize proxy internals unless policy rendering or enforcement truly requires it.

### 5. Validation layer

A few concrete checks:

- container starts
- proxy works
- allowed outbound works
- blocked outbound is blocked
- agent shell loads correctly
- skill file is visible where expected

## Mind map

```text
pi-sandbox-build
├── contract
│   ├── single-agent goal
│   ├── reproducibility target
│   └── validation rules
├── runtime
│   ├── compose
│   ├── pod or no pod
│   ├── env
│   └── mounts
├── images
│   ├── base
│   ├── proxy
│   └── pi agent
├── policy
│   ├── allowed hosts
│   ├── credential behavior
│   └── request rewriting
├── skills
│   ├── local skill for environment
│   └── upstream SKILL.md adaptation
├── automation
│   ├── build scripts
│   ├── start/stop scripts
│   └── validation scripts
└── docs
    ├── source of truth
    ├── runbook
    └── troubleshooting notes
```

## Working principle

Use the smallest artifact that can prove the next assumption.

That means:

1. make the agent start
2. make the proxy policy work
3. make one skill load
4. only then expand the system

## What I would not do yet

- full Go CLI recreation
- multi-agent registry
- generic template engine
- custom abstraction layers for every image
- premature pod orchestration if compose alone is enough
- proxy code changes before policy and compose are exhausted

## Why the proxy feels hard

That is expected.

The proxy is the security boundary, so it carries more complexity than the agent image. The upstream repo treats proxy enforcement as security-critical and keeps it separate from the base image and agent image layers.

## Task split

### Task 1 — Define the contract

Write a short spec for:

- one agent
- one compose flow
- one policy file
- one validation path

### Task 2 — Freeze the minimal runtime

Decide whether the canonical launcher is:

- `podman-compose`
- plain `podman`
- a small shell wrapper

### Task 3 — Extract the proxy boundary

Identify exactly which proxy behavior you need:

- allowlist only
- credential injection
- request rewriting
- service catalog mapping

### Task 4 — Build one end-to-end slice

Get `pi-code-agent` running with the smallest usable policy.

### Task 5 — Expand only if blocked

Add pod orchestration, extra scripts, or templates only when the slice proves insufficient.

## Open decisions to validate

1. Is this strictly a **single-agent** project, or should the structure stay ready for more agents later?
2. Do you need **upstream-equivalent proxy behavior**, or only the minimum policy enforcement required for your environment?
3. Should **podman-compose** remain the canonical workflow, or is a plain script-driven flow acceptable?
4. Do you want the spec optimized for **your machine only**, or for later reuse by another person?

## Current working assumption

The best path is a **spec-driven single-agent sandbox** with a thin shell-based build flow and only the proxy parts you truly need.

Everything else stays deferred until a concrete need appears.

## Base Image Distribution

### Decision

Use the upstream Debian Bookworm base image.

### Rationale

Pi Sandbox follows the upstream runtime implementation whenever possible.

Maintaining the same base distribution:

- minimizes divergence,
- simplifies debugging,
- reduces maintenance,
- allows direct comparison with upstream behavior.

The host operating system is independent from the container operating system.
