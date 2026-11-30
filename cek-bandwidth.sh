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

# // Validate Result ( 1 )
touch

red='\e[1;31m'
green='\e[0;32m'
NC='\e[0m'
cyan='\x1b[96m'
white='\x1b[37m'
bold='\033[1m'
off='\x1b[m'

clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> BANDWIDTH MONITOR <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} View Total Bandwidth Remaining                    ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Usage Table Every 5 Minutes                       ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Hourly Usage Table                                ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Daily Usage Table                                 ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}05${BIRed}]${BIWhite} Monthly Usage Table                               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}06${BIRed}]${BIWhite} Annual Usage Table                                ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}07${BIRed}]${BIWhite} Highest Usage Table                               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}08${BIRed}]${BIWhite} Hourly Usage Statistics                           ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}09${BIRed}]${BIWhite} View Current Active Usage                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}10${BIRed}]${BIWhite} View Current Active Usage Traffic [5s]            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Back To Menu                                      ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select menu : " noo
echo ""

_bw_header() {
    local title="> $1 <"
    local pad=$((58 - ${#title}))
    local left=$((pad / 2))
    local right=$((pad - left))
    clear && printf '\033[3J'
    echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
    printf "${BIRed} ║%*s${BIWhite}${UWhite}%s${NC}%*s${BIRed}║${NC}\n" "$left" "" "$title" "$right" ""
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
}

case $noo in
1|01)
_bw_header "TOTAL SERVER BANDWIDTH REMAINING"
vnstat
;;

2|02)
_bw_header "BANDWIDTH USAGE EVERY 5 MINUTES"
vnstat -5
;;

3|03)
_bw_header "HOURLY BANDWIDTH USAGE"
vnstat -h
;;

4|04)
_bw_header "DAILY BANDWIDTH USAGE"
vnstat -d
;;

5|05)
_bw_header "MONTHLY BANDWIDTH USAGE"
vnstat -m
;;

6|06)
_bw_header "ANNUAL BANDWIDTH USAGE"
vnstat -y
;;

7|07)
_bw_header "HIGHEST BANDWIDTH USAGE"
vnstat -t
;;

8|08)
_bw_header "HOURLY USED BANDWIDTH GRAPH"
vnstat -hg
;;

9|09)
_bw_header "LIVE CURRENT BANDWIDTH USAGE"
echo -e " ${BIYellow}CTRL+C Untuk Berhenti!${NC}"
echo ""
vnstat -l
;;

10)
_bw_header "LIVE TRAFFIC USING BANDWIDTH"
vnstat -tr
;;

x|X)
sleep 1
menu
;;

*)
sleep 1
echo -e " ${BIRed}Nomor Yang Anda Masukkan Salah!${NC}"
;;
esac
echo ""
echo -e "${BIRed} ════════════════════════════════════════════════════════════${NC}"
read -n 1 -s -r -p " Press any key to back on menu"

menu
