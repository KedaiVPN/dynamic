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
XRAY_IPLOCK_CONFIRM_INTERVAL_SEC="${XRAY_IPLOCK_CONFIRM_INTERVAL_SEC:-10}"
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
            NEED_RESTART=1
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
    "$XRAY_IPLOCK_CONFIRM_INTERVAL_SEC" <<'PY'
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
) = sys.argv[1:18]

window = int(win_s) if win_s.isdigit() and int(win_s) > 0 else 120
sample_window = int(sample_win_s) if sample_win_s.isdigit() and int(sample_win_s) > 0 else 75
warn_ttl = int(ttl_s) if ttl_s.isdigit() and int(ttl_s) > 0 else 900
now_ts = int(now_s) if now_s.isdigit() else int(datetime.datetime.now().timestamp())
min_hits = int(min_hits_s) if min_hits_s.isdigit() and int(min_hits_s) >= 1 else (2 if detect_mode == "balanced" else 1)
active_tail_sec = int(active_tail_s) if active_tail_s.isdigit() and int(active_tail_s) > 0 else 120
min_persistent_samples = int(min_pers_s) if min_pers_s.isdigit() and int(min_pers_s) >= 1 else 2
confirm_interval = int(confirm_interval_s) if confirm_interval_s.isdigit() and 0 <= int(confirm_interval_s) <= 30 else 10
api_clock_start = time.monotonic()
disable_online_api = disable_api_s == "1"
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
    return (net64, 6, net64, net64)

def merge_ip_record(bucket, ip_id, family, subnet, ts, hits=1, is_live=False, subnet16=None):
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
        # Group IPv4 records:
        # First group by subnet16 (same ISP network allocation, e.g. Telkomsel/XL/Indosat /16)
        by_subnet16 = {}
        final_map = {}
        for ip_id, rec in filtered.items():
            if rec["family"] == 4:
                by_subnet16.setdefault(rec.get("subnet16", rec["subnet"]), []).append((ip_id, rec))
            else:
                final_map[ip_id] = rec

        for subnet16, items in by_subnet16.items():
            if len(items) == 1:
                ip_id, rec = items[0]
                final_map[ip_id] = rec
                continue
            # If all items share the exact same /24, check strict sequential rotation (+5s)
            same_subnet24 = len({rec["subnet"] for _, rec in items}) == 1
            grace_sec = 5 if same_subnet24 else 20
            # For inter-subnet /16 roaming (e.g. mobile BTS handover across /24 pools),
            # check if connections are sequential with a reasonable handover transition window.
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
                # Sequential CGNAT / mobile tower handover within the same /16 network -> treat as 1 device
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
            # v26 OnlineMap lastSeen is link-add time, NOT packet activity.
            # Stamp current membership so live peers overlap even within a /24.
            merge_ip_record(bucket, ip_id, fam, subnet, observed_at, is_live=True, subnet16=sub16)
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
                return email, parse_ips([{"ip": ip} for ip in payload.get("ips", {})], started), None, started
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

for proto, w_user in clear_ops:
    warn_samples_by_proto[proto].pop(w_user, None)
    print(f"CLEAR|{proto}|{w_user}")

pending_locks = []
for email, entries in sorted(candidates.items()):
    for proto, uuid_val, exp, ip_limit, _, valid_warn, warn_ts in entries:
        if email not in online_api_data:
            print(f"DEFER|{proto}|{email}|{online_api_errors.get(email, 'api_unknown')}")
            if valid_warn:
                continue
        full_ips = get_user_ip_dict(proto, email, prefer_tail=False)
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
        st = update_sample_state(proto, email, warn_ts, ip_limit, tail_ips)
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

def is_ipv4_handover(activity, active_since):
    # Only recent client transitions can excuse two concurrently listed IPs.
    activity = {ts: ips for ts, ips in activity.items() if ts >= active_since}
    shared = [ts for ts, ips in activity.items() if len(ips) == 2]
    if len(shared) > 1:
        return False
    runs = []
    for ts, ips in sorted(activity.items()):
        if len(ips) != 1:
            continue
        ip = next(iter(ips))
        if runs and ts - runs[-1][1][-1] > 5:
            return False
        if not runs or ip != runs[-1][0]:
            runs.append((ip, []))
        runs[-1][1].append(ts)
    if len(runs) != 3 or any(len(seconds) < 3 for _, seconds in runs):
        # Also check for clean one-way handover (A -> B migration) within 30s
        if len(runs) == 2 and all(len(seconds) >= 2 for _, seconds in runs):
            # Two distinct IPs, sequential run
            return not shared or (before_leg := runs[0][1][-1]) <= shared[0] <= runs[1][1][0]
        return False
    return not shared or any(
        before[1][-1] < shared[0] < after[1][0]
        for before, after in zip(runs, runs[1:])
    )


