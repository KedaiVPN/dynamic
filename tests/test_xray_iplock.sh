#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRIPT="$ROOT/xray-iplock.sh"
HELPER="$ROOT/xray-account-detail.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/limit"
CFG="$TMP/config.json"
LOG="$TMP/access.log"
EXP_DB="$TMP/expired-users.db"
DUR_FILE="$TMP/autolock-duration.conf"
DIS_FILE="$TMP/autolock-disabled"
IPLOCK_LOG="$TMP/log-xray-iplock.txt"
RUN_LOCK="$TMP/xray-iplock.lock"
LASTSCAN="$TMP/xray-iplock.lastscan"

printf '5\n' > "$DUR_FILE"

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
#vls u_one 2030-01-01
},{"id": "11111111-1111-1111-1111-111111111111","email": "u_one"
#vls u_two 2030-01-01
},{"id": "22222222-2222-2222-2222-222222222222","email": "u_two"
#vls u_q600 2030-01-01
},{"id": "33333333-3333-3333-3333-333333333333","email": "u_q600"
#vls u_sdns 2030-01-01
},{"id": "44444444-4444-4444-4444-444444444444","email": "u_sdns"
#vls u_unlim 2030-01-01
},{"id": "55555555-5555-5555-5555-555555555555","email": "u_unlim"
          }
        ]
      }
    },
    {
      "port": 10005,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "base"
#vlessgrpc
#vlsg u_one 2030-01-01
},{"id": "11111111-1111-1111-1111-111111111111","email": "u_one"
#vlsg u_two 2030-01-01
},{"id": "22222222-2222-2222-2222-222222222222","email": "u_two"
#vlsg u_q600 2030-01-01
},{"id": "33333333-3333-3333-3333-333333333333","email": "u_q600"
#vlsg u_sdns 2030-01-01
},{"id": "44444444-4444-4444-4444-444444444444","email": "u_sdns"
#vlsg u_unlim 2030-01-01
},{"id": "55555555-5555-5555-5555-555555555555","email": "u_unlim"
          }
        ]
      }
    }
  ]
}
EOF

# u_one: fallback from quota 200GB (col5=0) => 1 IP
# u_two: legacy API col5=2 => 2 IPs
# u_q600: col5=999999 (reset_bytes) => fallback quota 600GB => 4 IPs
# u_sdns: quota 0 (SlowDNS) => 0 (unlimited)
# u_unlim: explicit ip-vless = 0 even though quota 200GB => 0 (unlimited)
cat > "$TMP/limit/vless" <<'EOF'
u_one 11111111-1111-1111-1111-111111111111 2030-01-01 200 0
u_two 22222222-2222-2222-2222-222222222222 2030-01-01 400 2
u_q600 33333333-3333-3333-3333-333333333333 2030-01-01 600 999999
u_sdns 44444444-4444-4444-4444-444444444444 2030-01-01 0 0
u_unlim 55555555-5555-5555-5555-555555555555 2030-01-01 200 0
EOF
printf 'u_unlim 0\n' > "$TMP/limit/ip-vless"

# Bandwidth-locked user in lock-vless must stay locked even if also listed in iplock
printf 'u_bw 66666666-6666-6666-6666-666666666666 2030-01-01 50 0\n' > "$TMP/limit/lock-vless"
printf 'u_bw 66666666-6666-6666-6666-666666666666 2030-01-01 100\n' > "$TMP/limit/iplock-vless"

cat > "$EXP_DB" <<'EOF'
u_one vless 1893456000
u_two vless 1893456000
u_q600 vless 1893456000
u_sdns vless 1893456000
u_unlim vless 1893456000
EOF

# Verify 3-layer xray_resolve_ip_limit in xray-account-detail.sh
resolve() {
    bash -c '. "$1"; xray_resolve_ip_limit vless "$2" "$3"' _ "$HELPER" "$1" "$TMP/limit"
}
[[ "$(resolve u_one)" == "1" ]]
[[ "$(resolve u_two)" == "2" ]]
[[ "$(resolve u_q600)" == "4" ]]
[[ "$(resolve u_sdns)" == "0" ]]
[[ "$(resolve u_unlim)" == "0" ]]

