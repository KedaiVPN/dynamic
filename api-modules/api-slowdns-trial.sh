#!/bin/bash
# API Module: SlowDNS Trial (All-in-One: SSH + VMess + VLess)
# Args: none

SLOWDNS_ACCOUNT_LOCK_LIB="${SLOWDNS_ACCOUNT_LOCK_LIB:-/usr/lib/slowdns-account-lock.sh}"
if [[ ! -r "$SLOWDNS_ACCOUNT_LOCK_LIB" ]]; then
    SLOWDNS_ACCOUNT_LOCK_LIB="$(dirname "${BASH_SOURCE[0]}")/../slowdns-account-lock.sh"
fi
. "$SLOWDNS_ACCOUNT_LOCK_LIB" || exit 1

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/../xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

# Load and verify SlowDNS configuration
if [[ -r /usr/lib/slowdns-config.sh ]]; then
    # shellcheck disable=SC1091
    source /usr/lib/slowdns-config.sh
    slowdns_load_config
elif [[ -r "$(dirname "$0")/../slowdns-config.sh" ]]; then
    # shellcheck disable=SC1091
    source "$(dirname "$0")/../slowdns-config.sh"
    slowdns_load_config
else
    echo '{"status": "error", "message": "SlowDNS configuration not found on server"}'
    exit 1
fi

if ! slowdns_is_active; then
  echo '{"status": "error", "message": "SlowDNS service is not active on this server"}'
  exit 1
fi

# Load Custom WS Paths
if [[ -r /usr/lib/xray-paths.sh ]]; then
    # shellcheck disable=SC1091
    . /usr/lib/xray-paths.sh
else
    VMESS_WS_PATH="/vmess"
    VLESS_WS_PATH="/vless"
fi

rand_suffix=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)
user="trialDNS${rand_suffix}"
pass=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)
duration_min=30

now=$(date +%s)
exp_sec=$((duration_min * 60))
exp_timestamp=$((now + exp_sec))
sys_exp_date=$(date -d "+1 day" +"%Y-%m-%d")

if [[ ! -f /etc/xray/config.json ]] ||
   ! grep -q '#vmess$' /etc/xray/config.json ||
   ! grep -q '#vless$' /etc/xray/config.json; then
    echo '{"status":"error","message":"Incomplete Xray configuration for SlowDNS package"}'
    exit 1
fi
if id "$user" >/dev/null 2>&1 || grep -wq "$user" /etc/xray/config.json; then
    echo '{"status":"error","message":"User already exists (collision)"}'
    exit 1
fi

# Serialize mutation and registration with the package/Xray collector lock.
if ! { exec 9>"${XRAY_IPLOCK_RUN_LOCK:-/run/xray-iplock.lock}"; } || ! flock -n 9; then
    echo '{"status":"error","message":"SlowDNS account lifecycle is busy"}'
    exit 1
fi
export SLOWDNS_XRAY_LOCK_FD=9

# 1. Create SSH User
if ! useradd -e "$sys_exp_date" -s /bin/false -M "$user" >/dev/null 2>&1 ||
   ! { echo -e "${pass}\n${pass}\n" | passwd "$user" >/dev/null 2>&1; }; then
    echo '{"status":"error","message":"Failed to create system user"}'
    exit 1
fi

echo "$user ssh $exp_timestamp" >> /etc/expired-users.db || exit 1

limit_file="/etc/ssh/limit-user.conf"
mkdir -p /etc/ssh
echo "$user 1" >> "$limit_file"

# 2. Create Xray VMess & VLess Client (same UUID)
uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || true)
if [[ -z "$uuid" ]]; then
    uuid=$(od -x /dev/urandom | head -1 | awk '{OFS="-"; print $2$3,$4,$5,$6,$7$8$9}')
fi

vmess_link=""
vless_link=""

if [ -f /etc/xray/config.json ]; then
    sed -i '/#vmess$/a\#vms '"$user $sys_exp_date"'\
},{"id": "'"$uuid"'","alterId": 0,"email": "'"$user"'"' /etc/xray/config.json || exit 1

    sed -i '/#vless$/a\#vls '"$user $sys_exp_date"'\
},{"id": "'"$uuid"'","email": "'"$user"'"' /etc/xray/config.json || exit 1

    echo "$user vmess $exp_timestamp" >> /etc/expired-users.db || exit 1
    echo "$user vless $exp_timestamp" >> /etc/expired-users.db || exit 1

    limit_dir="/etc/xray/limit"
    mkdir -p "$limit_dir"
    echo "$user $uuid $sys_exp_date 0 0" >> "${limit_dir}/vmess" || exit 1
    echo "$user $uuid $sys_exp_date 0 0" >> "${limit_dir}/vless" || exit 1

    if declare -F xray_sync_slowdns_add >/dev/null 2>&1; then
        xray_sync_slowdns_add "$user" "$uuid"
    else
        systemctl restart xray >/dev/null 2>&1 || true
    fi

    # Generate VMess NTLS Link (port 80, non-TLS)
    vmess_json="{\"v\":\"2\",\"ps\":\"SLOWDNS_VMESS_${user}\",\"add\":\"${SLOWDNS_DOMAIN}\",\"port\":\"80\",\"id\":\"${uuid}\",\"aid\":\"0\",\"net\":\"ws\",\"path\":\"${VMESS_WS_PATH}\",\"type\":\"none\",\"host\":\"${SLOWDNS_DOMAIN}\",\"tls\":\"none\"}"
    vmess_link="vmess://$(echo -n "$vmess_json" | base64 -w 0)"

    # Generate VLess NTLS Link (port 80, non-TLS)
    vless_link="vless://${uuid}@${SLOWDNS_DOMAIN}:80?type=ws&encryption=none&security=none&host=${SLOWDNS_DOMAIN}&path=${VLESS_WS_PATH}#SLOWDNS_VLESS_${user}"
fi

if ! slowdns_register_package "$user" "$uuid" "$exp_timestamp" >/dev/null; then
    echo '{"status":"error","message":"Failed to register complete SlowDNS package"}'
    exit 1
fi

cat <<EOF
{
  "status": "success",
  "message": "Trial account created",
  "data": {
    "username": "$user",
    "password": "$pass",
    "uuid": "$uuid",
    "domain": "$SLOWDNS_DOMAIN",
    "ns_domain": "$SLOWDNS_NS_DOMAIN",
    "pubkey": "$SLOWDNS_PUBKEY",
    "dns": "$SLOWDNS_DOMAIN",
    "expired": "30 Minutes",
    "ip_limit": "1",
    "quota": "0",
    "vmess_nontls_link": "$vmess_link",
    "vless_nontls_link": "$vless_link"
  }
}
EOF
