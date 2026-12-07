#!/usr/bin/env python3
"""Regression tests for Xray multi-connect accuracy (Phase 1-4):
- Kernel ss -H -tnoi zombie detection vs genuine concurrent byte flow
- Cloudflare proxy sequential handover (offline gaps, single-accept gRPC/WS, commuter chain)
- Strike 1 -> Strike 2 identity continuity reset in balanced mode
- ip_limit > 1 handover protection & IPv6 /48 rotation
- xray-account-detail.sh socket state display and Phase 1 config wiring
"""
import datetime
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
IPLOCK_SCRIPT = ROOT / 'xray-iplock.sh'
DETAIL_SCRIPT = ROOT / 'xray-account-detail.sh'
T0 = 1796180400  # 2026-12-02 09:00:00 UTC+7


class XrayMultiConnectAccuracyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='xray-acc-test-', dir=os.environ.get('TMPDIR'))
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.limits = self.base / 'limit'
        self.limits.mkdir()
        self.bin_dir = self.base / 'bin'
        self.bin_dir.mkdir()
        self.config = self.base / 'config.json'
        self.access = self.base / 'access.log'
        self.access.write_text('')
        self.ss_state = self.base / 'ss_state.json'
        self.api_payload = self.base / 'api_payload.json'

        self.original_cfg = (
            '#vms vm_u 2030-01-01\n},{"id":"uuid-vm","alterId":0,"email":"vm_u"\n},{\n'
            '#vls vl_u 2030-01-01\n},{"id":"uuid-vl","email":"vl_u"\n},{\n'
            '#tr tr_u 2030-01-01\n},{"password":"uuid-tr","email":"tr_u"\n},{\n'
        )
        self.config.write_text(self.original_cfg)
        (self.limits / 'vmess').write_text('vm_u uuid-vm 2030-01-01 200 1\n')
        (self.limits / 'vless').write_text('vl_u uuid-vl 2030-01-01 200 1\n')
        (self.limits / 'trojan').write_text('tr_u uuid-tr 2030-01-01 200 1\n')
        (self.base / 'mode').write_text('balanced\n')
        (self.base / 'duration').write_text('5\n')

        self.mock_xray = self.bin_dir / 'xray'
        self.mock_xray.write_text('''#!/usr/bin/env python3
import os, pathlib, sys
base = pathlib.Path(os.environ['ACC_TEST_DIR'])
print((base / 'api_payload.json').read_text())
''')
        self.mock_xray.chmod(0o755)

        self.mock_ss = self.bin_dir / 'ss'
        self.mock_ss.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys
base = pathlib.Path(os.environ['ACC_TEST_DIR'])
state_file = base / 'ss_state.json'
if not state_file.exists():
    sys.exit(0)
data = json.loads(state_file.read_text())
if '-tln' in sys.argv:
    for line in data.get('listeners', []):
        print(line)
    sys.exit(0)
idx_file = base / 'ss_call_idx'
idx = int(idx_file.read_text()) if idx_file.exists() else 0
snapshots = data.get('snapshots', [])
if snapshots:
    snap = snapshots[min(idx, len(snapshots) - 1)]
    idx_file.write_text(str(idx + 1))
    for line in snap:
        print(line)
