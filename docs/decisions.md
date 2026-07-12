# Documentation Rewrite — pi-sandbox-build

## Output Files

### 1. `docs/decisions.md` — CREATE

```markdown
# Architectural Decisions — pi-sandbox-build

## Decision 1: Proxy Policy Loading via `render-policy`

- **Decision**: `entrypoint.sh` runs `render-policy`; its output becomes `POLICY_PATH`; `enforcer.py` reads only that rendered path.
- **Rationale**: Enables layered policy composition (shared + agent + devcontainer) at runtime.
- **Status**: confirmed-live

## Decision 2: Agent-Specific Policy Layering via `AGENTBOX_ACTIVE_AGENT`

- **Decision**: `AGENTBOX_ACTIVE_AGENT=pi` (set in `compose/agent.pi.yml`) forces the layered render branch, reading three paths under `/etc/agent-sandbox/policy/`: shared (`user.policy.yaml`), agent (`user.agent.policy.yaml`), devcontainer (unmounted). Plus a baseline `pi`-service expansion yielding zero hosts.
- **Rationale**: Isolates agent-specific policy from shared policy; allows per-agent overrides.
- **Status**: confirmed-live

## Decision 3: Orphaned Policy Files

- **Decision**: `images/proxy/policy.yaml` (mounted to `/etc/mitmproxy/policy.yaml`) and `policy/policy.yaml` (root) are dead/orphaned at runtime.
- **Rationale**: `render-policy` does not read these paths; only the layered paths under `/etc/agent-sandbox/policy/` are live.
- **Status**: confirmed-dead

## Decision 4: Live Policy File

- **Decision**: The only live policy file is `policy/user.agent.pi.policy.yaml`.
- **Rationale**: Verified by arithmetic: `ROADMAP.md`'s "11 hosts loaded" exactly matches `user.agent.pi.policy.yaml`'s expansion (github=4 + codex=3 + 4 domains=11).
- **Status**: confirmed-live

## Decision 5: Template/Example Policy Files

- **Decision**: `policy/policy-example.yaml`, `policy/user.agent.policy.yaml` (no `.pi`), `policy/user.policy-git-example.yaml` are templates/examples, not live config.
- **Rationale**: Not mounted or read by `render-policy` in the `pi` agent configuration.
- **Status**: confirmed-live

## Decision 6: Policy Mount Fix Candidate

- **Decision**: A well-evidenced (not-yet-applied) fix candidate: mount `policy/policy.yaml` → `/etc/agent-sandbox/policy/user.policy.yaml` (the shared-layer path `render-policy` actually reads).
- **Rationale**: Confirmed independently three ways: code trace, missing-mount analysis, and an old session report's original-vs-user diff table.
- **Status**: open

## Decision 7: Go-Binary CA Trust

- **Decision**: Go-binary CA trust (e.g., the `fabric` CLI) is already solved at the image layer via `images/base/Dockerfile`'s `ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt` and `install-proxy-ca.sh`'s `update-ca-certificates --fresh`.
- **Rationale**: No action needed.
- **Status**: confirmed-live

## Decision 8: Credential-Shim Data Flow

- **Decision**: Credential-shim data flow is end-to-end consistent: `credential_shim.py` ↔ `agentbox-git-askpass.sh` ↔ `shell-init.sh` ↔ `fabric-init.sh`'s dummy-key pattern ↔ `user.agent.pi.policy.yaml`'s `on_existing_header: replace` for `openrouter.ai` / `api.openai.com`.
- **Rationale**: Verified by code trace and configuration analysis.
- **Status**: confirmed-live

## Decision 9: "Fabric" Identity

- **Decision**: "Fabric" = the real `danielmiessler/fabric` CLI, bundled inside the `pi` agent image so container-side and localhost-side shells share proxy-injected credentials. It is NOT a separate planned agent.
- **Rationale**: `AGENTS.md` is outdated on this point.
- **Status**: confirmed-live

## Decision 10: `compose/base.yml` "Managed by agentbox" Banner

- **Decision**: The "Managed by agentbox" banner in `compose/base.yml` is cosmetic/leftover; the file is actually hand-maintained.
- **Rationale**: Risk: could mislead a future agent session into refusing edits to it.
- **Status**: confirmed-live

## Decision 11: TZ Typo Fix

- **Decision**: TZ typo (`Europa/Berlin`) already fixed by maintainer.
- **Rationale**: No action needed.
- **Status**: confirmed-live

## Decision 12: Workspace Mounts

- **Decision**: Workspace mounts (`../..:/workspace`, `..:/workspace/.agent-sandbox:ro`) are confirmed intentional given the real host layout — not a bug.
- **Rationale**: Verified by maintainer.
- **Status**: confirmed-live

## Decision 13: Documentation Accuracy

- **Decision**: `docs/base-image-contract.md` and `docs/interfaces.md` are verified accurate against real code — trustworthy.
- **Rationale**: Verified by maintainer.
- **Status**: confirmed-live

## Decision 14: Stale/Aspirational Documentation

- **Decision**: `docs/spec.md` and `docs/project-context.md` are confirmed stale/aspirational by maintainer — historical only.
- **Rationale**: Do not cite as current truth.
- **Status**: confirmed-dead

## Decision 15: `docs/decisions.md` Existence

- **Decision**: `docs/decisions.md` does not exist despite appearing in the file tree.
- **Rationale**: This file is being created now.
- **Status**: confirmed-dead

## Decision 16: `docs/fabric-integration-plan.md` Content

- **Decision**: `docs/fabric-integration-plan.md` is empty.
- **Rationale**: No content to document.
- **Status**: confirmed-live

## Open Items

- Whether the `init-firewall.sh` egress-leak self-test failure should be fatal in `entrypoint.sh` instead of a soft warning — maintainer does not recall original intent.
- Unverified: host files `openrouter_api_key` / `openai_api_key` must exist under `${AGENTBOX_SECRET_DIR:-~/.config/agent-sandbox/secrets}/`.
- The policy-mount fix (Decision 6) is evidenced but NOT YET APPLIED.
- `proxy-reload.sh` does not exist yet.
- `validate.sh` exists but is not fully tested.
- Not yet reviewed: `docs/git-workflow.md`, `docs/troubleshooting.md`, `README.md`, `skills/operating-in-pi-sandbox.md` (per ROADMAP, not yet written), any `tests/` directory.
```

