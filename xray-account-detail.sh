#!/usr/bin/env bash
# Shared read-only helpers for Xray account detail and active user menus.
# config.json remains the source of truth for active accounts; lock-<protocol>
# remains the source of truth after a bandwidth lock removes an account from it.

xray_format_exp() {
    local protocol="$1" user="$2" fallback_exp="${3:-}"
    local exp_db="${4:-/etc/expired-users.db}"
    local exp_raw="" converted_ts=""

    if [[ -r "$exp_db" ]]; then
        exp_raw=$(awk -v u="$user" -v p="$protocol" '
            $1 == u && $2 == p {
                val = ""
                for (i = 3; i <= NF; i++) {
                    val = (val == "" ? $i : val " " $i)
                }
            }
            END { if (val != "") print val }
        ' "$exp_db" 2>/dev/null | tr -d '\r')
    fi

    if [[ "$exp_raw" =~ ^[0-9]+$ ]]; then
        date -d "@$exp_raw" "+%d %b %y %H:%M" 2>/dev/null && return 0
    elif [[ -n "$exp_raw" ]]; then
        converted_ts=$(date -d "$exp_raw" +%s 2>/dev/null || true)
        if [[ "$converted_ts" =~ ^[0-9]+$ ]]; then
            date -d "@$converted_ts" "+%d %b %y %H:%M" 2>/dev/null && return 0
        fi
    fi

    if [[ -n "$fallback_exp" ]]; then
        converted_ts=$(date -d "$fallback_exp" "+%d %b %y" 2>/dev/null || true)
        if [[ -n "$converted_ts" ]]; then
            printf '%s\n' "$converted_ts"
        else
            printf '%s\n' "$fallback_exp"
        fi
        return 0
    fi

    printf 'N/A\n'
}

xray_account_detail_lookup() {
    local protocol="$1" user="$2"
    local config_file="${3:-/etc/xray/config.json}"
    local limit_dir="${4:-/etc/xray/limit}"
    local exp_db="${5:-/etc/expired-users.db}"
    local marker limit_file lock_file record marker_line json_line

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2
    [[ "$user" =~ ^[A-Za-z0-9_-]+$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms" ;;
        vless) marker="#vls" ;;
        trojan) marker="#tr" ;;
    esac

    limit_file="${limit_dir}/${protocol}"
    lock_file="${limit_dir}/lock-${protocol}"

    DETAIL_UUID=""
    DETAIL_EXP=""
    DETAIL_EXP_DISPLAY=""
    DETAIL_QUOTA="N/A"
    DETAIL_IP_LIMIT="N/A"
    DETAIL_STATE="active"

    # A locked Xray account is intentionally absent from config.json. Read its
    # durable limit record first and return it as locked without treating it as
    # a missing account.
    record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$lock_file" 2>/dev/null || true)
    if [[ -n "$record" ]]; then
        read -r _ DETAIL_UUID DETAIL_EXP DETAIL_QUOTA DETAIL_IP_LIMIT _ <<< "$record"
        DETAIL_STATE="locked"
        DETAIL_EXP_DISPLAY=$(xray_format_exp "$protocol" "$user" "$DETAIL_EXP" "$exp_db")
        return 0
    fi

    marker_line=$(awk -v marker="$marker" -v u="$user" '$1 == marker && $2 == u { print; exit }' "$config_file" 2>/dev/null || true)
    [[ -n "$marker_line" ]] || return 1

    DETAIL_EXP=$(awk '{ print $3 }' <<< "$marker_line")
    json_line=$(awk -v marker="$marker" -v u="$user" '
        $1 == marker && $2 == u { want=1; next }
        want && /"(id|password)"/ { print; exit }
    ' "$config_file" 2>/dev/null || true)
    DETAIL_UUID=$(sed -nE 's/.*"(id|password)"[[:space:]]*:[[:space:]]*"([^"]+)".*/\2/p' <<< "$json_line")
    [[ -n "$DETAIL_UUID" ]] || return 1

    record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$limit_file" 2>/dev/null || true)
    if [[ -n "$record" ]]; then
        read -r _ _ DETAIL_EXP DETAIL_QUOTA DETAIL_IP_LIMIT _ <<< "$record"
    fi

    DETAIL_EXP_DISPLAY=$(xray_format_exp "$protocol" "$user" "$DETAIL_EXP" "$exp_db")
    return 0
}

xray_list_accounts_table() {
    local protocol="$1"
    local config_file="${2:-/etc/xray/config.json}"
    local limit_dir="${3:-/etc/xray/limit}"
    local exp_db="${4:-/etc/expired-users.db}"
    local marker marker_grpc lock_file

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms"; marker_grpc="#vmsg" ;;
        vless) marker="#vls"; marker_grpc="#vlsg" ;;
        trojan) marker="#tr"; marker_grpc="#trg" ;;
    esac
    lock_file="${limit_dir}/lock-${protocol}"

    echo "USERNAME          EXP DATE          STATUS"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

    local count=0
    local user fallback_exp status exp_display
    while IFS='|' read -r user fallback_exp status; do
        [[ -n "$user" ]] || continue
        exp_display=$(xray_format_exp "$protocol" "$user" "$fallback_exp" "$exp_db")
        printf "%-17s %-17s %s\n" "$user" "$exp_display" "$status"
        count=$((count + 1))
    done < <(
        awk -v m1="$marker" -v m2="$marker_grpc" -v lock_file="$lock_file" '
            BEGIN {
                if (lock_file != "") {
                    while ((getline line < lock_file) > 0) {
                        split(line, f, /[ \t]+/)
                        if (f[1] != "" && !(f[1] in seen_locked)) {
                            seen_locked[f[1]] = 1
                            locked[f[1]] = f[3]
                            order[++n] = f[1]
                        }
                    }
                    close(lock_file)
                }
            }
            ($1 == m1 || $1 == m2) && $2 != "" {
                u = $2
                if (!(u in seen_locked) && !(u in active)) {
                    active[u] = $3
                    order[++n] = u
                }
            }
            END {
                for (i = 1; i <= n; i++) {
                    u = order[i]
                    if (u in seen_locked) {
                        printf "%s|%s|LOCKED\n", u, locked[u]
                    } else {
                        printf "%s|%s|UNLOCKED\n", u, active[u]
                    }
                }
            }
        ' <(cat "$config_file" 2>/dev/null || true)
    )

    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    echo "Account number: $count user"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
}

