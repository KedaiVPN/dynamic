#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# 1. Test format_ssh_exp from menu-ssh.sh
mkdir -p "$TMP/bin" "$TMP/etc/ssh"
cat > "$TMP/etc/expired-users.db" <<'EOF'
trialUser1 ssh 1795935486
EOF

cat > "$TMP/bin/chage" <<'EOF'
#!/bin/bash
echo "Account expires                                 : Nov 30, 2026"
EOF
chmod +x "$TMP/bin/chage"

# Rewrite /etc/expired-users.db path in isolated copy of format_ssh_exp
sed -n '/^function format_ssh_exp/,/^}/p' "$REPO_ROOT/menu-ssh.sh" \
  | sed "s|/etc/expired-users.db|$TMP/etc/expired-users.db|g" > "$TMP/format_fn.sh"

PATH="$TMP/bin:$PATH" bash -c "
source '$TMP/format_fn.sh'
got_db=\$(format_ssh_exp trialUser1)
expected_db=\$(date -d '@1795935486' '+%d %b %y %H:%M')
[[ \"\$got_db\" == \"\$expected_db\" ]] || { echo \"FAIL format_ssh_exp db: got '\$got_db' expected '\$expected_db'\"; exit 1; }
got_fallback=\$(format_ssh_exp normalUser)
[[ \"\$got_fallback\" == \"Nov 30, 2026\" ]] || { echo \"FAIL format_ssh_exp fallback: got '\$got_fallback'\"; exit 1; }
"

# 2. Test api-ssh-delete.sh kills session and refuses DB removal when userdel fails
sed \
  -e "s|/etc/expired-users.db|$TMP/etc/expired-users.db|g" \
  -e "s|/etc/ssh/limit-user.conf|$TMP/etc/ssh/limit-user.conf|g" \
  "$REPO_ROOT/api-modules/api-ssh-delete.sh" > "$TMP/api-ssh-delete.sh"
chmod +x "$TMP/api-ssh-delete.sh"

printf 'trialUser1 ssh 1795935486\n' > "$TMP/etc/expired-users.db"
printf 'trialUser1 1\n' > "$TMP/etc/ssh/limit-user.conf"

cat > "$TMP/bin/id" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$TMP/bin/loginctl" <<'EOF'
#!/bin/bash
echo "loginctl $*" >> "$TMP_LOG"
exit 0
EOF
real_pid=$(python3 -c 'import subprocess; p = subprocess.Popen(["sleep", "30"]); print(p.pid)')
cat > "$TMP/bin/ps" <<EOF
#!/bin/bash
echo "$real_pid"
EOF
cat > "$TMP/bin/userdel" <<'EOF'
#!/bin/bash
echo "userdel $*" >> "$TMP_LOG"
exit 8
EOF
chmod +x "$TMP/bin/id" "$TMP/bin/loginctl" "$TMP/bin/ps" "$TMP/bin/userdel"

export TMP_LOG="$TMP/actions.log"
: > "$TMP_LOG"
set +e
out_fail=$(PATH="$TMP/bin:$PATH" "$TMP/api-ssh-delete.sh" trialUser1)
rc_fail=$?
set -e
[[ $rc_fail -ne 0 ]] || { echo "FAIL: expected non-zero exit when userdel fails"; exit 1; }
grep -q '"status": "error"' <<< "$out_fail" || { echo "FAIL: expected error JSON, got $out_fail"; exit 1; }
grep -q '^trialUser1 ssh ' "$TMP/etc/expired-users.db" || { echo "FAIL: DB entry deleted despite userdel failure"; exit 1; }
grep -q '^loginctl terminate-user trialUser1' "$TMP_LOG" || { echo "FAIL: loginctl terminate-user not called"; exit 1; }
if kill -0 "$real_pid" 2>/dev/null; then
    kill -9 "$real_pid" 2>/dev/null || true
    echo "FAIL: active PID $real_pid was not killed"
    exit 1
fi
grep -q '^userdel -f trialUser1' "$TMP_LOG" || { echo "FAIL: userdel -f not called"; exit 1; }

# 3. Succeeds when userdel -f returns 0
cat > "$TMP/bin/userdel" <<'EOF'
#!/bin/bash
echo "userdel $*" >> "$TMP_LOG"
exit 0
EOF
chmod +x "$TMP/bin/userdel"

out_ok=$(PATH="$TMP/bin:$PATH" "$TMP/api-ssh-delete.sh" trialUser1)
grep -q '"status": "success"' <<< "$out_ok" || { echo "FAIL: expected success JSON, got $out_ok"; exit 1; }
! grep -q '^trialUser1 ' "$TMP/etc/expired-users.db" || { echo "FAIL: DB entry not removed after userdel -f succeeded"; exit 1; }
! grep -q '^trialUser1 ' "$TMP/etc/ssh/limit-user.conf" || { echo "FAIL: limit-user entry not removed after userdel -f succeeded"; exit 1; }

# 4. Verify menu-ssh.sh, del-slowdns.sh, and xp.sh contain expected safeguards
grep -q 'function format_ssh_exp()' "$REPO_ROOT/menu-ssh.sh"
grep -q 'userdel -f "\$Pengguna"' "$REPO_ROOT/menu-ssh.sh"
grep -q '"\$target_uid" -lt 1000' "$REPO_ROOT/menu-ssh.sh"
grep -q 'loginctl terminate-user "\$Pengguna"' "$REPO_ROOT/del-slowdns.sh"
grep -q 'userdel_rc' "$REPO_ROOT/xp.sh"

echo "PASS: trial expiry display and active-session-safe deletion"
