## Batch 4 — Final Batch Acknowledged

**Files received:**

| #   | File                           | Type             | Key New Context                                                               |
| --- | ------------------------------ | ---------------- | ----------------------------------------------------------------------------- |
| 1   | `stacks/go.sh`                 | Stack installer  | Go 1.26.1, multi-arch, SHA256 verify                                          |
| 2   | `stacks/node.sh`               | Stack installer  | Node 22, NodeSource + GPG                                                     |
| 3   | `stacks/python.sh`             | Stack installer  | Python 3 from apt, `.local/bin`                                               |
| 4   | `stacks/rust.sh`               | Stack installer  | Rust via rustup, multi-arch                                                   |
| 5   | `credential-shims/git-askpass` | Shim             | `AGENTBOX_GIT_FAKE_USERNAME`, `AGENTBOX_GIT_FAKE_PASSWORD`                    |
| 6   | `build.sh`                     | Build script     | Multi-agent template (claude/copilot/codex/gemini/factory/opencode/pi/hermes) |
| 7   | `build-release-artifacts.bash` | Go release       | Cross-compile darwin/linux, amd64/arm64                                       |
| 8   | `test-github-api-policy.bash`  | Integration test | Real proxy policy validation                                                  |

---

# Pi Sandbox — Consolidated Specification (v1.0)

> **Status:** Specification complete. Implementation 80% complete. Pending: lifecycle scripts, Pi-specific docs, repo layout.

## 1. Project Identity

**Name:** Pi Sandbox
**Purpose:** Reproducible, local AI development environment for `pi-code-agent` (`@mariozechner/pi-coding-agent`).
**Approach:** Hybrid — consume selected patterns from upstream Agent Sandbox, but build a thin local project.
**Constraints:**

- Single agent (pi-code-agent only)
- Single machine, single developer
- Podman-based (not Docker)
- No Go CLI (shell scripts)
- No templates (direct compose files)
- No devcontainer mode

## 2. Final Architecture

```
/opt/pi-sandbox/                          # Repo root
├── docs/
│   ├── architecture.md                   # High-level design
│   ├── repo-layout.md                    # THIS FILE
│   ├── contracts/
│   │   ├── base-image-contract.md
│   │   ├── base-runtime-contract.md
│   │   ├── compose-contract.md
│   │   ├── proxy-contract.md
│   │   ├── policy-contract.md
│   │   └── pi-agent-contract.md
│   ├── troubleshooting.md
│   └── stacks/
├── compose/
│   ├── base.yml                          # Layer 1: shared (proxy + networks)
│   ├── agent.pi.yml                      # Layer 2: pi-specific
│   ├── user.agent.pi.override.yml        # Layer 3: user/agent overrides
│   └── user.override.yml                 # Layer 4: user customizations
├── images/
│   ├── base/                             # Common runtime (Debian Bookworm)
│   ├── proxy/                            # mitmproxy + enforcer
│   └── agents/pi/                        # pi-code-agent
├── policy/
│   ├── default.yaml                      # Baseline (active agent)
│   ├── user.yaml                         # Shared user policy
│   └── pi.yaml                           # Pi-specific
├── scripts/
│   ├── build.sh                          # Build all (or specific) images
│   ├── up.sh                             # podman-compose up
│   ├── down.sh                           # podman-compose down
│   ├── shell.sh                          # podman exec into pi
│   ├── logs.sh                           # podman logs
│   ├── validate.sh                       # Smoke test
│   ├── proxy-reload.sh                   # SIGHUP proxy
│   ├── policy-config.sh                  # Show public policy
│   └── compose-restart.sh                # Restart a service
├── skills/
│   └── operating-in-pi-sandbox.md        # Agent operational knowledge
├── stacks/                               # Language stack installers
│   ├── go.sh
│   ├── node.sh
│   ├── python.sh
│   └── rust.sh
├── examples/                             # Example policies
├── README.md
└── LICENSE
```

**Runtime topology:**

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

## 3. Easiest Deployment Method (User's Environment)

**Environment:** Linux + Podman (rootless)
**Goal:** Minimal commands to get a working pi sandbox

### Path A: One-shot (recommended)

```bash
# 1. Clone or navigate to repo
cd /opt/pi-sandbox

# 2. Build (one time, ~5 min)
./scripts/build.sh

# 3. Run
./scripts/up.sh

# 4. Attach
./scripts/shell.sh

# Inside the container:
pi
```

### Path B: With language stacks

```bash
STACKS="python,node" ./scripts/build.sh
./scripts/up.sh
./scripts/shell.sh
```

### Lifecycle commands

