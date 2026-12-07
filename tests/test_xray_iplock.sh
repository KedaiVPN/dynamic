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

MODE_FILE="$TMP/autolock-mode.conf"
printf '5\n' > "$DUR_FILE"
printf 'strict\n' > "$MODE_FILE"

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
${TS_A}.123456 from 10.10.1.1:0 accepted tcp:1.1.1.1:443 email: u_one
${TS_B}.654321 10.10.1.2:0 accepted tcp:8.8.8.8:443 email: u_one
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

# Explicit live fixture for lock/clear transitions. The fixture models current
# membership from recent test records; production never uses logs to confirm.
LIVE_FIXTURE="$TMP/live-xray"
cat > "$LIVE_FIXTURE" <<'PYMOCK'
#!/usr/bin/env python3
import datetime, json, os, re
now = int(os.environ["XRAY_NOW_EPOCH"])
users = {}
with open(os.environ["XRAY_ACCESS_LOG"]) as stream:
    for line in stream:
        match = re.match(r"^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2})(?:\.\d+)?\s+(?:from\s+)?(\S+).*email: (\S+)", line)
        if not match:
            continue
        stamp, addr, user = match.groups()
        ts = int(datetime.datetime.strptime(stamp, "%Y/%m/%d %H:%M:%S").timestamp())
        if now - 75 <= ts <= now:
            ip = addr[1:addr.index("]")] if addr.startswith("[") else addr.rsplit(":", 1)[0]
            users.setdefault(user, {})[ip] = ts
print(json.dumps({"users": [{"email": user, "ips": [{"ip": ip, "lastSeen": ts} for ip, ts in ips.items()]} for user, ips in users.items()]}))
PYMOCK
chmod +x "$LIVE_FIXTURE"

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
    XRAY_DISABLE_ONLINE_API="${TEST_DISABLE_ONLINE_API:-1}" \
    XRAY_BINARY="${TEST_XRAY_BIN:-/nonexistent/xray}" \
    XRAY_IPLOCK_CONFIRM_INTERVAL_SEC="0" \
    STATUS_NOTIF_LIB="/nonexistent/dynamic-test-notifications" \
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
TEST_DISABLE_ONLINE_API=0 TEST_XRAY_BIN="$LIVE_FIXTURE" run_iplock "$T_LOCK"

# Stable membership is suspicion, not per-IP activity proof.
grep -q '"email": "u_one"' "$CFG" || { echo "FAIL: unverified u_one was locked"; exit 1; }
! grep -q '^u_one ' "$TMP/limit/iplock-vless"
grep -q '^u_one ' "$TMP/limit/warn-vless"
grep -q ' vless u_one DEFER (live confirmation: per_ip_activity_unverified)$' "$IPLOCK_LOG"

# Seed an existing lock to exercise unchanged lookup and auto-unlock behavior.
python3 - "$CFG" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
lines = p.read_text().splitlines(keepends=True)
result = []
skip = False
for line in lines:
    if skip:
        skip = False
        continue
    if line.startswith(('#vls u_one ', '#vlsg u_one ')):
        skip = True
        continue
    result.append(line)
p.write_text(''.join(result))
PY
printf 'u_one 11111111-1111-1111-1111-111111111111 2030-01-01 %s\n' "$((T_LOCK + 300))" > "$TMP/limit/iplock-vless"
: > "$TMP/limit/warn-vless"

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
TEST_DISABLE_ONLINE_API=0 TEST_XRAY_BIN="$LIVE_FIXTURE" run_iplock "$((T_UNLOCK + 600))"
if ! grep -q '"email": "u_one"' "$CFG"; then
    echo "FAIL: u_one dropped back to 1 IP and should stay active" >&2
    exit 1
fi
if grep -q '^u_one ' "$TMP/limit/warn-vless"; then
    echo "FAIL: warn-vless should be cleared after user returns within limit" >&2
    exit 1
fi

