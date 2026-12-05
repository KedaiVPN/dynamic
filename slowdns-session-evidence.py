#!/usr/bin/env python3
"""Conservative evidence engine for active SlowDNS-provisioned SSH sessions.

Input and output are JSON. This module never terminates sessions or changes accounts;
``locks`` contains recommendations for the caller to evaluate.
"""
from __future__ import annotations

import argparse
import json
import math
import os
from pathlib import Path
import secrets
import stat
import sys
from typing import Any

STATE_VERSION = 1
DEFAULT_SAMPLE_INTERVAL = 30.0
DEFAULT_MIN_RX_BYTES = 1024
DEFAULT_MIN_SESSION_AGE = 75.0
DEFAULT_MAX_GAP = 90.0
DEFAULT_ROUNDS = 3
MAX_SAMPLE_INTERVAL = 300.0
MAX_GAP_LIMIT = 3600.0
MAX_MIN_RX_BYTES = 1_073_741_824
MAX_SESSION_AGE = 86_400.0


def _env_number(name: str, default: float, *, integer: bool = False) -> float | int:
    raw = os.environ.get(name)
    if raw is None:
        return int(default) if integer else default
    try:
        value = int(raw) if integer else float(raw)
    except ValueError as exc:
        raise ValueError(f"{name} must be numeric") from exc
    if value < 0 or not math.isfinite(float(value)):
        raise ValueError(f"{name} must be finite and non-negative")
    if name in ("SLOWDNS_SAMPLE_INTERVAL_SEC", "SLOWDNS_MAX_GAP_SEC") and value == 0:
        raise ValueError(f"{name} must be greater than zero")
    limits = {
        "SLOWDNS_SAMPLE_INTERVAL_SEC": MAX_SAMPLE_INTERVAL,
        "SLOWDNS_MAX_GAP_SEC": MAX_GAP_LIMIT,
        "SLOWDNS_MIN_RX_BYTES": MAX_MIN_RX_BYTES,
        "SLOWDNS_MIN_SESSION_AGE_SEC": MAX_SESSION_AGE,
    }
    if name in limits and value > limits[name]:
        raise ValueError(f"{name} exceeds its supported maximum")
    return value


def _config() -> dict[str, float | int]:
    interval = _env_number("SLOWDNS_SAMPLE_INTERVAL_SEC", DEFAULT_SAMPLE_INTERVAL)
    max_gap = _env_number("SLOWDNS_MAX_GAP_SEC", DEFAULT_MAX_GAP)
    if max_gap < interval:
        raise ValueError("SLOWDNS_MAX_GAP_SEC must be at least the sample interval")
    return {
        "sample_interval": interval,
        "min_rx_bytes": _env_number("SLOWDNS_MIN_RX_BYTES", DEFAULT_MIN_RX_BYTES, integer=True),
        "min_session_age": _env_number("SLOWDNS_MIN_SESSION_AGE_SEC", DEFAULT_MIN_SESSION_AGE),
        "max_gap": max_gap,
        "rounds_required": DEFAULT_ROUNDS,
    }


