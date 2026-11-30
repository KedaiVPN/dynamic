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

# SlowDNS account metadata is optional and only appears while the service is active.
if [[ -r /usr/lib/slowdns-config.sh ]]; then
    # shellcheck disable=SC1091
    source /usr/lib/slowdns-config.sh
    slowdns_load_config
fi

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
cekray=`cat /root/log-install.txt | grep -ow "XRAY" | sort | uniq`
if [ "$cekray" = "XRAY" ]; then
domen=`cat /etc/xray/domain`
else
domen=`cat /etc/v2ray/domain`
fi
portsshws=`cat /root/log-install.txt | grep -w "SSH Websocket" | cut -d: -f2 | awk '{print $1}'`
wsssl=`cat /root/log-install.txt | grep -w "SSH SSL Websocket" | cut -d: -f2 | awk '{print $1}'`

echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> ADD SSH ACCOUNT <${NC}                   ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
read -p "Username : " Login
read -p "Password : " Pass
read -p "Limit login (1/2/3): " limitlogin
read -p "Expired (hari): " masaaktif

IP=$(curl -sS ifconfig.me);
IP=$(curl -s ipinfo.io/ip )
IP=$(curl -sS ipv4.icanhazip.com)
IP=$(curl -sS ifconfig.me )
ossl=`cat /root/log-install.txt | grep -w "OpenVPN" | cut -f2 -d: | awk '{print $6}'`
opensh=`cat /root/log-install.txt | grep -w "OpenSSH" | cut -f2 -d: | awk '{print $1}'`
db=`cat /root/log-install.txt | grep -w "Dropbear" | cut -f2 -d: | awk '{print $1,$2}'`
ssl="$(cat /root/log-install.txt | grep -w "Stunnel5" | cut -d: -f2)"
sqd="$(cat /root/log-install.txt | grep -w "Squid" | cut -d: -f2)"
ovpn="$(netstat -nlpt | grep -i openvpn | grep -i 0.0.0.0 | awk '{print $4}' | cut -d: -f2)"
ovpn2="$(netstat -nlpu | grep -i openvpn | grep -i 0.0.0.0 | awk '{print $4}' | cut -d: -f2)"
#nameserver=$(cat /root/nsdomain)
#pubkey=$(cat /etc/slowdns/server.pub)

OhpSSH=`cat /root/log-install.txt | grep -w "OHP SSH" | cut -d: -f2 | awk '{print $1}'`
OhpDB=`cat /root/log-install.txt | grep -w "OHP DBear" | cut -d: -f2 | awk '{print $1}'`
OhpOVPN=`cat /root/log-install.txt | grep -w "OHP OpenVPN" | cut -d: -f2 | awk '{print $1}'`

sleep 1
clear && printf '\033[3J'
useradd -e `date -d "$masaaktif days" +"%Y-%m-%d"` -s /bin/false -M $Login
exp="$(chage -l $Login | grep "Account expires" | awk -F": " '{print $2}')"
echo -e "$Pass\n$Pass\n"|passwd $Login &> /dev/null

# Add to expiry database
now_timestamp=$(date +%s)
expiry_seconds=$((masaaktif * 86400))
expiry_timestamp=$((now_timestamp + expiry_seconds))
echo "$Login ssh $expiry_timestamp" >> /etc/expired-users.db

limit_file="/etc/ssh/limit-user.conf"
if [ -z "$limitlogin" ]; then
	limitlogin=1
fi
mkdir -p /etc/ssh
if [ -f "$limit_file" ]; then
	awk -v user="$Login" '$1!=user' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
fi
echo "$Login $limitlogin" >> "$limit_file"
PID=`ps -ef |grep -v grep | grep sshws |awk '{print $2}'`

cat > /home/vps/public_html/ssh-$Login.txt <<-END
====================================================================
             P R O J E C T  O F  K E D A I  S S H
                       [Freedom Internet]
====================================================================
            https://monitoring.kedaivpn.my.id
====================================================================
              Format SSH OVPN Account
====================================================================

====================================================================
        SSH Account       
====================================================================
Username : $Login
Password : $Pass
Expired On : $exp
====================================================================
IP Address : $IP
Host : $domen
OpenSSH : $opensh
Dropbear : $db
SSH-WS : $portsshws
SSH-SSL-WS : $wsssl
SSL/TLS : $ssl
UDPGW : 7100-7300
====================================================================
Payload WSS: GET wss://BUG.COM/ HTTP/1.1[crlf]Host: $domain[crlf]Upgrade: websocket[crlf][crlf] 
====================================================================

END

expe1=`date -d "$masaaktif days" +"%b %d, %Y"`
expe2=`date -d "$masaaktif days" +"%d %b %Y"`

if [[ ! -z "${PID}" ]]; then
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ║                      ${BIWhite}${UWhite}> SSH ACCOUNT <${NC}                     ${BIRed}║${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Username   : ${BIWhite}$Login${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Password   : ${BIWhite}$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Expired On : ${BIGreen}$expe1${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Host       : ${BIWhite}$domen${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH-WS     : ${BICyan}$portsshws${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH-SSL-WS : ${BICyan}$wsssl${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSL/TLS    : ${BICyan}$ssl${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}UDPGW      : ${BICyan}7100-7300${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH TLS    : ${BICyan}$domen:$wsssl@$Login:$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH NO TLS : ${BICyan}$domen:$portsshws@$Login:$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}UDP        : ${BICyan}$domen:1-65535@$Login:$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Limit IP   : ${BICyan}${limitlogin} device${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Expired On : ${BIGreen}$expe2${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}" | tee -a /etc/log-create-user.log

else

echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ║                      ${BIWhite}${UWhite}> SSH ACCOUNT <${NC}                     ${BIRed}║${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Username   : ${BIWhite}$Login${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Password   : ${BIWhite}$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Expired On : ${BIGreen}$expe1${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Host       : ${BIWhite}$domen${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH-WS     : ${BICyan}$portsshws${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH-SSL-WS : ${BICyan}$wsssl${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSL/TLS    : ${BICyan}$ssl${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}UDPGW      : ${BICyan}7100-7300${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH TLS    : ${BICyan}$domen:$wsssl@$Login:$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}SSH NO TLS : ${BICyan}$domen:$portsshws@$Login:$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}UDP        : ${BICyan}$domen:1-65535@$Login:$Pass${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Limit IP   : ${BICyan}${limitlogin} device${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Expired On : ${BIGreen}$expe2${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}" | tee -a /etc/log-create-user.log
fi
echo "" | tee -a /etc/log-create-user.log
read -n 1 -s -r -p " Press any key to back on menu"
menu
