BIBlack='\033[1;90m'      # Black
BIRed='\033[1;91m'        # Red
BIGreen='\033[1;92m'      # Green
BIYellow='\033[1;93m'     # Yellow
BIBlue='\033[1;94m'       # Blue
BIPurple='\033[1;95m'     # Purple
BICyan='\033[1;96m'       # Cyan
BIWhite='\033[1;97m'      # White
UWhite='\033[4;37m'       # White
On_IPurple='\033[0;105m'  #
On_IRed='\033[0;101m'
IBlack='\033[0;90m'       # Black
IRed='\033[0;91m'         # Red
IGreen='\033[0;92m'       # Green
IYellow='\033[0;93m'      # Yellow
IBlue='\033[0;94m'        # Blue
IPurple='\033[0;95m'      # Purple
ICyan='\033[0;96m'        # Cyan
IWhite='\033[0;97m'       # White
NC='\e[0m'
m="\033[0;1;36m"
y="\033[0;1;37m"
yy="\033[0;1;32m"
yl="\033[0;1;33m"
wh="\033[0m"
## Foreground
DEFBOLD='\e[39;1m'
RB='\e[31;1m'
GB='\e[32;1m'
YB='\e[33;1m'
BB='\e[34;1m'
MB='\e[35;1m'
CB='\e[35;1m'
WB='\e[37;1m'
red="${BIRed}"
green="${BIGreen}"
BGreen="${BIGreen}"
BWhite="${BIWhite}"

# // Export Color & Information
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export PURPLE='\033[0;35m'
export CYAN='\033[0;36m'
export LIGHT='\033[0;37m'
export NC='\033[0m'

# // Export Banner Status Information
export EROR="[${RED} EROR ${NC}]"
export INFO="[${YELLOW} INFO ${NC}]"
export OKEY="[${GREEN} OKEY ${NC}]"
export PENDING="[${YELLOW} PENDING ${NC}]"
export SEND="[${YELLOW} SEND ${NC}]"
export RECEIVE="[${YELLOW} RECEIVE ${NC}]"

# // Export Align
export BOLD="\e[1m"
export WARNING="${RED}\e[5m"
export UNDERLINE="\e[4m"

# // Exporting URL Host
export Server_URL="raw.githubusercontent.com/KedaiVPN/dynamic/main/test"
export Server1_URL="raw.githubusercontent.com/KedaiVPN/dynamic/main/limit"
export Server_Port="443"
export Server_IP="underfined"
export Script_Mode="Stable"
export Auther=".geovpn"

# // Root Checking
if [ "${EUID}" -ne 0 ]; then
		echo -e "${EROR} Please Run This Script As Root User !"
		exit 1
fi

# // License Checking
if [ -f /usr/local/bin/cek-lisensi ]; then
    /usr/local/bin/cek-lisensi --check-only || exit 1
fi


