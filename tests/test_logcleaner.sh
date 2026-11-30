#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/xray" "$TMP/nginx"

# Small protected logs (< max bytes) must remain completely intact
printf 'old_access_1\nnew_access_2\n' > "$TMP/xray/access.log"
printf 'old_ws_1\nnew_ws_2\n' > "$TMP/ws-stunnel.log"
printf 'old_auth_1\nnew_auth_2\n' > "$TMP/auth.log"
printf 'old_f2b_1\nnew_f2b_2\n' > "$TMP/fail2ban.log"
printf 'nginx_line\n' > "$TMP/nginx/access.log"
printf 'err_line\n' > "$TMP/xray/error.err"
printf 'syslog_line\n' > "$TMP/syslog"

ACCESS_INODE_BEFORE="$(stat -c '%i' "$TMP/xray/access.log")"

LOGCLEANER_LOG_DIR="$TMP" \
LOGCLEANER_MAX_BYTES=1024 \
LOGCLEANER_KEEP_ACCESS_LINES=5 \
LOGCLEANER_KEEP_WS_LINES=4 \
LOGCLEANER_KEEP_AUTH_LINES=3 \
LOGCLEANER_KEEP_F2B_LINES=2 \
bash "$REPO_DIR/logcleaner.sh" >/dev/null

# Protected logs under threshold remain untouched
grep -q '^old_access_1$' "$TMP/xray/access.log"
grep -q '^new_access_2$' "$TMP/xray/access.log"
grep -q '^old_ws_1$' "$TMP/ws-stunnel.log"
grep -q '^old_auth_1$' "$TMP/auth.log"
grep -q '^old_f2b_1$' "$TMP/fail2ban.log"
[[ "$(stat -c '%i' "$TMP/xray/access.log")" == "$ACCESS_INODE_BEFORE" ]]

# Non-protected logs are cleared
[[ ! -s "$TMP/nginx/access.log" ]]
[[ ! -s "$TMP/xray/error.err" ]]
[[ ! -s "$TMP/syslog" ]]

# Oversized protected logs trim oldest lines (top) and keep newest lines (bottom) with same inode
: > "$TMP/xray/access.log"
for i in $(seq 1 80); do
    printf '2026/11/30 08:30:%02d 1.2.3.4:0 accepted tcp:1.1.1.1:443 email: line_%02d\n' $((i % 60)) "$i" >> "$TMP/xray/access.log"
done

: > "$TMP/ws-stunnel.log"
for i in $(seq 1 60); do
    printf '2026-11-30 08:30:00|CONNECT|%d|10.0.0.%d\n' $((40000 + i)) $((i % 250)) >> "$TMP/ws-stunnel.log"
done

LOGCLEANER_LOG_DIR="$TMP" \
LOGCLEANER_MAX_BYTES=512 \
LOGCLEANER_KEEP_ACCESS_LINES=5 \
LOGCLEANER_KEEP_WS_LINES=4 \
bash "$REPO_DIR/logcleaner.sh" >/dev/null

# Same inode preserved (safe for open Xray/ws-stunnel append FDs)
[[ "$(stat -c '%i' "$TMP/xray/access.log")" == "$ACCESS_INODE_BEFORE" ]]

# Oldest lines removed, newest 5 lines kept for access.log
[[ "$(wc -l < "$TMP/xray/access.log")" -eq 5 ]]
! grep -q 'line_01$' "$TMP/xray/access.log"
grep -q 'line_76$' "$TMP/xray/access.log"
grep -q 'line_80$' "$TMP/xray/access.log"

# Oldest lines removed, newest 4 lines kept for ws-stunnel.log
[[ "$(wc -l < "$TMP/ws-stunnel.log")" -eq 4 ]]
! grep -q '|40001|' "$TMP/ws-stunnel.log"
grep -q '|40057|' "$TMP/ws-stunnel.log"
grep -q '|40060|' "$TMP/ws-stunnel.log"

# clearlog.sh also trims protected logs instead of wiping them
for i in $(seq 1 40); do
    printf '2026/11/30 08:31:%02d 1.2.3.4:0 accepted tcp:1.1.1.1:443 email: clr_%02d\n' $((i % 60)) "$i" >> "$TMP/xray/access.log"
done

LOGCLEANER_LOG_DIR="$TMP" \
LOGCLEANER_MAX_BYTES=512 \
LOGCLEANER_KEEP_ACCESS_LINES=5 \
bash "$REPO_DIR/clearlog.sh" >/dev/null

[[ "$(wc -l < "$TMP/xray/access.log")" -eq 5 ]]
! grep -q 'clr_01$' "$TMP/xray/access.log"
grep -q 'clr_40$' "$TMP/xray/access.log"

echo "PASS: test_logcleaner"
