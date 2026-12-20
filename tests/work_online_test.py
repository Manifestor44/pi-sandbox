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
import tempfile
import unittest
from unittest.mock import Mock, patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('online', ROOT / 'scripts/work-online.py')
work = importlib.util.module_from_spec(spec)
spec.loader.exec_module(work)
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


class StartupTests(unittest.TestCase):
    def launch(self, handshake='installed\nverified\n', inodes=('1', '1', '1', '1')):
        cid = 'a' * 64
        volume = 'pi-work-' + hashlib.sha256(b'/project').hexdigest()[:24] + '-pi-state'
        states = iter(('initialized', 'initialized', 'running', 'running'))
        inodes = iter(inodes)
        self.steps = []

        def podman(program, action, *args):
            self.assertEqual(program, 'podman')
            self.steps.append(action)
            if action == 'create':
                self.assertIn('--cap-drop=ALL', args)
                self.assertIn('--security-opt=no-new-privileges', args)
                self.assertIn('--pull=never', args)
                self.assertIn('--http-proxy=false', args)
                self.assertIn('pasta:--ipv4-only,-i,eno1,-t,none,-u,none,-T,none,-U,none', args)
                self.assertIn(volume + ':/home/dev/.pi', args)
                return cid
            if action == 'container':
                return json.dumps([dict(State=dict(Status=next(states), Pid=123),
                    NetworkSettings=dict(SandboxKey='/run/test'), Mounts=[
                        dict(Type='bind', Source='/project', Destination='/workspace'),
                        dict(Type='volume', Name=volume, Destination='/home/dev/.pi')])])
            if action == 'unshare':
                return next(inodes)
            if action == 'exec':
                self.assertIn('NoNewPrivs', args[3])

        with patch.object(work, 'site_config', return_value=CONFIG), patch.object(work, 'run', side_effect=podman), \
             patch.object(work.sp, 'Popen') as popen:
            watcher = popen.return_value.__enter__.return_value
            watcher.stdout = io.StringIO(handshake)
            watcher.poll.return_value = None
            popen.return_value.wait.return_value = 0
            try:
                return work.session(['podman'], Path('/tmp/test'), Path('/project'), ['zsh'])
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