# // Exporting IP Address
export IP=$( curl -s https://ipinfo.io/ip/ )

# // Exporting Network Interface
export NETWORK_IFACE="$(ip route show to default | awk '{print $5}')"

# // Clear
clear && printf '\033[3J'
clear && printf '\033[3J' && clear && printf '\033[3J' && clear && printf '\033[3J'
clear && printf '\033[3J';clear && printf '\033[3J';clear && printf '\033[3J'
_menu_svc_active_state() {
  systemctl show "$1" --no-page 2>/dev/null | grep '^ActiveState=' | cut -f2 -d=
}

collect_menu_service_status() {
  MENU_ERROR_SERVICES=()
  local spec svc label state api_state badvpn_active badvpn_port slowdns_state slowdns_enabled
  local core_specs=(
    "ssh.service:SSH"
    "dropbear.service:DROPBEAR"
    "stunnel4.service:STUNNEL"
    "ws-stunnel.service:SSH-WS"
    "xray.service:XRAY"
    "nginx.service:NGINX"
    "haproxy.service:HAPROXY"
    "udp-custom.service:UDP-CUSTOM"
    "fail2ban.service:FAIL2BAN"
    "cron.service:CRON"
    "vnstat.service:VNSTAT"
    "vps-monitor.service:VPS-MONITOR"
  )

  for spec in "${core_specs[@]}"; do
    svc="${spec%%:*}"
    label="${spec#*:}"
    state="$(_menu_svc_active_state "$svc")"
    if [[ $state != active && $svc == ssh.service ]]; then
      state="$(_menu_svc_active_state ssh.socket)"
    elif [[ $state != active && $svc == stunnel4.service ]]; then
      state="$(_menu_svc_active_state stunnel@stunnel.service)"
    fi
    if [[ "$state" != "active" ]]; then
      MENU_ERROR_SERVICES+=("$label")
    fi
  done

  api_state="$(_menu_svc_active_state "api-backend.service")"
  if [[ "$api_state" != "active" ]]; then
    if [[ "$(_menu_svc_active_state "geovpn-api.service")" == "active" ]]; then
      api_state="active"
    fi
  fi
  if [[ "$api_state" != "active" ]]; then
    MENU_ERROR_SERVICES+=("API-BACKEND")
  fi

  badvpn_active=0
  for badvpn_port in 7100 7200 7300; do
    if [[ "$(_menu_svc_active_state "badvpn-udpgw@${badvpn_port}.service")" == "active" ]]; then
      badvpn_active=$((badvpn_active + 1))
    fi
  done
  if [[ "$badvpn_active" -eq 0 ]]; then
    MENU_ERROR_SERVICES+=("BADVPN")
  elif [[ "$badvpn_active" -lt 3 ]]; then
    MENU_ERROR_SERVICES+=("BADVPN (${badvpn_active}/3)")
  fi

  # SlowDNS is optional: only flag as error if enabled-but-down or failed
  slowdns_state="$(_menu_svc_active_state "slowdns.service")"
  slowdns_enabled="$(systemctl is-enabled slowdns.service 2>/dev/null || true)"
  if [[ "$slowdns_state" == "failed" ]] || { [[ "$slowdns_enabled" == "enabled" ]] && [[ "$slowdns_state" != "active" ]]; }; then
    MENU_ERROR_SERVICES+=("SLOWDNS")
  fi
}

render_menu_service_status() {
  if [[ ${#MENU_ERROR_SERVICES[@]} -eq 0 ]]; then
    local label="ALL SERVICES: RUNNING"
    local pad=$(( (60 - ${#label}) / 2 ))
    printf '%*s' "$pad" ""
    echo -e "${IYellow}ALL SERVICES: ${BIGreen}RUNNING${NC}"
    return
  fi

  local prefix="ERROR: "
  local max_width=56
  local line="$prefix"
  local first_line=1
  local item sep pad
  for item in "${MENU_ERROR_SERVICES[@]}"; do
    if [[ "$line" == "$prefix" || "$line" == "       " ]]; then
      sep=""
    else
      sep=", "
    fi
    if [[ $(( ${#line} + ${#sep} + ${#item} )) -gt $max_width && "$line" != "$prefix" && "$line" != "       " ]]; then
      if [[ $first_line -eq 1 ]]; then
        echo -e "  ${BIRed}ERROR: ${BIWhite}${line#"$prefix"}${NC}"
        first_line=0
      else
        echo -e "         ${BIWhite}${line#"       "}${NC}"
      fi
      line="       ${item}"
    else
      line+="${sep}${item}"
    fi
  done

  if [[ $first_line -eq 1 ]]; then
    pad=$(( (60 - ${#line}) / 2 ))
    [[ $pad -lt 2 ]] && pad=2
    printf '%*s' "$pad" ""
    echo -e "${BIRed}ERROR: ${BIWhite}${line#"$prefix"}${NC}"
  else
    echo -e "         ${BIWhite}${line#"       "}${NC}"
  fi
}

collect_menu_service_status
function addhost(){
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> CHANGE DOMAIN VPS <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
read -rp " Domain/Host : " -e host
echo ""
if [ -z "$host" ]; then
echo -e " ${BIRed}[ ERROR ] Domain/Host tidak boleh kosong!${NC}"
echo -e "${BIRed} ════════════════════════════════════════════════════════════${NC}"
read -n 1 -s -r -p " Press any key to back on menu"
menu_features
else
rm -fr /etc/xray/domain
echo "IP=$host" > /var/lib/scrz-prem/ipvps.conf
echo "$host" > /etc/xray/domain
if [ -f /usr/bin/slowdns ] && systemctl is-active --quiet slowdns.service 2>/dev/null; then
    /usr/bin/slowdns sync >/dev/null 2>&1 || true
fi
echo -e "${BIRed} ════════════════════════════════════════════════════════════${NC}"
echo -e " ${BIGreen}[ INFO ] Domain updated: ${BIWhite}${host}${NC}"
echo -e " ${BIYellow}Dont forget to renew gen-ssl!${NC}"
echo ""
read -n 1 -s -r -p " Press any key to back on menu"
menu_features
fi
}
function genssl(){
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                 ${BIWhite}${UWhite}> RENEW CERTIFICATE SSL <${NC}                ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
systemctl stop nginx
systemctl stop xray
domain=$(cat /var/lib/scrz-prem/ipvps.conf | cut -d'=' -f2)
Cek=$(lsof -i:80 | cut -d' ' -f1 | awk 'NR==2 {print $1}')
if [[ ! -z "$Cek" ]]; then
sleep 1
echo -e "[ ${red}WARNING${NC} ] Detected port 80 used by $Cek " 
systemctl stop $Cek
sleep 2
echo -e "[ ${green}INFO${NC} ] Processing to stop $Cek " 
sleep 1
fi
echo -e "[ ${green}INFO${NC} ] Starting renew gen-ssl... "
sleep 2
mkdir -p /etc/xray
/root/.acme.sh/acme.sh --upgrade || true
/root/.acme.sh/acme.sh --upgrade --auto-upgrade || true
/root/.acme.sh/acme.sh --set-default-ca --server letsencrypt || true
# ec-384: keylength ECDSA yang direkomendasikan Let's Encrypt sekarang.
# Server lama dengan domain key ec-256/RSA di path _ecc akan ditolak acme.sh
# ("Domain key exists") saat panjang kunci berubah, jadi renew memakai --force
# hanya bila kunci tersimpan bukan ec-384.
acme_conf="/root/.acme.sh/${domain}_ecc/${domain}.conf"
issue_args=(--issue -d "$domain" --standalone -k ec-384)
if [ -f "$acme_conf" ] && ! grep -Eq "^Le_Keylength=['\"]?ec-384['\"]?$" "$acme_conf"; then
    issue_args+=(--force)
fi
/root/.acme.sh/acme.sh "${issue_args[@]}"
issue_status=$?
# 0 = terbit/berhasil, 2 = cert masih valid dan dilewati (bukan kegagalan).
if [ "$issue_status" -ne 0 ] && [ "$issue_status" -ne 2 ]; then
    echo -e "[ ${red}ERROR${NC} ] Gagal menerbitkan sertifikat untuk ${domain} (acme.sh exit ${issue_status})."
    echo -e "[ ${red}ERROR${NC} ] Cek DNS domain mengarah ke VPS ini dan port 80 terbuka."
    read -n 1 -s -r -p "Press any key to back on menu"
    menu
    return 1
fi
if ! /root/.acme.sh/acme.sh --installcert -d "$domain" --fullchainpath /etc/xray/xray.crt --keypath /etc/xray/xray.key --ecc; then
    echo -e "[ ${red}ERROR${NC} ] Gagal memasang sertifikat ke /etc/xray."
    read -n 1 -s -r -p "Press any key to back on menu"
    menu
    return 1
fi
if [ ! -s /etc/xray/xray.crt ] || [ ! -s /etc/xray/xray.key ]; then
    echo -e "[ ${red}ERROR${NC} ] Sertifikat tidak terbentuk; HAProxy tidak bisa start."
    read -n 1 -s -r -p "Press any key to back on menu"
    menu
    return 1
fi

cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/xray/xray.pem
chmod 644 /etc/xray/xray.pem

echo -e "[ ${green}INFO${NC} ] Renew gen-ssl done... " 
sleep 2
echo -e "[ ${green}INFO${NC} ] Starting service $Cek " 
sleep 2
echo $domain > /etc/xray/domain
if [ -f /usr/bin/slowdns ] && systemctl is-active --quiet slowdns.service 2>/dev/null; then
    /usr/bin/slowdns sync >/dev/null 2>&1 || true
fi
systemctl start nginx
systemctl start xray
if ! systemctl restart haproxy; then
    echo -e "[ ${red}ERROR${NC} ] HAProxy gagal start. Cek: systemctl status haproxy"
    read -n 1 -s -r -p "Press any key to back on menu"
    menu
    return 1
fi
echo -e "[ ${green}INFO${NC} ] All finished... " 
sleep 0.5
echo ""
read -n 1 -s -r -p "Press any key to back on menu"
menu
}

function autobackup(){
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                  ${BIWhite}${UWhite}> AUTO BACKUP DATA <${NC}                    ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e " ${BIYellow}Masukkan angka dalam hitungan jam untuk menjalankan auto backup.${NC}"
echo -e " ${BIWhite}Contoh:${NC}"
echo -e "  - Ketik ${BIGreen}1${NC} untuk backup setiap 1 jam."
echo -e "  - Ketik ${BIGreen}12${NC} untuk backup setiap 12 jam."
echo -e "  - Ketik ${BIRed}0${NC} untuk mematikan auto backup."
echo -e " ${BIRed}════════════════════════════════════════════════════════════${NC}"
read -rp " Masukkan pilihan (Jam) : " input_jam

if [[ ! $input_jam =~ ^[0-9]+$ ]]; then
    echo -e " ${BIRed}[ ERROR ] Input harus berupa angka!${NC}"
    sleep 2
    menu_backup_restore
    return
fi

if [[ $input_jam -eq 0 ]]; then
    rm -f /etc/cron.d/autobackup
    service cron restart > /dev/null 2>&1
    service cron reload > /dev/null 2>&1
    echo -e " ${BIGreen}[ INFO ] Auto Backup berhasil DIMATIKAN.${NC}"
else
    cat > /etc/cron.d/autobackup <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
0 */$input_jam * * * root /usr/bin/backup > /dev/null 2>&1
END
    service cron restart > /dev/null 2>&1
    service cron reload > /dev/null 2>&1
    echo -e " ${BIGreen}[ INFO ] Auto Backup berhasil DISET setiap $input_jam Jam.${NC}"
fi
echo ""
read -n 1 -s -r -p "Tekan tombol apapun untuk kembali ke menu"
menu_backup_restore
}

function menu_backup_restore(){
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                  ${BIWhite}${UWhite}> BACKUP / RESTORE <${NC}                    ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} BACKUP DATA                                       ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} RESTORE DATA                                      ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} AUTO BACKUP                                       ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} BACK TO MENU                                      ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo
read -p " Select menu : " opt_br
case $opt_br in
1) clear && printf '\033[3J' ; backup ;;
2) clear && printf '\033[3J' ; restore ;;
3) clear && printf '\033[3J' ; autobackup ;;
x|X|"") menu ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu_backup_restore ;;
esac
}

function change_ws_response() {
    clear && printf '\033[3J'
    echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BIRed} ║              ${BIWhite}${UWhite}> EDIT WS-STUNNEL RESPONSE <${NC}                ${BIRed}║${NC}"
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
    echo -e ""

    # Check current response
    local current_text="CONNECTED TO PREMIUM SERVER"
    local current_color="cyan"

    if [[ -f /etc/ws-stunnel-response ]]; then
        current_text=$(sed -n '1p' /etc/ws-stunnel-response)
        current_color=$(sed -n '2p' /etc/ws-stunnel-response)
    fi

    echo -e " Current Text : ${BIWhite}$current_text${NC}"
    echo -e " Current Color: ${BIWhite}$current_color${NC}"
    echo -e ""

    read -p " Enter new text [Press Enter to keep current]: " new_text
    if [[ -z "$new_text" ]]; then
        new_text="$current_text"
    fi

    echo -e ""
    echo -e " Supported Colors: red, green, blue, cyan, yellow, magenta, white, black, etc."
    read -p " Enter new color [Press Enter to keep current]: " new_color
    if [[ -z "$new_color" ]]; then
        new_color="$current_color"
    fi

    # Save to file
    echo "$new_text" > /etc/ws-stunnel-response
    echo "$new_color" >> /etc/ws-stunnel-response

    echo -e ""
    echo -e " ${BGreen}Successfully updated response!${NC}"
    echo -e " ${BWhite}Restarting ws-stunnel service...${NC}"
    systemctl restart ws-stunnel
    sleep 2

    echo -e ""
    read -n 1 -s -r -p " Press any key to return to features menu..."
    menu_features
}

function menu_features(){
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                 ${BIWhite}${UWhite}> ADDITIONAL FEATURES <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} ADD HOST/DOMAIN      ${BIRed}[${BIWhite}13${BIRed}]${BIWhite} CUSTOM PATH             ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} RENEW CERT           ${BIRed}[${BIWhite}14${BIRed}]${BIWhite} WEBMIN                  ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} EDIT BANNER          ${BIRed}[${BIWhite}15${BIRed}]${BIWhite} MONITOR SERVER          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} CHECK BANDWIDTH      ${BIRed}[${BIWhite}16${BIRed}]${BIWhite} CLEAR LOG               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}05${BIRed}]${BIWhite} SPEEDTEST            ${BIRed}[${BIWhite}17${BIRed}]${BIWhite} DNS CHANGER             ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}06${BIRed}]${BIWhite} LIMIT SPEED          ${BIRed}[${BIWhite}18${BIRed}]${BIWhite} NETFLIX CHECKER         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}07${BIRed}]${BIWhite} AUTO REBOOT          ${BIRed}[${BIWhite}19${BIRed}]${BIWhite} NOTIF STATUS ACCOUNT    ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}08${BIRed}]${BIWhite} REBOOT               ${BIRed}[${BIWhite}20${BIRed}]${BIWhite} XRAY-CORE MENU          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}09${BIRed}]${BIWhite} RESTART              ${BIRed}[${BIWhite}21${BIRed}]${BIWhite} INSTALL BBRPLUS         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}10${BIRed}]${BIWhite} RAM MONITOR          ${BIRed}[${BIWhite}22${BIRed}]${BIWhite} SWAPRAM MENU            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}11${BIRed}]${BIWhite} GENERATE API KEY     ${BIRed}[${BIWhite}23${BIRed}]${BIWhite} INSTALL BOT TELE        ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}12${BIRed}]${BIWhite} EDIT WS RESPONSE     ${BIRed}[${BIWhite}24${BIRed}]${BIWhite} FACTORY RESET           ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo
read -p " Select menu [Type x to menu]: " opt_feat
case $opt_feat in
1) clear && printf '\033[3J' ; addhost ;;
2) clear && printf '\033[3J' ; genssl ;;
3) clear && printf '\033[3J' ; nano /etc/issue.net ;;
4) clear && printf '\033[3J' ; cek-bandwidth ;;
5) clear && printf '\033[3J' ; cek-speed ;;
6) clear && printf '\033[3J' ; limit-speed ;;
7) clear && printf '\033[3J' ; autoreboot ;;
8) clear && printf '\033[3J' ; reboot ;;
9) clear && printf '\033[3J' ; restart ;;
10) clear && printf '\033[3J' ; gotop ;;
11) clear && printf '\033[3J' ; /usr/local/bin/api-modules/api-auth-gen.sh ;;
12) clear && printf '\033[3J' ; change_ws_response ;;
13) clear && printf '\033[3J' ; custom-path ; menu_features ;;
14) clear && printf '\033[3J' ; wbm ;;
15) clear && printf '\033[3J' ; wget -q -O /tmp/monitor.sh "https://raw.githubusercontent.com/KedaiVPN/kemed/main/monitor.sh" && chmod +x /tmp/monitor.sh && /tmp/monitor.sh ;;
16) clear && printf '\033[3J' ; clearlog ;;
17) clear && printf '\033[3J' ; dns ;;
18) clear && printf '\033[3J' ; netf ;;
19) clear && printf '\033[3J' ; /usr/local/bin/api-modules/api-status-notif.sh ; menu_features ;;
20) clear && printf '\033[3J' ; wget -q -O /usr/bin/xraychanger "https://raw.githubusercontent.com/NevermoreSSH/Xcore-custompath/main/xraychanger.sh" && chmod +x /usr/bin/xraychanger && xraychanger ;;
21) clear && printf '\033[3J' ; bbr ;;
22) clear && printf '\033[3J' ; wget -q -O /usr/bin/swapram "https://raw.githubusercontent.com/NevermoreSSH/swapram/main/swapram.sh" && chmod +x /usr/bin/swapram && swapram ;;
23) clear && printf '\033[3J' ; /usr/local/bin/api-modules/api-bot-manager.sh ;;
24) clear && printf '\033[3J' ; factory-reset.sh ;;
""|x|X) menu ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu_features ;;
esac
}