# Repeated suspicion still cannot authorize a lock without activity telemetry.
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
TEST_DISABLE_ONLINE_API=0 TEST_XRAY_BIN="$LIVE_FIXTURE" run_iplock "$((T_UNLOCK + 1200))"
grep -q '"email": "u_one"' "$CFG" || { echo "FAIL: repeated suspicion locked u_one"; exit 1; }
! grep -q '^u_one ' "$TMP/limit/iplock-vless"
grep -q '^u_one ' "$TMP/limit/warn-vless"
grep -q ' vless u_one DEFER (live confirmation: per_ip_activity_unverified)$' "$IPLOCK_LOG"

# Disabled flag disables enforcement
touch "$DIS_FILE"
cp "$CFG" "$TMP/config-before-disabled"
cp "$IPLOCK_LOG" "$TMP/log-before-disabled"
run_iplock "$((T_UNLOCK + 1800))"
cmp "$CFG" "$TMP/config-before-disabled"
cmp "$IPLOCK_LOG" "$TMP/log-before-disabled"
rm -f "$DIS_FILE"

# ==============================================================================
# Balanced mode (default) accuracy & anti-false-positive tests
# ==============================================================================
TMP2=$(mktemp -d)
trap 'rm -rf "$TMP" "$TMP2"' EXIT
mkdir -p "$TMP2/limit"
CFG2="$TMP2/config.json"
LOG2="$TMP2/access.log"
EXP_DB2="$TMP2/expired-users.db"
DUR_FILE2="$TMP2/autolock-duration.conf"
MODE_FILE2="$TMP2/autolock-mode.conf"
DIS_FILE2="$TMP2/autolock-disabled"
IPLOCK_LOG2="$TMP2/log-xray-iplock.txt"
RUN_LOCK2="$TMP2/xray-iplock.lock"
LASTSCAN2="$TMP2/xray-iplock.lastscan"
printf '5\n' > "$DUR_FILE2"
# Leave MODE_FILE2 absent initially to verify default mode is "balanced"

cat > "$CFG2" <<'EOF'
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
#vls u_probe 2030-01-01
},{"id": "a1111111-1111-1111-1111-111111111111","email": "u_probe"
#vls u_ipv6 2030-01-01
},{"id": "a2222222-2222-2222-2222-222222222222","email": "u_ipv6"
#vls u_dual 2030-01-01
},{"id": "a3333333-3333-3333-3333-333333333333","email": "u_dual"
#vls u_cgnat 2030-01-01
},{"id": "a4444444-4444-4444-4444-444444444444","email": "u_cgnat"
#vls u_handover 2030-01-01
},{"id": "a5555555-5555-5555-5555-555555555555","email": "u_handover"
#vls u_share 2030-01-01
},{"id": "a6666666-6666-6666-6666-666666666666","email": "u_share"
#vls u_api 2030-01-01
},{"id": "a7777777-7777-7777-7777-777777777777","email": "u_api"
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
#vlsg u_probe 2030-01-01
},{"id": "a1111111-1111-1111-1111-111111111111","email": "u_probe"
#vlsg u_ipv6 2030-01-01
},{"id": "a2222222-2222-2222-2222-222222222222","email": "u_ipv6"
#vlsg u_dual 2030-01-01
},{"id": "a3333333-3333-3333-3333-333333333333","email": "u_dual"
#vlsg u_cgnat 2030-01-01
},{"id": "a4444444-4444-4444-4444-444444444444","email": "u_cgnat"
#vlsg u_handover 2030-01-01
},{"id": "a5555555-5555-5555-5555-555555555555","email": "u_handover"
#vlsg u_share 2030-01-01
},{"id": "a6666666-6666-6666-6666-666666666666","email": "u_share"
#vlsg u_api 2030-01-01
},{"id": "a7777777-7777-7777-7777-777777777777","email": "u_api"
          }
        ]
      }
    }
  ]
}
EOF

cat > "$TMP2/limit/vless" <<'EOF'
u_probe a1111111-1111-1111-1111-111111111111 2030-01-01 200 1
u_ipv6 a2222222-2222-2222-2222-222222222222 2030-01-01 200 1
u_dual a3333333-3333-3333-3333-333333333333 2030-01-01 200 1
u_cgnat a4444444-4444-4444-4444-444444444444 2030-01-01 200 1
u_handover a5555555-5555-5555-5555-555555555555 2030-01-01 200 1
u_share a6666666-6666-6666-6666-666666666666 2030-01-01 200 1
u_api a7777777-7777-7777-7777-777777777777 2030-01-01 200 1
EOF

