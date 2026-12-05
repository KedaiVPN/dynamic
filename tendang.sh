#!/bin/bash

# // License Checking
if [ -z "${RUN_LOCK_DIR:-}" ] && [ -f /usr/local/bin/cek-lisensi ]; then
    /usr/local/bin/cek-lisensi --check-only || exit 1
fi

# Autokill User SSH Multi-Login (5m Scan Interval + 2-Strike Warn/Lock + IP Log + Auto-Unlock)
# Only counts authenticated inbound SSH/Dropbear connections (ignores outbound tunnel sockets),
# deduplicates real client IPs, applies a session-age grace window, warns on first violation,
# and locks only if multi-login persists on the next 5-minute check.

case ":$PATH:" in
    *:/usr/sbin:*) ;;
    *) export PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" ;;
esac

if [ -z "$BASH_VERSION" ]; then
    exec /bin/bash "$0" "$@"
fi

# Configuration (allow overrides for testing)
DEFAULT_LIMIT="${DEFAULT_LIMIT:-1}"
DEFAULT_DURATION="${DEFAULT_DURATION:-5}"
SCAN_INTERVAL_SEC="${SCAN_INTERVAL_SEC:-300}"
SCAN_GRACE_SEC="${SCAN_GRACE_SEC:-5}"
WARN_TTL_SEC="${WARN_TTL_SEC:-900}"
MIN_SESSION_AGE_SEC="${MIN_SESSION_AGE_SEC:-75}"
# Socket loopback yang tidak menerima/mengirim paket selama ini dianggap sisa handover.
STALE_SOCKET_IDLE_SEC="${STALE_SOCKET_IDLE_SEC:-90}"
# Mapping WS lebih tua dari ini diabaikan (melindungi dari port reuse setelah restart).
MAPPING_MAX_AGE_SEC="${MAPPING_MAX_AGE_SEC:-600}"
# Fallback pembacaan /var/log/ws-stunnel.log bila mapping file tidak tersedia.
ENABLE_WS_LOG_FALLBACK="${ENABLE_WS_LOG_FALLBACK:-1}"
WS_LOG_TAIL_LINES="${WS_LOG_TAIL_LINES:-5000}"
LIMIT_FILE="${LIMIT_FILE:-/etc/ssh/limit-user.conf}"
DURATION_FILE="${DURATION_FILE:-/etc/ssh/autokill-duration.conf}"
LOG_FILE="${LOG_FILE:-/root/log-limit.txt}"
WS_LOG_FILE="${WS_LOG_FILE:-/var/log/ws-stunnel.log}"
ACTIVE_MAPPING_DIR="${ACTIVE_MAPPING_DIR:-/run/ws-stunnel/active}"
RUN_LOCK_DIR="${RUN_LOCK_DIR:-/run/ssh-autokill}"
LASTSCAN_FILE="${LASTSCAN_FILE:-$RUN_LOCK_DIR/lastscan}"
DROPBEAR_JOURNAL_LINES="${DROPBEAR_JOURNAL_LINES:-5000}"
DROPBEAR_AUTH_LOG="${DROPBEAR_AUTH_LOG:-/var/log/auth.log}"
NOW_EPOCH="${NOW_EPOCH:-}"

mkdir -p "$RUN_LOCK_DIR" 2>/dev/null || true
mkdir -p "$(dirname "$LASTSCAN_FILE")" "$(dirname "$LOG_FILE")" 2>/dev/null || true

# --- Helper Functions ---
get_duration() {
    local duration
    duration=$(awk 'NF{print $1; exit}' "$DURATION_FILE" 2>/dev/null)
    if [[ ! "$duration" =~ ^[0-9]+$ ]] || [ "$duration" -le 0 ]; then
        duration=$DEFAULT_DURATION
    fi
    echo "$duration"
}

get_limit() {
    local user="$1"
    local limit
    limit=$(awk -v user="$user" '$1==user {print $2; found=1; exit} END{if(!found) print ""}' "$LIMIT_FILE" 2>/dev/null)
    if [[ ! "$limit" =~ ^[0-9]+$ ]] || [ "$limit" -le 0 ]; then
        limit=$DEFAULT_LIMIT
    fi
    echo "$limit"
}

