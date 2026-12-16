#!/bin/bash
# Functional test of the hourly licence sync in cek-lisensi.sh.
# Stubs curl so the API answers are deterministic, and checks that a lookup
# failure never touches the local licence files (an outage must not lock a
# paying node), while a banned/expired row does lock it.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/cek-lisensi.sh"
FAIL=0

pass() { echo "  [OK] $1"; }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }

make_sandbox() {
    local api_body="$1" api_exit="${2:-0}"
    SBX=$(mktemp -d)
    mkdir -p "$SBX/etc/xray" "$SBX/bin" "$SBX/state" "$SBX/cron.d"

    cat > "$SBX/bin/systemctl" <<STUB
#!/bin/bash
case "\$1" in
  is-active) [ -f "$SBX/state/\${@: -1}.active" ] && exit 0 || exit 3 ;;
  stop)    rm -f "$SBX/state/\$2.active" ;;
  start)   touch "$SBX/state/\$2.active" ;;
  enable)  touch "$SBX/state/\$2.enabled" ;;
  disable) rm -f "$SBX/state/\$2.enabled" ;;
esac
exit 0
STUB
    # curl: answer the IP lookup, then the api call (or fail it). Per-label
    # bodies live in $API_DIR/<label>, the fallback in $API_DIR/default.
    cat > "$SBX/bin/curl" <<'CURL'
#!/bin/bash
for arg in "$@"; do
  case "$arg" in
    *icanhazip*|*ipify*|*ipinfo*) echo "203.0.113.9"; exit 0 ;;
  esac
done
for arg in "$@"; do
  case "$arg" in
    *api/check/*)
      label="${arg##*/api/check/}"
      label="${label%%\?*}"
      body_file="$API_DIR/$label"
      [ -f "$body_file" ] || body_file="$API_DIR/default"
      cat "$body_file"
      exit "$(cat "$API_DIR/exit")"
      ;;
  esac
done
exit 0
CURL
    printf '#!/bin/bash\nexit 0\n' > "$SBX/bin/wall"
    chmod 755 "$SBX/bin/systemctl" "$SBX/bin/curl" "$SBX/bin/wall"
    mkdir -p "$SBX/api"
    printf '%s' "$api_exit" > "$SBX/api/exit"
    case "$api_body" in
        zivpn:*|tunneling:*)
            printf '%s' "${api_body#*:}" > "$SBX/api/${api_body%%:*}"
            printf '%s' '{"valid":false,"message":"License not found"}' > "$SBX/api/default"
            ;;
        *)
            printf '%s' "$api_body" > "$SBX/api/default"
            ;;
    esac
    export API_DIR="$SBX/api"

    sed -e "s#^LOCK_STATE=.*#LOCK_STATE=\"$SBX/etc/xray/license_lock_state\"#" \
        -e "s#/etc/xray#$SBX/etc/xray#g" \
        -e "s#/etc/crontab#$SBX/crontab#g" \
        -e "s#/etc/cron.d#$SBX/cron.d#g" \
        "$SOURCE" > "$SBX/cek"
    chmod 755 "$SBX/cek"
    : > "$SBX/crontab"
    printf '10 0 * * * root /usr/local/bin/cek-lisensi\n' > "$SBX/crontab"
    for svc in xray dropbear slowdns; do : > "$SBX/state/$svc.active"; done
    printf 'ACME\n' > "$SBX/etc/xray/license_client"
    printf '2099-01-01\n' > "$SBX/etc/xray/license_exp"
}

run() {
    PATH="$SBX/bin:$PATH" "$SBX/cek" "$@" >/dev/null 2>&1
    echo $?
}

# 1. Valid row with a past expiry? No: valid row with a future expiry refreshes.
make_sandbox '{"valid":true,"client_name":"NODE-A","expired_date":"2098-12-31"}'
run --sync >/dev/null
[ "$(cat "$SBX/etc/xray/license_exp" 2>/dev/null)" = "2098-12-31" ] \
    && pass "valid row updates license_exp" || fail "license_exp not updated: $(cat "$SBX/etc/xray/license_exp")"
