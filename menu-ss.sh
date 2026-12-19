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
green() { echo -e "\\033[32;1m${*}\\033[0m"; }
red() { echo -e "\\033[31;1m${*}\\033[0m"; }

# // Export Color & Information
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export PURPLE='\033[0;35m'
export CYAN='\033[0;36m'
export LIGHT='\033[0;37m'
export NC='\033[0m'

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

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

function _ss_ui_box_header() {
    local title="$1"
    local inner=58
    local label="> ${title} <"
    local len=${#label}
    local left=$(( (inner - len) / 2 ))
    local right=$(( inner - len - left ))
    echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
    printf "${BIRed} ║%*s${BIWhite}${UWhite}%s${NC}%*s${BIRed}║${NC}\n" "$left" "" "$label" "$right" ""
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
}

function _ss_ui_box_footer() {
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
}

function _ss_ui_divider() {
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
}

function cekws() {
clear && printf '\033[3J'
echo -n > /tmp/other.txt
data=( `cat /etc/xray/config.json | grep '###' | cut -d ' ' -f 2 | sort | uniq`);
_ss_ui_box_header "XRAY USER LOGIN"
for akun in "${data[@]}"
do
if [[ -z "$akun" ]]; then
akun="tidakada"
fi
echo -n > /tmp/ipxray.txt
data2=( `cat /var/log/xray/access.log | tail -n 500 | cut -d " " -f 3 | sed 's/tcp://g' | cut -d ":" -f 1 | sort | uniq`);
for ip in "${data2[@]}"
do
jum=$(cat /var/log/xray/access.log | grep -w "$akun" | tail -n 500 | cut -d " " -f 3 | sed 's/tcp://g' | cut -d ":" -f 1 | grep -w "$ip" | sort | uniq)
if [[ "$jum" = "$ip" ]]; then
echo "$jum" >> /tmp/ipxray.txt
else
echo "$ip" >> /tmp/other.txt
fi
jum2=$(cat /tmp/ipxray.txt)
sed -i "/$jum2/d" /tmp/other.txt > /dev/null 2>&1
done
jum=$(cat /tmp/ipxray.txt)
if [[ -z "$jum" ]]; then
echo > /dev/null
else
jum2=$(cat /tmp/ipxray.txt | nl)
lastlogin=$(cat /var/log/xray/access.log | grep -w "$akun" | tail -n 500 | cut -d " " -f 2 | tail -1)
echo -e " ${BIYellow}User       : ${BIGreen}${akun}${NC}"
echo -e " ${BIYellow}Online Jam : ${BICyan}${lastlogin} wib${NC}"
echo -e "${BIWhite}$jum2${NC}"
_ss_ui_divider
fi
rm -rf /tmp/ipxray.txt
done
rm -rf /tmp/other.txt
_ss_ui_box_footer
echo ""
read -n 1 -s -r -p " Press any key to back on menu"
menu-ss
}
function renewws(){
clear && printf '\033[3J'
NUMBER_OF_CLIENTS=$(grep -c -E "^### " "/etc/xray/config.json")
	if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
		clear && printf '\033[3J'
        _ss_ui_box_header "RENEW SHADOWSOCKS"
		echo ""
		echo -e " ${BIRed}You have no existing clients!${NC}"
		echo ""
		_ss_ui_box_footer
        echo ""
        read -n 1 -s -r -p " Press any key to back on menu"
        menu-ss
	fi

	clear && printf '\033[3J'
	_ss_ui_box_header "RENEW SHADOWSOCKS"
    echo ""
  	grep -E "^### " "/etc/xray/config.json" | cut -d ' ' -f 2-3 | column -t | sort | uniq
    echo ""
    echo -e " ${BIYellow}Tap enter to go back${NC}"
    _ss_ui_box_footer
	read -rp " Input Username : " user
    if [ -z $user ]; then
    menu-ss
    else
    read -p " Expired (days): " masaaktif
    exp=$(grep -wE "^### $user" "/etc/xray/config.json" | cut -d ' ' -f 3 | sort | uniq)
    now=$(date +%Y-%m-%d)
    d1=$(date -d "$exp" +%s)
    d2=$(date -d "$now" +%s)
    exp2=$(( (d1 - d2) / 86400 ))
    exp3=$(($exp2 + $masaaktif))
    exp4=`date -d "$exp3 days" +"%Y-%m-%d"`
    sed -i "/### $user/c\### $user $exp4" /etc/xray/config.json
    if declare -F xray_sync_renew >/dev/null 2>&1; then
        xray_sync_renew ssws "$user" "" "0"
    else
        systemctl restart xray > /dev/null 2>&1
    fi
    clear && printf '\033[3J'
    _ss_ui_box_header "SHADOWSOCKS RENEWED"
    echo ""
    echo -e " ${BIYellow}Client Name : ${BIWhite}$user${NC}"
    echo -e " ${BIYellow}Expired On  : ${BIGreen}$exp4${NC}"
    echo ""
    _ss_ui_box_footer
    echo ""
    read -n 1 -s -r -p " Press any key to back on menu"
    menu-ss
  fi
}
function delws() {
clear && printf '\033[3J'
NUMBER_OF_CLIENTS=$(grep -c -E "^#sswg " "/etc/xray/config.json")
	if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
		echo ""
		echo -e " ${BIRed}You have no existing clients!${NC}"
		exit 1
	fi

	clear && printf '\033[3J'
	_ss_ui_box_header "DELETE SHADOWSOCKS"
	echo -e " ${BIYellow}Select the existing client you want to remove${NC}"
	echo -e " ${BIYellow}Press CTRL+C to return${NC}"
	_ss_ui_divider
	echo -e " ${BIYellow}    No  Expired   User${NC}"
	grep -E "^#sswg " "/etc/xray/config.json" | cut -d ' ' -f 2-3 | nl -s ') '
	_ss_ui_box_footer
	until [[ ${CLIENT_NUMBER} -ge 1 && ${CLIENT_NUMBER} -le ${NUMBER_OF_CLIENTS} ]]; do
		if [[ ${CLIENT_NUMBER} == '1' ]]; then
			read -rp " Select one client [1]: " CLIENT_NUMBER
		else
			read -rp " Select one client [1-${NUMBER_OF_CLIENTS}]: " CLIENT_NUMBER
		fi
	done
user=$(grep -E "^#sswg " "/etc/xray/config.json" | cut -d ' ' -f 2 | sed -n "${CLIENT_NUMBER}"p)
exp=$(grep -E "^#sswg " "/etc/xray/config.json" | cut -d ' ' -f 3 | sed -n "${CLIENT_NUMBER}"p)
sed -i "/^#sswg $user $exp/,/^},{/d" /etc/xray/config.json
sed -i "/^#ssw $user $exp/,/^},{/d" /etc/xray/config.json
rm -f /etc/xray/vmess-$user-tls.json /etc/xray/vmess-$user-nontls.json
sed -i "/^$user ssws /d" /etc/expired-users.db 2>/dev/null
if declare -F xray_sync_user_remove >/dev/null 2>&1; then
    xray_sync_user_remove ssws "$user"
else
    systemctl restart xray.service
fi
clear && printf '\033[3J'
_ss_ui_box_header "SHADOWSOCKS DELETED"
echo ""
echo -e " ${BIYellow}Username  : ${BIWhite}$user${NC}"
echo -e " ${BIYellow}Expired   : ${BIGreen}$exp${NC}"
echo ""
_ss_ui_box_footer
    echo ""
    read -n 1 -s -r -p " Press any key to back on menu"
    
    menu-ss
}
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> SHADOWSOCK MENU <${NC}                    ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Add Account Sodosok                               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Delete Account Sodosok                            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Renew Account Sodosok                             ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Check User XRAY                                   ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select menu : " opt
echo -e ""
case $opt in
1|01) clear && printf '\033[3J' ; add-ssws ;;
2|02) clear && printf '\033[3J' ; delws ;;
3|03) clear && printf '\033[3J' ; renewws;;
4|04) clear && printf '\033[3J' ; cekws ;;
0|x|X|"") clear && printf '\033[3J' ; menu ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu-ss ;;
esac
