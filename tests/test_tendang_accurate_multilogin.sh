#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/run"
: > "$TMP/limit-user.conf"
echo "5" > "$TMP/autokill-duration.conf"
: > "$TMP/log-limit.txt"
: > "$TMP/ws-stunnel.log"
: > "$TMP/actions.log"

# Spawn a dummy long-lived child process we can let tendang kill in scenario 5
real_kill_pid=$(python3 -c 'import subprocess; p = subprocess.Popen(["sleep", "30"]); print(p.pid)')
real_kill_pid2=$(python3 -c 'import subprocess; p = subprocess.Popen(["sleep", "30"]); print(p.pid)')
trap 'kill -9 "$real_kill_pid" "$real_kill_pid2" 2>/dev/null || true; rm -rf "$TMP"' EXIT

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
cat <<'JEOF'
Nov 29 14:20:00 host dropbear[500]: auth succeeded for 'dropuser' from 127.0.0.1:41001
Nov 29 14:25:00 host dropbear[501]: Exit before auth: Exited normally
JEOF
EOF

chmod +x "$TMP/bin/id" "$TMP/bin/passwd" "$TMP/bin/usermod" "$TMP/bin/journalctl"
mkdir -p "$TMP/lockstate"

export TMP_ACTIONS="$TMP/actions.log"
export TMP_LOCK_STATE="$TMP/lockstate"
export LIMIT_FILE="$TMP/limit-user.conf"
export DURATION_FILE="$TMP/autokill-duration.conf"
export LOG_FILE="$TMP/log-limit.txt"
export WS_LOG_FILE="$TMP/ws-stunnel.log"
export RUN_LOCK_DIR="$TMP/run"
export DEFAULT_LIMIT=1
export MIN_SESSION_AGE_SEC=75

run_tendang() {
    PATH="$TMP/bin:$PATH" bash "$REPO_ROOT/tendang.sh"
}

# --- Scenario 1-4: Should NOT lock any user ---
cat > "$TMP/bin/ss" <<'EOF'
#!/bin/bash
if [[ "$*" == *"-tlnp"* ]]; then
    cat <<'LEOF'
LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=5))
LISTEN 0 1000 0.0.0.0:143 0.0.0.0:* users:(("dropbear",pid=200,fd=3))
LEOF
    exit 0
fi
cat <<'EEOF'
ESTAB 0 0 127.0.0.1:22 127.0.0.1:43024 users:(("sshd",pid=1002,fd=4),("sshd",pid=1001,fd=4))
ESTAB 0 0 103.150.61.67:50824 71.18.251.19:443 users:(("sshd",pid=1002,fd=52))
ESTAB 0 0 103.150.61.67:45504 148.222.160.230:443 users:(("sshd",pid=1002,fd=49))
ESTAB 0 0 127.0.0.1:14786 127.0.0.1:7300 users:(("sshd",pid=1002,fd=11))
ESTAB 0 0 127.0.0.1:22 127.0.0.1:43099 users:(("sshd",pid=1004,fd=4),("sshd",pid=1003,fd=4))
ESTAB 0 0 127.0.0.1:22 127.0.0.1:44001 users:(("sshd",pid=1006,fd=4))
ESTAB 0 0 103.150.61.67:22 36.71.10.20:51111 users:(("sshd",pid=2002,fd=4))
ESTAB 0 0 103.150.61.67:22 36.71.10.20:51112 users:(("sshd",pid=2004,fd=4))
EEOF
EOF

cat > "$TMP/bin/ps" <<'EOF'
#!/bin/bash
cat <<'PEOF'
 1001   100  300 root     sshd: alice [priv]
 1002  1001  300 alice    sshd: alice
 1003   100  300 root     sshd: bob [priv]
 1004  1003  300 bob      sshd: bob
 1005   100   15 root     sshd: bob [priv]
 1006  1005   15 bob      sshd: bob
 2001   100  200 root     sshd: carol [priv]
 2002  2001  200 carol    sshd: carol
 2003   100  180 root     sshd: carol [priv]
 2004  2003  180 carol    sshd: carol
PEOF
EOF
chmod +x "$TMP/bin/ss" "$TMP/bin/ps"

run_tendang
if [[ -s "$TMP/actions.log" ]] || [[ -s "$TMP/log-limit.txt" ]]; then
    echo "FAIL: single-login / same-IP / grace-period user was falsely locked!"
    cat "$TMP/actions.log" "$TMP/log-limit.txt"
    exit 1
