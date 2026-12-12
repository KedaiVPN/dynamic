#!/usr/bin/env bash
# Bash, Python 3, no framework; run: bash tests/test_license_endpoint.sh
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
python3 - "$ROOT" <<'PY'
import io
import pathlib
import re
import subprocess
import sys
import zipfile

root = pathlib.Path(sys.argv[1])
expected = 'https://license.kedaissh.com'
legacy = ('licence-manager-nu.' + 'vercel.app').encode()
files = subprocess.check_output(['git', 'ls-files', '-z'], cwd=root).split(b'\0')
for name in filter(None, files):
    path = root / name.decode()
    data = path.read_bytes()
    assert legacy not in data, f'Legacy license host remains in {path.name}'
    if zipfile.is_zipfile(io.BytesIO(data)):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for entry in archive.infolist():
                if not entry.is_dir():
                    assert legacy not in archive.read(entry), f'Legacy host in {path.name}:{entry.filename}'

for name in ('setup.sh', 'running.sh'):
    text = (root / name).read_text()
    assignment = re.search(r'^(?:    local )?VERCEL_API_URL="[^"]+"$', text, re.M)
    assert assignment, f'Missing license base URL in {name}'
    base = assignment.group().strip().removeprefix('local ')
    assert base == f'VERCEL_API_URL="{expected}"', f'Wrong license base URL in {name}'
    request = next(line.strip() for line in text.splitlines() if 'sync_response=$(curl' in line)
    script = '''curl() {
    printf '%s\\n' "$@"
}
SERVER_IP=203.0.113.1
VPS_IP=203.0.113.1
'''
    result = subprocess.run(['bash', '-eu', '-c', script + base + '\n' + request + '\nprintf "%s\\n" "$sync_response"'], text=True, capture_output=True, check=True)
    endpoint = expected + '/api/check/tunneling?ip=203.0.113.1'
    assert endpoint in result.stdout.splitlines(), f'Wrong license request in {name}'
    print(f'PASS: {name} requests {endpoint}')
print('PASS: tracked files and ZIP contents contain no legacy license host')
PY
