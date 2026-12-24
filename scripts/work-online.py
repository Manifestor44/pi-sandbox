#!/usr/bin/python3 -I
"""One foreground, rootless Work session. Install outside the workspace (see docs)."""

import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import select
import signal
import socket
import stat
import subprocess as sp
import sys
import tempfile
from typing import NamedTuple


PROGRAM = Path('/usr/local/libexec/pi-work-online')
CONFIG = Path('/etc/pi-sandbox/work-ipv4.json')
MARK = '0x5049'
SPECIAL = '''0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16
172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16
198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4'''.split()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def trusted(path):
    for item in (path, *path.parents):
        st = item.lstat()
        require(st.st_uid == 0 and not st.st_mode & 0o022 and not item.is_symlink(),
                f'Not a trusted root-owned path: {item}')
    require(path.is_file(), f'Not a regular file: {path}')


def run(*args, **kwargs):
    return sp.run(args, check=True, text=True, stdout=sp.PIPE, timeout=30, **kwargs).stdout.strip()


def site_config():
    trusted(CONFIG)
    config = json.loads(CONFIG.read_bytes())
    require(set(config) == {'uplink', 'dns', 'internal', 'wan_hairpin'}, 'Invalid configuration keys')
    require(re.fullmatch(r'[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,14}', config['uplink']) and
            config['uplink'] != 'lo', 'Invalid uplink')
    require(isinstance(config['dns'], str), 'Expected an IPv4 resolver address')
    ipaddress.IPv4Address(config['dns'])
    return config


def policy(config, addresses, routes):
    uplink = config['uplink']
    require(any(r.get('dst') == 'default' and r.get('dev') == uplink for r in routes),
            'No default route on configured uplink')
    blocked = [ipaddress.IPv4Network(cidr) for cidr in SPECIAL]
    for key in ('internal', 'wan_hairpin'):
        require(isinstance(config.get(key), list), f'{key} must be an explicit list')
        for entry in config[key]:
            require(isinstance(entry, str), f'Invalid {key} entry')
            blocked.append(ipaddress.IPv4Network(entry))
    # Include connected subnets, point-to-point local addresses and even public
    # prefixes routed explicitly through a VLAN, VPN or policy routing table.
    for link in addresses:
        for addr in link['addr_info']:
            blocked.append(ipaddress.IPv4Network(f"{addr['local']}/{addr['prefixlen']}", strict=False))
    for route in routes:
        if route['dst'] not in ('default', '0.0.0.0/0'):
            blocked.append(ipaddress.IPv4Network(route['dst']))
        if 'gateway' in route:
            blocked.append(ipaddress.IPv4Network(route['gateway']))
    dns = ipaddress.IPv4Address(config['dns'])
    require(not any(dns in net for net in blocked), 'DNS resolver is not an allowed public address')
    return ', '.join(map(str, ipaddress.collapse_addresses(blocked)))


def rules(tap, blocked):
    require(re.fullmatch(r'[a-zA-Z0-9_.-]{1,15}', tap), 'Invalid TAP name')
    # No lease until both readbacks succeed. A dead supervisor cannot leave a
    # permanent grant. Refreshing the set cannot recreate a missing table.
    return f'''table inet pi_work {{
  set blocked {{ type ipv4_addr; flags interval; elements = {{ {blocked} }}; }}
  set live {{ type ifname; flags timeout; timeout 10s; }}
  chain input {{
    type filter hook input priority filter; policy drop;
    meta nfproto ipv4 ct state {{ established, related }} accept
  }}
  chain output {{
    type filter hook output priority filter; policy drop;
    ip daddr @blocked counter drop
    oifname "{tap}" oifname @live meta nfproto ipv4 meta l4proto {{ tcp, udp }} meta mark set {MARK} accept
  }}
}}'''


def pasta_options(uplink):
    return ['--ipv4-only', '-i', uplink, '-t', 'none', '-u', 'none', '-T', 'none', '-U', 'none']


def has_namespace_fd(proc, namespace):
    # pasta keeps its opened target netns even after sandboxing its mount tree.
    # The --netns path in argv alone does not establish what it opened.
    for fd in (proc / 'fd').iterdir():
        try:
            if os.path.samestat(fd.stat(), namespace):
                return True
        except FileNotFoundError:
            continue
    return False


def process_start(proc):
    return (proc / 'stat').read_text().rsplit(')', 1)[1].split()[19]  # field 22 (starttime)


