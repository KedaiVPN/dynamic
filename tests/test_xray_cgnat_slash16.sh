#!/usr/bin/env bash
set -euo pipefail

# Regression: mobile CGNAT handover across /24 blocks inside one carrier /16.
# Log-derived evidence (Online API unavailable) must collapse a sequential
# rotation inside the same /16 into one device, while concurrent peers inside
# that same /16 are still reported as separate devices.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRIPT="$ROOT/xray-iplock.sh"
HELPER="$ROOT/xray-account-detail.sh"

bash -n "$SCRIPT"
bash -n "$HELPER"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/limit"

CFG="$TMP/config.json"
LOG="$TMP/access.log"
EXP_DB="$TMP/expired-users.db"
DUR_FILE="$TMP/autolock-duration.conf"
MODE_FILE="$TMP/autolock-mode.conf"
DIS_FILE="$TMP/autolock-disabled"
IPLOCK_LOG="$TMP/log-xray-iplock.txt"
RUN_LOCK="$TMP/xray-iplock.lock"
LASTSCAN="$TMP/xray-iplock.lastscan"

printf '5\n' > "$DUR_FILE"
printf 'balanced\n' > "$MODE_FILE"
: > "$EXP_DB"

cat > "$CFG" <<'EOF'
{
  "inbounds": [
    {
      "port": 10001,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "base"
#vless
#vls u_xl 2030-01-01
},{"id": "a8888888-8888-8888-8888-888888888888","email": "u_xl"
#vls u_xlconc 2030-01-01
},{"id": "a9999999-9999-9999-9999-999999999999","email": "u_xlconc"
#vls u_local 2030-01-01
},{"id": "aaaaaaa1-1111-1111-1111-111111111111","email": "u_local"
#vls u_rot 2030-01-01
},{"id": "aaaaaaa2-2222-2222-2222-222222222222","email": "u_rot"
          }
        ]
      }
    }
  ]
}
EOF

cat > "$TMP/limit/vless" <<'EOF'
u_xl a8888888-8888-8888-8888-888888888888 2030-01-01 200 1
u_xlconc a9999999-9999-9999-9999-999999999999 2030-01-01 200 1
u_local aaaaaaa1-1111-1111-1111-111111111111 2030-01-01 200 1
u_rot aaaaaaa2-2222-2222-2222-222222222222 2030-01-01 200 1
EOF

run_iplock() {
    XRAY_CONFIG="$CFG" \
    XRAY_LIMIT_DIR="$TMP/limit" \
    XRAY_ACCESS_LOG="$LOG" \
    XRAY_EXP_DB="$EXP_DB" \
    XRAY_AUTOLOCK_DURATION_FILE="$DUR_FILE" \
    XRAY_AUTOLOCK_MODE_FILE="$MODE_FILE" \
    XRAY_AUTOLOCK_DISABLED_FILE="$DIS_FILE" \
    XRAY_IPLOCK_LOG="$IPLOCK_LOG" \
    XRAY_IPLOCK_RUN_LOCK="$RUN_LOCK" \
    XRAY_IPLOCK_LASTSCAN_FILE="$LASTSCAN" \
    XRAY_DISABLE_ONLINE_API="1" \
    XRAY_BINARY="/nonexistent/xray" \
    XRAY_IPLOCK_CONFIRM_INTERVAL_SEC="0" \
    STATUS_NOTIF_LIB="/nonexistent/dynamic-test-notifications" \
    XRAY_SKIP_RESTART="1" \
    XRAY_NOW_EPOCH="$1" \
    bash "$SCRIPT"
}

B0=$(date -d "2026-12-01 10:00:00" +%s)
fmt_ts() { date -d "@$1" '+%Y/%m/%d %H:%M:%S'; }

