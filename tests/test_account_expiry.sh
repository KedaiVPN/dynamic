#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export TZ=Asia/Jakarta
. "$ROOT/account-expiry.sh"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export EXP_DB="$TMP/expiry.db"
for at in '2027-01-09 00:01' '2027-01-09 14:37' '2027-01-09 23:59'; do
 ts=$(date -d "$at" +%s)
 account_expiry_fields "$ts"
 os=$(TZ=UTC date -d "$EXPIRY_OS_DATE" +%s)
 (( os > ts && os <= ts+86400 ))
done
printf 'alice ssh 2026-12-10 14:37:00\nbob vmess 1796888220\n' > "$EXP_DB"
[[ $(account_expiry_lookup alice ssh) == 1796888220 ]]
[[ $(account_expiry_lookup missing ssh '2026-12-10 14:37') == 1796888220 ]]
account_expiry_store alice 1799480220 ssh vmess vless
[[ $(account_expiry_lookup alice ssh) == 1799480220 ]]
[[ $(account_expiry_lookup alice vmess) == 1799480220 ]]
[[ $(account_expiry_lookup bob vmess) == 1796888220 ]]
[[ $(stat -c %a "$EXP_DB") == 600 ]]
echo 'PASS: canonical lookup, legacy datetime, synchronized storage and UTC shadow fail-safe'