def check_pasta(uplink, key, namespace):
    expected = ['--config-net', *pasta_options(uplink), '--dns-forward', '169.254.1.1',
                '--no-map-gw', '--quiet', '--map-guest-addr', '169.254.1.2', '--netns', key]
    found = []
    for line in run('ps', '-eo', 'pid=,comm=').splitlines():
        pid, cmd = line.split(None, 1)
        if not cmd.startswith(('pasta', 'passt')):
            continue
        proc = Path('/proc') / pid
        try:
            started = process_start(proc)
            argv = (proc / 'cmdline').read_bytes().rstrip(b'\0').split(b'\0')[1:]
            if os.fsencode(key) in argv:
                require([os.fsencode(s) for s in expected] == argv, 'Unexpected pasta arguments')
                executable = (proc / 'exe').resolve(strict=True)
                require(re.fullmatch(r'(?:pasta|passt)(?:\.avx2)?', executable.name), 'Unexpected pasta executable')
                trusted(executable)
                require(os.path.samefile(proc / 'ns/net', '/proc/self/ns/net'), 'Unexpected pasta namespace')
                require(has_namespace_fd(proc, namespace), 'pasta target does not match the pinned namespace')
                require(process_start(proc) == started, 'pasta process changed during verification')
                found.append((pid, started, executable))
        except FileNotFoundError:
            continue
    require(len(found) == 1, 'Expected one direct pasta helper for this namespace')
    return found[0]


def filters(ns, tap, blocked):
    batch = rules(tap, blocked)
    ns('tc', 'qdisc', 'add', 'dev', tap, 'clsact')
    base = ('tc', 'filter', 'add', 'dev', tap, 'egress', 'protocol')
    ns(*base, 'all', 'pref', '30', 'matchall', 'action', 'gact', 'drop')
    ns(*base, 'arp', 'pref', '20', 'matchall', 'action', 'gact', 'pass')
    ns(*base, 'ip', 'pref', '10', 'handle', MARK, 'fw', 'action', 'gact', 'pass')
    ns('nft', '-f', '-', input=batch)


def readback(ns, tap):
    tc = json.loads(ns('tc', '-j', 'filter', 'show', 'dev', tap, 'egress'))
    actions = []
    for row in tc:
        opt = row.get('options', {})
        opt.pop('rule_hit', None)
        for action in opt.get('actions', []):
            action.pop('stats', None)
            action.pop('used_hw_stats', None)
            actions.append((row['pref'], row['protocol'], row['kind'], action['control_action']['type']))
    require(actions == [(10, 'ip', 'fw', 'pass'), (20, 'arp', 'matchall', 'pass'),
                        (30, 'all', 'matchall', 'drop')], 'Unexpected tc gate')
    marks = [r['options']['fw'] for r in tc if 'fw' in r.get('options', {})]
    require(marks == [{'mark': MARK, 'mask': '0xffffffff'}], 'Unexpected tc mark or mask')

    # Stateless output excludes counters. Except for live lease elements,
    # keep the entire ruleset, including other tables, flags and set timeouts.
    nft = json.loads(ns('nft', '-j', '-s', 'list', 'ruleset'))['nftables']

    def entries(kind):
        return [obj[kind] for obj in nft if kind in obj and obj[kind]['family'] == 'inet' and
                obj[kind]['table'] == 'pi_work']

    leases = [s for s in entries('set') if s['name'] == 'live']
    chains = {c['hook']: c.get('policy') for c in entries('chain') if 'hook' in c}
    output = [r['expr'] for r in entries('rule') if r['chain'] == 'output']
    require(len(leases) == 1 and leases[0]['type'] == 'ifname' and leases[0]['timeout'] == 10 and
            leases[0]['flags'] == ['timeout'], 'Missing or invalid nftables lease set')
    mark = int(MARK, 16)
    require(chains == {'input': 'drop', 'output': 'drop'} and len(output) == 2 and
            {'drop': None} in output[0] and any(s.get('match', {}).get('right') == '@blocked' for s in output[0]) and
            {'accept': None} in output[1] and {'@live', tap} <= {m['right'] for s in output[1]
                if (m := s.get('match')) and isinstance(m['right'], str)} and
            any(m.get('key') == {'meta': {'key': 'mark'}} and m['value'] in (mark, MARK, f'0x{mark:08x}')
                for s in output[1] if (m := s.get('mangle'))),
            'Missing nftables policy')
    leases[0].pop('elem', None)
    return nft, tc


def drain_network_events(events):
    for count in range(256):
        try:
            # Only readiness matters; recv discards the rest of the datagram.
            # Socket errors (including ENOBUFS on event loss) must propagate.
            require(events.recv(1, socket.MSG_DONTWAIT), 'Host network monitor closed')
        except BlockingIOError:
            return count > 0
    raise ValueError('Host network event backlog; restart')


