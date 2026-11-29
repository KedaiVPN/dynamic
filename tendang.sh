#!/bin/bash

# // License Checking
if [ -f /usr/local/bin/cek-lisensi ]; then
    /usr/local/bin/cek-lisensi --check-only || exit 1
fi

# Autokill User SSH Multi-Login (Inbound Socket + Process Owner + Session Grace + Auto-Unlock)
# Only counts authenticated inbound SSH/Dropbear connections (ignores outbound tunnel sockets),
# deduplicates real client IPs, and applies a session-age grace window so single-login reconnects
# are not falsely locked while genuine multi-login sessions are locked for the configured duration.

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
COOLDOWN_SEC="${COOLDOWN_SEC:-300}"
MIN_SESSION_AGE_SEC="${MIN_SESSION_AGE_SEC:-75}"
LIMIT_FILE="${LIMIT_FILE:-/etc/ssh/limit-user.conf}"
DURATION_FILE="${DURATION_FILE:-/etc/ssh/autokill-duration.conf}"
LOG_FILE="${LOG_FILE:-/root/log-limit.txt}"
WS_LOG_FILE="${WS_LOG_FILE:-/var/log/ws-stunnel.log}"
RUN_LOCK_DIR="${RUN_LOCK_DIR:-/run/ssh-autokill}"
DROPBEAR_JOURNAL_LINES="${DROPBEAR_JOURNAL_LINES:-5000}"

mkdir -p "$RUN_LOCK_DIR" 2>/dev/null || true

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