# Build access log around 2026-11-29 21:00:00
T0=$(date -d "2026-11-29 21:00:00" +%s)
TS_A=$(date -d "@$((T0 - 30))" '+%Y/%m/%d %H:%M:%S')
TS_B=$(date -d "@$((T0 - 20))" '+%Y/%m/%d %H:%M:%S')

cat > "$LOG" <<EOF
${TS_A} from 10.10.1.1:0 accepted tcp:1.1.1.1:443 email: u_one
${TS_B} from 10.10.1.2:0 accepted tcp:8.8.8.8:443 email: u_one
${TS_A} from 10.10.2.1:0 accepted tcp:1.1.1.1:443 email: u_two
${TS_B} from 10.10.2.2:0 accepted tcp:8.8.8.8:443 email: u_two
${TS_A} from 10.10.3.1:0 accepted tcp:1.1.1.1:443 email: u_q600
${TS_B} from 10.10.3.2:0 accepted tcp:8.8.8.8:443 email: u_q600
${TS_B} from 10.10.3.3:0 accepted tcp:8.8.4.4:443 email: u_q600
${TS_B} from 10.10.3.4:0 accepted tcp:9.9.9.9:443 email: u_q600
${TS_A} from 127.0.0.1:0 accepted tcp:1.1.1.1:443 email: u_sdns
${TS_B} from 10.10.4.1:0 accepted tcp:1.1.1.1:443 email: u_sdns
${TS_B} from 10.10.4.2:0 accepted tcp:8.8.8.8:443 email: u_sdns
${TS_A} from 10.10.5.1:0 accepted tcp:1.1.1.1:443 email: u_unlim
${TS_B} from 10.10.5.2:0 accepted tcp:8.8.8.8:443 email: u_unlim
EOF

run_iplock() {
    XRAY_CONFIG="$CFG" \
    XRAY_LIMIT_DIR="$TMP/limit" \
    XRAY_ACCESS_LOG="$LOG" \
    XRAY_EXP_DB="$EXP_DB" \
    XRAY_AUTOLOCK_DURATION_FILE="$DUR_FILE" \
    XRAY_AUTOLOCK_DISABLED_FILE="$DIS_FILE" \
    XRAY_IPLOCK_LOG="$IPLOCK_LOG" \
    XRAY_IPLOCK_RUN_LOCK="$RUN_LOCK" \
    XRAY_IPLOCK_LASTSCAN_FILE="$LASTSCAN" \
    XRAY_SKIP_RESTART="1" \
    XRAY_NOW_EPOCH="$1" \
    bash "$SCRIPT"
}

# Check 1 at T0: u_one violates (2 IPs > 1) -> Strike 1 WARN (NOT locked yet), IPs logged!
run_iplock "$T0"

if ! grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one should NOT be locked on Strike 1 (warn)" >&2
    exit 1
fi
grep -q "^u_one ${T0} 2 10\.10\.1\.1,10\.10\.1\.2$" "$TMP/limit/warn-vless" || { echo "FAIL: u_one warn state not recorded"; cat "$TMP/limit/warn-vless"; exit 1; }
grep -q ' vless u_one warning 1/2 (ip 2/1: 10\.10\.1\.1,10\.10\.1\.2)$' "$IPLOCK_LOG" || {
    echo "FAIL: WARN with IPs not logged to $IPLOCK_LOG" >&2
    cat "$IPLOCK_LOG" >&2
    exit 1
}

# At T0 + 60s and T0 + 240s: multi-login scan is throttled to 5-minute intervals -> still WARN, NOT locked
run_iplock "$((T0 + 60))"
run_iplock "$((T0 + 240))"
if ! grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one should not be scanned/locked before 5m interval" >&2
    exit 1
fi

# Test transient drop: u_two gets warned at T0+300 with 3 IPs, then drops to 1 IP by T0+600 -> warn cleared, never locked.
# For u_one, append active multi-login within 120s window before T0+300 (e.g. T0+250..260) -> Strike 2 LOCK!
T_S2_A=$(date -d "@$((T0 + 250))" '+%Y/%m/%d %H:%M:%S')
T_S2_B=$(date -d "@$((T0 + 260))" '+%Y/%m/%d %H:%M:%S')
cat >> "$LOG" <<EOF
${T_S2_A} from 10.10.1.3:0 accepted tcp:1.1.1.1:443 email: u_one
${T_S2_B} from 10.10.1.4:0 accepted tcp:8.8.8.8:443 email: u_one
EOF