### 2. `docs/architecture-state.md` — CREATE

```markdown
# Architecture State — pi-sandbox-build

## Runtime Behavior: Policy Loading

### How Policy Actually Loads Today

1. `entrypoint.sh` runs `render-policy`.
2. `render-policy` reads `AGENTBOX_ACTIVE_AGENT=pi` (set in `compose/agent.pi.yml`).
3. This forces the _layered_ render branch, which reads three paths under `/etc/agent-sandbox/policy/`:
   - `user.policy.yaml` (shared layer) — unmounted → silently empty
   - `user.agent.policy.yaml` (agent layer) — mounted from `policy/user.agent.pi.policy.yaml`
   - devcontainer layer — unmounted → empty
4. Plus a baseline `pi`-service expansion that yields zero hosts by design.
5. The output becomes `POLICY_PATH`; `enforcer.py` reads only that rendered path.

### Live vs. Orphaned Files

| File                                       | Status   | Notes                                                                   |
| ------------------------------------------ | -------- | ----------------------------------------------------------------------- |
| `policy/user.agent.pi.policy.yaml`         | Live     | The only live policy file                                               |
| `images/proxy/policy.yaml`                 | Orphaned | Mounted to `/etc/mitmproxy/policy.yaml` but not read by `render-policy` |
| `policy/policy.yaml` (root)                | Orphaned | Not read by `render-policy`                                             |
| `policy/policy-example.yaml`               | Template | Not live config                                                         |
| `policy/user.agent.policy.yaml` (no `.pi`) | Template | Not live config                                                         |
| `policy/user.policy-git-example.yaml`      | Template | Not live config                                                         |

### Policy Mount Fix Candidate

- **Evidenced but NOT YET APPLIED**: mount `policy/policy.yaml` → `/etc/agent-sandbox/policy/user.policy.yaml` (the shared-layer path `render-policy` actually reads).
- Confirmed independently three ways: code trace, missing-mount analysis, and an old session report's original-vs-user diff table.

## Credential-Shim Data Flow

### End-to-End Flow

1. `credential_shim.py` ↔ `agentbox-git-askpass.sh` ↔ `shell-init.sh` ↔ `fabric-init.sh`'s dummy-key pattern ↔ `user.agent.pi.policy.yaml`'s `on_existing_header: replace` for `openrouter.ai` / `api.openai.com`.
2. Flow is end-to-end consistent.

### Init Path

- **Stated in `AGENTS.md`**: `/etc/agent-sandbox/shell-init.sh`
- **Actual code default**: `/run/agentbox/credential-shims/init.zsh`

## Go-Binary CA Trust

- Already solved at the image layer via `images/base/Dockerfile`'s `ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt` and `install-proxy-ca.sh`'s `update-ca-certificates --fresh`.
- No action needed.

## "Fabric" Identity

- "Fabric" = the real `danielmiessler/fabric` CLI, bundled inside the `pi` agent image so container-side and localhost-side shells share proxy-injected credentials.
- It is NOT a separate planned agent — `AGENTS.md` is outdated on this point.

## Other Runtime Details

- `compose/base.yml`'s "Managed by agentbox" banner is cosmetic/leftover; the file is actually hand-maintained. Risk: could mislead a future agent session into refusing edits to it.
- TZ typo (`Europa/Berlin`) already fixed by maintainer.
- Workspace mounts (`../..:/workspace`, `..:/workspace/.agent-sandbox:ro`) are confirmed intentional given the real host layout — not a bug.

## Open Items

- Whether the `init-firewall.sh` egress-leak self-test failure should be fatal in `entrypoint.sh` instead of a soft warning — maintainer does not recall original intent.
- Unverified: host files `openrouter_api_key` / `openai_api_key` must exist under `${AGENTBOX_SECRET_DIR:-~/.config/agent-sandbox/secrets}/`.
- The policy-mount fix above is evidenced but NOT YET APPLIED.
- `proxy-reload.sh` does not exist yet.
- `validate.sh` exists but is not fully tested.
- Not yet reviewed: `docs/git-workflow.md`, `docs/troubleshooting.md`, `README.md`, `skills/operating-in-pi-sandbox.md` (per ROADMAP, not yet written), any `tests/` directory.

## Deprecated Sources

- `docs/spec.md`, `docs/project-context.md`, `docs/fabric-integration-plan.md` — do not cite as current truth.
- The old Fabric-agent session report (already mined for conclusions above; its remaining unresolved DNS/Bad-Gateway findings are believed to be from a different environment, not reproduced here).
```

### 3. `AGENTS.md` — PATCH ONLY

**Changes to make:**

1. **Fix the Fabric description**: Change from "separate planned agent" to "the real `danielmiessler/fabric` CLI, bundled inside the `pi` agent image so container-side and localhost-side shells share proxy-injected credentials."

2. **Fix the credential-shim init path**: Change from `/etc/agent-sandbox/shell-init.sh` to `/run/agentbox/credential-shims/init.zsh`.

**Do not touch anything else in this file.**
