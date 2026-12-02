#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HELPER="$ROOT/xray-account-detail.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/limit"

for f in xray-account-detail.sh menu-vmess.sh menu-vless.sh menu-trojan.sh; do
    bash -n "$ROOT/$f"
done

# 1. Config & limit fixtures (active + locked + fallback-only)
cat > "$TMP/config.json" <<'EOF'
#vms alice 2026-12-27
},{"id": "11111111-1111-1111-1111-111111111111","alterId": 0,"email": "alice"
#vmsg alice 2026-12-27
},{"id": "11111111-1111-1111-1111-111111111111","alterId": 0,"email": "alice"
#vms legacy 2030-01-05
},{"id": "55555555-5555-5555-5555-555555555555","alterId": 0,"email": "legacy"
#vls bob 2026-12-28
},{"id": "22222222-2222-2222-2222-222222222222","email": "bob"
#tr carol 2026-12-29
},{"password": "33333333-3333-3333-3333-333333333333","email": "carol"
EOF

printf 'alice 11111111-1111-1111-1111-111111111111 2026-12-27 50 2\n' > "$TMP/limit/vmess"
printf 'lockedv 44444444-4444-4444-4444-444444444444 2026-12-30 80 5\n' > "$TMP/limit/lock-vmess"
printf 'bob 22222222-2222-2222-2222-222222222222 2026-12-28 60 3\n' > "$TMP/limit/vless"
printf 'carol 33333333-3333-3333-3333-333333333333 2026-12-29 70 4\n' > "$TMP/limit/trojan"
: > "$TMP/limit/lock-vless"
: > "$TMP/limit/lock-trojan"

# Timestamps matching local time formatting
TS_ALICE=$(date -d "2026-12-27 09:16:00" +%s)
TS_LOCKED=$(date -d "2026-12-30 21:45:00" +%s)
TS_BOB=$(date -d "2026-12-28 14:05:00" +%s)
TS_CAROL=$(date -d "2026-12-29 23:59:00" +%s)

cat > "$TMP/expired-users.db" <<EOF
alice vmess $TS_ALICE
lockedv vmess $TS_LOCKED
bob vless $TS_BOB
carol trojan $TS_CAROL
EOF

# 2. Test DETAIL_EXP_DISPLAY includes HH:MM when in expired-users.db and date fallback otherwise
EXP_ALICE=$(bash -c '. "$1"; xray_account_detail_lookup vmess alice "$2" "$3" "$4"; printf "%s\n" "$DETAIL_EXP_DISPLAY"' _ "$HELPER" "$TMP/config.json" "$TMP/limit" "$TMP/expired-users.db")
[[ "$EXP_ALICE" == "27 Dec 26 09:16" ]] || { echo "FAIL: alice exp '$EXP_ALICE'"; exit 1; }

EXP_LEGACY=$(bash -c '. "$1"; xray_account_detail_lookup vmess legacy "$2" "$3" "$4"; printf "%s\n" "$DETAIL_EXP_DISPLAY"' _ "$HELPER" "$TMP/config.json" "$TMP/limit" "$TMP/expired-users.db")
[[ "$EXP_LEGACY" == "05 Jan 30" ]] || { echo "FAIL: legacy exp '$EXP_LEGACY'"; exit 1; }

# 3. Test xray_list_accounts_table output matches MEMBER SSH style (EXP DATE + HH:MM + STATUS + count)
TABLE_VMESS=$(bash -c '. "$1"; xray_list_accounts_table vmess "$2" "$3" "$4"' _ "$HELPER" "$TMP/config.json" "$TMP/limit" "$TMP/expired-users.db")
echo "$TABLE_VMESS" | grep -Fq 'USERNAME          EXP DATE          STATUS'
echo "$TABLE_VMESS" | grep -Eq 'lockedv[[:space:]]+30 Dec 26 21:45[[:space:]]+LOCKED'
echo "$TABLE_VMESS" | grep -Eq 'alice[[:space:]]+27 Dec 26 09:16[[:space:]]+UNLOCKED'
echo "$TABLE_VMESS" | grep -Eq 'legacy[[:space:]]+05 Jan 30[[:space:]]+UNLOCKED'
echo "$TABLE_VMESS" | grep -Fq 'Account number: 3 user'

# Check empty lock_file handling for vless (verifies awk FNR==NR trap is avoided)
TABLE_VLESS=$(bash -c '. "$1"; xray_list_accounts_table vless "$2" "$3" "$4"' _ "$HELPER" "$TMP/config.json" "$TMP/limit" "$TMP/expired-users.db")
echo "$TABLE_VLESS" | grep -Eq 'bob[[:space:]]+28 Dec 26 14:05[[:space:]]+UNLOCKED'
echo "$TABLE_VLESS" | grep -Fq 'Account number: 1 user'

# 4. Test xray_check_user_logins parses all Xray log formats, classifies 1 HP vs 2+ HP, and reads LIVE API
NOW_EPOCH=$(date -d "2026-11-29 20:30:00" +%s)
cat >> "$TMP/config.json" <<'EOF'
#vms dual 2030-01-06
},{"id": "66666666-6666-6666-6666-666666666666","alterId": 0,"email": "dual"
EOF
printf 'dual 66666666-6666-6666-6666-666666666666 2030-01-06 200 1\n' >> "$TMP/limit/vmess"
printf 'bob %s\n' "$((NOW_EPOCH - 60))" > "$TMP/limit/warn-vless"

cat > "$TMP/access.log" <<'EOF'
2026/11/29 20:10:00 from 9.9.9.9:0 accepted tcp:1.1.1.1:443 email: alice
2026/11/29 20:28:00 from 103.253.245.46:0 accepted tcp:1.1.1.1:443 email: alice
2026/11/29 20:28:38.507192 114.122.80.12:0 accepted tcp:8.8.8.8:443 email: alice
2026/11/29 20:28:20.111222 from tcp:[::ffff:180.244.1.10]:51234 accepted tcp:8.8.8.8:443 email: legacy
2026/11/29 20:28:40.123456 from tcp:[::ffff:180.244.1.25]:51235 accepted tcp:8.8.8.8:443 email: legacy
2026/11/29 20:28:42.000123 140.213.100.133:0 accepted tcp:8.8.8.8:443 email: dual
2026/11/29 20:28:44.000456 [2400:9800:12:e07:18ed:51f9:f11:c370]:0 accepted tcp:8.8.8.8:443 email: dual
2026/11/29 20:28:45 from 1.2.3.4:0 rejected proxy/vmess/encoding: invalid user
2026/11/29 20:29:00.999001 103.253.245.46:0 accepted tcp:8.8.8.8:443 email: bob
2026/11/29 20:29:10 from 127.0.0.1:0 accepted tcp:8.8.8.8:443 email: carol
2026/11/29 20:29:15.333444 202.165.46.4:0 accepted tcp:8.8.8.8:443 email: carol
EOF

# Mock xray binary returning statsonlineiplist -all
cat > "$TMP/mock-xray" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == "api" && "\$2" == "statsonlineiplist" ]]; then
    cat <<JSON
{
  "users": [
    {"email": "alice", "ips": [{"ip": "103.253.245.46", "lastSeen": $((NOW_EPOCH - 10))}, {"ip": "114.122.80.12", "lastSeen": $((NOW_EPOCH - 5))}]},
    {"email": "dual", "ips": [{"ip": "140.213.100.133", "lastSeen": $((NOW_EPOCH - 15))}, {"ip": "[2400:9800:12:e07:18ed:51f9:f11:c370]", "lastSeen": $((NOW_EPOCH - 12))}]}
  ]
}
JSON
    exit 0
