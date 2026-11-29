#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HELPER="$ROOT/xray-account-detail.sh"
XP="$ROOT/xp.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/limit" "$TMP/xray"
CFG="$TMP/xray/config.json"
EXP_DB="$TMP/expired-users.db"
TRASH_DB="$TMP/expired-users-trash.db"

cat > "$CFG" <<'EOF'
{
  "inbounds": [
    {
      "port": 10002,
      "protocol": "vmess",
      "settings": {
        "clients": [
          {
            "id": "base"
#vmess
#vms ActiveVM 2027-01-01
},{"id": "11111111-1111-1111-1111-111111111111","alterId": 0,"email": "ActiveVM"
#vmessgrpc
#vmsg ActiveVM 2027-01-01
},{"id": "11111111-1111-1111-1111-111111111111","alterId": 0,"email": "ActiveVM"
          }
        ]
      }
    }
  ]
}
EOF

printf 'ActiveVM 11111111-1111-1111-1111-111111111111 2027-01-01 200 1\n' > "$TMP/limit/vmess"
printf 'HeraBlkSg1VM412 c25e4967-ddf1-4ab7-92c9-68c235443914 2026-10-05 200 0\n' > "$TMP/limit/lock-vmess"
printf 'IpLockedVM 22222222-2222-2222-2222-222222222222 2027-01-05 1795965241\n' > "$TMP/limit/iplock-vmess"
printf 'HeraBlkSg1VM412 214792620269 0\n' > "$TMP/limit/usage-vmess"
printf 'IpLockedVM 1\n' > "$TMP/limit/ip-vmess"
: > "$TMP/limit/vless"
: > "$TMP/limit/trojan"
: > "$TMP/limit/lock-vless"
: > "$TMP/limit/lock-trojan"
: > "$TMP/limit/iplock-vless"
: > "$TMP/limit/iplock-trojan"
: > "$EXP_DB"
: > "$TRASH_DB"

# 1. Status table must distinguish Quota lock vs IP lock while still matching LOCKED
TABLE=$(bash -c '. "$1"; xray_list_accounts_table vmess "$2" "$3" "$4"' _ "$HELPER" "$CFG" "$TMP/limit" "$EXP_DB")
echo "$TABLE" | grep -Eq 'HeraBlkSg1VM412[[:space:]]+05 Oct 26[[:space:]]+LOCKED \(Quota\)'
echo "$TABLE" | grep -Eq 'IpLockedVM[[:space:]]+05 Jan 27[[:space:]]+LOCKED \(IP\)'
echo "$TABLE" | grep -Eq 'ActiveVM[[:space:]]+01 Jan 27[[:space:]]+UNLOCKED'

# 2. Deletable account listing must include active + quota-locked + ip-locked accounts
DEL_LIST=$(bash -c '. "$1"; xray_list_deletable_accounts vmess "$2" "$3"' _ "$HELPER" "$CFG" "$TMP/limit")
echo "$DEL_LIST" | grep -Fq 'ActiveVM|2027-01-01|ACTIVE'
echo "$DEL_LIST" | grep -Fq 'HeraBlkSg1VM412|2026-10-05|LOCKED-QUOTA'
echo "$DEL_LIST" | grep -Fq 'IpLockedVM|2027-01-05|LOCKED-IP'

# 3. Menus must wire xray_list_deletable_accounts so locked users appear in Delete Account
for m in menu-vmess.sh menu-vless.sh menu-trojan.sh; do
    grep -Fq 'xray_list_deletable_accounts' "$ROOT/$m"
done

# 4. xp.sh must clean up orphan expired Xray accounts (even when locked & missing from expired-users.db)
mkdir -p "$TMP/bin"
cat > "$TMP/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TMP/bin/systemctl"

PATH="$TMP/bin:$PATH" \
EXP_DB="$EXP_DB" \
TRASH_DB="$TRASH_DB" \
XRAY_DIR="$TMP/xray" \
XRAY_CONFIG="$CFG" \
XRAY_LIMIT_DIR="$TMP/limit" \
SSH_LIMIT_FILE="$TMP/ssh-limit.conf" \
bash "$XP" >/dev/null

if grep -q '^HeraBlkSg1VM412 ' "$TMP/limit/lock-vmess"; then
    echo "FAIL: orphan expired locked account HeraBlkSg1VM412 was not cleaned by xp.sh" >&2
    exit 1
fi
if grep -q '^HeraBlkSg1VM412 ' "$TMP/limit/usage-vmess"; then
    echo "FAIL: usage-vmess entry for HeraBlkSg1VM412 was not cleaned by xp.sh" >&2
    exit 1
fi
grep -q '^HeraBlkSg1VM412 vmess ' "$TRASH_DB"

# Non-expired locked account must NOT be deleted by xp.sh
grep -q '^IpLockedVM ' "$TMP/limit/iplock-vmess"

echo "PASS: locked accounts appear in delete list and orphan expired Xray accounts are cleaned by xp.sh"
