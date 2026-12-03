#!/bin/bash
# API Module: SlowDNS Status (All-in-One: SSH + VMess + VLess)
# Args: user

ACCOUNT_EXPIRY_LIB="${ACCOUNT_EXPIRY_LIB:-/usr/lib/account-expiry.sh}"
if [[ ! -r "$ACCOUNT_EXPIRY_LIB" ]]; then
    ACCOUNT_EXPIRY_LIB="$(dirname "${BASH_SOURCE[0]}")/../account-expiry.sh"
fi
. "$ACCOUNT_EXPIRY_LIB" || exit 1

user="$1"

if [[ -z "$user" ]]; then
  echo '{"status": "error", "message": "Missing required arguments"}'
  exit 1
fi

# Check if user exists
if ! id "$user" >/dev/null 2>&1; then
  echo '{"status": "error", "message": "User not found"}'
  exit 1
fi

# Check Lock Status
status_output=$(passwd -S "$user" 2>/dev/null | awk '{print $2}')
if [[ "$status_output" == "L" ]]; then
    status_account="LOCKED"
else
    status_account="UNLOCKED"
fi

# Get IP limit from /etc/ssh/limit-user.conf
limit_file="/etc/ssh/limit-user.conf"
iplimit=$(awk -v u="$user" '$1==u {print $2}' "$limit_file" 2>/dev/null)
if [[ -z "$iplimit" ]]; then
    iplimit="0" # No limit or default
fi

# Get expiry from /etc/expired-users.db (ssh protocol row)
fallback=$(LC_ALL=C chage -l "$user" | awk -F': ' '/Account expires/{print $2}')
if exp_timestamp=$(account_expiry_lookup "$user" ssh "$fallback"); then
    exp_date=$(date -d "@$exp_timestamp" +%F)
else
    exp_date="unknown"
    [[ "$fallback" == *never* ]] && exp_date="never"
fi

# Check Xray UUID registration (all-in-one)
uuid=""
vmess_registered=false
vless_registered=false
if [ -f /etc/xray/config.json ]; then
    uuid=$(sed -n "/#vms $user /,/^ *},{/p" /etc/xray/config.json | grep -o '"id": *"[0-9a-f-]*"' | head -1 | cut -d'"' -f4)
    grep -q "#vms $user " /etc/xray/config.json && vmess_registered=true
    grep -q "#vls $user " /etc/xray/config.json && vless_registered=true
fi

account_expiry_status_fields "$user" ssh "$exp_date"

# JSON Response
cat <<EOF
{
  "status": "success",
  "data": {
    "protocol": "slowdns",
    "username": "$user",
    "status_account": "$status_account",
    "ip_limit": "$iplimit",
    "expired": "$exp_date",
    $EXPIRY_JSON,
    "uuid": "$uuid",
    "vmess_registered": $vmess_registered,
    "vless_registered": $vless_registered
  }
}
EOF