def host_network(config, events, expected=None):
    for _ in range(3):
        drain_network_events(events)
        addresses = json.loads(run('ip', '-j', '-4', 'addr', 'show'))
        routes = json.loads(run('ip', '-j', '-4', 'route', 'show', 'table', 'all'))
        routing_rules = json.loads(run('ip', '-j', '-4', 'rule', 'show'))
        link, = json.loads(run('ip', '-j', 'link', 'show', 'dev', config['uplink']))
        # Ignore countdowns, not address flags or route/rule order. Do not
        # include unrelated interfaces' link-state fields in the address dump.
        addresses = sorted(
            (dict(ifindex=row['ifindex'], ifname=row['ifname'], addr_info=[
                {k: v for k, v in addr.items() if k not in ('valid_life_time', 'preferred_life_time')}
                for addr in row['addr_info']]) for row in addresses if row['addr_info']),
            key=lambda row: row['ifindex'])
        routes = [{k: v for k, v in row.items() if k != 'expires'} for row in routes]
        uplink = {k: link[k] for k in ('ifindex', 'ifname', 'flags', 'operstate', 'carrier', 'linkmode',
                                      'mtu', 'master', 'group', 'link', 'link_index', 'link_netnsid',
                                      'link_type', 'address') if k in link}
        require(uplink['ifname'] == config['uplink'], 'Unexpected host uplink')
        current = addresses, routes, routing_rules, uplink
        require(expected is None or current == expected, 'Host network changed; restart')
        # The dumps are separate queries. Retry if an event arrived during
        # the readback rather than granting a lease from a possibly stale view.
        if not drain_network_events(events):
            return current
    raise ValueError('Could not verify stable host network state; restart')


def supervise(ns, tap, config, events, network, check):
    before = readback(ns, tap)
    print('installed', flush=True)
    require(sys.stdin.readline() == 'verify\n', 'Launcher disconnected')
    delay = 0
    while True:
        ready, _, _ = select.select([events, sys.stdin], [], [], delay)
        if sys.stdin in ready:
            return
        require(site_config() == config, 'Policy changed; restart')
        check()
        require(readback(ns, tap) == before, 'Filters changed; restart')
        host_network(config, events, network)
        ns('nft', '-f', '-', input=f'flush set inet pi_work live\nadd element inet pi_work live {{ "{tap}" }}\n')
        if not delay:
            print('verified', flush=True)
            delay = 3


def guard(pid, inode, key):
    # Only the installed program enters this branch. No host Podman commands,
    # workspace paths, caller-provided rule text or agent commands run as root.
    uid = int(os.environ['SUDO_UID'])
    require(uid > 0 and pid > 1, 'Missing rootless caller')
    config = site_config()
    proc = Path('/proc') / str(pid) / 'ns/net'
    with socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, socket.NETLINK_ROUTE) as events, proc.open('rb') as pinned:
        # RTMGRP_LINK | IPV4_IFADDR | IPV4_ROUTE | IPV4_RULE
        events.bind((0, 0x01 | 0x10 | 0x40 | 0x80))
        network = host_network(config, events)
        addresses, routes, _, _ = network
        blocked = policy(config, addresses, routes)
        fd = pinned.fileno()
        namespace = os.fstat(fd)
        require(namespace.st_ino == inode and not os.path.samestat(namespace, os.stat('/proc/self/ns/net')),
                'Refusing host or mismatched namespace')
        mappings = [map(int, row.split()) for row in Path(f'/proc/{pid}/uid_map').read_text().splitlines()]
        require(any(start <= 1000 < start + size and host + 1000 - start == uid
                    for start, host, size in mappings), 'Target does not map dev to the rootless caller')
        helper = check_pasta(config['uplink'], key, namespace)

        def ns(*command, **kwargs):
            return run('nsenter', f'--net=/proc/self/fd/{fd}', '--', *command, pass_fds=(fd,), **kwargs)

        def check():
            require(os.path.samestat(proc.stat(), namespace) and check_pasta(config['uplink'], key, namespace) == helper,
                    'Network namespace or pasta changed')
            require(only_interface() == tap and not ns('ip', '-6', 'route', 'show', 'default'),
                    'Unexpected network interface or IPv6')

        def only_interface():
            links = json.loads(ns('ip', '-j', 'link', 'show'))
            name, = [link['ifname'] for link in links if link['ifname'] != 'lo']
            return name

        tap = only_interface()
        check()
        require(not ns('nft', 'list', 'tables'), 'Not a fresh network namespace')
        filters(ns, tap, blocked)
        try:
            supervise(ns, tap, config, events, network, check)
        finally:
            # Keep tc closed until the namespace is destroyed, even on failure.
            ns('nft', 'delete', 'table', 'inet', 'pi_work')


