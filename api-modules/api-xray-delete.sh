#!/bin/bash
# API Module: Xray Delete
# Args: protocol user

protocol="$1"
user="$2"

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

if [[ -z "$protocol" || -z "$user" ]]; then
  echo '{"status": "error", "message": "Missing arguments"}'
  exit 1
fi

# Remove from Config
case $protocol in
    vmess)
        sed -i "/^ *#vms $user /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *#vmsg $user /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *### $user /,/^ *},{/d" /etc/xray/config.json
        ;;
    vless)
        sed -i "/^ *#vls $user /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *#vlsg $user /,/^ *},{/d" /etc/xray/config.json
        ;;
    trojan)
        sed -i "/^ *#tr $user /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *#trg $user /,/^ *},{/d" /etc/xray/config.json
        ;;
esac

# Remove from DB and Limit
sed -i "/^$user $protocol /d" /etc/expired-users.db
sed -i "/^$user /d" "/etc/xray/limit/$protocol" "/etc/xray/limit/lock-$protocol" "/etc/xray/limit/ip-$protocol" "/etc/xray/limit/iplock-$protocol" "/etc/xray/limit/warn-$protocol" "/etc/xray/limit/lastunlock-$protocol" "/etc/xray/limit/usage-$protocol" 2>/dev/null || true

if declare -F xray_sync_user_remove >/dev/null 2>&1; then
    xray_sync_user_remove "$protocol" "$user"
else
    systemctl restart xray >/dev/null 2>&1
fi

cat <<EOF
{
  "status": "success",
  "message": "Account deleted successfully"
}
EOF
