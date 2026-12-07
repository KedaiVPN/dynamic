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
XRAY_AUTOLOCK_MODE_FILE="${XRAY_AUTOLOCK_MODE_FILE:-/etc/xray/autolock-mode.conf}"
XRAY_AUTOLOCK_MODE="${XRAY_AUTOLOCK_MODE:-}"
XRAY_AUTOLOCK_DISABLED_FILE="${XRAY_AUTOLOCK_DISABLED_FILE:-/etc/xray/autolock-disabled}"
XRAY_IPLOCK_LOG="${XRAY_IPLOCK_LOG:-/root/log-xray-iplock.txt}"
XRAY_BINARY="${XRAY_BINARY:-/usr/local/bin/xray}"
XRAY_API_SERVER="${XRAY_API_SERVER:-127.0.0.1:10085}"
XRAY_DISABLE_ONLINE_API="${XRAY_DISABLE_ONLINE_API:-0}"
XRAY_IPLOCK_CONFIRM_INTERVAL_SEC="${XRAY_IPLOCK_CONFIRM_INTERVAL_SEC:-15}"
XRAY_IPLOCK_WINDOW_SEC="${XRAY_IPLOCK_WINDOW_SEC:-120}"
XRAY_IPLOCK_SAMPLE_WINDOW_SEC="${XRAY_IPLOCK_SAMPLE_WINDOW_SEC:-75}"
XRAY_IPLOCK_MIN_HITS="${XRAY_IPLOCK_MIN_HITS:-}"
XRAY_IPLOCK_ACTIVE_TAIL_SEC="${XRAY_IPLOCK_ACTIVE_TAIL_SEC:-120}"
XRAY_IPLOCK_MIN_PERSISTENT_SAMPLES="${XRAY_IPLOCK_MIN_PERSISTENT_SAMPLES:-2}"
XRAY_IPLOCK_CHECK_INTERVAL_SEC="${XRAY_IPLOCK_CHECK_INTERVAL_SEC:-300}"
XRAY_IPLOCK_SCAN_GRACE_SEC="${XRAY_IPLOCK_SCAN_GRACE_SEC:-5}"
XRAY_IPLOCK_WARN_TTL_SEC="${XRAY_IPLOCK_WARN_TTL_SEC:-900}"
XRAY_IPLOCK_LASTSCAN_FILE="${XRAY_IPLOCK_LASTSCAN_FILE:-/run/xray-iplock.lastscan}"
XRAY_IPLOCK_RUN_LOCK="${XRAY_IPLOCK_RUN_LOCK:-/run/xray-iplock.lock}"
XRAY_IPLOCK_SS_ENABLE="${XRAY_IPLOCK_SS_ENABLE:-auto}"
XRAY_IPLOCK_SS_PORTS="${XRAY_IPLOCK_SS_PORTS:-80,443,8080,8880,2080,2082}"
XRAY_IPLOCK_MIN_SOCKET_BYTES="${XRAY_IPLOCK_MIN_SOCKET_BYTES:-128}"
XRAY_IPLOCK_STALE_IDLE_MS="${XRAY_IPLOCK_STALE_IDLE_MS:-25000}"
XRAY_IPLOCK_HANDOVER_WINDOW_SEC="${XRAY_IPLOCK_HANDOVER_WINDOW_SEC:-600}"
XRAY_IPLOCK_SILENT_ZOMBIE_SEC="${XRAY_IPLOCK_SILENT_ZOMBIE_SEC:-180}"
XRAY_IPLOCK_API_HOT_RELOAD="${XRAY_IPLOCK_API_HOT_RELOAD:-auto}"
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

SLOWDNS_ACCOUNT_LOCK_LIB="${SLOWDNS_ACCOUNT_LOCK_LIB:-/usr/lib/slowdns-account-lock.sh}"
if [[ -f "$SLOWDNS_ACCOUNT_LOCK_LIB" ]]; then
    . "$SLOWDNS_ACCOUNT_LOCK_LIB"
    if ! SLOWDNS_XRAY_LOCK_FD=9 slowdns_unlock_due "$NOW_EPOCH"; then
        printf '%s SlowDNS package auto-unlock deferred\n' "$NOW_EPOCH" >> "$XRAY_IPLOCK_LOG"
    fi
fi

if [[ -z "$XRAY_AUTOLOCK_MODE" && -r "$XRAY_AUTOLOCK_MODE_FILE" ]]; then
    raw_mode=$(tr -d '[:space:]' < "$XRAY_AUTOLOCK_MODE_FILE" 2>/dev/null || true)
    if [[ "$raw_mode" == "balanced" || "$raw_mode" == "strict" ]]; then
        XRAY_AUTOLOCK_MODE="$raw_mode"
    fi
fi
if [[ "$XRAY_AUTOLOCK_MODE" != "balanced" && "$XRAY_AUTOLOCK_MODE" != "strict" ]]; then
    XRAY_AUTOLOCK_MODE="balanced"
fi

if [[ -z "$XRAY_IPLOCK_MIN_HITS" || ! "$XRAY_IPLOCK_MIN_HITS" =~ ^[0-9]+$ ]]; then
    if [[ "$XRAY_AUTOLOCK_MODE" == "balanced" ]]; then
        XRAY_IPLOCK_MIN_HITS=2
    else
        XRAY_IPLOCK_MIN_HITS=1
    fi
fi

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

xray_api_tags_for_proto() {
    local proto="$1"
    python3 - "$XRAY_CONFIG" "$proto" <<'PY' 2>/dev/null || true
import json, re, sys
cfg_path, proto = sys.argv[1], sys.argv[2]
with open(cfg_path, "r", errors="replace") as f:
    raw = f.read()
cleaned = re.sub(r"^\s*#.*$", "", raw, flags=re.M)
data = json.loads(cleaned)
services = (data.get("api") or {}).get("services") or []
if "HandlerService" not in services:
    sys.exit(0)
tags = []
for ib in data.get("inbounds") or []:
    if isinstance(ib, dict) and ib.get("protocol") == proto and ib.get("tag"):
        tags.append(str(ib["tag"]))
for t in tags:
    print(t)
PY
}

xray_api_hot_reload_enabled() {
    [[ "$XRAY_IPLOCK_API_HOT_RELOAD" == "0" ]] && return 1
    if [[ "$XRAY_IPLOCK_API_HOT_RELOAD" == "auto" && "$XRAY_SKIP_RESTART" == "1" ]]; then
        return 1
    fi
    [[ "$XRAY_DISABLE_ONLINE_API" == "1" ]] && return 1
    [[ -x "$XRAY_BINARY" ]] || return 1
    return 0
}

xray_api_remove_user() {
    local proto="$1" user="$2"
    xray_api_hot_reload_enabled || return 1
    local tags_raw tag out rc ok_count=0
    tags_raw=$(xray_api_tags_for_proto "$proto")
    [[ -n "$tags_raw" ]] || return 1
    while IFS= read -r tag; do
        [[ -n "$tag" ]] || continue
        rc=0
        out=$("$XRAY_BINARY" api rmu --server="$XRAY_API_SERVER" -tag="$tag" "$user" 2>&1) || rc=$?
        if (( rc == 0 )); then
            ok_count=$((ok_count + 1))
        elif grep -qi "not found" <<< "$out"; then
            continue
        else
            return 1
        fi
    done <<< "$tags_raw"
    (( ok_count > 0 ))
}

