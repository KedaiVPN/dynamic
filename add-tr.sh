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

. /usr/lib/xray-paths.sh
XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi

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
source /var/lib/scrz-prem/ipvps.conf
if [[ "$IP" = "" ]]; then
domain=$(cat /etc/xray/domain)
else
domain=$IP
fi
tr="$(cat ~/log-install.txt | grep -w "Trojan WS " | cut -d: -f2|sed 's/ //g' | tr -d '\r' | awk 'NR==1')"
until [[ $user =~ ^[a-zA-Z0-9_]+$ && ${user_EXISTS} == '0' ]]; do
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> ADD TROJAN ACCOUNT <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"

		read -rp " User : " -e user
		user_EXISTS=$(grep -w $user /etc/xray/config.json | wc -l)
		
		if [[ ${user_EXISTS} == '1' ]]; then
clear && printf '\033[3J'
		echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
		echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> ADD TROJAN ACCOUNT <${NC}                  ${BIRed}║${NC}"
		echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
			echo ""
			echo -e " ${BIRed}A client with the specified name was already created, please choose another name.${NC}"
			echo ""
			echo -e "${BIRed} ════════════════════════════════════════════════════════════${NC}"
			read -n 1 -s -r -p " Press any key to back on menu"
			trojan-menu
		fi
	done

uuid=$(cat /proc/sys/kernel/random/uuid)
limit_dir="/etc/xray/limit"
limit_file="${limit_dir}/trojan"
lock_file="${limit_dir}/lock-trojan"
ip_limit_file="${limit_dir}/ip-trojan"
iplock_file="${limit_dir}/iplock-trojan"
lastunlock_file="${limit_dir}/lastunlock-trojan"
mkdir -p "$limit_dir"
touch "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file"
until [[ $quota =~ ^[0-9]+$ && $quota -gt 0 ]]; do
read -p "Limit Bandwidth (GB): " quota
done
until [[ $iplimit =~ ^[0-9]+$ ]]; do
read -p "Limit IP (0 = Unlimited): " iplimit
done
read -p "Expired (days): " masaaktif
exp=`date -d "$masaaktif days" +"%Y-%m-%d"`

# Add to expiry database
now_timestamp=$(date +%s)
expiry_seconds=$((masaaktif * 86400))
expiry_timestamp=$((now_timestamp + expiry_seconds))
echo "$user trojan $expiry_timestamp" >> /etc/expired-users.db

sed -i '/#trojanws$/a\#tr '"$user $exp"'\
},{"password": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
sed -i '/#trojangrpc$/a\#trg '"$user $exp"'\
},{"password": "'""$uuid""'","email": "'""$user""'"' /etc/xray/config.json
sed -i "/^$user /d" "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file"
echo "$user $uuid $exp $quota 0" >> "$limit_file"
echo "$user $iplimit" >> "$ip_limit_file"

if declare -F xray_sync_user_add >/dev/null 2>&1; then
    xray_sync_user_add trojan "$user" "$uuid"
else
    systemctl restart xray
fi
cat > /home/vps/public_html/trojan-$user.txt <<-END
====================================================================
             P R O J E C T  O F  K E D A I  S S H
                       [Freedom Internet]
====================================================================
        https://monitoring.kedaivpn.my.id
====================================================================
              Format Trojan WS/GO/GRPC - BBv2
====================================================================

_______________________________________________________
              Link Trojan Account
_______________________________________________________
Link WS : trojan://${uuid}@${domain}:${tr}?path=${TROJAN_WS_PATH_ENCODED}&security=tls&host=${domain}&type=ws&sni=${domain}#TROJAN_WS_${user}
_______________________________________________________
Link GO : trojan-go://${uuid}@${domain}:${tr}?path=${TROJAN_WS_PATH_ENCODED}&security=tls&host=${domain}&type=ws&sni=${domain}#TROJANGO_${user}
_______________________________________________________
Link GRPC : trojan://${uuid}@${domain}:${tr}?mode=gun&security=tls&type=grpc&serviceName=trojan-grpc&path=trojan-grpc&sni=${domain}#TROJAN_GRPC_${user}
_______________________________________________________
Expired On : $exp

END
trojanlink1="trojan://${uuid}@${domain}:${tr}?path=${TROJAN_WS_PATH_ENCODED}&security=tls&host=${domain}&type=ws&sni=${domain}#TROJAN_WS_${user}"
trojanlink2="trojan-go://${uuid}@${domain}:${tr}?path=${TROJAN_WS_PATH_ENCODED}&security=tls&host=${domain}&type=ws&sni=${domain}#TROJANGO_${user}"
trojanlink4="trojan://${uuid}@${domain}:${tr}?mode=gun&security=tls&type=grpc&serviceName=trojan-grpc&path=trojan-grpc&sni=${domain}#TROJAN_GRPC_${user}"
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> XRAY TROJAN ACCOUNT <${NC}                ${BIRed}║${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Remarks         : ${BIWhite}${user}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Host/IP         : ${BIWhite}${domain}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Port            : ${BICyan}${tr}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Key             : ${BIWhite}${uuid}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Network         : ${BIWhite}ws/grpc${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Limit Bandwidth : ${BICyan}${quota} GB${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Limit IP        : ${BICyan}${iplimit}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Path            : ${BICyan}${TROJAN_WS_PATH}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}ServiceName     : ${BIWhite}trojan-grpc${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link WS         :${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BICyan}${trojanlink1}${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link GO         :${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BICyan}${trojanlink2}${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link GRPC       :${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BICyan}${trojanlink4}${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Expired On      : ${BIGreen}$exp${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}" | tee -a /etc/log-create-user.log
echo "" | tee -a /etc/log-create-user.log
read -n 1 -s -r -p " Press any key to back on menu"

menu
