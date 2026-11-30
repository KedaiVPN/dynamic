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
# Resolve display expiry from /etc/expired-users.db (exact timestamp) with chage fallback
function format_ssh_exp() {
    local akun="$1"
    local exp_ts=""
    if [ -f /etc/expired-users.db ]; then
        exp_ts=$(awk -v u="$akun" '$1==u && $2=="ssh" {print $3; exit}' /etc/expired-users.db 2>/dev/null)
    fi
    if [[ "$exp_ts" =~ ^[0-9]+$ ]]; then
        date -d "@$exp_ts" "+%d %b %y %H:%M" 2>/dev/null
        return
    fi
    chage -l "$akun" 2>/dev/null | grep "Account expires" | awk -F": " '{print $2}'
}

function del(){
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m               DELETE USER                \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo "USERNAME          EXP DATE          STATUS"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
while read expired
do
AKUN="$(echo $expired | cut -d: -f1)"
ID="$(echo $expired | grep -v nobody | cut -d: -f3)"
exp="$(format_ssh_exp "$AKUN")"
status="$(passwd -S $AKUN | awk '{print $2}' )"
if [[ $ID -ge 1000 ]]; then
if [[ "$status" = "L" ]]; then
printf "%-17s %2s %-17s %2s \n" "$AKUN" "$exp     " "LOCKED${NORMAL}"
else
printf "%-17s %2s %-17s %2s \n" "$AKUN" "$exp     " "UNLOCKED${NORMAL}"
fi
fi
done < /etc/passwd
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo ""
read -p "Username SSH to Delete : " Pengguna

if [[ -z "$Pengguna" ]]; then
        echo -e "${EROR} Username tidak boleh kosong."
elif getent passwd "$Pengguna" > /dev/null 2>&1; then
        target_uid=$(id -u "$Pengguna" 2>/dev/null || echo 0)
        if [[ "$target_uid" -lt 1000 || "$Pengguna" == "nobody" ]]; then
                echo -e "${EROR} Refusing to delete system user $Pengguna."
        else
                loginctl terminate-user "$Pengguna" >/dev/null 2>&1 || true
                for _pid in $(ps -u "$Pengguna" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
                sleep 0.3
                userdel -f "$Pengguna" > /dev/null 2>&1
                if ! getent passwd "$Pengguna" > /dev/null 2>&1; then
                        sed -i "/^$Pengguna ssh /d" /etc/expired-users.db 2>/dev/null || true
                        sed -i "/^$Pengguna /d" /etc/ssh/limit-user.conf 2>/dev/null || true
                        rm -f "/tmp/lock-$Pengguna" "/run/ssh-autokill/$Pengguna.unlock" "/run/ssh-autokill/$Pengguna.warn" 2>/dev/null || true
                        echo -e "User $Pengguna was removed."
                else
                        echo -e "${EROR} Gagal menghapus user $Pengguna (masih ada di /etc/passwd)."
                fi
        fi
else
        echo -e "Failure: User $Pengguna Not Exist."
fi

read -n 1 -s -r -p "Press any key to back on menu"

menu
}
function autodel(){
clear && printf '\033[3J'
               hariini=`date +%d-%m-%Y`
               echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
               echo -e "\E[0;41;36m               AUTO DELETE                \E[0m"
               echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"  
               echo "Thank you for removing the EXPIRED USERS"
               echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"  
               cat /etc/shadow | cut -d: -f1,8 | sed /:$/d > /tmp/expirelist.txt
               totalaccounts=`cat /tmp/expirelist.txt | wc -l`
               for((i=1; i<=$totalaccounts; i++ ))
               do
               tuserval=`head -n $i /tmp/expirelist.txt | tail -n 1`
               raw_username=`echo $tuserval | cut -f1 -d:`
               username="$raw_username"
               userexp=`echo $tuserval | cut -f2 -d:`
               userexpireinseconds=$(( $userexp * 86400 ))
               tglexp=`date -d @$userexpireinseconds`             
               tgl=`echo $tglexp |awk -F" " '{print $3}'`
               while [ ${#tgl} -lt 2 ]
               do
               tgl="0"$tgl
               done
               while [ ${#username} -lt 15 ]
               do
               username=$username" " 
               done
               bulantahun=`echo $tglexp |awk -F" " '{print $2,$6}'`
               echo "echo "Expired- User : $username Expire at : $tgl $bulantahun"" >> /usr/local/bin/alluser
               todaystime=`date +%s`
               if [ $userexpireinseconds -ge $todaystime ] ;
               then
		    	:
               else
               echo "echo "Expired- Username : $username are expired at: $tgl $bulantahun and removed : $hariini "" >> /usr/local/bin/deleteduser
	           echo "Username $username that are expired at $tgl $bulantahun removed from the VPS $hariini"
               loginctl terminate-user "$raw_username" >/dev/null 2>&1 || true
               for _pid in $(ps -u "$raw_username" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
               sleep 0.2
               userdel -f "$raw_username" >/dev/null 2>&1
               if ! getent passwd "$raw_username" >/dev/null 2>&1; then
                   sed -i "/^$raw_username ssh /d" /etc/expired-users.db 2>/dev/null || true
                   sed -i "/^$raw_username /d" /etc/ssh/limit-user.conf 2>/dev/null || true
               fi
               fi
               done
               echo " "
               echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"  
               
               read -n 1 -s -r -p "Press any key to back on menu"
               menu
        
}
function ceklim(){
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m         CHECK USER MULTI SSH        \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
ssh_log="/root/log-limit.txt"
if [ -s "$ssh_log" ]; then
echo "User Who Violate The Maximum Limit";
echo "Time - Username - Violation / Status (IPs)"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
# Legacy versions mixed Xray bandwidth events into this file. Display only
# the SSH multi-login format so old records cannot pollute this SSH submenu.
ssh_records=$(awk '/^[0-9]{4}-[0-9]{2}-[0-9]{2} .* - .* - ([0-9]+ IPs \(Limit: [0-9]+\) - (LOCKED|WARN)( \(.*\))?|UNLOCKED( \(.*\))?)$/' "$ssh_log")
if [ -n "$ssh_records" ]; then
    printf '%s\n' "$ssh_records"
else
    echo " No user has committed a SSH multi-login violation"
fi
else
echo " No user has committed a violation"
echo " "
echo " or"
echo " "
echo " The user-limit script not been executed."
fi
echo " ";
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo " ";
read -n 1 -s -r -p "Press any key to back on menu"
menu
}
function cek(){
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m          User SSH Login           \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
printf "%-15s | %s\n" "Username" "IP Address"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

# --- Logic: Inbound SSH/Dropbear Sockets + Process Owner + WS Real-IP Map ---
local ws_log_file="${WS_LOG_FILE:-/var/log/ws-stunnel.log}"
local dropbear_journal_lines="${DROPBEAR_JOURNAL_LINES:-5000}"

    _cek_norm_ip() {
        local ip="$1"
        ip="${ip#[}"
        ip="${ip%]}"
        ip="${ip#::ffff:}"
        echo "$ip"
    }

    _cek_is_loopback() {
        local ip="$1"
        [[ "$ip" == "127.0.0.1" || "$ip" == "::1" || "$ip" == "::ffff:127.0.0.1" ]]
    }

# 1. Build WS Map (Local Port -> Real IP, handling CONNECT & DISCONNECT)
local -A PORT_TO_REAL_IP=()
if [ -f "$ws_log_file" ]; then
    while IFS="|" read -r ts action port ip; do
        [ -n "$port" ] || continue
        if [ "$action" == "CONNECT" ] && [ -n "$ip" ]; then
            PORT_TO_REAL_IP["$port"]=$(_cek_norm_ip "$ip")
        elif [ "$action" == "DISCONNECT" ]; then
            unset 'PORT_TO_REAL_IP[$port]'
        fi
    done < "$ws_log_file"
fi

# 2. Collect Listening SSH / Dropbear Ports & Process Owners
local -A SSHD_PORTS=()
local -A DROPBEAR_PORTS=()
while read -r state _ _ local_addr _ proc_info; do
    [ "$state" == "LISTEN" ] || continue
    local lport="${local_addr##*:}"
    [[ "$lport" =~ ^[0-9]+$ ]] || continue
    if [[ "$proc_info" == *'"sshd"'* ]]; then
        SSHD_PORTS["$lport"]=1
    fi
    if [[ "$proc_info" == *'"dropbear"'* ]]; then
        DROPBEAR_PORTS["$lport"]=1
    fi
done < <(ss -H -tlnp 2>/dev/null)

if [ ${#SSHD_PORTS[@]} -eq 0 ]; then
    for p in 22 2253 40000; do SSHD_PORTS["$p"]=1; done
fi
if [ ${#DROPBEAR_PORTS[@]} -eq 0 ]; then
    for p in 109 143 58080; do DROPBEAR_PORTS["$p"]=1; done
fi

local -A PS_USER=()
local -A PS_ARGS=()
local -A PRIV_TO_CHILD=()
while read -r pid ppid owner args; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    PS_USER["$pid"]="$owner"
    PS_ARGS["$pid"]="$args"
    if [[ "$owner" != "root" && "$owner" != "sshd" && "$args" == sshd:* ]]; then
        PRIV_TO_CHILD["$ppid"]="$pid"
    fi
done < <(ps -eo pid=,ppid=,user:64=,args= 2>/dev/null)

local dropbear_loaded=0
local -A DROPBEAR_KEY_TO_USER=()
    _cek_load_dropbear() {
        [ "$dropbear_loaded" -eq 1 ] && return
        dropbear_loaded=1
        local raw_db=""
        if command -v journalctl >/dev/null 2>&1; then
            raw_db=$(journalctl -u dropbear -n "$dropbear_journal_lines" --no-pager 2>/dev/null || true)
        elif [ -f /var/log/auth.log ]; then
            raw_db=$(grep 'dropbear' /var/log/auth.log 2>/dev/null | tail -n "$dropbear_journal_lines" || true)
        fi
        while IFS= read -r line; do
            if [[ "$line" =~ auth\ succeeded\ for\ \'([a-zA-Z0-9._-]+)\'\ from\ ([0-9a-fA-F.:]+):([0-9]+) ]]; then
                local du="${BASH_REMATCH[1]}"
                local dsip=$(_cek_norm_ip "${BASH_REMATCH[2]}")
                local dsport="${BASH_REMATCH[3]}"
                DROPBEAR_KEY_TO_USER["${dsip}:${dsport}"]="$du"
            fi
        done <<< "$raw_db"
    }

# 3. Inspect Only Inbound Established SSH / Dropbear Sockets
local -A SEEN_SOCKS=()
local -a LOGIN_ENTRIES=()
while read -r state _ _ local_addr remote_addr proc_info; do
    [ "$state" == "ESTAB" ] || continue
    local local_port="${local_addr##*:}"
    local remote_port="${remote_addr##*:}"
    local remote_ip=$(_cek_norm_ip "${remote_addr%:*}")

    local is_sshd=0
    local is_dropbear=0
    if [[ -n "${SSHD_PORTS[$local_port]:-}" && "$proc_info" == *'"sshd"'* ]]; then
        is_sshd=1
    elif [[ -n "${DROPBEAR_PORTS[$local_port]:-}" && "$proc_info" == *'"dropbear"'* ]]; then
        is_dropbear=1
    else
        continue
    fi

    local sock_key="${local_addr}|${remote_addr}"
    [ -z "${SEEN_SOCKS[$sock_key]:-}" ] || continue
    SEEN_SOCKS["$sock_key"]=1

    local pids
    pids=$(grep -oE 'pid=[0-9]+' <<< "$proc_info" | cut -d= -f2)
    [ -n "$pids" ] || continue

    local user=""
    if [ "$is_sshd" -eq 1 ]; then
        for p in $pids; do
            local owner="${PS_USER[$p]:-}"
            if [[ -n "$owner" && "$owner" != "root" && "$owner" != "sshd" ]]; then
                user="$owner"
                break
            fi
        done
        if [ -z "$user" ]; then
            for p in $pids; do
                local child="${PRIV_TO_CHILD[$p]:-}"
                if [ -n "$child" ]; then
                    user="${PS_USER[$child]:-}"
                    break
                fi
            done
        fi
    elif [ "$is_dropbear" -eq 1 ]; then
        _cek_load_dropbear
        user="${DROPBEAR_KEY_TO_USER[${remote_ip}:${remote_port}]:-}"
    fi

    [[ -n "$user" && "$user" != "root" && "$user" != "nobody" ]] || continue
    local uid
    uid=$(id -u "$user" 2>/dev/null || echo 0)
    [[ "$uid" =~ ^[0-9]+$ ]] && [ "$uid" -ge 1000 ] || continue

    local real_ip="$remote_ip"
    if _cek_is_loopback "$remote_ip"; then
        local mapped_ip="${PORT_TO_REAL_IP[$remote_port]:-}"
        [ -n "$mapped_ip" ] && real_ip="$mapped_ip"
    fi

    LOGIN_ENTRIES+=("${user}|${real_ip}")
done < <(ss -H -tnp 2>/dev/null)

if [ ${#LOGIN_ENTRIES[@]} -gt 0 ]; then
    printf '%s\n' "${LOGIN_ENTRIES[@]}" | sort -u | while IFS="|" read -r user ip; do
        printf "%-15s | %s\n" "$user" "$ip"
    done
else
    echo " No active SSH user login"
fi

echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

if [ -f "/etc/openvpn/server/openvpn-tcp.log" ]; then
        echo " "
        echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
        echo -e "\E[0;41;36m          OpenVPN TCP User Login         \E[0m"
        echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
        echo "Username  |  IP Address  |  Connected Since";
        echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
        cat /etc/openvpn/server/openvpn-tcp.log | grep -w "^CLIENT_LIST" | cut -d ',' -f 2,3,8 | sed -e 's/,/      /g' > /tmp/vpn-login-tcp.txt
        cat /tmp/vpn-login-tcp.txt
fi
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

if [ -f "/etc/openvpn/server/openvpn-udp.log" ]; then
        echo " "
        echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
        echo -e "\E[0;41;36m          OpenVPN UDP User Login         \E[0m"
        echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
        echo "Username  |  IP Address  |  Connected Since";
        echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
        cat /etc/openvpn/server/openvpn-udp.log | grep -w "^CLIENT_LIST" | cut -d ',' -f 2,3,8 | sed -e 's/,/      /g' > /tmp/vpn-login-udp.txt
        cat /tmp/vpn-login-udp.txt
fi
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo "";

rm -f /tmp/login-db-pid.txt
rm -f /tmp/login-db.txt
rm -f /tmp/vpn-login-tcp.txt
rm -f /tmp/vpn-login-udp.txt
read -n 1 -s -r -p "Press any key to back on menu"

menu
}
function member(){
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m                 MEMBER SSH               \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"      
echo "USERNAME          EXP DATE          STATUS"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
while read expired
do
AKUN="$(echo $expired | cut -d: -f1)"
ID="$(echo $expired | grep -v nobody | cut -d: -f3)"
exp="$(format_ssh_exp "$AKUN")"
status="$(passwd -S $AKUN | awk '{print $2}' )"
if [[ $ID -ge 1000 ]]; then
if [[ "$status" = "L" ]]; then
printf "%-17s %2s %-17s %2s \n" "$AKUN" "$exp     " "LOCKED${NORMAL}"
else
printf "%-17s %2s %-17s %2s \n" "$AKUN" "$exp     " "UNLOCKED${NORMAL}"
fi
fi
done < /etc/passwd
JUMLAH="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd | wc -l)"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo "Account number: $JUMLAH user"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
read -n 1 -s -r -p "Press any key to back on menu"
menu
}
function renew(){
clear && printf '\033[3J'
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m               RENEW  USER                \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo "USERNAME          EXP DATE          STATUS"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
while read expired
do
AKUN="$(echo $expired | cut -d: -f1)"
ID="$(echo $expired | grep -v nobody | cut -d: -f3)"
exp="$(format_ssh_exp "$AKUN")"
status="$(passwd -S $AKUN | awk '{print $2}' )"
if [[ $ID -ge 1000 ]]; then
if [[ "$status" = "L" ]]; then
printf "%-17s %2s %-17s %2s \n" "$AKUN" "$exp     " "LOCKED${NORMAL}"
else
printf "%-17s %2s %-17s %2s \n" "$AKUN" "$exp     " "UNLOCKED${NORMAL}"
fi
fi
done < /etc/passwd
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo
read -p "Username : " User
egrep "^$User" /etc/passwd >/dev/null
if [ $? -eq 0 ]; then
read -p "Day Extend : " Days
Today=`date +%s`
Days_Detailed=$(( $Days * 86400 ))
Expire_On=$(($Today + $Days_Detailed))
Expiration=$(date -u --date="1970-01-01 $Expire_On sec GMT" +%Y/%m/%d)
Expiration_Display=$(date -u --date="1970-01-01 $Expire_On sec GMT" '+%d %b %Y')
passwd -u $User
usermod -e  $Expiration $User
egrep "^$User" /etc/passwd >/dev/null
echo -e "$Pass\n$Pass\n"|passwd $User &> /dev/null
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m               RENEW  USER                \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"  
echo -e ""
echo -e " Username : $User"
echo -e " Days Added : $Days Days"
echo -e " Expires on :  $Expiration_Display"
echo -e ""
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
else
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m               RENEW  USER                \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"  
echo -e ""
echo -e "   Username Doesnt Exist      "
echo -e ""
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
fi
read -n 1 -s -r -p "Press any key to back on menu"
menu
}
function autokill(){
clear && printf '\033[3J'
Green_font_prefix="\033[32m" && Red_font_prefix="\033[31m" && Green_background_prefix="\033[42;37m" && Red_background_prefix="\033[41;37m" && Font_color_suffix="\033[0m"
Info="${Green_font_prefix}[ON]${Font_color_suffix}"
Error="${Red_font_prefix}[OFF]${Font_color_suffix}"
cek=$(grep -c -E "^# Autokill" /etc/cron.d/tendang)
if [[ "$cek" = "1" ]]; then
sts="${Info}"
else
sts="${Error}"
fi
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[44;1;39m             AUTOKILL SSH          \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "Status Autokill : $sts        "
echo -e ""
echo -e "[1]  AutoKill After 5 Minutes"
echo -e "[2]  AutoKill After 10 Minutes"
echo -e "[3]  AutoKill After 15 Minutes"
echo -e "[4]  Turn Off AutoKill/MultiLogin"
echo -e "[x]  Menu"
echo ""
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e ""
read -p "Select From Options [1-4 or x] :  " AutoKill
echo -e ""
case $AutoKill in
                1)
                echo -e ""
                sleep 1
                clear && printf '\033[3J'
                echo "# Autokill" > /etc/cron.d/tendang
                mkdir -p /etc/ssh /run/ssh-autokill
                rm -f /run/ssh-autokill/lastscan /run/ssh-autokill/*.warn
                echo "5" > /etc/ssh/autokill-duration.conf
                echo "* * * * *  root /usr/bin/tendang" >>/etc/cron.d/tendang && chmod 644 /etc/cron.d/tendang
                echo "" > /root/log-limit.txt
                echo -e ""
                echo -e "======================================"
                echo -e ""
                echo -e "      AutoKill Lock      : 5 Minutes (Check: 5m)"      
                echo -e ""
                echo -e "======================================"
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1                                                                 
                ;;
                2)
                echo -e ""
                sleep 1
                clear && printf '\033[3J'
                echo "# Autokill" > /etc/cron.d/tendang
                mkdir -p /etc/ssh /run/ssh-autokill
                rm -f /run/ssh-autokill/lastscan /run/ssh-autokill/*.warn
                echo "10" > /etc/ssh/autokill-duration.conf
                echo "* * * * *  root /usr/bin/tendang" >>/etc/cron.d/tendang && chmod 644 /etc/cron.d/tendang
                echo "" > /root/log-limit.txt
                echo -e ""
                echo -e "======================================"
                echo -e ""
                echo -e "      AutoKill Lock      : 10 Minutes (Check: 5m)"
                echo -e ""
                echo -e "======================================"
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1
                ;;
                3)
                echo -e ""
                sleep 1
                clear && printf '\033[3J'
                echo "# Autokill" > /etc/cron.d/tendang
                mkdir -p /etc/ssh /run/ssh-autokill
                rm -f /run/ssh-autokill/lastscan /run/ssh-autokill/*.warn
                echo "15" > /etc/ssh/autokill-duration.conf
                echo "* * * * *  root /usr/bin/tendang" >>/etc/cron.d/tendang && chmod 644 /etc/cron.d/tendang
                echo "" > /root/log-limit.txt
                echo -e ""
                echo -e "======================================"
                echo -e ""
                echo -e "      AutoKill Lock      : 15 Minutes (Check: 5m)"
                echo -e ""
                echo -e "======================================"
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1          
                ;;
                4)
                rm -fr /etc/cron.d/tendang /etc/cron.d/tendan
                rm -f /etc/ssh/autokill-duration.conf
                rm -rf /run/ssh-autokill
                echo "" > /root/log-limit.txt
                echo -e ""
                echo -e "======================================"
                echo -e ""
                echo -e "      AutoKill MultiLogin Turned Off"
                echo -e ""
                echo -e "======================================"
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1
                ;;
                x)
                menu
                ;;
                *)
                echo "Please enter an correct number"
                ;;
        esac
read -n 1 -s -r -p "Press any key to back on menu"
menu
}
function editlimit(){
clear && printf '\033[3J'
read -p "Username : " Login
if id -u "$Login" >/dev/null 2>&1; then
        read -p "Limit login (1/2/3): " limitlogin
        if [ -z "$limitlogin" ]; then
                limitlogin=1
        fi
        limit_file="/etc/ssh/limit-user.conf"
        mkdir -p /etc/ssh
        if [ -f "$limit_file" ]; then
                awk -v user="$Login" '$1!=user' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
        fi
        echo "$Login $limitlogin" >> "$limit_file"
        echo -e ""
        echo -e "Limit login $Login diatur ke $limitlogin"
        echo -e ""
else
        echo -e ""
        echo -e "   Username Doesnt Exist      "
        echo -e ""
fi
read -n 1 -s -r -p "Press any key to back on menu"
menu
}
function manual_lock_unlock(){
clear && printf '\033[3J'
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo -e "\E[0;41;36m         MANUAL LOCK/UNLOCK SSH           \E[0m"
echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
echo ""
read -p "Username : " Login
if id -u "$Login" >/dev/null 2>&1; then
    status=$(passwd -S "$Login" | awk '{print $2}')
    if [[ "$status" == "L" ]]; then
        echo -e "Status saat ini: [LOCKED]"
        read -p "Apakah anda ingin meng-UNLOCK user ini? (y/n): " confirm
        if [[ "$confirm" == "y" || "$confirm" == "Y" ]]; then
            usermod -U "$Login"
            mkdir -p /run/ssh-autokill
            rm -f "/tmp/lock-$Login" "/run/ssh-autokill/$Login.unlock" "/run/ssh-autokill/$Login.warn"
            echo "$(date '+%Y-%m-%d %H:%M:%S') - $Login - UNLOCKED (manual)" >> /root/log-limit.txt
            echo -e "${GREEN}User $Login telah di-UNLOCK.${NC}"
        else
            echo -e "${YELLOW}Dibatalkan.${NC}"
        fi
    else
        echo -e "Status saat ini: [UNLOCKED]"
        read -p "Apakah anda ingin meng-LOCK user ini? (y/n): " confirm
        if [[ "$confirm" == "y" || "$confirm" == "Y" ]]; then
            usermod -L "$Login"
            touch "/tmp/lock-$Login"
            pkill -u "$Login"
            echo -e "${RED}User $Login telah di-LOCK dan sesi diputus.${NC}"
        else
            echo -e "${YELLOW}Dibatalkan.${NC}"
        fi
    fi
else
    echo -e "${RED}Username tidak ditemukan.${NC}"
fi
echo ""
read -n 1 -s -r -p "Press any key to back on menu"
menu
}

function trialssh(){
    clear && printf '\033[3J'
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    echo -e "\E[0;41;36m               TRIAL SSH                  \E[0m"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

    rand_suffix=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)
    user="trialSSH${rand_suffix}"
    pass=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)

    read -p "Masa Aktif (Menit): " masa_aktif_menit

    if [[ -z "$masa_aktif_menit" || ! "$masa_aktif_menit" =~ ^[0-9]+$ ]]; then
        echo -e "${EROR} Input tidak valid!"
        sleep 2
        menu
    fi

    now=$(date +%s)
    exp_seconds=$((masa_aktif_menit * 60))
    exp_timestamp=$((now + exp_seconds))

    # Create user with 1 day expiry as fail-safe
    useradd -e $(date -d "+1 day" +"%Y-%m-%d") -s /bin/false -M $user
    echo -e "$pass\n$pass\n"|passwd $user &> /dev/null

    # Add to database
    echo "$user ssh $exp_timestamp" >> /etc/expired-users.db

    # Set Limit
    limit_file="/etc/ssh/limit-user.conf"
    mkdir -p /etc/ssh
    if [ -f "$limit_file" ]; then
        awk -v user="$user" '$1!=user' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
    fi
    echo "$user 1" >> "$limit_file"

    # Display
    domain=$(cat /etc/xray/domain 2>/dev/null)
    if [[ -z "$domain" ]]; then
        domain=$(curl -s https://ipinfo.io/ip/)
    fi

    portsshws=$(cat /root/log-install.txt | grep -w "SSH Websocket" | cut -d: -f2 | awk '{print $1}')
    wsssl=$(cat /root/log-install.txt | grep -w "SSH SSL Websocket" | cut -d: -f2 | awk '{print $1}')
    opensh=$(cat /root/log-install.txt | grep -w "OpenSSH" | cut -f2 -d: | awk '{print $1}')
    db=$(cat /root/log-install.txt | grep -w "Dropbear" | cut -f2 -d: | awk '{print $1,$2}')
    ssl=$(cat /root/log-install.txt | grep -w "Stunnel5" | cut -d: -f2)

    clear && printf '\033[3J'
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    echo -e "\E[0;41;36m          TRIAL SSH ACCOUNT        \E[0m"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    echo -e "Username   : $user"
    echo -e "Password   : $pass"
    echo -e "Expired    : $masa_aktif_menit Menit"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    echo -e "Host       : $domain"
    echo -e "OpenSSH    : $opensh"
    echo -e "Dropbear   : $db"
    echo -e "SSH-WS     : $portsshws"
    echo -e "SSH-SSL-WS : $wsssl"
    echo -e "SSL/TLS    : $ssl"
    echo -e "UDPGW      : 7100-7300"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
    echo -e "Payload WS"
    echo -e "GET / [protocol][crlf]Host: $domain[crlf]Connection: Keep-Alive[crlf]Connection: Upgrade[crlf]Upgrade: websocket[crlf][crlf]"
    echo -e "\033[0;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"

    read -n 1 -s -r -p "Press any key to back on menu"
    menu
}

clear && printf '\033[3J'
echo -e "${BIRed} ╔═════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                   ${BIWhite}${UWhite}> SSH MENU <${NC}                      ${BIRed}║${NC}"
echo -e "${BIRed} ╠═════════════════════════════════════════════════════╣${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 1${BIRed}]${BIWhite} Add Account SSH                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 2${BIRed}]${BIWhite} Delete Account SSH                           ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 3${BIRed}]${BIWhite} Renew Account SSH                            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 4${BIRed}]${BIWhite} Cek User Login                               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 5${BIRed}]${BIWhite} Multilogin SSH                               ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 6${BIRed}]${BIWhite} Auto Delete user Expired                     ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 7${BIRed}]${BIWhite} Auto Kill user SSH                           ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 8${BIRed}]${BIWhite} Check Member SSH                             ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} 9${BIRed}]${BIWhite} Edit Limit Login SSH                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}10${BIRed}]${BIWhite} Lock/Unlock User SSH                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}11${BIRed}]${BIWhite} Trial Account SSH                            ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}12${BIRed}]${BIWhite} SLOWDNS                                      ${BIRed}║${NC}"
echo -e "${BIRed} ╚═════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select menu : " opt
echo -e ""
case $opt in
1) clear && printf '\033[3J' ; usernew ;;
2) clear && printf '\033[3J' ; del ;;
3) clear && printf '\033[3J' ; renew;;
4) clear && printf '\033[3J' ; cek ;;
5) clear && printf '\033[3J' ; ceklim ;;
6) clear && printf '\033[3J' ; autodel ;;
7) clear && printf '\033[3J' ; autokill ;;
8) clear && printf '\033[3J' ; member ;;
9) clear && printf '\033[3J' ; editlimit ;;
10) clear && printf '\033[3J' ; manual_lock_unlock ;;
11) clear && printf '\033[3J' ; trialssh ;;
12) clear && printf '\033[3J' ; slowdns ;;
0) clear && printf '\033[3J' ; menu ;;
x) exit ;;
*) echo -e "" ; echo "Press any key to back on menu" ; sleep 1 ; menu ;;
esac