T_LOCK=$((T0 + 300))
run_iplock "$T_LOCK"

# u_one violated again on Check 2 (T0+300) => removed from config & placed in iplock-vless with unlock = T_LOCK + 300
if grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one should have been locked on Strike 2" >&2
    exit 1
fi
grep -q "^u_one 11111111-1111-1111-1111-111111111111 2030-01-01 $((T_LOCK + 300))$" "$TMP/limit/iplock-vless"
if grep -q '^u_one ' "$TMP/limit/warn-vless"; then
    echo "FAIL: warn-vless for u_one should be cleared once locked" >&2
    exit 1
fi
grep -q ' vless u_one locked 5m (ip 2/1: 10\.10\.1\.3,10\.10\.1\.4)$' "$IPLOCK_LOG" || {
    echo "FAIL: LOCKED with IPs not logged to $IPLOCK_LOG" >&2
    cat "$IPLOCK_LOG" >&2
    exit 1
}

# u_two (2 <= 2), u_q600 (4 <= 4), u_sdns (0 unlimited), u_unlim (0 unlimited) => stay active!
for active_u in u_two u_q600 u_sdns u_unlim; do
    if ! grep -q "\"email\": \"${active_u}\"" "$CFG"; then
        echo "FAIL: ${active_u} should remain active in config.json" >&2
        exit 1
    fi
done

# u_bw must NOT be injected because it is in lock-vless (bandwidth lock)
if grep -q '"email": "u_bw"' "$CFG"; then
    echo "FAIL: bandwidth-locked u_bw must not be unlocked by iplock" >&2
    exit 1
fi

# Verify lookup sees u_one as locked during the 5-minute window
detail_locked=$(bash -c '. "$1"; xray_account_detail_lookup vless u_one "$2" "$3" "$4"; printf "%s|%s|%s\n" "$DETAIL_STATE" "$DETAIL_QUOTA" "$DETAIL_IP_LIMIT"' _ "$HELPER" "$CFG" "$TMP/limit" "$EXP_DB")
[[ "$detail_locked" == "locked|200|1" ]]

# Run at T_LOCK + 299s: u_one must still be locked
run_iplock "$((T_LOCK + 299))"
if grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one unlocked too early at +299s" >&2
    exit 1
fi

# Test minute-precision auto-unlock even when lock duration is NOT a multiple of 5m:
# Force unlock_at = T_LOCK + 360 and verify Phase 0 unlocks at +360 even though scan interval is 5m (lastscan=T_LOCK)!
printf 'u_one 11111111-1111-1111-1111-111111111111 2030-01-01 %s\n' "$((T_LOCK + 360))" > "$TMP/limit/iplock-vless"
T_UNLOCK=$((T_LOCK + 360))
run_iplock "$T_UNLOCK"
if ! grep -q '#vls u_one 2030-01-01' "$CFG" || ! grep -q '#vlsg u_one 2030-01-01' "$CFG"; then
    echo "FAIL: u_one was not restored to config.json on auto-unlock between 5m scan ticks" >&2
    exit 1
fi
if grep -q '^u_one ' "$TMP/limit/iplock-vless"; then
    echo "FAIL: u_one should be removed from iplock-vless after unlock" >&2
    exit 1
fi
grep -q ' vless u_one unlocked (ip-autolock expired)$' "$IPLOCK_LOG" || {
    echo "FAIL: UNLOCKED not logged to $IPLOCK_LOG" >&2
    cat "$IPLOCK_LOG" >&2
    exit 1
}

# Post-unlock natural 2-strike check:
# Append new multi-login at T_UNLOCK + 250..260, scan at T_UNLOCK + 300 -> Strike 1 WARN (NOT immediately locked!)
T_POST1=$(date -d "@$((T_UNLOCK + 250))" '+%Y/%m/%d %H:%M:%S')
T_POST2=$(date -d "@$((T_UNLOCK + 260))" '+%Y/%m/%d %H:%M:%S')
cat >> "$LOG" <<EOF
${T_POST1} from 10.20.3.1:0 accepted tcp:1.1.1.1:443 email: u_one
${T_POST2} from 10.20.3.2:0 accepted tcp:8.8.8.8:443 email: u_one
EOF
run_iplock "$((T_UNLOCK + 300))"
if ! grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: post-unlock multi-login should WARN first at T_UNLOCK+300s, not lock immediately" >&2
    exit 1
