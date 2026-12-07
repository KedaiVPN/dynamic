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

tls="$(cat ~/log-install.txt | grep -w "Vmess TLS" | cut -d: -f2|sed 's/ //g')"
none="$(cat ~/log-install.txt | grep -w "Vmess None TLS" | cut -d: -f2|sed 's/ //g')"
until [[ $user =~ ^[a-zA-Z0-9_]+$ && ${CLIENT_EXISTS} == '0' ]]; do
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                  ${BIWhite}${UWhite}> ADD XRAY VMESS ACCOUNT <${NC}               ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"

		read -rp " User : " -e user
		CLIENT_EXISTS=$(grep -w $user /etc/xray/config.json | wc -l)

		if [[ ${CLIENT_EXISTS} == '1' ]]; then
clear && printf '\033[3J'
            echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
            echo -e "${BIRed} ║                  ${BIWhite}${UWhite}> ADD XRAY VMESS ACCOUNT <${NC}               ${BIRed}║${NC}"
            echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
			echo ""
			echo -e " ${BIRed}A client with the specified name was already created, please choose another name.${NC}"
			echo ""
			echo -e "${BIRed} ════════════════════════════════════════════════════════════${NC}"
			read -n 1 -s -r -p " Press any key to back on menu"
menu
		fi
	done

uuid=$(cat /proc/sys/kernel/random/uuid)
limit_dir="/etc/xray/limit"
limit_file="${limit_dir}/vmess"
lock_file="${limit_dir}/lock-vmess"
ip_limit_file="${limit_dir}/ip-vmess"
iplock_file="${limit_dir}/iplock-vmess"
lastunlock_file="${limit_dir}/lastunlock-vmess"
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
echo "$user vmess $expiry_timestamp" >> /etc/expired-users.db

sed -i '/#vmess$/a\#vms '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i '/#vmessworry$/a\### '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i '/#vmesskuota$/a\### '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i "/^$user /d" "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file" "${limit_dir}/warn-vmess" 2>/dev/null || true
echo "$user $uuid $exp $quota 0" >> "$limit_file"
echo "$user $iplimit" >> "$ip_limit_file"
asu=`cat<<EOF
      {
      "v": "2",
      "ps": "VMESS_TLS_${user}",
      "add": "${domain}",
      "port": "443",
      "id": "${uuid}",
      "aid": "0",
      "net": "ws",
      "path": "${VMESS_WS_PATH}",
      "type": "none",
      "host": "${domain}",
      "tls": "tls"
}
EOF`
ask=`cat<<EOF
      {
      "v": "2",
      "ps": "VMESS_NTLS_${user}",
      "add": "${domain}",
      "port": "80",
      "id": "${uuid}",
      "aid": "0",
      "net": "ws",
      "path": "${VMESS_WS_PATH}",
      "type": "none",
      "host": "${domain}",
      "tls": "none"
}
EOF`
asi=`cat<<EOF
      {
      "v": "2",
      "ps": "${user}",
      "add": "${domain}",
      "port": "80",
      "id": "${uuid}",
      "aid": "0",
      "net": "ws",
      "path": "/worryfree",
      "type": "none",
      "host": "${domain}",
      "tls": "none"
}
EOF`
aso=`cat<<EOF
      {
      "v": "2",
      "ps": "${user}",
      "add": "${domain}",
      "port": "80",
      "id": "${uuid}",
      "aid": "0",
      "net": "ws",
      "path": "/kuota-habis",
      "type": "none",
      "host": "bug.com",
      "tls": "none"
}
EOF`
grpc=`cat<<EOF
      {
      "v": "2",
      "ps": "VMESS_GRPC_${user}",
      "add": "${domain}",
      "port": "443",
      "id": "${uuid}",
      "aid": "0",
      "net": "grpc",
      "path": "vmess-grpc",
      "type": "none",
      "host": "${domain}",
      "tls": "tls"
}
EOF`
ama=`cat<<EOF
      {
      "v": "2",
      "ps": "${user}",
      "add": "${domain}",
      "port": "443",
      "id": "${uuid}",
      "aid": "0",
      "net": "ws",
      "path": "/worryfree",
      "type": "none",
      "host": "bug.com",
      "tls": "tls"
}
EOF`
ami=`cat<<EOF
      {
      "v": "2",
      "ps": "${user}",
      "add": "${domain}",
      "port": "443",
      "id": "${uuid}",
      "aid": "0",
      "net": "ws",
      "path": "/kuota-habis",
      "type": "none",
      "host": "bug.com",
      "tls": "tls"
}
EOF`
vmess_base641=$( base64 -w 0 <<< $vmess_json1)
vmess_base642=$( base64 -w 0 <<< $vmess_json2)
vmess_base643=$( base64 -w 0 <<< $vmess_json3)
vmess_base644=$( base64 -w 0 <<< $vmess_json4)
vmess_base645=$( base64 -w 0 <<< $vmess_json5)
vmess_base646=$( base64 -w 0 <<< $vmess_json6)
vmess_base647=$( base64 -w 0 <<< $vmess_json7)
vmesslink1="vmess://$(echo $asu | base64 -w 0)"
vmesslink2="vmess://$(echo $ask | base64 -w 0)"
vmesslink3="vmess://$(echo $asi | base64 -w 0)"
vmesslink4="vmess://$(echo $aso | base64 -w 0)"
vmesslink5="vmess://$(echo $grpc | base64 -w 0)"
vmesslink6="vmess://$(echo $ama | base64 -w 0)"
vmesslink7="vmess://$(echo $ami | base64 -w 0)"
cat > /home/vps/public_html/vmess-$user.txt <<-END
====================================================================
             P R O J E C T  O F  K E D A I  S S H
                       [Freedom Internet]
