#!/bin/bash
# Regresi false-positive SSH AutoKill: satu perangkat tidak boleh dihitung multi-device.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/run" "$TMP/lockstate" "$TMP/active"
: > "$TMP/limit-user.conf"
echo 5 > "$TMP/duration.conf"
: > "$TMP/log-limit.txt"
: > "$TMP/ws-stunnel.log"
: > "$TMP/actions.log"

cat > "$TMP/bin/id" <<'EOF'
#!/bin/bash
if [[ "$1" == "-u" ]]; then
    case "$2" in
        root|sshd|nobody) echo 0 ;;
        *) echo 1001 ;;
    esac
    exit 0
fi
exit 0
EOF

cat > "$TMP/bin/passwd" <<'EOF'
#!/bin/bash
if [[ -f "$TMP_LOCK_STATE/$2" ]]; then
    echo "$2 L 11/29/2026 0 99999 7 -1"
else
    echo "$2 P 11/29/2026 0 99999 7 -1"
fi
EOF

cat > "$TMP/bin/usermod" <<'EOF'
#!/bin/bash
echo "usermod $*" >> "$TMP_ACTIONS"
if [[ "$1" == "-L" ]]; then
    touch "$TMP_LOCK_STATE/$2"
elif [[ "$1" == "-U" ]]; then
    rm -f "$TMP_LOCK_STATE/$2"
fi
EOF

cat > "$TMP/bin/journalctl" <<'EOF'
#!/bin/bash
echo "Nov 29 14:20:00 host dropbear[500]: auth succeeded for 'dropuser' from 127.0.0.1:41001"
EOF

# ss mock renders both socket views from fixture files written by build_fixture.
cat > "$TMP/bin/ss" <<'EOF'
#!/bin/bash
if [[ "$*" == *"-tlnp"* ]]; then
    echo 'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=5))'
    exit 0
fi
if [[ "$*" == *"-tnoi"* || "$*" == *"-tnpoi"* ]]; then
    [ -f "$SS_FIXTURE.idle" ] && cat "$SS_FIXTURE.idle"
    exit 0
fi
[ -f "$SS_FIXTURE.plain" ] && cat "$SS_FIXTURE.plain"
exit 0
EOF

cat > "$TMP/bin/ps" <<'EOF'
#!/bin/bash
[ -f "$SS_FIXTURE.ps" ] && cat "$SS_FIXTURE.ps"
exit 0
EOF

