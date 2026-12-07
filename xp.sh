#!/bin/bash

# // License Checking
if [ -f /usr/local/bin/cek-lisensi ]; then
    /usr/local/bin/cek-lisensi --check-only || exit 1
fi

# =========================================
# Quick Setup | Script Setup Manager
# Edition : Stable Edition V1.0
# Auther  : Kedai SSH
# (C) Copyright 2022
# =========================================

# // Export Color & Information
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export PURPLE='\033[0;35m'
export CYAN='\033[0;36m'
export LIGHT='\033[0;37m'
export NC='\033[0m'

# // Databases
EXP_DB="${EXP_DB:-/etc/expired-users.db}"
TRASH_DB="${TRASH_DB:-/etc/expired-users-trash.db}"
XRAY_DIR="${XRAY_DIR:-/etc/xray}"
XRAY_CONFIG="${XRAY_CONFIG:-$XRAY_DIR/config.json}"
XRAY_LIMIT_DIR="${XRAY_LIMIT_DIR:-$XRAY_DIR/limit}"
SSH_LIMIT_FILE="${SSH_LIMIT_FILE:-/etc/ssh/limit-user.conf}"

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi
export XRAY_CONFIG

if [ ! -f "$EXP_DB" ]; then
    echo "Database expired users not found!"
    exit 1
fi

if [ ! -f "$TRASH_DB" ]; then
    touch "$TRASH_DB"
fi

now_timestamp=$(date +%s)

