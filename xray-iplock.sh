#!/usr/bin/env bash
set -euo pipefail

# License check on live host (bypassed when running unit tests with custom paths)
if [[ -z "${XRAY_CONFIG:-}" && -f /usr/local/bin/cek-lisensi ]]; then
    /usr/local/bin/cek-lisensi --check-only || exit 1
fi

XRAY_CONFIG="${XRAY_CONFIG:-/etc/xray/config.json}"
XRAY_LIMIT_DIR="${XRAY_LIMIT_DIR:-/etc/xray/limit}"
XRAY_ACCESS_LOG="${XRAY_ACCESS_LOG:-/var/log/xray/access.log}"
XRAY_EXP_DB="${XRAY_EXP_DB:-/etc/expired-users.db}"
XRAY_AUTOLOCK_DURATION_FILE="${XRAY_AUTOLOCK_DURATION_FILE:-/etc/xray/autolock-duration.conf}"
XRAY_AUTOLOCK_DISABLED_FILE="${XRAY_AUTOLOCK_DISABLED_FILE:-/etc/xray/autolock-disabled}"
XRAY_IPLOCK_LOG="${XRAY_IPLOCK_LOG:-/root/log-xray-iplock.txt}"
XRAY_IPLOCK_WINDOW_SEC="${XRAY_IPLOCK_WINDOW_SEC:-120}"
XRAY_IPLOCK_CHECK_INTERVAL_SEC="${XRAY_IPLOCK_CHECK_INTERVAL_SEC:-300}"
XRAY_IPLOCK_SCAN_GRACE_SEC="${XRAY_IPLOCK_SCAN_GRACE_SEC:-5}"
XRAY_IPLOCK_WARN_TTL_SEC="${XRAY_IPLOCK_WARN_TTL_SEC:-900}"
XRAY_IPLOCK_LASTSCAN_FILE="${XRAY_IPLOCK_LASTSCAN_FILE:-/run/xray-iplock.lastscan}"
XRAY_IPLOCK_RUN_LOCK="${XRAY_IPLOCK_RUN_LOCK:-/run/xray-iplock.lock}"
XRAY_SKIP_RESTART="${XRAY_SKIP_RESTART:-0}"
XRAY_NOW_EPOCH="${XRAY_NOW_EPOCH:-}"

if [[ -f "$XRAY_AUTOLOCK_DISABLED_FILE" ]]; then
    exit 0
fi

[[ -f "$XRAY_CONFIG" ]] || exit 0

STATUS_NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"
if [[ -f "$STATUS_NOTIF_LIB" ]]; then
    # shellcheck disable=SC1090
    . "$STATUS_NOTIF_LIB"
fi

mkdir -p "$XRAY_LIMIT_DIR"
mkdir -p "$(dirname "$XRAY_IPLOCK_RUN_LOCK")" "$(dirname "$XRAY_IPLOCK_LASTSCAN_FILE")" "$(dirname "$XRAY_IPLOCK_LOG")"
touch "$XRAY_IPLOCK_LOG"

for proto in vmess vless trojan; do
    touch \
        "${XRAY_LIMIT_DIR}/${proto}" \
        "${XRAY_LIMIT_DIR}/lock-${proto}" \
        "${XRAY_LIMIT_DIR}/iplock-${proto}" \
        "${XRAY_LIMIT_DIR}/ip-${proto}" \
        "${XRAY_LIMIT_DIR}/warn-${proto}" \
        "${XRAY_LIMIT_DIR}/lastunlock-${proto}"
done

if command -v flock >/dev/null 2>&1; then
    exec 9>"$XRAY_IPLOCK_RUN_LOCK"
    flock -n 9 || exit 0
fi

if [[ "$XRAY_NOW_EPOCH" =~ ^[0-9]+$ ]]; then
    NOW_EPOCH="$XRAY_NOW_EPOCH"
else
    NOW_EPOCH=$(date +%s)
fi

