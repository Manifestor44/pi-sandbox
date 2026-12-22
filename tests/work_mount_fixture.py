"""Synthetic kernel mountinfo for the Podman test doubles; no mounts made."""

import json
from pathlib import Path
from subprocess import check_output
import sys


ROOT = '1 0 0:999 / / rw - overlay overlay rw'

# TARGET FSTYPE MODE from the two host snapshots, with their Work data mounts
# supplied separately by the tests. These are not raw mountinfo rows.
HOST_SYSTEM = '''
/run/podman-init btrfs ro
/dev/shm tmpfs rw
/run/.containerenv tmpfs rw
/etc/hostname tmpfs rw
/dev/null devtmpfs rw
/dev/zero devtmpfs rw
/dev/full devtmpfs rw
/dev/tty devtmpfs rw
/dev/random devtmpfs rw
/dev/urandom devtmpfs rw
/proc proc rw
/dev tmpfs rw
/sys sysfs ro
/dev/pts devpts rw
/dev/mqueue mqueue rw
/sys/fs/cgroup cgroup2 ro
/proc/acpi tmpfs ro
/proc/scsi tmpfs ro
/proc/kcore devtmpfs ro
/proc/keys devtmpfs ro
/sys/devices/virtual/powercap tmpfs ro
/proc/timer_list devtmpfs ro
/sys/firmware tmpfs ro
/proc/interrupts devtmpfs ro
/proc/asound proc ro
/proc/bus proc ro
/proc/fs proc ro
/proc/irq proc ro
/proc/sys proc ro
/proc/sysrq-trigger proc ro
'''


def host_system_rows(online, variant):
    layout = HOST_SYSTEM + ('/etc/resolv.conf tmpfs rw\n' if online else '/etc/hosts tmpfs rw\n')
    cpus = (0, 64) if variant else range(8)
    layout += ''.join(f'/sys/devices/system/cpu/cpu{i}/thermal_throttle tmpfs ro\n' for i in cpus)
    mounts = [line.split() for line in layout.strip().splitlines()]
    ids = {Path(target): i for i, (target, _, _) in enumerate(mounts, 20)}
    rows = [ROOT if variant else ROOT.replace('overlay overlay', 'fuse.fuse-overlayfs fuse-overlayfs')]
    for i, (target, filesystem, mode) in enumerate(mounts, 20):
        parent = next((ids[p] for p in Path(target).parents if p in ids), 1)
        if variant and target in ('/run/podman-init', '/run/.containerenv', '/etc/hostname', '/etc/resolv.conf'):
            filesystem = 'ext4'
        root = '/podman/system-file' if target.startswith(('/etc/', '/run/')) else '/'
        rows.append(f'{i} {parent} 0:{i} {root} {target} {mode} - {filesystem} test rw')
    return rows


def row(index, source, target, mode, parent=1):
    info, = json.loads(check_output(['findmnt', '-J', '-o', 'MAJ:MIN,FSROOT,TARGET', '-T', str(source)]))['filesystems']
    root = Path(info['fsroot']) / source.relative_to(info['target'])
    def escape(path):
        return str(path).replace('\\', r'\134').replace(' ', r'\040').replace('\t', r'\011').replace('\n', r'\012')
    return f'{index} {parent} {info["maj:min"]} {escape(root)} {escape(target)} {mode} - ext4 test rw'


def probe(mounts, *, online=False, variant=False, wrong_mode=False, wrong_identity=False,
          nested=False, extra=None, system_drift=None):
    rows = host_system_rows(online, variant)
    if system_drift == 'mode':
        rows = [r.replace('/thermal_throttle ro', '/thermal_throttle rw') for r in rows]
    elif system_drift == 'type':
        rows = [r.replace('/proc/sys ro - proc', '/proc/sys ro - tmpfs') for r in rows]
    elif system_drift == 'stacked':
        parent = next(r.split()[0] for r in rows if ' /proc/sys ro ' in r)
        rows.append(f'102 {parent} 0:102 / /proc/sys ro - proc test rw')
    objects = []
    ids = {Path(target): i for i, (_, target, _) in enumerate(mounts, 2)}
    for i, (source, target, mode) in enumerate(mounts, 2):
        parent = next((ids[p] for p in Path(target).parents if p in ids), 1)
        rows.append(row(i, source, target, 'rw' if wrong_mode and i == 4 else mode, parent))
        st = source.stat()
        objects.append(f'{st.st_dev}:{st.st_ino + (wrong_identity and i == len(mounts) + 1)}')
    if nested:
        parent = Path('/home/dev/.agents/skills/karpathy')
        rows.append(row(100, mounts[-1][0], parent / 'nested', 'rw', ids[parent]))
    if extra:
        target = Path(extra)
        parent = next((ids[p] for p in target.parents if p in ids), 1)
        rows.append(row(101, mounts[-1][0], target, 'rw', parent))
    return ('\n'.join(rows) + '\n\n' + '\n'.join(objects) + '\n').encode()


if __name__ == '__main__':
    workspace, volume, home, shared, drift = sys.argv[1:]
    base = Path(home) / '.local/share/pi'
    mounts = [(Path(workspace), '/workspace', 'rw')]
    if shared == '1':
        mounts += [(base / 'skills/karpathy-skills/skills', '/home/dev/.agents/skills/karpathy', 'ro'),
                   (base / 'skills/mattpocock-skills/skills', '/home/dev/.agents/skills/mattpocock', 'ro'),
                   (base / 'agent/APPEND_SYSTEM.md', '/home/dev/.pi/agent/APPEND_SYSTEM.md', 'ro')]
    mounts.append((Path(volume), '/home/dev/.pi', 'rw'))
    sys.stdout.buffer.write(probe(mounts, wrong_mode=drift == 'rw', wrong_identity=drift == 'inode',
                                  nested=drift == 'nested', extra='/workspace/extra' if drift == 'extra' else None))