# u_xl     : 140.213.43.6 stops, then 140.213.51.226 starts. Same /16, different /24.
# u_xlconc : both 140.213.x addresses active with overlapping timestamps.
# u_local  : single address, must stay clean.
# u_rot    : sequential rotation inside the same /24 (legacy behaviour).
cat > "$LOG" <<EOF
$(fmt_ts $((B0 - 110))) from 140.213.43.6:0 accepted tcp:1.1.1.1:443 email: u_xl
$(fmt_ts $((B0 - 100))) from 140.213.43.6:0 accepted tcp:8.8.8.8:443 email: u_xl
$(fmt_ts $((B0 - 20))) from 140.213.51.226:0 accepted tcp:1.1.1.1:443 email: u_xl
$(fmt_ts $((B0 - 10))) from 140.213.51.226:0 accepted tcp:8.8.8.8:443 email: u_xl
$(fmt_ts $((B0 - 40))) from 140.213.43.6:0 accepted tcp:1.1.1.1:443 email: u_xlconc
$(fmt_ts $((B0 - 35))) from 140.213.43.6:0 accepted tcp:8.8.8.8:443 email: u_xlconc
$(fmt_ts $((B0 - 30))) from 140.213.51.226:0 accepted tcp:1.1.1.1:443 email: u_xlconc
$(fmt_ts $((B0 - 25))) from 140.213.51.226:0 accepted tcp:8.8.8.8:443 email: u_xlconc
$(fmt_ts $((B0 - 30))) from 198.51.100.7:0 accepted tcp:1.1.1.1:443 email: u_local
$(fmt_ts $((B0 - 25))) from 198.51.100.7:0 accepted tcp:8.8.8.8:443 email: u_local
$(fmt_ts $((B0 - 100))) from 114.122.10.15:0 accepted tcp:1.1.1.1:443 email: u_rot
$(fmt_ts $((B0 - 90))) from 114.122.10.15:0 accepted tcp:8.8.8.8:443 email: u_rot
$(fmt_ts $((B0 - 30))) from 114.122.10.89:0 accepted tcp:1.1.1.1:443 email: u_rot
$(fmt_ts $((B0 - 20))) from 114.122.10.89:0 accepted tcp:8.8.8.8:443 email: u_rot
EOF

run_iplock "$B0"

# Sequential /16 handover: one physical device rotating carrier CGNAT blocks.
if grep -q '^u_xl ' "$TMP/limit/warn-vless"; then
    echo "FAIL: u_xl sequential /16 rotation must not WARN" >&2
    cat "$TMP/limit/warn-vless" >&2
    exit 1
fi

# Sequential /24 rotation keeps collapsing (legacy behaviour preserved).
if grep -q '^u_rot ' "$TMP/limit/warn-vless"; then
    echo "FAIL: u_rot sequential /24 rotation must not WARN" >&2
    cat "$TMP/limit/warn-vless" >&2
    exit 1
fi

# Concurrent peers inside the same /16 must still trigger Strike 1.
grep -q '^u_xlconc ' "$TMP/limit/warn-vless" || {
    echo "FAIL: u_xlconc concurrent /16 peers must WARN" >&2
    cat "$TMP/limit/warn-vless" >&2
    exit 1
}

if grep -q '^u_local ' "$TMP/limit/warn-vless"; then
    echo "FAIL: u_local single IP must not WARN" >&2
    exit 1
fi

# Detail table must report the /16 collapse instead of two devices.
strip_ansi() { sed -r 's/\x1B\[[0-9;]*[mK]//g'; }
NOW_EPOCH=$B0
CHK=$(XRAY_DISABLE_ONLINE_API=1 bash -c '. "$1"; xray_check_user_logins vless "$2" "$3" 300 "$4" "$5"' _ "$HELPER" "$CFG" "$LOG" "$NOW_EPOCH" "$TMP/limit" | strip_ansi)
echo "$CHK" | grep -Eq 'u_xl[[:space:]]+\|[[:space:]]+~1/1 HP[[:space:]]+\|[[:space:]]+CGNAT /16[[:space:]]+\[SAFE\]' || {
    echo "FAIL: u_xl detail must be ~1/1 HP CGNAT /16 SAFE" >&2
    printf '%s\n' "$CHK" >&2
    exit 1
}
echo "$CHK" | grep -Eq 'u_xlconc[[:space:]]+\|[[:space:]]+~2/1 HP' || {
    echo "FAIL: u_xlconc detail must estimate ~2 HP" >&2
    printf '%s\n' "$CHK" >&2
    exit 1
}
echo "$CHK" | grep -Eq 'u_rot[[:space:]]+\|[[:space:]]+~1/1 HP[[:space:]]+\|[[:space:]]+CGNAT /24[[:space:]]+\[SAFE\]' || {
    echo "FAIL: u_rot detail must stay CGNAT /24 SAFE" >&2
    printf '%s\n' "$CHK" >&2
    exit 1
}

echo 'PASS: CGNAT /16 sequential handover collapses to 1 device, concurrent /16 peers still flagged'
