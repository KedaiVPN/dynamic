#!/usr/bin/env python3
"""Explicit root-attested SlowDNS package registry (never infer provenance).

register USER UUID EXPIRY_EPOCH is a privileged attestation: call ONLY immediately
following successful SlowDNS creation, or after an operator has verified the
original creation log. Matching Linux/Xray names/UUIDs are NOT provenance.

All CLI output is JSON and omits credentials and saved Xray client blocks.
Defaults: /etc/slowdns/accounts (0700, JSON 0600), persistent lock bundle directory
/var/lib/slowdns/account-locks. No legacy backfill. See --help for CLI contract.
"""
import argparse
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid


class Refused(Exception):
    """A fail-closed refusal, safe for display (never include file contents)."""


def require(condition, message):
    if not condition:
        raise Refused(message)


def username(value):
    require(bool(re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_-]{0,31}", value)), "invalid username")
    require(value not in ('root', 'nobody', 'sshd'), "protected username")
    return value


def digest(data):
    if isinstance(data, str):
        data = data.encode()
    return hashlib.sha256(data).hexdigest()


def stamp(path):
    s = path.stat()
    return [s.st_dev, s.st_ino, s.st_mtime_ns, s.st_ctime_ns, s.st_size]


def safe_file(path):
    s = path.lstat()
    require(stat.S_ISREG(s.st_mode) and s.st_uid == 0 and not s.st_mode & 0o022,
            "unsafe file ownership, type or permissions")


def private_dir(path):
    path.mkdir(parents=True, mode=0o700, exist_ok=True)
    s = path.lstat()
    require(stat.S_ISDIR(s.st_mode) and s.st_uid == 0 and not s.st_mode & 0o077,
            "private directory must be root-owned mode 0700")


def atomic_write(path, data, mode=0o600):
    if isinstance(data, str):
        data = data.encode()
    owner = (0, 0)
    if path.exists() or path.is_symlink():
        safe_file(path)
        s = path.stat()
        owner = (s.st_uid, s.st_gid)
    fd, temporary = tempfile.mkstemp(prefix='.' + path.name + '.', dir=path.parent)
    try:
        os.fchown(fd, *owner)
        os.fchmod(fd, mode)
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(temporary, path)
        d = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(d)
        finally:
            os.close(d)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def json_write(path, value):
    atomic_write(path, json.dumps(value, sort_keys=True) + '\n')


def json_read(path):
    safe_file(path)
    require(path.stat().st_mode & 0o777 == 0o600, "metadata must have mode 0600")
    try:
        result = json.loads(path.read_text())
    except (ValueError, UnicodeError):
        raise Refused('malformed metadata') from None
    require(isinstance(result, dict), 'malformed metadata')
    return result


def lock_exclusive(fd):
    timeout = float(os.environ.get('SLOWDNS_LOCK_TIMEOUT_SEC', '10'))
    require(0 <= timeout <= 120, 'invalid lock timeout')
    deadline = time.monotonic() + timeout
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return
        except BlockingIOError:
            require(time.monotonic() < deadline, 'lock acquisition timed out')
            time.sleep(min(0.05, max(0, deadline - time.monotonic())))


class Manager:
    def __init__(self):
        def p(env, default):
            return Path(os.environ.get(env, default))
        self.accounts = p('SLOWDNS_ACCOUNTS_DIR', '/etc/slowdns/accounts')
        self.states = p('SLOWDNS_LOCK_STATE_DIR', '/var/lib/slowdns/account-locks')
        self.config = p('XRAY_CONFIG', '/etc/xray/config.json')
        self.limits = p('XRAY_LIMIT_DIR', '/etc/xray/limit')
        self.db = p('XRAY_EXP_DB', os.environ.get('EXP_DB', '/etc/expired-users.db'))
        self.passwd = p('SLOWDNS_PASSWD_FILE', '/etc/passwd')
        self.shadow = p('SLOWDNS_SHADOW_FILE', '/etc/shadow')
        self.shared_lock = p('XRAY_IPLOCK_RUN_LOCK', '/run/xray-iplock.lock')
        self.proc = p('SLOWDNS_PROC_ROOT', '/proc')
        self.ssh_locks = p('RUN_LOCK_DIR', '/run/ssh-autokill')
        self.manual_locks = p('SLOWDNS_SSH_MANUAL_LOCK_DIR', '/tmp')  # nosec B108: read-only legacy lock-USER compatibility marker; never writes here.
        self.log = p('SLOWDNS_LOCK_LOG', '/var/log/slowdns-account-lock.log')
        self.xray_bin = os.environ.get('SLOWDNS_XRAY_BIN', os.environ.get('XRAY_BINARY', '/usr/local/bin/xray'))
        self.passwd_bin = os.environ.get('SLOWDNS_PASSWD_BIN', '/usr/bin/passwd')
        self.usermod_bin = os.environ.get('SLOWDNS_USERMOD_BIN', '/usr/sbin/usermod')
        self.systemctl_bin = os.environ.get('SLOWDNS_SYSTEMCTL_BIN', '/usr/bin/systemctl')

    @contextlib.contextmanager
    def guard(self):
        require(os.geteuid() == 0, 'root required')
        private_dir(self.accounts)
        private_dir(self.states)
        fd = os.open(self.states / '.lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            require(os.fstat(fd).st_uid == 0, 'unsafe lock owner')
            lock_exclusive(fd)
            yield
        finally:
            os.close(fd)

    def identity(self, user):
        safe_file(self.passwd)
        safe_file(self.shadow)
        pw = [s.split(':') for s in self.passwd.read_text().splitlines() if s.split(':')[0] == user]
        sh = [s.split(':') for s in self.shadow.read_text().splitlines() if s.split(':')[0] == user]
        require(len(pw) == len(sh) == 1 and len(pw[0]) == 7 and len(sh[0]) == 9,
                'missing or ambiguous SSH identity')
        require(pw[0][2].isdigit() and int(pw[0][2]) >= 1000, 'protected UID')
        # Never persist raw shadow/hash. Normalize only our own lock prefix and
        # ignore field 7 (OS account expiry), which changes during renewal.
        normalized_shadow = [sh[0][0], digest(sh[0][1].lstrip('!')), *sh[0][2:7], sh[0][8]]
        fingerprint = digest(json.dumps([pw[0], normalized_shadow]))
        return {'uid': int(pw[0][2]), 'fingerprint': fingerprint}

    def expiry(self, user):
        safe_file(self.db)
        rows = {p: [] for p in ('ssh', 'vmess', 'vless')}
        for line in self.db.read_text().splitlines():
            parts = line.split()
            if len(parts) >= 2 and parts[0] == user and parts[1] in rows:
                require(len(parts) == 3 and parts[2].isdigit(), 'canonical expiry must be epoch seconds')
                rows[parts[1]].append(int(parts[2]))
        require(all(len(v) == 1 for v in rows.values()), 'missing or duplicate canonical expiry')
        values = {v[0] for v in rows.values()}
        require(len(values) == 1, 'protocol expiry mismatch')
        return values.pop()

    def registry(self, user):
        data = json_read(self.accounts / (user + '.json'))
        require(data.get('schema') == 1 and data.get('username') == user and
                data.get('source') == 'slowdns-explicit-root-registration' and
                isinstance(data.get('identity'), dict) and isinstance(data.get('expiry_epoch'), int) and
                isinstance(data.get('registration_id'), str), 'invalid registry schema')
        try:
            require(str(uuid.UUID(data['uuid'])) == data['uuid'], 'noncanonical UUID')
            uuid.UUID(data['registration_id'])
        except (KeyError, ValueError, TypeError):
            raise Refused('invalid registry identity') from None
        return data

    def registered(self, user, now=None):
        data = self.registry(user)
        require(data['identity'] == self.identity(user), 'SSH identity changed')
        require(self.expiry(user) == data['expiry_epoch'], 'registered expiry changed')
        require(data['expiry_epoch'] > (int(time.time()) if now is None else now), 'account expired')
        state_path = self.states / (user + '.json')
        if state_path.exists():
            state = self.state(user)
            require(state.get('registration_id') == data['registration_id'] and
                    state.get('uuid') == data['uuid'], 'bundle registration mismatch')
        else:
            self.blocks(self.config.read_text(), user, data['uuid'])
        return data

    def register(self, user, identifier, expiry):
        try:
            require(str(uuid.UUID(identifier)) == identifier, 'noncanonical UUID')
        except ValueError:
            raise Refused('invalid UUID') from None
        identity = self.identity(user)
        self.blocks(self.config.read_text(), user, identifier)
        require(self.expiry(user) == expiry and expiry > int(time.time()), 'invalid registration expiry')
        # Root is explicitly attesting provenance; existence checks never auto-register.
        path = self.accounts / (user + '.json')
        if path.exists():
            previous = self.registry(user)
            if previous['uuid'] == identifier and previous['identity'] == identity:
                if previous['expiry_epoch'] == expiry:
                    return self.public(previous)
                data = dict(previous)
                data['expiry_epoch'] = expiry
                json_write(path, data)
                return self.public(data)
            raise Refused('registered identity replacement refused')
        data = dict(schema=1, username=user, uuid=identifier, expiry_epoch=expiry,
                    created_epoch=int(time.time()), registration_id=str(uuid.uuid4()), identity=identity,
                    source='slowdns-explicit-root-registration')
        json_write(path, data)
        return self.public(data)

    def command(self, *args):
        try:
            result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, timeout=30, check=False)
        except (OSError, subprocess.TimeoutExpired):
            raise Refused('external command failed') from None
        require(result.returncode == 0, 'external command failed')
        return result.stdout.decode(errors='replace')

    @contextlib.contextmanager
    def config_guard(self):
        # Always acquire Xray before bundle mutex. An inherited descriptor is a
        # trusted root lease, not a bypass: verify inode/type/owner and flock it.
        leased = os.environ.get('SLOWDNS_XRAY_LOCK_FD')
        fd = int(leased) if leased else os.open(self.shared_lock, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            s = os.fstat(fd)
            path_s = self.shared_lock.lstat()
            require(stat.S_ISREG(s.st_mode) and s.st_uid == 0 and
                    (s.st_dev, s.st_ino) == (path_s.st_dev, path_s.st_ino), 'invalid Xray lock lease')
            if leased:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            else:
                lock_exclusive(fd)
            yield
        finally:
            if not leased:
                os.close(fd)

    def password(self, user):
        output = self.command(self.passwd_bin, '-S', user).split()
        require(len(output) >= 2 and output[0] == user and output[1] in ('P', 'L', 'NP'),
                'unknown passwd status')
        rows = [r.split(':') for r in self.shadow.read_text().splitlines() if r.split(':')[0] == user]
        require(len(rows) == 1 and len(rows[0]) == 9, 'missing shadow identity')
        require(bool(rows[0][1]), 'passwordless SSH identity is not safe for temporary password locking')
        if rows[0][8]:
            require(rows[0][8].isdigit(), 'unsafe shadow metadata')
        if rows[0][7]:
            require(rows[0][7].isdigit() and int(rows[0][7]) * 86400 > int(time.time()), 'SSH account expired')
        return {'status': output[1], 'hash_digest': digest(rows[0][1]),
                'account_digest': digest(json.dumps(rows[0]))}

    def state(self, user):
        data = json_read(self.states / (user + '.json'))
        require(data.get('schema') == 1 and data.get('owner') == 'slowdns-account-lock/v1' and
                data.get('username') == user and isinstance(data.get('until_epoch'), int) and
                isinstance(data.get('blocks'), list), 'invalid bundle metadata')
        return data

    def foreign(self, user):
        for proto in ('vmess', 'vless'):
            for kind in ('lock', 'iplock'):
                path = self.limits / (kind + '-' + proto)
                if path.exists():
                    safe_file(path)
                    if any(line.split() and line.split()[0] == user for line in path.read_text().splitlines()):
                        return True
        return False

    def ssh_external(self, user):
        return ((self.ssh_locks / (user + '.unlock')).exists() or
                (self.manual_locks / ('lock-' + user)).exists())

    @staticmethod
    def blocks(text, user, identifier):
        # Native scripts insert '#vms USER DATE' then '},{...'. The closing
        # brace belongs to the next delimiter, so preserve that delimiter.
        # Consume only this user's exact marker and bytes, never synthesize JSON.
        markers = list(re.finditer(r'(?m)^[ \t]*(#vms|#vmsg|#vls|#vlsg|###)[ \t]+([^\s]+)[ \t]+([^\r\n]+)\r?\n', text))
        records = []
        for match in markers:
            if match.group(2) != user:
                continue
            start = match.end()
            opening = re.match(r'[ \t]*},[ \t]*{', text[start:])
            require(opening is not None, 'unsupported user block format')
            obj_start = start + opening.end() - 1
            depth, quoted, escaped, comment = 0, False, False, False
            end = None
            for pos in range(obj_start, len(text)):
                ch = text[pos]
                if comment:
                    if ch == '\n': comment = False
                    continue
                if quoted:
                    if escaped: escaped = False
                    elif ch == '\\': escaped = True
                    elif ch == '"': quoted = False
                    continue
                if ch == '#': comment = True
                elif ch == '"': quoted = True
                elif ch == '{': depth += 1
                elif ch == '}':
                    depth -= 1
                    if depth == 0:
                        end = pos
                        break
            require(end is not None, 'unterminated user block')
            raw_json = re.sub(r'(?m)^[ \t]*#[^\n]*', '', text[obj_start:end + 1])
            try:
                obj = json.loads(raw_json)
            except ValueError:
                raise Refused('unrecognized client JSON') from None
            require(obj.get('id') == identifier and obj.get('email') == user,
                    'Xray block identity mismatch')
            next_markers = [m for m in markers if match.end() <= m.start() <= end]
            block_end = next_markers[0].start() if next_markers else text.rfind('\n', obj_start, end) + 1
            delimiter_start = next_markers[0].end() if next_markers else block_end
            require(block_end > obj_start and not text[delimiter_start:end].strip(), 'unsafe block delimiter')
            records.append({'offset': match.start(), 'text': text[match.start():block_end],
                            'marker': match.group(1), 'expiry_label': match.group(3).strip()})
        require(any(r['marker'] == '#vms' for r in records) and any(r['marker'] == '#vls' for r in records),
                'both package protocols must exist')
        return records

    def validate_config(self, text):
        safe_file(self.config)
        fd, name = tempfile.mkstemp(prefix='.slowdns-candidate.', suffix='.json', dir=self.config.parent)
        try:
            with os.fdopen(fd, 'w') as f:
                f.write(text)
                f.flush()
                os.fsync(f.fileno())
            self.command(self.xray_bin, 'run', '-test', '-config', name)
        finally:
            os.unlink(name)

    def snapshot(self, paths):
        values = {}
        for path in paths:
            if path.exists():
                safe_file(path)
                values[path] = (path.read_bytes(), stat.S_IMODE(path.stat().st_mode))
            else:
                require(not path.is_symlink(), 'unsafe symlink')
                values[path] = None
        return values

    def restore_files(self, values):
        for path, previous in values.items():
            if previous is None:
                path.unlink(missing_ok=True)
            else:
                atomic_write(path, *previous)

    def audit(self, event, user, epoch):
        self.log.parent.mkdir(parents=True, exist_ok=True)
        previous = self.log.read_bytes() if self.log.exists() else b''
        atomic_write(self.log, previous + (json.dumps({'event': event, 'username': user, 'until_epoch': epoch}) + '\n').encode())

    def session_identity(self, pid, user, uid):
        base = self.proc / str(pid)
        try:
            values = {}
            for line in (base / 'status').read_text().splitlines():
                key, _, value = line.partition(':')
                values[key] = value.split()
            if values.get('Uid') != [str(uid)] * 4 or values.get('Name') not in (['sshd'], ['sshd-session']):
                return None
            args = (base / 'cmdline').read_bytes().split(b'\0', 1)[0].decode()
            if not re.fullmatch(r'(?:sshd|sshd-session): ' + re.escape(user) + r'(?:@[^\s]+)?[ ]*', args):
                return None
            exe = base / 'exe'
            target = exe.resolve(strict=True)
            info = target.stat()
            if target.name not in ('sshd', 'sshd-session') or info.st_uid != 0 or info.st_mode & 0o022:
                return None
            fields = (base / 'stat').read_text().rsplit(')', 1)[1].split()
            return {'pid': pid, 'uid': uid, 'start': fields[19], 'ppid': fields[1],
                    'exe': [info.st_dev, info.st_ino]}
        except (FileNotFoundError, ProcessLookupError):
            return None

    def terminate_sessions(self, user):
        # No UID-wide kill or PID-only signal fallback. Pin a verified,
        # authenticated OpenSSH user child, then recheck start identity.
        registry = self.registered(user)
        require(hasattr(os, 'pidfd_open') and hasattr(signal, 'pidfd_send_signal'), 'pidfd support required')
        terminated = []
        with os.scandir(self.proc) as entries:
            pids = [int(entry.name) for entry in entries if entry.name.isdigit()]
        for pid in pids:
            identity = self.session_identity(pid, user, registry['identity']['uid'])
            if identity is None:
                continue
            try:
                fd = os.pidfd_open(pid, 0)
            except ProcessLookupError:
                continue
            try:
                if self.session_identity(pid, user, registry['identity']['uid']) != identity:
                    continue
                require(self.identity(user) == registry['identity'], 'SSH identity changed before termination')
                try:
                    signal.pidfd_send_signal(fd, signal.SIGTERM, None, 0)
                    terminated.append(pid)
                except ProcessLookupError:
                    pass
            finally:
                os.close(fd)
        return terminated

    def lock(self, user, until, reason):
        registry = self.registered(user)
        require(until > int(time.time()) and until <= registry['expiry_epoch'], 'invalid lock interval')
        require(bool(re.fullmatch(r'[a-zA-Z0-9_.:-]{1,80}', reason)), 'invalid reason')
        path = self.states / (user + '.json')
        if path.exists():
            current = self.state(user)
            require(current.get('registration_id') == registry['registration_id'] and current.get('phase') == 'locked',
                    'existing bundle identity mismatch')
            return {'username': user, 'locked': True, 'until_epoch': current['until_epoch'], 'idempotent': True,
                    'terminated_pids': self.terminate_sessions(user)}
        require(not self.foreign(user), 'foreign Xray lock exists')
        original = self.config.read_text()
        records = self.blocks(original, user, registry['uuid'])
        candidate = original
        for record in reversed(records):
            # Stable owned protocol slot survives other accounts' config edits.
            # Keep it at the exact former block position; never replay offsets.
            slot = '# slowdns-account-lock:' + registry['registration_id'] + ':' + record['marker'][1:] + '\n'
            require(slot not in original, 'duplicate package restoration slot')
            record['slot'] = slot
            i = record['offset']
            candidate = candidate[:i] + slot + candidate[i + len(record['text']):]
        self.validate_config(candidate)
        before = self.password(user)
        ip_paths = [self.limits / ('iplock-' + p) for p in ('vmess', 'vless')]
        self.log.parent.mkdir(parents=True, exist_ok=True)
        snapshots = self.snapshot([self.config, *ip_paths, path, self.log])
        state = dict(schema=1, owner='slowdns-account-lock/v1', username=user,
                     uuid=registry['uuid'], expiry_epoch=registry['expiry_epoch'],
                     registration_id=registry['registration_id'], until_epoch=until, reason=reason,
                     phase='preparing', blocks=records, blocks_digest=digest(json.dumps(records, sort_keys=True)),
                     ssh_before_status=before['status'],
                     ssh_owned=before['status'] == 'P' and not self.ssh_external(user), ip_rows={})
        changed_ssh = False
        replaced = False
        after = None
        try:
            json_write(path, state)
            # Deny new password logins before any external session termination.
            if before['status'] == 'P':
                changed_ssh = True
                try:
                    self.command(self.usermod_bin, '-L', user)
                finally:
                    # Even a nonzero usermod may have changed shadow. Verify
                    # exact expected digest before permitting inverse rollback.
                    after = self.password(user)
            else:
                after = self.password(user)
            require(after['status'] == 'L', 'SSH lock was not applied')
            require(self.identity(user) == registry['identity'], 'SSH identity changed during lock')
            state['ssh_after'] = after
            require(self.config.read_text() == original, 'concurrent Xray config write')
            atomic_write(self.config, candidate, snapshots[self.config][1])
            replaced = True
            for proto, ip_path in zip(('vmess', 'vless'), ip_paths):
                label = next(r['expiry_label'] for r in records if r['marker'] == ('#vms' if proto == 'vmess' else '#vls'))
                require(len(label.split()) == 1, 'invalid display expiry')
                row = f'{user} {registry["uuid"]} {label} {until}\n'
                previous = snapshots[ip_path][0] if snapshots[ip_path] else b''
                require(not previous or previous.endswith(b'\n'), 'unterminated iplock file')
                atomic_write(ip_path, previous + row.encode(), snapshots[ip_path][1] if snapshots[ip_path] else 0o600)
                state['ip_rows'][proto] = row
            self.command(self.systemctl_bin, 'restart', 'xray')
            state['phase'] = 'locked'
            json_write(path, state)
            self.audit('locked', user, until)
        except Exception:
            failed = False
            try:
                self.restore_files(snapshots)
                if replaced:
                    self.command(self.systemctl_bin, 'restart', 'xray')
            except Exception:
                failed = True
            try:
                if changed_ssh:
                    require(self.identity(user) == registry['identity'], 'SSH identity changed during rollback')
                    require(after is not None and self.password(user) == after, 'SSH changed during rollback')
                    self.command(self.usermod_bin, '-U', user)
                    require(self.password(user)['status'] == before['status'], 'SSH rollback failed')
            except Exception:
                failed = True
            if failed:
                state['phase'] = 'rollback_failed'
                json_write(path, state)
            raise Refused('lock failed; rollback attempted') from None
        # Irreversible termination is strictly post-commit; a failure leaves denial
        # intact and returns nonzero. An idempotent lock retries termination.
        return {'username': user, 'locked': True, 'until_epoch': until,
                'terminated_pids': self.terminate_sessions(user)}

    def unlock(self, user, now):
        path = self.states / (user + '.json')
        state = self.state(user)
        if now < state['until_epoch']:
            return False
        registry = self.registered(user, now)
        require(state.get('phase') == 'locked' and state.get('registration_id') == registry['registration_id'] and
                state.get('uuid') == registry['uuid'] and state.get('expiry_epoch') == registry['expiry_epoch'],
                'bundle identity changed')
        require(not self.ssh_external(user), 'external SSH lock')
        current_password = self.password(user)
        require(current_password == state.get('ssh_after'), 'SSH lock changed externally')
        for proto in ('vmess', 'vless'):
            quota = self.limits / ('lock-' + proto)
            if quota.exists():
                require(not any(r.split() and r.split()[0] == user for r in quota.read_text().splitlines()),
                        'quota or manual Xray lock')
        original = self.config.read_text()
        require(digest(json.dumps(state['blocks'], sort_keys=True)) == state.get('blocks_digest'),
                'saved client blocks changed')
        require(not re.search(r'(?m)^[ \t]*(?:#vms|#vmsg|#vls|#vlsg|###)[ \t]+' + re.escape(user) + r'[ \t]', original),
                'client was recreated while locked')
        require(not re.search(r'"email"\s*:\s*"' + re.escape(user) + r'"', original),
                'client identity already active')
        candidate = original
        slots = set()
        for record in state['blocks']:
            expected = '# slowdns-account-lock:' + registry['registration_id'] + ':' + record['marker'][1:] + '\n'
            require(record.get('slot') == expected and expected not in slots and candidate.count(expected) == 1,
                    'owned protocol slot missing or ambiguous')
            slots.add(expected)
            candidate = candidate.replace(expected, record['text'], 1)
        # Verify saved bytes still describe only the registered client identity.
        self.blocks(candidate, user, registry['uuid'])
        self.validate_config(candidate)
        ip_paths = [self.limits / ('iplock-' + p) for p in ('vmess', 'vless')]
        snapshots = self.snapshot([self.config, *ip_paths, path, self.log])
        updates = {}
        for proto, ip_path in zip(('vmess', 'vless'), ip_paths):
            require(ip_path.exists(), 'owned display row missing')
            text = ip_path.read_text()
            owned = state['ip_rows'][proto]
            rows = [r for r in text.splitlines(keepends=True) if r.split() and r.split()[0] == user]
            require(rows == [owned], 'display row ownership changed')
            updates[ip_path] = text.replace(owned, '', 1)
        ssh_changed = False
        replaced = False
        try:
            atomic_write(self.config, candidate, snapshots[self.config][1])
            replaced = True
            self.command(self.systemctl_bin, 'restart', 'xray')
            if state['ssh_owned']:
                require(self.password(user) == current_password, 'SSH changed during unlock')
                ssh_changed = True
                self.command(self.usermod_bin, '-U', user)
                require(self.password(user)['status'] == 'P', 'SSH unlock did not apply')
            for ip_path, text in updates.items():
                atomic_write(ip_path, text, snapshots[ip_path][1])
            self.audit('unlocked', user, state['until_epoch'])
            path.unlink()
        except Exception:
            failed = False
            try:
                if ssh_changed:
                    self.command(self.usermod_bin, '-L', user)
                    state['ssh_after'] = self.password(user)
                self.restore_files(snapshots)
                if replaced:
                    self.command(self.systemctl_bin, 'restart', 'xray')
            except Exception:
                failed = True
            if failed:
                state['phase'] = 'rollback_failed'
            json_write(path, state)
            raise Refused('unlock failed; rollback attempted') from None
        return True

    def forget(self, user):
        # Deletion is proven by absence from Linux passwd, canonical DB, active
        # config markers AND both entitlement files. Never restore from here.
        require(not any(r.split(':')[0] == user for r in self.passwd.read_text().splitlines()),
                'SSH identity still exists')
        require(not any(r.split() and r.split()[0] == user for r in self.db.read_text().splitlines()),
                'canonical expiry still exists')
        require(not re.search(r'(?m)^[ \t]*(?:#vms|#vmsg|#vls|#vlsg|###)[ \t]+' + re.escape(user) + r'[ \t]',
                              self.config.read_text()), 'Xray client still exists')
        for proto in ('vmess', 'vless'):
            path = self.limits / proto
            if path.exists():
                require(not any(r.split() and r.split()[0] == user for r in path.read_text().splitlines()),
                        'Xray entitlement still exists')
        targets = [self.accounts / (user + '.json'), self.states / (user + '.json')]
        previous = self.snapshot(targets)
        try:
            for path in targets:
                path.unlink(missing_ok=True)
        except OSError:
            self.restore_files(previous)
            raise
        return {'username': user, 'forgotten': True}

    @staticmethod
    def public(data):
        return {k: data[k] for k in ('username', 'uuid', 'expiry_epoch', 'created_epoch', 'registration_id', 'source')}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('register', help='explicit root attestation; no heuristic backfill')
    p.add_argument('user', type=username)
    p.add_argument('uuid')
    p.add_argument('expiry', type=int)
    for cmd in ('is-package', 'is-locked', 'status', 'forget'):
        p = sub.add_parser(cmd)
        p.add_argument('user', type=username)
    sub.add_parser('list')
    p = sub.add_parser('lock')
    p.add_argument('user', type=username)
    p.add_argument('until', type=int)
    p.add_argument('reason')
    p = sub.add_parser('unlock-due')
    p.add_argument('now', type=int)
    try:
        args = parser.parse_args(argv)
        manager = Manager()
        with manager.config_guard(), manager.guard():
            if args.command == 'register':
                result = manager.register(args.user, args.uuid, args.expiry)
            elif args.command == 'is-package':
                result = manager.public(manager.registry(args.user))
            elif args.command == 'list':
                result = {}
                for path in sorted(manager.accounts.glob('*.json')):
                    user = username(path.stem)
                    try:
                        result[user] = manager.public(manager.registered(user))
                    except (Refused, FileNotFoundError):
                        continue
            elif args.command == 'status':
                registry = manager.registered(args.user)
                result = dict(manager.public(registry), registered=True, locked=False)
                if (manager.states / (args.user + '.json')).exists():
                    state = manager.state(args.user)
                    result.update(locked=True, until_epoch=state['until_epoch'], phase=state['phase'])
            elif args.command == 'forget':
                result = manager.forget(args.user)
            elif args.command == 'is-locked':
                result = {'username': args.user, 'locked': True, 'until_epoch': manager.state(args.user)['until_epoch']}
            elif args.command == 'lock':
                result = manager.lock(args.user, args.until, args.reason)
            elif args.command == 'unlock-due':
                result = {'unlocked': [], 'blocked': []}
                for path in sorted(manager.states.glob('*.json')):
                    user = username(path.stem)
                    try:
                        if manager.unlock(user, args.now):
                            result['unlocked'].append(user)
                    except (Refused, OSError, ValueError, KeyError, TypeError):
                        result['blocked'].append(user)
                if result['blocked']:
                    print(json.dumps(result, sort_keys=True))
                    return 1
            else:
                raise Refused('operation not implemented')
        print(json.dumps(result, sort_keys=True))
        return 0
    except (Refused, OSError, ValueError, KeyError, TypeError):
        # Deliberately do not print exceptions containing config/shadow/subprocess data.
        print(json.dumps({'error': 'operation refused; identity, expiry, metadata or external operation unsafe'}), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
