#!/usr/bin/env bash
# Renew the same all-in-one account through the canonical API implementation.
set -euo pipefail
user="${1:-}"
days="${2:-}"
if [[ -z "$user" ]]; then read -rp "Username SlowDNS : " user; fi
if [[ -z "$days" ]]; then read -rp "Tambah hari      : " days; fi
[[ "$user" =~ ^[a-zA-Z0-9_-]+$ && "$days" =~ ^[0-9]{1,5}$ ]] || {
    echo "Username atau jumlah hari tidak valid" >&2; exit 1;
}
module="${SLOWDNS_RENEW_MODULE:-/usr/local/bin/api-modules/api-slowdns-renew.sh}"
if [[ ! -r "$module" ]]; then
    module="$(dirname "${BASH_SOURCE[0]}")/api-modules/api-slowdns-renew.sh"
fi
if ! result=$(bash "$module" "$user" "$days" 0 0); then
    printf '%s\n' "$result" >&2; exit 1
fi
printf '%s' "$result" | python3 -c '
import json, sys
result = json.load(sys.stdin)
if result.get("status") != "success":
    sys.exit(result.get("message", "Renew gagal"))
print("Akun SlowDNS berhasil diperpanjang (SSH + VMess + VLESS)")
print("Expired : " + result["data"]["expired_display"])
'
