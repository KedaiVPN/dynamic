#!/bin/bash
# API Module: SlowDNS Delete (All-in-One: SSH + VMess + VLess)
# Args: user

SLOWDNS_ACCOUNT_LOCK_CLI="${SLOWDNS_ACCOUNT_LOCK_CLI:-/usr/lib/slowdns-account-lock.py}"
if [[ ! -r "$SLOWDNS_ACCOUNT_LOCK_CLI" ]]; then
    SLOWDNS_ACCOUNT_LOCK_CLI="$(dirname "${BASH_SOURCE[0]}")/../slowdns-account-lock.py"
fi

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

user="$1"

if [[ -z "$user" ]]; then
  echo '{"status": "error", "message": "Missing username"}'
  exit 1
fi

if [[ ! "$user" =~ ^[a-zA-Z0-9_]{1,32}$ ]]; then
    echo '{"status":"error","message":"Invalid username"}'
    exit 1
fi

# Serialize mutation and registration with the package/Xray collector lock.
if ! { exec 9>"${XRAY_IPLOCK_RUN_LOCK:-/run/xray-iplock.lock}"; } || ! flock -n 9; then
    echo '{"status":"error","message":"SlowDNS account lifecycle is busy"}'
    exit 1
fi
export SLOWDNS_XRAY_LOCK_FD=9

if ! id "$user" >/dev/null 2>&1; then
  echo '{"status": "error", "message": "User does not exist"}'
  exit 1
fi

# 1. Kill active sessions & Delete Linux System User
loginctl terminate-user "$user" >/dev/null 2>&1 || true
for _pid in $(ps -u "$user" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
sleep 0.3
if ! userdel -f "$user" >/dev/null 2>&1; then
  echo '{"status": "error", "message": "Failed to delete system user"}'
  exit 1
fi

# 2. Remove SSH records
sed -i "/^$user ssh /d" /etc/expired-users.db
sed -i "/^$user /d" /etc/ssh/limit-user.conf
rm -f "/tmp/lock-$user" "/run/ssh-autokill/$user.unlock" "/run/ssh-autokill/$user.warn" 2>/dev/null || true

# 3. Remove Xray VMess & VLess client blocks (same markers as terminal del-slowdns.sh)
if [ -f /etc/xray/config.json ]; then
    sed -i "/^ *#vms $user /,/^ *},{/d" /etc/xray/config.json
    sed -i "/^ *#vls $user /,/^ *},{/d" /etc/xray/config.json || exit 1
    sed -i "/^ *#vmsg $user /,/^ *},{/d" /etc/xray/config.json || exit 1
    sed -i "/^ *#vlsg $user /,/^ *},{/d" /etc/xray/config.json || exit 1

    sed -i "/^$user vmess /d" /etc/expired-users.db
    sed -i "/^$user vless /d" /etc/expired-users.db
    sed -i "/^$user /d" "/etc/xray/limit/vmess" "/etc/xray/limit/lock-vmess" "/etc/xray/limit/ip-vmess" "/etc/xray/limit/iplock-vmess" "/etc/xray/limit/warn-vmess" "/etc/xray/limit/lastunlock-vmess" "/etc/xray/limit/usage-vmess" 2>/dev/null || true
    sed -i "/^$user /d" "/etc/xray/limit/vless" "/etc/xray/limit/lock-vless" "/etc/xray/limit/ip-vless" "/etc/xray/limit/iplock-vless" "/etc/xray/limit/warn-vless" "/etc/xray/limit/lastunlock-vless" "/etc/xray/limit/usage-vless" 2>/dev/null || true

    if declare -F xray_sync_slowdns_remove >/dev/null 2>&1; then
        xray_sync_slowdns_remove "$user"
    else
        systemctl restart xray >/dev/null 2>&1 || true
    fi
fi

# Verify deletion before discarding identity and pending package restoration.
if id "$user" >/dev/null 2>&1; then
    echo '{"status":"error","message":"System user still exists"}'
    exit 1
fi
sed -i "/^$user \(ssh\|vmess\|vless\) /d" /etc/expired-users.db || exit 1
for proto in vmess vless; do
    for prefix in '' lock- ip- iplock- warn- lastunlock- usage-; do
        file="/etc/xray/limit/${prefix}${proto}"
        [[ ! -f "$file" ]] || sed -i "/^$user /d" "$file" || exit 1
    done
    for marker in vms vmsg vls vlsg; do
        if [[ -f /etc/xray/config.json ]] && grep -Eq "^ *#$marker $user " /etc/xray/config.json; then
            echo '{"status":"error","message":"Xray identity still exists"}'
            exit 1
        fi
    done
 done
if ! python3 "$SLOWDNS_ACCOUNT_LOCK_CLI" forget "$user" >/dev/null; then
    echo '{"status":"error","message":"Failed to forget deleted SlowDNS package"}'
    exit 1
fi

cat <<EOF
{
  "status": "success",
  "message": "Account deleted successfully"
}
EOF