xray_api_add_user() {
    local proto="$1" user="$2" uuid="$3"
    xray_api_hot_reload_enabled || return 1
    local tags_raw tmp_json out rc
    tags_raw=$(xray_api_tags_for_proto "$proto")
    [[ -n "$tags_raw" ]] || return 1
    tmp_json=$(mktemp --suffix=.json "${XRAY_LIMIT_DIR}/adu-${proto}.XXXXXX" 2>/dev/null || mktemp "${XRAY_LIMIT_DIR}/adu-${proto}.XXXXXX.json")
    if ! python3 - "$proto" "$user" "$uuid" "$tmp_json" "$tags_raw" <<'PY' 2>/dev/null
import json, sys
proto, user, uuid_val, out_path, tags_raw = sys.argv[1:6]
tags = [line.strip() for line in tags_raw.splitlines() if line.strip()]
if not tags:
    sys.exit(1)
if proto == "vmess":
    client = {"id": uuid_val, "alterId": 0, "email": user}
elif proto == "vless":
    client = {"id": uuid_val, "email": user}
elif proto == "trojan":
    client = {"password": uuid_val, "email": user}
else:
    sys.exit(1)
payload = {
    "inbounds": [
        {"tag": t, "protocol": proto, "settings": {"clients": [client]}}
        for t in tags
    ]
}
with open(out_path, "w") as f:
    json.dump(payload, f)
PY
    then
        rm -f "$tmp_json"
        return 1
    fi
    rc=0
    out=$("$XRAY_BINARY" api adu --server="$XRAY_API_SERVER" "$tmp_json" 2>&1) || rc=$?
    rm -f "$tmp_json"
    if (( rc == 0 )) || grep -qi "already exists" <<< "$out"; then
        return 0
    fi
    return 1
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
        if declare -F slowdns_is_locked >/dev/null 2>&1 && SLOWDNS_XRAY_LOCK_FD=9 slowdns_is_locked "$user"; then
            echo "$user $uuid $exp $unlock_epoch" >> "$tmp_iplock"
            continue
        fi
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
            if ! xray_api_add_user "$proto" "$user" "$uuid"; then
                NEED_RESTART=1
            fi
        else
            echo "$user $uuid $exp $unlock_epoch" >> "$tmp_iplock"
        fi
    done < "$iplock_file"

    mv "$tmp_iplock" "$iplock_file"
done

# Gate full Phase 2 multi-login scan to every 5 minutes (default 300s).
# On intermediate 1-minute ticks, run lightweight persistence sampling ONLY if warn-* has active entries.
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

MODE_OP="scan"
if (( RUN_SCAN == 0 )); then
    HAS_WARNS=0
    for proto in vmess vless trojan; do
        if [[ -s "${XRAY_LIMIT_DIR}/warn-${proto}" ]]; then
            HAS_WARNS=1
            break
        fi
    done
    if (( HAS_WARNS == 0 )); then
        if (( NEED_RESTART == 1 )) && [[ "$XRAY_SKIP_RESTART" != "1" ]]; then
            systemctl restart xray >/dev/null 2>&1 || true
        fi
        exit 0
    fi
    MODE_OP="sample"
else
    printf '%s\n' "$NOW_EPOCH" > "$XRAY_IPLOCK_LASTSCAN_FILE"
fi

ACTIONS=$(python3 - \
    "$MODE_OP" \
    "$XRAY_CONFIG" \
    "$XRAY_LIMIT_DIR" \
    "$XRAY_ACCESS_LOG" \
    "$XRAY_IPLOCK_WINDOW_SEC" \
    "$XRAY_IPLOCK_SAMPLE_WINDOW_SEC" \
    "$NOW_EPOCH" \
    "$XRAY_IPLOCK_WARN_TTL_SEC" \
    "$JUST_UNLOCKED_CSV" \
    "$XRAY_AUTOLOCK_MODE" \
    "$XRAY_IPLOCK_MIN_HITS" \
    "$XRAY_IPLOCK_ACTIVE_TAIL_SEC" \
    "$XRAY_IPLOCK_MIN_PERSISTENT_SAMPLES" \
    "$XRAY_BINARY" \
    "$XRAY_API_SERVER" \
    "$XRAY_DISABLE_ONLINE_API" \
    "$XRAY_IPLOCK_CONFIRM_INTERVAL_SEC" \
    "$XRAY_IPLOCK_SS_ENABLE" \
    "$XRAY_IPLOCK_SS_PORTS" \
    "$XRAY_IPLOCK_MIN_SOCKET_BYTES" \
    "$XRAY_IPLOCK_STALE_IDLE_MS" \
    "$XRAY_IPLOCK_HANDOVER_WINDOW_SEC" \
    "$XRAY_IPLOCK_SILENT_ZOMBIE_SEC" <<'PY'
import datetime
from concurrent.futures import ThreadPoolExecutor
import ipaddress
import json
import os
import re
import subprocess
import sys
import tempfile
import time

(
    mode_op,
    config_file,
    limit_dir,
    access_log,
    win_s,
    sample_win_s,
    now_s,
    ttl_s,
    unlocked_csv,
    detect_mode,
    min_hits_s,
    active_tail_s,
    min_pers_s,
    xray_bin,
    api_server,
    disable_api_s,
    confirm_interval_s,
    ss_enable_s,
    ss_ports_s,
    min_sock_bytes_s,
    stale_idle_ms_s,
    handover_win_s,
    silent_zombie_s,
) = sys.argv[1:24]

window = int(win_s) if win_s.isdigit() and int(win_s) > 0 else 120
sample_window = int(sample_win_s) if sample_win_s.isdigit() and int(sample_win_s) > 0 else 75
warn_ttl = int(ttl_s) if ttl_s.isdigit() and int(ttl_s) > 0 else 900
now_ts = int(now_s) if now_s.isdigit() else int(datetime.datetime.now().timestamp())
min_hits = int(min_hits_s) if min_hits_s.isdigit() and int(min_hits_s) >= 1 else (2 if detect_mode == "balanced" else 1)
active_tail_sec = int(active_tail_s) if active_tail_s.isdigit() and int(active_tail_s) > 0 else 120
min_persistent_samples = int(min_pers_s) if min_pers_s.isdigit() and int(min_pers_s) >= 1 else 2
confirm_interval = int(confirm_interval_s) if confirm_interval_s.isdigit() and 0 <= int(confirm_interval_s) <= 30 else 15
min_socket_bytes = int(min_sock_bytes_s) if min_sock_bytes_s.isdigit() and int(min_sock_bytes_s) >= 1 else 128
stale_idle_ms = int(stale_idle_ms_s) if stale_idle_ms_s.isdigit() and int(stale_idle_ms_s) >= 1000 else 25000
handover_window = int(handover_win_s) if handover_win_s.isdigit() and int(handover_win_s) >= 60 else 600
silent_zombie_sec = int(silent_zombie_s) if silent_zombie_s.isdigit() and int(silent_zombie_s) >= 60 else 180
ss_ports = {p.strip() for p in ss_ports_s.split(",") if p.strip().isdigit()} or {"80", "443"}
api_clock_start = time.monotonic()
disable_online_api = disable_api_s == "1"
global_cutoff = now_ts - window

CGNAT_CARRIER_POOLS = (
    ("xl_id", tuple(ipaddress.ip_network(c) for c in (
        "140.213.0.0/16",
        "112.215.0.0/16",
        "203.78.112.0/20",
        "114.79.0.0/16",
        "120.188.0.0/16",
    ))),
    ("telkomsel_id", tuple(ipaddress.ip_network(c) for c in (
        "182.0.0.0/14",
        "114.120.0.0/13",
    ))),
    ("indosat_id", tuple(ipaddress.ip_network(c) for c in (
        "114.4.0.0/14",
        "114.8.0.0/13",
    ))),
    ("smartfren_id", tuple(ipaddress.ip_network(c) for c in (
        "103.105.0.0/16",
        "118.99.64.0/18",
    ))),
)

COMMON_DEST_SUBSTRINGS = (
    "googleapis.com", "google.com", "gstatic.com", "gvt2.com", "googlevideo.com",
    "googlesyndication.com", "doubleclick.net", "googleadservices.com", "googletagmanager.com",
    "youtube.com", "ytimg.com", "app-measurement.com", "dns.google",
    "whatsapp.net", "whatsapp.com", "facebook.com", "fbcdn.net", "instagram.com", "meta.com",
    "apple.com", "icloud.com", "cloudflare.com", "cloudflare-dns.com",
    "tiktokv.com", "tiktokcdn.com", "byteoversea.com", "akamaized.net", "fastly.net",
)

COMMON_DEST_IP_NETS = tuple(ipaddress.ip_network(c) for c in (
    "57.144.0.0/16", "157.240.0.0/16", "31.13.0.0/16", "163.70.0.0/16",
    "172.217.0.0/16", "142.250.0.0/15", "74.125.0.0/16", "216.58.0.0/16", "172.253.0.0/16",
    "8.8.8.0/24", "8.8.4.0/24", "1.1.1.0/24", "1.0.0.0/24",
    "104.16.0.0/12", "172.64.0.0/13",
    "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24",
))

OEM_DOMAIN_TAGS = (
    ("xiaomi", ("xiaomi.com", "xiaomi.net", "miui.com")),
    ("oppo_realme", ("heytapmobile.com", "coloros.com", "oppomobile.com")),
    ("samsung", ("samsungcloud.com", "samsungapps.com", "ospserver.net")),
    ("vivo", ("vivo.com.cn", "vivo.com")),
    ("apple", ("icloud.com", "push.apple.com")),
)

CF_NETWORKS = tuple(
    ipaddress.ip_network(cidr)
    for cidr in (
        "173.245.48.0/20",
        "103.21.244.0/22",
        "103.22.200.0/22",
        "103.31.4.0/22",
        "141.101.64.0/18",
        "108.162.192.0/18",
        "190.93.240.0/20",
        "188.114.96.0/20",
        "197.234.240.0/22",
        "198.41.128.0/17",
        "162.158.0.0/15",
        "104.16.0.0/13",
        "104.24.0.0/14",
        "172.64.0.0/13",
        "131.0.72.0/22",
        "2400:cb00::/32",
        "2606:4700::/32",
        "2803:f800::/32",
        "2405:b500::/32",
        "2405:8100::/32",
        "2a06:98c0::/29",
        "2c0f:f248::/32",
    )
)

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

def load_warn_samples(proto):
    path = os.path.join(limit_dir, f"warn-samples-{proto}.json")
    if not os.path.isfile(path):
        return {}
    try:
        with open(path, "r", errors="replace") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}

def save_warn_samples(proto, data):
    path = os.path.join(limit_dir, f"warn-samples-{proto}.json")
    if not data:
        try:
            os.remove(path)
        except FileNotFoundError:
            pass
        return
    fd, tmp_path = tempfile.mkstemp(prefix=f"warn-samples-{proto}.", dir=limit_dir)
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(data, f, sort_keys=True)
        os.replace(tmp_path, path)
    except Exception:
        try:
            os.remove(tmp_path)
        except OSError:
            pass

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
        return (ip_str, 4, net24, net16)
    net64 = str(ipaddress.ip_network(f"{ip_obj}/64", strict=False))
    net48 = str(ipaddress.ip_network(f"{ip_obj}/48", strict=False))
    return (net64, 6, net64, net48)

def is_cloudflare_ip(addr):
    try:
        ip_obj = ipaddress.ip_address(addr.split("/", 1)[0])
        if isinstance(ip_obj, ipaddress.IPv6Address) and ip_obj.ipv4_mapped is not None:
            ip_obj = ip_obj.ipv4_mapped
        return any(ip_obj in net for net in CF_NETWORKS)
    except ValueError:
        return False

def parse_raw_ip_obj(addr):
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
        if isinstance(ip_obj, ipaddress.IPv6Address) and ip_obj.ipv4_mapped is not None:
            ip_obj = ip_obj.ipv4_mapped
        return ip_obj
    except ValueError:
        return None

def merge_ip_record(bucket, ip_id, family, subnet, ts, hits=1, is_live=False, subnet16=None, api_last_seen=None):
    if subnet16 is None:
        subnet16 = subnet
    rec = bucket.get(ip_id)
    if rec is None:
        bucket[ip_id] = {
            "hits": hits,
            "first_ts": ts,
            "last_ts": ts,
            "family": family,
            "subnet": subnet,
            "subnet16": subnet16,
            "is_live": is_live,
            "api_last_seen": api_last_seen,
        }
    else:
        rec["hits"] += hits
        if ts < rec["first_ts"]:
            rec["first_ts"] = ts
        if ts > rec["last_ts"]:
            rec["last_ts"] = ts
        if is_live:
            rec["is_live"] = True
        if "subnet16" not in rec:
            rec["subnet16"] = subnet16
        if api_last_seen is not None:
            prev = rec.get("api_last_seen")
            if prev is None or api_last_seen > prev:
                rec["api_last_seen"] = api_last_seen

def evaluate_identities(ip_dict, apply_min_hits=True):
    filtered = {}
    for ip_id, rec in ip_dict.items():
        if apply_min_hits and detect_mode == "balanced" and min_hits > 1 and not rec.get("is_live", False):
            if rec["hits"] < min_hits:
                continue
        filtered[ip_id] = dict(rec)

    if not filtered:
        return 0, [], {}

    if detect_mode == "balanced":
        # Group sequential handovers inside the same carrier allocation:
        # IPv4 by /16 (same /24 uses 5s grace, cross-/24 inside /16 uses 20s)
        # IPv6 by /48 (mobile carriers rotate /64 prefixes within /48 on handover, 20s grace)
        by_group = {}
        final_map = {}
        for ip_id, rec in filtered.items():
            grp = rec.get("subnet16") or rec["subnet"]
            by_group.setdefault((rec["family"], grp), []).append((ip_id, rec))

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
                merged["first_ts"] = min(r["first_ts"] for _, r in items)
                merged["hits"] = sum(r["hits"] for _, r in items)
                if any(r.get("is_live", False) for _, r in items):
                    merged["is_live"] = True
                final_map[rep_ip] = merged
            else:
                for ip_id, rec in items:
                    final_map[ip_id] = rec
    else:
        final_map = filtered

    v4_count = sum(1 for rec in final_map.values() if rec["family"] == 4)
    v6_count = sum(1 for rec in final_map.values() if rec["family"] == 6)

    if detect_mode == "balanced":
        effective = max(v4_count, v6_count)
    else:
        effective = v4_count + v6_count

    return effective, sorted(final_map.keys()), final_map

def fetch_online_api(target_emails):
    # Presence of an email means a valid live result, including zero online IPs.
    # Missing email means UNKNOWN, never proof that a user is offline.
    if not target_emails:
        return {}, {}, {}
    def unknown(reason):
        return {}, {email: reason for email in target_emails}, {}
    if disable_online_api:
        return unknown("api_disabled")
    if not xray_bin or not (os.path.isfile(xray_bin) and os.access(xray_bin, os.X_OK)):
        return unknown("binary_unavailable")

    requested_at = time.monotonic()
    def parse_ips(entries, observed_mono):
        observed_at = now_ts + int(observed_mono - api_clock_start)
        if not isinstance(entries, list):
            raise ValueError("invalid IP list")
        bucket = {}
        for entry in entries:
            if not isinstance(entry, dict) or not isinstance(entry.get("ip"), str):
                raise ValueError("invalid IP entry")
            info = norm_ip_info(entry["ip"])
            if info is None:
                # Loopback/unspecified sources cannot identify clients.
                continue
            ip_id, fam, subnet, sub16 = info
            raw_last_seen = entry.get("lastSeen")
            api_ls = None
            if isinstance(raw_last_seen, (int, float)) and int(raw_last_seen) > 0:
                api_ls = int(raw_last_seen)
            elif isinstance(raw_last_seen, str) and raw_last_seen.isdigit() and int(raw_last_seen) > 0:
                api_ls = int(raw_last_seen)
            # v26 OnlineMap lastSeen is link-add time, NOT packet activity.
            # Stamp current membership so live peers overlap even within a /24,
            # while keeping api_last_seen as auxiliary metadata for non-mux staleness checks.
            merge_ip_record(bucket, ip_id, fam, subnet, observed_at, is_live=True, subnet16=sub16, api_last_seen=api_ls)
        return bucket

    try:
        proc = subprocess.run(
            [xray_bin, "api", "statsonlineiplist", f"--server={api_server}", "-all"],
            capture_output=True, text=True, timeout=3,
        )
    except subprocess.TimeoutExpired:
        return unknown("api_timeout")
    except OSError:
        return unknown("api_unavailable")
    if proc.returncode == 0:
        try:
            payload = json.loads(proc.stdout)
            if not isinstance(payload, dict) or ("users" not in payload and payload):
                raise ValueError("invalid response")
            users_list = payload.get("users", [])  # protobuf may omit empty repeated fields
            if not isinstance(users_list, list):
                raise ValueError("invalid users")
            res = {email: {} for email in target_emails}
            seen = set()
            for user in users_list:
                if not isinstance(user, dict) or not isinstance(user.get("email"), str):
                    raise ValueError("invalid user")
                email = user["email"]
                if email not in target_emails:
                    continue
                if email in seen:
                    raise ValueError("duplicate user")
                seen.add(email)
                res[email] = parse_ips(user.get("ips", []), requested_at)
            return res, {}, {email: requested_at for email in target_emails}
        except (ValueError, TypeError, AttributeError):
            return unknown("invalid_api_response")

    err_txt = (proc.stderr or "") + (proc.stdout or "")
    # Older CLI: bound per-email fallback and preserve partial failure states.
    if "-all" in err_txt and "not defined" in err_txt and len(target_emails) <= 25:
        res, errors, observed = {}, {}, {}
        def query_email(email):
            started = time.monotonic()
            try:
                reply = subprocess.run(
                    [xray_bin, "api", "statsonlineiplist", f"--server={api_server}", "-email", email],
                    capture_output=True, text=True, timeout=2,
                )
                if reply.returncode != 0:
                    return email, None, "api_error", started
                payload = json.loads(reply.stdout)
                if not isinstance(payload, dict) or not isinstance(payload.get("ips", {}), dict):
                    raise ValueError("invalid response")
                if not payload or not ("ips" in payload or "name" in payload):
                    raise ValueError("unidentified response")
                return email, parse_ips([{"ip": ip, "lastSeen": ls} for ip, ls in payload.get("ips", {}).items()], started), None, started
            except subprocess.TimeoutExpired:
                return email, None, "api_timeout", started
            except (OSError, ValueError, TypeError, AttributeError):
                return email, None, "invalid_api_response", started
        # One bounded concurrent round, not up to 25 sequential 2s queries.
        # Each result keeps its own conservative request-start timestamp.
        round_start = time.monotonic()
        with ThreadPoolExecutor(max_workers=min(25, len(target_emails))) as executor:
            replies = list(executor.map(query_email, sorted(target_emails)))
        round_end = time.monotonic()
        for email, ips, error, started in replies:
            if round_end - round_start > 3 or round_end - started > 3:
                errors[email] = "stale_api_snapshot"
            elif error:
                errors[email] = error
            else:
                res[email] = ips
                observed[email] = started
        return res, errors, observed
    return unknown("api_error")

candidates = {}  # user -> [(proto, uuid, exp, ip_limit, min_ts, valid_warn, warn_ts)]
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
        if mode_op == "sample" and not valid_warn:
            continue
        if mode_op == "sample":
            min_ts = max(now_ts - sample_window, warn_ts + 1)
        else:
            min_ts = max(global_cutoff, warn_ts + 1) if valid_warn else global_cutoff
        candidates.setdefault(user, []).append((proto, uuid_val, exp, ip_limit, min_ts, valid_warn, warn_ts))

warn_samples_by_proto = {p: load_warn_samples(p) for p in ("vmess", "vless", "trojan")}

# Garbage-collect stale warn-samples entries whose warn_ts no longer matches warn-{proto}
for proto in ("vmess", "vless", "trojan"):
    wmap = warn_maps[proto]
    ws = warn_samples_by_proto[proto]
    stale = [u for u, st in ws.items() if u not in wmap or not isinstance(st, dict) or st.get("warn_ts") != wmap[u]]
    for u in stale:
        del ws[u]

online_api_data, online_api_errors, _ = fetch_online_api(set(candidates.keys()))

# Parse logs only for UNKNOWN users; authoritative empty API data stays empty.
log_candidates = set(candidates) - set(online_api_data)
log_full_data = {}   # (proto, user) -> ip_dict
log_tail_data = {}   # (proto, user) -> ip_dict (for warned users within sample_window)
line_re = re.compile(
    r"^(\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2})(?:\.\d+)?\s+(?:from\s+)?(\S+)\s+accepted\s+.*\bemail:\s*(\S+)"
)
if log_candidates and os.path.isfile(access_log):
    with open(access_log, "r", errors="replace") as f:
        for line in f:
            if " accepted " not in line or " email: " not in line:
                continue
            m = line_re.match(line)
            if not m:
                continue
            ts_str, src, email = m.groups()
            if email not in log_candidates:
                continue
            try:
                ts = int(datetime.datetime.strptime(ts_str, "%Y/%m/%d %H:%M:%S").timestamp())
            except ValueError:
                continue
            if ts > now_ts + 60:
                continue
            info = norm_ip_info(src)
            if info is None:
                continue
            ip_id, fam, sub, sub16 = info
            for proto, uuid_val, exp, ip_limit, min_ts, valid_warn, warn_ts in candidates[email]:
                if ts >= min_ts:
                    merge_ip_record(log_full_data.setdefault((proto, email), {}), ip_id, fam, sub, ts, hits=1, is_live=False, subnet16=sub16)
                if valid_warn and ts >= max(now_ts - sample_window, warn_ts + 1):
                    merge_ip_record(log_tail_data.setdefault((proto, email), {}), ip_id, fam, sub, ts, hits=1, is_live=False, subnet16=sub16)

def get_user_ip_dict(proto, email, prefer_tail=False):
    api_ips = online_api_data.get(email)
    if email in online_api_data:
        return api_ips
    if prefer_tail:
        return log_tail_data.get((proto, email), {})
    return log_full_data.get((proto, email), {})

def update_sample_state(proto, email, warn_ts, ip_limit, tick_ips):
    ws = warn_samples_by_proto[proto]
    st = ws.get(email)
    if not isinstance(st, dict) or st.get("warn_ts") != warn_ts:
        st = {
            "warn_ts": warn_ts,
            "last_sample_ts": warn_ts,
            "sample_ticks": 1,
            "violation_ticks": 1,
            "post_warn_consec": 0,
            "post_warn_max_consec": 0,
            "ips": {},
        }
        ws[email] = st

    if now_ts - st.get("last_sample_ts", 0) < 30:
        return st

    # During sampling ticks, any IP observed in the 75s tick counts as active in this sample
    eff_tick, _, collapsed_tick = evaluate_identities(tick_ips, apply_min_hits=False)

    st["last_sample_ts"] = now_ts
    st["sample_ticks"] = st.get("sample_ticks", 1) + 1
    if eff_tick > ip_limit:
        st["violation_ticks"] = st.get("violation_ticks", 1) + 1
        st["post_warn_consec"] = st.get("post_warn_consec", 0) + 1
        if st["post_warn_consec"] > st.get("post_warn_max_consec", 0):
            st["post_warn_max_consec"] = st["post_warn_consec"]
    else:
        st["post_warn_consec"] = 0

    ips_hist = st.setdefault("ips", {})
    for ip_id, rec in collapsed_tick.items():
        prev = ips_hist.get(ip_id)
        if prev is None:
            ips_hist[ip_id] = {
                "first_seen": rec["first_ts"],
                "last_seen": rec["last_ts"],
                "ticks": 1,
                "family": rec["family"],
                "subnet": rec["subnet"],
                "subnet16": rec.get("subnet16", rec["subnet"]),
            }
        else:
            prev["ticks"] = prev.get("ticks", 0) + 1
            if rec["first_ts"] < prev.get("first_seen", rec["first_ts"]):
                prev["first_seen"] = rec["first_ts"]
            if rec["last_ts"] > prev.get("last_seen", 0):
                prev["last_seen"] = rec["last_ts"]
            prev["family"] = rec["family"]
            prev["subnet"] = rec["subnet"]
            prev["subnet16"] = rec.get("subnet16", rec["subnet"])
    return st

if mode_op == "sample":
    for email, entries in sorted(candidates.items()):
        for proto, uuid_val, exp, ip_limit, _, valid_warn, warn_ts in entries:
            if not valid_warn:
                continue
            tick_ips = get_user_ip_dict(proto, email, prefer_tail=True)
            update_sample_state(proto, email, warn_ts, ip_limit, tick_ips)
    for proto in ("vmess", "vless", "trojan"):
        save_warn_samples(proto, warn_samples_by_proto[proto])
    sys.exit(0)

line_re_dest = re.compile(
    r"^(\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2})(?:\.\d+)?\s+(?:from\s+)?(\S+)\s+accepted\s+(\S+)\s+.*\bemail:\s*(\S+)"
)

def cgnat_carrier_name(ip_str):
    try:
        ip_obj = ipaddress.ip_address(ip_str)
    except ValueError:
        return None
    if ip_obj.version != 4:
        return None
    for name, nets in CGNAT_CARRIER_POOLS:
        if any(ip_obj in net for net in nets):
            return name
    return None

def same_cgnat_carrier(ip_a, ip_b):
    try:
        a = ipaddress.ip_address(ip_a)
        b = ipaddress.ip_address(ip_b)
    except ValueError:
        return False
    if a.version != 4 or b.version != 4:
        return False
    ca = cgnat_carrier_name(ip_a)
    cb = cgnat_carrier_name(ip_b)
    if ca and ca == cb:
        return True
    return str(ipaddress.ip_network(f"{ip_a}/16", strict=False)) == str(ipaddress.ip_network(f"{ip_b}/16", strict=False))

def extract_dest_host_port(dest):
    if not dest:
        return "", ""
    s = dest.strip().lower()
    if s.startswith("tcp:") or s.startswith("udp:"):
        s = s[4:]
    if s.startswith("["):
        end = s.find("]")
        if end != -1:
            host = s[1:end]
            port = s[end + 2:] if end + 1 < len(s) and s[end + 1] == ":" else ""
            return host, port
    if ":" in s:
        host, port = s.rsplit(":", 1)
        return host, port
    return s, ""

def is_specific_dest_host(dest):
    host, port = extract_dest_host_port(dest)
    if not host or port in ("53", "853"):
        return False
    if any(sub in host for sub in COMMON_DEST_SUBSTRINGS):
        return False
    try:
        ip_obj = ipaddress.ip_address(host)
        if any(ip_obj in net for net in COMMON_DEST_IP_NETS):
            return False
    except ValueError:
        pass
    return True

def detect_oem_tag(host):
    for tag, domains in OEM_DOMAIN_TAGS:
        if any(d in host for d in domains):
            return tag
    return None

def read_access_window(target_emails, start_ts, end_ts):
    """Read bounded access.log tail once for target emails in [start_ts, end_ts].
    Returns (activity, dest_stats, covers_window).
    """
    if not target_emails or not os.path.isfile(access_log):
        return {}, {}, False
    tail_bytes = 4 * 1024 * 1024
    try:
        with open(access_log, "rb") as f:
            offset = max(0, f.seek(0, os.SEEK_END) - tail_bytes)
            f.seek(offset)
            data = f.read(tail_bytes)
    except OSError:
        return {}, {}, False
    if offset:
        data = data.partition(b"\n")[2]
    complete = data.rpartition(b"\n")[0]
    activity = {}
    dest_stats = {}
    covers_window = not offset
    for line in complete.split(b"\n"):
        if b" accepted " not in line or b" email: " not in line:
            continue
        match = line_re_dest.match(line.decode(errors="replace"))
        if not match:
            continue
        stamp, src, dest, email = match.groups()
        if email not in target_emails and covers_window:
            continue
        try:
            ts = int(datetime.datetime.strptime(stamp, "%Y/%m/%d %H:%M:%S").timestamp())
        except ValueError:
            continue
        if ts <= start_ts:
            covers_window = True
        if email not in target_emails or not start_ts <= ts <= end_ts:
            continue
        info = norm_ip_info(src)
        if info is None:
            continue
        ip_id, fam, _, _ = info
        activity.setdefault(email, {}).setdefault(ts, set()).add((ip_id, fam))
        ds = dest_stats.setdefault(email, {}).setdefault(ip_id, {
            "hits": 0,
            "first_ts": ts,
            "last_ts": ts,
            "spec_hosts": set(),
            "dot_servers": set(),
            "oem_hits": {},
        })
        ds["hits"] += 1
        if ts < ds["first_ts"]:
            ds["first_ts"] = ts
        if ts > ds["last_ts"]:
            ds["last_ts"] = ts
        host, port = extract_dest_host_port(dest)
        if port == "853" and host:
            ds["dot_servers"].add(host)
        if host:
            oem = detect_oem_tag(host)
            if oem:
                ds["oem_hits"][oem] = ds["oem_hits"].get(oem, 0) + 1
            if is_specific_dest_host(dest):
                ds["spec_hosts"].add(host)
    return activity, dest_stats, covers_window

def filter_silent_stale_ips(live_dict, email_activity, email_dests, ss_statuses, covers_window, ref_ts):
    """Drop stale zombie OnlineMap IPs that have stopped opening non-mux streams
    for >= silent_zombie_sec while another IP of the same user is actively streaming.
    Preserves long-lived idle/mux peers when no non-mux migration signal exists.
    """
    if detect_mode != "balanced" or not covers_window or not email_activity or len(live_dict) <= 1:
        return live_dict, []

    recent_start = ref_ts - silent_zombie_sec
    active_ips = set()
    recent_hits = {}
    for ts, items in email_activity.items():
        if ts < recent_start:
            continue
        for ip_id, _ in items:
            if ip_id in live_dict:
                recent_hits[ip_id] = recent_hits.get(ip_id, 0) + 1

    for ip_id in live_dict:
        ds = email_dests.get(ip_id)
        if not ds:
            continue
        # Count raw hits in the recent window: check both ds["hits"] and recent_hits
        if ds["last_ts"] >= ref_ts - 60 and (ds["hits"] >= 5 or recent_hits.get(ip_id, 0) >= 5):
            active_ips.add(ip_id)

    if not active_ips:
        return live_dict, []

    kept = {}
    dropped = []
    for ip_id, rec in live_dict.items():
        if ip_id in active_ips:
            kept[ip_id] = rec
            continue
        if ss_statuses and ss_statuses.get(ip_id) in ("FLOWING", "IDLE_ALIVE"):
            kept[ip_id] = rec
            continue
        api_ls = rec.get("api_last_seen")
        ds = email_dests.get(ip_id)
        log_last = ds["last_ts"] if ds else None
        # Must have zero new accepted streams in the last silent_zombie_sec
        if log_last is not None and log_last >= recent_start:
            kept[ip_id] = rec
            continue
        if api_ls is None or api_ls >= recent_start:
            kept[ip_id] = rec
            continue
        # Safety guard: require either prior non-mux burst that went silent (Guard A)
        # OR same carrier/IPv6 /48 with >= 240s silence and a newer active peer (Guard B).
        guard_a = bool(ds and ds["hits"] >= 2 and ds["last_ts"] < recent_start)
        guard_b = False
        if api_ls < ref_ts - max(240, silent_zombie_sec):
            for act_ip in active_ips:
                act_rec = live_dict[act_ip]
                act_ds = email_dests.get(act_ip)
                same_net = (
                    (rec["family"] == 4 and act_rec["family"] == 4 and same_cgnat_carrier(ip_id, act_ip))
                    or (rec["family"] == 6 and act_rec["family"] == 6 and rec.get("subnet16") == act_rec.get("subnet16"))
                )
                if same_net and act_ds and act_ds["last_ts"] > api_ls:
                    guard_b = True
                    break
        if guard_a or guard_b:
            dropped.append(ip_id)
        else:
            kept[ip_id] = rec

    if not kept:
        return live_dict, []
    return kept, dropped

def is_pair_cgnat_same_device(ip_a, ip_b, email_activity, email_dests):
    """Identify whether two concurrent IPv4s belong to ONE device behind
    carrier per-flow CGNAT load balancing (e.g. XL Axiata XLNET-ID via Cloudflare).
    Returns (is_same_device, specific_overlap_count).
    """
    if not same_cgnat_carrier(ip_a, ip_b):
        return False, 0
    ds_a = email_dests.get(ip_a)
    ds_b = email_dests.get(ip_b)
    if not ds_a or not ds_b or ds_a["hits"] < 2 or ds_b["hits"] < 2:
        return False, 0

    # Hard Veto 1: mutually exclusive DNS-over-TLS (:853) servers -> 2 different devices
    dot_a = ds_a.get("dot_servers") or set()
    dot_b = ds_b.get("dot_servers") or set()
    if dot_a and dot_b and dot_a.isdisjoint(dot_b):
        return False, 0

    # Hard Veto 2: mutually exclusive phone OEM telemetry -> 2 different phone brands
    oem_a = {k for k, v in (ds_a.get("oem_hits") or {}).items() if v >= 2}
    oem_b = {k for k, v in (ds_b.get("oem_hits") or {}).items() if v >= 2}
    if oem_a and oem_b and oem_a.isdisjoint(oem_b):
        return False, 0

    # Shared-second ratio over active seconds of this pair
    pair = {ip_a, ip_b}
    total_secs = 0
    shared_secs = 0
    for ts, items in email_activity.items():
        ips = {ip for ip, _ in items} & pair
        if not ips:
            continue
        total_secs += 1
        if len(ips) == 2:
            shared_secs += 1
    if total_secs == 0:
        return False, 0
    shared_ratio = shared_secs / total_secs
    if shared_ratio > 0.25:
        return False, 0

    ov_spec = (ds_a.get("spec_hosts") or set()) & (ds_b.get("spec_hosts") or set())
    ov_count = len(ov_spec)
    if ov_count >= 3 or (ov_count >= 2 and shared_ratio <= 0.10):
        return True, ov_count
    return False, 0

def collapse_cgnat_dual_ips(live_dict, email_activity, email_dests):
    """Merge verified single-device CGNAT dual-IP pairs (max 2 IPs per device)."""
    if detect_mode != "balanced" or not email_activity or not email_dests or len(live_dict) <= 1:
        return live_dict, 0
    v4_keys = sorted(k for k, rec in live_dict.items() if rec.get("family") == 4)
    if len(v4_keys) <= 1:
        return live_dict, 0

    scored_pairs = []
    for i in range(len(v4_keys)):
        for j in range(i + 1, len(v4_keys)):
            a, b = v4_keys[i], v4_keys[j]
            ok, ov = is_pair_cgnat_same_device(a, b, email_activity, email_dests)
            if ok:
                scored_pairs.append((ov, a, b))
    if not scored_pairs:
        return live_dict, 0

    scored_pairs.sort(key=lambda x: (-x[0], x[1], x[2]))
    used = set()
    working = {k: dict(v) for k, v in live_dict.items()}
    merged_count = 0
    for _, a, b in scored_pairs:
        if a in used or b in used:
            continue
        used.add(a)
        used.add(b)
        last_a = email_dests[a]["last_ts"]
        last_b = email_dests[b]["last_ts"]
        keep, drop = (b, a) if last_b >= last_a else (a, b)
        merged = dict(working[keep])
        merged["first_ts"] = min(working[a]["first_ts"], working[b]["first_ts"])
        merged["last_ts"] = max(working[a]["last_ts"], working[b]["last_ts"])
        merged["hits"] = working[a]["hits"] + working[b]["hits"]
        working[keep] = merged
        del working[drop]
        merged_count += 1
    return working, merged_count

def enrich_live_records_with_log(email, ip_dict, email_activity):
    """For balanced CGNAT/IPv6 handover collapse on OnlineMap snapshots, replace
    synthetic equal timestamps with recent sequential access.log timestamps when
    every peer inside a /16 (or IPv6 /48) group appears sequentially in the log.
    """
    if detect_mode != "balanced" or not email_activity or len(ip_dict) <= 1:
        return ip_dict
    by_ip = {}
    for ts, items in email_activity.items():
        for ip_id, _ in items:
            rec = by_ip.setdefault(ip_id, [ts, ts])
            if ts < rec[0]:
                rec[0] = ts
            if ts > rec[1]:
                rec[1] = ts
    out = {k: dict(v) for k, v in ip_dict.items()}
    by_group = {}
    for ip_id, rec in out.items():
        grp = (rec["family"], rec.get("subnet16") or rec["subnet"])
        by_group.setdefault(grp, []).append((ip_id, rec))
    for (fam, _), items in by_group.items():
        if len(items) <= 1:
            continue
        if not all(ip_id in by_ip for ip_id, _ in items):
            continue
        grace_sec = 5 if (fam == 4 and len({r["subnet"] for _, r in items}) == 1) else 20
        events = []
        for ip_id, _ in items:
            f_ts, l_ts = by_ip[ip_id]
            events.append((f_ts, 1))
            events.append((l_ts + grace_sec, -1))
        events.sort(key=lambda x: (x[0], x[1]))
        cur = 0
        max_conc = 0
        for _, delta in events:
            cur += delta
            if cur > max_conc:
                max_conc = cur
        if max_conc <= 1:
            for ip_id, rec in items:
                f_ts, l_ts = by_ip[ip_id]
                rec["first_ts"] = f_ts
                rec["last_ts"] = l_ts
    return out

def identity_groups_of(ip_dict):
    groups = set()
    for rec in ip_dict.values():
        fam = rec.get("family", 4)
        grp = rec.get("subnet16") or rec.get("subnet") or ""
        if grp:
            groups.add(f"{fam}:{grp}")
    return groups

def is_ss_available():
    if ss_enable_s == "0":
        return False
    if ss_enable_s == "1":
        return True
    try:
        proc = subprocess.run(["ss", "-H", "-tln"], capture_output=True, text=True, timeout=2)
    except (OSError, subprocess.SubprocessError):
        return False
    if proc.returncode != 0:
        return False
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) < 4 or parts[0] != "LISTEN":
            continue
        lport = parts[3].rsplit(":", 1)[-1]
        if lport in ss_ports:
            return True
    return False

