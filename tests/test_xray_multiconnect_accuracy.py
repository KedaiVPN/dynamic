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

    def set_api(self, users_ips, last_seen_map=None):
        def mk_entry(email, ip):
            ls = T0
            if last_seen_map and (email, ip) in last_seen_map:
                ls = last_seen_map[(email, ip)]
            elif last_seen_map and ip in last_seen_map:
                ls = last_seen_map[ip]
            return {'ip': ip, 'lastSeen': str(ls)}

        self.api_payload.write_text(json.dumps({
            'users': [
                {'email': email, 'ips': [mk_entry(email, ip) for ip in ips]}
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
            for row in rows:
                if len(row) == 4:
                    ts, ip, email, dest = row
                else:
                    ts, ip, email = row
                    dest = 'tcp:1.1.1.1:443'
                stamp = datetime.datetime.fromtimestamp(ts).strftime('%Y/%m/%d %H:%M:%S')
                f.write(f'{stamp} from {ip}:0 accepted {dest} email: {email}\n')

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
        self.assertIn('"HandlerService"', ins)
        self.assertIn('"tag": "vless-ws"', ins)
        self.assertIn('ensure_handler_service', upd)
        self.assertIn('ensure_inbound_tags', upd)

    def _set_cf_edge_ss(self):
        self.ss_state.write_text(json.dumps({
            'listeners': ['LISTEN 0 128 0.0.0.0:443 0.0.0.0:*'],
            'snapshots': [[
                'ESTAB 0 0 192.0.2.1:443 162.158.218.32:41234',
                '\t cubic bytes_received:8000 bytes_acked:25000 lastrcv:50 lastack:50',
            ]],
        }))

    def test_phase5_silent_zombie_over_300s_behind_cloudflare_does_not_lock(self):
        # Reproduce real PribadiVL632 incident (limit=2):
        # Old twin IPs (101.174 expired, 104.105 stuck in OnlineMap for 328s) stopped at T0-28.
        # New IPs (107.68, 106.82) became active from T0-28..T0+299 behind Cloudflare Proxy.
        (self.limits / 'vless').write_text('vl_u uuid-vl 2030-01-01 400 2\n')
        self._set_cf_edge_ss()
        self.set_api(
            {'vl_u': ['140.213.101.174', '140.213.104.105', '140.213.107.68']},
            last_seen_map={
                '140.213.101.174': T0 - 28,
                '140.213.104.105': T0 - 28,
                '140.213.107.68': T0,
            },
        )
        self.run_tick(T0)
        self.set_api(
            {'vl_u': ['140.213.104.105', '140.213.106.82', '140.213.107.68']},
            last_seen_map={
                '140.213.104.105': T0 - 28,  # 328s silent by T0+300
                '140.213.106.82': T0 + 298,
                '140.213.107.68': T0 + 299,
            },
        )
        for off in (60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 - 60, '140.213.101.174', 'vl_u', 'tcp:www.google.com:443'),
            (T0 - 28, '140.213.101.174', 'vl_u', 'tcp:www.google.com:443'),
            (T0 - 50, '140.213.104.105', 'vl_u', 'tcp:www.google.com:443'),
            (T0 - 28, '140.213.104.105', 'vl_u', 'tcp:www.google.com:443'),
            (T0 - 28, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 5, '140.213.106.82', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 250, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 260, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 270, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 280, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 290, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 299, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443'),
            (T0 + 298, '140.213.106.82', 'vl_u', 'tcp:www.google.com:443'),
        ])
        (self.base / 'ss_call_idx').unlink(missing_ok=True)
        self.run_tick(T0 + 300)
        self.assertFalse((self.limits / 'iplock-vless').read_text().strip())

    def test_phase5_silent_zombie_beyond_600s_same_carrier_does_not_lock(self):
        # Old IP (140.213.104.105) went silent 700s ago (even outside 600s log window),
        # while active IP (140.213.107.68, same XL carrier pool) streams actively.
        self._set_cf_edge_ss()
        self.set_api(
            {'vl_u': ['140.213.104.105', '140.213.107.68']},
            last_seen_map={'140.213.104.105': T0 - 400, '140.213.107.68': T0 + 295},
        )
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 250 + i * 8, '140.213.107.68', 'vl_u', 'tcp:www.google.com:443')
            for i in range(6)
        ])
        (self.base / 'ss_call_idx').unlink(missing_ok=True)
        self.run_tick(T0 + 300)
        self.assertFalse((self.limits / 'iplock-vless').read_text().strip())

    def test_phase5_cross_isp_long_lived_mux_peer_still_locks(self):
        # Positive control: Device 1 on Telkomsel (182.2.10.1) is a long-lived mux peer
        # with 0 recent accepted lines; Device 2 on XL (140.213.20.2) is streaming.
        # Different ISPs + no prior non-mux burst -> must NOT prune -> must LOCK.
        self._set_cf_edge_ss()
        self.set_api(
            {'vl_u': ['182.2.10.1', '140.213.20.2']},
            last_seen_map={'182.2.10.1': T0 - 400, '140.213.20.2': T0 + 295},
        )
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 250 + i * 8, '140.213.20.2', 'vl_u', 'tcp:www.google.com:443')
            for i in range(6)
        ])
        (self.base / 'ss_call_idx').unlink(missing_ok=True)
        self.run_tick(T0 + 300)
        self.assertIn('vl_u ', (self.limits / 'iplock-vless').read_text())

    def test_phase5_xl_cgnat_single_device_dual_ip_cross_slash16_collapses(self):
        # Reproduce BibiVM835 / PribadiVL632 (1 phone, 2 XLNET-ID IPs across different /16s):
        # Burst-alternating with 3+ shared specific non-CDN destinations -> 1 device, no lock.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['140.213.24.150', '112.215.209.205']})
        # Alternating bursts sharing 4 specific hosts
        self.append_log([
            (T0 - 90, '140.213.24.150', 'vm_u', 'tcp:43.156.253.160:22'),
            (T0 - 85, '140.213.24.150', 'vm_u', 'tcp:api.termius.com:443'),
            (T0 - 80, '140.213.24.150', 'vm_u', 'tcp:kedaissh.com:443'),
            (T0 - 75, '140.213.24.150', 'vm_u', 'tcp:lyrics-api.example.dev:443'),
            (T0 - 50, '112.215.209.205', 'vm_u', 'tcp:43.156.253.160:22'),
            (T0 - 45, '112.215.209.205', 'vm_u', 'tcp:api.termius.com:443'),
            (T0 - 40, '112.215.209.205', 'vm_u', 'tcp:kedaissh.com:443'),
            (T0 - 35, '112.215.209.205', 'vm_u', 'tcp:lyrics-api.example.dev:443'),
            (T0 - 15, '140.213.24.150', 'vm_u', 'tcp:kedaissh.com:443'),
            (T0 - 5, '112.215.209.205', 'vm_u', 'tcp:api.termius.com:443'),
        ])
        self.run_tick(T0)
        self.assertFalse((self.limits / 'warn-vmess').read_text().strip())
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())

    def test_phase5_xl_cgnat_two_real_devices_different_profiles_locks(self):
        # Reproduce AgustiawanVM755 on a limit=1 account: both IPs are XLNET-ID,
        # but share ONLY common Meta/Google CDN and have mutually exclusive DoT DNS.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['203.78.121.36', '203.78.114.241']})
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 210, '203.78.121.36', 'vm_u', 'tcp:1.1.1.1:853'),
            (T0 + 220, '203.78.121.36', 'vm_u', 'tcp:57.144.193.33:443'),
            (T0 + 230, '203.78.121.36', 'vm_u', 'tcp:api.ad.intl.xiaomi.com:443'),
            (T0 + 240, '203.78.121.36', 'vm_u', 'tcp:47.241.30.51:5222'),
            (T0 + 215, '203.78.114.241', 'vm_u', 'tcp:1.0.0.0:853'),
            (T0 + 225, '203.78.114.241', 'vm_u', 'tcp:57.144.193.33:443'),
            (T0 + 235, '203.78.114.241', 'vm_u', 'tcp:156.59.239.236:8888'),
            (T0 + 245, '203.78.114.241', 'vm_u', 'tcp:172.217.112.4:443'),
        ])
        self.run_tick(T0 + 300)
        self.assertIn('vm_u ', (self.limits / 'iplock-vmess').read_text())

    def test_phase5_xl_cgnat_conflicting_oem_veto_locks(self):
        # Even when sharing 3 specific hosts, Xiaomi vs OPPO/HeyTap telemetry proves 2 phones.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['140.213.10.1', '140.213.20.2']})
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 200, '140.213.10.1', 'vm_u', 'tcp:api.ad.intl.xiaomi.com:443'),
            (T0 + 205, '140.213.20.2', 'vm_u', 'tcp:cloudconf-app-id.heytapmobile.com:443'),
            (T0 + 210, '140.213.10.1', 'vm_u', 'tcp:shop-a.example.id:443'),
            (T0 + 215, '140.213.20.2', 'vm_u', 'tcp:shop-a.example.id:443'),
            (T0 + 220, '140.213.10.1', 'vm_u', 'tcp:shop-b.example.id:443'),
            (T0 + 225, '140.213.20.2', 'vm_u', 'tcp:shop-b.example.id:443'),
            (T0 + 230, '140.213.10.1', 'vm_u', 'tcp:find.api.micloud.xiaomi.net:443'),
            (T0 + 235, '140.213.20.2', 'vm_u', 'tcp:obus-sg.dc.heytapmobile.com:443'),
            (T0 + 240, '140.213.10.1', 'vm_u', 'tcp:shop-c.example.id:443'),
            (T0 + 245, '140.213.20.2', 'vm_u', 'tcp:shop-c.example.id:443'),
        ])
        self.run_tick(T0 + 300)
        self.assertIn('vm_u ', (self.limits / 'iplock-vmess').read_text())

    def test_phase5_xl_cgnat_pair_cap_four_ips_still_locks(self):
        # 2 phones on XL = 4 concurrent IPs sharing destinations -> max 2 IPs per merged cluster
        # -> collapses to 2 devices > limit 1 -> MUST LOCK.
        self._set_cf_edge_ss()
        ips = ['140.213.10.1', '140.213.10.2', '112.215.20.1', '112.215.20.2']
        self.set_api({'vm_u': ips})
        rows = []
        hosts = ['tcp:site-one.example.id:443', 'tcp:site-two.example.id:443', 'tcp:site-three.example.id:443']
        for rnd, host in enumerate(hosts):
            for idx, ip in enumerate(ips):
                rows.append((T0 + 200 + rnd * 20 + idx * 3, ip, 'vm_u', host))
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log(rows)
        self.run_tick(T0 + 300)
        self.assertIn('vm_u ', (self.limits / 'iplock-vmess').read_text())

    def test_phase5_xl_cgnat_per_flow_high_shared_ratio_strong_spec_collapses(self):
        # Reproduce RebeccaVM861 17:21:02 (1 Oppo/Realme phone on XL per-flow CGNAT):
        # 50/50 split with ~30% shared seconds, identical DoT, heytapdl.com, and 4 specific hosts -> 1 device.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['112.215.208.128', '112.215.253.49']})
        rows = [
            # 3 shared seconds out of 10 active seconds -> shared_ratio = 0.30 (> 0.25, <= 0.55)
            (T0 - 90, '112.215.208.128', 'vm_u', 'tcp:8.8.8.8:853'),
            (T0 - 90, '112.215.253.49', 'vm_u', 'tcp:8.8.8.8:853'),
            (T0 - 80, '112.215.208.128', 'vm_u', 'udp:feed16-normal-sg.capcutapi.com:443'),
            (T0 - 80, '112.215.253.49', 'vm_u', 'udp:log32-normal-sg.capcutapi.com:443'),
            (T0 - 70, '112.215.208.128', 'vm_u', 'udp:71.18.74.211:443'),
            (T0 - 70, '112.215.253.49', 'vm_u', 'udp:71.18.74.211:443'),
            # 7 non-shared seconds giving 4 shared specific hosts + same heytapdl.com OEM
            (T0 - 60, '112.215.208.128', 'vm_u', 'udp:log32-normal-sg.capcutapi.com:443'),
            (T0 - 55, '112.215.253.49', 'vm_u', 'udp:feed16-normal-sg.capcutapi.com:443'),
            (T0 - 50, '112.215.208.128', 'vm_u', 'udp:36.64.249.99:443'),
            (T0 - 45, '112.215.253.49', 'vm_u', 'udp:36.64.249.99:443'),
            (T0 - 40, '112.215.208.128', 'vm_u', 'tcp:mdp-appconf-id.heytapdl.com:443'),
            (T0 - 35, '112.215.253.49', 'vm_u', 'tcp:mdp-appconf-sg.heytapdl.com:443'),
            (T0 - 20, '112.215.208.128', 'vm_u', 'tcp:mdp-appconf-id.heytapdl.com:443'),
        ]
        self.append_log(rows)
        self.run_tick(T0)
        self.assertFalse((self.limits / 'warn-vmess').read_text().strip())
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())

    def test_phase5_xl_cgnat_same_sec_same_host_split_ov3_collapses(self):
        # Reproduce RebeccaVM861 17:26:02 (1 phone with ov_spec=3, shared_ratio=0.33 > 0.25, <= 0.50,
        # and 2 same-second identical non-DNS host splits via UDP+TCP Happy Eyeballs) -> 1 device.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['112.215.208.128', '112.215.253.49']})
        rows = [
            # 2 shared seconds out of 6 active seconds -> ratio = 0.333, same_sec_same_host = 2
            (T0 - 80, '112.215.208.128', 'vm_u', 'udp:semanticlocation-pa.googleapis.com:443'),
            (T0 - 80, '112.215.253.49', 'vm_u', 'tcp:semanticlocation-pa.googleapis.com:443'),
            (T0 - 70, '112.215.208.128', 'vm_u', 'udp:instagram.fcgk27-2.fna.fbcdn.net:443'),
            (T0 - 70, '112.215.253.49', 'vm_u', 'tcp:instagram.fcgk27-2.fna.fbcdn.net:443'),
            (T0 - 60, '112.215.208.128', 'vm_u', 'udp:feed16-normal-sg.capcutapi.com:443'),
            (T0 - 60, '112.215.208.128', 'vm_u', 'udp:log32-normal-sg.capcutapi.com:443'),
            (T0 - 55, '112.215.253.49', 'vm_u', 'udp:feed16-normal-sg.capcutapi.com:443'),
            (T0 - 55, '112.215.253.49', 'vm_u', 'udp:log32-normal-sg.capcutapi.com:443'),
            (T0 - 50, '112.215.208.128', 'vm_u', 'udp:36.64.249.99:443'),
            (T0 - 45, '112.215.253.49', 'vm_u', 'udp:36.64.249.99:443'),
        ]
        self.append_log(rows)
        self.run_tick(T0)
        self.assertFalse((self.limits / 'warn-vmess').read_text().strip())
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())

    def test_phase5_xl_cgnat_heytapdl_vs_xiaomi_oem_veto_locks(self):
        # Even with 4 shared specific hosts, heytapdl.com (oppo_realme) vs xiaomi.com proves 2 phones -> LOCK.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['112.215.208.128', '112.215.253.49']})
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        self.append_log([
            (T0 + 200, '112.215.208.128', 'vm_u', 'tcp:mdp-appconf-id.heytapdl.com:443'),
            (T0 + 205, '112.215.253.49', 'vm_u', 'tcp:api.ad.intl.xiaomi.com:443'),
            (T0 + 210, '112.215.208.128', 'vm_u', 'tcp:mdp-appconf-sg.heytapdl.com:443'),
            (T0 + 215, '112.215.253.49', 'vm_u', 'tcp:find.api.micloud.xiaomi.net:443'),
            (T0 + 220, '112.215.208.128', 'vm_u', 'udp:site-a.example.id:443'),
            (T0 + 225, '112.215.253.49', 'vm_u', 'udp:site-a.example.id:443'),
            (T0 + 230, '112.215.208.128', 'vm_u', 'udp:site-b.example.id:443'),
            (T0 + 235, '112.215.253.49', 'vm_u', 'udp:site-b.example.id:443'),
            (T0 + 240, '112.215.208.128', 'vm_u', 'udp:site-c.example.id:443'),
            (T0 + 245, '112.215.253.49', 'vm_u', 'udp:site-c.example.id:443'),
            (T0 + 250, '112.215.208.128', 'vm_u', 'udp:site-d.example.id:443'),
            (T0 + 255, '112.215.253.49', 'vm_u', 'udp:site-d.example.id:443'),
        ])
        self.run_tick(T0 + 300)
        self.assertIn('vm_u ', (self.limits / 'iplock-vmess').read_text())

    def test_phase5_xl_cgnat_excessive_shared_ratio_over_55_still_locks(self):
        # Even with 4 shared specific hosts, >55% continuous simultaneous seconds still locks.
        self._set_cf_edge_ss()
        self.set_api({'vm_u': ['112.215.208.128', '112.215.253.49']})
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off)
        # 4 shared seconds out of 5 active seconds -> shared_ratio = 0.80 (> 0.55)
        self.append_log([
            (T0 + 210, '112.215.208.128', 'vm_u', 'udp:site-a.example.id:443'),
            (T0 + 210, '112.215.253.49', 'vm_u', 'udp:site-b.example.id:443'),
            (T0 + 220, '112.215.208.128', 'vm_u', 'udp:site-b.example.id:443'),
            (T0 + 220, '112.215.253.49', 'vm_u', 'udp:site-a.example.id:443'),
            (T0 + 230, '112.215.208.128', 'vm_u', 'udp:site-c.example.id:443'),
            (T0 + 230, '112.215.253.49', 'vm_u', 'udp:site-d.example.id:443'),
            (T0 + 240, '112.215.208.128', 'vm_u', 'udp:site-d.example.id:443'),
            (T0 + 240, '112.215.253.49', 'vm_u', 'udp:site-c.example.id:443'),
            (T0 + 250, '112.215.208.128', 'vm_u', 'udp:only-a.example.id:443'),
        ])
        self.run_tick(T0 + 300)
        self.assertIn('vm_u ', (self.limits / 'iplock-vmess').read_text())

    def test_phase5_api_hot_reload_rmu_adu_and_restart_fallback(self):
        # Full JSON config with HandlerService + inbound tags
        full_cfg = """{
  "inbounds": [
    {"port": 10085, "protocol": "dokodemo-door", "tag": "api", "settings": {"address": "127.0.0.1"}},
    {
      "port": 10001,
      "protocol": "vless",
      "tag": "vless-ws",
      "settings": {
        "clients": [
          {
            "id": "seed"
#vless
#vls vl_u 2030-01-01
},{"id": "uuid-vl","email": "vl_u"
          }
        ]
      }
    },
    {
      "port": 10005,
      "protocol": "vless",
      "tag": "vless-grpc",
      "settings": {
        "clients": [
          {
            "id": "seed"
#vlessgrpc
#vlsg vl_u 2030-01-01
},{"id": "uuid-vl","email": "vl_u"
          }
        ]
      }
    }
  ],
  "api": {
    "services": ["HandlerService", "StatsService"],
    "tag": "api"
  }
}
"""
        self.config.write_text(full_cfg)
        api_calls_log = self.base / 'api_calls.jsonl'
        restarts_log = self.base / 'systemctl.log'

        self.mock_xray.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys
