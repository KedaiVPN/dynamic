import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

MODULE_PATH = Path(__file__).resolve().parents[1] / "slowdns-session-evidence.py"
spec = importlib.util.spec_from_file_location("slowdns_session_evidence", MODULE_PATH)
assert spec is not None and spec.loader is not None
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def session(session_id="pid=10/start=20/inode=30", rx=10_000, age=100, user="alice", idle_ms=None):
    return {"user": user, "id": session_id, "rx_bytes": rx, "age_sec": age, "idle_ms": idle_ms}


def snapshot(now, sessions, *, healthy=True, boot="boot-a", packages=None):
    return {
        "now": now,
        "boot_id": boot,
        "healthy": healthy,
        "packages": packages if packages is not None else {"alice": {"limit": 1}},
        "sessions": sessions,
    }


def advance(state, now, ids_and_rx, *, config=None, **kwargs):
    data = snapshot(now, [session(sid, rx, age, user) for sid, rx, age, user in ids_and_rx], **kwargs)
    return module.process_snapshot(data, state, config)


class SessionEvidenceTests(unittest.TestCase):
    def test_first_snapshot_is_baseline_not_enforcement(self):
        result, state = module.process_snapshot(snapshot(1_000, [session()]), None)

        self.assertEqual(set(result), {"healthy", "users", "locks"})
        self.assertTrue(result["healthy"])
        self.assertEqual(result["locks"], [])
        self.assertEqual(result["users"]["alice"], {
            "status": "baseline", "count": 0, "limit": 1, "rounds": 0, "sessions": []
        })
        self.assertIn("anchor_sessions", state)

    def test_three_fresh_rounds_recommend_only_same_active_session_ids(self):
        state = None
        snapshots = [
            (0, [("A", 10_000, 100, "alice"), ("B", 20_000, 100, "alice")]),
            (30, [("A", 11_100, 130, "alice"), ("B", 21_100, 130, "alice")]),
            (60, [("A", 12_200, 160, "alice"), ("B", 22_200, 160, "alice")]),
            (90, [("A", 13_300, 190, "alice"), ("B", 23_300, 190, "alice")]),
        ]
        for now, rows in snapshots:
            result, state = advance(state, now, rows)
        self.assertEqual(result["users"]["alice"], {
            "status": "lock_recommended", "count": 2, "limit": 1, "rounds": 3, "sessions": ["A", "B"]
        })
        self.assertEqual(result["locks"], ["alice"])

    def test_session_churn_does_not_union_different_sessions(self):
        state = None
        rows = [
            (0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")]),
            (30, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")]),
            (60, [("B", 2200, 160, "alice"), ("C", 1100, 80, "alice")]),
            (90, [("C", 2200, 110, "alice"), ("D", 1100, 80, "alice")]),
            (120, [("D", 2200, 110, "alice"), ("E", 1100, 80, "alice")]),
        ]
        for now, entries in rows:
            result, state = advance(state, now, entries)
        self.assertEqual(result["locks"], [])
        self.assertLess(result["users"]["alice"]["rounds"], 3)

    def test_reconnect_idle_old_plus_new_never_counts_union(self):
        state = None
        result, state = advance(state, 0, [("old", 1000, 100, "alice")])
        result, state = advance(state, 30, [("old", 2100, 130, "alice")])
        result, state = advance(state, 60, [("old", 2100, 160, "alice"), ("new", 5000, 10, "alice")])
        result, state = advance(state, 90, [("new", 6100, 40, "alice")])
        result, state = advance(state, 120, [("new", 7200, 70, "alice")])
        self.assertEqual(result["locks"], [])
        self.assertLessEqual(result["users"]["alice"]["count"], 1)

    def test_requires_warm_session_and_minimum_receive_growth(self):
        state = None
        result, state = advance(state, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        result, state = advance(state, 30, [("A", 1023, 130, "alice"), ("B", 1024, 74, "alice")])
        self.assertEqual(result["users"]["alice"]["count"], 0)
        result, state = advance(state, 60, [("A", 2046, 160, "alice"), ("B", 1024, 104, "alice")])
        self.assertEqual(result["users"]["alice"]["count"], 0)
        result, state = advance(state, 90, [("A", 3069, 190, "alice"), ("B", 2048, 134, "alice")])
        self.assertEqual(result["users"]["alice"]["count"], 1)

    def test_session_must_be_warm_at_both_ends_of_activity_interval(self):
        state = None
        _, state = advance(state, 0, [("A", 0, 74, "alice"), ("B", 0, 100, "alice")])
        result, state = advance(state, 30, [("A", 1100, 104, "alice"), ("B", 1100, 130, "alice")])
        self.assertEqual(result["users"]["alice"]["count"], 1)
        result, _ = advance(state, 60, [("A", 2200, 134, "alice"), ("B", 2200, 160, "alice")])
        self.assertEqual(result["users"]["alice"]["count"], 2)

    def test_lock_recommendation_persists_while_same_over_limit_sessions_continue(self):
        state = None
        for now in (0, 30, 60, 90, 120):
            result, state = advance(state, now, [("A", now * 40, 100 + now, "alice"),
                                                ("B", now * 40, 100 + now, "alice")])
        self.assertEqual(result["users"]["alice"]["status"], "lock_recommended")
        self.assertEqual(result["users"]["alice"]["rounds"], 3)
        self.assertEqual(result["locks"], ["alice"])

    def test_send_only_or_unchanged_receive_counter_is_not_activity(self):
        state = None
        _, state = advance(state, 0, [("A", 1000, 100, "alice"), ("B", 1000, 100, "alice")])
        result, state = advance(state, 30, [("A", 1000, 130, "alice"), ("B", 1000, 130, "alice")])
        self.assertEqual(result["users"]["alice"]["count"], 0)
        self.assertEqual(result["locks"], [])

    def test_idle_ms_is_informational_not_a_zombie_or_activity_signal(self):
        state = None
        _, state = advance(state, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        data = snapshot(30, [session("A", 1100, 130, idle_ms=500_000), session("B", 1100, 130, idle_ms=500_000)])
        result, _ = module.process_snapshot(data, state)
        self.assertEqual(result["users"]["alice"]["count"], 2)

    def test_unhealthy_collection_defers_and_clears_evidence(self):
        state = None
        _, state = advance(state, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        _, state = advance(state, 30, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")])
        result, new_state = advance(state, 60, [], healthy=False)
        self.assertFalse(result["healthy"])
        self.assertEqual(result["locks"], [])
        self.assertEqual(result["users"]["alice"]["status"], "deferred")
        self.assertEqual(result["users"]["alice"]["count"], 0)
        result, _ = advance(new_state, 90, [("A", 2200, 160, "alice"), ("B", 2200, 160, "alice")])
        self.assertEqual(result["users"]["alice"]["status"], "baseline")

    def test_boot_change_clock_regression_and_long_gap_rebaseline(self):
        for reset_case in ("boot", "clock", "gap"):
            with self.subTest(reset_case=reset_case):
                _, state = advance(None, 100, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
                _, state = advance(state, 130, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")])
                if reset_case == "boot":
                    now, boot = 160, "boot-b"
                elif reset_case == "clock":
                    now, boot = 90, "boot-a"
                else:
                    now, boot = 230, "boot-a"
                result, _ = advance(state, now, [("A", 2200, 160, "alice"), ("B", 2200, 160, "alice")], boot=boot)
                self.assertEqual(result["users"]["alice"]["status"], "baseline")
                self.assertEqual(result["users"]["alice"]["rounds"], 0)

    def test_short_interval_does_not_advance_rounds(self):
        _, state = advance(None, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        result, state = advance(state, 30, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")])
        self.assertEqual(result["users"]["alice"]["rounds"], 1)
        result, state = advance(state, 45, [("A", 2200, 145, "alice"), ("B", 2200, 145, "alice")])
        self.assertEqual(result["users"]["alice"]["rounds"], 1)
        result, _ = advance(state, 60, [("A", 3300, 160, "alice"), ("B", 3300, 160, "alice")])
        self.assertEqual(result["users"]["alice"]["rounds"], 2)

    def test_idle_milliseconds_must_be_integer_and_timestamps_nonnegative(self):
        bad_idle = snapshot(0, [session("A")])
        bad_idle["sessions"][0]["idle_ms"] = 1.5
        with self.assertRaises(ValueError):
            module.process_snapshot(bad_idle, None)
        with self.assertRaises(ValueError):
            module.process_snapshot(snapshot(-1, []), None)

    def test_session_age_regression_rebaselines_user_evidence(self):
        _, state = advance(None, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        _, state = advance(state, 30, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")])
        result, _ = advance(state, 60, [("A", 2200, 160, "alice"), ("B", 2200, 110, "alice")])
        self.assertEqual(result["users"]["alice"]["status"], "baseline")
        self.assertEqual(result["users"]["alice"]["rounds"], 0)

    def test_counter_regression_resets_user_evidence(self):
        _, state = advance(None, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        _, state = advance(state, 30, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")])
        result, _ = advance(state, 60, [("A", 2200, 160, "alice"), ("B", 500, 160, "alice")])
        self.assertEqual(result["users"]["alice"]["status"], "baseline")
        self.assertEqual(result["users"]["alice"]["rounds"], 0)

    def test_unregistered_users_are_ignored_and_empty_registered_user_resets(self):
        _, state = advance(None, 0, [("A", 0, 100, "alice"), ("B", 0, 100, "alice")])
        _, state = advance(state, 30, [("A", 1100, 130, "alice"), ("B", 1100, 130, "alice")])
        data = snapshot(60, [session("X", 100_000, 1000, "mallory")], packages={"alice": {"limit": 1}, "bob": {"limit": 2}})
        result, _ = module.process_snapshot(data, state)
        self.assertEqual(set(result["users"]), {"alice", "bob"})
        self.assertEqual(result["users"]["alice"]["count"], 0)
        self.assertEqual(result["users"]["alice"]["rounds"], 0)
        self.assertEqual(result["users"]["bob"]["status"], "under_limit")

    def test_environment_cannot_shorten_required_thirty_second_round_spacing(self):
        cfg = {"sample_interval": 5.0, "min_rx_bytes": 1024, "min_session_age": 75.0,
               "max_gap": 90.0, "rounds_required": 3}
        state = None
        for now in (0, 5, 10, 15, 20, 25):
            result, state = advance(state, now, [("A", now * 100, 100 + now, "alice"),
                                                ("B", now * 100, 100 + now, "alice")], config=cfg)
        self.assertEqual(result["users"]["alice"]["rounds"], 0)
        result, state = advance(state, 30, [("A", 3000, 130, "alice"), ("B", 3000, 130, "alice")], config=cfg)
        self.assertEqual(result["users"]["alice"]["rounds"], 1)

    def test_cli_status_reads_last_result_without_collector_input(self):
        with tempfile.TemporaryDirectory() as directory:
            state_path = Path(directory) / "state.json"
            payload = snapshot(123.0, [session("A", 1000)])
            subprocess.run([sys.executable, str(MODULE_PATH), "--state", str(state_path)],
                           input=json.dumps(payload), text=True, capture_output=True, check=True)
            completed = subprocess.run([sys.executable, str(MODULE_PATH), "--state", str(state_path), "--status"],
                                       text=True, capture_output=True, check=True)
            status = json.loads(completed.stdout)
            self.assertEqual(status["now"], 123.0)
            self.assertEqual(status["boot_id"], "boot-a")
            self.assertTrue(status["baseline"])
            self.assertIn("users", status)

    def test_config_rejects_unbounded_thresholds(self):
        from unittest.mock import patch
        with patch.dict(module.os.environ, {"SLOWDNS_SAMPLE_INTERVAL_SEC": "999999"}):
            with self.assertRaises(ValueError):
                module._config()

    def test_cli_persists_private_state_and_emits_exact_public_schema(self):
        with tempfile.TemporaryDirectory() as directory:
            state_path = Path(directory) / "state.json"
            payload = snapshot(0, [session("A", 0), session("B", 0)])
            completed = subprocess.run(
                [sys.executable, str(MODULE_PATH), "--state", str(state_path)],
                input=json.dumps(payload), text=True, capture_output=True, check=True,
            )
            result = json.loads(completed.stdout)
            self.assertEqual(set(result), {"healthy", "users", "locks"})
            self.assertEqual(set(result["users"]["alice"]), {"status", "count", "limit", "rounds", "sessions"})
            self.assertEqual(state_path.stat().st_mode & 0o777, 0o600)

    def test_corrupt_persisted_evidence_rebaselines_safely(self):
        state = {
            "version": 1, "boot_id": "boot-a", "last_now": 0, "anchor_now": 0,
            "anchor_sessions": {"A": {"user": "alice", "rx_bytes": 0}},
            "evidence": {"alice": {"ids": ["A"], "rounds": "invalid"}},
        }
        result, next_state = module.process_snapshot(snapshot(30, [session("A", 2000)]), state)
        self.assertEqual(result["users"]["alice"]["status"], "baseline")
        self.assertEqual(next_state["evidence"], {})

    def test_cli_rejects_unsafe_symlink_state_path(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "target.json"
            target.write_text("{}", encoding="utf-8")
            link = Path(directory) / "state.json"
            link.symlink_to(target)
            completed = subprocess.run(
                [sys.executable, str(MODULE_PATH), "--state", str(link)],
                input=json.dumps(snapshot(0, [])), text=True, capture_output=True,
            )
            self.assertNotEqual(completed.returncode, 0)
            self.assertEqual(target.read_text(encoding="utf-8"), "{}")


if __name__ == "__main__":
    unittest.main()
