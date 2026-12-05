#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if [[ ${SLOWDNS_API_TEST_NS:-0} != 1 ]]; then
    ISO_ROOT=$(mktemp -d /root/.hermes/cache/scratch/slowdns-api-ns.XXXXXX)
    trap 'rm -rf "$ISO_ROOT"' EXIT
    export SLOWDNS_API_TEST_NS=1 SLOWDNS_API_TEST_ROOT="$ISO_ROOT"
    unshare --mount --pid --fork --mount-proc bash "$0"
    exit $?
fi

# The script is destructive by design; isolate all system state before setup.
mount --make-rprivate /
ISO_ROOT=${SLOWDNS_API_TEST_ROOT:?}
mount -t tmpfs tmpfs /mnt
mkdir -p /mnt/suite
mount --bind "$ISO_ROOT" /mnt/suite
for pair in 'etc:/etc' 'lib:/usr/lib'; do
    name=${pair%%:*}
    target=${pair#*:}
    mkdir -p "/mnt/suite/$name"-{lower,upper,work}
    mount --bind "$target" "/mnt/suite/$name-lower"
    mount -t overlay overlay -o "lowerdir=/mnt/suite/$name-lower,upperdir=/mnt/suite/$name-upper,workdir=/mnt/suite/$name-work" "$target"
done
mount -t tmpfs tmpfs /run
mount -t tmpfs tmpfs /tmp
cd "$ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/slowdns" "$TMP/bin" /etc/xray/limit /etc/ssh
cp "$ROOT/slowdns-config.sh" /usr/lib/slowdns-config.sh
rm -f /etc/systemd/system/slowdns.service
printf 'SLOWDNS_ENABLED="1"\nSLOWDNS_DOMAIN="vps.example.com"\nSLOWDNS_NS_DOMAIN="ns-vps.example.com"\nSLOWDNS_UDP_ADDR="103.150.60.5:53"\nSLOWDNS_RESOLVER="103.150.60.5:53"\n' > "$TMP/slowdns/slowdns.env"
printf '%064d\n' 7 > "$TMP/slowdns/server.pub"
printf 'vps.example.com\n' > /etc/xray/domain
: > /etc/expired-users.db
: > /etc/ssh/limit-user.conf
: > /etc/xray/limit/vmess
: > /etc/xray/limit/vless
: > "$TMP/slowdns/existing_users"
export TEST_TMP="$TMP" SLOWDNS_ACCOUNT_LOCK_LIB="$TMP/account-lock.sh" SLOWDNS_ACCOUNT_LOCK_CLI="$TMP/account-lock.py"
export ACCOUNT_EXPIRY_LIB="$ROOT/account-expiry.sh" XRAY_IPLOCK_RUN_LOCK=/run/xray-iplock.lock

# Mock systemctl and user tools
cat > "$TMP/bin/systemctl" <<'EOF'
#!/bin/bash
if [[ "$*" == *"is-active"* && "$*" == *"slowdns.service"* ]]; then
    exit 0
fi
exit 0
EOF
chmod +x "$TMP/bin/systemctl"

cat > "$TMP/bin/useradd" <<'EOF'
#!/bin/bash
user=${!#}
printf '%s\n' "$user" >> "$SLOWDNS_DIR/existing_users"
EOF
chmod +x "$TMP/bin/useradd"

cat > "$TMP/bin/usermod" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$TMP/bin/usermod"

cat > "$TMP/bin/userdel" <<'EOF'
#!/bin/bash
user=${!#}
sed -i "\\|^$user$|d" "$SLOWDNS_DIR/existing_users"
exit 0
EOF
chmod +x "$TMP/bin/userdel"

cat > "$TMP/bin/passwd" <<'EOF'
#!/bin/bash
if [[ "$1" == "-S" ]]; then
    echo "$2 P 2026-01-01 0 99999 7 -1"
    exit 0
fi
exit 0
EOF
chmod +x "$TMP/bin/passwd"

cat > "$TMP/bin/chage" <<'EOF'
#!/bin/bash
echo "Account expires : 2026-12-31"
exit 0
EOF
chmod +x "$TMP/bin/chage"

cat > "$TMP/bin/id" <<'EOF'
#!/bin/bash
if [[ -f "$SLOWDNS_DIR/existing_users" ]] && grep -q "^$1$" "$SLOWDNS_DIR/existing_users"; then
    exit 0
fi
exit 1
EOF
chmod +x "$TMP/bin/id"

export PATH="$TMP/bin:$PATH"
export SLOWDNS_DIR="$TMP/slowdns"
export SLOWDNS_ENV_FILE="$TMP/slowdns/slowdns.env"
export SLOWDNS_KEY_FILE="$TMP/slowdns/server.pub"

cat > "$TMP/account-lock.sh" <<'LIB'
slowdns_register_package() {
    local user="$1" uuid="$2" expiry="$3" exp_date proto marker
    exp_date=$(date -d "@$expiry" +%F) || return 1
    grep -qxF "$user ssh $expiry" /etc/expired-users.db || return 1
    for proto in vmess vless; do
        grep -qxF "$user $proto $expiry" /etc/expired-users.db || return 1
        marker=vms; [[ $proto == vless ]] && marker=vls
        grep -q "^#$marker $user " /etc/xray/config.json || return 1
        grep -Fq "\"id\": \"$uuid\"" /etc/xray/config.json || return 1
        grep -Fq "\"email\": \"$user\"" /etc/xray/config.json || return 1
        awk -v u="$user" -v id="$uuid" '$1==u && $2==id && $3 ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && $4==0 && $5==0 {ok=1} END {exit !ok}' "/etc/xray/limit/$proto" || return 1
    done
    printf '%s %s %s\n' "$user" "$uuid" "$expiry" >> "$TEST_TMP/registered"
}
slowdns_is_package() { awk -v u="$1" '$1==u {ok=1} END {exit !ok}' "$TEST_TMP/registered"; }
LIB
cat > "$TMP/account-lock.py" <<'PY'
import os, sys
from pathlib import Path
root=Path(os.environ['TEST_TMP'])
args=sys.argv[1:]
registry=root/'registered'
if args[0]=='is-locked': raise SystemExit(1)
if args[0]=='forget':
    user=args[1]
    assert user not in (root/'slowdns'/'existing_users').read_text().splitlines(), 'forget before account deletion'
    assert not any(line.startswith(user+' ') for line in Path('/etc/expired-users.db').read_text().splitlines()), 'forget before DB cleanup'
    assert not any(x.startswith('#vms '+user+' ') or x.startswith('#vls '+user+' ') for x in Path('/etc/xray/config.json').read_text().splitlines()), 'forget before Xray cleanup'
    for proto in ('vmess','vless'):
        assert not any(x.startswith(user+' ') for x in Path('/etc/xray/limit/'+proto).read_text().splitlines()), 'forget before limit cleanup'
    registry.write_text(''.join(x+'\n' for x in registry.read_text().splitlines() if not x.startswith(user+' ')))
    raise SystemExit(0)
raise SystemExit(2)
PY
chmod +x "$TMP/account-lock.py"
: > "$TMP/registered"
cat > /etc/xray/config.json <<'JSON'
{
  "inbounds": [
    {"settings":{"clients":[{"id":"base-vmess","alterId":0,"email":"base-vmess"
#vmess
}]}},
    {"settings":{"clients":[{"id":"base-vless","email":"base-vless"
#vless
}]}}
  ]
}
JSON

# Mock systemctl and user tools
printf 'SLOWDNS_ENABLED="0"\n' > "$TMP/slowdns/slowdns.env"
inactive_out=$(bash "$ROOT/api-modules/api-slowdns-create.sh" "testuser" "secret123" "30" "200" "2" 2>&1 || true)
if [[ "$inactive_out" != *"SlowDNS service is not active"* ]]; then
    echo "FAIL: Expected inactive service error, got: $inactive_out" >&2
    exit 1
fi

# 2. Test Successful Create
printf 'SLOWDNS_ENABLED="1"\nSLOWDNS_DOMAIN="vps.example.com"\nSLOWDNS_NS_DOMAIN="ns-vps.example.com"\nSLOWDNS_UDP_ADDR="103.150.60.5:53"\nSLOWDNS_RESOLVER="103.150.60.5:53"\n' > "$TMP/slowdns/slowdns.env"

# Intercept output
create_out=$(bash "$ROOT/api-modules/api-slowdns-create.sh" "myuser" "pass456" "30" "200" "2")

# Validate JSON with python
python3 - <<PY
import json, sys

data = json.loads('''$create_out''')
assert data["status"] == "success", f"Status not success: {data}"
acc = data["data"]
assert acc["username"].startswith("myuserDNS"), f"Invalid username prefix: {acc['username']}"
assert acc["password"] == "pass456", f"Invalid password: {acc['password']}"
assert acc["domain"] == "vps.example.com", f"Invalid domain: {acc['domain']}"
assert acc["ns_domain"] == "ns-vps.example.com", f"Invalid ns_domain: {acc['ns_domain']}"
assert len(acc["pubkey"]) == 64, f"Invalid pubkey: {acc['pubkey']}"
assert acc["dns"] == "vps.example.com", f"Invalid dns: {acc['dns']}"
assert acc["ip_limit"] == "2", f"Invalid ip_limit: {acc['ip_limit']}"
# All-in-One SlowDNS fields
assert "uuid" in acc, "Missing uuid in create response"
assert "vmess_nontls_link" in acc, "Missing vmess_nontls_link in create response"
assert "vless_nontls_link" in acc, "Missing vless_nontls_link in create response"
PY

# 3. Test Trial Create
trial_out=$(bash "$ROOT/api-modules/api-slowdns-trial.sh")
python3 - <<PY
import json, sys

data = json.loads('''$trial_out''')
assert data["status"] == "success", f"Status not success: {data}"
acc = data["data"]
assert acc["username"].startswith("trialDNS"), f"Invalid username prefix: {acc['username']}"
assert acc["domain"] == "vps.example.com", f"Invalid domain: {acc['domain']}"
assert acc["ns_domain"] == "ns-vps.example.com", f"Invalid ns_domain: {acc['ns_domain']}"
assert len(acc["pubkey"]) == 64, f"Invalid pubkey: {acc['pubkey']}"
assert acc["dns"] == "vps.example.com", f"Invalid dns: {acc['dns']}"
assert acc["expired"] == "30 Minutes", f"Invalid expired: {acc['expired']}"
# All-in-One SlowDNS fields
assert "uuid" in acc, "Missing uuid in trial response"
assert "vmess_nontls_link" in acc, "Missing vmess_nontls_link in trial response"
assert "vless_nontls_link" in acc, "Missing vless_nontls_link in trial response"
PY

cat > /etc/xray/config.json <<'JSON'
{
  "inbounds": [
    {"settings":{"clients":[{"id":"base-vmess","alterId":0,"email":"base-vmess"
#vmess
}]}},
    {"settings":{"clients":[{"id":"base-vless","email":"base-vless"
#vless
}]}}
  ]
}
JSON

# 4. Test Renew against an explicitly registered complete package
renew_user="myuserDNS123"
renew_uuid="11111111-1111-4111-8111-111111111111"
renew_exp=$(( $(date +%s) + 86400 ))
renew_date=$(date -d "@$renew_exp" +%F)
printf '%s\n' "$renew_user" >> "$SLOWDNS_DIR/existing_users"
for proto in ssh vmess vless; do printf '%s %s %s\n' "$renew_user" "$proto" "$renew_exp" >> /etc/expired-users.db; done
for proto in vmess vless; do printf '%s %s %s 0 0\n' "$renew_user" "$renew_uuid" "$renew_date" >> "/etc/xray/limit/$proto"; done
printf '#vms %s %s\n},{"id": "%s","email": "%s"\n#vls %s %s\n},{"id": "%s","email": "%s"\n' \
    "$renew_user" "$renew_date" "$renew_uuid" "$renew_user" \
    "$renew_user" "$renew_date" "$renew_uuid" "$renew_user" >> /etc/xray/config.json
printf '%s %s %s\n' "$renew_user" "$renew_uuid" "$renew_exp" >> "$TMP/registered"
renew_out=$(bash "$ROOT/api-modules/api-slowdns-renew.sh" "$renew_user" "30" "200" "2")
python3 - <<PY
import json

data = json.loads('''$renew_out''')
assert data["status"] == "success", f"Status not success: {data}"
assert "expired" in data["data"]
PY

# 5. Test Status on the renewed, still-complete package
status_out=$(bash "$ROOT/api-modules/api-slowdns-status.sh" "$renew_user")
python3 - <<PY
import json

data = json.loads('''$status_out''')
assert data["status"] == "success", f"Status not success: {data}"
assert data["data"]["protocol"] == "slowdns"
assert data["data"]["username"] == "$renew_user"
assert data["data"]["vmess_registered"] is True
assert data["data"]["vless_registered"] is True
PY

# 6. Test Delete verifies full package cleanup before forgetting registration
delete_out=$(bash "$ROOT/api-modules/api-slowdns-delete.sh" "$renew_user")
python3 - <<PY
import json

data = json.loads('''$delete_out''')
assert data["status"] == "success", f"Status not success: {data}"
PY
if grep -q "^$renew_user " /etc/expired-users.db; then echo "FAIL: expired DB rows remain after delete" >&2; exit 1; fi
! grep -qE "#(vms|vls) $renew_user " /etc/xray/config.json || { echo "FAIL: Xray markers remain after delete" >&2; exit 1; }
! grep -q "^$renew_user " "$TMP/registered" || { echo "FAIL: package registration remains after delete" >&2; exit 1; }
! grep -q "^$renew_user " /etc/xray/limit/vmess || { echo "FAIL: VMess limit remains after delete" >&2; exit 1; }
! grep -q "^$renew_user " /etc/xray/limit/vless || { echo "FAIL: VLess limit remains after delete" >&2; exit 1; }

# 7. Check server.js wiring
grep -Fq "app.get('/createslowdns'" "$ROOT/api/server.js"
grep -Fq "app.get('/renewslowdns'" "$ROOT/api/server.js"
grep -Fq "app.get('/deleteslowdns'" "$ROOT/api/server.js"
grep -Fq "app.get('/trialslowdns'" "$ROOT/api/server.js"
grep -Fq "app.get('/statusslowdns'" "$ROOT/api/server.js"

# 8. Check install-api.sh and update.sh wiring
grep -Fq "api-slowdns-create.sh" "$ROOT/install-api.sh"
grep -Fq "api-slowdns-create.sh" "$ROOT/update.sh"

echo "PASS: SlowDNS API endpoints and modules validation"
