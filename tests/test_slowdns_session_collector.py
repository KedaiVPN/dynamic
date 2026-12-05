#!/usr/bin/env python3
# Python 3 stdlib unittest; run: python3 tests/test_slowdns_session_collector.py
import importlib.util
import pathlib
import unittest
from unittest import mock
import subprocess
import tempfile
import os
import json
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]


class CollectorTests(unittest.TestCase):
    def collector(self):
        path = ROOT / 'slowdns-session-lock.py'
        self.assertTrue(path.exists(), 'SlowDNS session collector is not implemented')
        spec = importlib.util.spec_from_file_location('slowdns_collector', path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod

    def test_filtered_ss_without_state_column_and_milliseconds(self):
        mod = self.collector()
        rows = mod.parse_sockets('0 0 127.0.0.1:22 127.0.0.1:44001 users:(("sshd",pid=1234,fd=4)) uid:1001 ino:4321 sk:ab\n\t bytes_received:98765 lastrcv:92639 lastsnd:1\n')
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]['local'], '127.0.0.1:22')
        self.assertEqual(rows[0]['peer'], '127.0.0.1:44001')
        self.assertEqual(rows[0]['idle_ms'], 92639)
        self.assertEqual(rows[0]['rx_bytes'], 98765)
        self.assertEqual(rows[0]['pids'], [1234])
        self.assertEqual(rows[0]['inode'], '4321')

    def test_unfiltered_ss_and_missing_rx_are_distinct(self):
        rows = self.collector().parse_sockets('ESTAB 0 0 [::1]:22 [::1]:44001 users:(("sshd",pid=1234,fd=4)) ino:88\n\t lastrcv:25\n')
        self.assertIsNone(rows[0]['rx_bytes'])
        self.assertEqual(rows[0]['peer'], '[::1]:44001')

    def test_header_and_non_established_socket_do_not_become_sessions(self):
        rows = self.collector().parse_sockets('Recv-Q Send-Q Local Address:Port Peer Address:Port Process\nLISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=3))\n')
        self.assertEqual(rows, [])

    def test_disabled_detection_still_services_owned_unlocks(self):
        with tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR')) as tmp:
            base = pathlib.Path(tmp)
            helper = base / 'helper.py'
            helper.write_text('import pathlib,sys\npathlib.Path(__file__).with_name("called").write_text(" ".join(sys.argv[1:]))\nprint("{}")\n')
            evidence = base / 'evidence.py'
            evidence.write_text('raise RuntimeError("detector must remain disabled")\n')
            env = dict(os.environ, SLOWDNS_ACCOUNT_LOCK_BIN=str(helper), SLOWDNS_EVIDENCE_BIN=str(evidence),
                       SLOWDNS_AUTOKILL_CRON=str(base / 'missing-cron'))
            result = subprocess.run([sys.executable, str(ROOT / 'slowdns-session-lock.py')],
                                    env=env, text=True, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((base / 'called').exists(), 'Own pending unlocks were skipped with detection OFF')
            self.assertTrue((base / 'called').read_text().startswith('unlock-due '))
            self.assertEqual(json.loads(result.stdout)['status'], 'disabled')

    def test_unknown_collection_persists_a_continuity_break(self):
        module = self.collector()
        with mock.patch.object(module, 'collect', side_effect=subprocess.TimeoutExpired('ss', 10)):
            snapshot, identities = module.safe_collect({'alice': {'limit': 1}})
        self.assertFalse(snapshot['healthy'])
        self.assertEqual(snapshot['sessions'], [])
        self.assertEqual(snapshot['packages'], {'alice': {'limit': 1}})
        self.assertEqual(identities, {})

    def test_invalid_socket_line_marks_snapshot_unreliable(self):
        with self.assertRaises(ValueError):
            self.collector().parse_sockets('this is truncated socket output\n')


if __name__ == '__main__':
    unittest.main()