: > "$EXP_DB2"

run_balanced() {
    XRAY_CONFIG="$CFG2" \
    XRAY_LIMIT_DIR="$TMP2/limit" \
    XRAY_ACCESS_LOG="$LOG2" \
    XRAY_EXP_DB="$EXP_DB2" \
    XRAY_AUTOLOCK_DURATION_FILE="$DUR_FILE2" \
    XRAY_AUTOLOCK_MODE_FILE="$MODE_FILE2" \
    XRAY_AUTOLOCK_DISABLED_FILE="$DIS_FILE2" \
    XRAY_IPLOCK_LOG="$IPLOCK_LOG2" \
    XRAY_IPLOCK_RUN_LOCK="$RUN_LOCK2" \
    XRAY_IPLOCK_LASTSCAN_FILE="$LASTSCAN2" \
    XRAY_DISABLE_ONLINE_API="${B_DISABLE_API:-1}" \
    XRAY_BINARY="${B_XRAY_BIN:-/nonexistent/xray}" \
    XRAY_IPLOCK_CONFIRM_INTERVAL_SEC="0" \
    STATUS_NOTIF_LIB="/nonexistent/dynamic-test-notifications" \
    XRAY_SKIP_RESTART="1" \
    XRAY_NOW_EPOCH="$1" \
    bash "$SCRIPT"
}

B0=$(date -d "2026-12-01 10:00:00" +%s)
fmt_ts() { date -d "@$1" '+%Y/%m/%d %H:%M:%S'; }

cat > "$LOG2" <<EOF
$(fmt_ts $((B0 - 40))) from 198.51.100.10:0 accepted tcp:1.1.1.1:443 email: u_probe
$(fmt_ts $((B0 - 30))) from 203.0.113.10:0 accepted tcp:1.1.1.1:443 email: u_probe
$(fmt_ts $((B0 - 50))) from [2404:8000:1027:1::10]:1234 accepted tcp:1.1.1.1:443 email: u_ipv6
$(fmt_ts $((B0 - 45))) from [2404:8000:1027:1::10]:1235 accepted tcp:8.8.8.8:443 email: u_ipv6
$(fmt_ts $((B0 - 30))) from [2404:8000:1027:1::abcd]:2234 accepted tcp:1.1.1.1:443 email: u_ipv6
$(fmt_ts $((B0 - 25))) from [2404:8000:1027:1::abcd]:2235 accepted tcp:8.8.8.8:443 email: u_ipv6
$(fmt_ts $((B0 - 15))) from [2404:8000:1027:1::ef01]:3234 accepted tcp:1.1.1.1:443 email: u_ipv6
$(fmt_ts $((B0 - 10))) from [2404:8000:1027:1::ef01]:3235 accepted tcp:8.8.8.8:443 email: u_ipv6
$(fmt_ts $((B0 - 40))) from 114.10.20.30:0 accepted tcp:1.1.1.1:443 email: u_dual
$(fmt_ts $((B0 - 35))) from 114.10.20.30:0 accepted tcp:8.8.8.8:443 email: u_dual
$(fmt_ts $((B0 - 30))) from [2404:8000:1027:2::1]:0 accepted tcp:1.1.1.1:443 email: u_dual
$(fmt_ts $((B0 - 25))) from [2404:8000:1027:2::2]:0 accepted tcp:8.8.8.8:443 email: u_dual
$(fmt_ts $((B0 - 80))) from 114.122.10.15:0 accepted tcp:1.1.1.1:443 email: u_cgnat
$(fmt_ts $((B0 - 70))) from 114.122.10.15:0 accepted tcp:8.8.8.8:443 email: u_cgnat
$(fmt_ts $((B0 - 30))) from 114.122.10.89:0 accepted tcp:1.1.1.1:443 email: u_cgnat
$(fmt_ts $((B0 - 20))) from 114.122.10.89:0 accepted tcp:8.8.8.8:443 email: u_cgnat
$(fmt_ts $((B0 - 50))) from 202.50.1.1:0 accepted tcp:1.1.1.1:443 email: u_handover
$(fmt_ts $((B0 - 45))) from 202.50.1.1:0 accepted tcp:8.8.8.8:443 email: u_handover
$(fmt_ts $((B0 - 20))) from 182.1.2.1:0 accepted tcp:1.1.1.1:443 email: u_handover
$(fmt_ts $((B0 - 15))) from 182.1.2.1:0 accepted tcp:8.8.8.8:443 email: u_handover
$(fmt_ts $((B0 - 40))) from 202.50.2.1:0 accepted tcp:1.1.1.1:443 email: u_share
$(fmt_ts $((B0 - 35))) from 202.50.2.1:0 accepted tcp:8.8.8.8:443 email: u_share
$(fmt_ts $((B0 - 20))) from 182.1.3.1:0 accepted tcp:1.1.1.1:443 email: u_share
$(fmt_ts $((B0 - 15))) from 182.1.3.1:0 accepted tcp:8.8.8.8:443 email: u_share
EOF

