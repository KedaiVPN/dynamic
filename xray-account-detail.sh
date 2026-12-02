#!/usr/bin/env bash
# Shared read-only helpers for Xray account detail and active user menus.
# config.json remains the source of truth for active accounts; lock-<protocol>
# remains the source of truth after a bandwidth lock removes an account from it.

_xray_ui_box_header() {
    local title="$1"
    local inner=58
    local label="> ${title} <"
    local len=${#label}
    local left=$(( (inner - len) / 2 ))
    local right=$(( inner - len - left ))
    local BIRed='\033[1;91m' BIWhite='\033[1;97m' UWhite='\033[4;37m' NC='\033[0m'
    echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
    printf '%b ║%*s%b%b%s%b%*s%b║%b\n' "$BIRed" "$left" '' "$BIWhite" "$UWhite" "$label" "$NC" "$right" '' "$BIRed" "$NC"
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
}

_xray_ui_box_footer() {
    local BIRed='\033[1;91m' NC='\033[0m'
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
}

_xray_ui_divider() {
    local BIRed='\033[1;91m' NC='\033[0m'
    echo -e "${BIRed} ════════════════════════════════════════════════════════════${NC}"
}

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

xray_resolve_ip_limit() {
    local protocol="$1" user="$2"
    local limit_dir="${3:-/etc/xray/limit}"
    local quota_hint="${4:-}"
    local col5_hint="${5:-}"
    local ip_file="${limit_dir}/ip-${protocol}"
    local limit_file="${limit_dir}/${protocol}"
    local lock_file="${limit_dir}/lock-${protocol}"
    local explicit_limit="" record=""

    if [[ -r "$ip_file" ]]; then
        explicit_limit=$(awk -v u="$user" '$1 == u { val = $2 } END { if (val != "") print val }' "$ip_file" 2>/dev/null | tr -d '\r')
        if [[ "$explicit_limit" =~ ^[0-9]+$ ]]; then
            printf '%s\n' "$explicit_limit"
            return 0
        fi
    fi

    if [[ -z "$quota_hint" && -z "$col5_hint" ]]; then
        record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$limit_file" 2>/dev/null || true)
        if [[ -z "$record" ]]; then
            record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$lock_file" 2>/dev/null || true)
        fi
        if [[ -n "$record" ]]; then
            read -r _ _ _ quota_hint col5_hint _ <<< "$record"
        fi
    fi

    if [[ "$col5_hint" =~ ^[0-9]+$ ]] && (( col5_hint >= 1 && col5_hint <= 100 )); then
        printf '%s\n' "$col5_hint"
        return 0
    fi

    if [[ "$quota_hint" =~ ^[0-9]+$ ]]; then
        if (( quota_hint == 0 )); then
            printf '0\n'
        elif (( quota_hint <= 200 )); then
            printf '1\n'
        elif (( quota_hint <= 400 )); then
            printf '2\n'
        else
            printf '4\n'
        fi
        return 0
    fi

    printf '0\n'
}

xray_account_detail_lookup() {
    local protocol="$1" user="$2"
    local config_file="${3:-/etc/xray/config.json}"
    local limit_dir="${4:-/etc/xray/limit}"
    local exp_db="${5:-/etc/expired-users.db}"
    local marker limit_file lock_file iplock_file record marker_line json_line col5_val

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2
    [[ "$user" =~ ^[A-Za-z0-9_-]+$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms" ;;
        vless) marker="#vls" ;;
        trojan) marker="#tr" ;;
    esac

    limit_file="${limit_dir}/${protocol}"
    lock_file="${limit_dir}/lock-${protocol}"
    iplock_file="${limit_dir}/iplock-${protocol}"

    DETAIL_UUID=""
    DETAIL_EXP=""
    DETAIL_EXP_DISPLAY=""
    DETAIL_QUOTA="N/A"
    DETAIL_IP_LIMIT="N/A"
    DETAIL_STATE="active"
    col5_val=""

    # A locked Xray account (bandwidth or IP multi-login) is intentionally absent
    # from config.json. Read its lock record first and return it as locked.
    record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$lock_file" 2>/dev/null || true)
    if [[ -n "$record" ]]; then
        read -r _ DETAIL_UUID DETAIL_EXP DETAIL_QUOTA col5_val _ <<< "$record"
        DETAIL_STATE="locked"
        DETAIL_IP_LIMIT=$(xray_resolve_ip_limit "$protocol" "$user" "$limit_dir" "$DETAIL_QUOTA" "$col5_val")
        DETAIL_EXP_DISPLAY=$(xray_format_exp "$protocol" "$user" "$DETAIL_EXP" "$exp_db")
        return 0
    fi

    record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$iplock_file" 2>/dev/null || true)
    if [[ -n "$record" ]]; then
        read -r _ DETAIL_UUID DETAIL_EXP _ <<< "$record"
        DETAIL_STATE="locked"
        record=$(awk -v u="$user" '$1 == u { print $0; exit }' "$limit_file" 2>/dev/null || true)
        if [[ -n "$record" ]]; then
            read -r _ _ _ DETAIL_QUOTA col5_val _ <<< "$record"
        fi
        if [[ "$DETAIL_QUOTA" != "N/A" || -r "${limit_dir}/ip-${protocol}" ]]; then
            DETAIL_IP_LIMIT=$(xray_resolve_ip_limit "$protocol" "$user" "$limit_dir" "$DETAIL_QUOTA" "$col5_val")
        fi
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
        read -r _ _ DETAIL_EXP DETAIL_QUOTA col5_val _ <<< "$record"
        DETAIL_IP_LIMIT=$(xray_resolve_ip_limit "$protocol" "$user" "$limit_dir" "$DETAIL_QUOTA" "$col5_val")
    elif [[ -r "${limit_dir}/ip-${protocol}" ]]; then
        DETAIL_IP_LIMIT=$(xray_resolve_ip_limit "$protocol" "$user" "$limit_dir" "" "")
    fi

    DETAIL_EXP_DISPLAY=$(xray_format_exp "$protocol" "$user" "$DETAIL_EXP" "$exp_db")
    return 0
}

xray_list_accounts_table() {
    local protocol="$1"
    local config_file="${2:-/etc/xray/config.json}"
    local limit_dir="${3:-/etc/xray/limit}"
    local exp_db="${4:-/etc/expired-users.db}"
    local marker marker_grpc lock_file iplock_file

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms"; marker_grpc="#vmsg" ;;
        vless) marker="#vls"; marker_grpc="#vlsg" ;;
        trojan) marker="#tr"; marker_grpc="#trg" ;;
    esac
    lock_file="${limit_dir}/lock-${protocol}"
    iplock_file="${limit_dir}/iplock-${protocol}"

    local BIYellow='\033[1;93m' BIWhite='\033[1;97m' NC='\033[0m'
    _xray_ui_box_header "${protocol^^} ACCOUNT LIST"
    echo -e " ${BIYellow}USERNAME          EXP DATE          STATUS${NC}"
    _xray_ui_divider

    local count=0
    local user fallback_exp status exp_display
    while IFS='|' read -r user fallback_exp status; do
        [[ -n "$user" ]] || continue
        exp_display=$(xray_format_exp "$protocol" "$user" "$fallback_exp" "$exp_db")
        printf " %-17s %-17s %s\n" "$user" "$exp_display" "$status"
        count=$((count + 1))
    done < <(
        awk -v m1="$marker" -v m2="$marker_grpc" -v lock_file="$lock_file" -v iplock_file="$iplock_file" '
            BEGIN {
                if (lock_file != "") {
                    while ((getline line < lock_file) > 0) {
                        split(line, f, /[ \t]+/)
                        if (f[1] != "" && !(f[1] in seen_locked)) {
                            seen_locked[f[1]] = "LOCKED (Quota)"
                            locked[f[1]] = f[3]
                            order[++n] = f[1]
                        }
                    }
                    close(lock_file)
                }
                if (iplock_file != "") {
                    while ((getline line < iplock_file) > 0) {
                        split(line, f, /[ \t]+/)
                        if (f[1] != "" && !(f[1] in seen_locked)) {
                            seen_locked[f[1]] = "LOCKED (IP)"
                            locked[f[1]] = f[3]
                            order[++n] = f[1]
                        }
                    }
                    close(iplock_file)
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
                        printf "%s|%s|%s\n", u, locked[u], seen_locked[u]
                    } else {
                        printf "%s|%s|UNLOCKED\n", u, active[u]
                    }
                }
            }
        ' <(cat "$config_file" 2>/dev/null || true)
    )

    _xray_ui_divider
    echo -e " ${BIWhite}Account number: $count user${NC}"
    _xray_ui_box_footer
}

