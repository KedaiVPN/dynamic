#!/usr/bin/env python3
import importlib.machinery
import importlib.util
import os
import pathlib
import stat
import tempfile
import unittest


SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "ws-stunnel"
loader = importlib.machinery.SourceFileLoader("ws_stunnel", str(SCRIPT))
SPEC = importlib.util.spec_from_loader("ws_stunnel", loader)
WS_STUNNEL = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(WS_STUNNEL)


class ActiveMappingTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        WS_STUNNEL.ACTIVE_MAPPING_DIR = os.path.join(self.temp_dir.name, "active")

    def tearDown(self):
        self.temp_dir.cleanup()

    def test_normalizes_ipv4_mapped_and_rejects_invalid_address(self):
        self.assertEqual(WS_STUNNEL.normalize_client_ip("::ffff:198.51.100.8"), "198.51.100.8")
        self.assertEqual(WS_STUNNEL.normalize_client_ip("not-an-ip"), "")

    def test_live_mapping_is_atomic_private_and_removed_on_disconnect(self):
        path, token = WS_STUNNEL.write_active_mapping(109, 45123, "2001:db8::1")
        self.assertIsNotNone(path)
        self.assertRegex(token, r"^[a-f0-9]{32}$")
        self.assertEqual(pathlib.Path(path).name, "109-45123-" + token)
        self.assertEqual(pathlib.Path(path).read_text().strip(), token + "|2001:db8::1")
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(WS_STUNNEL.ACTIVE_MAPPING_DIR).st_mode), 0o700)
        WS_STUNNEL.remove_active_mapping(path)
        self.assertFalse(os.path.exists(path))

    def test_invalid_address_never_creates_a_mapping(self):
        self.assertEqual(WS_STUNNEL.write_active_mapping(109, 45123, "127.0.0.1:1234"), (None, None))
        self.assertFalse(os.path.exists(WS_STUNNEL.ACTIVE_MAPPING_DIR))

    def test_mapping_reset_removes_only_owned_mapping_files(self):
        path, _ = WS_STUNNEL.write_active_mapping(109, 45123, "198.51.100.8")
        unrelated = pathlib.Path(WS_STUNNEL.ACTIVE_MAPPING_DIR) / "keep-me"
        unrelated.write_text("unrelated")
        WS_STUNNEL.reset_active_mappings()
        self.assertFalse(os.path.exists(path))
        self.assertTrue(unrelated.exists())


if __name__ == "__main__":
    unittest.main()