====================================================================
        https://monitoring.kedaivpn.my.id
====================================================================
              Format Vmess WS/GRPC - BBv2
====================================================================

_______________________________________________________
              Link Vmess Account
_______________________________________________________
Link TLS : vmess://$(echo $asu | base64 -w 0)
_______________________________________________________
Link none TLS : vmess://$(echo $ask | base64 -w 0)
_______________________________________________________
Link GRPC : vmess://$(echo $grpc | base64 -w 0)
_______________________________________________________
Expired On : $exp

END
if declare -F xray_sync_user_add >/dev/null 2>&1; then
    xray_sync_user_add vmess "$user" "$uuid"
else
    systemctl restart xray > /dev/null 2>&1
fi
service cron restart > /dev/null 2>&1
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> XRAY VMESS ACCOUNT <${NC}                 ${BIRed}║${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Remarks         : ${BIWhite}${user}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Domain          : ${BIWhite}${domain}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Port TLS        : ${BICyan}${tls}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Port none TLS   : ${BICyan}${none}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Port GRPC       : ${BICyan}${tls}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}ID              : ${BIWhite}${uuid}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}alterId         : ${BICyan}0${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Security        : ${BIWhite}auto${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Limit Bandwidth : ${BICyan}${quota} GB${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Limit IP        : ${BICyan}${iplimit}${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Network         : ${BIWhite}ws/grpc${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Path : ${VMESS_WS_PATH}${NC}" | tee -a /etc/log-create-user.log
#echo -e "Path : /worryfree" | tee -a /etc/log-create-user.log
#echo -e "Path : /kuota-habis" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}ServiceName     : ${BIWhite}vmess-grpc${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link TLS        :${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BICyan}${vmesslink1}${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link none TLS   :${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BICyan}${vmesslink2}${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link GRPC       :${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BICyan}${vmesslink5}${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Link Vmess Config : ${BICyan}http://${domain}:81/vmess-$user.txt${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}" | tee -a /etc/log-create-user.log
echo -e " ${BIYellow}Expired On      : ${BIGreen}$exp${NC}" | tee -a /etc/log-create-user.log
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}" | tee -a /etc/log-create-user.log
echo "" | tee -a /etc/log-create-user.log
rm /etc/xray/$user-tls.json > /dev/null 2>&1
rm /etc/xray/$user-none.json > /dev/null 2>&1
read -n 1 -s -r -p " Press any key to back on menu"

menu