fi

# --- Scenario 5: Genuine multi-login (2 mature sessions >= 75s on loopback) MUST lock & kill ---
cat > "$TMP/bin/ss" <<EOF
#!/bin/bash
if [[ "\$*" == *"-tlnp"* ]]; then
    echo 'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=5))'
    exit 0
fi
cat <<EEOF
ESTAB 0 0 127.0.0.1:22 127.0.0.1:51001 users:(("sshd",pid=$real_kill_pid,fd=4))
ESTAB 0 0 127.0.0.1:22 127.0.0.1:51002 users:(("sshd",pid=$real_kill_pid2,fd=4))
EEOF
EOF

cat > "$TMP/bin/ps" <<EOF
#!/bin/bash
cat <<PEOF
 $real_kill_pid   100  200 abuser   sshd: abuser
 $real_kill_pid2  100  120 abuser   sshd: abuser
PEOF
EOF
chmod +x "$TMP/bin/ss" "$TMP/bin/ps"

run_tendang
grep -q '^usermod -L abuser$' "$TMP/actions.log" || { echo "FAIL: abuser not locked"; exit 1; }
grep -q ' - abuser - 2 IPs (Limit: 1) - LOCKED$' "$TMP/log-limit.txt" || { echo "FAIL: lock not logged"; exit 1; }
[[ -f "$TMP/run/abuser.unlock" ]] || { echo "FAIL: unlock metadata missing"; exit 1; }
if kill -0 "$real_kill_pid" 2>/dev/null || kill -0 "$real_kill_pid2" 2>/dev/null; then
    echo "FAIL: abuser PIDs were not killed!"
    exit 1
fi

# --- Scenario 6: Expired unlock metadata triggers automatic unlock in Phase 0 ---
echo $(( $(date +%s) - 5 )) > "$TMP/run/abuser.unlock"
cat > "$TMP/bin/ss" <<'EOF'
#!/bin/bash
if [[ "$*" == *"-tlnp"* ]]; then
    echo 'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=5))'
fi
EOF
chmod +x "$TMP/bin/ss"

run_tendang
grep -q '^usermod -U abuser$' "$TMP/actions.log" || { echo "FAIL: expired lock was not auto-unlocked"; exit 1; }
[[ ! -f "$TMP/run/abuser.unlock" ]] || { echo "FAIL: unlock file not removed after unlock"; exit 1; }
! grep -q 'abuser' "$TMP/log-limit.txt" || { echo "FAIL: log-limit entry not cleared on unlock"; exit 1; }

# Verify sshd_config keepalive tuning in update.sh and ssh-vpn.sh & typo fix in menu-ssh.sh
grep -q 'ClientAliveInterval 20' "$REPO_ROOT/update.sh"
grep -q 'ClientAliveCountMax 3' "$REPO_ROOT/update.sh"
grep -q 'ClientAliveInterval 20' "$REPO_ROOT/ssh-vpn.sh"
grep -q 'ClientAliveCountMax 3' "$REPO_ROOT/ssh-vpn.sh"
! grep -q '/etc/cron.d/tendan\b' "$REPO_ROOT/menu-ssh.sh"

# --- Scenario 7: menu-ssh cek() reads sshd process owners directly + resolves WS IPs ---
cat > "$TMP/ws-stunnel.log" <<'EOF'
2026-11-29|CONNECT|43099|114.10.20.30
2026-11-29|DISCONNECT|43099|114.10.20.30
2026-11-29|CONNECT|44010|182.1.2.3
EOF

cat > "$TMP/bin/ss" <<'EOF'
#!/bin/bash
if [[ "$*" == *"-tlnp"* ]]; then
    cat <<'LEOF'
LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=5))
LISTEN 0 1000 0.0.0.0:143 0.0.0.0:* users:(("dropbear",pid=200,fd=3))
LEOF
    exit 0