def workspace_path(arg):
    root = Path(arg).resolve(strict=True)
    require(root.is_dir() and root != Path('/tmp') and not any(ch in str(root) for ch in ',:"\n\r'),
            'Invalid workspace path')
    home = Path.home()
    for reserved in (PROGRAM, CONFIG, home / '.config', home / '.local', home / '.ssh', home / '.pi',
                     Path('/run'), Path('/proc'), Path('/sys'), Path('/dev'), Path('/etc'), Path('/usr')):
        require(not root.is_relative_to(reserved) and not reserved.is_relative_to(root),
                f'Workspace overlaps protected path: {reserved}')
    return root


STATE_TARGET = '/home/dev/.pi'
PROMPT_TARGET = STATE_TARGET + '/agent/APPEND_SYSTEM.md'


class Mount(NamedTuple):
    device: str
    root: Path
    target: Path
    mode: str
    id: int
    parent: int
    filesystem: str


def mountinfo(data):
    def path(field):
        return Path(os.fsdecode(re.sub(rb'\\([0-7]{3})', lambda m: bytes([int(m[1], 8)]), field)))

    mounts = []
    for line in data.split(b'\n'):
        if not line:
            continue
        fields, separator, fs_fields = line.partition(b' - ')
        parts, fs = fields.split(), fs_fields.split()
        require(separator and len(parts) >= 6 and len(fs) >= 3, 'Invalid kernel mount info')
        modes = {b'ro', b'rw'} & set(parts[5].split(b','))
        require(len(modes) == 1, 'Invalid kernel mount permissions')
        mounts.append(Mount(parts[2].decode(), path(parts[3]), path(parts[4]), modes.pop().decode(),
                            int(parts[0]), int(parts[1]), fs[0].decode()))
    require(any(m.target == Path('/') for m in mounts), 'Missing root mount')
    return mounts


def host_mounts():
    return mountinfo(Path('/proc/self/mountinfo').read_bytes())


def covering_mount(path, mounts):
    covering = [m for m in mounts if path.is_relative_to(m.target)]
    require(len({m.target for m in covering}) == len(covering), f'Ambiguous stacked mounts at {path}')
    current, = [m for m in covering if m.target == Path('/')]
    # A mount under an overmounted directory may remain listed in mountinfo
    # but is not reachable through the visible parent mount.
    for child in sorted(covering, key=lambda m: len(m.target.parts)):
        if child.parent == current.id and child.target != current.target:
            current = child
    return current


def backing_path(path, mount):
    return mount.root / path.relative_to(mount.target)


def locate(path, mounts):
    # Compare aliases in the filesystem's mountinfo coordinates, not by the
    # inode's st_dev (which identifies a subvolume on Btrfs).
    mount = covering_mount(path, mounts)
    return mount.device, backing_path(path, mount)


def overlap_path(root, protected):
    if protected.is_relative_to(root):
        return protected.relative_to(root)
    if root.is_relative_to(protected):
        return Path('.')
    return None


def no_writable_aliases(mounts, protected):
    for mount in mounts:
        if mount.mode != 'rw':
            continue
        for device, source in protected:
            relative = overlap_path(mount.root, source) if mount.device == device else None
            if relative is not None:
                target = mount.target / relative
                # The writable Strict agent directory is safe only where the
                # file is actually shadowed by its separate read-only mount.
                if covering_mount(target, mounts) == mount:
                    raise ValueError(f'Writable alias of a shared Work resource: {target}')


def check_workspace_aliases(workspace, mounts, protected):
    parent = covering_mount(workspace, mounts)
    reachable = [(parent.device, backing_path(workspace, parent))]
    reachable += [(m.device, m.root) for m in mounts if workspace in m.target.parents]
    require(not any(dev == source_dev and overlap_path(root, source) is not None
                    for dev, root in reachable for source_dev, source in protected),
            'Workspace overlaps shared-resource host path (including bind aliases)')


def resource_paths(base):
    return [(base / 'skills/karpathy-skills/skills', '/home/dev/.agents/skills/karpathy'),
            (base / 'skills/mattpocock-skills/skills', '/home/dev/.agents/skills/mattpocock'),
            (base / 'agent/APPEND_SYSTEM.md', PROMPT_TARGET)]


