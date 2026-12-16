#!/bin/bash
# Functional test of cek-lisensi.sh against a stub systemctl.
# Verifies the lock snapshot contract: a service that was running at lock time
# comes back on extend; a service that was already off stays off; a node with
# no lock in force is never restarted by the daily check.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/cek-lisensi.sh"
FAIL=0
LOCKED="xray stunnel4 dropbear ws-stunnel ws-dropbear slowdns udp-custom badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300"

pass() { echo "  [OK] $1"; }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }

# Build a sandbox: stub systemctl keeps per-service .active/.enabled files.
make_sandbox() {
    local active="$1"
    SBX=$(mktemp -d)
    mkdir -p "$SBX/etc" "$SBX/bin" "$SBX/state"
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
    printf '#!/bin/bash\nexit 0\n' > "$SBX/bin/wall"
    printf '#!/bin/bash\necho 203.0.113.1\n' > "$SBX/bin/curl"
    chmod 755 "$SBX/bin/systemctl" "$SBX/bin/wall" "$SBX/bin/curl"
    for svc in $active; do : > "$SBX/state/$svc.active"; done

    sed -e "s#^LOCK_STATE=.*#LOCK_STATE=\"$SBX/etc/license_lock_state\"#" \
        -e "s#/etc/xray#$SBX/etc#g" \
        -e "s#/etc/crontab#$SBX/crontab#g" \
        "$SOURCE" > "$SBX/cek-lisensi"
    chmod 755 "$SBX/cek-lisensi"
}

run_check() {
    echo "$1" > "$SBX/etc/license_exp"
    PATH="$SBX/bin:$PATH" "$SBX/cek-lisensi" >/dev/null 2>&1
    echo $?
}

is_active() { [ -f "$SBX/state/$1.active" ]; }

# A: slowdns ON at lock time, extended -> back on.
make_sandbox "xray dropbear slowdns"
[ "$(run_check 2000-01-01)" = "1" ] && pass "expired licence locks" || fail "expired licence did not lock"
[ "$(cat "$SBX/etc/license_lock_state" 2>/dev/null | tr '\n' ' ')" = "xray dropbear slowdns " ] \
    && pass "snapshot records only running services" || fail "snapshot wrong: $(cat "$SBX/etc/license_lock_state" 2>/dev/null)"
is_active slowdns && fail "slowdns still active after lock" || pass "slowdns stopped by lock"

[ "$(run_check 2000-01-01)" = "1" ] || fail "cron re-run should still lock"
[ "$(cat "$SBX/etc/license_lock_state" | tr '\n' ' ')" = "xray dropbear slowdns " ] \
    && pass "cron re-run does not clobber the snapshot" || fail "snapshot lost on re-run"

[ "$(run_check 2099-01-01)" = "0" ] && pass "extended licence unlocks" || fail "extended licence did not unlock"
is_active slowdns && pass "slowdns restored after extend" || fail "slowdns not restored after extend"
is_active xray && is_active dropbear && pass "all snapshot services restored" || fail "snapshot services missing after extend"
is_active udp-custom && fail "udp-custom started though it was off" || pass "service that was off stays off"
[ -f "$SBX/etc/license_lock_state" ] && fail "snapshot left behind" || pass "snapshot cleared after unlock"

# B: slowdns OFF at lock time, extended -> stays off.
make_sandbox "xray dropbear"
run_check 2000-01-01 >/dev/null
[ "$(cat "$SBX/etc/license_lock_state" | tr '\n' ' ')" = "xray dropbear " ] \
    && pass "snapshot excludes slowdns when it was off" || fail "snapshot includes a stopped service"
run_check 2099-01-01 >/dev/null
is_active slowdns && fail "slowdns started though it was off at lock time" || pass "slowdns stays off after extend"
[ -f "$SBX/state/slowdns.enabled" ] && fail "slowdns enabled though it was off" || pass "slowdns not enabled"

# C: no lock in force, admin stopped slowdns by hand -> daily check touches nothing.
make_sandbox "xray dropbear"
run_check 2099-01-01 >/dev/null
is_active slowdns && fail "daily check restarted a manually stopped service" || pass "daily check leaves manual stop alone"

# D: legacy lock (cron entry, no snapshot) still unlocks the full list.
make_sandbox ""
run_check 2000-01-01 >/dev/null
rm -f "$SBX/etc/license_lock_state"
printf '*/3 * * * * root /usr/local/bin/cek-lisensi\n' > "$SBX/crontab"
run_check 2099-01-01 >/dev/null
is_active xray && pass "legacy lock without snapshot restores the list" || fail "legacy lock did not restore"

rm -rf "$SBX"
exit $((FAIL > 0))
