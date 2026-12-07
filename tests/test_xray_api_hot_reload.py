#!/usr/bin/env python3
"""Tests for shared xray-api.sh HandlerService hot-reload (adu/rmu) and fallback wiring."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / 'xray-api.sh'
XP_SCRIPT = ROOT / 'xp.sh'


class XrayApiHotReloadTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='xray-api-test-', dir=os.environ.get('TMPDIR'))
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.bin_dir = self.base / 'bin'
        self.bin_dir.mkdir()
        self.xray_dir = self.base / 'xray'
        self.xray_dir.mkdir()
        self.limits = self.xray_dir / 'limit'
        self.limits.mkdir()
        self.cfg = self.xray_dir / 'config.json'
        self.api_calls = self.base / 'api_calls.jsonl'
        self.restarts = self.base / 'restarts.log'

        self.cfg.write_text('''{
  "inbounds": [
    {"listen": "127.0.0.1", "port": 10085, "protocol": "dokodemo-door", "tag": "api"},
    {"listen": "127.0.0.1", "port": 10001, "protocol": "vless", "tag": "vless-ws", "settings": {"decryption": "none", "clients": [{"id": "seed"\n#vless\n#vls expVL 2020-01-01\n},{"id": "uuid-vl","email": "expVL"\n}]}},
    {"listen": "127.0.0.1", "port": 10005, "protocol": "vless", "tag": "vless-grpc", "settings": {"decryption": "none", "clients": [{"id": "seed"\n#vlessgrpc\n#vlsg expVL 2020-01-01\n},{"id": "uuid-vl","email": "expVL"\n}]}},
    {"listen": "127.0.0.1", "port": 10002, "protocol": "vmess", "tag": "vmess-ws", "settings": {"clients": [{"id": "seed","alterId": 0\n#vmess\n#vms expVM 2020-01-01\n},{"id": "uuid-vm","alterId": 0,"email": "expVM"\n}]}},
    {"listen": "127.0.0.1", "port": 10006, "protocol": "vmess", "tag": "vmess-grpc", "settings": {"clients": [{"id": "seed","alterId": 0\n#vmessgrpc\n#vmsg expVM 2020-01-01\n},{"id": "uuid-vm","alterId": 0,"email": "expVM"\n}]}},
    {"listen": "127.0.0.1", "port": 10003, "protocol": "trojan", "tag": "trojan-ws", "settings": {"clients": [{"password": "seed"\n#trojanws\n#tr expTR 2020-01-01\n},{"password": "uuid-tr","email": "expTR"\n}]}},
    {"listen": "127.0.0.1", "port": 10007, "protocol": "trojan", "tag": "trojan-grpc", "settings": {"clients": [{"password": "seed"\n#trojangrpc\n#trg expTR 2020-01-01\n},{"password": "uuid-tr","email": "expTR"\n}]}},
    {"listen": "127.0.0.1", "port": 10004, "protocol": "shadowsocks", "tag": "ss-ws", "settings": {"clients": [{"password": "seed","method": "aes-128-gcm"\n#ssws\n#ssw expSS 2020-01-01\n},{"password": "uuid-ss","method": "aes-128-gcm","email": "expSS"\n}]}},
    {"listen": "127.0.0.1", "port": 10008, "protocol": "shadowsocks", "tag": "ss-grpc", "settings": {"clients": [{"password": "seed","method": "aes-128-gcm"\n#ssgrpc\n#sswg expSS 2020-01-01\n},{"password": "uuid-ss","method": "aes-128-gcm","email": "expSS"\n}]}}
  ],
  "api": {"services": ["HandlerService", "StatsService"], "tag": "api"}
}
''')

        mock_xray = self.bin_dir / 'xray'
        mock_xray.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys
base = pathlib.Path(os.environ['HOT_TEST_DIR'])
args = sys.argv[1:]
mode = os.environ.get('MOCK_XRAY_MODE', 'ok')
rec = {'args': args}
if len(args) >= 2 and args[0] == 'api' and args[1] == 'adu':
    rec['payload'] = json.loads(pathlib.Path(args[-1]).read_text())
with (base / 'api_calls.jsonl').open('a') as f:
    f.write(json.dumps(rec) + '\\n')

cmd = args[1] if len(args) >= 2 and args[0] == 'api' else ''
if mode == 'conn_refused':
    print('rpc error: code = Unavailable desc = connection refused')
    sys.exit(1)
if cmd == 'adu':
    if mode == 'adu_missing_port':
        print('failed to build config: infra/conf: Listen on AnyIP but no Port(s) set in InboundDetour.')
        print('Added 0 user(s) in total.')
        sys.exit(0)
    if mode == 'adu_already_exists':
        for ib in rec['payload']['inbounds']:
            print(f"processing inbound: {ib['tag']}")
            print('rpc error: code = Unknown desc = User already exists.')
        print('Added 0 user(s) in total.')
        sys.exit(0)
    for ib in rec['payload']['inbounds']:
        assert ib.get('port', 0) > 0, 'adu inbound missing port'
        if ib.get('protocol') == 'vless':
            assert ib['settings'].get('decryption') == 'none'
        print(f"processing inbound: {ib['tag']}")
        print('result: ok')
    print(f"Added {len(rec['payload']['inbounds'])} user(s) in total.")
    sys.exit(0)
if cmd == 'rmu':
    user = args[-1]
    if mode == 'handler_not_found':
        print('remove user: ' + user)
        print('rpc error: code = Unknown desc = app/proxyman/command: failed to get handler: bad-tag > app/proxyman/inbound: handler not found: bad-tag')
        print('Removed 0 user(s) in total.')
        sys.exit(0)
    absent = set(os.environ.get('ABSENT_USERS', '').split(','))
    if user in absent:
        print('remove user: ' + user)
        print(f'rpc error: code = Unknown desc = proxy: User {user} not found.')
        print('Removed 0 user(s) in total.')
        sys.exit(0)
    print('remove user: ' + user)
    print('Removed 1 user(s) in total.')
    sys.exit(0)
if cmd == 'inbounduser':
    if mode == 'handler_not_found':
        print('rpc error: code = Unknown desc = failed to get handler')
        sys.exit(1)
    print('{"users": []}')
    sys.exit(0)
''')
        mock_xray.chmod(0o755)

        mock_systemctl = self.bin_dir / 'systemctl'
        mock_systemctl.write_text('''#!/usr/bin/env bash
echo "$*" >> "$HOT_TEST_DIR/restarts.log"
''')
        mock_systemctl.chmod(0o755)

        self.env = os.environ | {
            'PATH': f"{self.bin_dir}:{os.environ.get('PATH', '')}",
            'HOT_TEST_DIR': str(self.base),
            'XRAY_API_LIB': str(HELPER),
            'XRAY_CONFIG': str(self.cfg),
            'XRAY_BINARY': str(mock_xray),
            'ABSENT_USERS': 'lockedOrphan',
        }

    def run_helper(self, bash_cmd, extra_env=None):
        return subprocess.run(
            ['bash', '-c', f'. "$XRAY_API_LIB"; {bash_cmd}'],
            env=self.env | (extra_env or {}),
            capture_output=True, text=True, timeout=15,
        )

    def test_helper_adu_payload_and_rmu_absent_handling(self):
        res = self.run_helper('''
            set -euo pipefail
            xray_sync_user_add vless u_vl uuid-1
            xray_sync_user_add vmess u_vm uuid-2
            xray_sync_user_add trojan u_tr uuid-3
            xray_sync_user_add ssws u_ss uuid-4 aes-128-gcm
            xray_sync_slowdns_add u_dns uuid-5
            xray_sync_user_add vless u_vl uuid-1
            xray_sync_renew vless u_vl "" 0
            xray_sync_renew ssws u_ss "" 0
            xray_sync_user_remove vless lockedOrphan
            xray_sync_slowdns_remove u_dns
        ''')
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertFalse(self.restarts.exists(), 'No systemctl restart allowed when API works')

        calls = [json.loads(l) for l in self.api_calls.read_text().splitlines()]
        adu_calls = [c for c in calls if c['args'][1] == 'adu']
        # vless, vmess, trojan, ssws, slowdns(vmess+vless=2), duplicate vless = 7 adu calls
        self.assertEqual(len(adu_calls), 7)
        for c in adu_calls:
            for ib in c['payload']['inbounds']:
                self.assertEqual(ib['listen'], '127.0.0.1')
                self.assertGreater(ib['port'], 0)
        ss_call = adu_calls[3]
        self.assertEqual([ib['tag'] for ib in ss_call['payload']['inbounds']], ['ss-ws', 'ss-grpc'])
        self.assertEqual(ss_call['payload']['inbounds'][0]['settings']['clients'][0],
                         {'method': 'aes-128-gcm', 'password': 'uuid-4', 'email': 'u_ss'})

    def test_helper_detects_silent_zero_rc_failures_and_falls_back(self):
        # Xray CLI returns rc=0 even on Added 0 / handler not found; helper must detect and fallback
        for mode, cmd in (
            ('adu_missing_port', 'xray_sync_user_add vless u_vl uuid-1'),
            ('handler_not_found', 'xray_sync_user_remove vless u_vl'),
            ('handler_not_found', 'xray_sync_renew vless u_vl "" 0'),
            ('conn_refused', 'xray_sync_slowdns_add u_dns uuid-5'),
        ):
            self.restarts.unlink(missing_ok=True)
            res = self.run_helper(cmd, extra_env={'MOCK_XRAY_MODE': mode})
            self.assertEqual(res.returncode, 0, f'{mode}: {res.stderr}')
            self.assertTrue(self.restarts.exists(), f'{mode} must fall back to restart')
            self.assertIn('restart xray', self.restarts.read_text())

        # already exists on adu must NOT trigger restart
        self.restarts.unlink(missing_ok=True)
        res = self.run_helper('xray_sync_user_add vless u_vl uuid-1', extra_env={'MOCK_XRAY_MODE': 'adu_already_exists'})
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertFalse(self.restarts.exists())

    def test_xp_auto_expired_and_orphan_use_rmu_without_restart(self):
        exp_db = self.base / 'expired-users.db'
        trash_db = self.base / 'expired-users-trash.db'
        exp_db.write_text('\n'.join([
            'expVM vmess 1577836800',
            'expVL vless 1577836800',
            'expTR trojan 1577836800',
            'expSS ssws 1577836800',
        ]) + '\n')
        trash_db.write_text('')
        for p in ('vmess', 'vless', 'trojan'):
            (self.limits / p).write_text('')
            (self.limits / f'lock-{p}').write_text('')
            (self.limits / f'iplock-{p}').write_text('')
        (self.limits / 'lock-vmess').write_text('lockedOrphan 99999999-9999-9999-9999-999999999999 2020-01-01 50 0\n')

        res = subprocess.run(
            ['bash', str(XP_SCRIPT)],
            env=self.env | {
                'EXP_DB': str(exp_db),
                'TRASH_DB': str(trash_db),
                'XRAY_DIR': str(self.xray_dir),
                'XRAY_LIMIT_DIR': str(self.limits),
                'SSH_LIMIT_FILE': str(self.base / 'ssh-limit.conf'),
            },
            capture_output=True, text=True, timeout=20,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertFalse(self.restarts.exists(), 'xp.sh must not restart xray when rmu handles all expired accounts')

        calls = [json.loads(l)['args'] for l in self.api_calls.read_text().splitlines()]
        rmu_users = [c[-1] for c in calls if len(c) >= 2 and c[0] == 'api' and c[1] == 'rmu']
        for expected in ('expVM', 'expVL', 'expTR', 'expSS', 'lockedOrphan'):
            self.assertIn(expected, rmu_users)
        self.assertIn('lockedOrphan vmess ', trash_db.read_text())

    def test_installer_and_lifecycle_scripts_wire_xray_api_cleanly(self):
        for installer in ('setup.sh', 'update.sh', 'install-api.sh'):
            self.assertIn('xray-api.sh', (ROOT / installer).read_text(), installer)

        sync_targets = {
            'api-modules/api-xray-create.sh': 'xray_sync_user_add',
            'api-modules/api-xray-trial.sh': 'xray_sync_user_add',
            'api-modules/api-xray-delete.sh': 'xray_sync_user_remove',
            'api-modules/api-xray-renew.sh': 'xray_sync_renew',
            'api-modules/api-slowdns-create.sh': 'xray_sync_slowdns_add',
            'api-modules/api-slowdns-trial.sh': 'xray_sync_slowdns_add',
            'api-modules/api-slowdns-delete.sh': 'xray_sync_slowdns_remove',
            'add-ws.sh': 'xray_sync_user_add',
            'add-vless.sh': 'xray_sync_user_add',
            'add-tr.sh': 'xray_sync_user_add',
            'add-ssws.sh': 'xray_sync_user_add',
            'add-slowdns.sh': 'xray_sync_slowdns_add',
            'trial-slowdns.sh': 'xray_sync_slowdns_add',
            'del-slowdns.sh': 'xray_sync_slowdns_remove',
            'menu-vmess.sh': 'xray_sync_renew',
            'menu-vless.sh': 'xray_sync_renew',
            'menu-trojan.sh': 'xray_sync_renew',
            'menu-ss.sh': 'xray_sync_renew',
            'xray-limit.sh': 'xray_sync_user_remove',
            'xp.sh': 'xray_sync_user_remove',
        }
        for rel, fn in sync_targets.items():
            txt = (ROOT / rel).read_text()
            self.assertIn('xray-api.sh', txt, rel)
            self.assertIn(fn, txt, rel)
            # Every remaining systemctl restart xray in these files must be indented inside fallback else/if
            for line in txt.splitlines():
                if 'systemctl restart xray' in line:
                    self.assertTrue(line.startswith(' '), f'{rel} has unguarded top-level restart: {line}')


if __name__ == '__main__':
    unittest.main(verbosity=2)