''')
        self.mock_ss.chmod(0o755)

        self.env = os.environ | {
            'PATH': f"{self.bin_dir}:{os.environ.get('PATH', '')}",
            'ACC_TEST_DIR': str(self.base),
            'XRAY_CONFIG': str(self.config),
            'XRAY_LIMIT_DIR': str(self.limits),
            'XRAY_ACCESS_LOG': str(self.access),
            'XRAY_EXP_DB': str(self.base / 'expired.db'),
            'XRAY_AUTOLOCK_DURATION_FILE': str(self.base / 'duration'),
            'XRAY_AUTOLOCK_MODE_FILE': str(self.base / 'mode'),
            'XRAY_AUTOLOCK_DISABLED_FILE': str(self.base / 'disabled'),
            'XRAY_IPLOCK_LOG': str(self.base / 'iplock.log'),
            'XRAY_IPLOCK_RUN_LOCK': str(self.base / 'run.lock'),
            'XRAY_IPLOCK_LASTSCAN_FILE': str(self.base / 'lastscan'),
            'XRAY_BINARY': str(self.mock_xray),
            'XRAY_DISABLE_ONLINE_API': '0',
            'XRAY_IPLOCK_CONFIRM_INTERVAL_SEC': '0',
            'XRAY_SKIP_RESTART': '1',
            'STATUS_NOTIF_LIB': str(self.base / 'no-notif'),
        }

    def set_api(self, users_ips):
        self.api_payload.write_text(json.dumps({
            'users': [
                {'email': email, 'ips': [{'ip': ip, 'lastSeen': str(T0)} for ip in ips]}
                for email, ips in users_ips.items()
            ]
        }))

    def run_tick(self, now, extra_env=None):
        env = self.env | {'XRAY_NOW_EPOCH': str(now)}
        if extra_env:
            env |= extra_env
        res = subprocess.run(['bash', str(IPLOCK_SCRIPT)], env=env, capture_output=True, text=True, timeout=20)
        self.assertEqual(res.returncode, 0, res.stderr)

    def append_log(self, rows):
        with self.access.open('a') as f:
            for ts, ip, email in rows:
                stamp = datetime.datetime.fromtimestamp(ts).strftime('%Y/%m/%d %H:%M:%S')
                f.write(f'{stamp} from {ip}:0 accepted tcp:1.1.1.1:443 email: {email}\n')

    def test_direct_airplane_mode_stale_socket_defers_lock(self):
        # IP A is a dead zombie socket (lastrcv=32000ms, lastack=32000ms, retrans=1/2);
        # IP B is actively flowing data (lastrcv=100ms, bytes_received growing).
        self.set_api({'vl_u': ['198.51.100.10', '203.0.113.20']})
        self.ss_state.write_text(json.dumps({
            'listeners': ['LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'],
            'snapshots': [
                [
                    'ESTAB 0 0 192.0.2.1:443 198.51.100.10:50001',
                    '\t cubic bytes_received:5000 bytes_acked:12000 lastrcv:30000 lastack:30000 retrans:1/2',
                    'ESTAB 0 0 192.0.2.1:443 203.0.113.20:50002',
                    '\t cubic bytes_received:2000 bytes_acked:8000 lastrcv:200 lastack:100',
                ],
                [
                    'ESTAB 0 0 192.0.2.1:443 198.51.100.10:50001',
                    '\t cubic bytes_received:5000 bytes_acked:12000 lastrcv:45000 lastack:45000 retrans:1/3',
                    'ESTAB 0 0 192.0.2.1:443 203.0.113.20:50002',
                    '\t cubic bytes_received:9000 bytes_acked:32000 lastrcv:100 lastack:50',
                ],
            ],
        }))
        for off in (0, 60, 120, 180, 240, 300):
            (self.base / 'ss_call_idx').unlink(missing_ok=True)
            self.run_tick(T0 + off)
        self.assertFalse((self.limits / 'iplock-vless').read_text().strip())
        self.assertIn('vl_u DEFER (live confirmation: stale_peer_no_traffic)', (self.base / 'iplock.log').read_text())

    def test_direct_real_multiconnect_both_flowing_locks(self):
        # Positive control: both IPs actively transfer packets even without access.log hits.
        self.set_api({'vl_u': ['198.51.100.10', '203.0.113.20']})
        self.ss_state.write_text(json.dumps({
            'listeners': ['LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'],
            'snapshots': [[
                'ESTAB 0 0 192.0.2.1:443 198.51.100.10:50001',
                '\t cubic bytes_received:5000 bytes_acked:12000 lastrcv:150 lastack:100',
                'ESTAB 0 0 192.0.2.1:443 203.0.113.20:50002',
                '\t cubic bytes_received:4000 bytes_acked:9000 lastrcv:300 lastack:200',
            ]],
        }))
        for off in (0, 60, 120, 180, 240, 300):
            (self.base / 'ss_call_idx').unlink(missing_ok=True)
            self.run_tick(T0 + off)
        self.assertIn('vl_u ', (self.limits / 'iplock-vless').read_text())

    def test_cloudflare_airplane_mode_gap_and_single_accept_grpc_defers(self):
        # HAProxy ss sees only Cloudflare Edge IP (104.16.10.5).
        # User on IP A had 1 gRPC accept at T0+230, turned on Airplane Mode for 25s,
        # then reconnected on IP B with 1 accept at T0+255.
        self.set_api({'vm_u': ['114.10.20.1', '182.20.30.2']})
        self.ss_state.write_text(json.dumps({
            'listeners': ['LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'],
            'snapshots': [[
                'ESTAB 0 0 192.0.2.1:443 104.16.10.5:41234',
                '\t cubic bytes_received:8000 bytes_acked:25000 lastrcv:50 lastack:50',
            ]],
        }))
        for off in (0, 60, 120, 180, 240):
            (self.base / 'ss_call_idx').unlink(missing_ok=True)
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 230, '114.10.20.1', 'vm_u'),
            (T0 + 255, '182.20.30.2', 'vm_u'),
        ])
        (self.base / 'ss_call_idx').unlink(missing_ok=True)
        self.run_tick(T0 + 300)
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())
        self.assertIn('vm_u DEFER (live confirmation: ipv4_handover_pattern)', (self.base / 'iplock.log').read_text())

    def test_cloudflare_commuter_chain_and_strike_continuity_reset(self):
        # Strike 1 at T0 with network pair (A, B). By T0+300 user roamed to completely new pair (C, D).
        # Continuity check must reset Strike 1 instead of immediately locking on unrelated roaming.
        self.set_api({'tr_u': ['114.10.1.1', '114.10.1.2']})
        self.run_tick(T0)
        self.assertIn('tr_u ', (self.limits / 'warn-trojan').read_text())

        self.set_api({'tr_u': ['202.50.1.1', '182.1.2.1']})
        for off in (60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.run_tick(T0 + 300)
        self.assertFalse((self.limits / 'iplock-trojan').read_text().strip())
        warn_txt = (self.limits / 'warn-trojan').read_text()
        self.assertIn(f'tr_u {T0 + 300} 2 ', warn_txt)

    def test_cloudflare_real_multiconnect_interleaved_locks(self):
        # Positive control behind Cloudflare: both IPs interleave active requests during confirmation.
        self.set_api({'vm_u': ['114.10.20.1', '182.20.30.2']})
        self.ss_state.write_text(json.dumps({
            'listeners': ['LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'],
            'snapshots': [[
                'ESTAB 0 0 192.0.2.1:443 104.16.10.5:41234',
                '\t cubic bytes_received:8000 bytes_acked:25000 lastrcv:50 lastack:50',
            ]],
        }))
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 270, '114.10.20.1', 'vm_u'),
            (T0 + 280, '182.20.30.2', 'vm_u'),
            (T0 + 290, '114.10.20.1', 'vm_u'),
            (T0 + 295, '182.20.30.2', 'vm_u'),
        ])
        self.run_tick(T0 + 300)
        self.assertIn('vm_u ', (self.limits / 'iplock-vmess').read_text())

    def test_ip_limit_two_with_one_device_handover_defers(self):
        # User allowed 2 devices: IP_1 is steady, device 2 migrates IP_2 -> IP_3 (3 IPs in OnlineMap).
        (self.limits / 'vless').write_text('vl_u uuid-vl 2030-01-01 400 2\n')
        self.set_api({'vl_u': ['202.50.1.1', '114.10.20.1', '182.20.30.2']})
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 200, '202.50.1.1', 'vl_u'),
            (T0 + 210, '114.10.20.1', 'vl_u'),
            (T0 + 250, '182.20.30.2', 'vl_u'),
            (T0 + 280, '202.50.1.1', 'vl_u'),
        ])
        self.run_tick(T0 + 300)
        self.assertFalse((self.limits / 'iplock-vless').read_text().strip())
        self.assertIn('vl_u DEFER (live confirmation: ipv4_handover_pattern)', (self.base / 'iplock.log').read_text())

    def test_ipv6_slash48_sequential_handover_collapses(self):
        # Mobile carrier rotates /64 prefix within same /48 after Airplane Mode.
        self.set_api({'vl_u': ['2404:8000:1027:1::10', '2404:8000:1027:2::20']})
        self.append_log([
            (T0 - 90, '2404:8000:1027:1::10', 'vl_u'),
            (T0 - 20, '2404:8000:1027:2::20', 'vl_u'),
        ])
        self.run_tick(T0)
        self.assertFalse((self.limits / 'warn-vless').read_text().strip())

    def test_detail_menu_shows_flow_and_stale_socket_states(self):
        self.set_api({'vl_u': ['198.51.100.10', '203.0.113.20']})
        self.ss_state.write_text(json.dumps({
            'listeners': ['LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'],
            'snapshots': [[
                'ESTAB 0 0 192.0.2.1:443 198.51.100.10:50001',
                '\t cubic lastrcv:35000 lastack:35000 retrans:1/1',
                'ESTAB 0 0 192.0.2.1:443 203.0.113.20:50002',
                '\t cubic lastrcv:120 lastack:50',
            ]],
        }))
        res = subprocess.run(
            ['bash', '-c', '. "$1"; xray_check_user_logins vless "$2" "$3" 300 "$4" "$5"',
             '_', str(DETAIL_SCRIPT), str(self.config), str(self.access), str(T0), str(self.limits)],
            env=self.env, capture_output=True, text=True, timeout=15,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        clean = re.sub(r'\x1B\[[0-9;]*[mK]', '', res.stdout)
        self.assertIn('[LIVE] (STALE)', clean)
        self.assertIn('[LIVE] (FLOW)', clean)
        self.assertIn('~1/1 HP', clean)

    def test_phase1_keepalive_and_timeout_wiring(self):
        ins = (ROOT / 'ins-xray.sh').read_text()
        upd = (ROOT / 'update.sh').read_text()
        stp = (ROOT / 'setup.sh').read_text()
        cp = (ROOT / 'custom-path.sh').read_text()
        for txt in (ins, upd):
            self.assertIn('option clitcpka', txt)
            self.assertIn('timeout client-fin 15s', txt)
            self.assertIn('keepalive_timeout 65s;', txt)
            self.assertIn('proxy_read_timeout 60s;', txt)
            self.assertIn('grpc_read_timeout 60s;', txt)
            self.assertIn('99-xray-keepalive.conf', txt)
        self.assertIn('"connIdle": 90', ins)
        self.assertIn("'connIdle', 90", upd)
        self.assertIn('99-xray-keepalive.conf', stp)
        self.assertIn('proxy_read_timeout 60s;', cp)


if __name__ == '__main__':
    unittest.main(verbosity=2)
