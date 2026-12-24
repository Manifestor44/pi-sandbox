#!/usr/bin/python3 -I
"""No Podman, sudo, network namespace or kernel rule changes in this suite."""

import errno
import hashlib
import importlib.util
import io
import ipaddress
import json
import os
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import Mock, patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('online', ROOT / 'scripts/work-online.py')
work = importlib.util.module_from_spec(spec)
spec.loader.exec_module(work)
fixture = runpy.run_path(str(ROOT / 'tests/work_mount_fixture.py'))
CONFIG = dict(uplink='eno1', dns='9.9.9.9', internal=['198.18.0.0/16'], wan_hairpin=['203.0.113.50'])
ROUTES = [dict(dst='default', dev='eno1', gateway='198.51.100.1'),
          dict(dst='198.19.0.0/16', dev='vpn0', table=90)]
ADDRESS = dict(local='198.51.100.10', prefixlen=24, valid_life_time=300, preferred_life_time=300)
UPLINK = dict(ifindex=2, ifname='eno1', flags=['UP', 'LOWER_UP'], operstate='UP', mtu=1500)
IDLE_LINK = dict(ifindex=3, ifname='wlan0', flags=['NO-CARRIER', 'UP'], operstate='DOWN', addr_info=[])
HOST = dict(addr=[UPLINK | dict(addr_info=[ADDRESS]), IDLE_LINK], route=[ROUTES[0] | dict(expires=300), ROUTES[1]],
            rule=[dict(priority=32766, src='all', table='main')], link=[UPLINK])

# The mock topology uses only documentation and benchmarking ranges. Omit
# those defaults in topology tests so each block must come from the fixture.
TOPOLOGY_SPECIAL = [net for net in work.SPECIAL if net not in {
    '192.0.2.0/24', '198.51.100.0/24', '203.0.113.0/24', '198.18.0.0/15',
}]


