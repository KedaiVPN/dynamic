#!/bin/bash
# The licence lock must stop customer-facing VPN services while keeping the
# webhook path alive: haproxy owns 443 TLS, nginx serves the loopback 1010/1011
# listeners and api-backend receives /callback/licence on 127.0.0.1:5888.
# Stopping any of those makes a locked VPS unreachable for unlock.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FILE="$ROOT/cek-lisensi.sh"
FAIL=0

pass() { echo "  [OK] $1"; }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }

bash -n "$FILE" && pass "cek-lisensi.sh syntax" || fail "cek-lisensi.sh syntax"

# Extract the LOCKED_SERVICES assignment.
LOCKED=$(grep -E '^LOCKED_SERVICES=' "$FILE" | head -1 | sed 's/^LOCKED_SERVICES=//; s/^"//; s/"$//')

for svc in xray stunnel4 dropbear ws-stunnel; do
    case " $LOCKED " in
        *" $svc "*) pass "lock list includes $svc" ;;
        *) fail "lock list missing $svc" ;;
    esac
done

for svc in haproxy nginx api-backend; do
    case " $LOCKED " in
        *" $svc "*) fail "lock list must not include $svc" ;;
        *) pass "lock list leaves $svc running" ;;
    esac
done

# No bare systemctl stop/disable for the webhook path anywhere in the file.
if grep -Eq '^[^#]*systemctl[[:space:]]+(stop|disable)[[:space:]]+(haproxy|nginx|api-backend)' "$FILE"; then
    fail "direct stop/disable on webhook-path service"
else
    pass "no direct stop/disable on webhook-path service"
fi

# update.sh must ship the fixed script, otherwise locked VPS keep the old lock.
if grep -Fq 'update_local_script "cek-lisensi.sh" "/usr/local/bin/cek-lisensi"' "$ROOT/update.sh"; then
    pass "update.sh refreshes /usr/local/bin/cek-lisensi"
else
    fail "update.sh does not refresh cek-lisensi"
fi

# /etc/xray/license_exp missing must still lock (fresh install path intact).
grep -Fq 'disable_services "Lisensi Tidak Ditemukan"' "$FILE" \
    && pass "missing license file still locks" \
    || fail "missing license file path broken"

exit $((FAIL > 0))
