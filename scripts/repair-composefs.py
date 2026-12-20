#!/usr/bin/python3 -I
"""Guarded Fedora Atomic workaround for ostree/sig issue 72. No reboot."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

FSTAB = Path('/etc/fstab')
BACKUP = Path('/etc/fstab.before-dotfiles-composefs')
OLD = 'rootflags=subvol=root'
NEW = OLD + ',compress=zstd:1'
PREFIX = '# dotfiles-composefs: '
UNIT = 'systemd-remount-fs.service'


def command(*args):
    return subprocess.check_output(args, text=True, env={'PATH': '/usr/sbin:/usr/bin', 'LC_ALL': 'C'}).strip()


def candidate(text, uuid):
    rows = [line for line in text.splitlines(keepends=True)
            if not line.lstrip().startswith('#') and line.split()[1:2] == ['/']]
    if len(rows) != 1:
        return None
    fields = rows[0].split()
    if len(fields) != 6 or fields[:3] != ['UUID=' + uuid, '/', 'btrfs'] or fields[4:] != ['0', '0']:
        return None
    opts = set(fields[3].split(','))
    required = {'subvol=root', 'compress=zstd:1', 'ro'}
    if not required <= opts <= required | {'x-systemd.device-timeout=0'}:
        return None
    return ''.join(PREFIX + line if line == rows[0] else line for line in text.splitlines(keepends=True))


def flags():
    return [arg for arg in command('rpm-ostree', 'kargs').split() if arg.startswith('rootflags=')]


def install(text, original):
    with tempfile.TemporaryDirectory(dir='/etc', prefix='.composefs-') as folder:
        tmp = Path(folder) / 'fstab'
        shutil.copy2(FSTAB, tmp)
        tmp.write_text(text)
        command('findmnt', '--verify', '--tab-file', str(tmp))
        if FSTAB.read_text() != original:
            raise RuntimeError('Concurrent fstab change. Refusing to overwrite.')
        os.replace(tmp, FSTAB)
    command('restorecon', '/etc/fstab')
    command('systemctl', 'daemon-reload')


def main(mode):
    if not Path('/run/ostree-booted').exists() or command('findmnt', '-no', 'FSTYPE', '/') != 'overlay':
        return print('No composefs root. Skipped.')
    if command('findmnt', '-no', 'FSTYPE,FSROOT', '/sysroot').split() != ['btrfs', '/root']:
        return print('Unrecognised sysroot. Skipped.')
    uuid = command('findmnt', '-no', 'UUID', '/sysroot')
    if not uuid or FSTAB.is_symlink() or BACKUP.is_symlink():
        raise RuntimeError('Unexpected mount identity or symlink')
    original = FSTAB.read_text()
    before, after = OLD, NEW
    if mode == '--undo':
        replacement = BACKUP.read_text()
        if candidate(replacement, uuid) != original:
            raise RuntimeError('fstab changed since repair. Review the backup first.')
        before, after = NEW, OLD
    else:
        replacement = candidate(original, uuid)
        if replacement is None:
            return print('No matching legacy root entry. Skipped.')
        log = command('journalctl', '-b', '-u', UNIT, '-o', 'cat', '--no-pager')
        if 'overlay: No changes allowed in reconfigure' not in log:
            return print('No matching remount error this boot. Skipped.')
        if BACKUP.exists() and BACKUP.read_text() != original:
            raise RuntimeError('Existing backup does not match. Refusing to overwrite.')
    status = json.loads(command('rpm-ostree', 'status', '--json'))
    if status.get('transaction') or not status['deployments'][0].get('booted'):
        raise RuntimeError('Pending deployment or transaction. Finish it before changing boot options.')
    if flags() != [before]:
        raise RuntimeError('Unexpected rootflags. Leaving mount settings alone.')
    if mode == '--check':
        return print('Matched Fedora composefs remount error and verified root UUID, subvolume and kernel arguments.')
    if os.geteuid() != 0:
        raise PermissionError('Administrative authorisation required')
    if not BACKUP.exists():
        shutil.copy2(FSTAB, BACKUP)
    command('rpm-ostree', 'kargs', '--delete=' + before, '--append=' + after)
    if flags() != [after]:
        raise RuntimeError('Could not confirm staged kernel arguments. fstab unchanged.')
    install(replacement, original)
    if mode == '--apply':
        command('systemctl', 'start', UNIT)
    print('Validated fstab and staged ' + after + '. Reboot when ready. Backup: ' + str(BACKUP))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    for action in ('--check', '--apply', '--undo'):
        group.add_argument(action, action='store_const', const=action, dest='mode')
    main(parser.parse_args().mode)