def collect_ss_snapshot():
    """Collect established HAProxy frontend sockets and kernel TCP activity counters."""
    by_ip = {}
    cf_edges_active = False
    try:
        proc = subprocess.run(["ss", "-H", "-tnoi", "state", "established"], capture_output=True, text=True, timeout=3)
    except (OSError, subprocess.SubprocessError):
        return by_ip, cf_edges_active, False
    if proc.returncode != 0:
        return by_ip, cf_edges_active, False

    current = None
    for raw_line in proc.stdout.splitlines():
        if not raw_line.strip():
            continue
        if raw_line[0].isspace() and current is not None:
            for key, pattern in (
                ("bytes_received", r"\bbytes_received:(\d+)\b"),
                ("bytes_acked", r"\bbytes_acked:(\d+)\b"),
                ("lastrcv", r"\blastrcv:(\d+)\b"),
                ("lastack", r"\blastack:(\d+)\b"),
                ("lastsnd", r"\blastsnd:(\d+)\b"),
            ):
                m = re.search(pattern, raw_line)
                if m:
                    current[key] = int(m.group(1))
            rm = re.search(r"\bretrans:(\d+)/(\d+)\b", raw_line)
            if rm:
                current["cur_retrans"] = int(rm.group(1))
                current["total_retrans"] = int(rm.group(2))
            continue

        fields = raw_line.split()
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

        local_addr, remote_addr = fields[2], fields[3]
        local_port = local_addr.rsplit(":", 1)[-1]
        if local_port not in ss_ports:
            current = None
            continue

        raw_ip_obj = parse_raw_ip_obj(remote_addr)
        if raw_ip_obj is None or raw_ip_obj.is_loopback or raw_ip_obj.is_unspecified:
            current = None
            continue
        if any(raw_ip_obj in net for net in CF_NETWORKS):
            cf_edges_active = True
            current = None
            continue

        info = norm_ip_info(remote_addr)
        if info is None:
            current = None
            continue
        ip_id = info[0]
        sock = {
            "key": f"{local_addr}|{remote_addr}",
            "bytes_received": None,
            "bytes_acked": None,
            "lastrcv": None,
            "lastack": None,
            "lastsnd": None,
            "cur_retrans": 0,
            "total_retrans": 0,
        }
        by_ip.setdefault(ip_id, {})[sock["key"]] = sock
        current = sock
    return by_ip, cf_edges_active, True

