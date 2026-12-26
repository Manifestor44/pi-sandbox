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
- Bash 5+ and Python 3.10+ for the host wrapper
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

### Updating Pi

```fish
sandbox update pi 1.10.0  # example: supply the exact published version you want
```

This builds only the Pi candidate (and the matching base if missing), using the existing cache. The version must be `MAJOR.MINOR.PATCH`; the argument overrides `PI_VERSION`. Before replacing the active tag, the wrapper compares the image label with `pi --version` in a disposable, unprivileged container without network access, host data mounts or persistent state. It then verifies the installed image ID and prints the retained image reference. If an active image was replaced, it prints its rollback reference as well.

The command reports the image version alongside the Dockerfile default; it does not edit the Dockerfile. A later plain `sandbox build pi` or `sandbox rebuild pi` uses that default unless you explicitly set `PI_VERSION`. Reusing a retained image by ID avoids a rebuild; pinning the Pi version alone does not pin every build dependency.

By default the update targets `pi-agent:local`, so only **new** Offline and Online Work sessions use the new version. A different `TAG` targets that tag instead and leaves the Work image alone. Running Work containers and their state are not restarted or removed. The standard Strict project is restarted only after an explicit terminal confirmation, and only if its running agent uses the updated tag but not the updated image ID. A stopped Strict runtime stays stopped; decline or defer the restart if a shared-resources Work session is active. An approved restart uses the verified local tag for the agent without pulling it. The wrapper checks the new Strict agent's image ID and runs `sandbox validate`.

`update`, `build`, `rebuild`, `rebuild-no-cache` and `cleanup` serialize image mutations in the same local Podman store. A competing command exits without modifying images; retry when the other command finishes. Do not run image mutations directly through Podman or change Strict lifecycle/configuration in parallel with an update. Those actions are not covered by the image lock.

To roll back, wait for the update to finish and retag the printed rollback image. For `TAG=local`:

```fish
set rollback 'localhost/pi-agent-rollback:REPLACE_WITH_IMAGE_ID'
podman --remote=false tag "$rollback" localhost/pi-agent:local
```

Use the updated tag in place of `local` if you chose a different `TAG`. A first install has no previous image at that tag to restore. If Strict had been left running on an older image, the command prints a separate Strict rollback reference before restarting it. A failed Strict restart or smoke check leaves the verified image tag installed; rollback is manual. Restart Strict separately when ready, using the same `TAG`. Image rollback does not revert changes already written to persistent state.

#### Pi update host acceptance

The host operator reported a successful update from Pi `1.10.0` to `1.11.0`. The Dockerfile default remains `1.10.0`.

| Check | Result |
| --- | --- |
| Build cache | A repeat build used cached layers throughout. |
| Strict confirmation | Declining left Strict running without a restart. Confirming restarted Strict successfully. |
| Work sessions | Both running Work containers were unchanged. New Offline and Online Work sessions used Pi `1.11.0`. |
| Image rollback | Retagging restored `1.10.0` and then switched back to `1.11.0`, without a build in either direction. |
| Persistent state | Test files in Strict and Work state survived. |
| Fish completion | Completion for `sandbox update pi` worked. |
| Final Strict validation | All `sandbox validate` checks passed. |

**Observed limits:** Strict shutdown used the `SIGKILL` fallback. One restart briefly reported `CA: FAIL`; the final validation passed. The state-file checks did not cover a full history migration.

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

Strict Mode persists `/home/dev/.pi` in the `pi-state` volume and applies user mounts from `~/.local/share/pi` in `compose/user.agent.pi.override.yml`. This state is intentionally shared when switching workspaces. Strict mounts the host skill tree and `APPEND_SYSTEM.md` read-only under its Pi agent directory. The wrapper rejects a Strict startup or live workspace switch if the writable workspace would expose the shared resources or marker directory, including via a bind alias.

## Work Mode (offline)

```fish
sandbox work                             # Pick a registered workspace; stay offline
sandbox work ~/Projects/my-project       # Use this path without registering or selecting it in Strict
sandbox work ~/Projects/my-project pi    # Run a command instead of opening zsh
sandbox work online                      # Explicit opt-in; pick a workspace
sandbox work online ~/Projects/my-project
```

Only Fish supplies the picker. With `scripts/sandbox.sh`, pass the workspace path explicitly. Neither mode changes the active Strict workspace or its runtime. Do not run multiple Work sessions for the same workspace concurrently.