[ "$(cat "$SBX/etc/xray/license_client")" = "NODE-A" ] \
    && pass "valid row updates license_client" || fail "license_client not updated"
[ -f "$SBX/state/xray.active" ] && pass "valid row leaves xray running" || fail "valid row stopped xray"

# 2. Hourly cron is installed, exactly once, and survives a second run.
run --sync >/dev/null
grep -q '^\*/0* *.*' /dev/null 2>/dev/null || true
COUNT=$(grep -c 'cek-lisensi --sync' "$SBX/cron.d/licence-sync" 2>/dev/null || echo 0)
[ "$COUNT" = "1" ] && pass "hourly cron written once" || fail "hourly cron count=$COUNT"
grep -q '^17 \* \* \* \* root /usr/local/bin/cek-lisensi --sync$' "$SBX/cron.d/licence-sync" \
    && pass "cron entry is hourly" || fail "cron entry missing or not hourly"
CRON_AFTER=$(grep -c 'cek-lisensi' "$SBX/crontab")
[ "$CRON_AFTER" = "1" ] && pass "daily entry not duplicated" || fail "crontab entries=$CRON_AFTER"

# 3. Banned row locks the node and expires the licence.
make_sandbox '{"valid":false,"message":"License is banned"}'
run --sync >/dev/null
[ "$(cat "$SBX/etc/xray/license_exp")" = "2000-01-01" ] \
    && pass "banned row sets expired date" || fail "banned row did not expire: $(cat "$SBX/etc/xray/license_exp")"
[ -f "$SBX/state/xray.active" ] && fail "banned row left xray running" || pass "banned row stops xray"

# 4. API failure must leave a valid local licence untouched (no false lock).
make_sandbox '' 22
run --sync >/dev/null
[ "$(cat "$SBX/etc/xray/license_exp")" = "2099-01-01" ] \
    && pass "API failure keeps local expiry" || fail "API failure rewrote expiry: $(cat "$SBX/etc/xray/license_exp")"
[ "$(cat "$SBX/etc/xray/license_client")" = "ACME" ] \
    && pass "API failure keeps local client" || fail "API failure rewrote client"
[ -f "$SBX/state/xray.active" ] && pass "API failure leaves services running" || fail "API failure locked the node"

# 5. Malformed JSON is treated like a transport failure.
make_sandbox 'upstream error'
run --sync >/dev/null
[ "$(cat "$SBX/etc/xray/license_exp")" = "2099-01-01" ] \
    && pass "malformed body keeps local expiry" || fail "malformed body rewrote expiry"

# 6. --check-only must not install the hourly cron.
rm -f "$SBX/cron.d/licence-sync"
run --check-only >/dev/null
[ -f "$SBX/cron.d/licence-sync" ] && fail "--check-only wrote the cron" || pass "--check-only does not write the cron"

# 7. A row registered under the other label (zivpn) must not lock the node.
make_sandbox 'zivpn:{"valid":true,"client_name":"NODE-Z","expired_date":"2097-06-30"}'
run --sync >/dev/null
[ "$(cat "$SBX/etc/xray/license_exp")" = "2097-06-30" ] \
    && pass "zivpn-labelled row is found and applied" || fail "zivpn row missed: $(cat "$SBX/etc/xray/license_exp")"
[ -f "$SBX/state/xray.active" ] && pass "zivpn row leaves services running" || fail "zivpn row locked the node"

# 8. A label mismatch that answers "not found" for both must not lock because
#    one of the two lookups failed at transport level.
make_sandbox '{"valid":false,"message":"License not found"}' 22
run --sync >/dev/null
[ "$(cat "$SBX/etc/xray/license_exp")" = "2099-01-01" ] \
    && pass "no transport answer leaves local licence untouched" || fail "transport failure rewrote expiry"

rm -rf "$SBX"
exit $((FAIL > 0))