# ==========================================
# 1. PROCESS ACTIVE EXPIRATIONS (Move to Trash)
# ==========================================
tmp_file=$(mktemp)
cp "$EXP_DB" "$tmp_file"
while read -r line; do
    if [[ -z "$line" ]]; then continue; fi

    user=$(echo "$line" | awk '{print $1}')
    type=$(echo "$line" | awk '{print $2}')
    # If the date contains spaces (e.g. May 02, 2026), awk {print $3} only gets "May"
    # So we need to capture the rest of the line starting from field 3
    exp_timestamp=$(echo "$line" | awk '{for (i=3; i<=NF; i++) printf "%s ", $i; print ""}' | sed 's/ *$//' | tr -d '\r\n')

    # Fix: Sometimes database contains date strings instead of timestamps
    if ! [[ "$exp_timestamp" =~ ^[0-9]+$ ]]; then
        converted_ts=$(date -d "$exp_timestamp" +%s 2>/dev/null)
        if [ -n "$converted_ts" ] && [[ "$converted_ts" =~ ^[0-9]+$ ]]; then
            exp_timestamp="$converted_ts"
        fi
    fi

    # Ensure exp_timestamp is a valid integer before comparison
    if ! [[ "$exp_timestamp" =~ ^[0-9]+$ ]]; then continue; fi

    if [[ "$now_timestamp" -ge "$exp_timestamp" ]]; then
        echo -e "${RED}Moving expired account to trash: $user ($type)${NC}"

        # Extract credentials and save to trash before deletion
        # Format Trash: username type deleted_timestamp password/uuid

        case $type in
            ssh)
                # Get password from shadow (requires root) -> Actually we can't easily get cleartext password.
                # User asked to save "username, password, uuid".
                # For SSH, we can't recover the password if hashed in /etc/shadow unless we saved it somewhere else during creation.
                # However, usually we can't restore 'password' unless we reset it.
                # Assumption: The user creates account via script which sets password. But we don't store cleartext password in db.
                # WORKAROUND: We will save "locked" status. Or if we assume `usernew.sh` saved it? No.
                # Let's save a placeholder or maybe we just lock the user?
                # The prompt says: "username, password, and uuid move to new file".
                # Since we don't have the password, we will save "UNKNOWN" or just skip it.
                # BUT, wait. If we DELETE the user `userdel`, we lose the password hash.
                # If we restore, we need to ask for a NEW password or we can't restore the old one.
                # Let's stick to the prompt: "restore... will ask for limit ip... limit bandwidth... expiry". It implies recreating.
                # So we probably need to ask for a NEW password during restore for SSH.

                pass="merged-hashed" # Placeholder
                loginctl terminate-user "$user" >/dev/null 2>&1 || true
                for _pid in $(ps -u "$user" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
                sleep 0.2
                userdel_rc=0
                userdel --force "$user" >/dev/null 2>&1 || userdel_rc=$?
                if [ "$userdel_rc" -ne 0 ] && [ "$userdel_rc" -ne 6 ]; then
                    echo -e "${RED}Failed to remove SSH user $user (exit $userdel_rc); keeping DB entry${NC}"
                    continue
                fi
                if [ -f "$SSH_LIMIT_FILE" ]; then
                    sed -i "/^$user /d" "$SSH_LIMIT_FILE"
                fi
                rm -f "/tmp/lock-$user" "/run/ssh-autokill/$user.unlock" "/run/ssh-autokill/$user.warn" 2>/dev/null || true
                ;;
            vmess)
                # Extract UUID from config or limit/lock files before deleting
                uuid=$(grep -A 1 "#vms $user " "$XRAY_CONFIG" | grep "id" | cut -d '"' -f 4 | head -n 1 | tr -d '\n\r ')
                if [ -z "$uuid" ] && [ -d "$XRAY_LIMIT_DIR" ]; then
                    uuid=$(awk -v u="$user" '$1==u {print $2; exit}' "$XRAY_LIMIT_DIR/lock-vmess" "$XRAY_LIMIT_DIR/iplock-vmess" "$XRAY_LIMIT_DIR/vmess" 2>/dev/null | tr -d '\n\r ')
                fi
                if [ -z "$uuid" ]; then uuid="unknown"; fi

                sed -i "/^ *#vms $user /,/^ *},{/d" "$XRAY_CONFIG"
                sed -i "/^ *#vmsg $user /,/^ *},{/d" "$XRAY_CONFIG"
                sed -i "/^ *### $user /,/^ *},{/d" "$XRAY_CONFIG"
                rm -f "$XRAY_DIR/$user-tls.json" "$XRAY_DIR/$user-none.json"
                if [ -d "$XRAY_LIMIT_DIR" ]; then
                    sed -i "/^$user /d" "$XRAY_LIMIT_DIR/vmess" "$XRAY_LIMIT_DIR/lock-vmess" "$XRAY_LIMIT_DIR/ip-vmess" "$XRAY_LIMIT_DIR/iplock-vmess" "$XRAY_LIMIT_DIR/warn-vmess" "$XRAY_LIMIT_DIR/lastunlock-vmess" "$XRAY_LIMIT_DIR/usage-vmess" 2>/dev/null || true
                fi
                pass="$uuid"
                ;;
            vless)
                uuid=$(grep -A 1 "#vls $user " "$XRAY_CONFIG" | grep "id" | cut -d '"' -f 4 | head -n 1 | tr -d '\n\r ')
                if [ -z "$uuid" ] && [ -d "$XRAY_LIMIT_DIR" ]; then
                    uuid=$(awk -v u="$user" '$1==u {print $2; exit}' "$XRAY_LIMIT_DIR/lock-vless" "$XRAY_LIMIT_DIR/iplock-vless" "$XRAY_LIMIT_DIR/vless" 2>/dev/null | tr -d '\n\r ')
                fi
                if [ -z "$uuid" ]; then uuid="unknown"; fi

                sed -i "/^ *#vls $user /,/^ *},{/d" "$XRAY_CONFIG"
                sed -i "/^ *#vlsg $user /,/^ *},{/d" "$XRAY_CONFIG"
                if [ -d "$XRAY_LIMIT_DIR" ]; then
                    sed -i "/^$user /d" "$XRAY_LIMIT_DIR/vless" "$XRAY_LIMIT_DIR/lock-vless" "$XRAY_LIMIT_DIR/ip-vless" "$XRAY_LIMIT_DIR/iplock-vless" "$XRAY_LIMIT_DIR/warn-vless" "$XRAY_LIMIT_DIR/lastunlock-vless" "$XRAY_LIMIT_DIR/usage-vless" 2>/dev/null || true
                fi
                pass="$uuid"
                ;;
            trojan)
                uuid=$(grep -A 1 "#tr $user " "$XRAY_CONFIG" | grep "password" | cut -d '"' -f 4 | head -n 1 | tr -d '\n\r ')
                if [ -z "$uuid" ] && [ -d "$XRAY_LIMIT_DIR" ]; then
                    uuid=$(awk -v u="$user" '$1==u {print $2; exit}' "$XRAY_LIMIT_DIR/lock-trojan" "$XRAY_LIMIT_DIR/iplock-trojan" "$XRAY_LIMIT_DIR/trojan" 2>/dev/null | tr -d '\n\r ')
                fi
                if [ -z "$uuid" ]; then uuid="unknown"; fi

                sed -i "/^ *#tr $user /,/^ *},{/d" "$XRAY_CONFIG"
                sed -i "/^ *#trg $user /,/^ *},{/d" "$XRAY_CONFIG"
                if [ -d "$XRAY_LIMIT_DIR" ]; then
                    sed -i "/^$user /d" "$XRAY_LIMIT_DIR/trojan" "$XRAY_LIMIT_DIR/lock-trojan" "$XRAY_LIMIT_DIR/ip-trojan" "$XRAY_LIMIT_DIR/iplock-trojan" "$XRAY_LIMIT_DIR/warn-trojan" "$XRAY_LIMIT_DIR/lastunlock-trojan" "$XRAY_LIMIT_DIR/usage-trojan" 2>/dev/null || true
                fi
                pass="$uuid"
                ;;
            ssws)
                # Shadowsock format might be different
                uuid=$(grep -A 1 "#ssw $user " "$XRAY_CONFIG" | grep "password" | cut -d '"' -f 4 | head -n 1 | tr -d '\n\r ')
                if [ -z "$uuid" ]; then uuid="unknown"; fi

                sed -i "/^ *#ssw $user /,/^ *},{/d" "$XRAY_CONFIG"
                sed -i "/^ *#sswg $user /,/^ *},{/d" "$XRAY_CONFIG"
                pass="$uuid"
                ;;
        esac

        # Ensure pass only contains a single word and no spaces/newlines
        pass=$(echo "$pass" | tr -d '\n\r ')
        if [ -z "$pass" ]; then pass="unknown"; fi

        # Add to TRASH database (Check for duplicates first)
        # Format: username type deleted_timestamp credentials(uuid/pass)
        if ! grep -q "^$user $type" "$TRASH_DB"; then
            echo "$user $type $now_timestamp $pass" >> "$TRASH_DB"
        fi

        # Remove from ACTIVE database
        # Use sed -i for safer deletion of the specific line
        sed -i "/^$user $type /d" "$EXP_DB"

        # Sync Xray runtime via API if needed (fallback restart if HandlerService unavailable)
        if [[ "$type" != "ssh" ]]; then
            if declare -F xray_sync_user_remove >/dev/null 2>&1; then
                xray_sync_user_remove "$type" "$user"
            else
                systemctl restart xray
            fi
        fi
    fi