DURATION_MIN=5
if [[ -r "$XRAY_AUTOLOCK_DURATION_FILE" ]]; then
    raw_dur=$(tr -dc '0-9' < "$XRAY_AUTOLOCK_DURATION_FILE" 2>/dev/null || true)
    if [[ "$raw_dur" =~ ^[0-9]+$ ]] && (( raw_dur > 0 )); then
        DURATION_MIN="$raw_dur"
    fi
fi
LOCK_SEC=$((DURATION_MIN * 60))

format_ts() {
    date -d "@$1" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf '%s' "$1"
}

remove_user_config() {
    local proto="$1" user="$2"
    case "$proto" in
        vmess)
            sed -i "/^[[:space:]]*#vms $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            sed -i "/^[[:space:]]*#vmsg $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            sed -i "/^[[:space:]]*### $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            ;;
        vless)
            sed -i "/^[[:space:]]*#vls $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            sed -i "/^[[:space:]]*#vlsg $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            ;;
        trojan)
            sed -i "/^[[:space:]]*#tr $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            sed -i "/^[[:space:]]*#trg $user /,/^[[:space:]]*},{/d" "$XRAY_CONFIG"
            ;;
    esac
}

inject_user_config() {
    local proto="$1" user="$2" uuid="$3" exp="$4"
    case "$proto" in
        vmess)
            grep -qE "^[[:space:]]*#vms ${user} " "$XRAY_CONFIG" || \
                sed -i '/#vmess$/a\#vms '"$user $exp"'\
},{"id": "'"$uuid"'","alterId": 0,"email": "'"$user"'"' "$XRAY_CONFIG"
            grep -qE "^[[:space:]]*#vmessworry$" "$XRAY_CONFIG" && ! grep -qE "^[[:space:]]*### ${user} " "$XRAY_CONFIG" && \
                sed -i '/#vmessworry$/a\### '"$user $exp"'\
},{"id": "'"$uuid"'","alterId": 0,"email": "'"$user"'"' "$XRAY_CONFIG" || true
            grep -qE "^[[:space:]]*#vmesskuota$" "$XRAY_CONFIG" && ! grep -qE "^[[:space:]]*### ${user} " "$XRAY_CONFIG" && \
                sed -i '/#vmesskuota$/a\### '"$user $exp"'\
},{"id": "'"$uuid"'","alterId": 0,"email": "'"$user"'"' "$XRAY_CONFIG" || true
            grep -qE "^[[:space:]]*#vmsg ${user} " "$XRAY_CONFIG" || \
                sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp"'\
},{"id": "'"$uuid"'","alterId": 0,"email": "'"$user"'"' "$XRAY_CONFIG"
            ;;
        vless)
            grep -qE "^[[:space:]]*#vls ${user} " "$XRAY_CONFIG" || \
                sed -i '/#vless$/a\#vls '"$user $exp"'\
},{"id": "'"$uuid"'","email": "'"$user"'"' "$XRAY_CONFIG"
            grep -qE "^[[:space:]]*#vlsg ${user} " "$XRAY_CONFIG" || \
                sed -i '/#vlessgrpc$/a\#vlsg '"$user $exp"'\
},{"id": "'"$uuid"'","email": "'"$user"'"' "$XRAY_CONFIG"
            ;;
        trojan)
            grep -qE "^[[:space:]]*#tr ${user} " "$XRAY_CONFIG" || \
                sed -i '/#trojanws$/a\#tr '"$user $exp"'\
},{"password": "'"$uuid"'","email": "'"$user"'"' "$XRAY_CONFIG"
            grep -qE "^[[:space:]]*#trg ${user} " "$XRAY_CONFIG" || \
                sed -i '/#trojangrpc$/a\#trg '"$user $exp"'\
},{"password": "'"$uuid"'","email": "'"$user"'"' "$XRAY_CONFIG"
            ;;
    esac
}

NEED_RESTART=0
NOW_FMT=$(format_ts "$NOW_EPOCH")
JUST_UNLOCKED_CSV=""

