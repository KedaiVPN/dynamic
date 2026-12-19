#!/bin/bash

# // License Checking
if [ -f /usr/local/bin/cek-lisensi ]; then
    /usr/local/bin/cek-lisensi --check-only || exit 1
fi

# Script untuk mengecek daftar user expired (di Trash) dan melakukan Restore
# Created by Jules

# Warna
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
NC='\033[0m'

TRASH_DB="/etc/expired-users-trash.db"
EXP_DB="/etc/expired-users.db"

clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║            ${BIWhite}${UWhite}> EXPIRED USER TRASH & RESTORE <${NC}             ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"

if [ ! -f "$TRASH_DB" ] || [ ! -s "$TRASH_DB" ]; then
    echo -e "${BIRed} ║  ${BIYellow}Tidak ada user yang expired (Trash kosong).             ${BIRed}║${NC}"
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
    read -n 1 -s -r -p " Tekan tombol apapun untuk kembali..."
    menu
    exit 0
fi

# Header Tabel
printf "${BIRed} ║  ${BIYellow}%-16s %-10s %-26s  ${BIRed}║${NC}\n" "USERNAME" "TIPE" "DIHAPUS PADA (WIB)"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"

# Baca database
i=1
while read -r line; do
    if [[ -z "$line" ]]; then continue; fi

    user=$(echo "$line" | awk '{print $1}')
    type=$(echo "$line" | awk '{print $2}')
    del_timestamp=$(echo "$line" | awk '{print $3}')

    # Validasi apakah del_timestamp adalah angka (Unix timestamp)
    if ! [[ "$del_timestamp" =~ ^[0-9]+$ ]]; then
        continue # Skip baris yang corrupt/rusak
    fi

    readable_date=$(date -d @"$del_timestamp" "+%d-%m-%Y %H:%M:%S" 2>/dev/null)
    if [ $? -ne 0 ]; then
        continue # Skip jika konversi tanggal masih gagal
    fi

    printf "${BIRed} ║  ${BIWhite}%-16s ${BICyan}%-10s ${BIYellow}%-26s  ${BIRed}║${NC}\n" "$user" "$type" "$readable_date"
    ((i++))
done < "$TRASH_DB"

echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e ""
echo -e " Ketik ${BIGreen}username${NC} yang ingin di-restore dari daftar di atas."
echo -e " Atau ketik ${BIRed}x${NC} untuk keluar."
echo -e ""
read -p " Username : " restore_user

if [[ -z "$restore_user" || "$restore_user" == "x" || "$restore_user" == "X" ]]; then
    menu
    exit 0
fi

# Cari user di trash
data_line=$(grep "^$restore_user " "$TRASH_DB")

if [[ -z "$data_line" ]]; then
    echo -e "${RED}Username tidak ditemukan di Trash!${NC}"
    sleep 2
    cek-expired
    exit 1
fi

user=$(echo "$data_line" | awk '{print $1}')
type=$(echo "$data_line" | awk '{print $2}')
timestamp=$(echo "$data_line" | awk '{print $3}')
cred=$(echo "$data_line" | awk '{print $4}') # UUID atau Pass Placeholder

echo -e "\n${GREEN}Memproses Restore untuk user: $user ($type)${NC}"

# Input Data Baru
read -p "Masukkan Masa Aktif Baru (Hari): " masaaktif

if [[ "$type" == "ssh" ]]; then
    read -p "Masukkan Password Baru: " password
    read -p "Masukkan Limit IP (1-10): " limit_ip

    # Logic Re-create SSH
    useradd -e `date -d "$masaaktif days" +"%Y-%m-%d"` -s /bin/false -M $user
    echo -e "$password\n$password\n"|passwd $user &> /dev/null

    # Update Limit
    limit_file="/etc/ssh/limit-user.conf"
    if [ -f "$limit_file" ]; then
        awk -v user="$user" '$1!=user' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
    fi
    echo "$user $limit_ip" >> "$limit_file"

