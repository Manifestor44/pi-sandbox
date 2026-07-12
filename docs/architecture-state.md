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