# B0 scan: u_probe, u_ipv6, u_dual, u_cgnat must NOT trigger WARN; u_handover & u_share trigger WARN
run_balanced "$B0"
for clean_u in u_probe u_ipv6 u_dual u_cgnat; do
    if grep -q "^${clean_u} " "$TMP2/limit/warn-vless"; then
        echo "FAIL: ${clean_u} should not trigger WARN in balanced mode" >&2
        cat "$TMP2/limit/warn-vless" >&2
        exit 1
    fi
done
grep -q "^u_handover " "$TMP2/limit/warn-vless" || { echo "FAIL: u_handover should WARN at B0"; exit 1; }
grep -q "^u_share " "$TMP2/limit/warn-vless" || { echo "FAIL: u_share should WARN at B0"; exit 1; }

# Intermediate 1-minute samples (+60, +120, +180, +240):
# - u_handover stays ONLY on 4G (182.1.2.1), then switches back once to Wi-Fi at +270
# - u_share keeps BOTH 202.50.2.1 and 182.1.3.1 active concurrently
for off in 60 120 180 240; do
    t_cur=$((B0 + off))
    cat >> "$LOG2" <<EOF
$(fmt_ts $((t_cur - 20))) from 182.1.2.1:0 accepted tcp:1.1.1.1:443 email: u_handover
$(fmt_ts $((t_cur - 20))) from 202.50.2.1:0 accepted tcp:1.1.1.1:443 email: u_share
$(fmt_ts $((t_cur - 15))) from 182.1.3.1:0 accepted tcp:8.8.8.8:443 email: u_share
EOF
    run_balanced "$t_cur"
done

# At +270 u_handover switches back once to Wi-Fi; at +300 u_share still has both active
cat >> "$LOG2" <<EOF
$(fmt_ts $((B0 + 270))) from 202.50.1.1:0 accepted tcp:1.1.1.1:443 email: u_handover
$(fmt_ts $((B0 + 275))) from 202.50.1.1:0 accepted tcp:8.8.8.8:443 email: u_handover
$(fmt_ts $((B0 + 280))) from 202.50.2.1:0 accepted tcp:1.1.1.1:443 email: u_share
$(fmt_ts $((B0 + 285))) from 202.50.2.1:0 accepted tcp:8.8.8.8:443 email: u_share
$(fmt_ts $((B0 + 285))) from 182.1.3.1:0 accepted tcp:1.1.1.1:443 email: u_share
$(fmt_ts $((B0 + 290))) from 182.1.3.1:0 accepted tcp:8.8.8.8:443 email: u_share
EOF

B_DISABLE_API=0 B_XRAY_BIN="$LIVE_FIXTURE" run_balanced "$((B0 + 300))"

# u_handover MUST NOT be locked and its WARN must be cleared
if ! grep -q '"email": "u_handover"' "$CFG2"; then
    echo "FAIL: u_handover must not be false-locked on network switch" >&2
    exit 1