# Phase 1: Auto-unlock expired temporary IP locks (runs every minute via cron)
for proto in vmess vless trojan; do
    iplock_file="${XRAY_LIMIT_DIR}/iplock-${proto}"
    lock_file="${XRAY_LIMIT_DIR}/lock-${proto}"
    limit_file="${XRAY_LIMIT_DIR}/${proto}"
    warn_file="${XRAY_LIMIT_DIR}/warn-${proto}"
    tmp_iplock=$(mktemp "${iplock_file}.XXXXXX")
    : > "$tmp_iplock"

    while read -r user uuid exp unlock_epoch _; do
        [[ -n "${user:-}" && -n "${uuid:-}" && -n "${exp:-}" ]] || continue
        if ! [[ "${unlock_epoch:-}" =~ ^[0-9]+$ ]]; then
            unlock_epoch=0
        fi
        if (( NOW_EPOCH >= unlock_epoch )); then
            # Do not unlock if bandwidth-locked or deleted/expired
            if awk -v u="$user" '$1==u {f=1; exit} END{exit !f}' "$lock_file" 2>/dev/null; then
                continue
            fi
            user_exists=0
            if awk -v u="$user" '$1==u {f=1; exit} END{exit !f}' "$limit_file" 2>/dev/null; then
                user_exists=1
            elif [[ -r "$XRAY_EXP_DB" ]] && awk -v u="$user" -v p="$proto" '$1==u && $2==p {f=1; exit} END{exit !f}' "$XRAY_EXP_DB" 2>/dev/null; then
                user_exists=1
            fi
            if (( user_exists == 0 )); then
                continue
            fi

            inject_user_config "$proto" "$user" "$uuid" "$exp"
            sed -i "/^${user} /d" "$warn_file"
            JUST_UNLOCKED_CSV="${JUST_UNLOCKED_CSV:+${JUST_UNLOCKED_CSV},}${proto}:${user}"
            echo "${NOW_FMT} ${proto} ${user} unlocked (ip-autolock expired)" >> "$XRAY_IPLOCK_LOG"
            if declare -F send_account_status_notif >/dev/null 2>&1; then
                send_account_status_notif "$proto" "$user" "unlocked" "autolock_expired" "{}"
            fi
            NEED_RESTART=1
        else
            echo "$user $uuid $exp $unlock_epoch" >> "$tmp_iplock"
        fi
    done < "$iplock_file"

    mv "$tmp_iplock" "$iplock_file"
done

# Gate Phase 2 multi-login detection to run every 5 minutes (default 300s)
RUN_SCAN=1
if [[ -r "$XRAY_IPLOCK_LASTSCAN_FILE" ]]; then
    last_scan=$(tr -dc '0-9' < "$XRAY_IPLOCK_LASTSCAN_FILE" 2>/dev/null || true)
    scan_threshold=$((XRAY_IPLOCK_CHECK_INTERVAL_SEC - XRAY_IPLOCK_SCAN_GRACE_SEC))
    if (( scan_threshold < 0 )); then
        scan_threshold=0
    fi
    if [[ "$last_scan" =~ ^[0-9]+$ ]] && (( NOW_EPOCH >= last_scan )) && (( NOW_EPOCH - last_scan < scan_threshold )); then
        RUN_SCAN=0
    fi
fi

