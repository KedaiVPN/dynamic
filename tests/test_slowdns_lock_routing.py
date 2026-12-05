#!/usr/bin/env python3
# Python 3 stdlib unittest on Linux; run: python3 tests/test_slowdns_lock_routing.py
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class LockRoutingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = pathlib.Path(self.tmp.name)
        (self.base / 'bin').mkdir()
        (self.base / 'run').mkdir()
        (self.base / 'limit').write_text('alice 1\n')
        (self.base / 'duration').write_text('5\n')
        (self.base / 'library.sh').write_text('''slowdns_is_package() { [ "$1" = "$REGISTERED_USER" ]; }
slowdns_is_locked() { [ "${PACKAGE_ALREADY_LOCKED:-0}" = 1 ]; }
slowdns_lock_package() { printf 'package-lock %s %s %s\\n' "$1" "$2" "$3" >> "$ACTIONS"; }
slowdns_unlock_due() { printf 'package-unlock %s\\n' "$1" >> "$ACTIONS"; }
''')
        self.script('ss', '''if [[ "$*" == *-tlnp* ]]; then
printf '%s\\n' 'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=3))'
else
printf '%s\\n' 'ESTAB 0 0 198.51.100.8:22 36.71.10.20:51001 users:(("sshd",pid=900001,fd=4))' 'ESTAB 0 0 198.51.100.8:22 182.1.2.3:51002 users:(("sshd",pid=900002,fd=4))'
fi
''')
        self.script('ps', "printf '%s\\n' '900001 100 300 alice sshd: alice' '900002 100 300 alice sshd: alice'\n")
        self.script('id', 'echo 1001\n')
        self.script('passwd', 'echo "alice P 12/01/2026 0 99999 7 -1"\n')
        self.script('usermod', 'printf "usermod %s %s\\n" "$1" "$2" >> "$ACTIONS"\n')
        self.script('journalctl', 'exit 0\n')
        self.env = dict(os.environ, PATH=str(self.base / 'bin') + ':' + os.environ['PATH'],
                        LIMIT_FILE=str(self.base / 'limit'), DURATION_FILE=str(self.base / 'duration'),
                        RUN_LOCK_DIR=str(self.base / 'run'), LASTSCAN_FILE=str(self.base / 'run/lastscan'),
                        LOG_FILE=str(self.base / 'events'), WS_LOG_FILE=str(self.base / 'missing'),
                        ACTIVE_MAPPING_DIR=str(self.base / 'mapping'), DROPBEAR_AUTH_LOG=str(self.base / 'missing'),
                        STATUS_NOTIF_LIB=str(self.base / 'none'), ACTIONS=str(self.base / 'actions'),
                        SLOWDNS_ACCOUNT_LOCK_LIB=str(self.base / 'library.sh'), REGISTERED_USER='alice')

    def script(self, name, text):
        path = self.base / 'bin' / name
        path.write_text('#!/bin/bash\n' + text)
        path.chmod(0o700)

    def execute(self, now):
        result = subprocess.run(['bash', str(ROOT / 'tendang.sh')], env=dict(self.env, NOW_EPOCH=str(now)),
                                capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        path = self.base / 'actions'
        return path.read_text() if path.exists() else ''

    def test_confirmed_registered_package_never_uses_ssh_only_lock(self):
        self.execute(100000)
        actions = self.execute(100300)
        self.assertIn('package-lock alice 100600 multi_ip', actions)
        self.assertNotIn('usermod -L', actions)
        self.assertFalse((self.base / 'run/alice.unlock').exists())

    def test_same_name_without_registration_keeps_independent_ssh_lock(self):
        self.env['REGISTERED_USER'] = 'different'
        self.execute(100000)
        actions = self.execute(100300)
        self.assertIn('usermod -L alice', actions)
        self.assertNotIn('package-lock', actions)

    def test_package_unlock_runs_even_when_ssh_scan_is_throttled(self):
        self.execute(100000)
        actions = self.execute(100010)
        self.assertIn('package-unlock 100010', actions)

    def test_owned_package_lock_cannot_be_unlocked_by_legacy_ssh_metadata(self):
        self.env['PACKAGE_ALREADY_LOCKED'] = '1'
        (self.base / 'run/alice.unlock').write_text('99900\n')
        actions = self.execute(100000)
        self.assertNotIn('usermod -U', actions)
        self.assertTrue((self.base / 'run/alice.unlock').exists())


if __name__ == '__main__':
    unittest.main()