fi
if grep -q '^u_handover ' "$TMP2/limit/warn-vless"; then
    echo "FAIL: u_handover warn should be cleared" >&2
    exit 1
fi

# Access-log accepts plus stable membership do not prove concurrent activity.
grep -q '"email": "u_share"' "$CFG2" || { echo "FAIL: u_share falsely locked"; exit 1; }
! grep -q '^u_share ' "$TMP2/limit/iplock-vless"
grep -q '^u_share ' "$TMP2/limit/warn-vless"
grep -q ' vless u_share DEFER (live confirmation: per_ip_activity_unverified)$' "$IPLOCK_LOG2"

# Mock statsonlineiplist API test (live OnlineMap source without access.log hits)
MOCK_XRAY="$TMP2/xray-mock"
cat > "$MOCK_XRAY" <<'MOCK'
#!/usr/bin/env python3
import os, sys, json
if sys.argv[1:3] == ["api", "statsonlineiplist"]:
    now_ts = int(os.environ.get("MOCK_NOW", "0"))
    print(json.dumps({
        "users": [
            {
                "email": "u_api",
                "ips": [
                    {"ip": "202.10.1.1", "lastSeen": now_ts - 5},
                    {"ip": "182.20.2.2", "lastSeen": now_ts - 5},
                ]
            }
        ]
    }))
    sys.exit(0)
sys.exit(1)
MOCK
chmod +x "$MOCK_XRAY"

B_API=$((B0 + 600))
B_DISABLE_API=0 B_XRAY_BIN="$MOCK_XRAY" MOCK_NOW="$B_API" run_balanced "$B_API"
grep -q '^u_api ' "$TMP2/limit/warn-vless" || { echo "FAIL: u_api should WARN via statsonlineiplist"; exit 1; }
for off in 60 120 180 240 300; do
    t_cur=$((B_API + off))
    B_DISABLE_API=0 B_XRAY_BIN="$MOCK_XRAY" MOCK_NOW="$t_cur" run_balanced "$t_cur"
done
grep -q '"email": "u_api"' "$CFG2" || { echo "FAIL: OnlineMap-only u_api falsely locked"; exit 1; }
! grep -q '^u_api ' "$TMP2/limit/iplock-vless"
grep -q '^u_api ' "$TMP2/limit/warn-vless"
grep -q ' vless u_api DEFER (live confirmation: per_ip_activity_unverified)$' "$IPLOCK_LOG2"

# Wiring assertions
grep -Fq 'update_local_script "xray-iplock.sh" "/usr/bin/xray-iplock"' "$ROOT/update.sh"
grep -Fq '/etc/cron.d/xray-iplock' "$ROOT/update.sh"
grep -Fq 'echo "5" > /etc/xray/autolock-duration.conf' "$ROOT/update.sh"
grep -Fq 'echo "balanced" > /etc/xray/autolock-mode.conf' "$ROOT/update.sh"
grep -Fq 'statsUserOnline' "$ROOT/update.sh"
grep -Fq '"statsUserOnline": true' "$ROOT/ins-xray.sh"
grep -Fq '2400:cb00::/32 1;' "$ROOT/ins-xray.sh"
grep -Fq '2400:cb00::/32 1;' "$ROOT/update.sh"
grep -Fq 'download_or_copy "xray-iplock.sh" "/usr/bin/xray-iplock"' "$ROOT/setup.sh"
grep -Fq '/etc/cron.d/xray-iplock' "$ROOT/setup.sh"
grep -Fq 'echo "balanced" > /etc/xray/autolock-mode.conf' "$ROOT/setup.sh"
grep -Fq 'autolock-mode.conf' "$ROOT/xray-account-detail.sh"
for m in menu-vmess.sh menu-vless.sh menu-trojan.sh; do
    grep -Fq 'xray_autolock_menu' "$ROOT/$m"
done

echo 'PASS: xray-iplock suspicion defers without per-IP activity; warnings, auto-unlock, quota locks and network grace preserved'