def check_unshared_workspace(workspace, mounts, home):
    # An unshared session must not gain a writable path to resources still in
    # use by a previous opt-in session after the marker has been removed.
    paths = [p for p, _ in resource_paths(home / '.local/share/pi')]
    paths.append(home / '.config/pi-sandbox')
    check_workspace_aliases(workspace, mounts, [locate(p.resolve(strict=True), mounts) for p in paths if p.exists()])


def shared_marker(home):
    directory = home / '.config/pi-sandbox'
    marker = directory / 'work-shared-resources'
    for path in (directory.parent, directory, marker):
        try:
            mode = path.lstat().st_mode
        except FileNotFoundError:
            return None
        require((stat.S_ISREG if path == marker else stat.S_ISDIR)(mode),
                f'Invalid Work shared-resource marker path: {path}')
    return marker


def shared_work_resources(root, mounts, *, online):
    home = Path.home().resolve(strict=True)
    marker = shared_marker(home)
    if marker is None:
        check_unshared_workspace(root, mounts, home)
        base, resources = None, []
    else:
        base = home / '.local/share/pi'
        for path in (base, marker.parent):
            require(overlap_path(root, path) is None, f'Work workspace overlaps shared-resource host path: {path}')
        resources = resource_paths(base)

    if online:
        owned = home / '.config/pi-sandbox/work-online-skills'
        try:
            mode = owned.lstat().st_mode
        except FileNotFoundError:
            pass  # Only an absent directory opts out; dangling links are invalid.
        else:
            # Keep the tree inside the marker directory's existing alias protection.
            require(stat.S_ISDIR(mode) and covering_mount(owned, mounts) == covering_mount(owned.parent, mounts),
                    f'Invalid Work Online skill directory: {owned}')
            resources.append((owned, '/home/dev/.agents/skills/owned'))

    for source, target in resources:
        require(not any(ch in str(source) for ch in ',:"\n\r') and os.access(source, os.R_OK)
                and source.resolve(strict=True) == source, f'Missing, unreadable or symlinked Work resource: {source}')
        nested = next((m.target for m in mounts if source in m.target.parents), None)
        require(nested is None, f'Nested mount in Work resource: {nested}')
        if target == PROMPT_TARGET:
            st = source.lstat()
            require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1, f'Invalid shared prompt file: {source}')
            continue
        require(source.is_dir(), f'Expected a skill directory: {source}')
        pending, has_skill = [source], False
        while pending:
            with os.scandir(pending.pop()) as entries:
                for entry in entries:
                    require(entry.name != '.git', f'Invalid shared skill entry: {entry.path}')
                    if entry.is_dir(follow_symlinks=False):
                        pending.append(entry.path)
                    else:
                        st = entry.stat(follow_symlinks=False)
                        require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1,
                                f'Invalid shared skill entry: {entry.path}')
                        has_skill |= entry.name == 'SKILL.md' and os.access(entry.path, os.R_OK)
        require(has_skill, f'No readable SKILL.md in Work resource: {source}')
    if marker is not None:
        check_workspace_aliases(root, mounts, [locate(p, mounts) for p in (base, marker.parent, *(s for s, _ in resources))])
    return base, resources


def running_container_mounts(podman, cid):
    inspect = (*podman, 'container', 'inspect', '--format', '{{.State.Status}} {{.State.Pid}}', cid)
    state = run(*inspect)
    match = re.fullmatch(r'running ([1-9][0-9]*)', state)
    require(match and int(match[1]) > 1, f'Cannot verify running container: {cid}')
    proc = Path('/proc') / match[1]
    started = process_start(proc)
    # Do not trust an executable in another container to report its mounts.
    mounts = mountinfo((proc / 'mountinfo').read_bytes())
    require(run(*inspect) == state and process_start(proc) == started, f'Container changed during mount check: {cid}')
    return mounts


def check_running_containers(podman, protected):
    ids = run(*podman, 'ps', '--no-trunc', '--filter', 'status=running', '--format', '{{.ID}}')
    for cid in ids.splitlines():
        require(re.fullmatch('[0-9a-f]{64}', cid), 'Invalid running container ID')
        no_writable_aliases(running_container_mounts(podman, cid), protected)