if (( RUN_SCAN == 1 )); then
    printf '%s\n' "$NOW_EPOCH" > "$XRAY_IPLOCK_LASTSCAN_FILE"

    # Phase 2: 2-Strike multi-login IP detection across all protocols
    ACTIONS=$(python3 - "$XRAY_CONFIG" "$XRAY_LIMIT_DIR" "$XRAY_ACCESS_LOG" "$XRAY_IPLOCK_WINDOW_SEC" "$NOW_EPOCH" "$XRAY_IPLOCK_WARN_TTL_SEC" "$JUST_UNLOCKED_CSV" <<'PY'
import datetime
import os
import re
import sys

config_file, limit_dir, access_log, win_s, now_s, ttl_s, unlocked_csv = sys.argv[1:8]
window = int(win_s) if win_s.isdigit() and int(win_s) > 0 else 120
warn_ttl = int(ttl_s) if ttl_s.isdigit() and int(ttl_s) > 0 else 900
now_ts = int(now_s) if now_s.isdigit() else int(datetime.datetime.now().timestamp())
global_cutoff = now_ts - window

just_unlocked = set()
for item in unlocked_csv.split(","):
    if ":" in item:
        p, u = item.split(":", 1)
        just_unlocked.add((p, u))

if not os.path.isfile(config_file):
    sys.exit(0)

PROTO_MARKERS = {
    "vmess": ("#vms", "#vmsg"),
    "vless": ("#vls", "#vlsg"),
    "trojan": ("#tr", "#trg"),
}
MARKER_TO_PROTO = {m: p for p, ms in PROTO_MARKERS.items() for m in ms}

# Parse active users in config.json (preserving uuid and exp)
active_cfg = {"vmess": {}, "vless": {}, "trojan": {}}
with open(config_file, "r", errors="replace") as f:
    lines = f.readlines()

for i, line in enumerate(lines):
    parts = line.split()
    if len(parts) < 2 or parts[0] not in MARKER_TO_PROTO:
        continue
    proto = MARKER_TO_PROTO[parts[0]]
    user = parts[1]
    exp = parts[2] if len(parts) >= 3 else ""
    if user in active_cfg[proto]:
        continue
    uuid_val = ""
    if i + 1 < len(lines):
        m = re.search(r'"(?:id|password)"\s*:\s*"([^"]+)"', lines[i + 1])
        if m:
            uuid_val = m.group(1)
    if uuid_val:
        active_cfg[proto][user] = (uuid_val, exp)

def read_kv_int(path):
    res = {}
    if not os.path.isfile(path):
        return res
    with open(path, "r", errors="replace") as f:
        for line in f:
            p = line.split()
            if len(p) >= 2 and p[1].isdigit():
                res[p[0]] = int(p[1])
    return res

def read_user_set(path):
    res = set()
    if not os.path.isfile(path):
        return res
    with open(path, "r", errors="replace") as f:
        for line in f:
            p = line.split()
            if p:
                res.add(p[0])
    return res

def resolve_ip_limit(proto, user, ip_map, limit_rows):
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

candidates = {}  # user -> [(proto, uuid, exp, ip_limit, min_ts, valid_warn)]
warn_maps = {}   # proto -> {user: warn_ts}
clear_ops = []

for proto in ("vmess", "vless", "trojan"):
    ip_map = read_kv_int(os.path.join(limit_dir, f"ip-{proto}"))
    bw_locked = read_user_set(os.path.join(limit_dir, f"lock-{proto}"))
    ip_locked = read_user_set(os.path.join(limit_dir, f"iplock-{proto}"))
    warn_map = read_kv_int(os.path.join(limit_dir, f"warn-{proto}"))
    warn_maps[proto] = warn_map

    limit_rows = {}
    lim_path = os.path.join(limit_dir, proto)
    if os.path.isfile(lim_path):
        with open(lim_path, "r", errors="replace") as f:
            for line in f:
                p = line.split()
                if len(p) >= 4:
                    q = int(p[3]) if p[3].isdigit() else None
                    c5 = int(p[4]) if len(p) >= 5 and p[4].isdigit() else None
                    limit_rows[p[0]] = (q, c5)

    for w_user in sorted(warn_map):
        if (
            w_user not in active_cfg[proto]
            or w_user in bw_locked
            or w_user in ip_locked
            or (proto, w_user) in just_unlocked
            or resolve_ip_limit(proto, w_user, ip_map, limit_rows) <= 0
        ):
            clear_ops.append((proto, w_user))

    for user, (uuid_val, exp) in active_cfg[proto].items():
        if user in bw_locked or user in ip_locked or (proto, user) in just_unlocked:
            continue
        ip_limit = resolve_ip_limit(proto, user, ip_map, limit_rows)
        if ip_limit <= 0:
            continue
        warn_ts = warn_map.get(user, 0)
        valid_warn = warn_ts > 0 and 0 < (now_ts - warn_ts) <= warn_ttl
        min_ts = max(global_cutoff, warn_ts + 1) if valid_warn else global_cutoff
        candidates.setdefault(user, []).append((proto, uuid_val, exp, ip_limit, min_ts, valid_warn))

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

seen_ips = {}  # (proto, user) -> set(ip)
if candidates and os.path.isfile(access_log):
    line_re = re.compile(
        r"^(\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2})\s+(?:from\s+)?(\S+)\s+accepted\s+.*\bemail:\s*(\S+)"
    )
    with open(access_log, "r", errors="replace") as f:
        for line in f:
            if " accepted " not in line or " email: " not in line:
                continue
            m = line_re.match(line)
            if not m:
                continue
            ts_str, src, email = m.groups()
            if email not in candidates:
                continue
            ip = norm_ip(src)
            if not ip or ip in ("127.0.0.1", "::1", "localhost"):
                continue
            try:
                ts = int(datetime.datetime.strptime(ts_str, "%Y/%m/%d %H:%M:%S").timestamp())
            except ValueError:
                continue
            if ts > now_ts + 60:
                continue
            for proto, uuid_val, exp, ip_limit, min_ts, _ in candidates[email]:
                if ts >= min_ts:
                    seen_ips.setdefault((proto, email), set()).add(ip)

for proto, w_user in clear_ops:
    print(f"CLEAR|{proto}|{w_user}")

for email, entries in sorted(candidates.items()):
    for proto, uuid_val, exp, ip_limit, _, valid_warn in entries:
        ips = sorted(seen_ips.get((proto, email), set()))
        if len(ips) > ip_limit:
            kind = "LOCK" if valid_warn else "WARN"
            print(f"{kind}|{proto}|{email}|{uuid_val}|{exp}|{len(ips)}|{ip_limit}|{','.join(ips)}")
        elif email in warn_maps.get(proto, {}):
            print(f"CLEAR|{proto}|{email}")
PY
)

    if [[ -n "$ACTIONS" ]]; then
        while IFS='|' read -r action proto user uuid exp ip_count ip_limit ips_csv; do
            [[ -n "$action" && -n "$proto" && -n "$user" ]] || continue
            warn_file="${XRAY_LIMIT_DIR}/warn-${proto}"
            iplock_file="${XRAY_LIMIT_DIR}/iplock-${proto}"
            case "$action" in
                CLEAR)
                    sed -i "/^${user} /d" "$warn_file"
                    ;;
                WARN)
                    sed -i "/^${user} /d" "$warn_file"
                    echo "$user $NOW_EPOCH $ip_count $ips_csv" >> "$warn_file"
                    echo "${NOW_FMT} ${proto} ${user} warning 1/2 (ip ${ip_count}/${ip_limit}: ${ips_csv})" >> "$XRAY_IPLOCK_LOG"
                    ;;
                LOCK)
                    remove_user_config "$proto" "$user"
                    sed -i "/^${user} /d" "$warn_file" "$iplock_file"
                    unlock_epoch=$((NOW_EPOCH + LOCK_SEC))
                    echo "$user $uuid $exp $unlock_epoch" >> "$iplock_file"
                    echo "${NOW_FMT} ${proto} ${user} locked ${DURATION_MIN}m (ip ${ip_count}/${ip_limit}: ${ips_csv})" >> "$XRAY_IPLOCK_LOG"
                    if declare -F send_account_status_notif >/dev/null 2>&1; then
                        send_account_status_notif "$proto" "$user" "locked" "multi_ip" "{\"ip_count\":${ip_count},\"ip_limit\":${ip_limit},\"duration_min\":${DURATION_MIN},\"ips\":\"${ips_csv}\"}"
                    fi
                    NEED_RESTART=1
                    ;;
            esac
        done <<< "$ACTIONS"
    fi
fi

if (( NEED_RESTART == 1 )) && [[ "$XRAY_SKIP_RESTART" != "1" ]]; then
    systemctl restart xray >/dev/null 2>&1 || true
fi