| Command                     | Action                 |
| --------------------------- | ---------------------- |
| `./scripts/build.sh`        | Build all 3 images     |
| `./scripts/build.sh base`   | Build only base image  |
| `./scripts/build.sh pi`     | Build only pi image    |
| `./scripts/up.sh`           | Start the stack        |
| `./scripts/down.sh`         | Stop and remove        |
| `./scripts/shell.sh`        | Attach to pi container |
| `./scripts/logs.sh`         | View all logs          |
| `./scripts/logs.sh proxy`   | View only proxy logs   |
| `./scripts/validate.sh`     | Run smoke tests        |
| `./scripts/proxy-reload.sh` | Reload policy (SIGHUP) |

### Podman vs Docker adaptations

The upstream `build.sh` uses `docker build`. For Podman, two options:

1. **Shell alias (simplest):**

   ```bash
   alias docker=podman
   ```

2. **Wrapper script (recommended for the repo):**
   ```bash
   #!/bin/bash
   # scripts/podman-build.sh
   exec podman build "$@"
   ```
   Then `./scripts/build.sh` calls `podman build` directly.

The compose files work with `podman-compose` out of the box.

## 4. Key Contracts (Consolidated)

### 4.1 Base Image Contract

**Responsibilities:**

- Debian Bookworm rootfs
- Common dev tools: git, curl, jq, yq, ca-certificates
- Non-root user `dev` (uid 501)
- Firewall init script (`init-firewall.sh`)
- Proxy CA install script
- APT proxy config
- Dotfiles symlink script
- Skills symlink script
- Path helpers (`path-helpers.sh`)
- Shell init (`/etc/agent-sandbox/shell-init.sh`)
- zsh-primary; `/etc/zsh/zshrc` sources shell-init.sh (survives user zshrc replacement)
- System gitconfig (SSH→HTTPS rewrite)
- System zshrc
- Credential shim init: `AGENTBOX_CREDENTIAL_SHIM_INIT_PATH=/etc/agent-sandbox/shell-init.sh`

**Runtime init phases (in order):**

1. `init-firewall.sh` — iptables gatekeeper
2. `install-proxy-ca.sh` — trust mitmproxy CA
3. `configure-apt-proxy.sh` — APT through proxy
4. `link-dotfiles.sh` — `~/.dotfiles` → `$HOME` symlinks (prune `.git`, skip `.config/agent-sandbox`)
5. `link-skills.sh` — `.agents/skills` + `.claude/skills` → `~/.config/agent-sandbox/skills/`
6. `shell-init.sh` — sourced by zsh (PATH, env, helper hooks)
7. Handoff to `pi` (or `$@`)

### 4.2 Proxy Contract

**Image:** `agent-sandbox-proxy` (extends `mitmproxy/mitmproxy`)
**Port:** 8080
**Health check:** `nc -z localhost 8080`
**Required mode:** `--set http2=false` (gh CLI compat)
**Required env for agent container:** `GODEBUG=http2client=0`

**Components:**

- `enforcer.py` — request matcher (CONNECT fast-path + request-phase MITM)
- `policy_matcher.py` — canonical host/rule/transform IR
- `credential_shim.py` — placeholder credential replacement
- `policy_injection.py` — request transform staging
- `secret_resolver.py` — file-backed secret reads (O_NOFOLLOW, lstat, fstat)
- `service_catalog.py` — `services:` → host/rule/transform IR
- `render-policy` — `python3` script, emits `/run/agentbox/policy.yaml`

**Enforcement phases:**

| Match type                           | Phase   | Visibility          |
| ------------------------------------ | ------- | ------------------- |
| Host-only `domains:`                 | CONNECT | Pre-TLS, fast path  |
| `services:` w/ `auth` or transforms  | Request | Post-TLS, full MITM |
| Rule with `methods`, `path`, `query` | Request | Post-TLS            |

**Hot reload:** SIGHUP → addon re-runs `render-policy` → validates → atomic swap. Bad reload keeps last-known-good matcher; logs `{"type":"reload","action":"rejected","error":...}`.

**Public policy view:** `/run/agentbox/policy.yaml` (sanitized, no secrets, no `replace` markers).

**Known limitations:**

- HTTP/2 disabled
- No response transforms
- No header matching (m14 trust boundary)
- No body inspection

### 4.3 Policy Contract

**File locations (layered, merge order):**

1. `policy/baseline.yaml` — shipped with image (active agent)
2. `policy/shared.yaml` — user-shared across agents
3. `policy/pi.yaml` — pi-specific
4. `policy/extra/*.yaml` — additional layers

**Service entry format:**

```yaml
services:
  - name: github
    readonly: true # or false
    repos: [owner/repo] # optional, case-sensitive (lowercase on both sides)
    surfaces: [api, git] # optional
```

**Domain entry format:**

