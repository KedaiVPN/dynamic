#!/bin/bash
# API Module: SlowDNS Renew (All-in-One: SSH + VMess + VLess)
# Args: user add_days quota iplimit

ACCOUNT_EXPIRY_LIB="${ACCOUNT_EXPIRY_LIB:-/usr/lib/account-expiry.sh}"
if [[ ! -r "$ACCOUNT_EXPIRY_LIB" ]]; then
    ACCOUNT_EXPIRY_LIB="$(dirname "${BASH_SOURCE[0]}")/../account-expiry.sh"
fi
. "$ACCOUNT_EXPIRY_LIB" || exit 1

SLOWDNS_ACCOUNT_LOCK_LIB="${SLOWDNS_ACCOUNT_LOCK_LIB:-/usr/lib/slowdns-account-lock.sh}"
if [[ ! -r "$SLOWDNS_ACCOUNT_LOCK_LIB" ]]; then
    SLOWDNS_ACCOUNT_LOCK_LIB="$(dirname "${BASH_SOURCE[0]}")/../slowdns-account-lock.sh"
fi
. "$SLOWDNS_ACCOUNT_LOCK_LIB" || exit 1
SLOWDNS_ACCOUNT_LOCK_CLI="${SLOWDNS_ACCOUNT_LOCK_CLI:-/usr/lib/slowdns-account-lock.py}"
if [[ ! -r "$SLOWDNS_ACCOUNT_LOCK_CLI" ]]; then
    SLOWDNS_ACCOUNT_LOCK_CLI="$(dirname "${BASH_SOURCE[0]}")/../slowdns-account-lock.py"
fi

user="$1"
add_days=$(echo "$2" | tr -d '\r\n')

STATUS_NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"
if [ -f "$STATUS_NOTIF_LIB" ]; then
    . "$STATUS_NOTIF_LIB"
fi
quota="$3"
iplimit="$4"

if [[ -z "$user" || -z "$add_days" ]]; then
  echo '{"status": "error", "message": "Missing required arguments"}'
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

# A locked package must not be revived or have its restoration metadata changed.
if python3 "$SLOWDNS_ACCOUNT_LOCK_CLI" is-locked "$user" >/dev/null 2>&1; then
    echo '{"status":"error","message":"SlowDNS package is locked; retry after safe unlock"}'
    exit 1
fi
known_package=0
package_uuid=""
if slowdns_is_package "$user" >/dev/null 2>&1; then
    known_package=1
    package_uuid=$(awk -v u="$user" '$1==u {print $2; exit}' /etc/xray/limit/vmess)
    if [[ -z "$package_uuid" ]]; then
        echo '{"status":"error","message":"Registered SlowDNS identity is incomplete"}'
        exit 1
    fi
elif [[ -e "${SLOWDNS_ACCOUNTS_DIR:-/etc/slowdns/accounts}/$user.json" ||
        -e "${SLOWDNS_LOCK_STATE_DIR:-/var/lib/slowdns/account-locks}/$user.json" ]]; then
    # An existing but unverifiable identity is not a legacy/unregistered user.
    echo '{"status":"error","message":"SlowDNS package metadata is unsafe or stale"}'
    exit 1
fi

if ! id "$user" >/dev/null 2>&1; then
  echo '{"status": "error", "message": "User does not exist"}'
  exit 1
fi

protocol="ssh"
fallback=$(LC_ALL=C chage -l "$user" | grep "Account expires" | cut -d: -f2)
current_exp_sec=$(account_expiry_lookup "$user" "$protocol" "$fallback") || current_exp_sec=0
if ! new_exp_sec=$(account_expiry_target "$add_days" "$current_exp_sec"); then
    echo '{"status":"error","message":"Invalid renewal date or duration"}'
    exit 1
fi
account_expiry_fields "$new_exp_sec" || exit 1
new_exp_date="$EXPIRY_DATE"
new_exp_display="$new_exp_date"

# Update System Expiry
was_locked=$(passwd -S "$user" 2>/dev/null | awk '{print $2}')
if ! usermod -e "$EXPIRY_OS_DATE" "$user" >/dev/null 2>&1; then
  echo '{"status":"error","message":"Failed to update system expiry"}'
  exit 1
fi
# Package renewal does not override SSH/quota/admin locks.
if [[ "$known_package" == 0 ]]; then
    passwd -u "$user" >/dev/null 2>&1
fi
if [[ "$was_locked" == "L" && "$known_package" == 0 ]]; then
  rm -f "/tmp/lock-$user" "/run/ssh-autokill/$user.unlock" "/run/ssh-autokill/$user.warn" 2>/dev/null || true
  echo "$(date '+%Y-%m-%d %H:%M:%S') - $user - UNLOCKED (renewed)" >> /root/log-limit.txt 2>/dev/null || true
  if declare -F send_account_status_notif >/dev/null 2>&1; then
    send_account_status_notif "slowdns" "$user" "unlocked" "renewed" "{\"previous_lock\":\"multi_ip\"}"
  fi
fi

# 2. Update Database for all 3 protocols
if ! account_expiry_store "$user" "$new_exp_sec" ssh vmess vless; then
  echo '{"status":"error","message":"Failed to save expiry database"}'
  exit 1
fi

# 3. Update Xray config markers (#vms / #vls)
if [ -f /etc/xray/config.json ]; then
    for marker in vms vmsg vls vlsg; do
        sed -i "s/^ *#$marker $user .*/#$marker $user $new_exp_date/" /etc/xray/config.json || exit 1
    done
fi

# 4. Update Xray limit files
for proto in vmess vless; do
    for prefix in '' lock- iplock-; do
        limit_f="/etc/xray/limit/${prefix}${proto}"
        if [ -f "$limit_f" ]; then
            sed -i "s/^$user \([^ ]*\) [^ ]*/$user \1 $new_exp_date/" "$limit_f" || exit 1
        fi
    done
done

# Never backfill legacy accounts from their username or existing protocol rows.
if [[ "$known_package" == 1 ]] &&
   ! slowdns_register_package "$user" "$package_uuid" "$new_exp_sec" >/dev/null; then
    echo '{"status":"error","message":"Failed to refresh SlowDNS package registration"}'
    exit 1
fi

cat <<EOF
{
  "status": "success",
  "message": "Account renewed successfully",
  "data": {
    "expired": "$new_exp_display",
    $EXPIRY_JSON
  }
}
EOF
