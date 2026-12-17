#!/bin/bash

# --- SINKRONISASI LISENSI AWAL (BOOT/RESTART) ---
# Fungsi ini dipanggil saat VPS restart untuk memastikan status lisensi sinkron dengan Vercel Webhook
# sebelum webhook sempat mengirimkan update.
VERCEL_API_URL="https://license.kedaissh.com"
VPS_IP=$(curl -sS ipv4.icanhazip.com)

if [ -n "$VPS_IP" ]; then
    echo -e "🔄 Melakukan sinkronisasi lisensi dari server pusat..."
    # Request status terbaru dari Vercel
    sync_response=$(curl -sS "${VERCEL_API_URL}/api/check/tunneling?ip=${VPS_IP}" || echo "")
    
    # Ambil nilai JSON menggunakan regex / manipulasi teks (karena jq mungkin tidak terinstall)
    is_valid=$(echo "$sync_response" | grep -E -o '"valid"\s*:\s*true')
    client_name=$(echo "$sync_response" | grep -E -o '"client_name"\s*:\s*"[^"]+' | awk -F'"' '{print $4}')
    expired_date=$(echo "$sync_response" | grep -E -o '"expired_date"\s*:\s*"[^"]+' | awk -F'"' '{print $4}')

    if [ -n "$is_valid" ] && [ -n "$client_name" ] && [ -n "$expired_date" ]; then
        mkdir -p /etc/xray
        echo "$client_name" > /etc/xray/license_client
        echo "$expired_date" > /etc/xray/license_exp
    elif echo "$sync_response" | grep -E -q '"valid"\s*:\s*false'; then
        # Jika respon dari server mengindikasikan lisensi tidak valid / di-banned
        mkdir -p /etc/xray
        echo "Banned" > /etc/xray/license_client
        echo "2000-01-01" > /etc/xray/license_exp
    fi
    
    # Panggil cek-lisensi untuk mengaplikasikan efeknya (disable/enable service)
    /usr/local/bin/cek-lisensi >/dev/null 2>&1
fi
# ------------------------------------------------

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