def mount_identity(path, mounts, mode):
    mount = covering_mount(path, mounts)
    fd = os.open(path, os.O_PATH | os.O_NOFOLLOW)
    try:
        st = os.fstat(fd)
        require(not stat.S_ISLNK(st.st_mode), f'Unexpected symlink at {path}')
        if mount.filesystem == 'btrfs':
            # mountinfo reports the superblock device, while Btrfs getattr
            # reports the inode's subvolume device. Match the opened object to
            # the mount by kernel ID and retain both identities for readback.
            info = Path(f'/proc/self/fdinfo/{fd}').read_bytes()
            match = re.search(rb'^mnt_id:[ \t]+([0-9]+)$', info, re.MULTILINE)
            matches = match is not None and int(match[1]) == mount.id
        else:
            matches = mount.device == f'{os.major(st.st_dev)}:{os.minor(st.st_dev)}'
        require(matches, f'Unexpected filesystem at {path}')
        return [mode, mount.device, str(backing_path(path, mount)), f'{st.st_dev}:{st.st_ino}']
    finally:
        os.close(fd)


def work_mount_plan(podman, workspace, *, online):
    mounts = host_mounts()
    base, shared = shared_work_resources(workspace, mounts, online=online)
    plan = {'/workspace': mount_identity(workspace, mounts, 'rw')}
    for source, target in shared:
        plan[target] = mount_identity(source, mounts, 'ro')
    if shared:
        protected = [(device, Path(path)) for mode, device, path, _ in plan.values() if mode == 'ro']
        protected.append(locate(Path.home().resolve(strict=True) / '.config/pi-sandbox', mounts))
        check_running_containers(podman, protected)
    return base, shared, plan


def state_mount(podman, volume, shared_prompt):
    path = Path(run(*podman, 'volume', 'inspect', '--format', '{{.Mountpoint}}', volume))
    require(path.is_absolute() and path.resolve(strict=True) == path, 'Invalid Work state volume mountpoint')
    if shared_prompt:
        for relative, kind in (('agent', stat.S_ISDIR), ('agent/APPEND_SYSTEM.md', stat.S_ISREG)):
            try:
                mode = (path / relative).lstat().st_mode
            except FileNotFoundError:
                break
            require(kind(mode), f'Invalid Work state mount target: {relative}')
    return mount_identity(path, host_mounts(), 'rw')


# Exact runtime targets observed on the host. Kernel-managed mounts have
# fixed filesystem types; the image root and Podman-owned file binds inherit
# their backing filesystem from storage and may use different host drivers.
WORK_SYSTEM_MOUNTS = {
    '/dev': ('tmpfs', 'rw'), '/dev/shm': ('tmpfs', 'rw'),
    '/dev/pts': ('devpts', 'rw'), '/dev/mqueue': ('mqueue', 'rw'),
    '/proc': ('proc', 'rw'), '/sys': ('sysfs', 'ro'), '/sys/fs/cgroup': ('cgroup2', 'ro'),
    **{p: ('proc', 'ro') for p in ('/proc/asound', '/proc/bus', '/proc/fs', '/proc/irq',
                                  '/proc/sys', '/proc/sysrq-trigger')},
    **{p: ('tmpfs', 'ro') for p in ('/proc/acpi', '/proc/scsi', '/sys/firmware', '/sys/devices/virtual/powercap')},
}
WORK_DEVICE_TARGETS = {'/dev/null', '/dev/zero', '/dev/full', '/dev/tty', '/dev/random', '/dev/urandom'}
WORK_MASKED_DEVICE_TARGETS = {'/proc/kcore', '/proc/keys', '/proc/timer_list', '/proc/interrupts'}


def is_work_system_mount(mount, online):
    target = str(mount.target)
    if target == '/':
        return mount.mode == 'rw'
    if target == '/run/podman-init':
        return mount.mode == 'ro' and mount.root != Path('/')
    if target in ('/run/.containerenv', '/etc/hostname', '/etc/resolv.conf' if online else '/etc/hosts'):
        return mount.mode == 'rw' and mount.root != Path('/')
    if target in WORK_DEVICE_TARGETS or target in WORK_MASKED_DEVICE_TARGETS:
        return (mount.filesystem in ('devtmpfs', 'tmpfs')
                and mount.mode == ('rw' if target in WORK_DEVICE_TARGETS else 'ro'))
    if re.fullmatch(r'/sys/devices/system/cpu/cpu[0-9]+/thermal_throttle', target):
        return (mount.filesystem, mount.mode) == ('tmpfs', 'ro')
    return WORK_SYSTEM_MOUNTS.get(target) == (mount.filesystem, mount.mode)