fi
exit 1
EOF
chmod +x "$TMP/mock-xray"

strip_ansi() { sed -r 's/\x1B\[[0-9;]*[mK]//g'; }

CHK_VMESS=$(XRAY_BINARY="$TMP/mock-xray" XRAY_AUTOLOCK_MODE_FILE="$TMP/no-mode" bash -c '. "$1"; xray_check_user_logins vmess "$2" "$3" 300 "$4" "$5"' _ "$HELPER" "$TMP/config.json" "$TMP/access.log" "$NOW_EPOCH" "$TMP/limit" | strip_ansi)
echo "$CHK_VMESS" | grep -Fq 'Username         | Est HP    | Pola & Status'
echo "$CHK_VMESS" | grep -Fq 'LIVE: ON (90s)'
echo "$CHK_VMESS" | grep -Eq 'alice[[:space:]]+\|[[:space:]]+~2/2 HP[[:space:]]+\|[[:space:]]+MULTI-NET[[:space:]]+\[SAFE\]'
echo "$CHK_VMESS" | grep -Fq '103.253.245.46'
echo "$CHK_VMESS" | grep -Fq '[LIVE]'
echo "$CHK_VMESS" | grep -Fq '114.122.80.12'
echo "$CHK_VMESS" | grep -Eq 'legacy[[:space:]]+\|[[:space:]]+~1/UNL HP[[:space:]]+\|[[:space:]]+CGNAT /24[[:space:]]+\[SAFE\]'
echo "$CHK_VMESS" | grep -Fq '180.244.1.10'
echo "$CHK_VMESS" | grep -Fq '180.244.1.25'
echo "$CHK_VMESS" | grep -Eq 'dual[[:space:]]+\|[[:space:]]+~1/1 HP[[:space:]]+\|[[:space:]]+DUAL-STACK[[:space:]]+\[SAFE\]'
echo "$CHK_VMESS" | grep -Fq '2400:9800:12:e07:18ed:51f9:f11:c370'
! echo "$CHK_VMESS" | grep -Fq '9.9.9.9'
! echo "$CHK_VMESS" | grep -Fq '1.2.3.4'
! echo "$CHK_VMESS" | grep -Fq 'bob'
! echo "$CHK_VMESS" | grep -Fq 'carol'

