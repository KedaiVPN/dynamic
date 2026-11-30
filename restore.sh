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
# PROVIDED
creditt=$(cat /root/provided)
# BANNER COLOUR
banner_colour=$(cat /etc/banner)
# TEXT ON BOX COLOUR
box=$(cat /etc/box)
# LINE COLOUR
line=$(cat /etc/line)
# TEXT COLOUR ON TOP
text=$(cat /etc/text)
# TEXT COLOUR BELOW
below=$(cat /etc/below)
# BACKGROUND TEXT COLOUR
back_text=$(cat /etc/back)
# NUMBER COLOUR
number=$(cat /etc/number)

red='\e[1;31m'
green='\e[0;32m'
purple='\e[0;35m'
orange='\e[0;33m'
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
NC='\e[0m'
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║            ${BIWhite}${UWhite}> RESTORE SSH & XRAY ACCOUNT <${NC}                ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Restore Via Google Drive                          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Restore Via Telegram                              ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
read -rp " Pilih Opsi Restore (1/2) : " -e opsi_restore
echo ""

if [[ "$opsi_restore" == "1" ]]; then
    read -rp " Link File: " -e url
    wget -O backup.zip "$url"
elif [[ "$opsi_restore" == "2" ]]; then
    read -rp " Masukkan Id File Telegram: " -e file_id
    BOT_TOKEN=""
    if [ -f "/etc/nevermore-api/bot.conf" ]; then
        BOT_TOKEN=$(grep -w "BOT_TOKEN" /etc/nevermore-api/bot.conf | cut -d'=' -f2)
    elif [ -f "/root/botapi.conf" ]; then
        BOT_TOKEN=$(grep -w "toket" /root/botapi.conf | cut -d'=' -f2)
    elif [ -f "/etc/geovpn/telegram.conf" ]; then
        BOT_TOKEN=$(grep -w "TOKEN" /etc/geovpn/telegram.conf | cut -d'=' -f2)
    fi

    if [ -z "$BOT_TOKEN" ]; then
        echo -e "[ ${red}ERROR${NC} ] Bot Token tidak ditemukan, tidak dapat mengunduh dari Telegram."
        exit 1
    fi

    FILE_INFO=$(curl -s -X GET "https://api.telegram.org/bot$BOT_TOKEN/getFile?file_id=$file_id")
    FILE_PATH=$(echo "$FILE_INFO" | grep -oP '"file_path":"\K[^"]+' | head -n 1)

    if [ -z "$FILE_PATH" ]; then
        echo -e "[ ${red}ERROR${NC} ] Gagal mendapatkan file_path dari Telegram. Pastikan Id File benar."
        exit 1
    fi

    DOWNLOAD_URL="https://api.telegram.org/file/bot$BOT_TOKEN/$FILE_PATH"
    echo -e "[ ${green}INFO${NC} ] Mengunduh file backup dari Telegram..."
    wget -qO backup.zip "$DOWNLOAD_URL"

    if [ ! -s backup.zip ]; then
        echo -e "[ ${red}ERROR${NC} ] File backup kosong atau gagal diunduh."
        exit 1
    fi
else
    echo -e "[ ${red}ERROR${NC} ] Pilihan tidak valid."
    exit 1
fi

#read -rp " Password File: " -e InputPass
#unzip -P $InputPass /root/backup.zip &> /dev/null
unzip backup.zip
rm -f backup.zip
sleep 1
echo -e "[ ${green}INFO${NC} ] Start Restore . . . "
#cp -r /root/backup/.acme.sh /root/ &> /dev/null
#cp -r /root/backup/premium-script /var/lib/ &> /dev/null
#cp -r /root/backup/xray /usr/local/etc/ &> /dev/null
cp -r /root/backup/public_html /home/vps/ &> /dev/null
cp -r /root/backup/xray/ /etc/ >/dev/null
cp -r /root/backup/crontab /etc/ &> /dev/null
cp -r /root/backup/cron.d /etc/ &> /dev/null
cp -r /root/backup/shadow /etc/ &> /dev/null
cp -r /root/backup/gshadow /etc/ &> /dev/null
cp -r /root/backup/passwd /etc/ &> /dev/null
cp -r /root/backup/group /etc/ &> /dev/null
cp /root/backup/expired-users.db /etc/ >/dev/null 2>&1
cp /root/backup/expired-users-trash.db /etc/ >/dev/null 2>&1

# Restore SlowDNS keypair if present in backup
if [ -f "/root/backup/slowdns/server.key" ] && [ -f "/root/backup/slowdns/server.pub" ]; then
    mkdir -p /root/slowdns
    chmod 700 /root/slowdns
    cp -f /root/backup/slowdns/server.key /root/slowdns/server.key
    cp -f /root/backup/slowdns/server.pub /root/slowdns/server.pub
    chmod 600 /root/slowdns/server.key
    chmod 644 /root/slowdns/server.pub

    # Jika service SlowDNS sudah aktif di VPS ini, sinkronisasi dan restart dengan key baru
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet slowdns.service 2>/dev/null; then
        if [ -f /usr/bin/slowdns ]; then
            /usr/bin/slowdns sync >/dev/null 2>&1 || systemctl restart slowdns.service >/dev/null 2>&1 || true
        else
            systemctl restart slowdns.service >/dev/null 2>&1 || true
        fi
    fi
fi

# Restore Custom Path config and synchronize Nginx include safely
if [ -f "/etc/xray/custom-paths.conf" ] || [ -f "/etc/xray/custom-path-aliases.conf" ] || [ -f "/root/backup/nginx-conf/xray-custom-paths.inc" ]; then
    mkdir -p /etc/nginx/conf.d
    if [ -f "/root/backup/nginx-conf/xray-custom-paths.inc" ]; then
        cp -f /root/backup/nginx-conf/xray-custom-paths.inc /etc/nginx/conf.d/xray-custom-paths.inc
        chmod 644 /etc/nginx/conf.d/xray-custom-paths.inc
    fi

    if [ -x "/usr/bin/custom-path" ]; then
        /usr/bin/custom-path --sync >/dev/null 2>&1 || true
    fi

    if command -v nginx >/dev/null 2>&1; then
        if ! nginx -t >/dev/null 2>&1; then
            : > /etc/nginx/conf.d/xray-custom-paths.inc
        fi
    fi
fi
rm -rf /root/backup
rm -f backup.zip
echo ""
echo -e "[ ${green}INFO${NC} ] VPS Data Restore Complete !"
echo ""
echo -e "[ ${green}INFO${NC} ] Back to menu . . . "
systemctl restart nginx
systemctl restart xray.service
systemctl restart haproxy
service cron restart
sleep 5
system
clear && printf '\033[3J'