xray_list_deletable_accounts() {
    local protocol="$1"
    local config_file="${2:-/etc/xray/config.json}"
    local limit_dir="${3:-/etc/xray/limit}"
    local marker marker_grpc lock_file iplock_file

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms"; marker_grpc="#vmsg" ;;
        vless) marker="#vls"; marker_grpc="#vlsg" ;;
        trojan) marker="#tr"; marker_grpc="#trg" ;;
    esac
    lock_file="${limit_dir}/lock-${protocol}"
    iplock_file="${limit_dir}/iplock-${protocol}"

    awk -v m1="$marker" -v m2="$marker_grpc" -v lock_file="$lock_file" -v iplock_file="$iplock_file" '
        ($1 == m1 || $1 == m2) && $2 != "" {
            u = $2
            if (!(u in seen)) {
                seen[u] = 1
                exp_map[u] = $3
                state_map[u] = "ACTIVE"
                order[++n] = u
            }
        }
        END {
            if (lock_file != "") {
                while ((getline line < lock_file) > 0) {
                    split(line, f, /[ \t]+/)
                    if (f[1] != "" && !(f[1] in seen)) {
                        seen[f[1]] = 1
                        exp_map[f[1]] = f[3]
                        state_map[f[1]] = "LOCKED-QUOTA"
                        order[++n] = f[1]
                    }
                }
                close(lock_file)
            }
            if (iplock_file != "") {
                while ((getline line < iplock_file) > 0) {
                    split(line, f, /[ \t]+/)
                    if (f[1] != "" && !(f[1] in seen)) {
                        seen[f[1]] = 1
                        exp_map[f[1]] = f[3]
                        state_map[f[1]] = "LOCKED-IP"
                        order[++n] = f[1]
                    }
                }
                close(iplock_file)
            }
            for (i = 1; i <= n; i++) {
                u = order[i]
                printf "%s|%s|%s\n", u, exp_map[u], state_map[u]
            }
        }
    ' <(cat "$config_file" 2>/dev/null || true)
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

    local BIYellow='\033[1;93m' BIWhite='\033[1;97m' NC='\033[0m'
    _xray_ui_box_header "${title^^}"
    echo -e " ${BIYellow}Username        | IP Address${NC}"
    _xray_ui_divider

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
    r"^(\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2})(?:\.\d+)?\s+(?:from\s+)?(\S+)\s+accepted\s+.*\bemail:\s*(\S+)"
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
            printf " %-15s | %s\n" "$user" "$ip"
        done <<< "$entries"
    else
        echo -e " ${BIYellow}No active ${protocol^} user login${NC}"
    fi

    _xray_ui_box_footer
}