Offline Work uses its own `compose/work.yml`, not a Strict override. It adds [shared Pi resources](#optional-shared-pi-resources) only if enabled. It uses the existing `pi-agent:local` image and refuses to start the container unless Podman reports network mode `none` and the expected mounts. No provider login is needed. See [ADR 0002](docs/adr/0002-separate-offline-work-mode.md). For explicit IPv4 access, `sandbox work online` uses the [installed host launcher](docs/work-online.md). It does not install it or fall back to a checkout copy. Never enable networking by editing the offline Compose file.

By default the only host bind is the writable workspace. Choose a directory without secrets or sockets: **everything inside it is visible**, including ignored files. The host Pi state, dotfiles, provider secrets and the Podman socket are not mounted. Podman's automatic proxy environment variables are explicitly cleared.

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

### Optional shared Pi resources

The marker and mount counts below cover resources shared by both Work modes. Independently, [Work Online-only skills](docs/work-online.md#work-online-only-skills) add one read-only mount when `~/.config/pi-sandbox/work-online-skills/` exists. The baseline checks below assume that directory is absent.

Off by default. To enable them once for **both** Work modes, first [upgrade the installed Work Online launcher](docs/work-online.md#one-time-administrator-action-only-after-review-and-approval) if you use it, then create this marker on the host as your normal Podman user:

```bash
mkdir -p "$HOME/.config/pi-sandbox"
touch "$HOME/.config/pi-sandbox/work-shared-resources"
```

Remove that file to disable sharing for new sessions. A running session keeps its mounts until it exits. The marker is a regular file at that fixed path (independent of `XDG_CONFIG_HOME`); its contents are ignored. Neither the marker nor its directory is mounted by this feature.

| Existing chezmoi-managed resource (relative to `~/.local/share/pi`) | Read-only mount in Work |
| --- | --- |
| `skills/karpathy-skills/skills/` | `/home/dev/.agents/skills/karpathy` |
| `skills/mattpocock-skills/skills/` | `/home/dev/.agents/skills/mattpocock` |
| `agent/APPEND_SYSTEM.md` | `/home/dev/.pi/agent/APPEND_SYSTEM.md` |

With the marker present, all three sources must exist and be readable, and each skill tree must contain a readable `SKILL.md`. Only missing marker paths mean opt-out; symlinked, malformed or inaccessible marker paths are errors. Work rejects symlinked sources or entries, hard-linked files, `.git` entries, special files, nested resource mounts, writable workspace overlap (including bind aliases), and unexpected Podman mount metadata. Before executing the requested command, it checks the actual mountpoints, filesystem roots, device/inode pairs and `ro`/`rw` flags for the workspace, Pi volume and any shared binds. The rest of the kernel mount table must match exact Podman/system targets for that mode; CPU thermal masks may vary by CPU index. Unexpected mounts, including below `/workspace`, are rejected. The Git checkout roots are not shared. The private Work volume is still shared only by Offline and Online Work for the same workspace; no settings, extensions or credentials are shared with Strict.

Pi discovers the resources natively. The file mount hides an existing regular Work `APPEND_SYSTEM.md` without replacing it; the runtime may create an empty mountpoint if none exists. A symlink or wrong file type at the target (or a symlinked `agent` directory) is rejected. A trusted project `.pi/APPEND_SYSTEM.md` still takes precedence.

These are live read-only binds, not immutable snapshots. Before opting in, Work reads the kernel mount tables of all running containers in the same local rootless Podman store, regardless of project or name. Writable aliases or an unreadable mount table block startup, including for an old Strict container whose skill bind was created writable. Applying the Strict change requires a separately approved recreate; changing YAML does not change a running mount. Keep reviewed content and trusted Compose configuration, and do not update resources, move host mounts or start/reconfigure runtimes outside the wrapper while sharing is in use. Avoid concurrent Strict lifecycle changes while any sharing session is active. Even with the marker removed, new Work sessions reject a workspace that would expose the existing shared files or marker directory via a writable bind. The alias check is a startup snapshot, not a monitor of later changes or of containers in other Podman stores. Read-only does not prevent reading or export by Work Online.

**Host acceptance:** With the marker absent, run both modes in a disposable workspace and confirm only the workspace bind and its Pi volume are present. With sharing enabled, an old Strict instance with writable skills must block Work. After the approved Strict recreate, start each Work mode separately and check `podman inspect` for exactly three additional binds with `RW: false`. In each Work container, check the exact targets and flags (e.g. `findmnt -no TARGET,OPTIONS -T /home/dev/.pi/agent/APPEND_SYSTEM.md`) and compare `stat -Lc '%d:%i'` at each target with the corresponding host source. Check Pi discovery without login or a model request, and the absence of checkout metadata and the Strict status bar. Use a harmless state file to verify persistence across both modes and isolation from a second workspace. Remove the marker and repeat the two-mount check. Repeat the [network checks for Work Online](docs/work-online.md#run-and-verify-on-the-host) with sharing enabled; Offline still must have only loopback, and Work must not change the active Strict workspace or restart Strict.

Also test a direct Work Online start in a fresh disposable workspace with no existing Work state volume. Do not start Offline Work there first. Verify that `/home/dev/.pi` is writable.

#### Shared-resources host acceptance

The host operator reported these results:

| Check | Result |
| --- | --- |
| Sharing, Strict integration, and network checks above | Passed on `bb19345`. No full rerun after `2956ab5` was reported. |
| Work Online first in a fresh workspace | Failed with `Errno 13` on `bb19345`; passed with `2956ab5`. |
| ChatGPT OAuth sign-in and model requests | Not retested in the reported acceptance. |
| Automatic OAuth token renewal | Not verified; see the [separate OAuth acceptance record](docs/work-online.md#native-chatgpt-oauth). |

The first-start failure came from Podman implicitly creating the private volume with the container's mapped root owner. The fix creates a missing volume explicitly as the rootless Podman user before container creation, matching Offline Work. It does not repair existing volumes or relax permission, mount, or network checks.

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
python3 -IB tests/work_online_test.py  # uses util-linux findmnt; no Podman or sudo
node --test tests/skill_finder_test.mjs  # uses mikefarah/yq; no network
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

See the [CodeXCI project handoff](docs/codexci-handoff.md) for the reviewed project snapshot and how to verify its freshness.