CHK_VLESS=$(XRAY_DISABLE_ONLINE_API=1 bash -c '. "$1"; xray_check_user_logins vless "$2" "$3" 300 "$4" "$5"' _ "$HELPER" "$TMP/config.json" "$TMP/access.log" "$NOW_EPOCH" "$TMP/limit" | strip_ansi)
echo "$CHK_VLESS" | grep -Fq 'LIVE: OFF (LOG)'
echo "$CHK_VLESS" | grep -Eq 'bob[[:space:]]+\|[[:space:]]+~1/3 HP[[:space:]]+\|[[:space:]]+SINGLE[[:space:]]+\[WARN 1/2\]'
echo "$CHK_VLESS" | grep -Fq '103.253.245.46'
! echo "$CHK_VLESS" | grep -Fq 'alice'

CHK_TROJAN=$(XRAY_DISABLE_ONLINE_API=1 bash -c '. "$1"; xray_check_user_logins trojan "$2" "$3" 300 "$4" "$5"' _ "$HELPER" "$TMP/config.json" "$TMP/access.log" "$NOW_EPOCH" "$TMP/limit" | strip_ansi)
echo "$CHK_TROJAN" | grep -Eq 'carol[[:space:]]+\|[[:space:]]+~1/4 HP[[:space:]]+\|[[:space:]]+SINGLE[[:space:]]+\[SAFE\]'
echo "$CHK_TROJAN" | grep -Fq '202.165.46.4'
! echo "$CHK_TROJAN" | grep -Fq '127.0.0.1'

# Empty state
CHK_EMPTY=$(XRAY_DISABLE_ONLINE_API=1 bash -c '. "$1"; xray_check_user_logins trojan "$2" "$3" 300 "$4" "$5"' _ "$HELPER" "$TMP/config.json" "$TMP/missing.log" "$NOW_EPOCH" "$TMP/limit" | strip_ansi)
echo "$CHK_EMPTY" | grep -Fq 'No active Trojan user login'

# 5. Verify menus wire the shared helpers and renew updates expired-users.db
for m in menu-vmess.sh menu-vless.sh menu-trojan.sh; do
    grep -Fq 'xray_check_user_logins' "$ROOT/$m"
    grep -Fq 'xray_list_accounts_table' "$ROOT/$m"
    grep -Fq 'DETAIL_EXP_DISPLAY' "$ROOT/$m"
    grep -Fq '/etc/expired-users.db' "$ROOT/$m"
done

echo "PASS: Xray detail table (with expiry time) and active user IP check"