xray_autolock_menu() {
    clear && printf '\033[3J'
    local BIRed='\033[1;91m' BIGreen='\033[1;92m' BIYellow='\033[1;93m' BIWhite='\033[1;97m' NC='\033[0m'
    local dur_file="/etc/xray/autolock-duration.conf"
    local mode_file="/etc/xray/autolock-mode.conf"
    local disabled_file="/etc/xray/autolock-disabled"
    local cron_file="/etc/cron.d/xray-iplock"
    local cur_dur="5"
    local cur_mode="balanced"
    local sts="${BIRed}[OFF]${NC}"

    if [[ -r "$dur_file" ]]; then
        local raw_dur
        raw_dur=$(tr -dc '0-9' < "$dur_file" 2>/dev/null || true)
        if [[ "$raw_dur" =~ ^[0-9]+$ ]] && (( raw_dur > 0 )); then
            cur_dur="$raw_dur"
        fi
    fi
    if [[ -r "$mode_file" ]]; then
        local raw_mode
        raw_mode=$(tr -d '[:space:]' < "$mode_file" 2>/dev/null || true)
        if [[ "$raw_mode" == "balanced" || "$raw_mode" == "strict" ]]; then
            cur_mode="$raw_mode"
        fi
    fi

    local mode_label="Balanced"
    [[ "$cur_mode" == "strict" ]] && mode_label="Strict"

    if [[ ! -f "$disabled_file" ]] && grep -q '/usr/bin/xray-iplock' "$cron_file" 2>/dev/null; then
        sts="${BIGreen}[ON - ${cur_dur} Minutes | ${mode_label}]${NC}"
    fi

    _xray_ui_box_header "AUTOLOCK XRAY IP"
    echo -e " ${BIYellow}Status AutoLock : ${sts}"
    _xray_ui_divider
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} AutoLock 5 Minutes (Default)                     ${BIRed}║${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} AutoLock 10 Minutes                              ${BIRed}║${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} AutoLock 15 Minutes                              ${BIRed}║${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Turn Off AutoLock MultiLogin                     ${BIRed}║${NC}"
    printf '%b ║   %b[%b05%b]%b Detection Mode: %b%-8s%b (Balanced/Strict)     %b║%b\n' \
        "$BIRed" "$BIRed" "$BIWhite" "$BIRed" "$BIWhite" "$BIYellow" "$mode_label" "$BIWhite" "$BIRed" "$NC"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Back to Menu                                     ${BIRed}║${NC}"
    _xray_ui_box_footer
    echo ""
    read -rp " Select From Options [1-5 or x] : " opt_al
    echo ""
    case "$opt_al" in
        1|01|2|02|3|03)
            local mins=5
            [[ "$opt_al" == "2" || "$opt_al" == "02" ]] && mins=10
            [[ "$opt_al" == "3" || "$opt_al" == "03" ]] && mins=15
            mkdir -p /etc/xray /etc/xray/limit
            rm -f "$disabled_file" /run/xray-iplock.lastscan \
                /etc/xray/limit/warn-samples-vmess.json \
                /etc/xray/limit/warn-samples-vless.json \
                /etc/xray/limit/warn-samples-trojan.json
            : > /etc/xray/limit/warn-vmess
            : > /etc/xray/limit/warn-vless
            : > /etc/xray/limit/warn-trojan
            echo "$mins" > "$dur_file"
            [[ -f "$mode_file" ]] || echo "balanced" > "$mode_file"
            cat > "$cron_file" <<'EOF'
