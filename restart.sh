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

clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> RESTART SERVICES <${NC}                   ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Restart All Services                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Restart OpenSSH                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Restart Dropbear                                  ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Restart Stunnel5                                  ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}05${BIRed}]${BIWhite} Restart Nginx                                     ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}06${BIRed}]${BIWhite} Restart Badvpn                                    ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}07${BIRed}]${BIWhite} Restart HAProxy                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}08${BIRed}]${BIWhite} Restart SlowDNS                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Back To Menu                                      ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select From Options [1-8 or x] : " Restart
echo -e ""
sleep 1
clear && printf '\033[3J'
_restart_msg() {
    local msg="$1"
    local color="${2:-$BIGreen}"
    local pad=$((58 - ${#msg}))
    local left=$((pad / 2))
    local right=$((pad - left))
    echo ""
    echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
    printf "${BIRed} ║%*s${color}%s${NC}%*s${BIRed}║${NC}\n" "$left" "" "$msg" "$right" ""
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
}
case $Restart in
                1|01)
                clear && printf '\033[3J'
                #systemctl restart ws-dropbear.service >/dev/null 2>&1
                systemctl restart ws-stunnel.service >/dev/null 2>&1
                systemctl restart xray.service >/dev/null 2>&1
                systemctl restart haproxy >/dev/null 2>&1
                if systemctl is-active --quiet slowdns.service 2>/dev/null; then
                    systemctl restart slowdns.service >/dev/null 2>&1
                fi
                /etc/init.d/ssh restart
                if [ -x /etc/init.d/dropbear ]; then
                    /etc/init.d/dropbear restart
                else
                    systemctl restart dropbear
                fi
                /etc/init.d/stunnel4 restart
                if [ -x /etc/init.d/fail2ban ]; then
                    /etc/init.d/fail2ban restart
                else
                    systemctl restart fail2ban
                fi
                /etc/init.d/cron restart
                /etc/init.d/nginx restart
                if [ -f /etc/systemd/system/badvpn-udpgw@.service ]; then
                    systemctl restart badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1
                else
                    pkill -x badvpn-udpgw >/dev/null 2>&1 || true
                    screen -wipe >/dev/null 2>&1 || true
                    screen -dmS badvpn badvpn-udpgw --listen-addr 127.0.0.1:7100 --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
                    screen -dmS badvpn badvpn-udpgw --listen-addr 127.0.0.1:7200 --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
                    screen -dmS badvpn badvpn-udpgw --listen-addr 127.0.0.1:7300 --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
                fi
                _restart_msg "Service/s Restarted" "${BIGreen}"
                ;;
                2|02)
                clear && printf '\033[3J'
                /etc/init.d/ssh restart
                _restart_msg "SSH Service Restarted" "${BIGreen}"
                ;;
                3|03)
                clear && printf '\033[3J'
                if [ -x /etc/init.d/dropbear ]; then
                    /etc/init.d/dropbear restart
                else
                    systemctl restart dropbear
                fi
                _restart_msg "Dropbear Service Restarted" "${BIGreen}"
                ;;
                4|04)
                clear && printf '\033[3J'
                /etc/init.d/stunnel4 restart
                _restart_msg "Stunnel5 Service Restarted" "${BIGreen}"
                ;;
                5|05)
                clear && printf '\033[3J'
                /etc/init.d/nginx restart
                _restart_msg "Nginx Service Restarted" "${BIGreen}"
                ;;
                6|06)
                clear && printf '\033[3J'
                if [ -f /etc/systemd/system/badvpn-udpgw@.service ]; then
                    systemctl restart badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1
                else
                    pkill -x badvpn-udpgw >/dev/null 2>&1 || true
                    screen -wipe >/dev/null 2>&1 || true
                    screen -dmS badvpn badvpn-udpgw --listen-addr 127.0.0.1:7100 --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
                    screen -dmS badvpn badvpn-udpgw --listen-addr 127.0.0.1:7200 --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
                    screen -dmS badvpn badvpn-udpgw --listen-addr 127.0.0.1:7300 --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
                fi
                _restart_msg "Badvpn Service Restarted" "${BIGreen}"
                ;;
                7|07)
                clear && printf '\033[3J'
                systemctl restart haproxy >/dev/null 2>&1
                _restart_msg "HAProxy Service Restarted" "${BIGreen}"
                ;;
                8|08)
                clear && printf '\033[3J'
                if systemctl is-active --quiet slowdns.service 2>/dev/null; then
                    systemctl restart slowdns.service >/dev/null 2>&1
                    _restart_msg "SlowDNS Service Restarted" "${BIGreen}"
                else
                    _restart_msg "SlowDNS Service is Not Active" "${BIRed}"
                fi
                ;;
                x|X)
                clear && printf '\033[3J'
                menu
                ;;
        esac
echo ""
read -n 1 -s -r -p " Press any key to back on menu"

menu