# --- Phase 0: Unlock any accounts whose lock duration has expired ---
now_epoch=$(date +%s)
if [ -d "$RUN_LOCK_DIR" ]; then
    for unlock_file in "$RUN_LOCK_DIR"/*.unlock; do
        [ -e "$unlock_file" ] || continue
        locked_user=$(basename "$unlock_file" .unlock)
        unlock_at=$(awk 'NF{print $1; exit}' "$unlock_file" 2>/dev/null)
        if [[ "$unlock_at" =~ ^[0-9]+$ ]] && [ "$now_epoch" -ge "$unlock_at" ]; then
            usermod -U "$locked_user" >/dev/null 2>&1 || true
            echo "$now_epoch" > "$RUN_LOCK_DIR/$locked_user.lastunlock"
            rm -f "$unlock_file" "/tmp/lock-$locked_user"
            if [ -f "$LOG_FILE" ]; then
                sed -i "/ - $locked_user - /d" "$LOG_FILE" 2>/dev/null || true
            fi
        fi
    done
fi

# --- Phase 1: Build WS-Tunnel Real IP Map (handles CONNECT & DISCONNECT) ---
declare -A PORT_TO_REAL_IP
if [ -f "$WS_LOG_FILE" ]; then
    while IFS="|" read -r ts action port ip; do
        [ -n "$port" ] || continue
        if [ "$action" == "CONNECT" ] && [ -n "$ip" ]; then
            PORT_TO_REAL_IP["$port"]=$(normalize_ip "$ip")
        elif [ "$action" == "DISCONNECT" ]; then
            unset 'PORT_TO_REAL_IP[$port]'
        fi
    done < "$WS_LOG_FILE"
fi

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

# Lazy Dropbear journal loader (only invoked if an inbound Dropbear socket exists)
DROPBEAR_LOADED=0
declare -A DROPBEAR_KEY_TO_USER
load_dropbear_logs() {
    [ "$DROPBEAR_LOADED" -eq 1 ] && return
    DROPBEAR_LOADED=1
    local raw_db=""
    if command -v journalctl >/dev/null 2>&1; then
        raw_db=$(journalctl -u dropbear -n "$DROPBEAR_JOURNAL_LINES" --no-pager 2>/dev/null || true)
    elif [ -f /var/log/auth.log ]; then
        raw_db=$(grep 'dropbear' /var/log/auth.log 2>/dev/null | tail -n "$DROPBEAR_JOURNAL_LINES" || true)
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
declare -A USER_MATURE_KEYS
declare -A USER_MATURE_COUNT
declare -A USER_ALL_PIDS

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
        mapped_ip="${PORT_TO_REAL_IP[$remote_port]:-}"
        if [ -n "$mapped_ip" ]; then
            real_ip="$mapped_ip"
        fi
    fi

    # Ignore brand-new sessions inside reconnect grace period
    [[ "$session_age" =~ ^[0-9]+$ ]] || session_age=0
    if [ "$session_age" -lt "$MIN_SESSION_AGE_SEC" ]; then
        continue
    fi

    if is_loopback_ip "$real_ip"; then
        device_key="${user}|loop|${sock_key}"
    else
        device_key="${user}|ip|${real_ip}"
    fi

    if [ -z "${USER_MATURE_KEYS[$device_key]:-}" ]; then
        USER_MATURE_KEYS["$device_key"]=1
        USER_MATURE_COUNT["$user"]=$(( ${USER_MATURE_COUNT[$user]:-0} + 1 ))
    fi
done < <(ss -H -tnp 2>/dev/null)

# --- Phase 4: Enforce Limits ---
duration=$(get_duration)

for user in "${!USER_MATURE_COUNT[@]}"; do
    count="${USER_MATURE_COUNT[$user]}"
    limit=$(get_limit "$user")

    if [ "$count" -gt "$limit" ]; then
        lock_file="/tmp/lock-$user"
        unlock_file="$RUN_LOCK_DIR/$user.unlock"

        # Post-unlock cooldown (default 5 minutes): prevent immediate re-lock after auto/manual unlock
        lastunlock_file="$RUN_LOCK_DIR/$user.lastunlock"
        if [ -f "$lastunlock_file" ]; then
            last_unlock_at=$(awk 'NF{print $1; exit}' "$lastunlock_file" 2>/dev/null)
            if [[ "$last_unlock_at" =~ ^[0-9]+$ ]] && [ "$(( $(date +%s) - last_unlock_at ))" -lt "$COOLDOWN_SEC" ]; then
                continue
            fi
        fi

        # Cleanup stale lock marker if admin unlocked outside tendang
        if [ -f "$lock_file" ] && ! passwd -S "$user" 2>/dev/null | awk '{print $2}' | grep -q "L"; then
            rm -f "$lock_file" "$unlock_file"
        fi

        # Only record a violation when this run actually locks the user.
        # Otherwise each cron pass produces duplicate history for the same lock.
        if passwd -S "$user" 2>/dev/null | awk '{print $2}' | grep -q "L"; then
            # Ensure lingering active sessions of already-locked user are terminated
            pids_to_kill="${USER_ALL_PIDS[$user]:-}"
            if [ -n "$pids_to_kill" ]; then
                kill -9 $pids_to_kill >/dev/null 2>&1 || true
            fi
        else
            date_log=$(date +"%Y-%m-%d %X")
            echo "$date_log - $user - $count IPs (Limit: $limit) - LOCKED" >> "$LOG_FILE"
            touch "$lock_file"
            echo $(( $(date +%s) + duration * 60 )) > "$unlock_file"
            usermod -L "$user" >/dev/null 2>&1 || true

            # Kill all active SSH/Dropbear PIDs belonging to this user
            pids_to_kill="${USER_ALL_PIDS[$user]:-}"
            if [ -n "$pids_to_kill" ]; then
                kill -9 $pids_to_kill >/dev/null 2>&1 || true
            fi

            # Schedule Unlock
            (sleep $((duration * 60)) && usermod -U "$user" >/dev/null 2>&1 && mkdir -p "$RUN_LOCK_DIR" && date +%s > "$RUN_LOCK_DIR/$user.lastunlock" && rm -f "$lock_file" "$unlock_file" && sed -i "/ - $user - /d" "$LOG_FILE" 2>/dev/null || true) >/dev/null 2>&1 &
        fi
    fi
done
