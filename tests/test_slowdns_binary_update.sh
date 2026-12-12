#!/usr/bin/env bash
# Bash, Python 3 stdlib, Linux; run: bash tests/test_slowdns_binary_update.sh
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
python3 - "$ROOT" <<'PY'
import hashlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

with tempfile.TemporaryDirectory(prefix="slowdns-update-", dir=os.environ.get("TMPDIR")) as temp:
    base = Path(temp)
    mock = base / "bin"
    mock.mkdir()
    (mock / "wget").write_text('''#!/usr/bin/env python3
import os, shutil, sys
args = sys.argv[1:]
if os.environ.get("DOWNLOAD_FAIL") == "1":
    sys.exit(1)
shutil.copyfile(os.environ["CANDIDATE"], args[args.index("-O") + 1])
''')
    (mock / "curl").write_text("#!/usr/bin/env bash\nexit 1\n")
    (mock / "sleep").write_text("#!/usr/bin/env bash\n/usr/bin/sleep 0.05\n")
    (mock / "systemctl").write_text('''#!/usr/bin/env python3
import os, pathlib, signal, subprocess, sys
state = pathlib.Path(os.environ["FIXTURE"])
args = sys.argv[1:]
with (state / "calls").open("a") as handle:
    handle.write(" ".join(args) + "\\n")
pidfile = state / "pid"
if args[0] == "is-active":
    sys.exit(0 if pidfile.exists() else 3)
if args[0] == "show":
    print(pidfile.read_text().strip() if pidfile.exists() else "0")
    sys.exit(0)
if args[0] == "stop":
    if pidfile.exists():
        try: os.kill(int(pidfile.read_text()), signal.SIGTERM)
        except ProcessLookupError: pass
        pidfile.unlink()
    sys.exit(0)
if args[0] == "start":
    fail = state / "fail-start"
    if fail.exists():
        fail.unlink()
        sys.exit(1)
    source = os.environ["SLOWDNS_BIN"]
    if (state / "wrong-exe").exists():
        (state / "wrong-exe").unlink()
        source = "/usr/bin/sleep"
    proc = subprocess.Popen([source, "120"], stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    pidfile.write_text(str(proc.pid))
    with (state / "pids").open("a") as handle: handle.write(str(proc.pid) + "\\n")
    sys.exit(0)
sys.exit("Unexpected systemctl action: " + " ".join(args))
''')
    for path in mock.iterdir():
        path.chmod(0o755)

    def scenario(name, active=True, installed=True, fail=None, current=False, stale=False):
        folder = base / name
        folder.mkdir()
        runtime = folder / "slowdns"
        candidate = folder / "candidate"
        shutil.copyfile("/usr/bin/sleep", candidate)
        with candidate.open("ab") as handle: handle.write(b"\0HC949-fixture")
        candidate.chmod(0o755)
        if installed:
            shutil.copy2(candidate if current else Path("/usr/bin/sleep"), runtime)
            runtime.chmod(0o755)
        protected = {}
        for filename, data in {"server.key": "private-test-key\n", "server.pub": "public-test-key\n",
                               "slowdns.env": 'SLOWDNS_ENABLED="1"\nSLOWDNS_UDP_ADDR="198.51.100.7:53"\n',
                               "slowdns.service": "ExecStart=preserved IPv4 upstream\n"}.items():
            path = folder / filename
            path.write_text(data)
            path.chmod(0o600)
            protected[path] = (path.read_bytes(), path.stat().st_mode)
        env = dict(os.environ, PATH=str(mock) + ":" + os.environ["PATH"], FIXTURE=str(folder),
                   CANDIDATE=str(candidate), SLOWDNS_DIR=str(folder), SLOWDNS_BIN=str(runtime),
                   SLOWDNS_ENV_FILE=str(folder / "slowdns.env"), SLOWDNS_SERVICE=str(folder / "slowdns.service"),
                   SLOWDNS_KEY=str(folder / "server.key"), SLOWDNS_PUB=str(folder / "server.pub"),
                   SLOWDNS_BINARY_URL="https://example.invalid/slowdns",
                   SLOWDNS_BINARY_SHA256=sha(candidate))
        old_hash = sha(runtime) if installed else None
        try:
            if active:
                if stale:
                    env_old = dict(env, SLOWDNS_BIN="/usr/bin/sleep")
                    subprocess.run([str(mock / "systemctl"), "start", "slowdns.service"], env=env_old, check=True)
                else:
                    subprocess.run([str(mock / "systemctl"), "start", "slowdns.service"], env=env, check=True)
            initial_pid = (folder / "pid").read_text() if (folder / "pid").exists() else None
            (folder / "calls").write_text("")
            if fail == "checksum": env["SLOWDNS_BINARY_SHA256"] = "0" * 64
            if fail == "download": env["DOWNLOAD_FAIL"] = "1"
            if fail == "start": (folder / "fail-start").touch()
            if fail == "runtime": (folder / "wrong-exe").touch()
            result = subprocess.run(["bash", str(root / "slowdns.sh"), "update-binary"], env=env,
                                    text=True, capture_output=True, timeout=30)
            expected_success = fail is None
            assert (result.returncode == 0) == expected_success, (name, result.returncode, result.stdout, result.stderr)
            calls = (folder / "calls").read_text()
            for path, before in protected.items():
                assert (path.read_bytes(), path.stat().st_mode) == before, (name, "modified", path.name)
            assert not any(action in calls for action in ["enable", "disable", "daemon-reload"]), (name, calls)
            backups = list(folder.glob("slowdns.bak.*"))
            assert not backups, (name, "old binary backup must not be created")
            assert "backup:" not in (result.stdout + result.stderr).lower(), name
            if not installed:
                assert not runtime.exists()
                assert not (folder / "pid").exists()
            elif fail in ("checksum", "download"):
                assert sha(runtime) == old_hash and not backups
                assert "stop" not in calls and "start" not in calls
            elif fail in ("start", "runtime"):
                assert sha(runtime) == sha(candidate), (name, "new binary must remain installed")
                assert "Tidak ada rollback otomatis" in result.stdout, result.stdout
                assert calls.splitlines().count("start slowdns.service") == 1, calls
                if fail == "start":
                    assert not (folder / "pid").exists()
                else:
                    assert sha("/proc/" + (folder / "pid").read_text() + "/exe") != sha(candidate)
            else:
                assert sha(runtime) == sha(candidate)
                if active:
                    pid = (folder / "pid").read_text()
                    assert sha("/proc/" + pid + "/exe") == sha(candidate)
                    if current and not stale:
                        assert pid == initial_pid and not backups and "stop" not in calls
                    else:
                        assert pid != initial_pid and not backups
                else:
                    assert not (folder / "pid").exists() and "start" not in calls
            assert not list(folder.glob("slowdns.update.*")), name
            assert not list(folder.glob("slowdns.rollback.*")), name
            assert runtime.stat().st_mode & 0o777 == 0o755 if installed else True
            print("PASS:", name)
        finally:
            if (folder / "pids").exists():
                for pid in (folder / "pids").read_text().splitlines():
                    try: os.kill(int(pid), signal.SIGTERM)
                    except ProcessLookupError: pass

    scenario("active-upgrade")
    scenario("already-current", current=True)
    scenario("inactive-upgrade", active=False)
    scenario("not-installed", active=False, installed=False)
    scenario("checksum-rejection", fail="checksum")
    scenario("download-failure", fail="download")
    scenario("start-failure-without-backup", fail="start")
    scenario("runtime-mismatch-without-backup", fail="runtime")
    scenario("stale-running-inode", current=True, stale=True)

    source = (root / "update.sh").read_text()
    start = source.index("update_slowdns_runtime() {")
    end = source.index("\nupdate_slowdns_runtime || exit 1", start)
    updater = source[start:end]
    manager_target = base / "installed-manager"
    updater = updater.replace("/usr/bin/.slowdns-manager.XXXXXX", str(base / ".manager.XXXXXX"))
    updater = updater.replace("/usr/bin/slowdns", str(manager_target))
    for mode in ["valid", "download-failure", "invalid-manager", "runtime-failure"]:
        target = base / ("updater-" + mode)
        target.mkdir()
        manager_target.write_text("old-manager\n")
        env = dict(os.environ, PATH=str(mock) + ":" + os.environ["PATH"],
                   SLOWDNS_DIR=str(target), SLOWDNS_BIN=str(target / "slowdns"),
                   SLOWDNS_SERVICE=str(target / "slowdns.service"), FIXTURE=str(target))
        if mode == "runtime-failure":
            shutil.copy2("/usr/bin/sleep", target / "slowdns")
            env["SLOWDNS_BINARY_SHA256"] = "0" * 64
        wrapper = '''set -euo pipefail
RED='' GREEN='' NC=''
REPO='https://example.invalid'
download_with_retry() {
'''
        if mode == "download-failure":
            wrapper += 'return 1\n'
        elif mode == "invalid-manager":
            wrapper += 'printf "#!/bin/bash\\nexit 0\\n" > "$2"\n'
        else:
            wrapper += 'cp "$MANAGER_SOURCE" "$2"\n'
        wrapper += "}\n" + updater + "\nupdate_slowdns_runtime\n"
        env["MANAGER_SOURCE"] = str(root / "slowdns.sh")
        env["CANDIDATE"] = str(base / "active-upgrade" / "candidate")
        result = subprocess.run(["bash", "-c", wrapper], env=env, text=True,
                                capture_output=True, timeout=30)
        assert (result.returncode == 0) == (mode == "valid"), (mode, result.stdout, result.stderr)
        if mode in ["download-failure", "invalid-manager"]:
            assert manager_target.read_text() == "old-manager\n"
        assert not (target / "pid").exists(), mode
        print("PASS: updater integration", mode)
PY
