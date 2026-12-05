#!/usr/bin/python3
"""Producer-side contract check for ws-stunnel active mappings.

Runs the real ws-stunnel service, opens one proxied connection to a local
backend, then reports what metadata the service wrote and whether it was
removed on disconnect. Consumed by tests/test_ws_stunnel_mapping_contract.sh.
"""
import os
import socket
import subprocess
import sys
import time

repo, active_dir, log_path, back_port, front_port = (
    sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
)

backend = socket.socket()
backend.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
backend.bind(('127.0.0.1', back_port))
backend.listen(5)

env = dict(os.environ)
env['WS_STUNNEL_LOG_FILE'] = log_path
env['WS_STUNNEL_ACTIVE_MAPPING_DIR'] = active_dir

stale = os.path.join(active_dir, '22-1-' + 'a' * 32)
with open(stale, 'w') as fh:
    fh.write('a' * 32 + '|9.9.9.9\n')
print('stale mapping before start:', os.path.exists(stale))

proc = subprocess.Popen(
    [sys.executable, os.path.join(repo, 'ws-stunnel'), str(front_port)],
    env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    start_new_session=True,
)
time.sleep(2.5)
print('stale mapping after start:', os.path.exists(stale))

client = socket.socket()
client.connect(('127.0.0.1', front_port))
client.sendall((
    'GET / HTTP/1.1\r\nHost: x\r\nX-Real-Host: 127.0.0.1:%d\r\n\r\n' % back_port
).encode())

backend.settimeout(6)
try:
    conn, _ = backend.accept()
except socket.timeout:
    print('backend accepted: False')
    proc.terminate()
    sys.exit(1)

print('backend accepted: True')
source_port = conn.getpeername()[1]
backend_port = conn.getsockname()[1]
time.sleep(0.7)

names = sorted(f for f in os.listdir(active_dir) if not f.endswith('.tmp'))
print('mapping files:', names)

match = False
for name in names:
    parts = name.split('-')
    with open(os.path.join(active_dir, name)) as fh:
        payload = fh.read().strip()
    print('mapping entry: %s -> %s' % (name, payload))
    if len(parts) == 3 and parts[0] == str(backend_port) and parts[1] == str(source_port):
        token, ip = payload.split('|', 1)
        if token == parts[2] and ip:
            match = True

print('mapping key matches kernel tuple: %s' % match)

conn.close()
time.sleep(1.0)
left = sorted(f for f in os.listdir(active_dir) if not f.endswith('.tmp'))
print('mapping files after disconnect:', left)

client.close()
try:
    proc.terminate()
    proc.wait(timeout=4)
except Exception:
    try:
        os.killpg(os.getpgid(proc.pid), 9)
    except Exception:
        pass