chmod +x "$TMP"/bin/*

export TMP_ACTIONS="$TMP/actions.log"
export TMP_LOCK_STATE="$TMP/lockstate"
export LIMIT_FILE="$TMP/limit-user.conf"
export DURATION_FILE="$TMP/duration.conf"
export LOG_FILE="$TMP/log-limit.txt"
export WS_LOG_FILE="$TMP/ws-stunnel.log"
export RUN_LOCK_DIR="$TMP/run"
export LASTSCAN_FILE="$TMP/run/lastscan"
export ACTIVE_MAPPING_DIR="$TMP/active"
export SS_FIXTURE="$TMP/fixture"
export DEFAULT_LIMIT=1
export MIN_SESSION_AGE_SEC=75
export STATUS_NOTIF_LIB=/nonexistent/status-notif.sh

T0=$(date -d "2026-11-30 12:00:00" +%s)

# build_fixture "local_port remote_port idle_sec pid" ... ; arg2=1 omits idle data
build_fixture() {
    local rows="$1" no_idle="${2:-0}" lp rp idle pid
    : > "$TMP/fixture.plain"
    : > "$TMP/fixture.idle"
    : > "$TMP/fixture.ps"
    while read -r lp rp idle pid; do
        [ -n "${lp:-}" ] || continue
        printf 'ESTAB 0 0 127.0.0.1:22 127.0.0.1:%s users:(("sshd",pid=%s,fd=4),("sshd",pid=%s,fd=4))\n' \
            "$rp" "$pid" "$((pid - 1))" >> "$TMP/fixture.plain"
        if [ "$no_idle" != "1" ]; then
            printf 'ESTAB 0 0 127.0.0.1:22 127.0.0.1:%s\n' "$rp" >> "$TMP/fixture.idle"
            printf '\t cubic wscale:9,9 bytes_sent:1 lastsnd:%s lastrcv:%s\n' \
                "$((idle + 2))" "$idle" >> "$TMP/fixture.idle"
        fi
        printf ' %s   100  300 root     sshd: alice [priv]\n' "$((pid - 1))" >> "$TMP/fixture.ps"
        printf ' %s  %s  300 alice    sshd: alice\n' "$pid" "$((pid - 1))" >> "$TMP/fixture.ps"
    done <<< "$rows"
}

mapping() {
    local backend_port="$1" source_port="$2" ip="$3" tok
    tok=$(printf '%032d' "$((RANDOM * RANDOM))")
    printf '%s|%s\n' "$tok" "$ip" > "$TMP/active/$backend_port-$source_port-$tok"
}

tick() {
    NOW_EPOCH="$1" PATH="$TMP/bin:$PATH" bash "$REPO_ROOT/tendang.sh" >/dev/null 2>&1
}

reset_state() {
    rm -rf "$TMP/active" "$TMP/run"
    mkdir -p "$TMP/active" "$TMP/run"
    : > "$TMP/log-limit.txt"
    : > "$TMP/actions.log"
    : > "$TMP/ws-stunnel.log"
    rm -f "$TMP/lockstate"/*
}

verdict() {
    if grep -q '^usermod -L' "$TMP/actions.log" 2>/dev/null; then echo "LOCK"; return; fi
    if grep -q ' - WARN ' "$TMP/log-limit.txt" 2>/dev/null; then echo "WARN"; return; fi
    echo "AMAN"
}

fail=0
expect() {
    local want="$1" got="$2" label="$3"
    if [ "$want" = "$got" ]; then
        echo "  [OK]   $label -> $got"
    else
        echo "  [FAIL] $label -> harap $want, dapat $got"
        sed 's/^/         /' "$TMP/log-limit.txt"
        fail=1
    fi
}

two_scans() { tick "$T0"; tick $((T0 + 300)); }

echo "Regresi false-positive SSH AutoKill"

# 1: satu perangkat, dua socket, IP publik sama
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 140.213.43.6
build_fixture "43001 43001 5 1002
43002 43002 5 1004"
two_scans
expect AMAN "$(verdict)" "dua socket, IP publik sama"

# 2: loopback tanpa mapping = atribusi tidak diketahui
reset_state
build_fixture "43001 43001 5 1002
43002 43002 5 1004"
two_scans
expect AMAN "$(verdict)" "loopback tanpa mapping"

# 3: dual-stack satu perangkat
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 2404:6800:4003:c00::1a
build_fixture "43001 43001 5 1002
43002 43002 5 1004"
two_scans
expect AMAN "$(verdict)" "satu perangkat dual-stack"

# 4: rotasi CGNAT satu /16, socket lama idle
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 140.213.51.226
build_fixture "43001 43001 400 1002
43002 43002 3 1004"
two_scans
expect AMAN "$(verdict)" "rotasi CGNAT /16, satu socket idle"

# 5: rotasi privacy address IPv6 dalam satu /64
reset_state
mapping 22 43001 2404:6800:4003:c00::1a
mapping 22 43002 2404:6800:4003:c00::9f
build_fixture "43001 43001 400 1002
43002 43002 3 1004"
two_scans
expect AMAN "$(verdict)" "rotasi privacy address IPv6 dalam /64"

# 6: KONTROL POSITIF dua perangkat beda /16, keduanya aktif
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 36.71.10.20
build_fixture "43001 43001 3 1002
43002 43002 4 1004"
two_scans
expect LOCK "$(verdict)" "dua perangkat nyata beda /16"

# 7: dua perangkat nyata satu /16, keduanya aktif
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 140.213.51.226
build_fixture "43001 43001 3 1002
43002 43002 4 1004"
two_scans
expect LOCK "$(verdict)" "dua perangkat nyata satu /16"

# 8: strike 2 tidak sah bila identitas berubah total
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 36.71.10.20
build_fixture "43001 43001 3 1002
43002 43002 4 1004"
tick "$T0"
rm -f "$TMP/active"/*
mapping 22 43001 182.1.2.3
mapping 22 43002 114.122.10.15
build_fixture "43001 43001 3 1002
43002 43002 4 1004"
tick $((T0 + 300))
expect WARN "$(verdict)" "identitas berubah total, strike direset"

# 9: tanpa data idle, dua IP aktif tetap LOCK
reset_state
mapping 22 43001 140.213.43.6
mapping 22 43002 36.71.10.20
build_fixture "43001 43001 3 1002
43002 43002 4 1004" 1
two_scans
expect LOCK "$(verdict)" "tanpa data idle, tetap LOCK"

if [ "$fail" -ne 0 ]; then
    echo "FAIL: regresi false-positive SSH AutoKill"
    exit 1
fi
echo "PASS: SSH AutoKill tidak menghitung satu perangkat sebagai multi-device"
