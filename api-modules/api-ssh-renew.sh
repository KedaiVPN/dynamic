#!/bin/bash
# API Module: SSH Renew
# Args: user add_days quota iplimit

ACCOUNT_EXPIRY_LIB="${ACCOUNT_EXPIRY_LIB:-/usr/lib/account-expiry.sh}"
if [[ ! -r "$ACCOUNT_EXPIRY_LIB" ]]; then
    ACCOUNT_EXPIRY_LIB="$(dirname "${BASH_SOURCE[0]}")/../account-expiry.sh"
fi
. "$ACCOUNT_EXPIRY_LIB" || exit 1

user="$1"
add_days=$(echo "$2" | tr -d '\r\n')
quota="$3"
iplimit="$4"

STATUS_NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"
if [ -f "$STATUS_NOTIF_LIB" ]; then
    . "$STATUS_NOTIF_LIB"
fi

if [[ -z "$user" || -z "$add_days" ]]; then
  echo '{"status": "error", "message": "Missing required arguments"}'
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
passwd -u "$user" >/dev/null 2>&1
if [[ "$was_locked" == "L" ]]; then
  rm -f "/tmp/lock-$user" "/run/ssh-autokill/$user.unlock" "/run/ssh-autokill/$user.warn" 2>/dev/null || true
  echo "$(date '+%Y-%m-%d %H:%M:%S') - $user - UNLOCKED (renewed)" >> /root/log-limit.txt 2>/dev/null || true
  if declare -F send_account_status_notif >/dev/null 2>&1; then
    send_account_status_notif "ssh" "$user" "unlocked" "renewed" "{\"previous_lock\":\"multi_ip\"}"
  fi
fi

# Update Database
if ! account_expiry_store "$user" "$new_exp_sec" ssh; then
  echo '{"status":"error","message":"Failed to save expiry database"}'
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
