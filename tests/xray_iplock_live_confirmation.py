#!/usr/bin/env python3
"""Exercise the actual locker with isolated state and scripted Xray API replies."""
import datetime
import json
import os
from pathlib import Path
import subprocess
import tempfile
from typing import Any
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'xray-iplock.sh'
PROTOCOLS = {'vmess': ('vm_probe', '#vms'), 'vless': ('vl_probe', '#vls'), 'trojan': ('tr_probe', '#tr')}
IPS = ['198.51.100.10', '203.0.113.20']
T0 = 1796094000


class LiveConfirmationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='xray-live-test-', dir=os.environ.get('TMPDIR'))
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.limits = self.base / 'limit'
        self.limits.mkdir()
        self.config = self.base / 'config.json'
        self.original = '\n'.join(
            f'{marker} {user} 2030-01-01\n}},{{"id":"uuid-{proto}","email":"{user}"\n}},{{'
            for proto, (user, marker) in PROTOCOLS.items()
        ) + '\n# unrelated /vmess /vless /trojan-ws routes remain unchanged\n'
        self.config.write_text(self.original)
        for proto, (user, _) in PROTOCOLS.items():
            (self.limits / proto).write_text(f'{user} uuid-{proto} 2030-01-01 200 1\n')
        self.access = self.base / 'access.log'
        self.access.write_text('')
        self.responses = self.base / 'responses.json'
        self.calls = self.base / 'calls.json'
        self.mock = self.base / 'xray'
        self.mock.write_text('''#!/usr/bin/env python3
import fcntl, json, os, pathlib, sys, time
base = pathlib.Path(os.environ['LIVE_TEST_DIR'])
path = base / 'calls.json'
with (base / 'calls.lock').open('w') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    calls = json.loads(path.read_text()) if path.exists() else []
    index = len(calls)
    user = sys.argv[-1] if '-email' in sys.argv else None
    user_index = sum(call['args'][-1] == user for call in calls) if user else 0
    calls.append({'args': sys.argv[1:], 'at': time.monotonic()})
    path.write_text(json.dumps(calls))
responses = json.loads((base / 'responses.json').read_text())
reply = responses[min(index, len(responses) - 1)]
if '_legacy' in reply:
    if '-all' in sys.argv:
        print('flag provided but not defined: -all', file=sys.stderr)
        sys.exit(1)
    reply = reply['_legacy'][user]
    if isinstance(reply, list):
        reply = reply[min(user_index, len(reply) - 1)]
if '_sleep' in reply:
    time.sleep(reply['_sleep'])
if '_raw' in reply:
    print(reply['_raw'])
else:
    print(json.dumps(reply.get('_payload', reply)))
if '_stderr' in reply:
    print(reply['_stderr'], file=sys.stderr)
sys.exit(reply.get('_exit', 0))
''')
        self.mock.chmod(0o755)
        self.env = os.environ | {
            'XRAY_CONFIG': str(self.config), 'XRAY_LIMIT_DIR': str(self.limits),
            'XRAY_ACCESS_LOG': str(self.access), 'XRAY_EXP_DB': str(self.base / 'expired.db'),
            'XRAY_AUTOLOCK_DURATION_FILE': str(self.base / 'duration'),
            'XRAY_AUTOLOCK_MODE_FILE': str(self.base / 'mode'), 'XRAY_AUTOLOCK_MODE': 'balanced',
            'XRAY_AUTOLOCK_DISABLED_FILE': str(self.base / 'disabled'),
            'XRAY_IPLOCK_LOG': str(self.base / 'iplock.log'),
            'XRAY_IPLOCK_RUN_LOCK': str(self.base / 'run.lock'),
            'XRAY_IPLOCK_LASTSCAN_FILE': str(self.base / 'lastscan'),
            'XRAY_BINARY': str(self.mock), 'XRAY_DISABLE_ONLINE_API': '0',
            'XRAY_IPLOCK_CONFIRM_INTERVAL_SEC': '0', 'XRAY_SKIP_RESTART': '1',
            'STATUS_NOTIF_LIB': str(self.base / 'no-notifications'),
            'SLOWDNS_ACCOUNT_LOCK_LIB': str(self.base / 'no-slowdns-library'),
            'LIVE_TEST_DIR': str(self.base),
        }

    def payload(self, ips=IPS, last_seen=None) -> dict[str, Any]:
        return {'users': [
            {'email': user, 'ips': [{'ip': ip, 'lastSeen': str(T0 if last_seen is None else last_seen)} for ip in ips]}
            for user, _ in PROTOCOLS.values()
        ]}

    def run_tick(self, now, replies):
        self.responses.write_text(json.dumps(replies))
        self.calls.write_text('[]')
        result = subprocess.run(['bash', str(SCRIPT)], env=self.env | {'XRAY_NOW_EPOCH': str(now)},
                                capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(self.calls.read_text())

    def add_log(self, now):
        with self.access.open('a') as stream:
            for user, _ in PROTOCOLS.values():
                for ip in IPS:
                    for age in (20, 15):
                        stamp = datetime.datetime.fromtimestamp(now - age).strftime('%Y/%m/%d %H:%M:%S')
                        stream.write(f'{stamp} from {ip}:0 accepted tcp:1.1.1.1:443 email: {user}\n')

    def assert_locked(self, expected):
        for proto in PROTOCOLS:
            with self.subTest(protocol=proto):
                path = self.limits / f'iplock-{proto}'
                self.assertEqual(path.exists() and bool(path.read_text().strip()), expected)

    def assert_no_warnings(self):
        for proto in PROTOCOLS:
            self.assertFalse((self.limits / f'warn-{proto}').read_text().strip(), proto)

    def assert_activity_deferred(self, protocols=PROTOCOLS):
        self.assert_locked(False)
        self.assertEqual(self.config.read_text(), self.original)
        history = (self.base / 'iplock.log').read_text()
        for proto in protocols:
            user = PROTOCOLS[proto][0]
            self.assertIn(f'{proto} {user} DEFER (live confirmation: per_ip_activity_unverified)', history)
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip(), proto)
            self.assertNotIn(f'{proto} {user} CONFIRM', history)

    def prepare_warning(self):
        self.env['XRAY_AUTOLOCK_MODE'] = 'strict'
        self.run_tick(T0, [self.payload()])

    def legacy_payload(self, ips=IPS) -> dict[str, dict[str, Any]]:
        return {'_legacy': {
            user: {'name': f'user>>>{user}>>>online', 'ips': {ip: T0 for ip in ips}}
            for user, _ in PROTOCOLS.values()
        }}

    def test_legacy_queries_form_a_bounded_confirmation_round(self):
        self.prepare_warning()
        reply = self.legacy_payload()
        for user in reply['_legacy']:
            reply['_legacy'][user]['_sleep'] = 0.65
        calls = self.run_tick(T0 + 300, [reply])
        self.assert_activity_deferred()
        for email in reply['_legacy']:
            self.assertEqual(sum('-email' in call['args'] and call['args'][-1] == email
                                 for call in calls), 4)
        # One all-capability query then all three users start in the same
        # bounded window, not one user's result waiting on sequential peers.
        first_round = [call['at'] for call in calls[1:4]]
        self.assertLess(max(first_round) - min(first_round), 0.5)

    def test_legacy_partial_failure_preserves_peer_specific_defer_reasons(self):
        self.prepare_warning()
        reply = self.legacy_payload()
        vm_user = PROTOCOLS['vmess'][0]
        vl_user = PROTOCOLS['vless'][0]
        # Scan and first confirmation healthy; final checks become unknown
        # for VMess, authoritative empty for VLESS, and remain live for Trojan.
        reply['_legacy'][vm_user] = [reply['_legacy'][vm_user]] * 2 + [{'_exit': 1, '_raw': 'failed'}]
        reply['_legacy'][vl_user] = [reply['_legacy'][vl_user]] * 2 + [{'name': f'user>>>{vl_user}>>>online'}]
        self.run_tick(T0 + 300, [reply])
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())
        self.assertTrue((self.limits / 'warn-vmess').read_text().strip())
        self.assertFalse((self.limits / 'iplock-vless').read_text().strip())
        self.assertFalse((self.limits / 'warn-vless').read_text().strip())
        self.assert_activity_deferred(('trojan',))

    def test_legacy_all_empty_results_override_recent_logs(self):
        self.add_log(T0)
        self.run_tick(T0, [self.legacy_payload([])])
        self.assert_no_warnings()
        self.assert_locked(False)

    def test_legacy_per_user_timeout_retains_diagnostics_and_defers_healthy_peers(self):
        self.prepare_warning()
        reply = self.legacy_payload()
        vm_user = PROTOCOLS['vmess'][0]
        reply['_legacy'][vm_user] = [reply['_legacy'][vm_user], {'_sleep': 4}]
        self.run_tick(T0 + 300, [reply])
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())
        self.assertTrue((self.limits / 'warn-vmess').read_text().strip())
        self.assertIn('api_timeout', (self.base / 'iplock.log').read_text())
        self.assert_activity_deferred(('vless', 'trojan'))

    def test_legacy_twenty_five_user_limit_is_preserved(self):
        reply = self.legacy_payload()
        for index in range(22):
            user = f'zz_extra{index:02d}'
            with self.config.open('a') as stream:
                stream.write(f'#vms {user} 2030-01-01\n}},{{"id":"uuid-{user}","email":"{user}"\n}},{{\n')
            with (self.limits / 'vmess').open('a') as stream:
                stream.write(f'{user} uuid-{user} 2030-01-01 200 1\n')
            reply['_legacy'][user] = {'name': f'user>>>{user}>>>online', 'ips': {ip: T0 for ip in IPS}}
        calls = self.run_tick(T0, [reply])
        self.assertEqual(sum('-email' in call['args'] for call in calls), 25)
        for proto in PROTOCOLS:
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip())
        # No partial arbitrary 25-user selection when the population is 26.
        with self.config.open('a') as stream:
            stream.write('#vms zz_extra99 2030-01-01\n},{"id":"uuid-extra99","email":"zz_extra99"\n},{\n')
        with (self.limits / 'vmess').open('a') as stream:
            stream.write('zz_extra99 uuid-extra99 2030-01-01 200 1\n')
        calls = self.run_tick(T0 + 300, [reply])
        self.assertEqual(len(calls), 1)
        self.assert_locked(False)
        self.assertIn('DEFER', (self.base / 'iplock.log').read_text())

    def test_authoritative_api_does_not_read_historical_log(self):
        # Trace opens in the real locker, not a replacement of its detector.
        self.add_log(T0)
        trace = self.base / 'log-opened'
        (self.base / 'sitecustomize.py').write_text('''import builtins, os
original_open = builtins.open
def traced_open(file, *args, **kwargs):
    if isinstance(file, str) and file == os.environ['XRAY_ACCESS_LOG']:
        with original_open(os.environ['LIVE_TEST_DIR'] + '/log-opened', 'a') as stream:
            stream.write('read')
    return original_open(file, *args, **kwargs)
builtins.open = traced_open
''')
        self.env['PYTHONPATH'] = str(self.base)
        self.run_tick(T0, [self.payload([])])
        self.assertFalse(trace.exists(), 'authoritative API must bypass historical log parsing')
        self.assert_no_warnings()

    def test_stale_final_snapshot_defers_lock(self):
        self.prepare_warning()
        # Simulate slow processing after the subprocess has returned a valid
        # final snapshot. It must not be timestamped anew at round completion.
        (self.base / 'sitecustomize.py').write_text('''import json, time
original_loads = json.loads
def slow_loads(*args, **kwargs):
    result = original_loads(*args, **kwargs)
    if isinstance(result, dict) and result.get('_slow_parse'):
        time.sleep(3.1)
    return result
json.loads = slow_loads
''')
        self.env['PYTHONPATH'] = str(self.base)
        last_reply = self.payload()
        last_reply['_slow_parse'] = True
        self.run_tick(T0 + 300, [self.payload(), self.payload(), self.payload(), last_reply])
        self.assert_locked(False)
        self.assertIn('stale_api_snapshot', (self.base / 'iplock.log').read_text())
        for proto in PROTOCOLS:
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip())

    def test_api_error_during_confirmation_defers_without_clearing_warning(self):
        self.prepare_warning()
        self.run_tick(T0 + 300, [self.payload(), self.payload(), {'_exit': 1, '_raw': 'error'}])
        self.assert_locked(False)
        for proto in PROTOCOLS:
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip())
        self.assertIn('DEFER', (self.base / 'iplock.log').read_text())

    def test_malformed_confirmation_never_locks(self):
        self.prepare_warning()
        for bad in ({'_raw': 'not json'}, {'users': {}}, {'users': [{'email': 'vm_probe', 'ips': {}}]}, {'error': 'oops'}):
            with self.subTest(reply=bad):
                # Force a full scan without changing the original warning.
                (self.base / 'lastscan').unlink(missing_ok=True)
                self.run_tick(T0 + 300, [self.payload(), bad])
                self.assert_locked(False)

    def test_timeout_confirmation_never_locks(self):
        self.prepare_warning()
        self.run_tick(T0 + 300, [self.payload(), {'_sleep': 4}])
        self.assert_locked(False)
        self.assertIn('api_timeout', (self.base / 'iplock.log').read_text())

    def test_rotating_excess_ips_are_not_union_counted(self):
        self.prepare_warning()
        self.run_tick(T0 + 300, [self.payload(), self.payload(),
                                self.payload([IPS[0], '192.0.2.30']),
                                self.payload([IPS[0], '192.0.2.40'])])
        self.assert_locked(False)
        self.assertIn('live_identities_changed', (self.base / 'iplock.log').read_text())

    def write_handover_trace(self, first_second):
        # Redacted access-log timing: A, one shared second, eight seconds of B, then A.
        with self.access.open('w') as stream:
            for offset in range(20):
                if offset == 5:
                    peers = IPS
                elif 6 <= offset < 14:
                    peers = IPS[1:]
                else:
                    peers = IPS[:1]
                stamp = datetime.datetime.fromtimestamp(first_second + offset).strftime('%Y/%m/%d %H:%M:%S')
                for user, _ in PROTOCOLS.values():
                    for ip in peers:
                        stream.write(f'{stamp}.123456 from {ip}:0 accepted tcp:192.0.2.99:443 email: {user}\n')

    def test_balanced_handover_veto_expiry_still_requires_activity_proof(self):
        payload = self.payload()
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off, [payload])
        with self.access.open('w') as stream:
            for offset, ip in ((280, IPS[0]), (281, IPS[0]), (282, IPS[0]),
                               (283, IPS[1]), (284, IPS[1]), (285, IPS[1])):
                stamp = datetime.datetime.fromtimestamp(T0 + offset).strftime('%Y/%m/%d %H:%M:%S')
                for user, _ in PROTOCOLS.values():
                    stream.write(f'{stamp} from {ip}:0 accepted tcp:192.0.2.99:443 email: {user}\n')

        self.run_tick(T0 + 300, [payload])
        self.assert_locked(False)
        history = (self.base / 'iplock.log').read_text()
        for proto, (user, _) in PROTOCOLS.items():
            self.assertIn(f'{proto} {user} DEFER (live confirmation: ipv4_handover_pattern)', history)

        self.add_log(T0 + 600)
        self.run_tick(T0 + 600, [payload])
        self.assert_activity_deferred()

    def test_balanced_cross_network_handover_defers_lock(self):
        payload = self.payload()
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off, [payload])
        self.write_handover_trace(T0 + 280)
        self.run_tick(T0 + 300, [payload])
        self.assert_locked(False)
        self.assertEqual(self.config.read_text(), self.original)
        history = (self.base / 'iplock.log').read_text()
        for proto, (user, _) in PROTOCOLS.items():
            self.assertIn(f'{proto} {user} DEFER (live confirmation: ipv4_handover_pattern)', history)
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip(), proto)

    def test_balanced_defers_rapid_ipv4_handover_despite_stable_online_map(self):
        # Stable membership models overlapping old/new links; it was not captured live.
        payload = self.payload(IPS + ['2001:db8:1::1'])
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off, [payload])
        self.write_handover_trace(T0 + 280)
        self.run_tick(T0 + 300, [payload])
        self.assert_locked(False)
        self.assertEqual(self.config.read_text(), self.original)
        history = (self.base / 'iplock.log').read_text()
        for proto, (user, _) in PROTOCOLS.items():
            self.assertIn(f'{proto} {user} DEFER (live confirmation: ipv4_handover_pattern)', history)
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip(), proto)

        # The handover veto expires, but membership still cannot prove activity.
        self.add_log(T0 + 600)
        self.run_tick(T0 + 600, [payload])
        self.assert_activity_deferred()

    def test_balanced_overlap_during_confirmation_defers_for_missing_activity(self):
        self.env['XRAY_IPLOCK_CONFIRM_INTERVAL_SEC'] = '1'
        self.run_tick(T0, [self.payload()])
        self.write_handover_trace(T0 + 280)
        self.add_log(T0 + 321)  # The first shared second starts after the scan.
        self.run_tick(T0 + 300, [self.payload()])
        self.assert_activity_deferred()

    def test_balanced_third_observed_ipv4_still_requires_activity_proof(self):
        self.run_tick(T0, [self.payload()])
        self.write_handover_trace(T0 + 280)
        stamp = datetime.datetime.fromtimestamp(T0 + 298).strftime('%Y/%m/%d %H:%M:%S')
        with self.access.open('a') as stream:
            for user, _ in PROTOCOLS.values():
                stream.write(f'{stamp} from 192.0.2.10:0 accepted tcp:192.0.2.99:443 email: {user}\n')
        self.run_tick(T0 + 300, [self.payload()])
        self.assert_activity_deferred()

    def test_balanced_independent_ipv6_overage_still_requires_activity_proof(self):
        payload = self.payload(IPS + ['2001:db8:1::1', '2001:db8:2::1'])
        self.run_tick(T0, [payload])
        self.write_handover_trace(T0 + 280)
        self.run_tick(T0 + 300, [payload])
        self.assert_activity_deferred()

    def test_strict_bypasses_handover_veto_but_requires_activity_proof(self):
        self.prepare_warning()
        self.write_handover_trace(T0 + 280)
        self.run_tick(T0 + 300, [self.payload()])
        self.assert_activity_deferred()

    def test_balanced_persistent_online_overage_defers_without_activity_proof(self):
        for off in (0, 60, 120, 180, 240, 300):
            self.run_tick(T0 + off, [self.payload(last_seen=T0 - 3600)])
        self.assert_activity_deferred()

    def test_same_subnet_online_peers_with_old_link_times_still_defer(self):
        payload = self.payload(['198.51.100.10', '198.51.100.20'])
        for user in payload['users']:
            user['ips'][0]['lastSeen'] = T0 - 3600
            user['ips'][1]['lastSeen'] = T0 - 1800
        for off in (0, 60, 120, 180, 240, 300):
            self.run_tick(T0 + off, [payload])
        self.assert_activity_deferred()

    def test_successful_empty_at_final_snapshot_cancels_without_log_fallback(self):
        self.prepare_warning()
        self.add_log(T0 + 300)
        self.run_tick(T0 + 300, [self.payload(), self.payload(), self.payload(), {'users': []}])
        self.assert_locked(False)
        self.assert_no_warnings()

    def test_empty_protobuf_response_overrides_recent_log(self):
        self.add_log(T0)
        self.run_tick(T0, [{}])
        self.assert_no_warnings()
        self.assert_locked(False)

    def test_only_violating_protocol_account_is_warned_and_deferred(self):
        payload = self.payload()
        payload['users'][1]['ips'] = payload['users'][1]['ips'][:1]
        payload['users'][2]['ips'] = payload['users'][2]['ips'][:1]
        self.env['XRAY_AUTOLOCK_MODE'] = 'strict'
        self.run_tick(T0, [payload])
        self.run_tick(T0 + 300, [payload])
        self.assert_activity_deferred(('vmess',))
        for proto in ('vless', 'trojan'):
            self.assertFalse((self.limits / f'iplock-{proto}').read_text().strip())
            self.assertIn(PROTOCOLS[proto][0], self.config.read_text())
            self.assertFalse((self.limits / f'warn-{proto}').read_text().strip())
            self.assertNotIn(f'{proto} {PROTOCOLS[proto][0]} DEFER', (self.base / 'iplock.log').read_text())

    def test_confirmation_interval_is_observed(self):
        self.prepare_warning()
        self.env['XRAY_IPLOCK_CONFIRM_INTERVAL_SEC'] = '1'
        calls = self.run_tick(T0 + 300, [self.payload()])
        self.assert_activity_deferred()
        for index in (2, 3):
            self.assertGreaterEqual(calls[index]['at'] - calls[index - 1]['at'], 0.95)

    def test_api_failure_is_visible_before_any_warning(self):
        self.run_tick(T0, [{'_raw': 'connection refused', '_exit': 1}])
        self.assertIn('DEFER', (self.base / 'iplock.log').read_text())
        self.assert_locked(False)

    def test_activity_defer_follows_three_fresh_batched_snapshots(self):
        self.env['XRAY_AUTOLOCK_MODE'] = 'strict'
        self.run_tick(T0, [self.payload()])
        calls = self.run_tick(T0 + 300, [self.payload()])
        self.assert_activity_deferred()
        self.assertEqual(len(calls), 4, 'one scan + three fresh confirmations, batched across users')
        self.assertNotIn('CONFIRM', (self.base / 'iplock.log').read_text())

    def test_drop_during_last_confirmation_cancels_lock(self):
        self.env['XRAY_AUTOLOCK_MODE'] = 'strict'
        self.run_tick(T0, [self.payload()])
        self.run_tick(T0 + 300, [self.payload(), self.payload(), self.payload(), self.payload(IPS[:1])])
        self.assert_locked(False)
        self.assert_no_warnings()
        self.assertEqual(self.config.read_text(), self.original)

    def test_historical_ip_absent_from_current_snapshot_cannot_lock(self):
        for off in (0, 60, 120, 180, 240):
            self.run_tick(T0 + off, [self.payload()])
        self.run_tick(T0 + 300, [self.payload(IPS[:1])])
        self.assert_locked(False)
        self.assert_no_warnings()

    def test_unknown_api_never_authorizes_log_only_lock(self):
        self.env['XRAY_AUTOLOCK_MODE'] = 'strict'
        for now in (T0, T0 + 300):
            self.add_log(now)
            self.run_tick(now, [{'_raw': 'unavailable', '_exit': 1}])
        self.assert_locked(False)
        self.assertEqual(self.config.read_text(), self.original)
        self.assertIn('DEFER', (self.base / 'iplock.log').read_text())

    def test_online_membership_without_activity_proof_defers_in_both_modes(self):
        for mode in ('balanced', 'strict'):
            with self.subTest(mode=mode):
                self.env['XRAY_AUTOLOCK_MODE'] = mode
                self.run_tick(T0, [self.payload()])
                self.run_tick(T0 + 300, [self.payload()])
                self.assert_locked(False)
                self.assertEqual(self.config.read_text(), self.original)
                history = (self.base / 'iplock.log').read_text()
                for proto, (user, _) in PROTOCOLS.items():
                    self.assertIn(f'{proto} {user} DEFER (live confirmation: per_ip_activity_unverified)', history)
                    self.assertTrue((self.limits / f'warn-{proto}').read_text().strip())
                    self.assertNotIn(f'{proto} {user} CONFIRM', history)
                for path in self.limits.iterdir():
                    if path.name.startswith(('warn-', 'warn-samples-')):
                        path.unlink()
                (self.base / 'lastscan').unlink(missing_ok=True)
                (self.base / 'iplock.log').unlink(missing_ok=True)

    def test_sparse_and_idle_gap_handover_defer_until_online_overage_clears(self):
        # Safe local stubs catch attempted mutations instead of touching services.
        mock_bin = self.base / 'side-effect-bin'
        mock_bin.mkdir()
        for command in ('systemctl', 'service', 'iptables', 'ip6tables',
                        'iptables-restore', 'ip6tables-restore', 'nft', 'firewall-cmd',
                        'ufw', 'fail2ban-client'):
            stub = mock_bin / command
            stub.write_text('#!/bin/sh\nprintf "%s %s\\n" "$0" "$*" >> "$LIVE_TEST_DIR/side-effects"\n')
            stub.chmod(0o755)
        notification_lib = self.base / 'notifications.sh'
        notification_lib.write_text(
            'send_account_status_notif() { printf "notify %s\\n" "$*" >> "$LIVE_TEST_DIR/side-effects"; }\n')
        self.env.update({
            'PATH': str(mock_bin) + os.pathsep + os.environ.get('PATH', ''),
            'STATUS_NOTIF_LIB': str(notification_lib), 'XRAY_SKIP_RESTART': '0',
        })
        scenarios = {
            'sparse': ((280, IPS[0]), (285, IPS[1])),
            'idle_gap': ((271, IPS[0]), (272, IPS[0]), (273, IPS[0]),
                         (291, IPS[1]), (292, IPS[1]), (293, IPS[1])),
        }
        for mode in ('balanced', 'strict'):
            for scenario, events in scenarios.items():
                for cleared_ips in (IPS[:1], []):
                    with self.subTest(mode=mode, scenario=scenario, cleared_ips=cleared_ips):
                        self.env['XRAY_AUTOLOCK_MODE'] = mode
                        for path in self.limits.iterdir():
                            if path.name.startswith(('warn-', 'warn-samples-')):
                                path.unlink()
                        (self.base / 'lastscan').unlink(missing_ok=True)
                        (self.base / 'iplock.log').unlink(missing_ok=True)
                        self.access.write_text('')
                        self.run_tick(T0, [self.payload()])
                        with self.access.open('a') as stream:
                            for offset, ip in events:
                                stamp = datetime.datetime.fromtimestamp(T0 + offset).strftime('%Y/%m/%d %H:%M:%S')
                                for user, _ in PROTOCOLS.values():
                                    stream.write(f'{stamp} from {ip}:0 accepted tcp:192.0.2.99:443 email: {user}\n')
                        for offset in (300, 600, 900):
                            self.run_tick(T0 + offset, [self.payload()])
                            self.assert_activity_deferred()
                            history = (self.base / 'iplock.log').read_text()
                            for proto, (user, _) in PROTOCOLS.items():
                                self.assertEqual(history.count(
                                    f'{proto} {user} DEFER (live confirmation: per_ip_activity_unverified)'), offset // 300)
                                samples = json.loads((self.limits / f'warn-samples-{proto}.json').read_text())
                                self.assertIn(user, samples)
                        self.run_tick(T0 + 1200, [self.payload(cleared_ips)])
                        self.assert_no_warnings()
                        self.assert_locked(False)
                        self.assertEqual(self.config.read_text(), self.original)
                        for proto in PROTOCOLS:
                            samples_path = self.limits / f'warn-samples-{proto}.json'
                            self.assertFalse(samples_path.exists(), proto)
                        self.assertFalse((self.base / 'side-effects').exists(),
                                         'defer must not restart, change firewall, or notify')

    def test_preexisting_lock_duration_and_expiry_auto_restore(self):
        # Existing locks remain enforceable; do not create one from OnlineMap.
        removed_config = '\n'.join(('#vmess', '#vmessgrpc', '#vless', '#vlessgrpc',
                                     '#trojanws', '#trojangrpc', '# unrelated routes')) + '\n'
        for minutes in (5, 10, 15):
            with self.subTest(minutes=minutes):
                unlock_at = T0 + minutes * 60
                (self.base / 'duration').write_text(str(minutes))
                (self.base / 'lastscan').unlink(missing_ok=True)
                self.config.write_text(removed_config)
                for proto, (user, _) in PROTOCOLS.items():
                    (self.limits / f'iplock-{proto}').write_text(
                        f'{user} uuid-{proto} 2030-01-01 {unlock_at}\n')
                    (self.limits / f'warn-{proto}').write_text(f'{user} {T0}\n')

                self.run_tick(T0, [self.payload([])])
                self.assert_locked(True)
                self.assertEqual(self.config.read_text(), removed_config)
                self.run_tick(unlock_at - 1, [self.payload([])])
                self.assert_locked(True)
                self.assertEqual(self.config.read_text(), removed_config)
                for proto in PROTOCOLS:
                    self.assertEqual((self.limits / f'iplock-{proto}').read_text().split()[-1], str(unlock_at))

                self.run_tick(unlock_at, [self.payload([])])
                self.assert_locked(False)
                self.assert_no_warnings()
                restored = self.config.read_text()
                history = (self.base / 'iplock.log').read_text()
                for proto, (user, marker) in PROTOCOLS.items():
                    self.assertIn(f'{marker} {user} 2030-01-01', restored)
                    self.assertEqual(restored.count(f'"email": "{user}"'), 2)
                    self.assertIn(f'uuid-{proto}', restored)
                    self.assertIn(f'{proto} {user} unlocked (ip-autolock expired)', history)
                self.assertIn('# unrelated routes', restored)

    def test_long_lived_online_membership_is_not_expired_by_last_seen(self):
        self.run_tick(T0, [self.payload(last_seen=T0 - 3600)])
        for proto in PROTOCOLS:
            self.assertTrue((self.limits / f'warn-{proto}').read_text().strip(), proto)

    def test_successful_empty_api_overrides_recent_log(self):
        self.add_log(T0)
        self.run_tick(T0, [{'users': []}])
        self.assert_no_warnings()
        self.assert_locked(False)
        self.assertEqual(self.config.read_text(), self.original)


if __name__ == '__main__':
    unittest.main(verbosity=2)
