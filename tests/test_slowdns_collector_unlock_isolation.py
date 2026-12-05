import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
MODULE_PATH = ROOT / "slowdns-session-lock.py"


class CollectorUnlockIsolationTests(unittest.TestCase):
    def test_blocked_package_unlock_does_not_prevent_collecting_other_packages(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            helper = base / "helper.py"
            helper.write_text("# trusted fixture\n")
            evidence = base / "evidence.py"
            evidence.write_text("# trusted fixture\n")
            state = base / "state" / "evidence.json"
            cron = base / "cron-enabled"
            cron.write_text("enabled\n")
            spec = importlib.util.spec_from_file_location("slowdns_collector_test", MODULE_PATH)
            assert spec is not None and spec.loader is not None
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)

            packages = {"alice": {"limit": 1}, "bob": {"limit": 1}}
            snapshot = {"now": 1000, "boot_id": "test-boot", "healthy": True,
                        "packages": packages, "sessions": []}

            def run(command, **kwargs):
                if "unlock-due" in command:
                    raise subprocess.CalledProcessError(
                        1, command, output=json.dumps({"unlocked": [], "blocked": ["alice"]}))
                if command[-1] == "list":
                    return subprocess.CompletedProcess(command, 0, json.dumps(packages), "")
                if "--state" in command:
                    return subprocess.CompletedProcess(command, 0, json.dumps({"locks": [], "users": {}, "healthy": True}), "")
                raise AssertionError(command)

            with mock.patch.dict(os.environ, {
                "SLOWDNS_ACCOUNT_LOCK_BIN": str(helper),
                "SLOWDNS_EVIDENCE_BIN": str(evidence),
                "SLOWDNS_SESSION_STATE": str(state),
                "SLOWDNS_AUTOKILL_CRON": str(cron),
            }), mock.patch.object(module, "run", side_effect=run), \
                    mock.patch.object(module, "safe_collect", return_value=(snapshot, {})) as collect_mock, \
                    mock.patch.object(module, "read_limits", return_value={}), \
                    mock.patch.object(sys, "argv", [str(MODULE_PATH)]), \
                    contextlib.redirect_stdout(io.StringIO()) as output:
                result = module.main()

            self.assertEqual(result, 0)
            collect_mock.assert_called_once_with(packages)
            payload = json.loads(output.getvalue())
            self.assertEqual(payload["unlock_status"], {"unlocked": [], "blocked": ["alice"]})
            self.assertTrue(payload["healthy"])


if __name__ == "__main__":
    unittest.main()