def classify_ip_socket_activity(ip_id, ss_snapshots, ip_owner_count):
    """Classify ip_id using kernel socket telemetry collected during confirmation.
    Returns one of: FLOWING, IDLE_ALIVE, STALE_ZOMBIE, CLOUDFLARE_OR_CLOSED, SHARED_AMBIGUOUS, UNKNOWN.
    """
    if not ss_snapshots:
        return "UNKNOWN"
    if ip_owner_count.get(ip_id, 1) > 1:
        return "SHARED_AMBIGUOUS"

    first_t, _, _ = ss_snapshots[0]
    last_t, last_by_ip, _ = ss_snapshots[-1]
    elapsed_sec = max(0.0, last_t - first_t)
    cf_seen = any(cf for _, _, cf in ss_snapshots)

    first_seen_by_sock = {}
    all_socks_ever = False
    new_active_socket = False
    for idx, (_, by_ip, _) in enumerate(ss_snapshots):
        socks = by_ip.get(ip_id, {})
        if socks:
            all_socks_ever = True
        for skey, srec in socks.items():
            if skey not in first_seen_by_sock:
                first_seen_by_sock[skey] = (idx, srec)
                if idx > 0:
                    rx = srec.get("bytes_received") or 0
                    ack = srec.get("bytes_acked") or 0
                    lastrcv = srec.get("lastrcv")
                    if rx >= min_socket_bytes or ack >= min_socket_bytes or (lastrcv is not None and lastrcv < stale_idle_ms):
                        new_active_socket = True

    if not all_socks_ever:
        return "CLOUDFLARE_OR_CLOSED" if cf_seen else "STALE_ZOMBIE"

    if new_active_socket:
        return "FLOWING"

    last_socks = last_by_ip.get(ip_id, {})
    if not last_socks:
        return "STALE_ZOMBIE"

    has_any_metrics = False
    any_fresh_rcv = False
    any_alive_ack = False

    for skey, s_last in last_socks.items():
        _, s_first = first_seen_by_sock[skey]
        rx0, rx1 = s_first.get("bytes_received"), s_last.get("bytes_received")
        ak0, ak1 = s_first.get("bytes_acked"), s_last.get("bytes_acked")
        if rx0 is not None and rx1 is not None:
            has_any_metrics = True
            if (rx1 - rx0) >= min_socket_bytes:
                return "FLOWING"
        if ak0 is not None and ak1 is not None:
            has_any_metrics = True
            if (ak1 - ak0) >= min_socket_bytes:
                return "FLOWING"

        lastrcv = s_last.get("lastrcv")
        lastack = s_last.get("lastack")
        cur_retrans = s_last.get("cur_retrans", 0)
        if lastrcv is not None:
            has_any_metrics = True
            if lastrcv < stale_idle_ms and cur_retrans == 0:
                any_fresh_rcv = True
        if lastack is not None:
            has_any_metrics = True
            if lastack < stale_idle_ms and cur_retrans == 0:
                any_alive_ack = True

    if not has_any_metrics:
        return "SHARED_AMBIGUOUS"
    if elapsed_sec < 2.0:
        if any_fresh_rcv:
            return "FLOWING"
        if any_alive_ack:
            return "IDLE_ALIVE"
        return "STALE_ZOMBIE"

    # Over multi-second confirmation (>=2s), zero byte delta on all sockets:
    # fresh data packet (<stale_idle_ms) counts as FLOWING; fresh ACK without
    # retransmission means peer is alive & idle; otherwise socket is dead zombie.
    if any_fresh_rcv:
        return "FLOWING"
    if any_alive_ack:
        return "IDLE_ALIVE"
    return "STALE_ZOMBIE"

