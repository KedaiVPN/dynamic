#!/usr/bin/env python3
# Python 3 stdlib Linux integration; run: python3 tests/test_slowdns_real_ssh.py
"""Exercise collector against real forwarding-only SSH in isolated account files."""
import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]


def isolated():
    with tempfile.TemporaryDirectory(prefix='slowdns-real-ssh-', dir=os.environ.get('TMPDIR')) as temp:
        base = Path(temp)
        for name in ('etc-upper', 'etc-work', 'run', 'tmp'):
            (base / name).mkdir(mode=0o755)
        runner = 'set -e; mount --make-rprivate /; mount -t overlay overlay -o "lowerdir=/etc,upperdir=$1/etc-upper,workdir=$1/etc-work" /etc; mount --bind "$1/run" /run; mount --bind "$1/tmp" /tmp; export SLOWDNS_REAL_SSH_NS=1; exec /usr/bin/python3 "$2" "$1"'
        return subprocess.run(['unshare', '--mount', '--pid', '--fork', '--mount-proc', 'bash', '-c', runner, '_', str(base), __file__], timeout=60).returncode


class RealSSHTests(unittest.TestCase):
    def test_forward_only_sessions_and_byte_growth(self):
        base = Path(sys.argv[1])
        (Path('/run') / 'sshd').mkdir(mode=0o755)
        auth = Path('/run/test-authorized')
        auth.mkdir(mode=0o755)
        subprocess.run(['useradd', '-u', '55001', '-M', '-s', '/bin/sh', '-p', '*', 'sdnsprobe'], check=True)
        key = base / 'client'
        hostkey = base / 'host'
        for target in (key, hostkey):
            subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(target)], check=True)
        (auth / 'sdnsprobe').write_text((base / 'client.pub').read_text())
        (auth / 'sdnsprobe').chmod(0o644)
        def port():
            with socket.socket() as sock:
                sock.bind(('127.0.0.1', 0))
                return sock.getsockname()[1]
        ssh_port = port()
        target = socket.socket()
        self.addCleanup(target.close)
        target.bind(('127.0.0.1', 0))
        target.listen(4)
        target.settimeout(10)
        config = base / 'sshd_config'
        config.write_text(f'Port {ssh_port}\nListenAddress 127.0.0.1\nHostKey {hostkey}\nPidFile /run/sshd-probe.pid\nAuthorizedKeysFile /run/test-authorized/%u\nStrictModes no\nPasswordAuthentication no\nUsePAM no\nAllowTcpForwarding yes\nLogLevel ERROR\n')
        log = (base / 'sshd.log').open('w+')
        self.addCleanup(log.close)
        daemon = subprocess.Popen(['/usr/sbin/sshd', '-D', '-e', '-f', str(config)], stdout=log, stderr=log)
        self.addCleanup(lambda: daemon.terminate() if daemon.poll() is None else None)
        for attempt in range(50):
            try:
                with socket.create_connection(('127.0.0.1', ssh_port), timeout=1):
                    break
            except OSError:
                time.sleep(0.1)
        else:
            self.fail('SSH daemon did not start: ' + (base / 'sshd.log').read_text())
        clients = []
        def stop_process(process):
            if process.poll() is None:
                process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)
        self.addCleanup(stop_process, daemon)
        local_sockets = []
        inbound_sockets = []
        for _ in range(2):
            local_port = port()
            client = subprocess.Popen(['ssh', '-N', '-i', str(key), '-p', str(ssh_port), '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null', '-o', 'ExitOnForwardFailure=yes', '-L', f'127.0.0.1:{local_port}:127.0.0.1:{target.getsockname()[1]}', 'sdnsprobe@127.0.0.1'], stdout=log, stderr=log)
            clients.append(client)
            self.addCleanup(stop_process, client)
            for attempt in range(50):
                try:
                    connection = socket.create_connection(('127.0.0.1', local_port), timeout=1)
                    break
                except OSError:
                    time.sleep(0.1)
            else:
                log.flush()
                self.fail('Forward did not start: ' + (base / 'sshd.log').read_text())
            local_sockets.append(connection)
            self.addCleanup(connection.close)
            inbound, _ = target.accept()
            inbound_sockets.append(inbound)
            self.addCleanup(inbound.close)
        spec = importlib.util.spec_from_file_location('collector', ROOT / 'slowdns-session-lock.py')
        assert spec is not None and spec.loader is not None
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        before, _ = module.collect({'sdnsprobe': {'limit': 1}})
        self.assertTrue(before['healthy'])
        self.assertEqual(len(before['sessions']), 2, json.dumps(before))
        previous = {entry['id']: entry['rx_bytes'] for entry in before['sessions']}
        for outgoing, incoming in zip(local_sockets, inbound_sockets):
            outgoing.sendall(b'a' * 8192)
            data = incoming.recv(8192)
            self.assertTrue(data)
        time.sleep(0.2)
        after, _ = module.collect({'sdnsprobe': {'limit': 1}})
        self.assertEqual(len(after['sessions']), 2)
        self.assertTrue(all(row['rx_bytes'] > previous[row['id']] for row in after['sessions']))
        print('REAL SSH: two forwarding-only authenticated sessions, byte growth verified')


if __name__ == '__main__':
    if not os.environ.get('SLOWDNS_REAL_SSH_NS'):
        raise SystemExit(isolated())
    unittest.main(argv=[sys.argv[0]], verbosity=2)