```yaml
domains:
  - host: api.example.com
    rules:
      - schemes: [https]
        methods: [GET]
        path:
          prefix: /v1/public/
        query:
          exact:
            api-version: ["2024-01-01"]
```

**Transform types:**

- `bearer` — `Authorization: Bearer <secret>`
- `basic` — `Authorization: Basic <secret>`
- `raw` — full header value is the secret (e.g., `x-api-key: <secret>`)

**Credential shim (renderer-owned only):**

- `git-askpass` — emits `GIT_ASKPASS`, `AGENTBOX_GIT_FAKE_USERNAME`, `AGENTBOX_GIT_FAKE_PASSWORD`
- `env` (m17) — generic env-var shim for provider API keys
- Authored top-level `credential_shim:` is **rejected**

**Merge semantics:** `merge_mode: replace` on a host record discards prior same-host records.

### 4.4 Pi Agent Contract

**Provider-agnostic:** Pi supports OpenAI, Anthropic, Google, Mistral. User adds the appropriate `service` to their policy.

**Auth flows:**

- API key (env var) — see m17 (future)
- OAuth (device code)

**Persistent state:** `~/.pi` (config dir, history)

- Mount: `./volumes/pi:/home/dev/.pi`

**Image:** `agent-sandbox-pi:local` (extends `agent-sandbox-base:local`)
**Install:** `npm install -g @mariozechner/pi-coding-agent`
**Version pin:** `PI_VERSION=latest` (override with build arg)

**No permission system:** Pi always runs in "yolo" mode (auto-approve). No `--dangerously-skip-permissions` flag needed.

**Required proxy domains for Pi core (no provider):**

- `registry.npmjs.org` (npm install)
- `github.com`, `api.github.com` (if installing from GitHub)

User adds provider-specific domains (e.g., `api.anthropic.com`).

## 5. Implementation Status

| Component                                 | Status                  | Notes                                          |
| ----------------------------------------- | ----------------------- | ---------------------------------------------- |
| Base image                                | ✅ Complete             | Batches 2–3                                    |
| Base runtime                              | ✅ Complete             | 6-phase entrypoint                             |
| Proxy image                               | ✅ Complete             | Batches 4–5                                    |
| Proxy enforcement                         | ✅ Complete             | m3.3 done, m14 SIGHUP reload                   |
| Policy (file format)                      | ✅ Complete             | m14 layered merge                              |
| Policy (docs)                             | ✅ Complete             | `docs/policy/schema.md`                        |
| Pi agent image                            | ✅ Complete             | Batch 5                                        |
| Compose (4 layers)                        | ✅ Complete             | Batches 5–6                                    |
| Stacks scripts                            | ✅ Template provided    | Batch 4                                        |
| Credential shim                           | ✅ Template provided    | Batch 4                                        |
| `build.sh` (template)                     | ✅ Multi-agent provided | Batch 4 (needs Pi-only trim)                   |
| **Lifecycle scripts**                     | ❌ **Missing**          | up.sh, down.sh, shell.sh, logs.sh, validate.sh |
| **`scripts/build.sh`**                    | ❌ **Missing**          | Pi-only version                                |
| **`scripts/proxy-reload.sh`**             | ❌ **Missing**          | SIGHUP wrapper                                 |
| **Pi-specific docs**                      | ⚠️ Partial              | Need to adapt upstream `docs/agents/pi.md`     |
| **Pi-specific SKILL.md**                  | ❌ **Missing**          | Adapt `operating-in-agent-sandbox`             |
| **Main README**                           | ❌ **Missing**          | Pi-specific                                    |
| **`docs/repo-layout.md`**                 | ❌ **Missing**          | See section 2 above                            |
| **`docs/troubleshooting.md`**             | ❌ **Missing**          | Adapt upstream                                 |
| **`docs/contracts/proxy-contract.md`**    | ❌ **Missing**          | See section 4.2                                |
| **`docs/contracts/policy-contract.md`**   | ❌ **Missing**          | See section 4.3                                |
| **`docs/contracts/pi-agent-contract.md`** | ❌ **Missing**          | See section 4.4                                |
| **m17 provider API-key**                  | ❌ Deferred             | Future milestone                               |
| **m20 host credential service**           | ❌ Deferred             | Not needed for pi basic                        |
| **m18–m19**                               | ❌ Deferred             | Not needed for pi basic                        |

## 6. Pending Work — Priority Order

### Phase 1: Run (minimum viable)

1. Create `scripts/build.sh` (Pi-only trim of upstream)
2. Create `scripts/up.sh`, `scripts/down.sh`, `scripts/shell.sh`, `scripts/logs.sh`
3. Create `scripts/validate.sh` (smoke test)
4. Test full flow: build → up → shell → `pi` → down

