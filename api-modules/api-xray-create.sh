#!/bin/bash
# API Module: Xray Create
# Args: protocol user exp_days quota iplimit
# Protocol: vmess, vless, trojan

. /usr/lib/xray-paths.sh

ACCOUNT_EXPIRY_LIB="${ACCOUNT_EXPIRY_LIB:-/usr/lib/account-expiry.sh}"
if [[ ! -r "$ACCOUNT_EXPIRY_LIB" ]]; then
    ACCOUNT_EXPIRY_LIB="$(dirname "${BASH_SOURCE[0]}")/../account-expiry.sh"
fi
. "$ACCOUNT_EXPIRY_LIB" || exit 1

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

protocol="$1"
raw_user="$2"
exp_days=$(echo "$3" | tr -d '\r\n')
quota="$4"
iplimit="$5"

if [[ -z "$protocol" || -z "$raw_user" || -z "$exp_days" ]]; then
  echo '{"status": "error", "message": "Missing required arguments"}'
  exit 1
fi

# Apply Format: User(PROTOCOL)(3 Random Digits)
# Changed to numeric only 0-9
rand_suffix=$(head /dev/urandom | tr -dc 0-9 | head -c 3)

case $protocol in
  vmess)
    user="${raw_user}VM${rand_suffix}"
    ;;
  vless)
    user="${raw_user}VL${rand_suffix}"
    ;;
  trojan)
    user="${raw_user}TR${rand_suffix}"
    ;;
  *)
    echo '{"status": "error", "message": "Invalid protocol"}'
    exit 1
    ;;
esac

# Check if user exists
if grep -q "\"email\": \"$user\"" /etc/xray/config.json; then
  echo '{"status": "error", "message": "User already exists"}'
  exit 1
fi

# Generate UUID
uuid=$(cat /proc/sys/kernel/random/uuid)

