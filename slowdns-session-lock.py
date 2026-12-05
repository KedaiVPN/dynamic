#!/usr/bin/env python3
# Python 3 stdlib on Linux; run: python3 slowdns-session-lock.py [--observe|--snapshot]
"""Collect authenticated SSH activity for explicitly registered SlowDNS packages."""
import argparse
import fcntl
import importlib.util
import json
import os
import pathlib
import pwd
import re
import signal
import stat
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
USER_RE = re.compile(r'[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}\Z')


def run(command, *, payload=None, timeout=10):
    return subprocess.run(command, input=payload, text=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, timeout=timeout, check=True)


def parse_sockets(text):
    rows = []
    current = None
    for line in text.splitlines():
        if not line.strip():
            continue
        if line[0].isspace() and current is not None and not re.match(r'\s*\d+\s+\d+\s+', line):
            for name, field in [('bytes_received', 'rx_bytes'), ('lastrcv', 'idle_ms')]:
                match = re.search(r'\b' + name + r':(\d+)\b', line)
                if match:
                    current[field] = int(match.group(1))
            continue
        fields = line.split()
        if fields[0] in ('State', 'Recv-Q', 'Netid'):
            continue
        if fields[0] == 'ESTAB':
            fields = fields[1:]
        elif not fields[0].isdigit():
            if fields[0] in ('LISTEN', 'TIME-WAIT', 'CLOSE-WAIT', 'SYN-SENT', 'SYN-RECV', 'FIN-WAIT-1', 'FIN-WAIT-2'):
                current = None
                continue
            raise ValueError('Unrecognized socket snapshot')
        if len(fields) < 4 or not fields[1].isdigit() or ':' not in fields[2] or ':' not in fields[3]:
            raise ValueError('Incomplete socket snapshot')
        inode = re.search(r'\bino:(\d+)\b', line)
        current = {'local': fields[2], 'peer': fields[3],
                   'pids': [int(x) for x in re.findall(r'\bpid=(\d+)', line)],
                   'inode': inode.group(1) if inode else '', 'rx_bytes': None, 'idle_ms': None,
                   'sshd': '"sshd"' in line}
        rows.append(current)
    return rows


def process_identity(pid, proc_root='/proc'):
    base = pathlib.Path(proc_root) / str(pid)
    text = (base / 'stat').read_text()
    fields = text[text.rfind(')') + 2:].split()
    return {'pid': pid, 'start': fields[19], 'uid': base.stat().st_uid}


def owned_socket(pid, inode, proc_root='/proc'):
    try:
        return any(fd.is_symlink() and os.readlink(fd) == 'socket:[' + inode + ']'
                   for fd in (pathlib.Path(proc_root) / str(pid) / 'fd').iterdir())
    except OSError:
        return False


def read_limits(path):
    result = {}
    try:
        for line in pathlib.Path(path).read_text().splitlines():
            fields = line.split()
            if len(fields) >= 2 and USER_RE.fullmatch(fields[0]) and fields[1].isdigit():
                result[fields[0]] = int(fields[1])
    except FileNotFoundError:
        pass
    return result


def collect(packages):
    started = time.monotonic()
    ps_text = run(['ps', '-eo', 'pid=,ppid=,etimes=,user:64=,args=']).stdout
    proc = {}
    for line in ps_text.splitlines():
        fields = line.split(None, 4)
        if len(fields) == 5 and fields[0].isdigit():
            proc[int(fields[0])] = fields
    listeners = run(['ss', '-H', '-ltnp']).stdout
    ports = set()
    for line in listeners.splitlines():
        fields = line.split()
        if len(fields) > 4 and fields[0] == 'LISTEN' and '"sshd"' in line:
            ports.add(fields[3].rsplit(':', 1)[-1])
    sockets = parse_sockets(run(['ss', '-H', '-tinpe', 'state', 'established']).stdout)
    sessions = []
    identities = {}
    healthy = True
    for row in sockets:
        if row['local'].rsplit(':', 1)[-1] not in ports or not row['sshd']:
            continue
        for pid in row['pids']:
            fields = proc.get(pid)
            if not fields:
                continue
            user, args = fields[3], fields[4]
            if user not in packages or not USER_RE.fullmatch(user):
                continue
            # A forwarding-only authenticated sshd is valid: no shell/PTY is required.
            if not args.startswith('sshd: ' + user) or any(x in args for x in ('[preauth]', '[priv]', '[net]')):
                continue
            try:
                identity = process_identity(pid)
                account = pwd.getpwnam(user)
                if account.pw_uid < 1000 or identity['uid'] != account.pw_uid:
                    continue
                if not row['inode'] or row['rx_bytes'] is None:
                    healthy = False
                    continue
                if not owned_socket(pid, row['inode']):
                    continue
                key = '|'.join((str(pid), identity['start'], row['inode'], row['local'], row['peer']))
                sessions.append({'user': user, 'id': key, 'rx_bytes': row['rx_bytes'],
                                 'idle_ms': row['idle_ms'], 'age_sec': int(fields[2])})
                identities[key] = identity
            except (OSError, KeyError, ValueError, IndexError):
                # The process exited between ss and /proc. Its session cannot authorize a lock.
                continue
            break
    if time.monotonic() - started > 20:
        healthy = False
    return {'now': time.time(), 'boot_id': pathlib.Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
            'healthy': healthy, 'packages': packages, 'sessions': sessions}, identities