is_loopback_ip() {
    local ip="$1"
    [[ "$ip" == "127.0.0.1" || "$ip" == "::1" || "$ip" == "::ffff:127.0.0.1" ]]
}

normalize_ip() {
    local ip="$1"
    ip="${ip#[}"
    ip="${ip%]}"
    ip="${ip#::ffff:}"
    echo "$ip"
}

is_ipv4_literal() { [[ "$1" == *.* && "$1" != *:* ]]; }

# Prefix /64 kanonik (hex lowercase) untuk alamat IPv6 apa pun.
ipv6_prefix64() {
    local ip="$1" head tail fill i out
    local -a h=() g=() p=()
    ip="${ip%%\%*}"
    ip="${ip,,}"
    if [[ "$ip" == *"::"* ]]; then
        head="${ip%%::*}"
        tail="${ip#*::}"
        [[ -n "$head" ]] && IFS=':' read -ra h <<< "$head"
        [[ -n "$tail" ]] && IFS=':' read -ra g <<< "$tail"
        fill=$(( 8 - ${#h[@]} - ${#g[@]} ))
        out=""
        for ((i=0; i<${#h[@]}; i++)); do out+="${h[i]:-0}:"; done
        for ((i=0; i<fill; i++)); do out+="0:"; done
        for ((i=0; i<${#g[@]}; i++)); do out+="${g[i]:-0}:"; done
        ip="${out%:}"
    fi
    IFS=':' read -ra p <<< "$ip"
    printf '%x:%x:%x:%x::/64' \
        "$((16#${p[0]:-0}))" "$((16#${p[1]:-0}))" \
        "$((16#${p[2]:-0}))" "$((16#${p[3]:-0}))"
}

# Identitas perangkat: IPv4 apa adanya, IPv6 dilipat ke /64 (privacy address rotate).
ip_identity() {
    local ip="$1"
    if is_ipv4_literal "$ip"; then
        printf '%s' "$ip"
    else
        ipv6_prefix64 "$ip"
    fi
}

# Kunci grup pelipatan CGNAT: IPv4 -> /16, IPv6 -> /64.
ip_group_key() {
    local ip="$1"
    if is_ipv4_literal "$ip"; then
        local -a oct=()
        IFS='.' read -ra oct <<< "$ip"
        printf 'v4:%s.%s' "${oct[0]:-0}" "${oct[1]:-0}"
    else
        printf 'v6:%s' "$(ipv6_prefix64 "$ip")"
    fi
}

valid_ip_literal() {
    local ip="$1"
    if is_ipv4_literal "$ip"; then
        [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
        local -a o=()
        local part
        IFS='.' read -ra o <<< "$ip"
        for part in "${o[@]}"; do
            [ "$((10#$part))" -le 255 ] || return 1
        done
        return 0
    fi
    [[ "$ip" == *:* && "$ip" =~ ^[0-9a-fA-F:.]+$ ]]
}

format_ts() {
    date -d "@$1" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date +"%Y-%m-%d %X"
}

if [[ "$NOW_EPOCH" =~ ^[0-9]+$ ]]; then
    now_epoch="$NOW_EPOCH"
else
    now_epoch=$(date +%s)
fi

declare -A JUST_UNLOCKED

STATUS_NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"
if [ -f "$STATUS_NOTIF_LIB" ]; then
    . "$STATUS_NOTIF_LIB"
fi

# SlowDNS membership is explicit; same-named ordinary accounts remain independent.
SLOWDNS_ACCOUNT_LOCK_LIB="${SLOWDNS_ACCOUNT_LOCK_LIB:-/usr/lib/slowdns-account-lock.sh}"
if [ -f "$SLOWDNS_ACCOUNT_LOCK_LIB" ]; then
    . "$SLOWDNS_ACCOUNT_LOCK_LIB"
    if ! slowdns_unlock_due "$now_epoch"; then
        printf '%s - SlowDNS package auto-unlock deferred\n' "$(format_ts "$now_epoch")" >> "$LOG_FILE"
    fi
fi

# --- Phase 0: Unlock any accounts whose lock duration has expired (runs every minute via cron) ---
if [ -d "$RUN_LOCK_DIR" ]; then
    for unlock_file in "$RUN_LOCK_DIR"/*.unlock; do
        [ -e "$unlock_file" ] || continue
        locked_user=$(basename "$unlock_file" .unlock)
        if declare -F slowdns_is_locked >/dev/null 2>&1 && slowdns_is_locked "$locked_user"; then
            continue
        fi
        unlock_at=$(awk 'NF{print $1; exit}' "$unlock_file" 2>/dev/null)
        if [[ "$unlock_at" =~ ^[0-9]+$ ]] && [ "$now_epoch" -ge "$unlock_at" ]; then
            if rm "$unlock_file" 2>/dev/null; then
                usermod -U "$locked_user" >/dev/null 2>&1 || true
                rm -f "/tmp/lock-$locked_user" "$RUN_LOCK_DIR/$locked_user.warn"
                JUST_UNLOCKED["$locked_user"]=1
                echo "$(format_ts "$now_epoch") - $locked_user - UNLOCKED (autolock expired)" >> "$LOG_FILE"
                if declare -F send_account_status_notif >/dev/null 2>&1; then
                    send_account_status_notif "ssh" "$locked_user" "unlocked" "autolock_expired" "{}"
                fi
            fi
        fi
    done
fi

# --- Gate Multi-Login Scan to every 5 minutes (default 300s) ---
if [ -r "$LASTSCAN_FILE" ]; then
    last_scan=$(tr -dc '0-9' < "$LASTSCAN_FILE" 2>/dev/null || true)
    scan_threshold=$((SCAN_INTERVAL_SEC - SCAN_GRACE_SEC))
    if [ "$scan_threshold" -lt 0 ]; then
        scan_threshold=0
    fi
    if [[ "$last_scan" =~ ^[0-9]+$ ]] && [ "$now_epoch" -ge "$last_scan" ] && [ "$((now_epoch - last_scan))" -lt "$scan_threshold" ]; then
        exit 0
    fi
fi
printf '%s\n' "$now_epoch" > "$LASTSCAN_FILE"

# Read live WS tunnel mappings keyed by the backend listener and proxy source port.
ACTIVE_MAPPING_DIR="${ACTIVE_MAPPING_DIR:-/run/ws-stunnel/active}"
declare -A ACTIVE_SOCKET_TO_REAL_IP
if [ -d "$ACTIVE_MAPPING_DIR" ]; then
    while IFS= read -r -d '' mapping_file; do
        mapping_name="${mapping_file##*/}"
        [[ "$mapping_name" =~ ^([0-9]+)-([0-9]+)-([a-f0-9]{32})$ ]] || continue
        backend_port="${BASH_REMATCH[1]}"
        source_port="${BASH_REMATCH[2]}"
        expected_token="${BASH_REMATCH[3]}"
        # Abaikan mapping basi: file tua bisa menunjuk port yang sudah dipakai ulang.
        mapping_mtime=$(stat -c %Y "$mapping_file" 2>/dev/null || echo 0)
        if [[ "$mapping_mtime" =~ ^[0-9]+$ ]] && [ "$mapping_mtime" -gt 0 ]; then
            if [ $((now_epoch - mapping_mtime)) -gt "$MAPPING_MAX_AGE_SEC" ]; then
                continue
            fi
        fi
        IFS='|' read -r mapping_token mapped_ip < "$mapping_file" || continue
        [[ "$mapping_token" == "$expected_token" && -n "$mapped_ip" ]] || continue
        mapped_ip=$(normalize_ip "$mapped_ip")
        is_loopback_ip "$mapped_ip" && continue
        ACTIVE_SOCKET_TO_REAL_IP["${backend_port}|${source_port}"]="$mapped_ip"
    done < <(find "$ACTIVE_MAPPING_DIR" -maxdepth 1 -type f -print0 2>/dev/null)
fi

# Fallback: reconstruct source-port -> real IP from the ws-stunnel CONNECT/DISCONNECT log.
# Only used for loopback sockets that have no live mapping file.
declare -A PORT_TO_REAL_IP
if [ "$ENABLE_WS_LOG_FALLBACK" = "1" ] && [ -r "$WS_LOG_FILE" ] && [ ${#ACTIVE_SOCKET_TO_REAL_IP[@]} -eq 0 ]; then
    while IFS='|' read -r _ws_ts _ws_action _ws_port _ws_ip; do
        [[ "$_ws_port" =~ ^[0-9]+$ ]] || continue
        if [ "$_ws_action" = "CONNECT" ]; then
            _ws_ip=$(normalize_ip "${_ws_ip:-}")
            valid_ip_literal "$_ws_ip" || continue
            is_loopback_ip "$_ws_ip" && continue
            PORT_TO_REAL_IP["$_ws_port"]="$_ws_ip"
        elif [ "$_ws_action" = "DISCONNECT" ]; then
            unset 'PORT_TO_REAL_IP[$_ws_port]'
        fi
    done < <(tail -n "$WS_LOG_TAIL_LINES" "$WS_LOG_FILE" 2>/dev/null)
fi

# --- Phase 1b: Socket idle time (ss -tnoi) to drop dead loopback handover sockets ---
declare -A SOCKET_IDLE_SEC
_last_key=""
while IFS= read -r _line; do
    if [[ "$_line" =~ ^ESTAB[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]+([^[:space:]]+)[[:space:]]+([^[:space:]]+) ]]; then
        _last_key="${BASH_REMATCH[1]}|${BASH_REMATCH[2]}"
        continue
    fi
    [[ -n "$_last_key" ]] || continue
    if [[ "$_line" =~ lastrcv:([0-9]+) ]]; then
        SOCKET_IDLE_SEC["$_last_key"]="${BASH_REMATCH[1]}"
        _last_key=""
    elif [[ "$_line" =~ lastsnd:([0-9]+) ]] && [ -z "${SOCKET_IDLE_SEC[$_last_key]:-}" ]; then
        SOCKET_IDLE_SEC["$_last_key"]="${BASH_REMATCH[1]}"
    fi
done < <(ss -H -tnoi 2>/dev/null)

# --- Phase 2: Collect Listening Ports & Process Table ---
declare -A SSHD_PORTS
declare -A DROPBEAR_PORTS

while read -r state _ _ local_addr _ proc_info; do
    [ "$state" == "LISTEN" ] || continue
    lport="${local_addr##*:}"
    [[ "$lport" =~ ^[0-9]+$ ]] || continue
    if [[ "$proc_info" == *'"sshd"'* ]]; then
        SSHD_PORTS["$lport"]=1
    fi
    if [[ "$proc_info" == *'"dropbear"'* ]]; then
        DROPBEAR_PORTS["$lport"]=1
    fi
done < <(ss -H -tlnp 2>/dev/null)

# Fallback ports if ss -tlnp had no process names (e.g. non-standard env)
if [ ${#SSHD_PORTS[@]} -eq 0 ]; then
    for p in 22 2253 40000; do SSHD_PORTS["$p"]=1; done
fi
if [ ${#DROPBEAR_PORTS[@]} -eq 0 ]; then
    for p in 109 143 58080; do DROPBEAR_PORTS["$p"]=1; done
fi

declare -A PS_USER
declare -A PS_PPID
declare -A PS_ETIME
declare -A PS_ARGS
declare -A PRIV_TO_CHILD

while read -r pid ppid etime owner args; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    PS_USER["$pid"]="$owner"
    PS_PPID["$pid"]="$ppid"
    PS_ETIME["$pid"]="${etime:-0}"
    PS_ARGS["$pid"]="$args"
    if [[ "$owner" != "root" && "$owner" != "sshd" && "$args" == sshd:* ]]; then
        PRIV_TO_CHILD["$ppid"]="$pid"
    fi
done < <(ps -eo pid=,ppid=,etimes=,user:64=,args= 2>/dev/null)

# Lazy Dropbear journal + auth.log loader (only invoked if an inbound Dropbear socket exists)
DROPBEAR_LOADED=0
declare -A DROPBEAR_KEY_TO_USER
load_dropbear_logs() {
    [ "$DROPBEAR_LOADED" -eq 1 ] && return
    DROPBEAR_LOADED=1
    local raw_db=""
    if [ -f "$DROPBEAR_AUTH_LOG" ]; then
        raw_db=$(grep 'dropbear' "$DROPBEAR_AUTH_LOG" 2>/dev/null | tail -n "$DROPBEAR_JOURNAL_LINES" || true)
    fi
    if command -v journalctl >/dev/null 2>&1; then
        local j_db
        j_db=$(journalctl -u dropbear -n "$DROPBEAR_JOURNAL_LINES" --no-pager 2>/dev/null || true)
        if [ -n "$j_db" ]; then
            raw_db="${raw_db}"$'\n'"${j_db}"
        fi
    fi
    while IFS= read -r line; do
        if [[ "$line" =~ auth\ succeeded\ for\ \'([a-zA-Z0-9._-]+)\'\ from\ ([0-9a-fA-F.:]+):([0-9]+) ]]; then
            u="${BASH_REMATCH[1]}"
            sip=$(normalize_ip "${BASH_REMATCH[2]}")
            sport="${BASH_REMATCH[3]}"
            DROPBEAR_KEY_TO_USER["${sip}:${sport}"]="$u"
        fi
    done <<< "$raw_db"
}

# --- Phase 3: Inspect Only Inbound Established SSH / Dropbear Sockets ---
declare -A SEEN_SESSIONS
declare -A USER_MATURE_COUNT
declare -A USER_MATURE_IPS
declare -A USER_ALL_PIDS
# identity entries: "<identity>|<active>" where active=1 means a socket for that
# identity was seen with recent packet activity (ss -tnoi lastrcv/lastsnd).
declare -A USER_IDENTITIES
declare -A USER_UNMAPPED_LOOPBACK
declare -A USER_IDENT_GROUP_OF
declare -A USER_IDENT_DISPLAY

get_user_identity_set() {
    local user="$1" key out=""
    for key in "${!USER_IDENTITIES[@]}"; do
        [[ "${key%%|*}" == "$user" ]] || continue
        [ "${USER_IDENTITIES[$key]}" = "1" ] || continue
        out="${out:+$out,}${key#*|}"
    done
    printf '%s' "$out"
}

# Hitung irisan dua himpunan identitas (koma-terpisah). Kosong = tidak ada bukti sama.
identity_intersection() {
    local a="$1" b="$2" x y out=""
    local -a la=() lb=()
    IFS=',' read -ra la <<< "$a"
    IFS=',' read -ra lb <<< "$b"
    for x in "${la[@]}"; do
        [ -n "$x" ] || continue
        for y in "${lb[@]}"; do
            if [ "$x" = "$y" ]; then
                out="${out:+$out,}$x"
                break
            fi
        done
    done
    printf '%s' "$out"
}

add_pid_for_user() {
    local u="$1"
    local p="$2"
    [[ "$p" =~ ^[0-9]+$ ]] || return
    [ "$p" -gt 1 ] || return
    if [[ " ${USER_ALL_PIDS[$u]:-} " != *" $p "* ]]; then
        USER_ALL_PIDS["$u"]="${USER_ALL_PIDS[$u]:-} $p"
    fi
}

while read -r state _ _ local_addr remote_addr proc_info; do
    [ "$state" == "ESTAB" ] || continue
    local_port="${local_addr##*:}"
    remote_port="${remote_addr##*:}"
    remote_ip=$(normalize_ip "${remote_addr%:*}")

    is_sshd=0
    is_dropbear=0
    if [[ -n "${SSHD_PORTS[$local_port]:-}" && "$proc_info" == *'"sshd"'* ]]; then
        is_sshd=1
    elif [[ -n "${DROPBEAR_PORTS[$local_port]:-}" && "$proc_info" == *'"dropbear"'* ]]; then
        is_dropbear=1
    else
        continue
    fi

    # Deduplicate same inbound socket
    sock_key="${local_addr}|${remote_addr}"
    if [ -n "${SEEN_SESSIONS[$sock_key]:-}" ]; then
        continue
    fi
    SEEN_SESSIONS["$sock_key"]=1

    pids=$(grep -oE 'pid=[0-9]+' <<< "$proc_info" | cut -d= -f2)
    [ -n "$pids" ] || continue

    user=""
    session_age=0
    session_pids=""

    if [ "$is_sshd" -eq 1 ]; then
        for p in $pids; do
            owner="${PS_USER[$p]:-}"
            args="${PS_ARGS[$p]:-}"
            if [[ -n "$owner" && "$owner" != "root" && "$owner" != "sshd" ]]; then
                user="$owner"
                session_age="${PS_ETIME[$p]:-0}"
                session_pids="$session_pids $p"
                ppid="${PS_PPID[$p]:-0}"
                if [[ "${PS_ARGS[$ppid]:-}" == *"[priv]"* ]]; then
                    session_pids="$session_pids $ppid"
                fi
                break
            fi
        done
        if [ -z "$user" ]; then
            for p in $pids; do
                child="${PRIV_TO_CHILD[$p]:-}"
                if [ -n "$child" ]; then
                    user="${PS_USER[$child]:-}"
                    session_age="${PS_ETIME[$child]:-${PS_ETIME[$p]:-0}}"
                    session_pids="$p $child"
                    break
                fi
            done
        fi
    elif [ "$is_dropbear" -eq 1 ]; then
        load_dropbear_logs
        user="${DROPBEAR_KEY_TO_USER[${remote_ip}:${remote_port}]:-}"
        for p in $pids; do
            # Never target master dropbear listener (ppid == 1)
            if [ "${PS_PPID[$p]:-1}" -gt 1 ]; then
                session_age="${PS_ETIME[$p]:-0}"
                session_pids="$session_pids $p"
            fi
        done
    fi

    # Skip unauthenticated / preauth / root / system accounts
    [[ -n "$user" && "$user" != "root" && "$user" != "nobody" ]] || continue
    uid=$(id -u "$user" 2>/dev/null || echo 0)
    [[ "$uid" =~ ^[0-9]+$ ]] && [ "$uid" -ge 1000 ] || continue

    for sp in $session_pids; do
        add_pid_for_user "$user" "$sp"
    done

    real_ip="$remote_ip"
    if is_loopback_ip "$remote_ip"; then
        mapped_ip="${ACTIVE_SOCKET_TO_REAL_IP["${local_port}|${remote_port}"]:-}"
        if [ -z "$mapped_ip" ]; then
            mapped_ip="${PORT_TO_REAL_IP[$remote_port]:-}"
        fi
        if [ -n "$mapped_ip" ]; then
            real_ip="$mapped_ip"
        fi
    fi

    # Ignore brand-new sessions inside reconnect grace period
    [[ "$session_age" =~ ^[0-9]+$ ]] || session_age=0
    if [ "$session_age" -lt "$MIN_SESSION_AGE_SEC" ]; then
        continue
    fi

    # Loopback tetap tanpa mapping = atribusi tidak diketahui. Ini bukan bukti
    # multi-device: socket lama yang belum di-reap juga terlihat seperti ini.
    if is_loopback_ip "$real_ip"; then
        USER_UNMAPPED_LOOPBACK["$user"]=$(( ${USER_UNMAPPED_LOOPBACK[$user]:-0} + 1 ))
        continue
    fi

    # Socket yang tidak bertukar paket selama STALE_SOCKET_IDLE_SEC adalah sisa
    # handover BTS, bukan sesi kedua yang hidup.
    idle_sec="${SOCKET_IDLE_SEC["${local_addr}|${remote_addr}"]:-}"
    [[ "$idle_sec" =~ ^[0-9]+$ ]] || idle_sec=""
    is_active_peer=1
    if [ -n "$idle_sec" ] && [ "$idle_sec" -gt "$STALE_SOCKET_IDLE_SEC" ]; then
        is_active_peer=0
    fi

    identity=$(ip_identity "$real_ip")
    group=$(ip_group_key "$real_ip")
    id_key="${user}|${identity}"

    if [ -z "${USER_IDENTITIES[$id_key]:-}" ]; then
        USER_IDENTITIES["$id_key"]="$is_active_peer"
    elif [ "$is_active_peer" = "1" ]; then
        USER_IDENTITIES["$id_key"]=1
    fi
    USER_IDENT_GROUP_OF["$id_key"]="$group"
    USER_IDENT_DISPLAY["$id_key"]="$real_ip"
done < <(ss -H -tnp 2>/dev/null)

# --- Phase 3b: Collapse CGNAT /16 rotation, keep genuinely concurrent peers ---
# Per user, identities are grouped by carrier /16 (IPv4) or /64 (IPv6).
# A group counts as max(1, active_peers): one live peer means the extra
# identities are stale sockets from tower handover, not extra devices.
declare -A GROUP_ACTIVE
declare -A GROUP_TOTAL
for id_key in "${!USER_IDENTITIES[@]}"; do
    _u="${id_key%%|*}"
    _gkey="${_u}|${USER_IDENT_GROUP_OF[$id_key]:-}"
    GROUP_TOTAL["$_gkey"]=$(( ${GROUP_TOTAL[$_gkey]:-0} + 1 ))
    if [ "${USER_IDENTITIES[$id_key]}" = "1" ]; then
        GROUP_ACTIVE["$_gkey"]=$(( ${GROUP_ACTIVE[$_gkey]:-0} + 1 ))
    fi
done

declare -A USER_V4_DEVICES
declare -A USER_V6_DEVICES
for id_key in "${!USER_IDENTITIES[@]}"; do
    _u="${id_key%%|*}"
    _grp="${USER_IDENT_GROUP_OF[$id_key]:-}"
    _gkey="${_u}|${_grp}"
    _active="${GROUP_ACTIVE[$_gkey]:-0}"
    # Nilai grup = jumlah peer yang benar-benar aktif. Grup yang seluruh
    # socket-nya idle (sisa handover) tidak menambah device; kalau semua grup
    # idle, user tetap dihitung satu perangkat di akhir loop.
    _group_val="$_active"
    if [[ "$_grp" == v4:* ]]; then
        USER_V4_DEVICES["$_u|$_grp"]="$_group_val"
    else
        USER_V6_DEVICES["$_u|$_grp"]="$_group_val"
    fi
done

for _u in $(printf '%s\n' "${!USER_IDENTITIES[@]}" | cut -d'|' -f1 | LC_ALL=C sort -u); do
    v4=0
    for _k in "${!USER_V4_DEVICES[@]}"; do
        [[ "${_k%%|*}" == "$_u" ]] || continue
        v4=$(( v4 + ${USER_V4_DEVICES[$_k]} ))
    done
    v6=0
    for _k in "${!USER_V6_DEVICES[@]}"; do
        [[ "${_k%%|*}" == "$_u" ]] || continue
        v6=$(( v6 + ${USER_V6_DEVICES[$_k]} ))
    done
    # Satu perangkat dual-stack tampil sebagai IPv4 dan IPv6: pakai nilai
    # terbesar, bukan penjumlahan.
    [ "$v4" -ge "$v6" ] && effective="$v4" || effective="$v6"
    # User dengan sesi yang semuanya sudah idle tetap satu perangkat, bukan nol.
    [ "$effective" -gt 0 ] || effective=1
    USER_MATURE_COUNT["$_u"]="$effective"

    _disp=""
    for id_key in "${!USER_IDENTITIES[@]}"; do
        [[ "${id_key%%|*}" == "$_u" ]] || continue
        _d="${USER_IDENT_DISPLAY[$id_key]:-$_u}"
        [ -n "$_disp" ] && _disp="$_disp, $_d" || _disp="$_d"
    done
    USER_MATURE_IPS["$_u"]="$_disp"
done

# --- Phase 4: Clear stale warnings for users back within limit ---
for wf in "$RUN_LOCK_DIR"/*.warn; do
    [ -e "$wf" ] || continue
    w_user=$(basename "$wf" .warn)
    w_count="${USER_MATURE_COUNT[$w_user]:-0}"
    w_limit=$(get_limit "$w_user")
    if [ "$w_count" -le "$w_limit" ]; then
        rm -f "$wf"
    fi
done

# --- Phase 5: Enforce Limits (2-Strike: Warn on 1st check, Lock on 2nd check) ---
duration=$(get_duration)

for user in "${!USER_MATURE_COUNT[@]}"; do
    [ -n "${JUST_UNLOCKED[$user]:-}" ] && continue
    count="${USER_MATURE_COUNT[$user]}"
    limit=$(get_limit "$user")

    if [ "$count" -gt "$limit" ]; then
        lock_file="/tmp/lock-$user"
        unlock_file="$RUN_LOCK_DIR/$user.unlock"
        warn_file="$RUN_LOCK_DIR/$user.warn"

        # Cleanup stale lock marker if admin unlocked outside tendang
        if [ -f "$lock_file" ] && ! passwd -S "$user" 2>/dev/null | awk '{print $2}' | grep -q "L"; then
            rm -f "$lock_file" "$unlock_file"
        fi

        # Only record a violation when this run actually locks the user.
        # Otherwise each cron pass produces duplicate history for the same lock.
        if passwd -S "$user" 2>/dev/null | awk '{print $2}' | grep -q "L"; then
            # Ensure lingering active sessions of already-locked user are terminated
            rm -f "$warn_file"
            pids_to_kill="${USER_ALL_PIDS[$user]:-}"
            if [ -n "$pids_to_kill" ]; then
                kill -9 $pids_to_kill >/dev/null 2>&1 || true
            fi
            continue
        fi

        date_log=$(format_ts "$now_epoch")
        ips_str="${USER_MATURE_IPS[$user]:-unknown}"
        id_set=$(get_user_identity_set "$user")

        warn_ts=""
        warn_ids=""
        if [ -r "$warn_file" ]; then
            read -r warn_ts warn_ids < <(awk 'NF{print $1, $2; exit}' "$warn_file" 2>/dev/null)
        fi

        if [[ "$warn_ts" =~ ^[0-9]+$ ]] && [ "$now_epoch" -gt "$warn_ts" ] && [ "$((now_epoch - warn_ts))" -le "$WARN_TTL_SEC" ]; then
            # Strike 2 hanya sah kalau identitas yang sama masih ada. Kalau himpunan
            # IP berubah total, ini koneksi baru, bukan pelanggaran yang bertahan.
            shared_ids=$(identity_intersection "${warn_ids:-}" "$id_set")
            if [ -z "$shared_ids" ]; then
                rm -f "$warn_file"
                echo "$now_epoch $id_set" > "$warn_file"
                echo "$date_log - $user - $count IPs (Limit: $limit) - WARN ($ips_str) [identitas berubah, strike direset]" >> "$LOG_FILE"
                continue
            fi
            # Registered SlowDNS packages must never fall through to SSH-only locking.
            if declare -F slowdns_is_package >/dev/null 2>&1 && slowdns_is_package "$user"; then
                if slowdns_lock_package "$user" "$((now_epoch + duration * 60))" multi_ip; then
                    rm -f "$warn_file"
                    echo "$date_log - $user - SlowDNS PACKAGE LOCKED (SSH/VMess/VLESS)" >> "$LOG_FILE"
                else
                    echo "$date_log - $user - SlowDNS PACKAGE LOCK DEFERRED" >> "$LOG_FILE"
                fi
                continue
            fi
            # Strike 2: Persistent multi-login -> LOCK & KILL
            rm -f "$warn_file"
            echo "$date_log - $user - $count IPs (Limit: $limit) - LOCKED ($ips_str)" >> "$LOG_FILE"
            touch "$lock_file"
            echo $(( now_epoch + duration * 60 )) > "$unlock_file"
            usermod -L "$user" >/dev/null 2>&1 || true

            # Kill all active SSH/Dropbear PIDs belonging to this user
            pids_to_kill="${USER_ALL_PIDS[$user]:-}"
            if [ -n "$pids_to_kill" ]; then
                kill -9 $pids_to_kill >/dev/null 2>&1 || true
            fi

            if declare -F send_account_status_notif >/dev/null 2>&1; then
                send_account_status_notif "ssh" "$user" "locked" "multi_ip" "{\"ip_count\":${count},\"ip_limit\":${limit},\"duration_min\":${duration},\"ips\":\"${ips_str}\"}"
            fi

            # Schedule Unlock (skipped in deterministic NOW_EPOCH test mode)
            if [ -z "$NOW_EPOCH" ]; then
                (
                    sleep $((duration * 60))
                    if rm "$unlock_file" 2>/dev/null; then
                        usermod -U "$user" >/dev/null 2>&1 || true
                        rm -f "$lock_file" "$warn_file"
                        echo "$(date '+%Y-%m-%d %H:%M:%S') - $user - UNLOCKED (autolock expired)" >> "$LOG_FILE" 2>/dev/null || true
                        if declare -F send_account_status_notif >/dev/null 2>&1; then
                            send_account_status_notif "ssh" "$user" "unlocked" "autolock_expired" "{}"
                        fi
                    fi
                ) >/dev/null 2>&1 &
            fi
        else
            # Strike 1: Record warning only, let user stay connected until next 5m check
            echo "$now_epoch $id_set" > "$warn_file"
            echo "$date_log - $user - $count IPs (Limit: $limit) - WARN ($ips_str)" >> "$LOG_FILE"
        fi
    fi
done