# Parse Expiry (supports days, date string, and unix timestamp)
now=$(date +%s)
if [[ "$exp_days" =~ ^[0-9]+$ ]]; then
  if [ ${#exp_days} -ge 10 ]; then
    # Unix timestamp
    if [ ${#exp_days} -eq 13 ]; then
      # milliseconds
      exp_timestamp=$((exp_days / 1000))
    else
      # seconds
      exp_timestamp=$exp_days
    fi
    exp_date=$(date -d "@$exp_timestamp" +"%Y-%m-%d" 2>/dev/null)
  else
    # Number of days
    exp_date=$(date -d "+${exp_days} days" +"%Y-%m-%d" 2>/dev/null)
    exp_timestamp=$((now + exp_days * 86400))
  fi
else
  # Date string
  exp_timestamp=$(date -d "$exp_days" +%s 2>/dev/null)
  if [ -n "$exp_timestamp" ]; then
    exp_date=$(date -d "$exp_days" +"%Y-%m-%d" 2>/dev/null)
  else
    echo '{"status": "error", "message": "Invalid expiration date format"}'
    exit 1
  fi
fi

if [[ -z "$exp_date" ]]; then
  echo '{"status": "error", "message": "Failed to parse expiration date"}'
  exit 1
fi

account_expiry_fields "$exp_timestamp" || exit 1

# Domain
domain=$(cat /etc/xray/domain 2>/dev/null)
if [[ -z "$domain" ]]; then domain=$(curl -s https://ipinfo.io/ip/); fi

# Quota/Limit Files
mkdir -p /etc/xray/limit
limit_file="/etc/xray/limit/$protocol"
lock_file="/etc/xray/limit/lock-$protocol"
ip_limit_file="/etc/xray/limit/ip-$protocol"
iplock_file="/etc/xray/limit/iplock-$protocol"
lastunlock_file="/etc/xray/limit/lastunlock-$protocol"
touch "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file" "/etc/xray/limit/warn-$protocol"
sed -i "/^$user /d" "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file" "/etc/xray/limit/warn-$protocol"

if [[ -z "$iplimit" || ! "$iplimit" =~ ^[0-9]+$ ]]; then iplimit="0"; fi
echo "$user $uuid $exp_date $quota 0" >> "$limit_file"
echo "$user $iplimit" >> "$ip_limit_file"

# Expiry DB
echo "$user $protocol $exp_timestamp" >> /etc/expired-users.db

# Insert into Config & Generate Links
case $protocol in
  vmess)
    sed -i '/#vmess$/a\#vms '"$user $exp_date"'\
},{"id": "'""$uuid""'","alterId": 0,"email": "'""$user""'"' /etc/xray/config.json
    sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp_date"'\
},{"id": "'""$uuid""'","alterId": 0,"email": "'""$user""'"' /etc/xray/config.json

    # Link Generation (Matches add-ws.sh)
    json_tls="{\"v\":\"2\",\"ps\":\"VMESS_TLS_${user}\",\"add\":\"${domain}\",\"port\":\"443\",\"id\":\"${uuid}\",\"aid\":\"0\",\"net\":\"ws\",\"path\":\"${VMESS_WS_PATH}\",\"type\":\"none\",\"host\":\"${domain}\",\"tls\":\"tls\"}"
    json_nontls="{\"v\":\"2\",\"ps\":\"VMESS_NTLS_${user}\",\"add\":\"${domain}\",\"port\":\"80\",\"id\":\"${uuid}\",\"aid\":\"0\",\"net\":\"ws\",\"path\":\"${VMESS_WS_PATH}\",\"type\":\"none\",\"host\":\"${domain}\",\"tls\":\"none\"}"
    json_grpc="{\"v\":\"2\",\"ps\":\"VMESS_GRPC_${user}\",\"add\":\"${domain}\",\"port\":\"443\",\"id\":\"${uuid}\",\"aid\":\"0\",\"net\":\"grpc\",\"path\":\"vmess-grpc\",\"type\":\"none\",\"host\":\"${domain}\",\"tls\":\"tls\"}"
    
    link_tls="vmess://$(echo -n "$json_tls" | base64 -w 0)"
    link_nontls="vmess://$(echo -n "$json_nontls" | base64 -w 0)"
    link_grpc="vmess://$(echo -n "$json_grpc" | base64 -w 0)"

    data_out="\"vmess_tls_link\": \"$link_tls\", \"vmess_nontls_link\": \"$link_nontls\", \"vmess_grpc_link\": \"$link_grpc\", \"uuid\": \"$uuid\""
    ;;

  vless)
    sed -i '/#vless$/a\#vls '"$user $exp_date"'\
},{"id": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
    sed -i '/#vlessgrpc$/a\#vlsg '"$user $exp_date"'\
},{"id": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json

    # Link Generation (Matches add-vless.sh)
    link_tls="vless://${uuid}@${domain}:443?type=ws&encryption=none&security=tls&host=${domain}&path=${VLESS_WS_PATH}&allowInsecure=1&sni=${domain}#XRAY_VLESS_TLS_${user}"
    link_nontls="vless://${uuid}@${domain}:80?type=ws&encryption=none&security=none&host=${domain}&path=${VLESS_WS_PATH}#XRAY_VLESS_NTLS_${user}"
    link_grpc="vless://${uuid}@${domain}:443?mode=gun&security=tls&encryption=none&type=grpc&serviceName=vless-grpc&path=vless-grpc&sni=${domain}#VLESS_GRPC_${user}"
    
    data_out="\"vless_tls_link\": \"$link_tls\", \"vless_nontls_link\": \"$link_nontls\", \"vless_grpc_link\": \"$link_grpc\", \"uuid\": \"$uuid\""
    ;;

  trojan)
    sed -i '/#trojanws$/a\#tr '"$user $exp_date"'\
},{"password": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
    sed -i '/#trojangrpc$/a\#trg '"$user $exp_date"'\
},{"password": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json

    # Link Generation (Matches add-tr.sh)
    # Note: add-tr.sh reads port from log-install.txt, usually 443 for WS/GRPC
    link_tls="trojan://${uuid}@${domain}:443?path=${TROJAN_WS_PATH_ENCODED}&security=tls&host=${domain}&type=ws&sni=${domain}#TROJAN_WS_${user}"
    link_go="trojan-go://${uuid}@${domain}:443?path=${TROJAN_WS_PATH_ENCODED}&security=tls&host=${domain}&type=ws&sni=${domain}#TROJANGO_${user}"
    link_grpc="trojan://${uuid}@${domain}:443?mode=gun&security=tls&type=grpc&serviceName=trojan-grpc&path=trojan-grpc&sni=${domain}#TROJAN_GRPC_${user}"

    data_out="\"trojan_tls_link\": \"$link_tls\", \"trojan_go_link\": \"$link_go\", \"trojan_grpc_link\": \"$link_grpc\", \"uuid\": \"$uuid\""
    ;;
esac

# Sync Xray runtime via API (fallback restart if HandlerService unavailable)
if declare -F xray_sync_user_add >/dev/null 2>&1; then
    xray_sync_user_add "$protocol" "$user" "$uuid"
else
    systemctl restart xray >/dev/null 2>&1
fi

cat <<EOF
{
  "status": "success",
  "message": "Account created successfully",
  "data": {
    "username": "$user",
    "domain": "$domain",
    "expired": "$exp_date",
    $EXPIRY_JSON,
    "ip_limit": "$iplimit",
    "quota": "$quota",
    $data_out
  }
}
EOF
