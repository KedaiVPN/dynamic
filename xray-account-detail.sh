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
    local limit_dir="${6:-${XRAY_LIMIT_DIR:-/etc/xray/limit}}"
    local xray_bin="${XRAY_BINARY:-/usr/local/bin/xray}"
    local api_server="${XRAY_API_SERVER:-127.0.0.1:10085}"
    local online_ttl="${XRAY_ONLINE_TTL_SEC:-90}"
    local mode_file="${XRAY_AUTOLOCK_MODE_FILE:-/etc/xray/autolock-mode.conf}"
    local disable_api="${XRAY_DISABLE_ONLINE_API:-0}"
    local disable_ss="${XRAY_DISABLE_SS:-0}"
    local marker marker_grpc title

    [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || return 2

    case "$protocol" in
        vmess) marker="#vms"; marker_grpc="#vmsg"; title="User Vmess Login" ;;
        vless) marker="#vls"; marker_grpc="#vlsg"; title="User Vless Login" ;;
        trojan) marker="#tr"; marker_grpc="#trg"; title="User Trojan Login" ;;
    esac

    local BIYellow='\033[1;93m' BIGreen='\033[1;92m' BIRed='\033[1;91m' BIWhite='\033[1;97m' Dim='\033[0;37m' NC='\033[0m'
    _xray_ui_box_header "${title^^}"

    local entries
    entries=$(python3 - "$protocol" "$config_file" "$access_log" "$marker" "$marker_grpc" "$window_sec" "$now_epoch" "$limit_dir" "$xray_bin" "$api_server" "$online_ttl" "$mode_file" "$disable_api" "$disable_ss" <<'PY'
import datetime
import ipaddress
import json
import os
import re
import subprocess
import sys

(
    proto,
    config_file,
    access_log,
    m1,
    m2,
    win_s,
    now_s,
    limit_dir,
    xray_bin,
    api_server,
    ttl_s,
    mode_file,
    disable_api_s,
    disable_ss_s,
) = sys.argv[1:15]

window = int(win_s) if win_s.isdigit() and int(win_s) > 0 else 300
now_ts = int(now_s) if now_s.isdigit() else int(datetime.datetime.now().timestamp())
online_ttl = int(ttl_s) if ttl_s.isdigit() and int(ttl_s) > 0 else 90
disable_api = disable_api_s == "1"
disable_ss = disable_ss_s == "1"
cutoff = now_ts - window
warn_ttl = 900
ss_ports = {"80", "443", "8080", "8880", "2080", "2082"}
CF_NETWORKS = tuple(
    ipaddress.ip_network(cidr)
    for cidr in (
        "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22",
        "141.101.64.0/18", "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20",
        "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13",
        "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
        "2400:cb00::/32", "2606:4700::/32", "2803:f800::/32", "2405:b500::/32",
        "2405:8100::/32", "2a06:98c0::/29", "2c0f:f248::/32",
    )
)

detect_mode = "balanced"
if mode_file and os.path.isfile(mode_file):
    try:
        with open(mode_file, "r", errors="replace") as f:
            raw_m = f.read().strip().lower()
        if raw_m in ("balanced", "strict"):
            detect_mode = raw_m
    except OSError:
        pass

users = set()
if config_file and os.path.isfile(config_file):
    with open(config_file, "r", errors="replace") as f:
        for line in f:
            parts = line.split()
            if len(parts) >= 2 and parts[0] in (m1, m2):
                users.add(parts[1])

def read_kv_int(path):
    res = {}
    if not path or not os.path.isfile(path):
        return res
    with open(path, "r", errors="replace") as f:
        for line in f:
            p = line.split()
            if len(p) >= 2 and p[1].isdigit():
                res[p[0]] = int(p[1])
    return res

ip_map = read_kv_int(os.path.join(limit_dir, f"ip-{proto}")) if limit_dir else {}
warn_map = read_kv_int(os.path.join(limit_dir, f"warn-{proto}")) if limit_dir else {}
limit_rows = {}
if limit_dir:
    lim_path = os.path.join(limit_dir, proto)
    if os.path.isfile(lim_path):
        with open(lim_path, "r", errors="replace") as f:
            for line in f:
                p = line.split()
                if len(p) >= 4:
                    q = int(p[3]) if p[3].isdigit() else None
                    c5 = int(p[4]) if len(p) >= 5 and p[4].isdigit() else None
                    limit_rows[p[0]] = (q, c5)

def resolve_ip_limit(user):
    if user in ip_map:
        return ip_map[user]
    row = limit_rows.get(user)
    if not row:
        return 0
    quota, col5 = row
    if col5 is not None and 1 <= col5 <= 100:
        return col5
    if quota is None or quota == 0:
        return 0
    if quota <= 200:
        return 1
    if quota <= 400:
        return 2
    return 4

def norm_ip_info(addr):
    addr = addr.strip()
    if not addr:
        return None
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
    try:
        ip_obj = ipaddress.ip_address(addr)
    except ValueError:
        return None
    if isinstance(ip_obj, ipaddress.IPv6Address) and ip_obj.ipv4_mapped is not None:
        ip_obj = ip_obj.ipv4_mapped
    if ip_obj.is_loopback or ip_obj.is_unspecified:
        return None
    if ip_obj.version == 4:
        ip_str = str(ip_obj)
        net24 = str(ipaddress.ip_network(f"{ip_str}/24", strict=False))
        net16 = str(ipaddress.ip_network(f"{ip_str}/16", strict=False))
        return (ip_str, 4, net24, ip_str, net16)
    ip_str = str(ip_obj)
    net64 = str(ipaddress.ip_network(f"{ip_str}/64", strict=False))
    net48 = str(ipaddress.ip_network(f"{ip_str}/48", strict=False))
    return (net64, 6, net64, ip_str, net48)

def collect_ss_status():
    if disable_ss:
        return False, {}, False
    try:
        lp = subprocess.run(["ss", "-H", "-tln"], capture_output=True, text=True, timeout=2)
        if lp.returncode != 0:
            return False, {}, False
        has_listener = any(
            len(parts) >= 4 and parts[0] == "LISTEN" and parts[3].rsplit(":", 1)[-1] in ss_ports
            for parts in (line.split() for line in lp.stdout.splitlines())
        )
        if not has_listener:
            return False, {}, False
        sp = subprocess.run(["ss", "-H", "-tnoi", "state", "established"], capture_output=True, text=True, timeout=2)
        if sp.returncode != 0:
            return False, {}, False
    except (OSError, subprocess.SubprocessError):
        return False, {}, False

    by_ip = {}
    cf_active = False
    current = None
    for raw in sp.stdout.splitlines():
        if not raw.strip():
            continue
        if raw[0].isspace() and current is not None:
            for key, pat in (("lastrcv", r"\blastrcv:(\d+)\b"), ("lastack", r"\blastack:(\d+)\b")):
                m = re.search(pat, raw)
                if m:
                    current[key] = int(m.group(1))
            rm = re.search(r"\bretrans:(\d+)/(\d+)\b", raw)
            if rm:
                current["retrans"] = int(rm.group(1))
            continue
        fields = raw.split()
        if fields[0] in ("State", "Recv-Q", "Netid"):
            current = None
            continue
        if fields[0] == "ESTAB":
            fields = fields[1:]
        elif not fields[0].isdigit():
            current = None
            continue
        if len(fields) < 4 or ":" not in fields[2] or ":" not in fields[3]:
            current = None
            continue
        if fields[2].rsplit(":", 1)[-1] not in ss_ports:
            current = None
            continue
        info = norm_ip_info(fields[3])
        if info is None:
            current = None
            continue
        disp = info[3]
        try:
            ip_obj = ipaddress.ip_address(disp)
            if any(ip_obj in net for net in CF_NETWORKS):
                cf_active = True
                current = None
                continue
        except ValueError:
            pass
        rec = {"lastrcv": None, "lastack": None, "retrans": 0}
        by_ip.setdefault(info[0], []).append(rec)
        current = rec
    return True, by_ip, cf_active

def merge_record(bucket, info, ts, is_live):
    ip_id, fam, sub, disp, sub16 = info
    rec = bucket.get(ip_id)
    if rec is None:
        bucket[ip_id] = {
            "hits": 1,
            "first_ts": ts,
            "last_ts": ts,
            "family": fam,
            "subnet": sub,
            "subnet16": sub16,
            "display_ips": {disp},
            "is_live": is_live,
        }
    else:
        rec["hits"] += 1
        if ts < rec["first_ts"]:
            rec["first_ts"] = ts
        if ts > rec["last_ts"]:
            rec["last_ts"] = ts
        rec["display_ips"].add(disp)
        if is_live:
            rec["is_live"] = True
        if "subnet16" not in rec:
            rec["subnet16"] = sub16

def evaluate_identities(ip_dict):
    if not ip_dict:
        return 0, 0, 0
    if detect_mode == "balanced":
        by_group = {}
        final_map = {}
        for ip_id, rec in ip_dict.items():
            grp = (rec["family"], rec.get("subnet16") or rec["subnet"])
            by_group.setdefault(grp, []).append((ip_id, rec))
        for (fam, _), items in by_group.items():
            if len(items) == 1:
                ip_id, rec = items[0]
                final_map[ip_id] = rec
                continue
            if fam == 4:
                same_subnet24 = len({rec["subnet"] for _, rec in items}) == 1
                grace_sec = 5 if same_subnet24 else 20
            else:
                grace_sec = 20
            events = []
            for _, rec in items:
                events.append((rec["first_ts"], 1))
                events.append((rec["last_ts"] + grace_sec, -1))
            events.sort(key=lambda x: (x[0], x[1]))
            cur = 0
            max_conc = 0
            for _, delta in events:
                cur += delta
                if cur > max_conc:
                    max_conc = cur
            if max_conc <= 1:
                items_sorted = sorted(items, key=lambda kv: (kv[1]["last_ts"], kv[0]))
                rep_ip, rep_rec = items_sorted[-1]
                merged = dict(rep_rec)
                merged["display_ips"] = set(rep_rec["display_ips"])
                merged["first_ts"] = min(r["first_ts"] for _, r in items)
                merged["hits"] = sum(r["hits"] for _, r in items)
                for _, r in items:
                    merged["display_ips"].update(r["display_ips"])
                if any(r.get("is_live", False) for _, r in items):
                    merged["is_live"] = True
                final_map[rep_ip] = merged
            else:
                for ip_id, rec in items:
                    final_map[ip_id] = rec
    else:
        final_map = ip_dict

    v4_count = sum(1 for rec in final_map.values() if rec["family"] == 4)
    v6_count = sum(1 for rec in final_map.values() if rec["family"] == 6)
    if detect_mode == "balanced":
        effective = max(v4_count, v6_count)
    else:
        effective = v4_count + v6_count
    return effective, v4_count, v6_count

ss_ok, ss_by_ip, ss_cf_active = collect_ss_status()

def ss_ip_state(ip_id):
    if not ss_ok:
        return ""
    socks = ss_by_ip.get(ip_id, [])
    if not socks:
        return "CF" if ss_cf_active else "STALE"
    for s in socks:
        lr = s.get("lastrcv")
        la = s.get("lastack")
        rt = s.get("retrans", 0)
        if lr is not None and lr < 25000 and rt == 0:
            return "FLOW"
        if la is not None and la < 25000 and rt == 0:
            return "IDLE-OK"
    if all(s.get("lastrcv") is None and s.get("lastack") is None for s in socks):
        return "FLOW"
    return "STALE"

api_ok = False
live_by_user = {}
if users and not disable_api and xray_bin and os.path.isfile(xray_bin) and os.access(xray_bin, os.X_OK):
    try:
        proc = subprocess.run(
            [xray_bin, "api", "statsonlineiplist", f"--server={api_server}", "-all"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            payload = json.loads(proc.stdout)
            users_list = payload.get("users")
            if isinstance(users_list, list):
                api_ok = True
                for uobj in users_list:
                    if not isinstance(uobj, dict):
                        continue
                    email = uobj.get("email") or ""
                    if email not in users:
                        continue
                    for entry in (uobj.get("ips") or []):
                        if not isinstance(entry, dict):
                            continue
                        raw_ip = entry.get("ip") or ""
                        last_seen = entry.get("lastSeen", entry.get("last_seen", now_ts))
                        try:
                            last_seen = int(last_seen)
                        except (TypeError, ValueError):
                            last_seen = now_ts
                        info = norm_ip_info(raw_ip)
                        if info is None:
                            continue
                        if last_seen > 0 and (now_ts - last_seen) > online_ttl:
                            if ss_ip_state(info[0]) not in ("FLOW", "IDLE-OK"):
                                continue
                        ts_val = last_seen if last_seen > 0 else now_ts
                        merge_record(live_by_user.setdefault(email, {}), info, ts_val, True)
        else:
            err_txt = (proc.stderr or "") + (proc.stdout or "")
            if "-all" in err_txt and "not defined" in err_txt and len(users) <= 25:
                api_ok = True
                for email in sorted(users):
                    p2 = subprocess.run(
                        [xray_bin, "api", "statsonlineiplist", f"--server={api_server}", "-email", email],
                        capture_output=True,
                        text=True,
                        timeout=2,
                    )
                    if p2.returncode != 0 or not p2.stdout.strip():
                        continue
                    d2 = json.loads(p2.stdout)
                    ips_map = d2.get("ips")
                    if isinstance(ips_map, dict):
                        for raw_ip, last_seen in ips_map.items():
                            try:
                                last_seen = int(last_seen)
                            except (TypeError, ValueError):
                                last_seen = now_ts
                            info = norm_ip_info(raw_ip)
                            if info is None:
                                continue
                            if last_seen > 0 and (now_ts - last_seen) > online_ttl:
                                if ss_ip_state(info[0]) not in ("FLOW", "IDLE-OK"):
                                    continue
                            ts_val = last_seen if last_seen > 0 else now_ts
                            merge_record(live_by_user.setdefault(email, {}), info, ts_val, True)
    except Exception:
        pass

log_by_user = {}
if users and access_log and os.path.isfile(access_log):
    line_re = re.compile(
        r"^(\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2})(?:\.\d+)?\s+(?:from\s+)?(\S+)\s+accepted\s+.*\bemail:\s*(\S+)"
    )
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
            info = norm_ip_info(src)
            if info is None:
                continue
            merge_record(log_by_user.setdefault(email, {}), info, ts, False)

print(f"META|{detect_mode}|{1 if api_ok else 0}|{online_ttl}|{window}")

active_users = sorted(set(live_by_user.keys()) | set(log_by_user.keys()))
total_est_hp = 0
warn_users = 0
multi_net_users = 0

for email in active_users:
    live_dict = live_by_user.get(email, {})
    log_dict = log_by_user.get(email, {})
    # Live membership is authoritative for a peer, but the log window still
    # carries handover traces. Evaluate both so a sequential /16 rotation is
    # collapsed instead of being reported as a second device.
    eval_dict = {ip_id: dict(rec) for ip_id, rec in log_dict.items()}
    for ip_id, rec in live_dict.items():
        if detect_mode == "balanced" and ss_ok and ss_ip_state(ip_id) == "STALE":
            continue
        if ip_id in eval_dict:
            merged_rec = dict(rec)
            merged_rec["first_ts"] = min(eval_dict[ip_id]["first_ts"], rec["first_ts"])
            merged_rec["last_ts"] = max(eval_dict[ip_id]["last_ts"], rec["last_ts"])
            merged_rec["display_ips"] = set(eval_dict[ip_id]["display_ips"]) | set(rec["display_ips"])
            eval_dict[ip_id] = merged_rec
        else:
            eval_dict[ip_id] = dict(rec)
    if not eval_dict and live_dict:
        eval_dict = {ip_id: dict(rec) for ip_id, rec in live_dict.items()}

    est_hp, _, _ = evaluate_identities(eval_dict)
    ip_limit = resolve_ip_limit(email)

    live_disp = {}
    live_notes = {}
    for ip_id, rec in live_dict.items():
        note = ss_ip_state(ip_id)
        for disp in rec["display_ips"]:
            live_disp[disp] = rec["family"]
            if note:
                live_notes[disp] = note

    log_disp = {}
    for rec in log_dict.values():
        for disp in rec["display_ips"]:
            if disp not in live_disp:
                log_disp[disp] = rec["family"]

    all_disp = {}
    all_disp.update(live_disp)
    all_disp.update(log_disp)

    # Derive subnets from each displayed address. Collapsed records carry only
    # the representative's subnet, so reading rec["subnet"] under-reports the
    # real span (a /16 handover would look like a single /24).
    def subnet_of(addr, prefix):
        try:
            return str(ipaddress.ip_network(f"{addr}/{prefix}", strict=False))
        except ValueError:
            return ""

    v4_subs = set()
    v4_subs16 = set()
    v6_subs = set()
    for disp, fam in all_disp.items():
        if fam == 4:
            v4_subs.add(subnet_of(disp, 24))
            v4_subs16.add(subnet_of(disp, 16))
        elif fam == 6:
            v6_subs.add(subnet_of(disp, 64))
    total_ips = len(all_disp)

    if total_ips == 1:
        pattern = "SINGLE"
    elif est_hp >= 2:
        if len(v4_subs) <= 1 and not v6_subs:
            pattern = "SAME /24 (STRICT)" if detect_mode == "strict" else "CGNAT CONC"
        else:
            pattern = "MULTI-NET"
            multi_net_users += 1
    else:
        if v4_subs and v6_subs and not (live_disp and log_disp and len(v4_subs) > 1):
            pattern = "DUAL-STACK"
        elif v6_subs and not v4_subs:
            pattern = "IPv6 /64"
        elif v4_subs and len(v4_subs16) == 1 and not v6_subs:
            pattern = "CGNAT /24" if len(v4_subs) == 1 else "CGNAT /16"
        elif live_disp and log_disp:
            pattern = "LIVE+LOG"
        else:
            pattern = "SINGLE"

    warn_ts = warn_map.get(email, 0)
    is_warned = warn_ts > 0 and 0 <= (now_ts - warn_ts) <= warn_ttl
    if is_warned:
        status = "WARN 1/2"
        warn_users += 1
    elif ip_limit > 0 and est_hp > ip_limit:
        status = "OVER LIMIT"
    elif est_hp >= 2 and ip_limit == 0:
        status = "MULTI-HP"
    else:
        status = "SAFE"

    total_est_hp += est_hp
    lim_str = str(ip_limit) if ip_limit > 0 else "UNL"
    print(f"USER|{email}|{est_hp}|{lim_str}|{pattern}|{status}|{len(live_disp)}|{len(log_disp)}")

    ip_rows = [(disp, "LIVE", live_notes.get(disp, "")) for disp in sorted(live_disp.keys())] + [
        (disp, "LOG", "") for disp in sorted(log_disp.keys())
    ]
    for idx, (disp, tag, note) in enumerate(ip_rows):
        branch = "└─" if idx == len(ip_rows) - 1 else "├─"
        print(f"IP|{email}|{branch}|{disp}|{tag}|{note}")

print(f"SUM|{len(active_users)}|{total_est_hp}|{warn_users}|{multi_net_users}")
PY
    )

    local mode_label="Balanced" api_label="OFF (LOG)" ttl_disp="$online_ttl" win_disp="$window_sec"
    local active_cnt=0 total_hp=0 warn_cnt=0 multinet_cnt=0
    local rec_type f1 f2 f3 f4 f5 f6 f7

    while IFS='|' read -r rec_type f1 f2 f3 f4 f5 f6 f7; do
        if [[ "$rec_type" == "META" ]]; then
            [[ "$f1" == "strict" ]] && mode_label="Strict" || mode_label="Balanced"
            local api_color="$BIYellow"
            if [[ "$f2" == "1" ]]; then
                api_label="ON (${f3}s)"
                api_color="$BIGreen"
            else
                api_label="OFF (LOG)"
            fi
            ttl_disp="$f3"
            win_disp="$f4"
            echo -e " ${BIWhite}Mode: ${BIYellow}${mode_label}${NC} | ${BIWhite}LIVE: ${api_color}${api_label}${NC} | ${BIWhite}LOG: ${win_disp}s${NC}"
            echo -e " ${BIYellow}Username         | Est HP    | Pola & Status${NC}"
            _xray_ui_divider
            break
        fi
    done <<< "$entries"

    local has_users=0
    while IFS='|' read -r rec_type f1 f2 f3 f4 f5 f6 f7; do
        case "$rec_type" in
            USER)
                has_users=1
                local st_color="$BIGreen"
                case "$f5" in
                    "WARN 1/2") st_color="$BIRed" ;;
                    "OVER LIMIT"|"MULTI-HP") st_color="$BIYellow" ;;
                esac
                local hp_col="~${f2}/${f3} HP"
                printf " ${BIWhite}%-16s${NC} | %-9s | %-10s %b[%s]%b\n" \
                    "$f1" "$hp_col" "$f4" "$st_color" "$f5" "$NC"
                ;;
            IP)
                local tag_color="$Dim"
                [[ "$f4" == "LIVE" ]] && tag_color="$BIGreen"
                local note_suffix=""
                if [[ -n "${f5:-}" ]]; then
                    local note_color="$Dim"
                    [[ "$f5" == "STALE" ]] && note_color="$BIYellow"
                    [[ "$f5" == "FLOW" ]] && note_color="$BIGreen"
                    note_suffix=" ${note_color}(${f5})${NC}"
                fi
                printf "   %s %-36s %b[%s]%b%b\n" "$f2" "$f3" "$tag_color" "$f4" "$NC" "$note_suffix"
                ;;
            SUM)
                active_cnt="$f1"
                total_hp="$f2"
                warn_cnt="$f3"
                multinet_cnt="$f4"
                ;;
        esac
    done <<< "$entries"

    if (( has_users == 0 )); then
        echo -e " ${BIYellow}No active ${protocol^} user login${NC}"
    else
        _xray_ui_divider
        echo -e " ${BIWhite}Active: ${active_cnt} akun | Est: ~${total_hp} HP | Warn: ${warn_cnt} | Multi-Net: ${multinet_cnt}${NC}"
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