fi
cat <<'EEOF'
ESTAB 0 0 127.0.0.1:22 127.0.0.1:43099 users:(("sshd",pid=3002,fd=4),("sshd",pid=3001,fd=4))
ESTAB 0 0 127.0.0.1:22 127.0.0.1:44010 users:(("sshd",pid=3004,fd=4),("sshd",pid=3003,fd=4))
ESTAB 0 0 127.0.0.1:143 127.0.0.1:41001 users:(("dropbear",pid=500,fd=4))
ESTAB 0 0 103.150.61.67:22 1.2.3.4:55555 users:(("sshd",pid=3006,fd=4))
ESTAB 0 0 103.150.61.67:50824 71.18.251.19:443 users:(("sshd",pid=3002,fd=52))
EEOF
EOF

cat > "$TMP/bin/ps" <<'EOF'
#!/bin/bash
cat <<'PEOF'
 3001   100 root     sshd: slowuser [priv]
 3002  3001 slowuser sshd: slowuser
 3003   100 root     sshd: wsuser [priv]
 3004  3003 wsuser   sshd: wsuser
 3005   100 root     sshd: root [priv]
 3006  3005 root     sshd: root
PEOF
EOF
chmod +x "$TMP/bin/ss" "$TMP/bin/ps"

cek_script="$TMP/run_cek.sh"
awk '/^function cek\(\)/,/^}/' "$REPO_ROOT/menu-ssh.sh" > "$cek_script"
sed -i 's/^menu$/true/' "$cek_script"
sed -i 's/^read -n 1.*$/true/' "$cek_script"
cek_out=$(PATH="$TMP/bin:$PATH" bash -c "source '$cek_script'; cek")
grep -qE '^slowuser[[:space:]]+\| 127\.0\.0\.1$' <<< "$cek_out" || { echo "FAIL: slowuser missing in cek()"; echo "$cek_out"; exit 1; }
grep -qE '^wsuser[[:space:]]+\| 182\.1\.2\.3$' <<< "$cek_out" || { echo "FAIL: wsuser real IP missing in cek()"; echo "$cek_out"; exit 1; }
grep -qE '^dropuser[[:space:]]+\| 127\.0\.0\.1$' <<< "$cek_out" || { echo "FAIL: dropuser missing in cek()"; echo "$cek_out"; exit 1; }
! grep -qE '^root[[:space:]]+\|' <<< "$cek_out" || { echo "FAIL: root should not appear in cek()"; echo "$cek_out"; exit 1; }

# --- Scenario 8: 5-minute post-unlock cooldown prevents immediate SSH re-lock ---
: > "$TMP/actions.log"
: > "$TMP/log-limit.txt"
[[ -f "$TMP/run/abuser.lastunlock" ]] || { echo "FAIL: abuser.lastunlock not recorded on unlock"; exit 1; }
cd_pid1=$(python3 -c 'import subprocess; p = subprocess.Popen(["sleep", "30"]); print(p.pid)')
cd_pid2=$(python3 -c 'import subprocess; p = subprocess.Popen(["sleep", "30"]); print(p.pid)')
trap 'kill -9 "$real_kill_pid" "$real_kill_pid2" "$cd_pid1" "$cd_pid2" 2>/dev/null || true; rm -rf "$TMP"' EXIT
cat > "$TMP/bin/ss" <<EOF
#!/bin/bash
if [[ "\$*" == *"-tlnp"* ]]; then
    echo 'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=100,fd=5))'
    exit 0
fi
cat <<EEOF
ESTAB 0 0 127.0.0.1:22 127.0.0.1:52001 users:(("sshd",pid=$cd_pid1,fd=4))
ESTAB 0 0 127.0.0.1:22 127.0.0.1:52002 users:(("sshd",pid=$cd_pid2,fd=4))
EEOF
EOF
cat > "$TMP/bin/ps" <<EOF
#!/bin/bash
cat <<PEOF
 $cd_pid1   100  200 abuser   sshd: abuser
 $cd_pid2   100  150 abuser   sshd: abuser
PEOF
EOF
chmod +x "$TMP/bin/ss" "$TMP/bin/ps"

run_tendang
if grep -q '^usermod -L abuser$' "$TMP/actions.log"; then
    echo "FAIL: abuser was re-locked during 5m post-unlock cooldown" >&2
    exit 1
fi

echo $(( $(date +%s) - 305 )) > "$TMP/run/abuser.lastunlock"
run_tendang
grep -q '^usermod -L abuser$' "$TMP/actions.log" || { echo "FAIL: abuser should be re-locked after 5m cooldown expires"; exit 1; }

echo "PASS: tendang accurate multi-login detection, grace period, lock, kill, auto-unlock, and 5m cooldown"