export sem=$( curl -s https://raw.githubusercontent.com/KedaiVPN/dynamic/main/test/versions)
export pak=$( cat /home/.ver)
IPVPS=$(curl -s ipinfo.io/ip )
IPVPS=$(curl -sS ipv4.icanhazip.com)
IPVPS=$(curl -sS ifconfig.me )
ISPVPS=$( curl -s ipinfo.io/org )
daily_usage=$(vnstat -d --oneline | awk -F\; '{print $6}' | sed 's/ //')
monthly_usage=$(vnstat -m --oneline | awk -F\; '{print $11}' | sed 's/ //')
ram_used=$(free -m | grep Mem: | awk '{print $3}')
total_ram=$(free -m | grep Mem: | awk '{print $2}')
ram_usage=$(echo "scale=2; ($ram_used / $total_ram) * 100" | bc | cut -d. -f1)
# OS Uptime
uptime="$(uptime -p | cut -d " " -f 2-10)"
# TOTAL ACC XRAYS WS & XTLS
vmess=$(grep -c -E "^#vmsg $user" "/etc/xray/config.json")
vless=$(grep -c -E "^#vlsg $user" "/etc/xray/config.json")
tr=$(grep -c -E "^#trg $user" "/etc/xray/config.json")
ss=$(grep -c -E "^#ssg $user" "/etc/xray/config.json")
ssh="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd | wc -l)"
# Getting CPU Information
cpu_usage1="$(ps aux | awk 'BEGIN {sum=0} {sum+=$3}; END {print sum}')"
cpu_usage="$((${cpu_usage1/\.*/} / ${corediilik:-1}))"
cpu_usage+="%"
cname=$(awk -F: '/model name/ {name=$2} END {print name}' /proc/cpuinfo)
cores=$(awk -F: '/model name/ {core++} END {print core}' /proc/cpuinfo)
freq=$(awk -F: ' /cpu MHz/ {freq=$2} END {print freq}' /proc/cpuinfo)

# Getting License Information
if [ -f /etc/xray/license_client ]; then
    client_name=$(cat /etc/xray/license_client)
    exp_date=$(cat /etc/xray/license_exp)
    d1=$(date -d "$exp_date" +%s)
    d2=$(date -d "today" +%s)
    certifacate=$(((d1 - d2) / 86400))
    exp_days="${certifacate} days"
else
    client_name="Unknown"
    exp_days="Unknown"
fi

clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> SYSTEM_INFO_V3 <${NC}                     ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}OS Linux    :  ${BIWhite}$(hostnamectl | grep "Operating System" | cut -d ':' -f2 | xargs)${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}Kernel      :  ${BIWhite}$(uname -sr)${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}CPU Name    :  ${BIWhite}$cname${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}CPU Info    :  ${BIWhite}$cores Cores @ $freq MHz (${cpu_usage}) ${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}Total RAM   :  ${BIWhite}${ram_used}MB / ${total_ram}MB (${ram_usage}%) ${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}Uptime      :  ${BIWhite}$uptime${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}Domain      :  ${BIWhite}$(cat /etc/xray/domain)${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}IP-VPS      :  ${BIWhite}$IPVPS${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}Client      :  ${BIWhite}$client_name ${BIRed}[${BIWhite} Expired: $exp_days ${BIRed}]${NC}"
echo -e "${BIRed} ║  ${BIRed}[>] ${IYellow}Traffic     :  ${BIWhite}Daily: $daily_usage | Total: $monthly_usage ${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
render_menu_service_status
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} SSHWS            ${BIRed}[${BIWhite}06${BIRed}]${BIWhite} RESTORE EXPIRED USER         ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} VMESS            ${BIRed}[${BIWhite}07${BIRed}]${BIWhite} USER BANDWIDTH               ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} VLESS            ${BIRed}[${BIWhite}08${BIRed}]${BIWhite} SYSTEM STATUS                ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} TROJAN           ${BIRed}[${BIWhite}09${BIRed}]${BIWhite} BACKUP/RESTORE               ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIRed}[${BIWhite}05${BIRed}]${BIWhite} SHADOWSOCK       ${BIRed}[${BIWhite}10${BIRed}]${BIWhite} FEATURES                     ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "   ${BIWhite}SSH:${BICyan}[${BIWhite}${ssh}${BICyan}]   ${BIWhite}VMESS:${BICyan}[${BIWhite}${vmess}${BICyan}]   ${BIWhite}VLESS:${BICyan}[${BIWhite}${vless}${BICyan}]   ${BIWhite}TROJAN:${BICyan}[${BIWhite}${tr}${BICyan}]   ${BIWhite}SS:${BICyan}[${BIWhite}${ss}${BICyan}]${NC}"
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${IYellow}Version : ${BIWhite}$sem                            ${BIRed}[${BIWhite}x${BIRed}]${BIWhite} Exit     ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo
read -p " Select menu : " opt
echo -e ""
case $opt in
1) clear && printf '\033[3J' ; menu-ssh ;;
2) clear && printf '\033[3J' ; menu-vmess ;;
3) clear && printf '\033[3J' ; menu-vless ;;
4) clear && printf '\033[3J' ; menu-trojan ;;
5) clear && printf '\033[3J' ; menu-ss ;;
6) clear && printf '\033[3J' ; cek-expired ;;
7) clear && printf '\033[3J' ; cek-trafik ; menu ;;
8) clear && printf '\033[3J' ; running ;;
9) menu_backup_restore ;;
10) menu_features ;;
0) clear && printf '\033[3J' ; menu ;;
x) exit ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu ;;
esac