for proto, w_user in clear_ops:
    warn_samples_by_proto[proto].pop(w_user, None)
    print(f"CLEAR|{proto}|{w_user}")

# For balanced mode, enrich OnlineMap snapshots with recent access.log timestamps
# ONLY when an active API user appears over limit (never when API shows <= limit).
log_enrich_targets = set()
if detect_mode == "balanced" and mode_op == "scan":
    for email, entries in candidates.items():
        if email not in online_api_data:
            continue
        raw_ips = online_api_data[email]
        if not raw_ips:
            continue
        min_lim = min(item[3] for item in entries)
        eff_raw, _, _ = evaluate_identities(raw_ips, apply_min_hits=True)
        if eff_raw > min_lim:
            log_enrich_targets.add(email)

enrich_activity = {}
enrich_dests = {}
enrich_covers = False
if log_enrich_targets:
    enrich_activity, enrich_dests, enrich_covers = read_access_window(
        log_enrich_targets, now_ts - handover_window, now_ts + 60
    )

pending_locks = []
for email, entries in sorted(candidates.items()):
    for proto, uuid_val, exp, ip_limit, _, valid_warn, warn_ts in entries:
        if email not in online_api_data:
            print(f"DEFER|{proto}|{email}|{online_api_errors.get(email, 'api_unknown')}")
            if valid_warn:
                continue
        full_ips = get_user_ip_dict(proto, email, prefer_tail=False)
        if email in enrich_activity:
            full_ips = enrich_live_records_with_log(email, full_ips, enrich_activity[email])
            full_ips, _ = filter_silent_stale_ips(
                full_ips, enrich_activity[email], enrich_dests.get(email, {}), None, enrich_covers, now_ts
            )
            full_ips, _ = collapse_cgnat_dual_ips(
                full_ips, enrich_activity[email], enrich_dests.get(email, {})
            )
        eff_full, ips_full, collapsed_full = evaluate_identities(full_ips, apply_min_hits=True)

        if not valid_warn:
            if eff_full > ip_limit:
                warn_samples_by_proto[proto][email] = {
                    "warn_ts": now_ts,
                    "last_sample_ts": now_ts,
                    "sample_ticks": 1,
                    "violation_ticks": 1,
                    "post_warn_consec": 0,
                    "post_warn_max_consec": 0,
                    "strike1_ids": sorted(collapsed_full.keys()),
                    "strike1_groups": sorted(identity_groups_of(collapsed_full)),
                    "ips": {
                        ip_id: {
                            "first_seen": rec["first_ts"],
                            "last_seen": rec["last_ts"],
                            "ticks": 1,
                            "family": rec["family"],
                            "subnet": rec["subnet"],
                            "subnet16": rec.get("subnet16", rec["subnet"]),
                        }
                        for ip_id, rec in collapsed_full.items()
                    },
                }
                print(f"WARN|{proto}|{email}|{uuid_val}|{exp}|{eff_full}|{ip_limit}|{','.join(ips_full)}")
            elif email in warn_maps.get(proto, {}):
                warn_samples_by_proto[proto].pop(email, None)
                print(f"CLEAR|{proto}|{email}")
            continue

        # A healthy current snapshot within limit vetoes historical evidence.
        if eff_full <= ip_limit:
            warn_samples_by_proto[proto].pop(email, None)
            print(f"CLEAR|{proto}|{email}")
            continue

        # valid_warn == True: evaluate whether violation persisted
        tail_ips = get_user_ip_dict(proto, email, prefer_tail=True)
        if email in enrich_activity:
            tail_ips = enrich_live_records_with_log(email, tail_ips, enrich_activity[email])
            tail_ips, _ = filter_silent_stale_ips(
                tail_ips, enrich_activity[email], enrich_dests.get(email, {}), None, enrich_covers, now_ts
            )
            tail_ips, _ = collapse_cgnat_dual_ips(
                tail_ips, enrich_activity[email], enrich_dests.get(email, {})
            )
        st = update_sample_state(proto, email, warn_ts, ip_limit, tail_ips)

        # In balanced mode, if all networks/towers changed completely since Strike 1,
        # reset the warning instead of escalating an unrelated roaming event to LOCK.
        if detect_mode == "balanced":
            s1_ids = set(st.get("strike1_ids") or [])
            s1_groups = set(st.get("strike1_groups") or [])
            cur_ids = set(collapsed_full.keys())
            cur_groups = identity_groups_of(collapsed_full)
            if s1_groups and not (s1_ids & cur_ids) and not (s1_groups & cur_groups):
                warn_samples_by_proto[proto][email] = {
                    "warn_ts": now_ts,
                    "last_sample_ts": now_ts,
                    "sample_ticks": 1,
                    "violation_ticks": 1,
                    "post_warn_consec": 0,
                    "post_warn_max_consec": 0,
                    "strike1_ids": sorted(cur_ids),
                    "strike1_groups": sorted(cur_groups),
                    "ips": {
                        ip_id: {
                            "first_seen": rec["first_ts"],
                            "last_seen": rec["last_ts"],
                            "ticks": 1,
                            "family": rec["family"],
                            "subnet": rec["subnet"],
                            "subnet16": rec.get("subnet16", rec["subnet"]),
                        }
                        for ip_id, rec in collapsed_full.items()
                    },
                }
                print(f"WARN|{proto}|{email}|{uuid_val}|{exp}|{eff_full}|{ip_limit}|{','.join(ips_full)}")
                continue

        sample_ticks = st.get("sample_ticks", 1)

        if detect_mode == "balanced" and sample_ticks >= 3:
            # Multi-sample persistence evaluation
            pers_input = {}
            for ip_id, info in st.get("ips", {}).items():
                if info.get("last_seen", 0) >= (now_ts - active_tail_sec) and info.get("ticks", 0) >= min_persistent_samples:
                    pers_input[ip_id] = {
                        "hits": info.get("ticks", 0),
                        "first_ts": info.get("first_seen", now_ts),
                        "last_ts": info.get("last_seen", now_ts),
                        "family": info.get("family", 4),
                        "subnet": info.get("subnet", ""),
                        "subnet16": info.get("subnet16", info.get("subnet", "")),
                        "is_live": True,
                    }
            eff_pers, ips_pers, _ = evaluate_identities(pers_input, apply_min_hits=False)
            sustained = (st.get("post_warn_max_consec", 0) >= 2) or (
                st.get("violation_ticks", 0) >= (sample_ticks + 1) // 2
            )
            if eff_pers > ip_limit and sustained:
                pending_locks.append((proto, email, uuid_val, exp, ip_limit))
            else:
                warn_samples_by_proto[proto].pop(email, None)
                print(f"CLEAR|{proto}|{email}")
        else:
            # Strict mode or direct 5m-only checks without intermediate minute ticks
            if eff_full > ip_limit:
                pending_locks.append((proto, email, uuid_val, exp, ip_limit))
            else:
                warn_samples_by_proto[proto].pop(email, None)
                print(f"CLEAR|{proto}|{email}")