elif [[ "$type" == "vmess" || "$type" == "vless" || "$type" == "trojan" || "$type" == "ssws" ]]; then
    read -p "Masukkan Limit Bandwidth (GB): " quota
    read -p "Masukkan Limit IP (0 = Unlimited): " iplimit
    if [[ -z "$iplimit" || ! "$iplimit" =~ ^[0-9]+$ ]]; then iplimit="0"; fi

    # Re-calculate Expiry
    exp=`date -d "$masaaktif days" +"%Y-%m-%d"`
    uuid=$cred
    domain=$(cat /etc/xray/domain)
    mkdir -p /etc/xray/limit

    # Re-inject to config.json based on type
    if [[ "$type" == "vmess" ]]; then
        sed -i '/#vmess$/a\#vms '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        # Tambahan logic limit file
        sed -i "/^$user /d" /etc/xray/limit/vmess /etc/xray/limit/ip-vmess /etc/xray/limit/lock-vmess /etc/xray/limit/iplock-vmess /etc/xray/limit/warn-vmess /etc/xray/limit/lastunlock-vmess 2>/dev/null || true
        echo "$user $uuid $exp $quota 0" >> "/etc/xray/limit/vmess"
        echo "$user $iplimit" >> "/etc/xray/limit/ip-vmess"

    elif [[ "$type" == "vless" ]]; then
        sed -i '/#vless$/a\#vls '"$user $exp"'\
},{"id": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vlessgrpc$/a\#vlsg '"$user $exp"'\
},{"id": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
        sed -i "/^$user /d" /etc/xray/limit/vless /etc/xray/limit/ip-vless /etc/xray/limit/lock-vless /etc/xray/limit/iplock-vless /etc/xray/limit/warn-vless /etc/xray/limit/lastunlock-vless 2>/dev/null || true
        echo "$user $uuid $exp $quota 0" >> "/etc/xray/limit/vless"
        echo "$user $iplimit" >> "/etc/xray/limit/ip-vless"

    elif [[ "$type" == "trojan" ]]; then
        sed -i '/#trojanws$/a\#tr '"$user $exp"'\
},{"password": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#trojangrpc$/a\#trg '"$user $exp"'\
},{"password": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
        sed -i "/^$user /d" /etc/xray/limit/trojan /etc/xray/limit/ip-trojan /etc/xray/limit/lock-trojan /etc/xray/limit/iplock-trojan /etc/xray/limit/warn-trojan /etc/xray/limit/lastunlock-trojan 2>/dev/null || true
        echo "$user $uuid $exp $quota 0" >> "/etc/xray/limit/trojan"
        echo "$user $iplimit" >> "/etc/xray/limit/ip-trojan"

    elif [[ "$type" == "ssws" ]]; then
        cipher="aes-128-gcm"
        sed -i '/#ssws$/a\#ssw '"$user $exp"'\
},{"password": "'""$uuid""'","method": "'""$cipher""'","email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#ssgrpc$/a\#sswg '"$user $exp"'\
},{"password": "'""$uuid""'","method": "'""$cipher""'","email": "'""$user""'"' /etc/xray/config.json
    fi

    systemctl restart xray
fi

# Update Databases
# 1. Add to active expiry db
now_timestamp=$(date +%s)
expiry_seconds=$((masaaktif * 86400))
expiry_timestamp=$((now_timestamp + expiry_seconds))
echo "$user $type $expiry_timestamp" >> "$EXP_DB"

# 2. Remove from trash
grep -v "^$user $type" "$TRASH_DB" > "${TRASH_DB}.tmp" || true
mv "${TRASH_DB}.tmp" "$TRASH_DB"

echo -e "\n${GREEN}User $user berhasil di-restore!${NC}"
echo -e "Masa aktif baru: $masaaktif hari"
read -n 1 -s -r -p "Tekan tombol apapun untuk kembali..."
menu
