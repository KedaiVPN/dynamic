#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# 1. Syntax checks on all modified/added scripts
for f in \
    status-notif.sh \
    api-modules/api-status-notif.sh \
    menu4.sh \
    update.sh \
    setup.sh \
    install-api.sh \
    xray-limit.sh \
    xray-iplock.sh \
    tendang.sh \
    menu-ssh.sh \
    menu-vmess.sh \
    menu-vless.sh \
    menu-trojan.sh \
    api-modules/api-ssh-renew.sh \
    api-modules/api-slowdns-renew.sh \
    api-modules/api-xray-renew.sh
do
    bash -n "$ROOT/$f"
done

# 2. Wiring & menu4.sh check
grep -Fq '19${BIRed}]${BIWhite} NOTIF STATUS ACCOUNT' "$ROOT/menu4.sh" || {
    echo "FAIL: menu4.sh missing [19] NOTIF STATUS ACCOUNT" >&2
    exit 1
}
grep -Fq '/usr/local/bin/api-modules/api-status-notif.sh' "$ROOT/menu4.sh" || {
    echo "FAIL: menu4.sh missing api-status-notif.sh handler" >&2
    exit 1
}
grep -Fq 'update_library_script "status-notif.sh" "/usr/lib/status-notif.sh"' "$ROOT/update.sh" || {
    echo "FAIL: update.sh missing status-notif.sh" >&2
    exit 1
}
grep -Fq 'update_api_module "api-status-notif.sh" "Notif Status Account"' "$ROOT/update.sh" || {
    echo "FAIL: update.sh missing api-status-notif.sh" >&2
    exit 1
}
grep -Fq 'download_or_copy "status-notif.sh" "/usr/lib/status-notif.sh"' "$ROOT/setup.sh" || {
    echo "FAIL: setup.sh missing status-notif.sh" >&2
    exit 1
}
grep -Fq '"api-status-notif.sh"' "$ROOT/install-api.sh" || {
    echo "FAIL: install-api.sh missing api-status-notif.sh" >&2
    exit 1
}

# 3. Functional test of status-notif.sh with mocked curl
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<'MOCK'
#!/usr/bin/env bash
out_dir="${MOCK_CURL_OUT:?}"
printf '%s\n' "$@" > "$out_dir/args.txt"
body=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--data)
            body="$2"
            shift 2
            ;;
        *)
            shift
            ;;
    esac
done
printf '%s\n' "$body" > "$out_dir/payload.json"
code="${MOCK_HTTP_CODE:-200}"
printf '{"success":true}\n%s' "$code"
MOCK
chmod +x "$TMP/bin/curl"

echo "sg1.kedaivpn.test" > "$TMP/domain"
echo "secret-auth-key-123" > "$TMP/auth.key"
cat > "$TMP/status-notif.conf" <<'EOF'
NOTIF_ENABLED=0
WEBHOOK_URL=https://example.test/api/webhooks/account-status
EOF

export MOCK_CURL_OUT="$TMP/out1"
mkdir -p "$MOCK_CURL_OUT"
# Disabled config should not invoke curl
(
    export PATH="$TMP/bin:$PATH"
    export STATUS_NOTIF_CONF="$TMP/status-notif.conf"
    export STATUS_NOTIF_AUTH_FILE="$TMP/auth.key"
    export STATUS_NOTIF_DOMAIN_FILE="$TMP/domain"
    export STATUS_NOTIF_LOG="$TMP/notif.log"
    export STATUS_NOTIF_SYNC=1
    . "$ROOT/status-notif.sh"
    send_account_status_notif "vmess" "user1" "locked" "multi_ip" '{"ip_count":2}'
)
[[ ! -f "$MOCK_CURL_OUT/payload.json" ]] || {
    echo "FAIL: curl was invoked when NOTIF_ENABLED=0" >&2
    exit 1
}

# Enabled config should send valid JSON payload
cat > "$TMP/status-notif.conf" <<'EOF'
NOTIF_ENABLED=1
WEBHOOK_URL=https://example.test/api/webhooks/account-status
EOF

export MOCK_CURL_OUT="$TMP/out2"
mkdir -p "$MOCK_CURL_OUT"
(
    export PATH="$TMP/bin:$PATH"
    export STATUS_NOTIF_CONF="$TMP/status-notif.conf"
    export STATUS_NOTIF_AUTH_FILE="$TMP/auth.key"
    export STATUS_NOTIF_DOMAIN_FILE="$TMP/domain"
    export STATUS_NOTIF_LOG="$TMP/notif.log"
    export STATUS_NOTIF_SYNC=1
    export MOCK_HTTP_CODE=200
    . "$ROOT/status-notif.sh"
    send_account_status_notif "ssh" "izal" "locked" "multi_ip" '{"ip_count":3,"ip_limit":1,"duration_min":5,"ips":"1.1.1.1,2.2.2.2,3.3.3.3"}'
)

python3 - "$TMP/out2/payload.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)
assert data["server_domain"] == "sg1.kedaivpn.test", data
assert data["auth"] == "secret-auth-key-123", data
assert data["username"] == "izal", data
assert data["protocol"] == "ssh", data
assert data["action"] == "locked", data
assert data["reason"] == "multi_ip", data
assert data["detail"]["ip_count"] == 3, data
assert data["detail"]["duration_min"] == 5, data
assert data["occurred_at"], data
PY

# HTTP 500 in sync mode should return non-zero and log warning
export MOCK_CURL_OUT="$TMP/out3"
mkdir -p "$MOCK_CURL_OUT"
set +e
(
    export PATH="$TMP/bin:$PATH"
    export STATUS_NOTIF_CONF="$TMP/status-notif.conf"
    export STATUS_NOTIF_AUTH_FILE="$TMP/auth.key"
    export STATUS_NOTIF_DOMAIN_FILE="$TMP/domain"
    export STATUS_NOTIF_LOG="$TMP/notif.log"
    export STATUS_NOTIF_SYNC=1
    export MOCK_HTTP_CODE=500
    . "$ROOT/status-notif.sh"
    send_account_status_notif "vmess" "izal" "unlocked" "renewed" '{}'
)
rc=$?
set -e
[[ $rc -ne 0 ]] || {
    echo "FAIL: sync mode should return non-zero on HTTP 500" >&2
    exit 1
}
grep -Fq 'http=500' "$TMP/notif.log" || {
    echo "FAIL: warning not logged on HTTP 500" >&2
    exit 1
}

echo "PASS: status-notif wiring, payload formatting, and error handling"