done < "$tmp_file"
rm -f "$tmp_file"

# ==========================================
# 1B. PROCESS ORPHAN / LOCKED EXPIRED XRAY ACCOUNTS
# ==========================================
# Accounts locked before expired-users.db existed (or missing from expired-users.db)
# only remain in /etc/xray/limit/{proto,lock-proto,iplock-proto} or config.json.
today_ymd=$(date -d "@$now_timestamp" +%Y-%m-%d)
orphan_restart=0
declare -A exp_db_xray_seen
while read -r db_user db_type _; do
    [[ -n "$db_user" && -n "$db_type" ]] || continue
    exp_db_xray_seen["${db_type}:${db_user}"]=1
done < "$EXP_DB"

for orphan_proto in vmess vless trojan; do
    case "$orphan_proto" in
        vmess) m_ws="#vms"; m_grpc="#vmsg"; m_alt="###" ;;
        vless) m_ws="#vls"; m_grpc="#vlsg"; m_alt="" ;;
        trojan) m_ws="#tr"; m_grpc="#trg"; m_alt="" ;;
    esac

    while IFS='|' read -r o_user o_exp o_uuid; do
        [[ -n "$o_user" ]] || continue
        [[ -n "${exp_db_xray_seen[${orphan_proto}:${o_user}]:-}" ]] && continue
        [[ "$o_exp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
        [[ "$o_exp" < "$today_ymd" ]] || continue

        echo -e "${RED}Moving orphan expired Xray account to trash: $o_user ($orphan_proto)${NC}"
        if [[ -z "$o_uuid" && -f "$XRAY_CONFIG" ]]; then
            o_uuid=$(grep -A 1 "${m_ws} ${o_user} " "$XRAY_CONFIG" 2>/dev/null | grep -E '"(id|password)"' | cut -d '"' -f 4 | head -n 1 | tr -d '\n\r ' || true)
        fi
        if [[ -z "$o_uuid" ]]; then o_uuid="unknown"; fi

        if [[ -f "$XRAY_CONFIG" ]]; then
            sed -i "/^ *${m_ws} ${o_user} /,/^ *},{/d" "$XRAY_CONFIG"
            sed -i "/^ *${m_grpc} ${o_user} /,/^ *},{/d" "$XRAY_CONFIG"
            if [[ -n "$m_alt" ]]; then
                sed -i "/^ *${m_alt} ${o_user} /,/^ *},{/d" "$XRAY_CONFIG"
            fi
        fi
        rm -f "$XRAY_DIR/$o_user-tls.json" "$XRAY_DIR/$o_user-none.json" "$XRAY_DIR/vmess-$o_user-tls.json" "$XRAY_DIR/vmess-$o_user-nontls.json"
        if [[ -d "$XRAY_LIMIT_DIR" ]]; then
            sed -i "/^${o_user} /d" \
                "$XRAY_LIMIT_DIR/$orphan_proto" \
                "$XRAY_LIMIT_DIR/lock-$orphan_proto" \
                "$XRAY_LIMIT_DIR/ip-$orphan_proto" \
                "$XRAY_LIMIT_DIR/iplock-$orphan_proto" \
                "$XRAY_LIMIT_DIR/warn-$orphan_proto" \
                "$XRAY_LIMIT_DIR/lastunlock-$orphan_proto" \
                "$XRAY_LIMIT_DIR/usage-$orphan_proto" 2>/dev/null || true
        fi
        if ! grep -q "^${o_user} ${orphan_proto} " "$TRASH_DB"; then
            echo "$o_user $orphan_proto $now_timestamp $o_uuid" >> "$TRASH_DB"
        fi
        if declare -F xray_api_remove_user >/dev/null 2>&1; then
            if ! xray_api_remove_user "$orphan_proto" "$o_user"; then
                orphan_restart=1
            fi
        else
            orphan_restart=1
        fi
    done < <(
        awk -v m1="$m_ws" -v m2="$m_grpc" \
            -v f_lim="$XRAY_LIMIT_DIR/$orphan_proto" \
            -v f_lock="$XRAY_LIMIT_DIR/lock-$orphan_proto" \
            -v f_ipl="$XRAY_LIMIT_DIR/iplock-$orphan_proto" \
            -v cfg="$XRAY_CONFIG" '
            function add_rec(u, e, id) {
                if (u == "" || e == "") return
                if (!(u in seen)) {
                    seen[u] = 1
                    exp_a[u] = e
                    id_a[u] = id
                    order[++n] = u
                } else if (id_a[u] == "" && id != "") {
                    id_a[u] = id
                }
            }
            BEGIN {
                files[1] = f_lock; files[2] = f_ipl; files[3] = f_lim
                for (k = 1; k <= 3; k++) {
                    fn = files[k]
                    if (fn == "") continue
                    while ((getline line < fn) > 0) {
                        split(line, a, /[ \t]+/)
                        add_rec(a[1], a[3], a[2])
                    }
                    close(fn)
                }
                if (cfg != "") {
                    while ((getline line < cfg) > 0) {
                        split(line, a, /[ \t]+/)
                        if ((a[1] == m1 || a[1] == m2) && a[2] != "" && a[3] != "") {
                            add_rec(a[2], a[3], "")
                        }
                    }
                    close(cfg)
                }
                for (i = 1; i <= n; i++) {
                    u = order[i]
                    printf "%s|%s|%s\n", u, exp_a[u], id_a[u]
                }
            }
        '
    )
done

if [[ "$orphan_restart" -eq 1 ]]; then
    systemctl restart xray >/dev/null 2>&1 || true
fi

# ==========================================
# 2. PROCESS TRASH CLEANUP (> 3 Days)
# ==========================================
# 3 days in seconds = 3 * 24 * 3600 = 259200
TRASH_LIMIT=259200

if [ -f "$TRASH_DB" ]; then
    tmp_file=$(mktemp)
    cp "$TRASH_DB" "$tmp_file"
    while read -r line; do
        if [[ -z "$line" ]]; then continue; fi

        user=$(echo "$line" | awk '{print $1}')
        type=$(echo "$line" | awk '{print $2}')
        # Extract only the 3rd column which is the deletion timestamp
        del_timestamp=$(echo "$line" | awk '{print $3}')

        # Convert to timestamp if it is a date string
        if ! [[ "$del_timestamp" =~ ^[0-9]+$ ]]; then
            converted_ts=$(date -d "$del_timestamp" +%s 2>/dev/null)
            if [ -n "$converted_ts" ] && [[ "$converted_ts" =~ ^[0-9]+$ ]]; then
                del_timestamp="$converted_ts"
            fi
        fi

        if [[ ! "$del_timestamp" =~ ^[0-9]+$ ]]; then continue; fi

        diff=$((now_timestamp - del_timestamp))

        if [[ "$diff" -ge "$TRASH_LIMIT" ]]; then
            echo -e "${RED}Permanently deleting from trash: $user ($type)${NC}"
            # Data is already removed from system, just remove from trash db
            grep -v "^$user $type $del_timestamp" "$TRASH_DB" > "${TRASH_DB}.tmp" || true
            mv "${TRASH_DB}.tmp" "$TRASH_DB"
        fi
    done < "$tmp_file"
    rm -f "$tmp_file"
fi