def _number(value: Any, field: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{field} must be a number")
    number = float(value)
    if not math.isfinite(number):
        raise ValueError(f"{field} must be finite")
    return number


def _integer(value: Any, field: str) -> int:
    if isinstance(value, bool) or not isinstance(value, int) or value < 0:
        raise ValueError(f"{field} must be a non-negative integer")
    return value


def _validate_snapshot(snapshot: Any) -> dict[str, Any]:
    if not isinstance(snapshot, dict):
        raise ValueError("input must be a JSON object")
    required = {"now", "boot_id", "healthy", "packages", "sessions"}
    if not required.issubset(snapshot):
        raise ValueError("input is missing required fields")
    now = _number(snapshot["now"], "now")
    if now < 0:
        raise ValueError("now must be non-negative")
    boot_id = snapshot["boot_id"]
    if not isinstance(boot_id, str) or not boot_id:
        raise ValueError("boot_id must be a non-empty string")
    if not isinstance(snapshot["healthy"], bool):
        raise ValueError("healthy must be boolean")
    packages = snapshot["packages"]
    if not isinstance(packages, dict):
        raise ValueError("packages must be an object")
    clean_packages: dict[str, int] = {}
    for user, value in packages.items():
        if not isinstance(user, str) or not user or not isinstance(value, dict) or "limit" not in value:
            raise ValueError("each package must map a username to an object with limit")
        limit = value["limit"]
        if isinstance(limit, bool) or not isinstance(limit, int) or limit < 0:
            raise ValueError(f"package limit for {user!r} must be a non-negative integer")
        clean_packages[user] = limit
    sessions = snapshot["sessions"]
    if not isinstance(sessions, list):
        raise ValueError("sessions must be an array")
    clean_sessions: list[dict[str, Any]] = []
    seen_ids: set[str] = set()
    for item in sessions:
        if not isinstance(item, dict):
            raise ValueError("each session must be an object")
        for field in ("user", "id"):
            if not isinstance(item.get(field), str) or not item[field]:
                raise ValueError(f"session {field} must be a non-empty string")
        if item["id"] in seen_ids:
            raise ValueError("session IDs must be unique within a snapshot")
        seen_ids.add(item["id"])
        rx_bytes = _integer(item.get("rx_bytes"), "session rx_bytes")
        age_sec = _number(item.get("age_sec"), "session age_sec")
        if age_sec < 0:
            raise ValueError("session age_sec must be non-negative")
        idle_ms = item.get("idle_ms")
        if idle_ms is not None:
            idle_ms = _integer(idle_ms, "session idle_ms")
        clean_sessions.append({
            "user": item["user"], "id": item["id"], "rx_bytes": rx_bytes,
            "age_sec": age_sec, "idle_ms": idle_ms,
        })
    return {"now": now, "boot_id": boot_id, "healthy": snapshot["healthy"],
            "packages": clean_packages, "sessions": clean_sessions}


def _empty_user(status: str, limit: int, rounds: int = 0) -> dict[str, Any]:
    return {"status": status, "count": 0, "limit": limit, "rounds": rounds, "sessions": []}


def _baseline_state(snapshot: dict[str, Any], *, needs_baseline: bool = False) -> dict[str, Any]:
    return {
        "version": STATE_VERSION,
        "boot_id": snapshot["boot_id"],
        "last_now": snapshot["now"],
        "anchor_now": snapshot["now"],
        "anchor_sessions": {s["id"]: {"user": s["user"], "rx_bytes": s["rx_bytes"], "age_sec": s["age_sec"]}
                            for s in snapshot["sessions"] if s["user"] in snapshot["packages"]},
        "evidence": {},
        "needs_baseline": needs_baseline,
    }


def _valid_state(state: Any) -> bool:
    if not isinstance(state, dict) or state.get("version") != STATE_VERSION:
        return False
    if not isinstance(state.get("boot_id"), str):
        return False
    for key in ("last_now", "anchor_now"):
        try:
            if not math.isfinite(float(state[key])):
                return False
        except (KeyError, TypeError, ValueError):
            return False
    if not isinstance(state.get("anchor_sessions"), dict) or not isinstance(state.get("evidence"), dict):
        return False
    saved_result = state.get("last_result")
    if saved_result is not None:
        if (not isinstance(saved_result, dict)
                or not isinstance(saved_result.get("healthy"), bool)
                or not isinstance(saved_result.get("users"), dict)
                or not isinstance(saved_result.get("locks"), list)
                or any(not isinstance(user, str) for user in saved_result["locks"])):
            return False
    for user, item in state["evidence"].items():
        if (not isinstance(user, str) or not isinstance(item, dict)
                or not isinstance(item.get("ids"), list)
                or any(not isinstance(sid, str) for sid in item["ids"])
                or isinstance(item.get("rounds"), bool)
                or not isinstance(item.get("rounds"), int)
                or item["rounds"] < 1 or item["rounds"] > DEFAULT_ROUNDS):
            return False
    for sid, anchor in state["anchor_sessions"].items():
        if (not isinstance(sid, str) or not isinstance(anchor, dict)
                or not isinstance(anchor.get("user"), str)
                or isinstance(anchor.get("rx_bytes"), bool)
                or not isinstance(anchor.get("rx_bytes"), int)
                or anchor["rx_bytes"] < 0
                or isinstance(anchor.get("age_sec"), bool)
                or not isinstance(anchor.get("age_sec"), (int, float))
                or not math.isfinite(float(anchor["age_sec"]))
                or anchor["age_sec"] < 0):
            return False
    return True


def process_snapshot(raw_snapshot: dict[str, Any], state: dict[str, Any] | None,
                     config: dict[str, float | int] | None = None) -> tuple[dict[str, Any], dict[str, Any]]:
    """Process one collector snapshot, returning the public result and next state."""
    snapshot = _validate_snapshot(raw_snapshot)
    cfg = config or _config()
    packages = snapshot["packages"]
    result: dict[str, Any] = {"healthy": snapshot["healthy"], "users": {}, "locks": []}

    def finish(next_state: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
        next_state["last_result"] = {"now": snapshot["now"], "boot_id": snapshot["boot_id"],
                                     "healthy": result["healthy"], "users": result["users"],
                                     "locks": result["locks"],
                                     "baseline": all(row["status"] in ("baseline", "deferred")
                                                     for row in result["users"].values())}
        return result, next_state

    def report_all(status: str) -> tuple[dict[str, Any], dict[str, Any]]:
        for user, limit in packages.items():
            result["users"][user] = _empty_user(status, limit)
        return finish(_baseline_state(snapshot, needs_baseline=(status == "deferred")))

    if not snapshot["healthy"]:
        return report_all("deferred")
    if state is not None and not _valid_state(state):
        state = None
    if state is None:
        for user, limit in packages.items():
            result["users"][user] = _empty_user("baseline", limit)
        return finish(_baseline_state(snapshot))

    now = snapshot["now"]
    if state["boot_id"] != snapshot["boot_id"] or now < float(state["last_now"]) or state.get("needs_baseline", False):
        for user, limit in packages.items():
            result["users"][user] = _empty_user("baseline", limit)
        return finish(_baseline_state(snapshot))

    gap = now - float(state["last_now"])
    if gap > float(cfg["max_gap"]):
        for user, limit in packages.items():
            result["users"][user] = _empty_user("baseline", limit)
        return finish(_baseline_state(snapshot))

    # Every healthy sample refreshes the collection-time clock for gap detection.
    prior_evidence = state.get("evidence", {})
    prior_anchors = state.get("anchor_sessions", {})
    prior_anchor_now = float(state.get("anchor_now", now))
    sample_elapsed = now - prior_anchor_now
    next_state = {
        "version": STATE_VERSION,
        "boot_id": snapshot["boot_id"],
        "last_now": now,
        "anchor_now": prior_anchor_now,
        "anchor_sessions": prior_anchors,
        "evidence": {},
    }

    effective_interval = max(float(cfg["sample_interval"]), DEFAULT_SAMPLE_INTERVAL)
    if sample_elapsed < effective_interval:
        for user, limit in packages.items():
            old = prior_evidence.get(user, {}) if isinstance(prior_evidence, dict) else {}
            old_rounds = old.get("rounds", 0) if isinstance(old, dict) else 0
            result["users"][user] = _empty_user("sampling", limit, old_rounds)
            if isinstance(old, dict) and isinstance(old.get("ids"), list) and old_rounds > 0:
                next_state["evidence"][user] = {"ids": list(old["ids"]), "rounds": old_rounds}
        return finish(next_state)

    current_by_id = {s["id"]: s for s in snapshot["sessions"] if s["user"] in packages}
    anchors = prior_anchors if isinstance(prior_anchors, dict) else {}
    grouped_active: dict[str, list[str]] = {user: [] for user in packages}
    regressed_users: set[str] = set()
    for sid, current in current_by_id.items():
        previous = anchors.get(sid)
        if not isinstance(previous, dict) or previous.get("user") != current["user"]:
            continue
        prior_rx = previous.get("rx_bytes")
        if isinstance(prior_rx, bool) or not isinstance(prior_rx, int) or prior_rx < 0:
            regressed_users.add(current["user"])
            continue
        if current["rx_bytes"] < prior_rx:
            regressed_users.add(current["user"])
            continue
        previous_age = previous.get("age_sec")
        if (isinstance(previous_age, bool) or not isinstance(previous_age, (int, float))
                or not math.isfinite(float(previous_age)) or previous_age < 0):
            regressed_users.add(current["user"])
            continue
        if current["age_sec"] < float(previous_age):
            regressed_users.add(current["user"])
            continue
        if current["age_sec"] < float(cfg["min_session_age"]) or float(previous_age) < float(cfg["min_session_age"]):
            continue
        if current["rx_bytes"] - prior_rx >= int(cfg["min_rx_bytes"]):
            grouped_active[current["user"]].append(sid)

    fresh_anchors = {s["id"]: {"user": s["user"], "rx_bytes": s["rx_bytes"], "age_sec": s["age_sec"]}
                     for s in snapshot["sessions"] if s["user"] in packages}
    next_state["anchor_now"] = now
    next_state["anchor_sessions"] = fresh_anchors

    for user, limit in packages.items():
        active_ids = sorted(set(grouped_active[user]))
        count = len(active_ids)
        if user in regressed_users:
            result["users"][user] = _empty_user("baseline", limit)
            continue
        if count <= limit:
            result["users"][user] = {
                "status": "under_limit", "count": count, "limit": limit, "rounds": 0,
                "sessions": active_ids,
            }
            continue

        old = prior_evidence.get(user, {}) if isinstance(prior_evidence, dict) else {}
        old_ids = set(old.get("ids", [])) if isinstance(old, dict) and isinstance(old.get("ids", []), list) else set()
        old_rounds = old.get("rounds", 0) if isinstance(old, dict) else 0
        stable = sorted(old_ids.intersection(active_ids)) if old_rounds > 0 else []
        if old_rounds > 0 and len(stable) > limit:
            evidence_ids = stable
            rounds = min(int(old_rounds) + 1, int(cfg["rounds_required"]))
        else:
            evidence_ids = active_ids
            rounds = 1
        next_state["evidence"][user] = {"ids": evidence_ids, "rounds": rounds}
        status = "lock_recommended" if rounds >= int(cfg["rounds_required"]) else "over_limit"
        result["users"][user] = {
            "status": status, "count": count, "limit": limit, "rounds": rounds,
            "sessions": evidence_ids if status == "lock_recommended" else active_ids,
        }
        if status == "lock_recommended":
            result["locks"].append(user)
    return finish(next_state)


def _check_secure_state_path(path: Path) -> None:
    parent = path.parent
    try:
        parent_info = parent.stat()
    except OSError as exc:
        raise ValueError(f"state directory is unavailable: {parent}") from exc
    if not stat.S_ISDIR(parent_info.st_mode) or parent_info.st_uid != os.geteuid():
        raise ValueError("state directory must be a directory owned by this user")
    if parent_info.st_mode & 0o022:
        raise ValueError("state directory must not be group- or world-writable")
    try:
        info = path.lstat()
    except FileNotFoundError:
        return
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid():
        raise ValueError("state path must be a regular file owned by this user")
    if info.st_mode & 0o077:
        raise ValueError("existing state file must not be accessible by group or others")


def _read_state(path: Path) -> dict[str, Any] | None:
    _check_secure_state_path(path)
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    except FileNotFoundError:
        return None
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ValueError("state file failed ownership or permissions check")
        with os.fdopen(fd, "r", encoding="utf-8") as stream:
            fd = -1
            state = json.load(stream)
    finally:
        if fd >= 0:
            os.close(fd)
    if not _valid_state(state):
        raise ValueError("state file is invalid or unsupported")
    return state


def _write_state(path: Path, state: dict[str, Any]) -> None:
    _check_secure_state_path(path)
    temp_path = path.with_name(f".{path.name}.{os.getpid()}.{secrets.token_hex(8)}.tmp")
    fd = os.open(temp_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(state, stream, sort_keys=True, separators=(",", ":"))
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp_path, path)
        os.chmod(path, 0o600)
        dir_fd = os.open(path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    except Exception:
        try:
            temp_path.unlink()
        except OSError:
            pass
        raise


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", required=True, help="private JSON state file path")
    parser.add_argument("--status", action="store_true", help="print last saved result and exit")
    args = parser.parse_args(argv)
    try:
        path = Path(args.state)
        if args.status:
            state = _read_state(path)
            saved = state.get("last_result") if state else None
            if not isinstance(saved, dict):
                raise ValueError("state has no saved status result")
            json.dump(saved, sys.stdout, sort_keys=True, separators=(",", ":"))
            sys.stdout.write("\n")
            return 0
        cfg = _config()
        raw = json.load(sys.stdin)
        state = _read_state(path)
        result, next_state = process_snapshot(raw, state, cfg)
        _write_state(path, next_state)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"slowdns-session-evidence: {exc}", file=sys.stderr)
        return 2
    json.dump(result, sys.stdout, sort_keys=True, separators=(",", ":"))
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