GREEN='\033[0;32m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m'
yl='\e[32;1m'
bl='\e[36;1m'
gl='\e[32;1m'
rd='\e[31;1m'
mg='\e[0;95m'
blu='\e[34m'
op='\e[35m'
or='\033[1;33m'
bd='\e[1m'
color1='\e[031;1m'
color2='\e[34;1m'
color3='\e[0m'
# Getting
# IP Validation
dateFromServer=$(curl -v --insecure --silent https://google.com/ 2>&1 | grep Date | sed -e 's/< Date: //')
biji=`date +"%Y-%m-%d" -d "$dateFromServer"`
#########################

MYIP=$(curl -sS ipinfo.io/ip)

red='\e[1;31m'
green='\e[1;32m'
NC='\e[0m'
green() { echo -e "\\033[32;1m${*}\\033[0m"; }
red() { echo -e "\\033[31;1m${*}\\033[0m"; }
PERMISSION
clear && printf '\033[3J'

# GETTING OS INFORMATION
source /etc/os-release
Versi_OS=$VERSION
ver=$VERSION_ID
Tipe=$NAME
URL_SUPPORT=$HOME_URL
basedong=$ID

# VPS ISP INFORMATION
#ITAM='\033[0;30m'
echo -e "$ITAM"
REGION=$( curl -s ipinfo.io/region )
#clear && printf '\033[3J'
#COUNTRY=$( curl -s ipinfo.io/country )
#clear && printf '\033[3J'
#WAKTU=$( curl -s ipinfo.ip/timezone )
#clear && printf '\033[3J'
CITY=$( curl -s ipinfo.io/city )
#clear && printf '\033[3J'
#REGION=$( curl -s ipinfo.io/region )
#clear && printf '\033[3J'

# CHEK STATUS 
#openvpn_service="$(systemctl show openvpn.service --no-page)"
#oovpn=$(echo "${openvpn_service}" | grep 'ActiveState=' | cut -f2 -d=)
#status_openvp=$(/etc/init.d/openvpn status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#status_ss_tls="$(systemctl show shadowsocks-libev-server@tls.service --no-page)"
#ss_tls=$(echo "${status_ss_tls}" | grep 'ActiveState=' | cut -f2 -d=)
#sst_status=$(systemctl status shadowsocks-libev-server@tls | grep Active | awk '{print $0}' | cut -d "(" -f2 | cut -d ")" -f1) 
#ssh_status=$(systemctl status shadowsocks-libev-server@http | grep Active | awk '{print $0}' | cut -d "(" -f2 | cut -d ")" -f1) 
#status_ss_http="$(systemctl show shadowsocks-libev-server@http.service --no-page)"
#ss_http=$(echo "${status_ss_http}" | grep 'ActiveState=' | cut -f2 -d=)
#sssohtt=$(systemctl status shadowsocks-libev-server@*-http | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#status="$(systemctl show shadowsocks-libev.service --no-page)"
#status_text=$(echo "${status}" | grep 'ActiveState=' | cut -f2 -d=)
tls_v2ray_status=$(systemctl status xray | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
nontls_v2ray_status=$(systemctl status xray | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
vless_tls_v2ray_status=$(systemctl status xray | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
vless_nontls_v2ray_status=$(systemctl status xray | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#ssr_status=$(systemctl status ssrmu | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
trojan_server=$(systemctl status xray | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#trojangfw_server=$(systemctl status trojan | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
dropbear_status=$(/etc/init.d/dropbear status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
stunnel_service=$(/etc/init.d/stunnel4 status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#sstp_service=$(systemctl status accel-ppp | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#squid_service=$(/etc/init.d/squid status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
ssh_service=$(/etc/init.d/ssh status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
vnstat_service=$(/etc/init.d/vnstat status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
cron_service=$(/etc/init.d/cron status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
fail2ban_service=$(/etc/init.d/fail2ban status | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#wg="$(systemctl show wg-quick@wg0.service --no-page)"
#swg=$(echo "${wg}" | grep 'ActiveState=' | cut -f2 -d=)
# Trojan GO links share Xray's trojan-ws inbound on port 443 (no separate trojan-go daemon)
trgo="$(systemctl show xray.service --no-page)"
strgo=$(echo "${trgo}" | grep '^ActiveState=' | cut -f2 -d=)
#sswg=$(systemctl status wg-quick@wg0 | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
wstls=$(systemctl status ws-stunnel.service | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
haproxy_service=$(systemctl show haproxy.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
nginx_service=$(systemctl show nginx.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
udp_custom_service=$(systemctl show udp-custom.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
api_backend_service=$(systemctl show api-backend.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
if [[ "$api_backend_service" != "active" ]]; then
  geovpn_api_service=$(systemctl show geovpn-api.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
  if [[ "$geovpn_api_service" == "active" ]]; then
    api_backend_service="active"
  fi
fi
vps_monitor_service=$(systemctl show vps-monitor.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
slowdns_service=$(systemctl show slowdns.service --no-page | grep '^ActiveState=' | cut -f2 -d=)
slowdns_enabled=$(systemctl is-enabled slowdns.service 2>/dev/null || true)
badvpn_active=0
for badvpn_port in 7100 7200 7300; do
  if [[ "$(systemctl show "badvpn-udpgw@${badvpn_port}.service" --no-page | grep '^ActiveState=' | cut -f2 -d=)" == "active" ]]; then
    badvpn_active=$((badvpn_active + 1))
  fi
done
#wsdrop=$(systemctl status ws-dropbear.service | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#wsovpn=$(systemctl status ws-ovpn | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#wsopen=$(systemctl status ws-openssh | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#osslh=$(systemctl status sslh | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#ohp=$(systemctl status dropbear-ohp | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#ohq=$(systemctl status openvpn-ohp | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
#ohr=$(systemctl status ssh-ohp | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)

# COLOR VALIDATION
RED='\033[0;31m'
NC='\033[0m'
GREEN='\033[0;32m'
ORANGE='\033[0;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
LIGHT='\033[0;37m'
clear && printf '\033[3J'

# STATUS SERVICE OPENVPN
if [[ $oovpn == "active" ]]; then
  status_openvpn="${BIGreen}Running (No Error)${NC}"
else
  status_openvpn="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE  SSH 
if [[ $ssh_service == "running" ]]; then 
   status_ssh="${BIGreen}Running (No Error)${NC}"
else
   status_ssh="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE  SQUID 
if [[ $squid_service == "running" ]]; then 
   status_squid="${BIGreen}Running (No Error)${NC}"
else
   status_squid="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE  VNSTAT 
if [[ $vnstat_service == "running" ]]; then 
   status_vnstat="${BIGreen}Running (No Error)${NC}"
else
   status_vnstat="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE  CRONS 
if [[ $cron_service == "running" ]]; then 
   status_cron="${BIGreen}Running (No Error)${NC}"
else
   status_cron="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE  FAIL2BAN 
if [[ $fail2ban_service == "running" ]]; then 
   status_fail2ban="${BIGreen}Running (No Error)${NC}"
else
   status_fail2ban="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE  TLS 
if [[ $tls_v2ray_status == "running" ]]; then 
   status_tls_v2ray="${BIGreen}Running (No Error)${NC}"
else
   status_tls_v2ray="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE NON TLS V2RAY
if [[ $nontls_v2ray_status == "running" ]]; then 
   status_nontls_v2ray="${BIGreen}Running (No Error)${NC}"
else
   status_nontls_v2ray="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE VLESS HTTPS
if [[ $vless_tls_v2ray_status == "running" ]]; then
  status_tls_vless="${BIGreen}Running (No Error)${NC}"
else
  status_tls_vless="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE VLESS HTTP
if [[ $vless_nontls_v2ray_status == "running" ]]; then
  status_nontls_vless="${BIGreen}Running (No Error)${NC}"
else
  status_nontls_vless="${BIRed}Not Running (Error)${NC}"
fi
# STATUS SERVICE TROJAN
if [[ $trojan_server == "running" ]]; then 
   status_virus_trojan="${BIGreen}Running (No Error)${NC}"
else
   status_virus_trojan="${BIRed}Not Running (Error)${NC}"
fi
# Status Service Trojan GO
if [[ $strgo == "active" ]]; then
  status_trgo="${BIGreen}Running (No Error)${NC}"
else
  status_trgo="${BIRed}Not Running (Error)${NC}"
fi
# STATUS SERVICE TROJAN GFW
if [[ $trojangfw_server == "running" ]]; then 
   status_virus_trojangfw="${BIGreen}Running (No Error)${NC}"
else
   status_virus_trojangfw="${BIRed}Not Running (Error)${NC}"
fi
# STATUS SERVICE DROPBEAR
if [[ $dropbear_status == "running" ]]; then 
   status_beruangjatuh="${BIGreen}Running (No Error)${NC}"
else
   status_beruangjatuh="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE STUNNEL
if [[ $stunnel_service == "running" ]]; then 
   status_stunnel="${BIGreen}Running (No Error)${NC}"
else
   status_stunnel="${BIRed}Not Running (Error)${NC}"
fi
# STATUS SERVICE WEBSOCKET TLS
if [[ $wstls == "running" ]]; then 
   swstls="${BIGreen}Running (No Error)${NC}"
else
   swstls="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE WEBSOCKET DROPBEAR
if [[ $wsdrop == "running" ]]; then 
   swsdrop="${BIGreen}Running (No Error)${NC}"
else
   swsdrop="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE HAPROXY
if [[ $haproxy_service == "active" ]]; then
  status_haproxy="${BIGreen}Running (No Error)${NC}"
else
  status_haproxy="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE NGINX
if [[ $nginx_service == "active" ]]; then
  status_nginx="${BIGreen}Running (No Error)${NC}"
else
  status_nginx="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE UDP CUSTOM
if [[ $udp_custom_service == "active" ]]; then
  status_udp_custom="${BIGreen}Running (No Error)${NC}"
else
  status_udp_custom="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE BADVPN UDPGW (7100-7300)
if [[ $badvpn_active -eq 3 ]]; then
  status_badvpn="${BIGreen}Running (No Error)${NC}"
elif [[ $badvpn_active -gt 0 ]]; then
  status_badvpn="${BIYellow}Partial (${badvpn_active}/3 Active)${NC}"
else
  status_badvpn="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE SLOWDNS (OPTIONAL)
if [[ $slowdns_service == "active" ]]; then
  status_slowdns="${BIGreen}Running (No Error)${NC}"
elif [[ $slowdns_service == "failed" ]]; then
  status_slowdns="${BIRed}Failed (Error)${NC}"
elif [[ $slowdns_enabled == "enabled" ]]; then
  status_slowdns="${BIRed}Not Running (Error)${NC}"
else
  status_slowdns="${BIYellow}Inactive (Optional)${NC}"
fi

# STATUS SERVICE API BACKEND
if [[ $api_backend_service == "active" ]]; then
  status_api_backend="${BIGreen}Running (No Error)${NC}"
else
  status_api_backend="${BIRed}Not Running (Error)${NC}"
fi

# STATUS SERVICE VPS MONITOR
if [[ $vps_monitor_service == "active" ]]; then
  status_vps_monitor="${BIGreen}Running (No Error)${NC}"
else
  status_vps_monitor="${BIRed}Not Running (Error)${NC}"
fi

# TOTAL RAM
total_ram=` grep "MemTotal: " /proc/meminfo | awk '{ print $2}'`
totalram=$(($total_ram/1024))

# TIPE PROCESSOR
#totalcore="$(grep -c "^processor" /proc/cpuinfo)" 
#totalcore+=" Core"
#corediilik="$(grep -c "^processor" /proc/cpuinfo)" 
#tipeprosesor="$(awk -F ': | @' '/model name|Processor|^cpu model|chip type|^cpu type/ {
  #                      printf $2;
      #                  exit
    #                    }' /proc/cpuinfo)"

# GETTING CPU INFORMATION
#cpu_usage1="$(ps aux | awk 'BEGIN {sum=0} {sum+=$3}; END {print sum}')"
#cpu_usage="$((${cpu_usage1/\.*} / ${corediilik:-1}))"
#cpu_usage+=" %"

# OS UPTIME
#uptime="$(uptime -p | cut -d " " -f 2-10)"

# KERNEL TERBARU
kernelku=$(uname -r)

# WAKTU SEKARANG 
#harini=`date -d "0 days" +"%d-%m-%Y"`
#jam=`date -d "0 days" +"%X"`

# DNS PATCH
#tipeos2=$(uname -m)
#Name=$(curl -sS https://raw.githubusercontent.com/Fahmiiiiiiii/anjim/main/anjay/allow | grep $MYIP | awk '{print $2}')
#Exp=$(curl -sS https://raw.githubusercontent.com/Fahmiiiiiiii/anjim/main/anjay/allow | grep $MYIP | awk '{print $3}')
# GETTING DOMAIN NAME
Domen="$(cat /etc/xray/domain)"
echo -e ""
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> SYSTEM STATUS <${NC}                     ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e " ${BIYellow}Hostname    : ${BIWhite}$HOSTNAME${NC}"
echo -e " ${BIYellow}OS Name     : ${BIWhite}$Tipe${NC}"
echo -e " ${BIYellow}Total RAM   : ${BICyan}${totalram}MB${NC}"
echo -e " ${BIYellow}Public IP   : ${BICyan}$MYIP${NC}"
echo -e " ${BIYellow}Domain      : ${BIWhite}$Domen${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║                 ${BIWhite}${UWhite}> SERVICE INFORMATION <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e " ${BIYellow}SSH / TUN               : $status_ssh"
echo -e " ${BIYellow}Dropbear                : $status_beruangjatuh"
echo -e " ${BIYellow}Stunnel5                : $status_stunnel"
echo -e " ${BIYellow}Fail2Ban                : $status_fail2ban"
echo -e " ${BIYellow}Crons                   : $status_cron"
echo -e " ${BIYellow}Vnstat                  : $status_vnstat"
echo -e " ${BIYellow}XRAYS Vmess TLS         : $status_tls_v2ray"
echo -e " ${BIYellow}XRAYS Vmess None TLS    : $status_nontls_v2ray"
echo -e " ${BIYellow}XRAYS Vless TLS         : $status_tls_vless"
echo -e " ${BIYellow}XRAYS Vless None TLS    : $status_nontls_vless"
echo -e " ${BIYellow}XRAYS Trojan            : $status_virus_trojan"
echo -e " ${BIYellow}Trojan GO               : $status_trgo"
echo -e " ${BIYellow}Websocket TLS           : $swstls"
echo -e " ${BIYellow}Websocket None TLS      : $swstls"
echo -e " ${BIYellow}HAProxy                 : $status_haproxy"
echo -e " ${BIYellow}Nginx                   : $status_nginx"
echo -e " ${BIYellow}UDP Custom              : $status_udp_custom"
echo -e " ${BIYellow}BadVPN UDPGW 7100-7300  : $status_badvpn"
echo -e " ${BIYellow}SlowDNS                 : $status_slowdns"
echo -e " ${BIYellow}API Backend             : $status_api_backend"
echo -e " ${BIYellow}VPS Monitor             : $status_vps_monitor"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
read -n 1 -s -r -p " Press any key to back on menu"

menu