def probe_work_mounts(podman, cid, targets):
    raw = sp.check_output([*podman, 'exec', '--workdir', '/', cid, '/bin/sh', '-ec', '''
        /bin/cat /proc/self/mountinfo
        printf '\\n'
        for path do
            test "$(/usr/bin/realpath -e -- "$path")" = "$path"
            /usr/bin/stat -Lc '%d:%i' -- "$path"
        done
    ''', 'sh', *targets], timeout=30)
    table, sep, objects = raw.partition(b'\n\n')
    identities = objects.decode('ascii').splitlines()
    require(sep and len(identities) == len(targets), 'Missing effective Work mount identities')
    return mountinfo(table), identities


def verify_work_mounts(podman, cid, expected, *, online):
    mounts, identities = probe_work_mounts(podman, cid, expected)
    by_target = {}
    for mount in mounts:
        target = str(mount.target)
        require(target not in by_target, f'Unexpected stacked Work mounts: {target}')
        require(target in expected or is_work_system_mount(mount, online),
                f'Unexpected effective Work mount: {target} ({mount.filesystem}, {mount.mode})')
        by_target[target] = mount
    for (target, (mode, device, root, obj)), actual_obj in zip(expected.items(), identities):
        mount = by_target.get(target)
        require(mount is not None and covering_mount(Path(target), mounts) == mount
                and (mount.device, mount.root, mount.mode, actual_obj) == (device, Path(root), mode, obj),
                f'Unexpected effective Work mount: {target}')
    no_writable_aliases(mounts, [(device, Path(root)) for mode, device, root, _ in expected.values() if mode == 'ro'])


def session(podman, tmp, root, command):
    _, shared, mount_plan = work_mount_plan(podman, root, online=True)
    config = site_config()
    workspace_id = hashlib.sha256(os.fsencode(root)).hexdigest()[:24]
    volume = f'pi-work-{workspace_id}-pi-state'
    net = 'pasta:' + ','.join(pasta_options(config['uplink']))
    shared_args = [arg for source, target in shared for arg in (
        '--mount', f'type=bind,src={source},dst={target},ro,bind-nonrecursive')]
    expected_mounts = {'/workspace': ('bind', str(root), True), '/home/dev/.pi': ('volume', volume, True)}
    expected_mounts.update({target: ('bind', str(source), False) for source, target in shared})
    # Match Offline Compose: implicit creation uses the container's mapped
    # root owner, preventing host traversal of a fresh 0700 volume.
    run(*podman, 'volume', 'create', '--ignore', volume)
    cid = run(*podman, 'create', '--name', tmp.name, '--cidfile', str(tmp / 'cid'),
              '--pull=never', '--restart=no', '--network', net,
              '--dns', config['dns'], '--dns-search=.', '--no-hosts', '--http-proxy=false', '--init',
              '--no-healthcheck', '--image-volume=ignore', '--user', 'dev', '--userns=keep-id:uid=1000,gid=1000',
              '--cap-drop=ALL', '--security-opt=no-new-privileges', '--workdir', '/workspace',
              '--mount', f'type=bind,src={root},dst=/workspace,bind-nonrecursive',
              '--volume', f'{volume}:/home/dev/.pi', *shared_args,
              '--entrypoint', '/bin/sleep', 'pi-agent:local', 'infinity')
    require(re.fullmatch('[0-9a-f]{64}', cid), 'Invalid container ID')
    mount_plan[STATE_TARGET] = state_mount(podman, volume, PROMPT_TARGET in mount_plan)
    run(*podman, 'init', cid)

    def identity(status):
        info, = json.loads(run(*podman, 'container', 'inspect', cid))
        state = info['State']
        require(state['Status'] == status and state['Pid'] > 1, 'Unexpected container state')
        mounts = info['Mounts']
        require(len(mounts) == len(expected_mounts) and all(isinstance(m.get('RW'), bool) for m in mounts)
                and {m['Destination']: (m['Type'], m.get('Name' if m['Type'] == 'volume' else 'Source'), m['RW'])
                     for m in mounts} == expected_mounts, 'Unexpected mounts')
        key = info['NetworkSettings']['SandboxKey']
        require(key.startswith('/'), 'No sandbox key')
        return str(state['Pid']), run(*podman, 'unshare', 'stat', '-Lc', '%i', '--', key), key

    initial = identity('initialized')
    with sp.Popen(['sudo', '-n', str(PROGRAM), '--guard', *initial], stdin=sp.PIPE, stdout=sp.PIPE,
                  text=True) as watcher:
        require(watcher.stdout.readline() == 'installed\n', 'Filter installation failed')
        require(identity('initialized') == initial, 'Namespace changed before start')
        run(*podman, 'start', cid)
        require(identity('running') == initial, 'Namespace changed on start')
        verify_work_mounts(podman, cid, mount_plan, online=True)
        run(*podman, 'exec', cid, 'sh', '-ec', '''
            test "$(id -u):$(id -g)" = 1000:1000
            test "$(readlink /proc/1/exe)" = /run/podman-init
            test ! -e /dev/net/tun
            test ! -S /run/podman/podman.sock
            test ! -S /var/run/docker.sock
            awk -v dns="$1" '$1 == "nameserver" {n++; if ($2 != dns) bad=1} END {exit (n != 1 || bad)}' /etc/resolv.conf
            for status in /proc/1/status /proc/self/status; do
                awk '/^Cap(Inh|Prm|Eff|Bnd|Amb):/ {n++; if ($2 !~ /^0+$/) bad=1}
                     /^NoNewPrivs:/ {nn++; if ($2 != 1) bad=1}
                     END {exit (bad || n != 5 || nn != 1)}' "$status"
            done
        ''', 'sh', config['dns'])
        watcher.stdin.write('verify\n')
        watcher.stdin.flush()
        require(watcher.stdout.readline() == 'verified\n', 'Filter verification failed')
        require(identity('running') == initial and site_config() == config and watcher.poll() is None,
                'Session invalidated')
        tty = ['-t'] if sys.stdin.isatty() else []
        client = sp.Popen([*podman, 'exec', '-i', *tty, cid, *command])
        try:
            while watcher.poll() is None:
                try:
                    return client.wait(timeout=0.5)
                except sp.TimeoutExpired:
                    pass
            raise ValueError('Network guard stopped')
        finally:
            if client.poll() is None:
                client.terminate()


