#!/bin/bash
# API Module: SSH Delete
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

loginctl terminate-user "$user" >/dev/null 2>&1 || true
for _pid in $(ps -u "$user" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
sleep 0.3
if ! userdel -f "$user" >/dev/null 2>&1; then
  echo '{"status": "error", "message": "Failed to delete system user"}'
  exit 1
fi
sed -i "/^$user ssh /d" /etc/expired-users.db
sed -i "/^$user /d" /etc/ssh/limit-user.conf
rm -f "/tmp/lock-$user" "/run/ssh-autokill/$user.unlock" "/run/ssh-autokill/$user.warn" 2>/dev/null || true

cat <<EOF
{
  "status": "success",
  "message": "Account deleted successfully"
}
EOF