def is_pair_sequential_handover(ip_a, ip_b, email_activity, confirm_start_ts):
    """Detect whether (ip_a, ip_b) represents one device migrating (one-way A->B
    or single blink A->B->A) rather than concurrent multi-device usage.
    """
    pair = {ip_a, ip_b}
    pair_secs = {}
    ts_a = []
    ts_b = []
    for ts in sorted(email_activity):
        ips = {ip for ip, _ in email_activity[ts]} & pair
        if not ips:
            continue
        pair_secs[ts] = ips
        if ip_a in ips:
            ts_a.append(ts)
        if ip_b in ips:
            ts_b.append(ts)
    if not ts_a or not ts_b:
        return False

    shared = [ts for ts, ips in pair_secs.items() if len(ips) == 2]
    if len(shared) > 1:
        return False

    # Pattern 1: Clean one-way handover (A -> B or B -> A) with any offline gap >= 0s.
    # Require temporal ordering so simultaneous single-second hits are not treated as handover.
    for older_ts, newer_ts in ((ts_a, ts_b), (ts_b, ts_a)):
        if older_ts[0] < newer_ts[-1] and older_ts[-1] <= newer_ts[0] + 2:
            if not shared or (older_ts[-1] <= shared[0] <= newer_ts[0]):
                return True

    # Pattern 2: Single reconnect blink (A -> B -> A) inside handover window,
    # with no simultaneous activity during confirmation [confirm_start_ts..].
    conf_ips = {ip for ts, ips in pair_secs.items() if ts >= confirm_start_ts for ip in ips}
    if len(conf_ips) > 1:
        return False
    runs = []
    for ts, ips in sorted(pair_secs.items()):
        if len(ips) != 1:
            continue
        ip = next(iter(ips))
        if not runs or ip != runs[-1][0]:
            runs.append((ip, []))
        runs[-1][1].append(ts)
    if len(runs) == 3 and all(len(secs) >= 2 for _, secs in runs):
        # Must include recent transition (last 180s) so stale past blinks don't excuse current dual-use
        if runs[-1][1][-1] >= confirm_start_ts - 180:
            return not shared or any(
                before[1][-1] < shared[0] < after[1][0]
                for before, after in zip(runs, runs[1:])
            )
    return False

