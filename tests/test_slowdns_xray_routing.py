#!/usr/bin/env python3
# Python 3 stdlib unittest on Linux; run: python3 tests/test_slowdns_xray_routing.py
import importlib.util
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('existing_live_test', ROOT / 'tests/xray_iplock_live_confirmation.py')
assert spec is not None and spec.loader is not None
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


class SlowDNSXrayRoutingTests(fixture.LiveConfirmationTests):
    # Run only new routing behaviors here; the original suite is run separately.
    def setUp(self):
        super().setUp()
        library = self.base / 'package.sh'
        library.write_text('''slowdns_is_package() { [ "${SLOWDNS_XRAY_LOCK_FD:-}" = 9 ] && [ "$1" = vm_probe ]; }
slowdns_is_locked() { [ "${SLOWDNS_XRAY_LOCK_FD:-}" = 9 ] && [ "$1" = vm_probe ] && [ "${PACKAGE_ALREADY_LOCKED:-0}" = 1 ]; }
slowdns_lock_package() { printf 'lock %s %s %s\\n' "$1" "$2" "$3" >> "$LIVE_TEST_DIR/package-actions"; }
slowdns_unlock_due() { printf 'unlock %s\\n' "$1" >> "$LIVE_TEST_DIR/package-actions"; }
''')
        self.env['SLOWDNS_ACCOUNT_LOCK_LIB'] = str(library)

    def test_registered_package_routes_before_independent_protocol_mutation(self):
        self.prepare_warning()
        self.run_tick(fixture.T0 + 300, [self.payload()])
        actions = (self.base / 'package-actions').read_text()
        self.assertIn(f'lock vm_probe {fixture.T0 + 600} multi_ip', actions)
        self.assertIn('"email":"vm_probe"', self.config.read_text())
        self.assertFalse((self.limits / 'iplock-vmess').read_text().strip())
        self.assertTrue((self.limits / 'iplock-vless').read_text().strip())
        self.assertTrue((self.limits / 'iplock-trojan').read_text().strip())

    def test_package_owned_protocol_lock_skips_legacy_auto_restore(self):
        self.env['PACKAGE_ALREADY_LOCKED'] = '1'
        (self.limits / 'iplock-vmess').write_text('vm_probe uuid-vmess 2030-01-01 100\n')
        self.run_tick(fixture.T0, [self.payload([])])
        self.assertEqual(self.config.read_text(), self.original)
        self.assertIn('vm_probe uuid-vmess', (self.limits / 'iplock-vmess').read_text())
        self.assertIn(f'unlock {fixture.T0}', (self.base / 'package-actions').read_text())


if __name__ == '__main__':
    suite = unittest.TestSuite(SlowDNSXrayRoutingTests(name) for name in (
        'test_registered_package_routes_before_independent_protocol_mutation',
        'test_package_owned_protocol_lock_skips_legacy_auto_restore'))
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    raise SystemExit(not result.wasSuccessful())