class PolicyTests(unittest.TestCase):
    def test_denies_special_addresses_without_site_blocks(self):
        config = CONFIG | dict(internal=[], wan_hairpin=[])
        blocked = work.policy(config, [], [dict(dst='default', dev=config['uplink'])])
        networks = [ipaddress.IPv4Network(x) for x in blocked.split(', ')]
        for ip in ('0.0.0.0', '10.42.10.1', '100.100.100.100', '127.0.0.1', '169.254.1.1',
                   '169.254.1.2', '169.254.169.254', '172.31.0.1', '192.168.1.2', '192.0.2.1',
                   '198.19.1.1', '198.51.100.1', '203.0.113.1', '224.0.0.1', '255.255.255.255'):
            self.assertTrue(any(ipaddress.IPv4Address(ip) in net for net in networks), ip)

    @patch.object(work, 'SPECIAL', TOPOLOGY_SPECIAL)
    def test_denies_host_connected_routed_configured_and_hairpin_addresses(self):
        addresses = [dict(addr_info=[dict(local='203.0.113.70', prefixlen=32),
                                     dict(local='192.0.2.10', prefixlen=24)])]
        blocked = work.policy(CONFIG, addresses, ROUTES)
        networks = [ipaddress.IPv4Network(x) for x in blocked.split(', ')]
        for ip in ('198.18.42.1', '203.0.113.50', '198.51.100.1', '198.19.42.1', '203.0.113.70', '192.0.2.20'):
            self.assertTrue(any(ipaddress.IPv4Address(ip) in net for net in networks), ip)
        for ip in ('1.1.1.1', '8.8.8.8', '9.9.9.9', '203.0.113.51', '203.0.113.71'):
            self.assertFalse(any(ipaddress.IPv4Address(ip) in net for net in networks), ip)
        rules = work.rules('tap0', blocked)
        self.assertIn('policy drop;', rules)
        self.assertLess(rules.index('ip daddr @blocked counter drop'), rules.index('meta mark set'))
        self.assertIn('oifname @live meta nfproto ipv4', rules)
        self.assertIn('timeout 10s', rules)
        self.assertNotIn(CONFIG['dns'], rules)

    @patch.object(work, 'SPECIAL', TOPOLOGY_SPECIAL)
    def test_invalid_or_incomplete_site_policy_fails_closed(self):
        for changes in (dict(internal=['::/0']), dict(internal='10.0.0.0/8'),
                        dict(internal=['0.0.0.0/0']), dict(wan_hairpin=['bad']),
                        dict(dns='192.168.1.1'), dict(dns='198.19.42.1'), dict(uplink='other')):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                work.policy(CONFIG | changes, [], ROUTES)
        with self.assertRaises(ValueError):
            work.policy({'uplink': 'eno1', 'dns': '9.9.9.9'}, [], ROUTES)

    def test_never_trust_the_checkout_or_mount_the_host_control_plane(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'config.json'
            path.touch()
            with self.assertRaises(ValueError):
                work.trusted(path)
        for path in ('/', '/tmp', '/etc', '/run', str(Path.home())):
            with self.assertRaises(ValueError):
                work.workspace_path(path)


class GuardTests(unittest.TestCase):
    def test_tc_drops_unmarked_ip_even_if_nft_disappears(self):
        ns = Mock()
        work.filters(ns, 'tap0', '127.0.0.0/8')
        commands = [' '.join(call.args) for call in ns.call_args_list]
        self.assertIn('protocol all pref 30 matchall action gact drop', commands[1])
        self.assertIn('protocol arp pref 20 matchall action gact pass', commands[2])
        self.assertIn(f'handle {work.MARK} fw action gact pass', commands[3])
        self.assertEqual(commands[4], 'nft -f -')
        with self.assertRaises(ValueError):
            work.readback(Mock(return_value='[]'), 'tap0')

    def readback_fixture(self):
        tc = []
        for pref, proto, kind, verdict in [(10, 'ip', 'fw', 'pass'), (20, 'arp', 'matchall', 'pass'),
                                           (30, 'all', 'matchall', 'drop')]:
            action = {'control_action': {'type': verdict}}
            tc.append(dict(pref=pref, protocol=proto, kind=kind, options={'actions': [action]}))
        tc[0]['options']['fw'] = dict(mask='0xffffffff', mark=work.MARK)
        owner = dict(family='inet', table='pi_work')
        nft = [
            {'set': dict(owner, name='blocked', type='ipv4_addr', elem=['127.0.0.0/8'])},
            {'set': dict(owner, name='live', type='ifname', flags=['timeout'], timeout=10)},
            *({'chain': dict(owner, hook=hook, policy='drop')} for hook in ('input', 'output')),
            {'rule': dict(owner, chain='output', expr=[{'match': {'right': '@blocked'}},
                                                       {'counter': None}, {'drop': None}])},
            {'rule': dict(owner, chain='output', expr=[{'match': {'right': 'tap0'}},
                                                       {'match': {'right': '@live'}},
                                                       {'mangle': {'key': {'meta': {'key': 'mark'}},
                                                                   'value': int(work.MARK, 16)}},
                                                       {'accept': None}])},
        ]
        return nft, tc

    def readback(self, nft, tc):
        ns = Mock(side_effect=[json.dumps(tc), json.dumps({'nftables': nft})])
        snapshot = work.readback(ns, 'tap0')
        ns.assert_called_with('nft', '-j', '-s', 'list', 'ruleset')
        return snapshot

    def test_readback_requires_full_mark_and_default_drop(self):
        nft, tc = self.readback_fixture()
        self.assertEqual(self.readback(nft, tc), (nft, tc))
        nft[2]['chain']['policy'] = 'accept'
        with self.assertRaisesRegex(ValueError, 'Missing nftables'):
            self.readback(nft, tc)
        tc[0]['options']['fw']['mask'] = '0x0'
        with self.assertRaisesRegex(ValueError, 'tc mark'):
            self.readback(nft, tc)

    def test_readback_ignores_lease_and_counters_but_not_policy(self):
        nft, tc = self.readback_fixture()
        before = self.readback(nft, tc)
        nft[1]['set']['elem'] = [{'elem': {'val': 'tap0', 'expires': 8}}]
        tc[-1]['options']['rule_hit'] = 5
        tc[-1]['options']['actions'][0].update(stats={'packets': 5}, used_hw_stats=[False])
        self.assertEqual(self.readback(nft, tc), before)
        nft[0]['set']['elem'] = ['10.0.0.0/8']
        self.assertNotEqual(self.readback(nft, tc), before)
        nft[0]['set']['elem'] = ['127.0.0.0/8']
        nft.append({'table': {'family': 'inet', 'name': 'unexpected'}})
        self.assertNotEqual(self.readback(nft, tc), before)
        nft[1]['set']['timeout'] = 60
        with self.assertRaisesRegex(ValueError, 'invalid nftables lease set'):
            self.readback(nft, tc)

    def supervise(self, wakeups, states=('same', 'same', 'same'), config=CONFIG, check=None, changes=()):
        self.ns = Mock()
        self.check = Mock(side_effect=check)
        stdin = io.StringIO('verify\n')
        pending = []
        host = HOST

        def recv(*args):
            if not pending:
                raise BlockingIOError
            event = pending.pop(0)
            if isinstance(event, OSError):
                raise event
            return b'\x20'  # First byte of a netlink notification; the payload isn't interpreted.

        events = Mock()
        events.recv.side_effect = recv
        wakeups, changes = iter(wakeups), iter(changes)

        def poll(*args):
            nonlocal host
            event = next(wakeups)
            host = HOST | next(changes, {})
            if event == 'stdin':
                return [stdin], [], []
            if event is not None:
                pending.append(event)
                return [events], [], []
            return [], [], []

        def ip(*args):
            return json.dumps(host[args[3] if args[2] == '-4' else args[2]])

        with patch.object(work, 'site_config', return_value=config), \
             patch.object(work, 'readback', side_effect=states), patch.object(work, 'run', side_effect=ip), \
             patch.object(work.sys, 'stdin', stdin), patch.object(work.sys, 'stdout', io.StringIO()), \
             patch.object(work.select, 'select', side_effect=poll):
            network = work.host_network(CONFIG, events)
            work.supervise(self.ns, 'tap0', CONFIG, events, network, self.check)

    def test_irrelevant_link_events_do_not_stop_lease_renewal(self):
        self.supervise(['RTM_NEWLINK', 'RTM_NEWLINK', 'stdin'], changes=({}, dict(
            addr=[IDLE_LINK | dict(mtu=1400), UPLINK | dict(addr_info=[ADDRESS | dict(valid_life_time=297)])],
            route=[ROUTES[0] | dict(expires=297), ROUTES[1]])))
        self.assertEqual(self.ns.call_count, 2)

    def test_no_lease_on_filter_drift_or_network_change_during_start(self):
        with self.assertRaisesRegex(ValueError, 'Filters changed'):
            self.supervise([None], ('before', 'after'))
        self.ns.assert_not_called()
        with self.assertRaisesRegex(ValueError, 'Host network changed'):
            self.supervise(['RTM_NEWLINK'], changes=(dict(link=[UPLINK | dict(ifindex=4)]),))
        self.ns.assert_not_called()

    def test_network_change_stops_refresh_and_never_recreates_rules(self):
        for changed in (dict(addr=[UPLINK | dict(addr_info=[ADDRESS | dict(local='198.51.100.11')]), IDLE_LINK]),
                        dict(route=[ROUTES[0] | dict(metric=100), ROUTES[1]]),
                        dict(rule=[HOST['rule'][0] | dict(table=90)]),
                        dict(link=[UPLINK | dict(flags=['UP', 'NO-CARRIER'], operstate='DOWN')])):
            with self.subTest(changed=changed), self.assertRaisesRegex(ValueError, 'Host network changed'):
                self.supervise([None, 'netlink'], changes=({}, changed))
            self.ns.assert_called_once()
            self.assertEqual(self.ns.call_args.kwargs['input'],
                             'flush set inet pi_work live\nadd element inet pi_work live { "tap0" }\n')

    def test_no_lease_on_policy_change_or_event_loss(self):
        with self.assertRaisesRegex(ValueError, 'Policy changed'):
            self.supervise([None], config=CONFIG | dict(internal=[]))
        self.ns.assert_not_called()
        with self.assertRaises(OSError) as caught:
            self.supervise([None, OSError(errno.ENOBUFS, 'netlink overflow')])
        self.assertEqual(caught.exception.errno, errno.ENOBUFS)
        self.ns.assert_called_once()

    def test_event_during_network_readback_forces_another_snapshot(self):
        events = Mock()
        events.recv.side_effect = [BlockingIOError, b'\x20', BlockingIOError, BlockingIOError, BlockingIOError]
        baseline = [HOST[k] for k in ('addr', 'route', 'rule', 'link')]
        changed = baseline[:3] + [[UPLINK | dict(master='vrf0')]]
        with patch.object(work, 'run', side_effect=map(json.dumps, baseline + baseline + changed)) as ip:
            network = work.host_network(CONFIG, Mock(recv=Mock(side_effect=BlockingIOError)))
            with self.assertRaisesRegex(ValueError, 'Host network changed'):
                work.host_network(CONFIG, events, network)
            self.assertEqual(ip.call_count, 12)

    def test_running_session_stops_renewing_after_nft_or_tc_drift(self):
        before = ('nft', 'tc')
        for changed in (('changed nft', 'tc'), ('nft', 'changed tc')):
            with self.subTest(changed=changed):
                with self.assertRaisesRegex(ValueError, 'Filters changed'):
                    self.supervise([None, None], (before, before, changed))
                self.ns.assert_called_once()
                self.assertEqual(self.check.call_count, 2)

    def test_running_session_stops_renewing_after_namespace_or_pasta_change(self):
        for component in ('Network namespace', 'pasta'):
            with self.subTest(component=component):
                with self.assertRaisesRegex(ValueError, component):
                    self.supervise([None, None], ('same', 'same'),
                                   check=[None, ValueError(f'{component} changed')])
                self.ns.assert_called_once()
                self.assertEqual(self.check.call_count, 2)


class PastaIdentityTests(unittest.TestCase):
    def test_matching_argv_is_not_enough_without_the_actual_target_fd(self):
        host_net = Path('/proc/self/ns/net')
        namespace = host_net.stat()
        key = '/run/example/netns'
        argv = ['pasta', '--config-net', *work.pasta_options('eno1'), '--dns-forward', '169.254.1.1',
                '--no-map-gw', '--quiet', '--map-guest-addr', '169.254.1.2', '--netns', key]
        with tempfile.TemporaryDirectory() as tmp:
            proc = Path(tmp) / '123'
            (proc / 'fd').mkdir(parents=True)
            (proc / 'ns').mkdir()
            (proc / 'ns/net').symlink_to(host_net)
            exe = Path(tmp) / 'passt.avx2'
            exe.touch()
            (proc / 'exe').symlink_to(exe)
            (proc / 'stat').write_text('123 (pasta) S ' + '0 ' * 18 + '999\n')
            (proc / 'cmdline').write_bytes(b'\0'.join(map(os.fsencode, argv)) + b'\0')
            fd = proc / 'fd/3'
            fd.symlink_to('/proc/self/ns/mnt')
            with patch.object(work, 'Path', return_value=Path(tmp)), patch.object(work, 'trusted'), \
                 patch.object(work, 'run', return_value='123 pasta'):
                with self.assertRaisesRegex(ValueError, 'pasta target does not match'):
                    work.check_pasta('eno1', key, namespace)
                fd.unlink()
                fd.symlink_to(host_net)
                self.assertEqual(work.check_pasta('eno1', key, namespace), ('123', '999', exe))


class KernelMountTests(unittest.TestCase):
    def test_reads_effective_mount_identity_from_the_live_kernel(self):
        target = Path('/dev/shm')
        host = work.host_mounts()
        mount = work.covering_mount(target, host)
        self.assertEqual(mount.target, target)
        # Execute only the probe in this process's namespace, without Podman.
        exec_adapter = ['/bin/sh', '-ec', 'shift 4; exec "$@"', 'probe']
        actual, objects = work.probe_work_mounts(exec_adapter, 'test', [str(target)])
        mode, device, root, obj = work.mount_identity(target, host, mount.mode)
        effective = work.covering_mount(target, actual)
        self.assertEqual((effective.mode, effective.device, str(effective.root), objects), (mode, device, root, [obj]))

    def test_btrfs_mount_device_is_not_the_subvolume_inode_device(self):
        target = Path('/dev/shm')
        mounts = work.host_mounts()
        original = work.covering_mount(target, mounts)
        # Keep the real fd/mount ID, but model Btrfs's separate superblock and
        # subvolume device numbers. No Btrfs image or host mount is needed here.
        superblock = original._replace(filesystem='btrfs', device='0:9999', root=Path('/@home'))
        index = mounts.index(original)
        mounts[index] = superblock
        st = target.stat()
        identity = work.mount_identity(target, mounts, 'rw')
        self.assertEqual(identity, ['rw', '0:9999', '/@home', f'{st.st_dev}:{st.st_ino}'])
        for impostor in (superblock._replace(id=superblock.id + 100000), superblock._replace(filesystem='ext4')):
            with self.subTest(impostor=impostor), self.assertRaisesRegex(ValueError, 'Unexpected filesystem'):
                mounts[index] = impostor
                work.mount_identity(target, mounts, 'rw')

    def test_btrfs_readback_still_requires_the_same_subvolume_inode(self):
        target = '/home/dev/.agents/skills/karpathy'
        mounts = work.mountinfo(
            b'1 0 0:999 / / rw - overlay overlay rw\n'
            b'2 1 0:36 /@home/dev/skills /home/dev/.agents/skills/karpathy ro - btrfs test rw\n')
        obj = f'{os.makedev(0, 71)}:256'
        expected = {target: ['ro', '0:36', '/@home/dev/skills', obj]}
        with patch.object(work, 'probe_work_mounts', return_value=(mounts, [obj])):
            work.verify_work_mounts([], 'fixture', expected, online=False)
        other_subvolume_inode = f'{os.makedev(0, 72)}:256'
        with patch.object(work, 'probe_work_mounts', return_value=(mounts, [other_subvolume_inode])):
            with self.assertRaisesRegex(ValueError, 'Unexpected effective Work mount'):
                work.verify_work_mounts([], 'fixture', expected, online=False)

    def test_btrfs_aliases_use_the_filesystem_root_not_the_mountpoint(self):
        root = b'1 0 0:999 / / rw - overlay overlay rw\n'
        mounts = work.mountinfo(root + b'2 1 0:36 /@home /home rw - btrfs test rw\n')
        protected = [work.locate(Path('/home/dev/skills'), mounts)]
        snapshot = b'2 1 0:36 /@snapshot/dev/skills /snapshot rw - btrfs test rw\n'
        alias = b'3 1 0:36 /@home/dev/skills /elsewhere rw - btrfs test rw\n'
        separate = work.mountinfo(root + snapshot)
        aliased = work.mountinfo(root + snapshot + alias)
        work.no_writable_aliases(separate, protected)
        work.check_workspace_aliases(Path('/snapshot'), separate, protected)
        with self.assertRaisesRegex(ValueError, 'Writable alias.*elsewhere'):
            work.no_writable_aliases(aliased, protected)
        with self.assertRaisesRegex(ValueError, 'Workspace overlaps'):
            work.check_workspace_aliases(Path('/elsewhere'), aliased, protected)


class StartupTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.project = self.home / 'work project'
        self.project.mkdir()
        self.volume_path = self.home / 'volume/_data'
        self.volume_path.mkdir(parents=True)
        environment = patch.dict(os.environ, HOME=temp.name)
        environment.start()
        self.addCleanup(environment.stop)
        self.marker = self.home / '.config/pi-sandbox/work-shared-resources'
        self.owned = self.marker.parent / 'work-online-skills'
        self.owned_target = '/home/dev/.agents/skills/owned'
        self.owned_mount = dict(Type='bind', Source=str(self.owned), Destination=self.owned_target, RW=False)
        self.base = self.home / '.local/share/pi'
        self.shared = [(self.base / 'skills/karpathy-skills/skills', '/home/dev/.agents/skills/karpathy'),
                       (self.base / 'skills/mattpocock-skills/skills', '/home/dev/.agents/skills/mattpocock'),
                       (self.base / 'agent/APPEND_SYSTEM.md', '/home/dev/.pi/agent/APPEND_SYSTEM.md')]

    def enable_owned_skills(self):
        skill = self.owned / 'skill-finder'
        skill.mkdir(parents=True)
        (skill / 'SKILL.md').touch()
        (skill / 'find.mjs').touch()

    def enable_shared_resources(self):
        self.marker.parent.mkdir(parents=True, exist_ok=True)
        self.marker.touch()
        for path, _ in self.shared[:2]:
            (path / 'example').mkdir(parents=True)
            (path / 'example/SKILL.md').touch()
        self.shared[2][0].parent.mkdir(parents=True)
        self.shared[2][0].touch()

    def launch(self, handshake='installed\nverified\n', inodes=('1', '1', '1', '1'),
               inspect_shared=(), extra_mounts=(), nested_mount=None, mount_drift=(),
               effective_drift=None, running_mounts=(), workspace_alias=None, host_variant=False,
               fresh_volume=False):
        cid = 'a' * 64
        running = {f'{i + 11:064x}': (str(12345 + i), raw) for i, raw in enumerate(running_mounts)}
        self.checked_running = []
        binds = self.shared.copy() if self.marker.is_file() else []
        if self.owned.is_dir():
            binds.append((self.owned, self.owned_target))
        volume = 'pi-work-' + hashlib.sha256(os.fsencode(self.project)).hexdigest()[:24] + '-pi-state'
        states = iter(('initialized', 'initialized', 'running', 'running'))
        inodes = iter(inodes)
        self.steps = []
        volume_uid = None if fresh_volume else 0  # UID as seen in podman unshare.

        def podman(program, action, *args):
            nonlocal volume_uid
            self.assertEqual(program, 'podman')
            self.steps.append(action)
            if action == 'ps':
                self.assertEqual(args, ('--no-trunc', '--filter', 'status=running', '--format', '{{.ID}}'))
                return '\n'.join(running)
            if action == 'volume':
                if args[0] == 'create':
                    self.assertEqual(args, ('create', '--ignore', volume))
                    if volume_uid is None:
                        volume_uid = 0
                    return volume
                self.assertEqual(args, ('inspect', '--format', '{{.Mountpoint}}', volume))
                return str(self.volume_path)
            if action == 'create':
                if volume_uid is None:
                    volume_uid = 1  # Implicit creation with keep-id, as observed on the host.
                self.assertIn('--cap-drop=ALL', args)
                self.assertIn('--security-opt=no-new-privileges', args)
                self.assertIn('--pull=never', args)
                self.assertIn('--http-proxy=false', args)
                self.assertIn('pasta:--ipv4-only,-i,eno1,-t,none,-u,none,-T,none,-U,none', args)
                self.assertIn(volume + ':/home/dev/.pi', args)
                self.assertEqual([args[i + 1] for i, arg in enumerate(args) if arg == '--mount'],
                                 [f'type=bind,src={self.project},dst=/workspace,bind-nonrecursive'] + [
                    f'type=bind,src={source},dst={dest},ro,bind-nonrecursive'
                    for source, dest in binds])
                return cid
            if action == 'container':
                if args[-1] in running:
                    self.assertEqual(args[1:3], ('--format', '{{.State.Status}} {{.State.Pid}}'))
                    return 'running ' + running[args[-1]][0]
                state = next(states)
                return json.dumps([dict(State=dict(Status=state, Pid=123),
                    NetworkSettings=dict(SandboxKey='/run/test'), Mounts=[
                        dict(Type='bind', Source=str(self.project), Destination='/workspace', RW=True),
                        dict(Type='volume', Name=volume, Destination='/home/dev/.pi', RW=True),
                        *(mount_drift if state == 'running' and mount_drift else inspect_shared), *extra_mounts])])
            if action == 'unshare':
                return next(inodes)
            if action == 'exec':
                self.assertIn('NoNewPrivs', args[3])

        mounts = [(self.project, '/workspace', 'rw')]
        mounts += [(source, target, 'ro') for source, target in binds if source.exists()]
        if effective_drift == 'owned-rw':
            mounts[-1] = (self.owned, self.owned_target, 'rw')
        mounts.append((self.volume_path, '/home/dev/.pi', 'rw'))
        extra = {'workspace-extra': '/workspace/extra', 'unlisted': '/other',
                 'cpu-lookalike': '/sys/devices/system/cpu/cpu0/thermal_throttle/extra',
                 'offline-only': '/etc/hosts'}.get(effective_drift)
        effective = fixture['probe'](mounts, online=True, variant=host_variant, wrong_mode=effective_drift == 'rw',
                                     wrong_identity=effective_drift == 'inode', nested=effective_drift == 'nested',
                                     extra=extra, system_drift=effective_drift)

        def kernel_probe(args, **kwargs):
            self.steps.append('kernel probe')
            self.assertEqual(args[4], cid)
            self.assertEqual(args[-len(mounts):], [target for _, target, _ in mounts])
            return effective

        read_bytes = Path.read_bytes
        proc_tables = {Path('/proc') / pid / 'mountinfo': (cid, raw) for cid, (pid, raw) in running.items()}

        def read_proc(path):
            if path not in proc_tables:
                return read_bytes(path)
            other, raw = proc_tables[path]
            self.checked_running.append(other)
            if raw is None:
                raise PermissionError(errno.EACCES, 'Permission denied', str(path))
            return raw

        lstat = os.lstat

        def state_lstat(path, *args, **kwargs):
            # The rootless host user cannot traverse the implicit volume's 0700 parent.
            if volume_uid == 1 and self.volume_path.parent in Path(path).parents:
                raise PermissionError(errno.EACCES, 'Permission denied', path)
            return lstat(path, *args, **kwargs)

        kernel_mounts = work.host_mounts()
        if nested_mount:
            kernel_mounts.append(work.Mount('0:123', Path('/'), nested_mount, 'rw', 100000,
                                            work.covering_mount(nested_mount, kernel_mounts).id, 'tmpfs'))
        if workspace_alias:
            device, root = work.locate(workspace_alias, kernel_mounts)
            kernel_mounts.append(work.Mount(device, root, self.project, 'rw', 100001,
                                            work.covering_mount(self.project, kernel_mounts).id, 'ext4'))
        with patch.object(work, 'site_config', return_value=CONFIG), patch.object(work, 'run', side_effect=podman), \
             patch.object(work, 'host_mounts', return_value=kernel_mounts), \
             patch.object(work, 'process_start', return_value='123'), patch.object(Path, 'read_bytes', read_proc), \
             patch.object(os, 'lstat', state_lstat), \
             patch.object(work.sp, 'check_output', side_effect=kernel_probe), patch.object(work.sp, 'Popen') as popen:
            watcher = popen.return_value.__enter__.return_value
            watcher.stdout = io.StringIO(handshake)
            watcher.poll.return_value = None
            popen.return_value.wait.return_value = 0
            try:
                return work.session(['podman'], Path('/tmp/test'), self.project, ['zsh'])
            finally:
                self.commands = [c.args[0] for c in popen.call_args_list]

    def test_only_the_guard_runs_under_sudo(self):
        self.assertEqual(self.launch(), 0)
        guard, client = self.commands
        self.assertEqual(guard, ['sudo', '-n', str(work.PROGRAM), '--guard', '123', '1', '/run/test'])
        self.assertEqual(client[:2], ['podman', 'exec'])
        self.assertEqual(client[-1], 'zsh')
        self.assertLess(self.steps.index('init'), self.steps.index('start'))
        self.assertLess(self.steps.index('start'), self.steps.index('exec'))

    def test_online_first_can_access_fresh_state_volume(self):
        self.assertEqual(self.launch(fresh_volume=True), 0)

    def test_opt_in_mounts_only_content_and_baseline_then_can_opt_out(self):
        self.enable_shared_resources()
        mounts = [dict(Type='bind', Source=str(source), Destination=target, RW=False)
                  for source, target in self.shared]
        self.assertEqual(self.launch(inspect_shared=list(reversed(mounts))), 0)
        self.marker.unlink()
        self.assertEqual(self.launch(), 0)
        with self.assertRaisesRegex(ValueError, 'Workspace overlaps'):
            self.launch(workspace_alias=self.shared[0][0])
        self.assertNotIn('create', self.steps)

    def test_owned_skills_are_an_independent_online_only_opt_in(self):
        self.enable_owned_skills()
        # The owned tree is outside Pi state; there is no shared prompt to mount.
        (self.volume_path / 'agent').symlink_to(self.project)
        self.assertEqual(self.launch(inspect_shared=[self.owned_mount]), 0)
        (self.volume_path / 'agent').unlink()
        self.enable_shared_resources()
        mounts = [dict(Type='bind', Source=str(source), Destination=target, RW=False)
                  for source, target in self.shared]
        self.assertEqual(self.launch(inspect_shared=[*mounts, self.owned_mount]), 0)
        self.owned.rename(self.home / 'disabled')
        self.assertEqual(self.launch(inspect_shared=mounts), 0)

    def test_owned_directory_must_be_real_readable_and_contain_a_skill(self):
        self.marker.parent.mkdir(parents=True)
        for kind in ('file', 'dangling', 'symlink'):
            if kind == 'file':
                self.owned.touch()
            else:
                self.owned.symlink_to(self.project if kind == 'symlink' else self.home / 'absent')
            with self.subTest(kind=kind), self.assertRaisesRegex(ValueError, 'Invalid Work Online skill directory'):
                self.launch()
            self.assertNotIn('create', self.steps)
            self.owned.unlink()
        self.owned.mkdir()
        with self.assertRaisesRegex(ValueError, 'No readable SKILL.md'):
            self.launch()
        self.assertNotIn('create', self.steps)
        self.enable_shared_resources()
        with self.assertRaisesRegex(ValueError, 'No readable SKILL.md'):
            self.launch()
        self.assertNotIn('create', self.steps)

    def test_owned_access_errors_do_not_become_opt_out(self):
        self.enable_owned_skills()
        original = Path.lstat

        def lstat(path, *args, **kwargs):
            if path == self.owned:
                raise PermissionError(errno.EACCES, 'Permission denied', str(path))
            return original(path, *args, **kwargs)

        with patch.object(Path, 'lstat', lstat), self.assertRaises(PermissionError):
            self.launch()
        self.assertNotIn('create', self.steps)

    def test_owned_skills_reject_unsafe_entries_and_mounts(self):
        self.enable_owned_skills()
        for path in (self.owned, self.owned / 'skill-finder'):
            with self.subTest(mount=path), self.assertRaisesRegex(ValueError, 'Invalid Work Online|Nested mount'):
                self.launch(nested_mount=path)
            self.assertNotIn('create', self.steps)
        for kind in ('.git', 'link', 'hardlink', 'fifo'):
            path = self.owned / 'skill-finder' / kind
            if kind == 'link':
                path.symlink_to(self.project)
            elif kind == 'hardlink':
                path.hardlink_to(path.parent / 'find.mjs')
            elif kind == 'fifo':
                os.mkfifo(path)
            else:
                path.touch()
            with self.subTest(kind=kind), self.assertRaisesRegex(ValueError, 'Invalid shared skill entry'):
                self.launch()
            self.assertNotIn('create', self.steps)
            path.unlink()

    def test_owned_aliases_block_startup_with_or_without_the_marker(self):
        self.enable_owned_skills()
        skill = self.owned / 'skill-finder'
        alias = fixture['row'](2, skill, '/other', 'rw')
        for marker in (False, True):
            if marker:
                self.enable_shared_resources()
            with self.subTest(marker=marker), self.assertRaisesRegex(ValueError, 'Workspace overlaps'):
                self.launch(workspace_alias=skill)
            self.assertNotIn('create', self.steps)
            with self.subTest(marker=marker), self.assertRaisesRegex(ValueError, 'Writable alias'):
                self.launch(running_mounts=[(fixture['ROOT'] + '\n' + alias + '\n').encode()])
            self.assertNotIn('create', self.steps)

    def test_owned_mount_is_verified_before_running_the_user_command(self):
        self.enable_owned_skills()
        for reported in ([], [self.owned_mount | dict(RW=True)],
                         [self.owned_mount | dict(Source=str(self.marker.parent))],
                         [self.owned_mount | dict(Destination='/unexpected')]):
            with self.subTest(reported=reported), self.assertRaisesRegex(ValueError, 'Unexpected mounts'):
                self.launch(inspect_shared=reported)
            self.assertNotIn('start', self.steps)
        with self.assertRaisesRegex(ValueError, 'Unexpected effective Work mount.*skills/owned'):
            self.launch(inspect_shared=[self.owned_mount], effective_drift='owned-rw')
        self.assertEqual(len(self.commands), 1)  # Only the guard, never the requested command.

    def test_enabled_mounts_must_match_source_destination_type_and_mode(self):
        self.enable_shared_resources()
        mounts = [dict(Type='bind', Source=str(source), Destination=target, RW=False)
                  for source, target in self.shared]
        for rejected in (mounts[:2], mounts + mounts[:1], *(
                [mounts[0] | delta, *mounts[1:]] for delta in (
                    dict(RW=True), dict(Source=str(self.base)), dict(Type='volume'),
                    dict(Destination='/unexpected')))):
            with self.subTest(rejected=rejected), self.assertRaisesRegex(ValueError, 'Unexpected mounts'):
                self.launch(inspect_shared=rejected)
            self.assertNotIn('start', self.steps)
        with self.assertRaisesRegex(ValueError, 'Unexpected mounts'):
            self.launch(inspect_shared=mounts, mount_drift=[mounts[0] | dict(RW=True), *mounts[1:]])
        self.assertEqual(len(self.commands), 1)  # guard, never the requested command

    def test_accepts_host_system_mounts_with_different_cpu_counts_and_storage(self):
        self.assertEqual(self.launch(host_variant=True), 0)

    def test_opt_out_rejects_an_unrequested_mount(self):
        extra = dict(Type='bind', Source='/unexpected', Destination='/unexpected', RW=False)
        with self.assertRaisesRegex(ValueError, 'Unexpected mounts'):
            self.launch(extra_mounts=[extra])
        self.assertNotIn('start', self.steps)

    def test_opt_in_rejects_invalid_source_before_creating_container(self):
        self.enable_shared_resources()
        skill = self.shared[0][0]
        with self.assertRaisesRegex(ValueError, 'Nested mount'):
            self.launch(nested_mount=skill / 'nested mount')
        with self.assertRaisesRegex(ValueError, 'Workspace overlaps'):
            self.launch(workspace_alias=skill)
        self.assertNotIn('create', self.steps)
        for name in ('.git', 'link', 'fifo', 'hardlink'):
            path = skill / name
            if name == 'link':
                path.symlink_to(self.base)
            elif name == 'fifo':
                os.mkfifo(path)
            elif name == 'hardlink':
                path.hardlink_to(skill / 'example/SKILL.md')
            else:
                path.touch()
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'Invalid shared skill entry'):
                self.launch()
            path.unlink()
        self.shared[2][0].unlink()
        with self.assertRaisesRegex(ValueError, 'APPEND_SYSTEM.md'):
            self.launch()
        self.assertNotIn('create', self.steps)

    def test_rejects_a_symlink_marker_instead_of_falling_back(self):
        self.marker.parent.mkdir(parents=True)
        self.marker.symlink_to(self.home / 'absent')
        with self.assertRaisesRegex(ValueError, 'Invalid Work shared-resource marker'):
            self.launch()
        self.assertNotIn('create', self.steps)

    def test_marker_access_errors_do_not_become_opt_out(self):
        self.enable_shared_resources()
        original = Path.lstat

        def lstat(path, *args, **kwargs):
            if path == self.marker:
                raise PermissionError(errno.EACCES, 'Permission denied', str(path))
            return original(path, *args, **kwargs)

        with patch.object(Path, 'lstat', lstat), self.assertRaises(PermissionError):
            self.launch()
        self.assertNotIn('create', self.steps)

    def test_effective_mount_drift_never_runs_the_user_command(self):
        self.enable_shared_resources()
        mounts = [dict(Type='bind', Source=str(source), Destination=target, RW=False)
                  for source, target in self.shared]
        for drift in ('rw', 'inode', 'nested', 'workspace-extra', 'unlisted', 'cpu-lookalike',
                      'offline-only', 'mode', 'type', 'stacked'):
            with self.subTest(drift=drift), self.assertRaisesRegex(ValueError, 'Unexpected.*Work mount'):
                self.launch(inspect_shared=mounts, effective_drift=drift)
            self.assertEqual(len(self.commands), 1)

    def test_strict_writable_aliases_are_rejected_but_a_shadowed_prompt_is_safe(self):
        self.enable_shared_resources()
        prompt = self.shared[2][0]
        strict = [fixture['ROOT'], fixture['row'](2, prompt.parent, '/home/dev/.pi/agent', 'rw'),
                  fixture['row'](3, prompt, '/home/dev/.pi/agent/APPEND_SYSTEM.md', 'ro', parent=2)]
        mounts = [dict(Type='bind', Source=str(source), Destination=target, RW=False)
                  for source, target in self.shared]
        def snapshot(rows):
            return ('\n'.join(rows) + '\n').encode()
        self.assertEqual(self.launch(inspect_shared=mounts, running_mounts=[snapshot(strict)]), 0)
        aliases = (
            strict + [fixture['row'](4, prompt, '/workspace/alias', 'rw')],
            strict + [fixture['row'](4, self.shared[0][0].parent, '/workspace/alias', 'rw')],
            # This apparent read-only shadow is hidden by the agent parent bind.
            [*strict[:2], fixture['row'](3, prompt, '/home/dev/.pi/agent/APPEND_SYSTEM.md', 'ro')],
        )
        for rows in aliases:
            with self.subTest(rows=rows), self.assertRaisesRegex(ValueError, 'Writable alias'):
                self.launch(running_mounts=[snapshot(rows)])
            self.assertNotIn('create', self.steps)

    def test_checks_every_running_container_without_project_labels(self):
        self.enable_shared_resources()
        safe = fixture['ROOT'] + '\n'
        alias = fixture['row'](2, self.shared[0][0], '/unrelated', 'rw')
        with self.assertRaisesRegex(ValueError, 'Writable alias'):
            self.launch(running_mounts=[safe.encode(), (safe + alias + '\n').encode()])
        self.assertEqual(len(self.checked_running), 2)
        self.assertNotIn('create', self.steps)
        with self.assertRaises(PermissionError):
            self.launch(running_mounts=[safe.encode(), None])
        self.assertNotIn('create', self.steps)

    def test_work_state_prompt_destination_must_not_be_symlinked(self):
        self.enable_shared_resources()
        (self.volume_path / 'agent').symlink_to(self.project)
        mounts = [dict(Type='bind', Source=str(source), Destination=target, RW=False)
                  for source, target in self.shared]
        with self.assertRaisesRegex(ValueError, 'Invalid Work state mount target'):
            self.launch(inspect_shared=mounts)
        self.assertNotIn('init', self.steps)

    def test_no_session_on_missing_guard_or_recreated_namespace(self):
        with self.assertRaisesRegex(ValueError, 'installation failed'):
            self.launch(handshake='')
        self.assertNotIn('start', self.steps)
        with self.assertRaisesRegex(ValueError, 'verification failed'):
            self.launch(handshake='installed\n')
        self.assertEqual(len(self.commands), 1)
        for inodes in (('1', '2'), ('1', '1', '2'), ('1', '1', '1', '2')):
            with self.subTest(inodes=inodes), self.assertRaises(ValueError):
                self.launch(inodes=inodes)
            self.assertEqual(len(self.commands), 1)


if __name__ == '__main__':
    unittest.main()
