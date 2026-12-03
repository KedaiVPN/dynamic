#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
python3 - "$ROOT" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[1])
expected={
 'setup.sh': ['download_or_copy "account-expiry.sh" "/usr/lib/account-expiry.sh"', 'download_or_copy "renew-slowdns.sh" "/usr/bin/renew-slowdns"'],
 'update.sh': ['update_library_script "account-expiry.sh" "/usr/lib/account-expiry.sh"', 'update_local_script "renew-slowdns.sh" "/usr/bin/renew-slowdns"'],
 'install-api.sh': ['${REPO}/account-expiry.sh', '/usr/lib/account-expiry.sh'],
 'slowdns.sh': ['Renew Account SlowDNS', '8|08)', '/usr/bin/renew-slowdns'],
}
for name, snippets in expected.items():
 for snippet in snippets:
  assert snippet in (root/name).read_text(), f'{name} missing {snippet}'
print('PASS: renewal helper, terminal entry and installers wired')
PY
