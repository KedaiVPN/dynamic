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
. /usr/lib/xray-account-detail.sh

ACCOUNT_EXPIRY_LIB="${ACCOUNT_EXPIRY_LIB:-/usr/lib/account-expiry.sh}"
if [[ ! -r "$ACCOUNT_EXPIRY_LIB" ]]; then
    ACCOUNT_EXPIRY_LIB="$(dirname "${BASH_SOURCE[0]}")/account-expiry.sh"
fi
. "$ACCOUNT_EXPIRY_LIB" || exit 1


STATUS_NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"
if [ -f "$STATUS_NOTIF_LIB" ]; then
    . "$STATUS_NOTIF_LIB"
fi

XRAY_API_LIB="${XRAY_API_LIB:-/usr/lib/xray-api.sh}"
if [[ ! -r "$XRAY_API_LIB" && -r "$(dirname "${BASH_SOURCE[0]}")/xray-api.sh" ]]; then
    XRAY_API_LIB="$(dirname "${BASH_SOURCE[0]}")/xray-api.sh"
fi
if [[ -r "$XRAY_API_LIB" ]]; then
    . "$XRAY_API_LIB"
fi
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

function cekws() {
clear && printf '\033[3J'
xray_check_user_logins vmess
echo ""
read -n 1 -s -r -p "Press any key to back on menu"
menu-vmess
}
function detailws() {
clear && printf '\033[3J'
_xray_ui_box_header "DETAIL VMESS ACCOUNT"
xray_list_accounts_table vmess
echo ""
read -rp " Input Username : " user
if [ -z "$user" ]; then
menu-vmess
fi

if xray_account_detail_lookup vmess "$user"; then
    domain=$(cat /etc/xray/domain 2>/dev/null)
    if [[ -z "$domain" ]]; then domain=$(curl -s https://ipinfo.io/ip/); fi
    tls="$(cat ~/log-install.txt | grep -w "Vmess TLS" | cut -d: -f2 | sed 's/ //g')"
    none="$(cat ~/log-install.txt | grep -w "Vmess None TLS" | cut -d: -f2 | sed 's/ //g')"
    [[ -n "$tls" ]] || tls=443
    [[ -n "$none" ]] || none=80

    json_tls="{\"v\":\"2\",\"ps\":\"VMESS_TLS_${user}\",\"add\":\"${domain}\",\"port\":\"${tls}\",\"id\":\"${DETAIL_UUID}\",\"aid\":\"0\",\"net\":\"ws\",\"path\":\"${VMESS_WS_PATH}\",\"type\":\"none\",\"host\":\"${domain}\",\"tls\":\"tls\"}"
    json_nontls="{\"v\":\"2\",\"ps\":\"VMESS_NTLS_${user}\",\"add\":\"${domain}\",\"port\":\"${none}\",\"id\":\"${DETAIL_UUID}\",\"aid\":\"0\",\"net\":\"ws\",\"path\":\"${VMESS_WS_PATH}\",\"type\":\"none\",\"host\":\"${domain}\",\"tls\":\"none\"}"
    json_grpc="{\"v\":\"2\",\"ps\":\"VMESS_GRPC_${user}\",\"add\":\"${domain}\",\"port\":\"${tls}\",\"id\":\"${DETAIL_UUID}\",\"aid\":\"0\",\"net\":\"grpc\",\"path\":\"vmess-grpc\",\"type\":\"none\",\"host\":\"${domain}\",\"tls\":\"tls\"}"
    vmess_tls_link="vmess://$(printf '%s' "$json_tls" | base64 -w 0)"
    vmess_nontls_link="vmess://$(printf '%s' "$json_nontls" | base64 -w 0)"
    vmess_grpc_link="vmess://$(printf '%s' "$json_grpc" | base64 -w 0)"

    clear && printf '\033[3J'
    local state_color="${BIGreen}"
    [[ "$DETAIL_STATE" != "active" ]] && state_color="${BIRed}"
    _xray_ui_box_header "DETAIL VMESS ACCOUNT"
    echo -e " ${BIYellow}Remarks         : ${BIWhite}${user}${NC}"
    echo -e " ${BIYellow}Domain          : ${BIWhite}${domain}${NC}"
    echo -e " ${BIYellow}Status          : ${state_color}${DETAIL_STATE}${NC}"
    echo -e " ${BIYellow}Expired On      : ${BIGreen}${DETAIL_EXP_DISPLAY}${NC}"
    echo -e " ${BIYellow}Limit Bandwidth : ${BICyan}${DETAIL_QUOTA} GB${NC}"
    echo -e " ${BIYellow}IP Limit        : ${BICyan}${DETAIL_IP_LIMIT}${NC}"
    echo -e " ${BIYellow}Path            : ${BICyan}${VMESS_WS_PATH}${NC}"
    echo -e " ${BIYellow}ServiceName     : ${BICyan}vmess-grpc${NC}"
    _xray_ui_divider
    echo -e " ${BIYellow}Link TLS        :${NC}"
    echo -e " ${BICyan}${vmess_tls_link}${NC}"
    _xray_ui_divider
    echo -e " ${BIYellow}Link none TLS   :${NC}"
    echo -e " ${BICyan}${vmess_nontls_link}${NC}"
    _xray_ui_divider
    echo -e " ${BIYellow}Link GRPC       :${NC}"
    echo -e " ${BICyan}${vmess_grpc_link}${NC}"
    _xray_ui_box_footer
else
    echo ""
    echo -e " ${BIRed}Account not found in Xray account data.${NC}"
fi
echo ""
read -n 1 -s -r -p " Press any key to back on menu"
menu-vmess
}
function renewws(){
clear && printf '\033[3J'
NUMBER_OF_CLIENTS=$(grep -c -E "^#vmsg " "/etc/xray/config.json")
	if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
		clear && printf '\033[3J'
        _xray_ui_box_header "RENEW VMESS"
		echo ""
		echo -e " ${BIRed}You have no existing clients!${NC}"
		echo ""
		_xray_ui_box_footer
        echo ""
        read -n 1 -s -r -p " Press any key to back on menu"
        menu-vmess
	fi

	clear && printf '\033[3J'
	_xray_ui_box_header "RENEW VMESS"
    echo ""
  	grep -E "^#vmsg " "/etc/xray/config.json" | cut -d ' ' -f 2-3 | nl -w2 -s '. ' | sort | uniq | while IFS= read -r _row; do
        echo -e " ${BIWhite}$_row${NC}"
    done
    echo ""
    echo -e " ${BIRed}Tap enter to go back${NC}"
    _xray_ui_box_footer
	read -rp " Input Username : " user
    if [ -z $user ]; then
    menu-vmess
    else
    read -p "Expired (days): " masaaktif
    quota=""
    until [[ $quota =~ ^[0-9]+$ && $quota -gt 0 ]]; do
        read -p "Limit Bandwidth Baru (GB): " quota
    done
    exp=$(grep -wE "^#vmsg $user" "/etc/xray/config.json" | cut -d ' ' -f 3 | sort | uniq)
    if [[ -z "$exp" ]]; then
        # Jika user tidak ada di config.json (karena sedang dilock), ambil exp dari limit/lock file
        exp=$(grep "^$user " "/etc/xray/limit/lock-vmess" 2>/dev/null | awk '{print $3}')
        if [[ -z "$exp" ]]; then
            exp=$(grep "^$user " "/etc/xray/limit/iplock-vmess" 2>/dev/null | awk '{print $3}')
        fi
        if [[ -z "$exp" ]]; then
            exp=$(grep "^$user " "/etc/xray/limit/vmess" 2>/dev/null | awk '{print $3}')
        fi
    fi
    cur_ts=$(account_expiry_lookup "$user" "vmess" "$exp") || cur_ts=0
    if ! new_exp_ts=$(account_expiry_target "$masaaktif" "$cur_ts"); then
        echo "Invalid renewal duration"; return 1
    fi
    account_expiry_fields "$new_exp_ts" || return 1
    exp4="$EXPIRY_DATE"
    exp_display="$EXPIRY_DISPLAY"
    account_expiry_store "$user" "$new_exp_ts" "vmess" || return 1
    sed -i "/#vmsg $user/c\#vmsg $user $exp4" /etc/xray/config.json
    sed -i "/#vms $user/c\#vms $user $exp4" /etc/xray/config.json
    sed -i "/^### $user /c\### $user $exp4" /etc/xray/config.json
    limit_dir="/etc/xray/limit"
    limit_file="${limit_dir}/vmess"
    lock_file="${limit_dir}/lock-vmess"
    iplock_file="${limit_dir}/iplock-vmess"
    ip_limit_file="${limit_dir}/ip-vmess"
    lastunlock_file="${limit_dir}/lastunlock-vmess"
    mkdir -p "$limit_dir"
    touch "$limit_file" "$lock_file" "$iplock_file" "$ip_limit_file" "$lastunlock_file"

    cur_ip_limit=$(xray_resolve_ip_limit vmess "$user" "$limit_dir")
    sed -i "/^$user /d" "$ip_limit_file"
    echo "$user $cur_ip_limit" >> "$ip_limit_file"

    # Check if user is locked (bandwidth or multi-login IP)
    was_locked=0
    if grep -q "^$user " "$lock_file"; then
        was_locked=1
        uuid=$(grep "^$user " "$lock_file" | awk '{print $2}')
        # Update limit file with new quota and 0 usage (and copy the locked user back to limit file)
        sed -i "/^$user /d" "$limit_file"
        echo "$user $uuid $exp4 $quota 0" >> "$limit_file"

        # Inject back to config.json
        sed -i '/#vmess$/a\#vms '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmessworry$/a\### '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmesskuota$/a\### '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json

        # Remove from lock
        sed -i "/^$user /d" "$lock_file"
        if declare -F send_account_status_notif >/dev/null 2>&1; then
            send_account_status_notif "vmess" "$user" "unlocked" "renewed" "{\"previous_lock\":\"quota\",\"new_quota_gb\":${quota}}"
        fi
    elif grep -q "^$user " "$iplock_file"; then
        was_locked=1
        uuid=$(grep "^$user " "$iplock_file" | awk '{print $2}')
        sed -i "/^$user /d" "$iplock_file" "$lastunlock_file" "${limit_dir}/warn-vmess" 2>/dev/null || true
        echo "$(date '+%Y-%m-%d %H:%M:%S') vmess $user unlocked (renewed)" >> /root/log-xray-iplock.txt
        if declare -F send_account_status_notif >/dev/null 2>&1; then
            send_account_status_notif "vmess" "$user" "unlocked" "renewed" "{\"previous_lock\":\"multi_ip\",\"new_quota_gb\":${quota}}"
        fi
        sed -i '/#vmess$/a\#vms '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmessworry$/a\### '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmesskuota$/a\### '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp4"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
        awk -v user="$user" -v e="$exp4" -v q="$quota" 'BEGIN{OFS=" "} $1==user{$3=e; $4=q; $5=0} {print}' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
    else
        # Update quota & expiry and reset usage to 0 in limit file for active users
        awk -v user="$user" -v e="$exp4" -v q="$quota" 'BEGIN{OFS=" "} $1==user{$3=e; $4=q; $5=0} {print}' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
    fi

    # Reset internal xray usage counter & hapus akumulasi lama
    /usr/local/bin/xray api stats --server=127.0.0.1:10085 --name "user>>>${user}>>>traffic>>>uplink" --reset > /dev/null 2>&1
    /usr/local/bin/xray api stats --server=127.0.0.1:10085 --name "user>>>${user}>>>traffic>>>downlink" --reset > /dev/null 2>&1
    sed -i "/^${user} /d" "/etc/xray/limit/usage-vmess" >/dev/null 2>&1

    if declare -F xray_sync_renew >/dev/null 2>&1; then
        xray_sync_renew vmess "$user" "${uuid:-}" "$was_locked"
    else
        systemctl restart xray > /dev/null 2>&1
    fi
    clear && printf '\033[3J'
    _xray_ui_box_header "VMESS ACCOUNT RENEWED"
    echo ""
    echo -e " ${BIYellow}Client Name : ${BIWhite}$user${NC}"
    echo -e " ${BIYellow}Expired On  : ${BIGreen}$exp_display${NC}"
    echo -e " ${BIYellow}Limit Baru  : ${BICyan}${quota} GB${NC}"
    echo ""
    _xray_ui_box_footer
    echo ""
    read -n 1 -s -r -p " Press any key to back on menu"
    menu-vmess
  fi
}
function delws() {
clear && printf '\033[3J'
mapfile -t del_rows < <(xray_list_deletable_accounts vmess)
NUMBER_OF_CLIENTS=${#del_rows[@]}
	if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
		_xray_ui_box_header "DELETE VMESS ACCOUNT"
		echo ""
		echo -e " ${BIRed}You have no existing clients!${NC}"
		echo ""
		_xray_ui_box_footer
		read -n 1 -s -r -p " Press any key to back on menu"
		menu-vmess
	fi

	clear && printf '\033[3J'
	_xray_ui_box_header "DELETE VMESS ACCOUNT"
	echo -e " ${BIYellow}Select the existing client you want to remove${NC}"
	echo -e " ${BIYellow}No   Expired     User${NC}"
	_xray_ui_divider
	for i in "${!del_rows[@]}"; do
		IFS='|' read -r r_user r_exp r_state <<< "${del_rows[$i]}"
		if [[ "$r_state" == "ACTIVE" ]]; then
			printf " ${BIRed}[${BIWhite}%2d${BIRed}]${NC} ${BIYellow}%-11s${NC} ${BIWhite}%s${NC}\n" $((i + 1)) "$r_exp" "$r_user"
		else
			printf " ${BIRed}[${BIWhite}%2d${BIRed}]${NC} ${BIYellow}%-11s${NC} ${BIWhite}%s${NC} ${BIRed}[%s]${NC}\n" $((i + 1)) "$r_exp" "$r_user" "$r_state"
		fi
	done
	_xray_ui_box_footer
	CLIENT_NUMBER=""
	until [[ "$CLIENT_NUMBER" =~ ^[0-9]+$ && "$CLIENT_NUMBER" -ge 1 && "$CLIENT_NUMBER" -le ${NUMBER_OF_CLIENTS} ]]; do
		if [[ ${NUMBER_OF_CLIENTS} == '1' ]]; then
			read -rp " Select one client [1] (x=back) : " CLIENT_NUMBER
		else
			read -rp " Select one client [1-${NUMBER_OF_CLIENTS}] (x=back) : " CLIENT_NUMBER
		fi
		if [[ "$CLIENT_NUMBER" == "x" || "$CLIENT_NUMBER" == "X" ]]; then
			menu-vmess
		fi
	done
IFS='|' read -r user exp _ <<< "${del_rows[$((CLIENT_NUMBER - 1))]}"
sed -i "/^ *#vmsg $user /,/^ *},{/d" /etc/xray/config.json
sed -i "/^ *#vms $user /,/^ *},{/d" /etc/xray/config.json
sed -i "/^ *### $user /,/^ *},{/d" /etc/xray/config.json
rm -f /etc/xray/vmess-$user-tls.json /etc/xray/vmess-$user-nontls.json /etc/xray/$user-tls.json /etc/xray/$user-none.json
limit_dir="/etc/xray/limit"
limit_file="${limit_dir}/vmess"
lock_file="${limit_dir}/lock-vmess"
iplock_file="${limit_dir}/iplock-vmess"
ip_limit_file="${limit_dir}/ip-vmess"
lastunlock_file="${limit_dir}/lastunlock-vmess"
usage_file="${limit_dir}/usage-vmess"
mkdir -p "$limit_dir"
touch "$limit_file" "$lock_file" "$iplock_file" "$ip_limit_file" "$lastunlock_file" "$usage_file"
sed -i "/^$user /d" "/etc/xray/limit/warn-vmess" 2>/dev/null || true
sed -i "/^$user /d" "$limit_file" "$lock_file" "$iplock_file" "$ip_limit_file" "$lastunlock_file" "$usage_file"
sed -i "/^$user vmess /d" /etc/expired-users.db 2>/dev/null
if declare -F xray_sync_user_remove >/dev/null 2>&1; then
    xray_sync_user_remove vmess "$user"
else
    systemctl restart xray.service >/dev/null 2>&1 || true
fi
clear && printf '\033[3J'
_xray_ui_box_header "VMESS ACCOUNT DELETED"
echo -e " ${BIYellow}Username  : ${BIWhite}$user${NC}"
echo -e " ${BIYellow}Expired   : ${BIWhite}$exp${NC}"
_xray_ui_box_footer
    echo ""
    read -n 1 -s -r -p " Press any key to back on menu"
    
    menu-vmess
}
function unlockws() {
clear && printf '\033[3J'
limit_dir="/etc/xray/limit"
lock_file="${limit_dir}/lock-vmess"
iplock_file="${limit_dir}/iplock-vmess"
ip_limit_file="${limit_dir}/ip-vmess"
lastunlock_file="${limit_dir}/lastunlock-vmess"
limit_file="${limit_dir}/vmess"
mkdir -p "$limit_dir"
touch "$lock_file" "$iplock_file" "$ip_limit_file" "$lastunlock_file" "$limit_file"

mapfile -t locked_rows < <(
  awk -v f1="$lock_file" -v f2="$iplock_file" '
    BEGIN {
      while ((getline line < f1) > 0) {
        split(line, a, /[ \t]+/)
        if (a[1] != "") print "quota|" a[1] "|" a[2] "|" a[3]
      }
      close(f1)
      while ((getline line < f2) > 0) {
        split(line, a, /[ \t]+/)
        if (a[1] != "") print "ip|" a[1] "|" a[2] "|" a[3]
      }
      close(f2)
    }
  '
)

NUMBER_OF_CLIENTS=${#locked_rows[@]}
if [[ ${NUMBER_OF_CLIENTS} == '0' ]]; then
  _xray_ui_box_header "UNLOCK VMESS ACCOUNT"
  echo ""
  echo -e " ${BIGreen}No locked VMESS accounts found!${NC}"
  echo ""
  _xray_ui_box_footer
  read -n 1 -s -r -p " Press any key to back on menu"
  menu-vmess
fi

_xray_ui_box_header "UNLOCK VMESS ACCOUNT"
echo -e " ${BIYellow}No   Expired     User         Reason${NC}"
_xray_ui_divider
for i in "${!locked_rows[@]}"; do
  IFS='|' read -r kind u_name u_uuid u_exp <<< "${locked_rows[$i]}"
  reason_label=$([[ "$kind" == "ip" ]] && echo "Multi-IP" || echo "Quota")
  printf " ${BIRed}[${BIWhite}%2d${BIRed}]${NC} ${BIYellow}%-11s${NC} ${BIWhite}%-12s${NC} ${BIRed}%s${NC}\n" $((i + 1)) "$u_exp" "$u_name" "$reason_label"
done
_xray_ui_box_footer
CLIENT_NUMBER=""
until [[ ${CLIENT_NUMBER} =~ ^[0-9]+$ && ${CLIENT_NUMBER} -ge 1 && ${CLIENT_NUMBER} -le ${NUMBER_OF_CLIENTS} ]]; do
  if [[ ${NUMBER_OF_CLIENTS} == '1' ]]; then
    read -rp " Select one client [1] : " CLIENT_NUMBER
  else
    read -rp " Select one client [1-${NUMBER_OF_CLIENTS}] : " CLIENT_NUMBER
  fi
done
IFS='|' read -r kind user uuid exp <<< "${locked_rows[$((CLIENT_NUMBER - 1))]}"

if [[ "$kind" == "ip" ]]; then
  sed -i "/^$user /d" "$iplock_file" "$lastunlock_file" "${limit_dir}/warn-vmess" 2>/dev/null || true
  echo "$(date '+%Y-%m-%d %H:%M:%S') vmess $user unlocked (manual)" >> /root/log-xray-iplock.txt
  if declare -F send_account_status_notif >/dev/null 2>&1; then
    send_account_status_notif "vmess" "$user" "unlocked" "manual" "{\"previous_lock\":\"multi_ip\"}"
  fi
  sed -i '/#vmess$/a\#vms '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
  sed -i '/#vmessworry$/a\### '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
  sed -i '/#vmesskuota$/a\### '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
  sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
  if declare -F xray_sync_user_add >/dev/null 2>&1; then
    xray_sync_user_add vmess "$user" "$uuid"
  else
    systemctl restart xray >/dev/null 2>&1
  fi
  clear && printf '\033[3J'
  _xray_ui_box_header "VMESS ACCOUNT UNLOCKED"
  echo -e " ${BIYellow}Username  : ${BIWhite}$user${NC}"
  echo -e " ${BIYellow}Expired   : ${BIWhite}$exp${NC}"
  echo -e " ${BIYellow}Reason    : ${BIGreen}Multi-IP${NC}"
  _xray_ui_box_footer
  echo ""
  read -n 1 -s -r -p " Press any key to back on menu"
  menu-vmess
fi

quota=""
until [[ $quota =~ ^[0-9]+$ && $quota -gt 0 ]]; do
read -p "Limit Bandwidth (GB): " quota
done
cur_ip_limit=$(xray_resolve_ip_limit vmess "$user" "$limit_dir")
sed -i "/^$user /d" "$ip_limit_file"
echo "$user $cur_ip_limit" >> "$ip_limit_file"
reset_bytes=$(/usr/local/bin/xray api stats --server=127.0.0.1:10085 --name "user>>>${user}>>>traffic>>>uplink" 2>/dev/null | awk -F': ' 'NR==1{print $2}')
down_bytes=$(/usr/local/bin/xray api stats --server=127.0.0.1:10085 --name "user>>>${user}>>>traffic>>>downlink" 2>/dev/null | awk -F': ' 'NR==1{print $2}')
if [[ -z "$reset_bytes" ]]; then
  reset_bytes=0
fi
if [[ -z "$down_bytes" ]]; then
  down_bytes=0
fi
reset_bytes=$((reset_bytes + down_bytes))
sed -i "/^$user /d" "$lock_file"
sed -i "/^$user /d" "$limit_file"
echo "$user $uuid $exp $quota $reset_bytes" >> "$limit_file"
if declare -F send_account_status_notif >/dev/null 2>&1; then
  send_account_status_notif "vmess" "$user" "unlocked" "manual" "{\"previous_lock\":\"quota\",\"new_quota_gb\":${quota}}"
fi
sed -i '/#vmess$/a\#vms '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i '/#vmessworry$/a\### '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i '/#vmesskuota$/a\### '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
if declare -F xray_sync_user_add >/dev/null 2>&1; then
  xray_sync_user_add vmess "$user" "$uuid"
else
  systemctl restart xray >/dev/null 2>&1
fi
clear && printf '\033[3J'
_xray_ui_box_header "VMESS ACCOUNT UNLOCKED"
echo -e " ${BIYellow}Username  : ${BIWhite}$user${NC}"
echo -e " ${BIYellow}Expired   : ${BIWhite}$exp${NC}"
echo -e " ${BIYellow}Limit     : ${BICyan}${quota} GB${NC}"
_xray_ui_box_footer
echo ""
read -n 1 -s -r -p " Press any key to back on menu"
menu-vmess
}

function trialvmess(){
    clear && printf '\033[3J'
    _xray_ui_box_header "TRIAL VMESS"

    rand_suffix=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)
    user="trialVM${rand_suffix}"

    read -p " Masa Aktif (Menit) : " masa_aktif_menit
    if [[ -z "$masa_aktif_menit" || ! "$masa_aktif_menit" =~ ^[0-9]+$ ]]; then
        echo -e " ${BIRed}Input tidak valid!${NC}"
        sleep 2
        menu-vmess
    fi

    # Check if user exists
    CLIENT_EXISTS=$(grep -w $user /etc/xray/config.json | wc -l)
    if [[ ${CLIENT_EXISTS} == '1' ]]; then
        echo "User conflict, try again."
        sleep 2
        menu-vmess
    fi

    uuid=$(cat /proc/sys/kernel/random/uuid)
    quota=2

    # Timestamps
    now=$(date +%s)
    exp_seconds=$((masa_aktif_menit * 60))
    exp_timestamp=$((now + exp_seconds))
    exp_display=$(date -d "+${masa_aktif_menit} minutes" +"%Y-%m-%d")

    # Add to database
    echo "$user vmess $exp_timestamp" >> /etc/expired-users.db

    # Set Quota
    limit_dir="/etc/xray/limit"
    limit_file="${limit_dir}/vmess"
    lock_file="${limit_dir}/lock-vmess"
    ip_limit_file="${limit_dir}/ip-vmess"
    iplock_file="${limit_dir}/iplock-vmess"
    lastunlock_file="${limit_dir}/lastunlock-vmess"
    mkdir -p "$limit_dir"
    touch "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file"
    sed -i "/^$user /d" "$limit_file" "$lock_file" "$ip_limit_file" "$iplock_file" "$lastunlock_file" "${limit_dir}/warn-vmess" 2>/dev/null || true
    echo "$user $uuid $exp_display $quota 0" >> "$limit_file"
    echo "$user 1" >> "$ip_limit_file"

    # Add to config.json
    sed -i '/#vmess$/a\#vms '"$user $exp_display"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
    sed -i '/#vmessworry$/a\### '"$user $exp_display"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
    sed -i '/#vmesskuota$/a\### '"$user $exp_display"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json
    sed -i '/#vmessgrpc$/a\#vmsg '"$user $exp_display"'\
},{"id": "'""$uuid""'","alterId": '"0"',"email": "'""$user""'"' /etc/xray/config.json

    # Generate links
    domain=$(cat /etc/xray/domain 2>/dev/null)
    if [[ -z "$domain" ]]; then
        domain=$(curl -s https://ipinfo.io/ip/)
    fi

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

    vmesslink1="vmess://$(echo $asu | base64 -w 0)"
    vmesslink2="vmess://$(echo $ask | base64 -w 0)"
    vmesslink5="vmess://$(echo $grpc | base64 -w 0)"

    # Sync Xray runtime
    if declare -F xray_sync_user_add >/dev/null 2>&1; then
        xray_sync_user_add vmess "$user" "$uuid"
    else
        systemctl restart xray > /dev/null 2>&1
    fi

    # Display
    clear && printf '\033[3J'
    _xray_ui_box_header "TRIAL VMESS ACCOUNT"
    echo -e " ${BIYellow}Remarks   : ${BIWhite}${user}${NC}"
    echo -e " ${BIYellow}Domain    : ${BIWhite}${domain}${NC}"
    echo -e " ${BIYellow}Port TLS  : ${BICyan}443${NC}"
    echo -e " ${BIYellow}Port none : ${BICyan}80${NC}"
    echo -e " ${BIYellow}ID        : ${BIWhite}${uuid}${NC}"
    echo -e " ${BIYellow}Limit     : ${BICyan}${quota} GB${NC}"
    echo -e " ${BIYellow}Expired   : ${BIGreen}${masa_aktif_menit} Menit${NC}"
    _xray_ui_divider
    echo -e " ${BIYellow}Link TLS  :${NC}"
    echo -e " ${BICyan}${vmesslink1}${NC}"
    _xray_ui_divider
    echo -e " ${BIYellow}Link None :${NC}"
    echo -e " ${BICyan}${vmesslink2}${NC}"
    _xray_ui_divider
    echo -e " ${BIYellow}Link GRPC :${NC}"
    echo -e " ${BICyan}${vmesslink5}${NC}"
    _xray_ui_box_footer

    read -n 1 -s -r -p " Press any key to back on menu"
    menu-vmess
}

clear && printf '\033[3J'
echo -e "${BIRed} ╔═════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> VMESS MENU <${NC}                    ${BIRed}║${NC}"
echo -e "${BIRed} ╠═════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 1${BIRed}]${BIWhite} Add Account Vmess                            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 2${BIRed}]${BIWhite} Delete Account Vmess                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 3${BIRed}]${BIWhite} Renew Account Vmess                          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 4${BIRed}]${BIWhite} Check User XRAY                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 5${BIRed}]${BIWhite} Unlock Account Vmess                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 6${BIRed}]${BIWhite} Check Detail Account                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 7${BIRed}]${BIWhite} Trial Account Vmess                          ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 8${BIRed}]${BIWhite} AutoLock MultiLogin Xray                     ${BIRed}║${NC}"
echo -e "${BIRed} ╚═════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select menu : " opt
echo -e ""
case $opt in
1) clear && printf '\033[3J' ; add-ws ;;
2) clear && printf '\033[3J' ; delws ;;
3) clear && printf '\033[3J' ; renewws;;
4) clear && printf '\033[3J' ; cekws ;;
5) clear && printf '\033[3J' ; unlockws ;;
6) clear && printf '\033[3J' ; detailws ;;
7) clear && printf '\033[3J' ; trialvmess ;;
8) clear && printf '\033[3J' ; xray_autolock_menu ; menu-vmess ;;
0|x|X|"") clear && printf '\033[3J' ; menu ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu-vmess ;;
esac
