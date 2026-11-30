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
export ORANGE='\033[0;33m'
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

# // Validate Result ( 1 )
touch
clear && printf '\033[3J'
function _trgo_ui_box_header() {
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

function _trgo_ui_box_footer() {
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
}

function _trgo_ui_divider() {
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
}

function deltrgo(){
clear && printf '\033[3J'
NUMBER_OF_CLIENTS=$(grep -c -E "^### " "/etc/trojan-go/akun.conf")
	if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
		echo ""
		echo -e " ${BIRed}You have no existing clients!${NC}"
		exit 1
	fi

	_trgo_ui_box_header "DELETE TROJAN GO"
	echo -e " ${BIYellow}Select the existing client you want to remove${NC}"
	echo -e " ${BIYellow}Press CTRL+C to return${NC}"
	_trgo_ui_divider
	echo -e " ${BIYellow}    No  Expired   User${NC}"
	grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 2-3 | nl -s ') '
	_trgo_ui_box_footer
	until [[ ${CLIENT_NUMBER} -ge 1 && ${CLIENT_NUMBER} -le ${NUMBER_OF_CLIENTS} ]]; do
		if [[ ${CLIENT_NUMBER} == '1' ]]; then
			read -rp " Select one client [1]: " CLIENT_NUMBER
		else
			read -rp " Select one client [1-${NUMBER_OF_CLIENTS}]: " CLIENT_NUMBER
		fi
	done
CLIENT_NAME=$(grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 2-3 | sed -n "${CLIENT_NUMBER}"p)
user=$(grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 2 | sed -n "${CLIENT_NUMBER}"p)
exp=$(grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 3 | sed -n "${CLIENT_NUMBER}"p)
sed -i "/^### $user $exp/d" /etc/trojan-go/akun.conf
sed -i '/^,"'"$user"'"$/d' /etc/trojan-go/config.json
systemctl restart trojan-go.service
service cron restart
clear && printf '\033[3J'
_trgo_ui_box_header "TROJAN GO DELETED"
echo ""
echo -e " ${BIYellow}Username : ${BIWhite}$user${NC}"
echo -e " ${BIYellow}Expired  : ${BIGreen}$exp${NC}"
echo ""
_trgo_ui_box_footer
read -n 1 -s -r -p " Press any key to back on menu"

menu
}
function cektrgo(){
clear && printf '\033[3J'
echo -n > /tmp/other.txt
data=( `cat /etc/trojan-go/akun.conf | grep '^###' | cut -d ' ' -f 2`);
_trgo_ui_box_header "TROJAN-GO USER LOGIN"
for akun in "${data[@]}"
do
if [[ -z "$akun" ]]; then
akun="tidakada"
fi
echo -n > /tmp/iptrojango.txt
data2=( `netstat -anp | grep ESTABLISHED | grep tcp6 | grep trojan-go | awk '{print $5}' | cut -d: -f1 | sort | uniq`);
for ip in "${data2[@]}"
do
jum=$(cat /var/log/trojan-go/trojan-go.log | grep -w $akun | awk '{print $3}' | cut -d: -f1 | grep -w $ip | sort | uniq)
if [[ "$jum" = "$ip" ]]; then
echo "$jum" >> /tmp/iptrojango.txt
else
echo "$ip" >> /tmp/other.txt
fi
jum2=$(cat /tmp/iptrojango.txt)
sed -i "/$jum2/d" /tmp/other.txt > /dev/null 2>&1
done
jum=$(cat /tmp/iptrojango.txt)
if [[ -z "$jum" ]]; then
echo > /dev/null
else
jum2=$(cat /tmp/iptrojango.txt | nl)
echo -e " ${BIYellow}user : ${BIGreen}$akun${NC}"
echo -e "${BIWhite}$jum2${NC}"
_trgo_ui_divider
fi
rm -rf /tmp/iptrojango.txt
done
oth=$(cat /tmp/other.txt | sort | uniq | nl)
echo -e " ${BIYellow}other :${NC}"
echo -e "${BIWhite}$oth${NC}"
_trgo_ui_box_footer
rm -rf /tmp/other.txt
read -n 1 -s -r -p " Press any key to back on menu"

menu
}
function renewtrgo(){
clear && printf '\033[3J'
NUMBER_OF_CLIENTS=$(grep -c -E "^### " "/etc/trojan-go/akun.conf")
	if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
		clear && printf '\033[3J'
		echo ""
		echo -e " ${BIRed}You have no existing clients!${NC}"
		exit 1
	fi

	clear && printf '\033[3J'
	_trgo_ui_box_header "RENEW TROJAN GO"
	echo -e " ${BIYellow}Select the existing client you want to renew${NC}"
	echo -e " ${BIYellow}Press CTRL+C to return${NC}"
	_trgo_ui_divider
	grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 2-3 | nl -s ') '
	_trgo_ui_box_footer
	until [[ ${CLIENT_NUMBER} -ge 1 && ${CLIENT_NUMBER} -le ${NUMBER_OF_CLIENTS} ]]; do
		if [[ ${CLIENT_NUMBER} == '1' ]]; then
			read -rp " Select one client [1]: " CLIENT_NUMBER
		else
			read -rp " Select one client [1-${NUMBER_OF_CLIENTS}]: " CLIENT_NUMBER
		fi
	done
read -p " Expired (Days) : " masaaktif
user=$(grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 2 | sed -n "${CLIENT_NUMBER}"p)
exp=$(grep -E "^### " "/etc/trojan-go/akun.conf" | cut -d ' ' -f 3 | sed -n "${CLIENT_NUMBER}"p)
now=$(date +%Y-%m-%d)
d1=$(date -d "$exp" +%s)
d2=$(date -d "$now" +%s)
exp2=$(( (d1 - d2) / 86400 ))
exp3=$(($exp2 + $masaaktif))
exp4=`date -d "$exp3 days" +"%Y-%m-%d"`
sed -i "s/### $user $exp/### $user $exp4/g" /etc/trojan-go/akun.conf
clear && printf '\033[3J'
_trgo_ui_box_header "TROJAN GO RENEWED"
echo ""
echo -e " ${BIYellow}Username : ${BIWhite}$user${NC}"
echo -e " ${BIYellow}Expired  : ${BIGreen}$exp4${NC}"
echo ""
_trgo_ui_box_footer
read -n 1 -s -r -p " Press any key to back on menu"

menu
}
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> TROJAN GO MENU <${NC}                    ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Create Account Trojan Go                          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Renew Account Trojan Go                           ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Delete Account Trojan Go                          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Check User Login Trojan Go                        ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select menu : " opt
echo -e ""
case $opt in
1|01) clear && printf '\033[3J' ; add-trgo ;;
#2) clear && printf '\033[3J' ; trialtrojango ;;
2|02) clear && printf '\033[3J' ; renewtrgo ;;
3|03) clear && printf '\033[3J' ; deltrgo ;;
4|04) clear && printf '\033[3J' ; cektrgo ;;
0) clear && printf '\033[3J' ; menu ;;
x|X) exit ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu ;;
esac
