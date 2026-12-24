# Work Mode with public IPv4 (opt-in)

[Offline Work Mode](../README.md#work-mode-offline) remains the default. Work Online is a separate foreground launcher, **not** a Compose override. `sandbox work online` delegates to the installed launcher and does not change the active Strict workspace. It implements [ADR 0003](adr/0003-use-filtered-rootless-pasta-for-work-mode.md) for public IPv4 TCP and UDP, including DNS. There is no domain or destination allowlist, proxy, TLS interception, image build or global forwarding change. IPv6 is not supported. The launcher does not configure providers; [native ChatGPT sign-in](#native-chatgpt-oauth) is optional.

## Host prerequisites and trust

Use local rootless Podman with `pi-agent:local`, `pasta`, Python 3.10+ (standard library), `sudo`, `nsenter`, `ps`, `ip`, `tc` and `nft`. Different `pasta` arguments or unsupported kernel features can prevent startup. The kernel must support `clsact`, `fw`, `matchall`, `gact` and timed nftables sets.

The host user, Podman installation/configuration, local image and administrator are trusted. **Do not run a privileged command from a writable checkout, grant passwordless `sudo`, or mount the launcher, configuration, container storage, sockets or host credentials into the workspace.** The workspace and its Pi volume are untrusted. Use a dedicated project directory with no sensitive files or sockets, not a parent of host configuration or runtime data. Work reuses the offline `pi-work-<id>-pi-state` volume for the same canonical workspace. Do not use the same workspace concurrently; data written offline becomes readable online.

### One-time administrator action, only after review and approval

Review `scripts/work-online.py` and transfer a verified copy to a trusted host staging directory outside all agent-writable trees. Check the bytes there against the reviewed version. Create `work-ipv4.json` in that directory using the [site network boundary](#site-network-boundary) below. This example uses a placeholder interface and documentation prefixes; do not install it as-is:

```json
{
  "uplink": "example0",
  "dns": "9.9.9.9",
  "internal": ["192.0.2.0/24"],
  "wan_hairpin": ["198.51.100.10"]
}
```

From the trusted staging directory, not the repository:

```bash
sudo install -D -o root -g root -m 0755 work-online.py /usr/local/libexec/pi-work-online
sudo install -D -o root -g root -m 0644 work-ipv4.json /etc/pi-sandbox/work-ipv4.json
```

The files and their ancestors must be root-owned, non-symlinked and not group/world writable. There is no daemon, sudoers entry or service to enable. Stop sessions before upgrading the launcher or changing networks. To uninstall, end sessions and remove only those two installed files; Pi state is not removed.

To upgrade an existing installation for optional skills, replace only the launcher through the trusted staging procedure above; leave the site network configuration in place. Changes to the checkout alone do not update the installed launcher.

## Work Online-only skills

The presence of `~/.config/pi-sandbox/work-online-skills/` on the host opts all new Work Online sessions into one extra read-only, nonrecursive bind at `/home/dev/.agents/skills/owned/`. Pi discovers skills there natively. Neither the parent directory nor the chezmoi checkout is mounted. Strict and Offline Work do not mount this directory. The [shared-resources marker](../README.md#optional-shared-pi-resources) independently controls the two upstream collections and shared prompt in both Work modes.

| Host directory | Shared marker | Expected Work Online data mounts |
| --- | --- | --- |
| Absent | Absent | Workspace and private Pi volume only |
| Present | Absent | Base two plus the owned skill tree |
| Absent | Present | Base two plus the three shared resources |
| Present | Present | Base two plus all four read-only binds |

Only an absent directory opts out. An empty, unreadable, symlinked or separately mounted source prevents startup. The same [resource checks](../README.md#optional-shared-pi-resources) apply, including at least one readable `SKILL.md`, no nested mounts, Git metadata, symlinks, hard-linked files or special files. Keep only reviewed skill content there: the entire tree is readable by Work Online. Stop Work Online sessions before changing it; these are live binds, not snapshots.

The rootless caller checks the workspace and running containers in its local Podman store for writable aliases and verifies Podman metadata and the effective kernel mounts before allowing the requested command to run. The privileged guard does not read the resource paths or mount files.

**M1 host acceptance:** The operator observed five data mounts before chezmoi adoption and six afterwards, including `owned:ro`, and used the central Finder successfully in the development workspace. See the [M1 acceptance record](skill-finder.md#m1-central-deployment-host-acceptance) for scope and limits.

**Extended host checks after separate approval:** Check the combinations above in disposable workspaces, with sessions stopped between configuration changes. Compare `podman inspect` and `findmnt -no TARGET,OPTIONS -T /home/dev/.agents/skills/owned` with the expected mount and `ro` flag. Compare `stat -Lc '%d:%i'` on the source and target. Confirm native discovery from the owned path in two workspaces without local copies and repeat the [Finder checks](skill-finder-host-handoff.md#4-host-acceptance). Confirm Offline and Strict mounts are unchanged and removing the owned tree restores the previous Work Online layout.

## Site network boundary

Keep the live site configuration and gateway rules out of Git. Both lists are mandatory, and each entry blocks all ports for an IPv4 address or canonical CIDR. Inventory **all** internal public prefixes, including VLANs, VPNs and other runtimes reachable via the default gateway. Set `internal` to those prefixes and use `[]` only if verified empty. Put known static public addresses or prefixes that translate back inside in `wan_hairpin`.

For dynamic WAN hairpin paths, require a gateway rule that follows the current WAN IPv4 address and denies translation or forwarding back inside for the host's traffic. `pasta` opens host sockets, so do not assume the gateway can distinguish the Work container by its source address. `wan_hairpin: []` means no static entries are needed; it is appropriate only after verifying that there are no such paths or that the gateway covers them all. A current-address entry in the launcher alone is not protection after WAN renumbering. If relevant prefixes or translation paths are unknown, or gateway coverage cannot be verified, stay offline. `dns` selects a public resolver; it does not restrict which public resolvers applications may use.

## Run and verify on the host

For a persistent Pi dialogue with model tools disabled alongside a development instance, see the [CodeXCI M3 setup and acceptance record](codexci-dialog.md).

Run from a trusted host shell as the **normal Podman user**. Do not prefix the launcher with `sudo`. Only its fixed guard process runs as root, not Podman or the requested command. The first test needs no Pi login and does not launch Pi:

```bash
online=/usr/local/libexec/pi-work-online
ws=$(mktemp -d)
"$online" "$ws" sh -ec '
  id
  grep -E "^(Cap|NoNewPrivs)" /proc/self/status
  getent ahostsv4 example.com
  curl -4fsS --max-time 10 https://example.com/ -o /dev/null
  curl -4fsS --max-time 10 https://www.iana.org/ -o /dev/null
'
```

For an interactive shell run `sandbox work online "$ws"` or call `"$online" "$ws"` directly (default `zsh`). In Fish, omit the path to pick a registered workspace without selecting it in Strict. The wrapper only uses the trusted installation at `/usr/local/libexec/pi-work-online`; if it is missing or untrusted, it stops without installing anything. Exiting removes that session's container, not the workspace or named volume. Never restart, recreate, or manually `exec` into an online container: launch a new session instead. After a hard crash, inspect the printed session name with `podman inspect NAME` and remove only that abandoned container using `podman rm -f NAME`.

The [launcher host acceptance record](adr/0003-use-filtered-rootless-pasta-for-work-mode.md#host-evidence-and-limits) covers the tested site. The [wrapper host acceptance](../README.md#wrapper-host-acceptance) separately confirms the CLI entry points and unchanged Strict behavior. Repeat the checks below before using real data on a new site or after changing the setup. Record pass, fail or not tested separately for each check; keep live addresses, internal names, gateway rule exports and credentials out of the repository.

- Check zero capability masks and `NoNewPrivs: 1`. Test public IPv4 HTTPS at multiple destinations and DNS, and confirm IPv6 is unreachable. Keep Strict running and compare `sandbox validate`, container IDs and start times before, during and after.
- Use known listening controls on the host, LAN, VLAN/VPN, another runtime and any statically listed WAN hairpin addresses. Confirm reachability from the appropriate control network, then failure from Work, including via DNS names resolving to those IPs. Check the namespace's `ip daddr @blocked` counter, not just connection timeouts. Test the synthetic `pasta` host and DNS addresses too.
- For a dynamic WAN hairpin path, use a known test service and the gateway's current public address. Confirm failure from Work and corroborate it with gateway rule state, counters or logs; a namespace block or a timeout alone does not demonstrate gateway enforcement. On a test gateway, repeat after a controlled WAN address change to verify that the protection follows the address.
- In a throwaway session only, have a host administrator verify the container PID and network namespace differ from the host and Strict. Inspect `nft list table inet pi_work` and `tc -s filter show dev TAP egress` **inside that network namespace**. Removing only its `pi_work` table must prevent new public connections immediately; the guard then fails and ends the session. Never flush the host ruleset. A new launch must create a new namespace and install fresh filters.
- On a test host, confirm that unrelated link notifications leave lease renewals running. Then test a policy change or a real network transition: the session should exit rather than carry the previous policy into the next network. No wrapper or Strict restart is needed.

## Native ChatGPT OAuth

Use Pi's built-in `openai` sign-in with a fresh authorization from an approved account. Work Online goes directly to OpenAI. Strict's OAuth proxy fix (`6f26dd4`) does not apply to this path. Do not copy or mount Strict's Pi state, `auth.json`, or proxy credentials into Work.

### Host acceptance with Pi 1.10.0

| Check | Result |
| --- | --- |
| Headless ChatGPT sign-in without publishing or forwarding a port | Passed |
| Private permissions on `auth.json` | Passed |
| Credentials survive container exit and a new Work session for the same workspace | Passed |
| Real model request using the stored OAuth credential | Passed |
| A second workspace does not inherit the credential | Passed |
| Automatic token renewal | **Not yet verified.** Persistence and a successful model request do not prove renewal after expiry. |

### Credential boundary

Pi stores access and refresh tokens as readable JSON in `/home/dev/.pi/agent/auth.json`. Mode `0600` does not hide them from `dev`: Pi, tools, extensions, and other processes running as that user can read or replace them. They can also send the tokens over Work Online's public egress. Offline Work for the **same** workspace mounts the same state volume and can read the stored tokens too. Use a disposable workspace and a dedicated test account for acceptance. Do not print tokens or include the credential file in logs, backups without secret protection, or Git.

### Repeat the host check

1. Start a fresh Work workspace in a private terminal. Check `pi --version` for `1.10.0`. In the Work shell, run `export PI_CODING_AGENT_DIR=/home/dev/.pi/agent`, unset `OPENAI_API_KEY` and `PI_OAUTH_CALLBACK_HOST`, and run `pi auth check --provider openai --no-refresh --json`. Expect `not_ready`. Run `pi auth login openai --no-browser`. Open the printed authorization link in a trusted browser outside Work. If the browser cannot reach the loopback callback, paste the **full** final redirect URL only into the waiting Pi prompt. No port needs to be opened or forwarded. Do not record the redirect URL.
2. Check `stat -c '%a %u' /home/dev/.pi/agent/auth.json` for mode `600` and owner UID `1000`, without reading its contents. Exit the container without logging out. Relaunch the **same** workspace, use the same environment, and repeat the auth check. Expect `ready` with `authType: "oauth"`. Make one harmless request with an `openai` model, with tools disabled. Repeat the auth check in a second fresh workspace and expect `not_ready`.
3. To verify renewal separately, retry a model request after the access token naturally expires, without signing in again or editing the credential file. After testing, use `pi auth logout openai` in the authenticated workspace to remove the local credential. Logout does not revoke the provider authorization; revoke it at the provider where available and remove only the disposable Work state and workspace.

## What the boundary covers

The launcher uses `podman create` and `podman init` with no automatic restart. The guard pins a private namespace by file descriptor and checks that the direct `pasta` helper holds an open descriptor to that same namespace. The helper's `--netns` argument alone is not proof of the target. The guard installs a `tc` gate plus default-drop `nftables` rules. Only a trusted idle process starts. Before running the requested command, the launcher checks the namespace, mounts, identity and privileges and the guard checks both filters again. Only then does it enable marking. `tc` passes marked IPv4 and necessary ARP, dropping other traffic even if the nftables table disappears.

The block set covers special-use ranges, all host IPv4 addresses and connected networks, gateways and **every non-default IPv4 route across tables**, plus the site lists. This deliberately overblocks some legitimate public routes (e.g. split default routes). The guard subscribes to host link and IPv4 address, route and rule events before discovery. An event prompts a fresh comparison of IPv4 addresses, routes, routing rules and configured uplink properties against the startup snapshot. Unrelated link notifications and lifetime countdowns alone do not revoke access. A mismatch, lost notifications or failure to obtain a stable snapshot ends the session without renewal.

Before each renewal of the 10-second permission, the guard checks the host network, site policy, namespace and `pasta` identity, and both filters against their initial state, ignoring filter counters and the current lease elements. If the guard stalls or dies, renewal stops. Detection and revocation are not atomic with routing or filter changes; already forwarded data cannot be recalled.

Filtering occurs **before** `pasta` opens host sockets. Upstream NAT, hairpin changes, host redirects and remote routing changes may not produce host network events. The guard does not detect unknown internal public targets or verify gateway rules during a session. Gateway enforcement covers only paths through that gateway. Unrestricted public destinations also permit data export and public relays. This is not protection against a hostile host, a compromised runtime or removal of both filter layers by an administrator.