def safe_collect(packages):
    try:
        return collect(packages)
    except (OSError, ValueError, subprocess.SubprocessError):
        return {'now': time.time(),
                'boot_id': pathlib.Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                'healthy': False, 'packages': packages, 'sessions': []}, {}


def terminate_confirmed(user, session_ids, identities):
    for key in session_ids:
        previous = identities.get(key)
        if not previous:
            continue
        try:
            current = process_identity(previous['pid'])
            if current != previous or current['uid'] != pwd.getpwnam(user).pw_uid or current['uid'] < 1000:
                continue
            pidfd = os.pidfd_open(current['pid'])
            try:
                if process_identity(current['pid']) == previous:
                    signal.pidfd_send_signal(pidfd, signal.SIGTERM)
            finally:
                os.close(pidfd)
        except (OSError, KeyError, AttributeError):
            # Never fall back to a PID-only kill after identity verification becomes unavailable.
            continue


def trusted_file(path):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o022:
        raise ValueError('Untrusted helper or state file')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--observe', action='store_true', help='Update activity evidence without locking accounts')
    parser.add_argument('--snapshot', action='store_true', help='Read-only snapshot; do not change state or accounts')
    args = parser.parse_args()
    helper = pathlib.Path(os.environ.get('SLOWDNS_ACCOUNT_LOCK_BIN', str(HERE / 'slowdns-account-lock.py')))
    evidence = pathlib.Path(os.environ.get('SLOWDNS_EVIDENCE_BIN', str(HERE / 'slowdns-session-evidence.py')))
    state = pathlib.Path(os.environ.get('SLOWDNS_SESSION_STATE', '/run/slowdns-session-lock/evidence.json'))
    trusted_file(helper)
    unlock_status = None
    if not (args.observe or args.snapshot):
        try:
            unlock = run([sys.executable, str(helper), 'unlock-due', str(int(time.time()))], timeout=90)
            unlock_status = json.loads(unlock.stdout)
        except subprocess.CalledProcessError as exc:
            # unlock-due returns nonzero when at least one package is safely blocked.
            try:
                unlock_status = json.loads(exc.stdout or '{}')
            except (TypeError, ValueError):
                unlock_status = {'unlocked': [], 'blocked': [], 'deferred': True}
        except (OSError, ValueError, subprocess.SubprocessError):
            # A helper-wide execution failure is distinct from one refused account.
            unlock_status = {'unlocked': [], 'blocked': [], 'deferred': True}
        if not pathlib.Path(os.environ.get('SLOWDNS_AUTOKILL_CRON', '/etc/cron.d/tendang')).is_file():
            print(json.dumps({'status': 'disabled', 'locks': [], 'unlock_status': unlock_status}))
            return 0
    trusted_file(evidence)
    raw_packages = json.loads(run([sys.executable, str(helper), 'list']).stdout)
    limits = read_limits(os.environ.get('LIMIT_FILE', '/etc/ssh/limit-user.conf'))
    packages = {user: {'limit': limits.get(user, 1)} for user in raw_packages if USER_RE.fullmatch(user)}
    snapshot, identities = safe_collect(packages)
    if args.snapshot:
        print(json.dumps(snapshot))
        return 0
    if not state.parent.exists():
        state.parent.mkdir(mode=0o700, parents=True)
    parent = state.parent.lstat()
    if not stat.S_ISDIR(parent.st_mode) or parent.st_uid != os.geteuid() or parent.st_mode & 0o077:
        raise ValueError('Activity state directory must be private and owned by root')
    fd = os.open(str(state.parent / 'run.lock'), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        print(json.dumps({'status': 'busy', 'locks': []}))
        return 0
    try:
        result = json.loads(run([sys.executable, str(evidence), '--state', str(state)],
                                payload=json.dumps(snapshot)).stdout)
        applied = []
        result['unlock_status'] = unlock_status
        if not args.observe and snapshot['healthy']:
            duration_path = pathlib.Path(os.environ.get('DURATION_FILE', '/etc/ssh/autokill-duration.conf'))
            try:
                duration = int(duration_path.read_text().strip())
            except (OSError, ValueError):
                duration = 5
            duration = min(max(duration, 1), 1440)
            for user in result.get('locks', []):
                if user not in packages or time.time() - snapshot['now'] > 20:
                    continue
                run([sys.executable, str(helper), 'lock', user, str(int(time.time()) + duration * 60), 'multi_session'], timeout=90)
                terminate_confirmed(user, result['users'][user]['sessions'], identities)
                applied.append(user)
        result['applied_locks'] = applied
        result['observe_only'] = args.observe
        print(json.dumps(result, sort_keys=True))
    finally:
        os.close(fd)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(json.dumps({'status': 'deferred', 'error': type(exc).__name__, 'locks': []}), file=sys.stderr)
        sys.exit(1)
