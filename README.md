# Pi Sandbox

A Pi-only, Podman-based workspace sandbox derived from [Agent Sandbox](https://github.com/mattolson/agent-sandbox). **Strict Mode** uses one shared agent/proxy runtime retargeted between registered host workspaces. `sandbox work` opens a separate [Work Mode](#work-mode-offline) session.

## Strict Mode boundaries

- The selected host workspace is writable at `/workspace`.
- Direct agent egress is blocked by an in-container firewall.
- Allowed HTTP/HTTPS traffic passes through a policy-enforcing proxy.
- Provider secrets remain in the proxy and are injected into matching requests.
- Compose and authored policy are visible to the agent read-only under `/etc/agent-sandbox/runtime/`.
- The sanitized effective policy is visible at `/run/agentbox/policy.yaml`.
- Pi state is shared across workspaces through the configured volumes and mounts.

The agent container fails startup if firewall initialization cannot establish its egress controls.

See [CONTEXT.md](CONTEXT.md) for the project vocabulary and [ADR 0001](docs/adr/0001-use-an-owned-pi-only-shared-runtime.md) for the deliberate divergence from upstream.

## Host layout

The default workflow assumes:

```text
~/Projects                       Workspace repositories
~/Projects/pi-sandbox-build      This sandbox repository
~/.local/share/pi                Pi agent data and user-managed mounts
~/.config/agent-sandbox/secrets  Proxy-only provider secrets
```

`~/Projects` may be a symlink. Registered paths preserve that readable form while duplicate and safety checks compare resolved paths.

Workspace registrations and active state live outside Git:

```text
${XDG_CONFIG_HOME:-~/.config}/pi-sandbox/workspaces
${XDG_STATE_HOME:-~/.local/state}/pi-sandbox/active-workspace
```

## Requirements

- Linux with rootless Podman
- `podman-compose`
- Bash 5+
- Fish for the interactive frontend
- `fzf` for the preferred picker; Fish provides a numbered fallback

The scripts use Bash features and are **not POSIX `sh` scripts**.

## Install the Fish function

Copy or manage the function with chezmoi:

```fish
mkdir -p ~/.config/fish/functions
cp ~/Projects/pi-sandbox-build/scripts/sandbox.fish \
  ~/.config/fish/functions/sandbox.fish
```

The function defaults to `~/Projects/pi-sandbox-build`. Override that location when necessary:

```fish
set -Ux PI_SANDBOX_ROOT /path/to/pi-sandbox-build
```

The canonical non-interactive implementation is `scripts/sandbox.sh`. The Fish function only adds selection UX and completions.

## Workspaces

Register and select the first workspace:

```fish
sandbox workspace use ~/Projects/my-project
```

Register other workspaces without switching:

```fish
sandbox workspace add ~/Projects/another-project
```

Open the interactive picker:

```fish
sandbox workspace use
```

Other workspace commands:

```text
sandbox workspace list
sandbox workspace current
sandbox workspace remove PATH
```

Selecting a workspace while the runtime is running performs `down`, starts the new workspace, and commits the selection. A failed start attempts to restore the previous runtime. Selecting while stopped changes only the saved selection; run `sandbox start` or `sandbox up` afterward to create the runtime.

The sandbox repository may itself be selected as a workspace. Runtime configuration is mounted separately under `/etc/agent-sandbox/runtime`, so this no longer creates the earlier recursive mount. Inside every container the selected host path appears as `/workspace`; use `sandbox workspace current` on the host or `findmnt -T /workspace` in the container to identify its source.

## Runtime commands

```text
sandbox start                  Reconcile and start the selected runtime
sandbox up                     Alias of start
sandbox stop                   Stop containers without removing them
sandbox down                   Remove containers and network
sandbox restart                Down, then up
sandbox recreate               Force-recreate services
sandbox status                 Show Compose status
sandbox shell [COMMAND...]     Open zsh or run a command in the agent
sandbox logs [SERVICE]         Follow logs
sandbox proxy-logs             Follow proxy logs
sandbox proxy-reload           Reload policy with SIGHUP
sandbox validate               Run runtime smoke checks
```

The old `build.sh`, `up.sh`, `down.sh`, `logs.sh`, `shell.sh`, `validate.sh`, and `cleanup.sh` paths remain as compatibility wrappers.

Set `PODMAN_COMPOSE` to override the `podman-compose` executable path.

## Building images

```fish
sandbox build                 # base + proxy + Pi
sandbox build base
sandbox build proxy
sandbox build pi
sandbox rebuild pi
sandbox rebuild-no-cache all
```

Additional arguments are forwarded to `podman build`. The Pi build builds the base first only when its tagged base image is absent.

Dockerfiles own version defaults. Explicit environment overrides include:

```text
TAG
TZ
PI_VERSION
PI_EXTRA_PACKAGES
PROXY_EXTRA_PACKAGES
EXTRA_PACKAGES
STACKS
GIT_VERSION
GIT_TARBALL_SHA256
YQ_VERSION
```

## Provider secrets

Create the host secret directory with restrictive permissions:

```bash
install -d -m 700 ~/.config/agent-sandbox/secrets
printf '%s' "$OPENROUTER_API_KEY" > ~/.config/agent-sandbox/secrets/openrouter_api_key
printf '%s' "$OPENAI_API_KEY"     > ~/.config/agent-sandbox/secrets/openai_api_key
printf '%s' "$GEMINI_API_KEY"     > ~/.config/agent-sandbox/secrets/gemini_api_key
chmod 600 ~/.config/agent-sandbox/secrets/*_api_key
```

The policy injects:

- `Authorization: Bearer …` for OpenRouter and OpenAI.
- `x-goog-api-key: …` for `generativelanguage.googleapis.com`.

The client may still require a non-secret placeholder credential before it will issue a request; the proxy replaces matching headers. Raw provider keys are not passed into the agent container.

Apply policy changes with:

```fish
sandbox proxy-reload
sandbox proxy-logs
```

## Pi data

Strict Mode persists `/home/dev/.pi` in the `pi-state` volume and applies user mounts from `~/.local/share/pi` in `compose/user.agent.pi.override.yml`. This state is intentionally shared when switching workspaces.

## Work Mode (offline)

```fish
sandbox work                             # Pick a registered workspace; stay offline
sandbox work ~/Projects/my-project       # Use this path without registering or selecting it in Strict
sandbox work ~/Projects/my-project pi    # Run a command instead of opening zsh
sandbox work online                      # Explicit opt-in; pick a workspace
sandbox work online ~/Projects/my-project
```

Only Fish supplies the picker. With `scripts/sandbox.sh`, pass the workspace path explicitly. Neither mode changes the active Strict workspace or its runtime. Do not run multiple Work sessions for the same workspace concurrently.

Offline Work uses `compose/work.yml` **alone**, not as a Strict override. It uses the existing `pi-agent:local` image and refuses to start the container unless Podman reports network mode `none`. No provider login is needed. See [ADR 0002](docs/adr/0002-separate-offline-work-mode.md). For explicit IPv4 access, `sandbox work online` uses the [installed host launcher](docs/work-online.md). It does not install it or fall back to a checkout copy. Never enable networking by editing the offline Compose file.

The only host bind is the writable workspace. Choose a directory without secrets or sockets: **everything inside it is visible**, including ignored files. Host Pi data, dotfiles, provider secrets and the Podman socket are not mounted. Podman's automatic proxy environment variables are explicitly cleared.

Run a host smoke test as the normal Podman user from the sandbox repository. Replace `my-project` with an existing disposable workspace:

```bash
scripts/sandbox.sh work "$HOME/Projects/my-project" sh -ec '
  ps -p 1 -o args=
  test "$(id -un)" = dev
  test "$PWD" = /workspace
  test -w /workspace
  test -w /home/dev/.pi
  test "$(ls /sys/class/net)" = lo
  grep -Eq "^CapEff:[[:space:]]+0+$" /proc/self/status
  grep -Eq "^NoNewPrivs:[[:space:]]+1$" /proc/self/status
  pi --version
'
```

When the command exits, the wrapper removes the offline container but preserves the workspace and the named volume `pi-work-<id>-pi-state`. The ID is derived from the canonical workspace path, just as in Work Online. Moving the workspace changes its ID. Create a file under `~/.pi` to check that it survives a new session but is absent in a different workspace.

### Wrapper host acceptance

The operator confirmed the wrapper on Podman 6.2.1 with podman-compose 1.6.0. `sandbox work` opened Offline Work, and `sandbox work online` opened Work Online through the installed launcher. The active Strict workspace did not change, and all `sandbox validate` checks passed.

The initial attempt failed because podman-compose placed `--remote=false` after the Podman subcommand. The accepted Offline Work path sets that flag before the subcommand and still requires rootless Podman.

### Host verification of the standalone Compose runtime

Before the wrapper integration, the initial rootless host test confirmed Pi 1.10.0 running as `dev` (UID/GID 1000), only loopback networking, zero `CapEff` and `CapBnd`, and `NoNewPrivs: 1`. Workspace writes and Pi state survived `down` and restart. Strict Mode and Work Mode ran concurrently.

The initial `down` hit the 10-second SIGTERM timeout. Work Mode now requests `init: true`, which `podman-compose` passes as `--init` (verified in versions 1.0.6 and 1.6.0). This uses Podman's host-provided container init to forward SIGTERM to `sleep`. The host retest confirmed PID 1 was `/run/podman-init -- /bin/sleep infinity` and `down` completed in 0.639 seconds without SIGKILL.

## Verification

Run repository checks from this container or the host:

```bash
bash -n scripts/*.sh tests/*.sh
tests/static_test.sh
tests/sandbox_test.sh
tests/entrypoint_test.sh
tests/work_mode_test.sh  # uses mikefarah/yq and jq from the base image
python3 -IB tests/work_online_test.py  # no Podman or sudo
```

Then run the host smoke test, which requires real Fish, Podman, and `podman-compose`:

```fish
fish -n scripts/sandbox.fish
sandbox workspace use ~/Projects/<test-workspace>
sandbox up
sandbox status
sandbox validate
sandbox shell pwd                 # expected: /workspace
sandbox shell test -f /run/agentbox/policy.yaml
sandbox down
```

## Maintenance

This repository selectively ports upstream security and proxy fixes; it does not merge upstream Go scaffolding, templates, or multi-agent behavior. Review upstream changes against the proxy, firewall, CA installation, credential shim, and image-baked skill before importing them.

Use the lightweight workflow in [docs/git-workflow.md](docs/git-workflow.md).
