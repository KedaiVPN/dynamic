#!/bin/bash
# API Module: SlowDNS Delete (All-in-One: SSH + VMess + VLess)
# Args: user

user="$1"

if [[ -z "$user" ]]; then
  echo '{"status": "error", "message": "Missing username"}'
  exit 1
fi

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
    sed -i "/^ *#vls $user /,/^ *},{/d" /etc/xray/config.json

    sed -i "/^$user vmess /d" /etc/expired-users.db
    sed -i "/^$user vless /d" /etc/expired-users.db
    sed -i "/^$user /d" "/etc/xray/limit/vmess" "/etc/xray/limit/lock-vmess" "/etc/xray/limit/ip-vmess" "/etc/xray/limit/iplock-vmess" "/etc/xray/limit/warn-vmess" "/etc/xray/limit/lastunlock-vmess" "/etc/xray/limit/usage-vmess" 2>/dev/null || true
    sed -i "/^$user /d" "/etc/xray/limit/vless" "/etc/xray/limit/lock-vless" "/etc/xray/limit/ip-vless" "/etc/xray/limit/iplock-vless" "/etc/xray/limit/warn-vless" "/etc/xray/limit/lastunlock-vless" "/etc/xray/limit/usage-vless" 2>/dev/null || true

    systemctl restart xray >/dev/null 2>&1 || true
fi

cat <<EOF
{
  "status": "success",
  "message": "Account deleted successfully"
}
EOF