xray_check_user_logins() {
    local protocol="$1"
    local config_file="${2:-/etc/xray/config.json}"
    local access_log="${3:-/var/log/xray/access.log}"
    local window_sec="${4:-${XRAY_CHECK_WINDOW_SEC:-300}}"
    local now_epoch="${5:-}"
    local marker marker_grpc title

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms"; marker_grpc="#vmsg"; title="User Vmess Login" ;;
        vless) marker="#vls"; marker_grpc="#vlsg"; title="User Vless Login" ;;
        trojan) marker="#tr"; marker_grpc="#trg"; title="User Trojan Login" ;;
    esac

    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    printf "\E[0;41;36m          %-17s        \E[0m\n" "$title"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    printf "%-15s | %s\n" "Username" "IP Address"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

    local entries
    entries=$(python3 - "$config_file" "$access_log" "$marker" "$marker_grpc" "$window_sec" "$now_epoch" <<'PY'
import datetime
import os
import re
import sys

config_file, access_log, m1, m2, win_s, now_s = sys.argv[1:7]
window = int(win_s) if win_s.isdigit() and int(win_s) > 0 else 300
now_ts = int(now_s) if now_s.isdigit() else int(datetime.datetime.now().timestamp())
cutoff = now_ts - window

users = set()
if os.path.isfile(config_file):
    with open(config_file, "r", errors="replace") as f:
        for line in f:
            parts = line.split()
            if len(parts) >= 2 and parts[0] in (m1, m2):
                users.add(parts[1])

if not users or not os.path.isfile(access_log):
    sys.exit(0)

def norm_ip(addr):
    addr = addr.strip()
    if addr.startswith("tcp:") or addr.startswith("udp:"):
        addr = addr[4:]
    if addr.startswith("["):
        end = addr.find("]")
        if end != -1:
            addr = addr[1:end]
    elif ":" in addr:
        if addr.count(":") == 1:
            addr = addr.rsplit(":", 1)[0]
        else:
            head, tail = addr.rsplit(":", 1)
            if tail.isdigit() and "." in head:
                addr = head
    if addr.startswith("::ffff:"):
        addr = addr[7:]
    return addr

line_re = re.compile(
    r"^(\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2})\s+(?:from\s+)?(\S+)\s+accepted\s+.*\bemail:\s*(\S+)"
)
pairs = set()
with open(access_log, "r", errors="replace") as f:
    for line in f:
        if " accepted " not in line or " email: " not in line:
            continue
        m = line_re.match(line)
        if not m:
            continue
        ts_str, src, email = m.groups()
        if email not in users:
            continue
        try:
            ts = int(datetime.datetime.strptime(ts_str, "%Y/%m/%d %H:%M:%S").timestamp())
        except ValueError:
            continue
        if ts < cutoff or ts > now_ts + 60:
            continue
        ip = norm_ip(src)
        if ip:
            pairs.add((email, ip))

for email, ip in sorted(pairs):
    print(f"{email}|{ip}")
PY
    )

    if [[ -n "$entries" ]]; then
        while IFS='|' read -r user ip; do
            [[ -n "$user" ]] || continue
            printf "%-15s | %s\n" "$user" "$ip"
        done <<< "$entries"
    else
        echo " No active ${protocol^} user login"
    fi

    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
}