def recent_handover_emails(ipv4_by_email, end_ts):
    # Read once for all candidates, only after live confirmation. Include new
    # activity during confirmation so it can disprove the handover pattern.
    if not ipv4_by_email or not os.path.isfile(access_log):
        return set()
    window_start_ts = now_ts - 180
    confirmation_start_ts = now_ts - 30
    tail_bytes = 1024 * 1024
    try:
        with open(access_log, "rb") as f:
            offset = max(0, f.seek(0, os.SEEK_END) - tail_bytes)
            f.seek(offset)
            data = f.read(tail_bytes)
    except OSError:
        return set()
    if offset:
        data = data.partition(b"\n")[2]
    complete = data.rpartition(b"\n")[0]
    activity = {}
    other_ipv4 = set()
    covers_window = not offset
    for line in complete.split(b"\n"):
        match = line_re.match(line.decode(errors="replace"))
        if not match:
            continue
        stamp, src, email = match.groups()
        if email not in ipv4_by_email and covers_window:
            continue
        try:
            ts = int(datetime.datetime.strptime(stamp, "%Y/%m/%d %H:%M:%S").timestamp())
        except ValueError:
            continue
        if ts <= window_start_ts:
            covers_window = True
        if email not in ipv4_by_email or not window_start_ts <= ts <= end_ts:
            continue
        info = norm_ip_info(src)
        if info is None or info[1] != 4:
            continue
        if info[0] not in ipv4_by_email[email]:
            other_ipv4.add(email)
            continue
        activity.setdefault(email, {}).setdefault(ts, set()).add(info[0])
    if not covers_window:
        return set()
    return {email for email, seconds in activity.items()
            if email not in other_ipv4 and is_ipv4_handover(seconds, confirmation_start_ts)}


# Confirm only prospective locks; all users share three batched API calls.
# Never union observations: require the same over-limit identities to survive
# every snapshot. Historical samples only nominate users for confirmation.
confirming = {(proto, email): (uuid_val, exp, ip_limit)
              for proto, email, uuid_val, exp, ip_limit in pending_locks}
stable_ips = {}
confirmation_evidence = {}
for sample in range(3):
    if not confirming:
        break
    if sample:
        time.sleep(confirm_interval)
    live_data, live_errors, live_observed = fetch_online_api({email for _, email in confirming})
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

handover_candidates = {}
if detect_mode == "balanced":
    for key, (_, _, ip_limit) in confirming.items():
        _, email = key
        if ip_limit != 1:
            continue
        ipv4 = {ip for ip, rec in live_data[email].items() if rec["family"] == 4}
        if len(ipv4) != 2 or not ipv4 <= stable_ips[key]:
            continue
        # Exactly the same IPv4 pair throughout; a separate IPv6 excess
        # or a third IPv4 must not be excused by a two-address handover.
        if any(s["count"] != 2 or len(s["ips"]) > 3 for s in confirmation_evidence[key]):
            continue
        handover_candidates[key] = ipv4
handover_emails = recent_handover_emails(
    {email: ipv4 for (_, email), ipv4 in handover_candidates.items()},
    now_ts + int(time.monotonic() - api_clock_start),
)

for (proto, email), (uuid_val, exp, ip_limit) in confirming.items():
    if time.monotonic() - live_observed[email] > 3:
        print(f"DEFER|{proto}|{email}|stale_api_snapshot")
        continue
    if (proto, email) in handover_candidates and email in handover_emails:
        print(f"DEFER|{proto}|{email}|ipv4_handover_pattern")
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
                NEED_RESTART=1
                ;;
        esac
    done <<< "$ACTIONS"
fi

if (( NEED_RESTART == 1 )) && [[ "$XRAY_SKIP_RESTART" != "1" ]]; then
    systemctl restart xray >/dev/null 2>&1 || true
fi
