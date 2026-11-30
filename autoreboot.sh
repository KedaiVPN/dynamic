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



red='\e[1;31m'
green='\e[0;32m'
NC='\e[0m'
MYIP=$(wget -qO- icanhazip.com);
echo "Checking VPS"
clear && printf '\033[3J'
if [ ! -e /usr/bin/reboot ]; then
echo '#!/bin/bash' > /usr/bin/reboot
echo 'tanggal=$(date +"%m-%d-%Y")' >> /usr/bin/reboot
echo 'waktu=$(date +"%T")' >> /usr/bin/reboot
echo 'echo "Server successfully rebooted on the date of $tanggal hit $waktu." >> /root/log-reboot.txt' >> /usr/bin/reboot
echo '/sbin/shutdown -r now' >> /usr/bin/reboot
chmod +x /usr/bin/reboot
fi

echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> AUTO REBOOT MENU <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Auto Reboot 30 Minutes                            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Auto Reboot 1 Hour                                ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Auto Reboot 12 Hours                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Auto Reboot 24 Hours                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}05${BIRed}]${BIWhite} Auto Reboot 1 Week                                ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}06${BIRed}]${BIWhite} Auto Reboot 1 Month                               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}07${BIRed}]${BIWhite} Turn Off Auto Reboot                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Back To Menu                                      ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Please Input Number [1-7 or x] : " autoreboot
echo -e ""
case $autoreboot in
1|01)
echo "*/30 * * * * root /usr/bin/reboot" > /etc/cron.d/auto_reboot && chmod +x /etc/cron.d/auto_reboot
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIGreen}ON${NC}                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot Every : ${BICyan}30 Minutes${NC}                           ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
2|02)
echo "0 * * * * root /usr/bin/reboot" > /etc/cron.d/auto_reboot && chmod +x /etc/cron.d/auto_reboot
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIGreen}ON${NC}                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot Every : ${BICyan}1 Hour${NC}                               ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
3|03)
echo "0 */12 * * * root /usr/bin/reboot" > /etc/cron.d/auto_reboot && chmod +x /etc/cron.d/auto_reboot
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIGreen}ON${NC}                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot Every : ${BICyan}12 Hours${NC}                             ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
4|04)
echo "0 0 * * * root /usr/bin/reboot" > /etc/cron.d/auto_reboot && chmod +x /etc/cron.d/auto_reboot
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIGreen}ON${NC}                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot Every : ${BICyan}24 Hours${NC}                             ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
5|05)
echo "0 0 */7 * * root /usr/bin/reboot" > /etc/cron.d/auto_reboot && chmod +x /etc/cron.d/auto_reboot
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIGreen}ON${NC}                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot Every : ${BICyan}1 Week${NC}                               ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
6|06)
echo "0 0 1 * * root /usr/bin/reboot" > /etc/cron.d/auto_reboot && chmod +x /etc/cron.d/auto_reboot
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIGreen}ON${NC}                                   ${BIRed}║${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot Every : ${BICyan}1 Month${NC}                              ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
7|07)
rm -fr /etc/cron.d/auto_reboot
sed -i '/root reboot/d' /etc/crontab
sed -i '/root \/usr\/bin\/reboot/d' /etc/crontab
echo "" > /root/log-reboot.txt
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║  ${BIYellow}AutoReboot       : ${BIRed}OFF${NC}                                  ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
service cron reload >/dev/null 2>&1
service cron restart >/dev/null 2>&1
;;
x|X)
menu
;;
*)
echo -e " ${BIRed}Please enter a correct number${NC}"
;;
esac
echo ""
read -n 1 -s -r -p " Press any key to back on menu"

menu