def checkout_check(args):
    # Used only by the checkout's Offline/Strict wrapper, never by the installed
    # launcher or privileged guard. No container lifecycle operations here.
    require(sys.flags.isolated and os.geteuid() != 0, 'Use rootless Python in isolated mode')
    match args:
        case ['--offline-plan', workspace, podman]:
            base, _, plan = work_mount_plan([podman], Path(workspace), online=False)
            print(base or '')
            print(json.dumps(plan))
        case ['--offline-state', podman, volume, plan]:
            print(json.dumps(state_mount([podman], volume, PROMPT_TARGET in json.loads(plan))))
        case ['--offline-verify', podman, cid, plan, volume_identity]:
            expected = json.loads(plan)
            expected[STATE_TARGET] = json.loads(volume_identity)
            verify_work_mounts([podman], cid, expected, online=False)
        case ['--strict-workspace', workspace]:
            check_unshared_workspace(Path(workspace).resolve(strict=True), host_mounts(), Path.home().resolve(strict=True))
        case _:
            raise ValueError('Use the installed Work Online launcher or sandbox wrapper')


def main():
    if Path(__file__) != PROGRAM:
        return checkout_check(sys.argv[1:])
    os.chdir('/')
    os.environ.update(PATH='/usr/sbin:/usr/bin:/sbin:/bin', LC_ALL='C')
    require(Path(__file__) == PROGRAM and sys.flags.isolated, f'Use the installed {PROGRAM}')
    trusted(PROGRAM)
    if os.geteuid() == 0:
        require(len(sys.argv) == 5 and sys.argv[1] == '--guard', 'Launch as the rootless Podman user')
        return guard(int(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
    require(len(sys.argv) >= 2 and os.path.isabs(sys.argv[1]), 'Usage: pi-work-online /workspace/path [COMMAND ...]')
    root = workspace_path(sys.argv[1])
    require(run('podman', '--remote=false', 'info', '--format', '{{.Host.Security.Rootless}}') == 'true',
            'Rootless local Podman required')
    sp.run(['sudo', '-v'], check=True)
    with tempfile.TemporaryDirectory(prefix='pi-work-', dir='/tmp') as tmp:
        override = Path(tmp) / 'containers.conf'
        override.write_text('[network]\npasta_options = []\n')
        os.environ['CONTAINERS_CONF_OVERRIDE'] = str(override)
        podman = ['podman', '--remote=false', '--default-mounts-file=/dev/null', f'--hooks-dir={tmp}']
        print(f'Work session: {Path(tmp).name}', file=sys.stderr)
        try:
            return session(podman, Path(tmp), root, sys.argv[2:] or ['zsh'])
        finally:
            cidfile = Path(tmp) / 'cid'
            if cidfile.exists():
                run(*podman, 'rm', '--ignore', '--force', '--time', '2', '--cidfile', str(cidfile))


if __name__ == '__main__':
    def interrupted(signum, frame):
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError, sp.SubprocessError) as error:
        sys.exit(f'Work Mode: {error}')
