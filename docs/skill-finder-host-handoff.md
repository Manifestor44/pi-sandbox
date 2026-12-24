# Skill Finder host handoff

The [M1 host rollout was accepted within a limited scope](skill-finder.md#m1-central-deployment-host-acceptance). Use this runbook for other deployments or separately approved checks; it is not a record of checks performed. Run it on the Podman host only after approval. Stop all Work Online sessions before changing the launcher or skill tree; the read-only binds are live. Leave Strict, Offline Work, `/etc/pi-sandbox/work-ipv4.json`, the existing shared-resources marker, and all Pi state unchanged. Do not copy a Pi profile or credentials.

## 1. Stage and verify the reviewed files

Transfer these three regular files from this checkout to a trusted staging directory **outside every agent-writable workspace or mount**. Preserve their bytes; do not run `sudo` from the checkout. Use Bash on the host and set `stage` to that directory’s absolute path.

| Repository path | Staged name | SHA-256 |
| --- | --- | --- |
| `scripts/work-online.py` | `work-online.py` | `5c0400f2045b5ebc38cfeab45781cc5a8b71a9dda6fcb7d63c4e781add5b1712` |
| `skills/skill-finder/SKILL.md` | `SKILL.md` | `dca4cf0da41797722dfca2b035f1de3cbde582ec8301a6c9dfdb4b00f7b70172` |
| `skills/skill-finder/find.mjs` | `find.mjs` | `5198940c392da02cd17350ae604de42d2db260d03f06c0c964f77ac1b4d53003` |

```bash
stage=/absolute/path/to/trusted/staging  # replace before running
launcher=/usr/local/libexec/pi-work-online
backup=$launcher.previous
owned="$HOME/.config/pi-sandbox/work-online-skills"
dest="$owned/skill-finder"
expected=5c0400f2045b5ebc38cfeab45781cc5a8b71a9dda6fcb7d63c4e781add5b1712

(cd -- "$stage" && sha256sum --check <<'SUMS'
5c0400f2045b5ebc38cfeab45781cc5a8b71a9dda6fcb7d63c4e781add5b1712  work-online.py
dca4cf0da41797722dfca2b035f1de3cbde582ec8301a6c9dfdb4b00f7b70172  SKILL.md
5198940c392da02cd17350ae604de42d2db260d03f06c0c964f77ac1b4d53003  find.mjs
SUMS
)
```

Stop if anything does not match. Checksums identify the reviewed bytes; they do not replace checking the source and staging directory. Record the current Strict container ID/start time and its mounts for comparison, without restarting it.

## 2. Administrator: back up and replace the launcher

This is an upgrade of an existing trusted installation, not first-time network setup. Inspect `namei -l -- "$launcher"` first: the launcher and its ancestors must be root-owned, non-symlinked and not group/world writable. Do not overwrite an existing backup; retain it or arrange a new backup name before proceeding. After approval, run:

```bash
(
  set -euo pipefail
  test -f "$launcher"
  test ! -L "$launcher"
  test ! -e "$backup"
  test ! -L "$backup"
  printf '%s  %s\n' "$expected" "$stage/work-online.py" | sha256sum --check -
  sudo install -o root -g root -m 0644 -- "$launcher" "$backup"
  cmp -- "$launcher" "$backup"
  sha256sum -- "$backup" > "$stage/previous.sha256"
  tmp=$(sudo mktemp /usr/local/libexec/.pi-work-online.XXXXXX)
  sudo install -o root -g root -m 0755 -- "$stage/work-online.py" "$tmp"
  printf '%s  %s\n' "$expected" "$tmp" | sha256sum --check -
  sudo mv -fT -- "$tmp" "$launcher"
  printf '%s  %s\n' "$expected" "$launcher" | sha256sum --check -
  stat -c '%U:%G %a %n' -- "$launcher" "$backup"
)
```

Expect `root:root 755` for the live launcher and `root:root 644` for its backup. Stop on failure. As the normal rootless Podman user, check an ordinary Work Online launch **before** deploying the owned directory. It must still have only the workspace and Pi volume, plus the three existing read-only binds if the existing marker is present.

## 3. Podman user: adopt only the two Finder files with chezmoi

Confirm `chezmoi source-path` points to the intended source (`~/.local/share/chezmoi` on this host). The commands below assume a first rollout: stop if the owned directory already exists (including as a symlink), or if chezmoi already manages this target; review those files rather than overwriting them. Before acceptance, move any old project-local Finder copies out of Pi discovery; do not delete or change either upstream collection. Keep Work Online stopped throughout this step.

```bash
(
  set -euo pipefail
  test ! -e "$owned"
  test ! -L "$owned"
  install -d -m 0755 -- "$dest"
  install -m 0644 -- "$stage/SKILL.md" "$stage/find.mjs" "$dest/"
  chezmoi add "$dest/SKILL.md" "$dest/find.mjs"
  chezmoi source-path "$dest/SKILL.md" "$dest/find.mjs"
  chezmoi diff "$dest/SKILL.md" "$dest/find.mjs"
  cmp -- "$stage/SKILL.md" "$dest/SKILL.md"
  cmp -- "$stage/find.mjs" "$dest/find.mjs"
)
```

Expect both source entries under `dot_config/pi-sandbox/work-online-skills/skill-finder/` (or its existing chezmoi directory-attribute variant), an empty targeted diff, and byte-identical destinations. Review only those two additions in the chezmoi source. No broad `chezmoi apply`, update, commit, or push is needed. For a later update, preview a targeted `chezmoi diff` and `chezmoi apply --dry-run --verbose` using the same two target paths before applying them with Work Online stopped.

## 4. Host acceptance

This is the full checklist for a separately approved host test, not the scope of the reported M1 check.

1. In two separate disposable workspaces without a project-local Finder or additional configured Finder, start sessions as the **normal Podman user**, for example `"$launcher" "$ws"` with `ws` set to the absolute workspace path. Launch a new session for each check; do not manually `podman exec` into an online container.
2. In a second host terminal use the printed session name with `podman inspect --format '{{json .Mounts}}' "$session_name"`. Expect exactly one additional `bind` with `RW: false`, source `$owned`, destination `/home/dev/.agents/skills/owned`. With the marker absent, expect **3** data mounts total; with it present, **6**. In the launched Work shell run `findmnt -rn -o TARGET,OPTIONS --mountpoint /home/dev/.agents/skills/owned` and `stat -Lc '%d:%i' /home/dev/.agents/skills/owned`. Verify `ro` and compare the identity with `stat -Lc '%d:%i' "$owned"` on the host.
3. Run `pi --version`; verify native discovery in both workspaces and no duplicate `skill-finder` warning. The discovered skill must be `/home/dev/.agents/skills/owned/skill-finder/SKILL.md`. Without a model, the native path can be checked in interactive RPC input using `pi --mode rpc --no-session --no-extensions --no-mcp --no-approve` and sending `{"id":"finder","type":"get_commands"}`: expect exactly one `skill:skill-finder` with that `sourceInfo.path`.
4. From a Work shell, run `node /home/dev/.agents/skills/owned/skill-finder/find.mjs react`. In a disposable session with its own configured model, verify `/skill:skill-finder react` runs the helper with only `react`. Check a commit-pinned link, and confirm neither a general request nor a plain follow-up invokes the Finder. Record timeouts separately from invocation failures. Repeat the two `cmp` checks from step 3 after the search.
5. Confirm the new bind is absent in Offline Work and Strict, and Strict’s recorded ID/start time and mounts have not changed. With Work Online stopped, the opt-out below should restore the baseline mount count without changing the existing marker. Record the launcher SHA-256 and actual results; a prior prototype pass is not acceptance of this rollout.

## 5. Rollback

- **Disable the owned mount only:** Stop Work Online sessions. Move the entire `$owned` directory to a fresh backup path in trusted host staging (for example `test ! -e "$stage/owned.disabled" && test ! -L "$stage/owned.disabled" && mv -T -- "$owned" "$stage/owned.disabled"`). An empty directory is **not** opt-out. Recheck a fresh baseline session. Do not apply those chezmoi targets while opting out; it would recreate the directory. For a permanent rollback, also revert only the two new source entries in chezmoi.
- **Restore the previous launcher if necessary:** Stop Work Online again and verify `sha256sum --check "$stage/previous.sha256"`. As administrator, restore the verified backup atomically with the same trusted-directory procedure:

  ```bash
  (
    set -euo pipefail
    sha256sum --check "$stage/previous.sha256"
    tmp=$(sudo mktemp /usr/local/libexec/.pi-work-online.XXXXXX)
    sudo install -o root -g root -m 0755 -- "$backup" "$tmp"
    cmp -- "$backup" "$tmp"
    sudo mv -fT -- "$tmp" "$launcher"
    cmp -- "$backup" "$launcher"
  )
  ```

  Check a fresh rootless Work Online session against the previous layout. Do not remove any Pi volume, alter network configuration, or recreate Strict.