### Phase 2: Document

5. Create `README.md` (Pi-specific)
6. Create `docs/agents/pi.md` (adapted from upstream)
7. Create `docs/troubleshooting.md` (adapted)
8. Create `skills/operating-in-pi-sandbox.md` (adapt from `operating-in-agent-sandbox`)

### Phase 3: Contracts

9. Create `docs/contracts/proxy-contract.md`
10. Create `docs/contracts/policy-contract.md`
11. Create `docs/contracts/pi-agent-contract.md`
12. Update `docs/architecture.md` with Pi Sandbox adaptations

### Phase 4: Polish (optional)

13. Stacks scripts (copy from upstream as-is)
14. `scripts/proxy-reload.sh`
15. `scripts/policy-config.sh`
16. `scripts/compose-restart.sh`
17. Example policies (Pi-specific)

## 7. Critical Learnings (from upstream)

These are non-obvious and must be respected:

1. **GitHub repo `repos: [Owner/Repo]` is case-sensitive** — lowercase on both sides.
2. **SIGHUP for proxy reload** — `mitmproxy` reserves SIGINT/SIGTERM; install SIGHUP handler in addon via `loop.add_signal_handler`.
3. **`asyncio.Event.set()` not safe from worker thread** — use `threading.Event` + `loop.run_in_executor()`.
4. **`urllib` honors `no_proxy` for loopback** — tests need raw-socket client.
5. **Base image `docker run --rm` hangs** — entrypoint runs firewall (needs NET_ADMIN + proxy sidecar). For probes: use `RUN` in Dockerfile or `--entrypoint ""`.
6. **`SourceFileLoader.load_module()` deprecated** — use `spec_from_loader`.
7. **Policy strictness mismatch** — `PolicyMatcher.from_policy_path` requires `query.exact.<name>` as list; `render-policy` accepts bare string. Use strict form.
8. **For new agents, update BOTH the pre-target case AND main case in `build.sh`** — missing the pre-target case makes `./build.sh <agent>` silently build everything.
9. **Match upstream `ARG <AGENT>_VERSION` convention** — use `latest` as default sentinel; put install-source-specific handling in `RUN` block.
10. **Credential shim must be paired with proxy replacement** — fake env vars need `on_existing_header: replace` in the matching rule.
11. **Renderer-owned fields (`credential_shim`) need dual docs** — "rejected when authored" + "expected in rendered output when opted in".
12. **Drive example files from existing integration tests** — examples decoupled from tests drift silently.

## 8. Pi Sandbox Adaptations Summary

| Feature        | Upstream                                                          | Pi Sandbox                           |
| -------------- | ----------------------------------------------------------------- | ------------------------------------ |
| Agents         | 8 (claude, codex, copilot, gemini, factory, opencode, pi, hermes) | 1 (pi only)                          |
| CLI            | Go binary                                                         | Shell scripts                        |
| Templates      | `internal/embeddata/templates/`                                   | Direct compose files                 |
| Devcontainer   | Full (VS Code, JetBrains)                                         | Not supported                        |
| Runtime        | Docker + docker-compose                                           | Podman + podman-compose              |
| Target         | macOS (Colima), Linux                                             | Linux                                |
| Generated dir  | `.agent-sandbox/`                                                 | None (direct repo)                   |
| Compose layers | 4                                                                 | 4 (same)                             |
| Policy layers  | 4 (baseline, shared, agent, devcontainer)                         | 3 (baseline, shared, agent)          |
| Hot reload     | SIGHUP via Go CLI                                                 | SIGHUP via `scripts/proxy-reload.sh` |
| Build script   | `images/build.sh` (all agents)                                    | `scripts/build.sh` (pi only)         |

## 9. Quick-Start Cheat Sheet (User's Environment)

```bash
# One-time setup
sudo apt install podman podman-compose
git clone <pi-sandbox-repo> /opt/pi-sandbox
cd /opt/pi-sandbox

# Make scripts executable
chmod +x scripts/*.sh

# Build
./scripts/build.sh

# Run
./scripts/up.sh

# Use
./scripts/shell.sh
# Inside:
pi                  # start pi
exit                # leave container (container keeps running)

# Logs
./scripts/logs.sh            # all
./scripts/logs.sh proxy      # proxy only

# Stop
./scripts/down.sh
```

---

**This is the final consolidated specification.** All 32 files (across 4 batches) have been integrated. The specification is now self-contained and ready for implementation of the remaining 13 missing items in section 6.

**Recommended next action:** Create the Phase 1 lifecycle scripts (`build.sh`, `up.sh`, `down.sh`, `shell.sh`, `logs.sh`, `validate.sh`) — these are the minimum required to run the sandbox in the user's environment.