fi
grep -q "^u_one $((T_UNLOCK + 300)) 2 10\.20\.3\.1,10\.20\.3\.2$" "$TMP/limit/warn-vless" || { echo "FAIL: post-unlock warn missing"; cat "$TMP/limit/warn-vless"; exit 1; }

# Transient drop check: if u_one drops back to 1 IP by next 5m check (T_UNLOCK+600s), warn is cleared and u_one stays active
T_SINGLE=$(date -d "@$((T_UNLOCK + 550))" '+%Y/%m/%d %H:%M:%S')
cat >> "$LOG" <<EOF
${T_SINGLE} from 10.20.3.1:0 accepted tcp:1.1.1.1:443 email: u_one
EOF
run_iplock "$((T_UNLOCK + 600))"
if ! grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one dropped back to 1 IP and should stay active" >&2
    exit 1
fi
if grep -q '^u_one ' "$TMP/limit/warn-vless"; then
    echo "FAIL: warn-vless should be cleared after user returns within limit" >&2
    exit 1
fi

# Persistent multi-login across two consecutive 5m checks (T_UNLOCK+900s WARN, T_UNLOCK+1200s LOCK)
T_P1=$(date -d "@$((T_UNLOCK + 850))" '+%Y/%m/%d %H:%M:%S')
T_P2=$(date -d "@$((T_UNLOCK + 860))" '+%Y/%m/%d %H:%M:%S')
cat >> "$LOG" <<EOF
${T_P1} from 10.30.1.1:0 accepted tcp:1.1.1.1:443 email: u_one
${T_P2} from 10.30.1.2:0 accepted tcp:8.8.8.8:443 email: u_one
EOF
run_iplock "$((T_UNLOCK + 900))"
if ! grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one should WARN at T_UNLOCK+900s" >&2
    exit 1
fi

T_P3=$(date -d "@$((T_UNLOCK + 1150))" '+%Y/%m/%d %H:%M:%S')
T_P4=$(date -d "@$((T_UNLOCK + 1160))" '+%Y/%m/%d %H:%M:%S')
cat >> "$LOG" <<EOF
${T_P3} from 10.30.1.3:0 accepted tcp:1.1.1.1:443 email: u_one
${T_P4} from 10.30.1.4:0 accepted tcp:8.8.8.8:443 email: u_one
EOF
run_iplock "$((T_UNLOCK + 1200))"
if grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one should LOCK on second consecutive 5m check at T_UNLOCK+1200s" >&2
    exit 1
fi
grep -q "^u_one 11111111-1111-1111-1111-111111111111 2030-01-01 $((T_UNLOCK + 1200 + 300))$" "$TMP/limit/iplock-vless"

# Disabled flag disables enforcement
touch "$DIS_FILE"
run_iplock "$((T_UNLOCK + 1800))"
if grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: disabled autolock should exit early" >&2
    exit 1
fi

# Wiring assertions
grep -Fq 'update_local_script "xray-iplock.sh" "/usr/bin/xray-iplock"' "$ROOT/update.sh"
grep -Fq '/etc/cron.d/xray-iplock' "$ROOT/update.sh"
grep -Fq 'echo "5" > /etc/xray/autolock-duration.conf' "$ROOT/update.sh"
grep -Fq 'download_or_copy "xray-iplock.sh" "/usr/bin/xray-iplock"' "$ROOT/setup.sh"
grep -Fq '/etc/cron.d/xray-iplock' "$ROOT/setup.sh"
for m in menu-vmess.sh menu-vless.sh menu-trojan.sh; do
    grep -Fq 'xray_autolock_menu' "$ROOT/$m"
done

echo 'PASS: xray-iplock 5m 2-strike (warn -> lock), IP logging, 3-layer IP limit, minute auto-unlock, and re-lock'
