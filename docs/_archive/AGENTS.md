# AGENTS.md

> Instructions for AI coding agents working on the Pi Sandbox repository.

## Project Overview

Pi Sandbox is a locked-down local sandbox for running AI coding agents with network
egress policy enforcement and filesystem isolation. It uses Podman (rootless) and
a mitmproxy sidecar for traffic control.

**Current agent:** Pi (`@earendil-works/pi-coding-agent`)
Current tools: (not installed) Fabric CLI (`@danielmiessler/Fabric`) # Bundled inside the pi agent image so container-side and localhost-side shells share proxy-injected credentials.

## Repository Layout

.
├── compose/ # 4-layer podman-compose files
├── images/ # Container images (base, proxy, agents/)
├── policy/ # Network allowlist YAML files (layered)
├── scripts/ # Lifecycle scripts (build, up, down, shell, logs, etc.)
├── skills/ # Agent operational knowledge files
├── stacks/ # Language stack installers (go, node, python, rust)
├── credential-shims/ # Git credential shims
├── docs/ # Architecture, contracts, troubleshooting
├── examples/ # Example policies
├── README.md
├── AGENTS.md # This file
└── LICENSE

## Key Architectural Decisions

1. **Podman, not Docker** — rootless, no daemon. Use `podman` and `podman-compose` directly.
2. **4-layer compose** — `base.yml` + `agent.<name>.yml` + `user.override.yml` + `user.agent.<name>.override.yml`.
3. **Layered policy** — `default.yaml` + `user.yaml` + `<agent>.yaml` + `user.agent.<name>.policy.yaml`.
4. **Proxy-side secrets** — API keys live on the host, injected by the proxy. Agent container never sees raw keys.
5. **iptables firewall** — blocks all direct outbound; all traffic must go through the proxy sidecar.
6. **No Go CLI** — shell scripts only. No templates. Direct compose files.
7. **Single machine, single developer** — not designed for multi-tenant or remote use.

## Working Conventions

### Code style

- Shell scripts: `#!/usr/bin/env bash`, `set -euo pipefail`, meaningful `echo` messages.
- YAML: 2-space indent, no tabs.
- Markdown: GitHub-flavored, max 100 char line width where practical.

### Before making changes

1. Read the relevant `docs/contracts/*.md` to understand the contract you're modifying.
2. Check `skills/operating-in-pi-sandbox.md` for runtime constraints.
3. Verify the sandbox is in a clean state: `./scripts/down.sh` then `./scripts/up.sh`.

### When adding a new agent

1. Create `images/agents/<name>/` with a `Dockerfile` extending `agent-sandbox-base:local`.
2. Create `compose/agent.<name>.yml` with the service definition.
3. Create `policy/<name>.yaml` with agent-specific network allowlist.
4. Create `policy/user.agent.<name>.policy.yaml` for user overrides.
5. Create `compose/user.agent.<name>.override.yml` for user+agent overrides.
6. Update `scripts/build.sh` to handle the new agent (both pre-target case and main case).
7. Add the agent to the README and docs.

### Testing

- After any change to compose/policy/images, rebuild and run `./scripts/validate.sh`.
- After policy changes, reload with `./scripts/proxy-reload.sh` (or `podman kill --signal=HUP`).
- The pi-agent has NOT been fully tested yet. Treat it as functional-but-unverified.

### Git workflow

- `main` — stable, always buildable
- `dev` — integration branch
- `feature/<topic>` — individual features
- `fix/<topic>` — bug fixes
- Squash-merge to `main` with conventional commit messages.
- Tag releases as `v0.1.0`, `v0.2.0`, etc.

### Critical learnings (do not violate)

- GitHub repo `repos:` entries are case-sensitive — lowercase both sides.
- SIGHUP is the only safe signal for proxy reload (mitmproxy reserves SIGINT/SIGTERM).
- `http2=false` is required on the proxy (gh CLI compat).
- Base image `docker run --rm` hangs — entrypoint runs firewall. Use `RUN` in Dockerfile or `--entrypoint ""` for probes.
- Policy `query.exact.<name>` must be a list, not a bare string.

## What NOT to do

- Do not add Docker support. Podman only.
- Do not add a Go CLI. Shell scripts only.
- Do not add devcontainer mode.
- Do not add AI co-authors to commit messages.
- Do not disable TLS verification or bypass the proxy.
- Do not store secrets in the agent container.
- Do not optimize or modernize code solely because a newer pattern exists.
