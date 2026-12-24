# CodeXCI M3: dialogue workspace

Run Pi as a terminal conversation partner alongside the development agent. [ADR 0004](adr/0004-separate-codexci-dialog-from-development.md) records why the two roles use different Work Online workspaces rather than different sessions in the same workspace.

## Set up the dialogue workspace once

Use the existing [Work Online installation](work-online.md#host-prerequisites-and-trust) as the normal Podman user in a separate host Fish terminal. Leave the development instance running in its existing workspace.

To reproduce the M3 prompt baseline and its shared skill trees, the host must already have the [Work shared-resources opt-in](../README.md#optional-shared-pi-resources) enabled via `~/.config/pi-sandbox/work-shared-resources`. Work Online does not enable this opt-in by itself. The dialogue command does not require it, but without it Work Online does not mount the shared `APPEND_SYSTEM.md` or the two shared skill trees.

Replace `/path/to/workspaces/codexci-dialog` in every example with the same stable, canonical host path. Choose a new directory outside any Git working tree. It must not be inside the development workspace, an ancestor of it, or an alias of it. Do not initialize a Git repository, register the directory, select it in Strict, or add mounts.

Before creating the directory, check that its parent exists at the intended canonical path, the target path is unused (including dangling symlinks), and no old Work volume exists for it. To check for the volume from host Fish:

```fish
set -l ws /path/to/workspaces/codexci-dialog
set -l id (printf %s "$ws" | sha256sum | cut -c1-24)
podman --remote=false volume exists "pi-work-$id-pi-state"
echo $status
```

Proceed only if the volume check returns `1` (absent); `0` means it exists, and any other status is an error. Do not remove or adopt an old volume as part of this setup. Then create the empty workspace and open a Work shell:

```fish
mkdir -m 700 -- /path/to/workspaces/codexci-dialog; and \
    sandbox work online /path/to/workspaces/codexci-dialog bash
```

Inside that shell, check the version, the actual workspace and state mounts, and the initial provider status:

```bash
pi --version
findmnt -no TARGET,FSROOT,VFS-OPTIONS --mountpoint /workspace
findmnt -no TARGET,FSROOT,VFS-OPTIONS --mountpoint /home/dev/.pi
env -u OPENAI_API_KEY pi auth check --provider openai --no-refresh --json
```

The workspace mount must come from the dialogue directory, not the development checkout. The Pi state mount must be the dialogue volume derived from its path, not the development volume. Compare the two running instances using their printed `Work session:` names and the mounts in `podman inspect` if needed. The first provider check should report `not_ready`. Stop on unexpected mounts or credentials.

Authorize OpenAI once in the dialogue container using an approved account:

```bash
env -u OPENAI_API_KEY -u PI_OAUTH_CALLBACK_HOST pi auth login openai --no-browser
```

Follow the [native OAuth procedure](work-online.md#native-chatgpt-oauth). Repeat the status check and expect `ready` with `authType: "oauth"`. Do not copy credentials or Pi profiles from development or Strict, or put OAuth data in the workspace or Git. Exit the shell without logging out before starting the dialogue UI; Work Online removes the container but keeps the dialogue volume.

## Start or resume the dialogue

Run the same command in the host Fish terminal for the first dialogue and later resumptions. This example uses Pi `1.11.0`, Sol 6.2 and `high` reasoning:

```fish
sandbox work online /path/to/workspaces/codexci-dialog pi \
    --model openai/gpt-6.2-sol --thinking high \
    --session-id codexci-dialog \
    --no-tools --no-mcp --no-approve --no-context-files \
    --system-prompt 'Du bist mein Denk- und Gesprächspartner, kein Implementierungsagent. Kläre zuerst die entscheidende Randbedingung. Vergleiche Optionen und benenne ihre Nachteile. Unterscheide belegte Fakten von Annahmen. Führe nichts aus.'
```

`--system-prompt` replaces Pi's coding preamble without dropping the shared `APPEND_SYSTEM.md` baseline when it is mounted. Use the same role flags on resume; a session ID does not enforce a role. Do not use `--no-session`: Pi stores the transcript in the private volume, not in the host workspace directory. The first exchange creates the persistent conversation. Use `/session` to check the ID and file, then exit Pi and rerun the same command to reopen that conversation. Use a different `--session-id` for a separate conversation in the same role. Run only one instance per workspace at a time.

## M3 host acceptance and limits

The operator reported a successful `M3-OK` dialogue CLI check, followed by acceptance of the persistent setup:

| Check | Reported result |
| --- | --- |
| Concurrent operation | Two Work Online instances ran at the same time; the development agent remained usable. |
| Workspace and Pi state | `codexci-dialog` used a separate workspace and its own Pi volume. |
| Provider access | The dialogue instance signed in independently via OpenAI OAuth. |
| Role | The dialogue ran without model tools in the documented operating mode. |
| Persistence | Relaunching with the same session ID restored the conversation automatically. |

This covers the tested pair of Work Online instances, not concurrent instances for the same workspace. It does not establish automatic OAuth renewal, behavior after moving the workspace or losing its volume, or Strict, Offline Work, or network-policy regression coverage. M0–M2 were not reaccepted. `--no-tools` limits the model tool surface, not manual terminal commands or extension execution. Filesystem isolation comes from the actual mounts; when enabled, the shared skills and prompt baseline remain readable in both instances. Independent local sign-ins do not imply separate provider-side accounts or quotas.
