#!/bin/bash
# Static wiring checks for the HTTPS licence webhook route.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0

pass() { echo "  [OK] $1"; }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }

assert_contains() {
    if grep -Fq "$2" "$1"; then pass "$3"; else fail "$3"; fi
}

assert_count() {
    local count
    count=$(grep -Fc "$2" "$1")
    if [ "$count" -eq "$3" ]; then pass "$4"; else fail "$4 (found $count, want $3)"; fi
}

echo "HTTPS webhook wiring"

for script in ins-xray.sh update.sh; do
    assert_contains "$ROOT/$script" 'location = /callback/licence {' "$script: exact webhook location"
    assert_contains "$ROOT/$script" 'proxy_pass http://127.0.0.1:5888/callback/licence;' "$script: proxies to API backend"
    assert_count "$ROOT/$script" 'location = /callback/licence {' 2 "$script: HTTP/1.1 and HTTP/2 listeners"
    assert_contains "$ROOT/$script" 'location ^~ /vps-api/ {' "$script: account API TLS location"
    assert_count "$ROOT/$script" 'location ^~ /vps-api/ {' 2 "$script: account API on both listeners"
    assert_contains "$ROOT/$script" 'proxy_pass http://127.0.0.1:5888/;' "$script: account API proxies to backend"
    assert_contains "$ROOT/$script" 'X-License-Auth \$http_x_license_auth' "$script: forwards auth header"
done

assert_contains "$ROOT/api/server.js" "fs.existsSync(AUTH_REQUIRED_FILE) ? '127.0.0.1' : '0.0.0.0'" "server.js: loopback once auth enforced"
assert_contains "$ROOT/api/server.js" "process.env.API_LISTEN_HOST" "server.js: bind host override"
assert_contains "$ROOT/api/server.js" "crypto.timingSafeEqual" "server.js: constant-time auth compare"

bash -n "$ROOT/ins-xray.sh" && pass "ins-xray.sh syntax" || fail "ins-xray.sh syntax"
bash -n "$ROOT/update.sh" && pass "update.sh syntax" || fail "update.sh syntax"
node --check "$ROOT/api/server.js" && pass "server.js syntax" || fail "server.js syntax"

if [ "$FAIL" -ne 0 ]; then
    echo "$FAIL check(s) failed"
    exit 1
fi

echo "All checks passed"