base = pathlib.Path(os.environ['ACC_TEST_DIR'])
args = sys.argv[1:]
if len(args) >= 2 and args[0] == 'api' and args[1] in ('rmu', 'adu'):
    rec = {'cmd': args[1], 'args': args}
    if args[1] == 'adu':
        rec['payload'] = json.loads(pathlib.Path(args[-1]).read_text())
    with (base / 'api_calls.jsonl').open('a') as f:
        f.write(json.dumps(rec) + '\\n')
    if os.environ.get('FAIL_RMU') == '1' and args[1] == 'rmu':
        print('rpc error: unknown service HandlerService', file=sys.stderr)
        sys.exit(1)
    if args[1] == 'adu':
        n = len(rec['payload'].get('inbounds') or [])
        for ib in rec['payload'].get('inbounds') or []:
            print(f"processing inbound: {ib.get('tag')}")
            print("result: ok")
        print(f"Added {n} user(s) in total.")
    else:
        print("Removed 1 user(s) in total.")
    sys.exit(0)
print((base / 'api_payload.json').read_text())
''')
        self.mock_xray.chmod(0o755)

        mock_systemctl = self.bin_dir / 'systemctl'
        mock_systemctl.write_text('''#!/usr/bin/env bash
echo "$*" >> "$ACC_TEST_DIR/systemctl.log"
''')
        mock_systemctl.chmod(0o755)

        self.set_api({'vl_u': ['198.51.100.10', '203.0.113.20']})
        extra = {'XRAY_SKIP_RESTART': '0', 'XRAY_AUTOLOCK_MODE': 'strict'}
        self.run_tick(T0, extra_env=extra)
        self.run_tick(T0 + 300, extra_env=extra)
        self.assertIn('vl_u ', (self.limits / 'iplock-vless').read_text())
        self.assertFalse(restarts_log.exists(), 'rmu hot-reload should avoid systemctl restart xray')

        calls = [json.loads(l) for l in api_calls_log.read_text().splitlines() if l.strip()]
        rmu_tags = [next(a.split('=', 1)[1] for a in c['args'] if a.startswith('-tag=')) for c in calls if c['cmd'] == 'rmu']
        self.assertEqual(rmu_tags, ['vless-ws', 'vless-grpc'])

        # Unlock after 5m (T0 + 600) via adu without restart
        self.set_api({})
        self.run_tick(T0 + 600, extra_env=extra)
        self.assertFalse((self.limits / 'iplock-vless').read_text().strip())
        self.assertFalse(restarts_log.exists(), 'adu hot-reload should avoid systemctl restart xray')
        calls = [json.loads(l) for l in api_calls_log.read_text().splitlines() if l.strip()]
        adu_calls = [c for c in calls if c['cmd'] == 'adu']
        self.assertEqual(len(adu_calls), 1)
        self.assertEqual([ib['tag'] for ib in adu_calls[0]['payload']['inbounds']], ['vless-ws', 'vless-grpc'])
        self.assertEqual(adu_calls[0]['payload']['inbounds'][0]['settings']['clients'][0], {'id': 'uuid-vl', 'email': 'vl_u'})

        # Fallback: when rmu fails, systemctl restart xray must be called
        self.set_api({'vl_u': ['198.51.100.10', '203.0.113.20']})
        self.run_tick(T0 + 900, extra_env=extra | {'FAIL_RMU': '1'})
        self.run_tick(T0 + 1200, extra_env=extra | {'FAIL_RMU': '1'})
        self.assertTrue(restarts_log.exists())
        self.assertIn('restart xray', restarts_log.read_text())


if __name__ == '__main__':
    unittest.main(verbosity=2)
