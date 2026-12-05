#!/bin/bash
# Kontrak producer -> consumer: metadata yang ditulis ws-stunnel harus bisa
# dipakai tendang.sh untuk memetakan socket loopback ke IP klien asli.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d)
BACK_PORT=45678
FRONT_PORT=45998
PROC_PID=""

cleanup() {
    [ -n "$PROC_PID" ] && kill -9 -"$PROC_PID" 2>/dev/null
    [ -n "$PROC_PID" ] && kill "$PROC_PID" 2>/dev/null
    rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "$TMP/active"

# stale mapping left by a previous ws-stunnel process
STALE_TOKEN=$(printf '%032d' 1)
printf '%s|9.9.9.9\n' "$STALE_TOKEN" > "$TMP/active/22-1-$STALE_TOKEN"

OUT=$(WS_STUNNEL_LOG_FILE="$TMP/ws.log" \
      WS_STUNNEL_ACTIVE_MAPPING_DIR="$TMP/active" \
      timeout 45 python3 "$REPO_ROOT/tests/ws_stunnel_contract.py" "$REPO_ROOT" "$TMP/active" "$TMP/ws.log" "$BACK_PORT" "$FRONT_PORT" 2>&1)

echo "$OUT"

grep -q 'stale mapping after start: False' <<< "$OUT" || { echo "FAIL: mapping basi tidak dibersihkan saat start"; exit 1; }
grep -q 'backend accepted' <<< "$OUT" || { echo "FAIL: ws-stunnel tidak meneruskan koneksi ke backend"; exit 1; }
grep -qE 'mapping key matches kernel tuple: True' <<< "$OUT" || { echo "FAIL: kunci mapping tidak cocok dengan tuple socket kernel"; exit 1; }
grep -qE 'mapping files after disconnect: \[\]' <<< "$OUT" || { echo "FAIL: mapping tidak dihapus saat disconnect"; exit 1; }
grep -q 'CONNECT' "$TMP/ws.log" || { echo "FAIL: log CONNECT tidak ditulis"; exit 1; }

echo "PASS: ws-stunnel menulis dan membersihkan metadata mapping yang dipakai tendang"
