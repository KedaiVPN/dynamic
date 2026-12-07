#!/bin/bash
# =========================================
# Quick Setup | Script Komplit Untuk VPS
# Edition : Stable Edition V1.0
# Auther  : Adit Ardiansyah
# (C) Copyright 2021-2026 By KedaiVPN
# =========================================
clear && printf '\033[3J'
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export PURPLE='\033[0;35m'
export CYAN='\033[0;36m'
export LIGHT='\033[0;37m'
export NC='\033[0m'
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
export EROR="[${RED} EROR ${NC}]"

# Root Checking
if [ "${EUID}" -ne 0 ]; then
    echo -e "${EROR} Please Run This Script As Root User !"
    exit 1
fi

echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                ${BIWhite}${UWhite}> DELETE SLOWDNS ACCOUNT <${NC}                ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
SLOWDNS_ACCOUNT_LOCK_CLI="${SLOWDNS_ACCOUNT_LOCK_CLI:-/usr/lib/slowdns-account-lock.py}"
if [[ ! -r "$SLOWDNS_ACCOUNT_LOCK_CLI" ]]; then
    SLOWDNS_ACCOUNT_LOCK_CLI="$(dirname "${BASH_SOURCE[0]}")/slowdns-account-lock.py"
fi

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

read -p " Username SlowDNS to Delete : " Pengguna

if [[ -z "$Pengguna" ]]; then
    echo -e " ${EROR} Username tidak boleh kosong!"
    read -n 1 -s -r -p " Press any key to back on menu"
    menu
    exit 1
fi

if [[ ! "$Pengguna" =~ ^[a-zA-Z0-9_]{1,32}$ ]]; then
    echo -e "${EROR} Invalid username."
    exit 1
fi
# Serialize mutation and registration with the package/Xray collector lock.
if ! { exec 9>"${XRAY_IPLOCK_RUN_LOCK:-/run/xray-iplock.lock}"; } || ! flock -n 9; then
    echo "SlowDNS account lifecycle is busy" >&2
    exit 1
fi
export SLOWDNS_XRAY_LOCK_FD=9

found=0

# Delete SSH User if exists
if getent passwd "$Pengguna" > /dev/null 2>&1; then
    loginctl terminate-user "$Pengguna" >/dev/null 2>&1 || true
    for _pid in $(ps -u "$Pengguna" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
    sleep 0.3
    userdel -f "$Pengguna" > /dev/null 2>&1
    if ! getent passwd "$Pengguna" > /dev/null 2>&1; then
        sed -i "/^$Pengguna ssh /d" /etc/expired-users.db 2>/dev/null
        sed -i "/^$Pengguna /d" /etc/ssh/limit-user.conf 2>/dev/null
        rm -f "/tmp/lock-$Pengguna" "/run/ssh-autokill/$Pengguna.unlock" "/run/ssh-autokill/$Pengguna.warn" 2>/dev/null || true
        found=1
    else
        echo -e "${EROR} Gagal menghapus SSH user '$Pengguna' (masih ada di /etc/passwd)."
        exit 1
    fi
fi

# Delete Xray VMess & VLess User if exists
if [ -f /etc/xray/config.json ]; then
    if grep -q "$Pengguna" /etc/xray/config.json 2>/dev/null; then
        sed -i "/^ *#vms $Pengguna /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *#vmsg $Pengguna /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *#vls $Pengguna /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^ *#vlsg $Pengguna /,/^ *},{/d" /etc/xray/config.json
        sed -i "/^$Pengguna vmess /d" /etc/expired-users.db 2>/dev/null
        sed -i "/^$Pengguna vless /d" /etc/expired-users.db 2>/dev/null
        sed -i "/^$Pengguna /d" /etc/xray/limit/vmess /etc/xray/limit/lock-vmess /etc/xray/limit/ip-vmess /etc/xray/limit/iplock-vmess /etc/xray/limit/warn-vmess /etc/xray/limit/lastunlock-vmess /etc/xray/limit/usage-vmess 2>/dev/null
        sed -i "/^$Pengguna /d" /etc/xray/limit/vless /etc/xray/limit/lock-vless /etc/xray/limit/ip-vless /etc/xray/limit/iplock-vless /etc/xray/limit/warn-vless /etc/xray/limit/lastunlock-vless /etc/xray/limit/usage-vless 2>/dev/null
        if declare -F xray_sync_slowdns_remove >/dev/null 2>&1; then
            xray_sync_slowdns_remove "$Pengguna"
        else
            systemctl restart xray >/dev/null 2>&1 || true
        fi
        found=1
    fi
fi

if [[ $found -eq 1 ]]; then
    if getent passwd "$Pengguna" >/dev/null 2>&1; then
        echo -e "${EROR} System user still exists."
        exit 1
    fi
    sed -i "/^$Pengguna \(ssh\|vmess\|vless\) /d" /etc/expired-users.db || exit 1
    for proto in vmess vless; do
        for prefix in '' lock- ip- iplock- warn- lastunlock- usage-; do
            file="/etc/xray/limit/${prefix}${proto}"
            [[ ! -f "$file" ]] || sed -i "/^$Pengguna /d" "$file" || exit 1
        done
    done
    if [[ -f /etc/xray/config.json ]] && grep -Eq "^ *#(vms|vmsg|vls|vlsg) $Pengguna " /etc/xray/config.json; then
        echo -e "${EROR} Xray identity still exists."
        exit 1
    fi
    if ! python3 "$SLOWDNS_ACCOUNT_LOCK_CLI" forget "$Pengguna" >/dev/null; then
        echo -e "${EROR} Failed to forget deleted SlowDNS package."
        exit 1
    fi
    echo -e " ${BIGreen}User SlowDNS '$Pengguna' (SSH & V2Ray) successfully removed.${NC}"
else
    echo -e " ${BIRed}Failure: User '$Pengguna' not found.${NC}"
fi

exec 9>&-
unset SLOWDNS_XRAY_LOCK_FD
read -n 1 -s -r -p " Press any key to back on menu"
menu
