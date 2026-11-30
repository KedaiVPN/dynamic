#!/bin/bash
# =========================================
# Quick Setup | Script Setup Manager
# Edition : Stable Edition V1.0
# Auther  : Kedai SSH
# (C) Copyright 2022
# =========================================
LOG_ROOT="${LOGCLEANER_LOG_DIR:-/var/log}"
MAX_BYTES="${LOGCLEANER_MAX_BYTES:-5242880}"
KEEP_ACCESS_LINES="${LOGCLEANER_KEEP_ACCESS_LINES:-25000}"
KEEP_WS_LINES="${LOGCLEANER_KEEP_WS_LINES:-20000}"
KEEP_AUTH_LINES="${LOGCLEANER_KEEP_AUTH_LINES:-10000}"
KEEP_F2B_LINES="${LOGCLEANER_KEEP_F2B_LINES:-5000}"

trim_log_in_place() {
    local file="$1"
    local max_bytes="$2"
    local keep_lines="$3"
    local size tmp

    [ -f "$file" ] || return 0
    size=$(stat -c%s "$file" 2>/dev/null || wc -c < "$file" 2>/dev/null || echo 0)
    [[ "$size" =~ ^[0-9]+$ ]] || size=0
    if [ "$size" -le "$max_bytes" ]; then
        return 0
    fi

    tmp=$(mktemp "${file}.trim.XXXXXX" 2>/dev/null) || return 0
    if tail -n "$keep_lines" "$file" > "$tmp" 2>/dev/null; then
        cat "$tmp" > "$file" 2>/dev/null || true
    fi
    rm -f "$tmp"
    echo "$file trim (kept last $keep_lines lines)"
}

trim_log_in_place "${LOG_ROOT}/xray/access.log" "$MAX_BYTES" "$KEEP_ACCESS_LINES"
trim_log_in_place "${LOG_ROOT}/xray/access2.log" "$MAX_BYTES" "$KEEP_ACCESS_LINES"
trim_log_in_place "${LOG_ROOT}/ws-stunnel.log" "$MAX_BYTES" "$KEEP_WS_LINES"
trim_log_in_place "${LOG_ROOT}/auth.log" "$MAX_BYTES" "$KEEP_AUTH_LINES"
trim_log_in_place "${LOG_ROOT}/fail2ban.log" "$MAX_BYTES" "$KEEP_F2B_LINES"

while IFS= read -r log; do
    [ -f "$log" ] || continue
    case "$log" in
        "${LOG_ROOT}/xray/access.log"|"${LOG_ROOT}/xray/access2.log"|"${LOG_ROOT}/ws-stunnel.log"|"${LOG_ROOT}/auth.log"|"${LOG_ROOT}/fail2ban.log")
            continue
            ;;
    esac
    echo "$log clear"
    : > "$log"
done < <(find "$LOG_ROOT" -type f -name '*.log' 2>/dev/null)

while IFS= read -r log; do
    [ -f "$log" ] || continue
    echo "$log clear"
    : > "$log"
done < <(find "$LOG_ROOT" -type f -name '*.err' 2>/dev/null)

while IFS= read -r log; do
    [ -f "$log" ] || continue
    echo "$log clear"
    : > "$log"
done < <(find "$LOG_ROOT" -type f -name 'mail.*' 2>/dev/null)

for sysf in "${LOG_ROOT}/syslog" "${LOG_ROOT}/btmp" "${LOG_ROOT}/messages" "${LOG_ROOT}/debug"; do
    [ -e "$sysf" ] || continue
    : > "$sysf"
done

bcc=$(date)
echo ""
echo "Successfully clean log at $bcc"
if [ -t 1 ]; then
    sleep 0.5
    clear
fi
echo ""