def collapse_handovers_for_email(live_dict, email_activity, covers_window):
    if not covers_window or not email_activity or len(live_dict) <= 1:
        return live_dict, []
    live_ids = set(live_dict.keys())
    live_ts = [ts for ts, items in email_activity.items() for ip_id, _ in items if ip_id in live_ids]
    if not live_ts:
        return live_dict, []
    earliest_live_ts = min(live_ts)

    # Disqualify only if a non-live 3rd IP was active recently (within active_tail_sec)
    # after the live pair began; old pre-handover dead IPs must not veto a handover.
    recent_cutoff = now_ts - active_tail_sec
    for ts, items in email_activity.items():
        if ts < recent_cutoff:
            continue
        for ip_id, _ in items:
            if ip_id not in live_ids and ts >= earliest_live_ts:
                return live_dict, []

    working = {ip_id: dict(rec) for ip_id, rec in live_dict.items()}
    collapsed_families = []
    changed = True
    while changed:
        changed = False
        keys = sorted(working.keys())
        for i in range(len(keys)):
            for j in range(i + 1, len(keys)):
                a, b = keys[i], keys[j]
                if working[a]["family"] != working[b]["family"]:
                    continue
                if is_pair_sequential_handover(a, b, email_activity, now_ts):
                    # Keep the most recently seen IP in access.log as representative
                    last_a = max(ts for ts, items in email_activity.items() if any(ip == a for ip, _ in items))
                    last_b = max(ts for ts, items in email_activity.items() if any(ip == b for ip, _ in items))
                    keep, drop = (b, a) if last_b >= last_a else (a, b)
                    merged = dict(working[keep])
                    merged["first_ts"] = min(working[a]["first_ts"], working[b]["first_ts"])
                    merged["last_ts"] = max(working[a]["last_ts"], working[b]["last_ts"])
                    merged["hits"] = working[a]["hits"] + working[b]["hits"]
                    working[keep] = merged
                    del working[drop]
                    collapsed_families.append(working[keep]["family"])
                    changed = True
                    break
            if changed:
                break
    return working, collapsed_families

# Confirm only prospective locks; all users share three batched API calls.
# Never union observations: require the same over-limit identities to survive
# every snapshot. Historical samples only nominate users for confirmation.
confirming = {(proto, email): (uuid_val, exp, ip_limit)
              for proto, email, uuid_val, exp, ip_limit in pending_locks}
stable_ips = {}
confirmation_evidence = {}
ss_enabled = bool(confirming) and is_ss_available()
ss_snapshots = []