# Xray AutoLock
* * * * * root /usr/bin/xray-iplock
EOF
            chmod 644 "$cron_file"
            service cron reload >/dev/null 2>&1 || true
            service cron restart >/dev/null 2>&1 || true
            _xray_ui_divider
            echo -e " ${BIGreen}Xray AutoLock : ${BIWhite}${mins} Minutes ${BIYellow}(Check: 5m | ${mode_label})${NC}"
            _xray_ui_divider
            ;;
        4|04)
            mkdir -p /etc/xray /etc/xray/limit
            rm -f "$cron_file" /run/xray-iplock.lastscan \
                /etc/xray/limit/warn-samples-vmess.json \
                /etc/xray/limit/warn-samples-vless.json \
                /etc/xray/limit/warn-samples-trojan.json
            : > /etc/xray/limit/warn-vmess
            : > /etc/xray/limit/warn-vless
            : > /etc/xray/limit/warn-trojan
            touch "$disabled_file"
            service cron reload >/dev/null 2>&1 || true
            service cron restart >/dev/null 2>&1 || true
            _xray_ui_divider
            echo -e " ${BIRed}Xray AutoLock MultiLogin Turned Off${NC}"
            _xray_ui_divider
            ;;
        5|05)
            mkdir -p /etc/xray /etc/xray/limit
            local new_mode="strict"
            local new_label="Strict"
            if [[ "$cur_mode" == "strict" ]]; then
                new_mode="balanced"
                new_label="Balanced"
            fi
            echo "$new_mode" > "$mode_file"
            rm -f /etc/xray/limit/warn-samples-vmess.json \
                /etc/xray/limit/warn-samples-vless.json \
                /etc/xray/limit/warn-samples-trojan.json
            : > /etc/xray/limit/warn-vmess
            : > /etc/xray/limit/warn-vless
            : > /etc/xray/limit/warn-trojan
            _xray_ui_divider
            echo -e " ${BIGreen}Detection Mode : ${BIWhite}${new_label}${NC}"
            _xray_ui_divider
            ;;
        x|X)
            return 0
            ;;
        *)
            echo -e " ${BIRed}Invalid option.${NC}"
            ;;
    esac
    echo ""
    read -n 1 -s -r -p " Press any key to back on menu"
}