for sample in range(3):
    if not confirming:
        break
    if sample:
        time.sleep(confirm_interval)
    live_data, live_errors, live_observed = fetch_online_api({email for _, email in confirming})
    if ss_enabled:
        ss_by_ip, ss_cf_active, ss_ok = collect_ss_snapshot()
        if ss_ok:
            ss_snapshots.append((time.monotonic(), ss_by_ip, ss_cf_active))
    for key, (_, _, ip_limit) in list(confirming.items()):
        proto, email = key
        if email not in live_data:
            print(f"DEFER|{proto}|{email}|{live_errors.get(email, 'api_unknown')}")
            del confirming[key]
            continue
        if time.monotonic() - live_observed[email] > 3:
            print(f"DEFER|{proto}|{email}|stale_api_snapshot")
            del confirming[key]
            continue
        observed_at = now_ts + int(live_observed[email] - api_clock_start)
        current = live_data[email]
        count, ips, _ = evaluate_identities(current, apply_min_hits=False)
        confirmation_evidence.setdefault(key, []).append({
            "at": observed_at, "count": count, "ips": ips,
        })
        if count <= ip_limit:
            warn_samples_by_proto[proto].pop(email, None)
            print(f"CLEAR|{proto}|{email}")
            del confirming[key]
            continue
        stable = set(current) if sample == 0 else stable_ips[key].intersection(current)
        stable_ips[key] = stable
        stable_count, _, _ = evaluate_identities(
            {ip: current[ip] for ip in stable}, apply_min_hits=False)
        if stable_count <= ip_limit:
            print(f"DEFER|{proto}|{email}|live_identities_changed")
            del confirming[key]

# Compute per-IP owner count from full API snapshot + final confirmation snapshot
ip_owner_sets = {}
for src_map in (online_api_data, live_data if confirming else {}):
    for owner_email, owner_ips in src_map.items():
        for ip_id in owner_ips:
            ip_owner_sets.setdefault(ip_id, set()).add(owner_email)
ip_owner_count = {ip_id: len(owners) for ip_id, owners in ip_owner_sets.items()}

flowing_over_limit = set()
stale_filtered_keys = set()
ss_statuses_by_key = {}
if detect_mode == "balanced" and ss_snapshots and confirming:
    for key, (_, _, ip_limit) in list(confirming.items()):
        proto, email = key
        current = live_data.get(email, {})
        statuses = {
            ip_id: classify_ip_socket_activity(ip_id, ss_snapshots, ip_owner_count)
            for ip_id in current
        }
        ss_statuses_by_key[key] = statuses
        non_stale = {ip_id: rec for ip_id, rec in current.items() if statuses[ip_id] != "STALE_ZOMBIE"}
        if len(non_stale) < len(current):
            active_count, _, _ = evaluate_identities(non_stale, apply_min_hits=False)
            if active_count <= ip_limit:
                stale_filtered_keys.add(key)
                continue
        flowing_only = {ip_id: rec for ip_id, rec in current.items() if statuses[ip_id] == "FLOWING"}
        flow_count, _, _ = evaluate_identities(flowing_only, apply_min_hits=False)
        if flow_count > ip_limit:
            flowing_over_limit.add(key)

handover_candidates = {}
handover_activity = {}
handover_dests = {}
handover_covers = False
confirm_end_ts = now_ts + int(time.monotonic() - api_clock_start)
if detect_mode == "balanced" and confirming:
    for key, (_, _, ip_limit) in confirming.items():
        if key in stale_filtered_keys or key in flowing_over_limit:
            continue
        _, email = key
        handover_candidates[key] = live_data[email]
    if handover_candidates:
        handover_activity, handover_dests, handover_covers = read_access_window(
            {email for _, email in handover_candidates},
            now_ts - handover_window,
            confirm_end_ts,
        )

for (proto, email), (uuid_val, exp, ip_limit) in confirming.items():
    if time.monotonic() - live_observed[email] > 3:
        print(f"DEFER|{proto}|{email}|stale_api_snapshot")
        continue
    if (proto, email) in stale_filtered_keys:
        print(f"DEFER|{proto}|{email}|stale_peer_no_traffic")
        continue
    if (proto, email) in handover_candidates:
        em_act = handover_activity.get(email, {})
        em_dests = handover_dests.get(email, {})
        working_map = live_data[email]

        # 1. Drop confirmed silent zombie IPs behind Cloudflare (non-mux)
        working_map, dropped_silent = filter_silent_stale_ips(
            working_map, em_act, em_dests, ss_statuses_by_key.get((proto, email)), handover_covers, confirm_end_ts
        )
        if dropped_silent:
            silent_count, _, _ = evaluate_identities(working_map, apply_min_hits=False)
            if silent_count <= ip_limit:
                print(f"DEFER|{proto}|{email}|stale_silent_peer")
                continue

        # 2. Collapse sequential handovers (airplane mode / network switch / tower handover)
        working_map, collapsed_fams = collapse_handovers_for_email(
            working_map,
            em_act,
            handover_covers,
        )
        if collapsed_fams:
            ho_count, _, _ = evaluate_identities(working_map, apply_min_hits=False)
            if ho_count <= ip_limit:
                reason = "ipv4_handover_pattern" if 4 in collapsed_fams else "ipv6_handover_pattern"
                print(f"DEFER|{proto}|{email}|{reason}")
                continue

        # 3. Collapse verified single-device carrier CGNAT dual-IP pairs
        working_map, cgnat_merged = collapse_cgnat_dual_ips(
            working_map, em_act, em_dests
        )
        if cgnat_merged:
            cg_count, _, _ = evaluate_identities(working_map, apply_min_hits=False)
            if cg_count <= ip_limit:
                print(f"DEFER|{proto}|{email}|cgnat_same_device_dual_ip")
                continue
    evidence = json.dumps(confirmation_evidence[(proto, email)], separators=(",", ":"))
    # Log the final CURRENT snapshot, never historical IPs absent from it.
    count, ips, _ = evaluate_identities(live_data[email], apply_min_hits=False)
    print(f"CONFIRM|{proto}|{email}|{evidence}")
    warn_samples_by_proto[proto].pop(email, None)
    print(f"LOCK|{proto}|{email}|{uuid_val}|{exp}|{count}|{ip_limit}|{','.join(ips)}")

for proto in ("vmess", "vless", "trojan"):
    save_warn_samples(proto, warn_samples_by_proto[proto])
PY
)

if [[ -n "$ACTIONS" ]]; then
    while IFS='|' read -r action proto user uuid exp ip_count ip_limit ips_csv; do
        [[ -n "$action" && -n "$proto" && -n "$user" ]] || continue
        warn_file="${XRAY_LIMIT_DIR}/warn-${proto}"
        iplock_file="${XRAY_LIMIT_DIR}/iplock-${proto}"
        case "$action" in
            CONFIRM)
                echo "${NOW_FMT} ${proto} ${user} CONFIRM ${uuid}" >> "$XRAY_IPLOCK_LOG"
                ;;
            DEFER)
                echo "${NOW_FMT} ${proto} ${user} DEFER (live confirmation: ${uuid})" >> "$XRAY_IPLOCK_LOG"
                ;;
            CLEAR)
                sed -i "/^${user} /d" "$warn_file"
                ;;
            WARN)
                sed -i "/^${user} /d" "$warn_file"
                echo "$user $NOW_EPOCH $ip_count $ips_csv" >> "$warn_file"
                echo "${NOW_FMT} ${proto} ${user} warning 1/2 (ip ${ip_count}/${ip_limit}: ${ips_csv})" >> "$XRAY_IPLOCK_LOG"
                ;;
            LOCK)
                if [[ "$proto" == "vmess" || "$proto" == "vless" ]] && \
                    declare -F slowdns_is_package >/dev/null 2>&1 && SLOWDNS_XRAY_LOCK_FD=9 slowdns_is_package "$user"; then
                    if SLOWDNS_XRAY_LOCK_FD=9 slowdns_lock_package "$user" "$((NOW_EPOCH + LOCK_SEC))" multi_ip; then
                        sed -i "/^${user} /d" "$warn_file"
                        echo "${NOW_FMT} ${proto} ${user} SlowDNS PACKAGE LOCKED (SSH/VMess/VLESS)" >> "$XRAY_IPLOCK_LOG"
                    else
                        echo "${NOW_FMT} ${proto} ${user} SlowDNS PACKAGE LOCK DEFERRED" >> "$XRAY_IPLOCK_LOG"
                    fi
                    continue
                fi
                remove_user_config "$proto" "$user"
                sed -i "/^${user} /d" "$warn_file" "$iplock_file"
                unlock_epoch=$((NOW_EPOCH + LOCK_SEC))
                echo "$user $uuid $exp $unlock_epoch" >> "$iplock_file"
                echo "${NOW_FMT} ${proto} ${user} locked ${DURATION_MIN}m (ip ${ip_count}/${ip_limit}: ${ips_csv})" >> "$XRAY_IPLOCK_LOG"
                if declare -F send_account_status_notif >/dev/null 2>&1; then
                    send_account_status_notif "$proto" "$user" "locked" "multi_ip" "{\"ip_count\":${ip_count},\"ip_limit\":${ip_limit},\"duration_min\":${DURATION_MIN},\"ips\":\"${ips_csv}\"}"
                fi
                if ! xray_api_remove_user "$proto" "$user"; then
                    NEED_RESTART=1
                fi
                ;;
        esac
    done <<< "$ACTIONS"
fi

if (( NEED_RESTART == 1 )) && [[ "$XRAY_SKIP_RESTART" != "1" ]]; then
    systemctl restart xray >/dev/null 2>&1 || true
fi
