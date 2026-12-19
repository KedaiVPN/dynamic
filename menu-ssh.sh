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

STATUS_NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"
if [ -f "$STATUS_NOTIF_LIB" ]; then
    . "$STATUS_NOTIF_LIB"
fi

ACCOUNT_EXPIRY_LIB="${ACCOUNT_EXPIRY_LIB:-/usr/lib/account-expiry.sh}"
if [[ ! -r "$ACCOUNT_EXPIRY_LIB" ]]; then
    ACCOUNT_EXPIRY_LIB="$(dirname "${BASH_SOURCE[0]}")/account-expiry.sh"
fi
. "$ACCOUNT_EXPIRY_LIB" || exit 1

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

function _ssh_ui_box_header() {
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

function _ssh_ui_box_footer() {
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
}

function _ssh_ui_divider() {
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
}

function del(){
clear && printf '\033[3J'
_ssh_ui_box_header "DELETE USER SSH"
echo -e " ${BIYellow}USERNAME          EXP DATE          STATUS${NC}"
_ssh_ui_divider
while read expired
do
AKUN="$(echo $expired | cut -d: -f1)"
ID="$(echo $expired | grep -v nobody | cut -d: -f3)"
exp="$(format_ssh_exp "$AKUN")"
status="$(passwd -S $AKUN | awk '{print $2}' )"
if [[ $ID -ge 1000 ]]; then
if [[ "$status" = "L" ]]; then
printf " ${BIWhite}%-17s${NC} ${BIYellow}%-17s${NC} ${BIRed}%s${NC}\n" "$AKUN" "$exp" "LOCKED"
else
printf " ${BIWhite}%-17s${NC} ${BIYellow}%-17s${NC} ${BIGreen}%s${NC}\n" "$AKUN" "$exp" "UNLOCKED"
fi
fi
done < /etc/passwd
_ssh_ui_box_footer
echo ""
read -p " Username SSH to Delete : " Pengguna

if [[ -z "$Pengguna" ]]; then
        echo -e " ${BIRed}Username tidak boleh kosong.${NC}"
elif getent passwd "$Pengguna" > /dev/null 2>&1; then
        target_uid=$(id -u "$Pengguna" 2>/dev/null || echo 0)
        if [[ "$target_uid" -lt 1000 || "$Pengguna" == "nobody" ]]; then
                echo -e " ${BIRed}Refusing to delete system user $Pengguna.${NC}"
        else
                loginctl terminate-user "$Pengguna" >/dev/null 2>&1 || true
                for _pid in $(ps -u "$Pengguna" -o pid= 2>/dev/null); do kill -9 "$_pid" >/dev/null 2>&1 || true; done
                sleep 0.3
                userdel -f "$Pengguna" > /dev/null 2>&1
                if ! getent passwd "$Pengguna" > /dev/null 2>&1; then
                        sed -i "/^$Pengguna ssh /d" /etc/expired-users.db 2>/dev/null || true
                        sed -i "/^$Pengguna /d" /etc/ssh/limit-user.conf 2>/dev/null || true
                        rm -f "/tmp/lock-$Pengguna" "/run/ssh-autokill/$Pengguna.unlock" "/run/ssh-autokill/$Pengguna.warn" 2>/dev/null || true
                        echo -e " ${BIGreen}User $Pengguna was removed.${NC}"
                else
                        echo -e " ${BIRed}Gagal menghapus user $Pengguna (masih ada di /etc/passwd).${NC}"
                fi
        fi
else
        echo -e " ${BIRed}Failure: User $Pengguna Not Exist.${NC}"
fi

read -n 1 -s -r -p " Press any key to back on menu"

menu-ssh
}
function autodel(){
clear && printf '\033[3J'
               hariini=`date +%d-%m-%Y`
               _ssh_ui_box_header "AUTO DELETE EXPIRED"
               echo -e " ${BIYellow}Removing EXPIRED USERS...${NC}"
               _ssh_ui_divider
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
               _ssh_ui_box_footer
               
               read -n 1 -s -r -p " Press any key to back on menu"
               menu-ssh
        
}
function ceklim(){
clear && printf '\033[3J'
_ssh_ui_box_header "CHECK USER MULTI SSH"
ssh_log="/root/log-limit.txt"
if [ -s "$ssh_log" ]; then
echo -e " ${BIYellow}User Who Violate The Maximum Limit${NC}"
echo -e " ${BIYellow}Time - Username - Violation / Status (IPs)${NC}"
_ssh_ui_divider
# Legacy versions mixed Xray bandwidth events into this file. Display only
# the SSH multi-login format so old records cannot pollute this SSH submenu.
ssh_records=$(awk '/^[0-9]{4}-[0-9]{2}-[0-9]{2} .* - .* - ([0-9]+ IPs \(Limit: [0-9]+\) - (LOCKED|WARN)( \(.*\))?|UNLOCKED( \(.*\))?)$/' "$ssh_log")
if [ -n "$ssh_records" ]; then
    printf '%s\n' "$ssh_records"
else
    echo -e " ${BIGreen}No user has committed a SSH multi-login violation${NC}"
fi
else
echo -e " ${BIGreen}No user has committed a violation${NC}"
echo -e " ${BIYellow}or the user-limit script has not been executed.${NC}"
fi
_ssh_ui_box_footer
echo " ";
read -n 1 -s -r -p " Press any key to back on menu"
menu-ssh
}
function cek(){
clear && printf '\033[3J'

# Warna global didefinisikan sebagai literal '\033[...' dan hanya benar kalau
# dipakai di format string printf / echo -e. Blok ini memakai printf '%s' dengan
# warna sebagai argumen, jadi butuh escape nyata.
local -r BIWhite=$'\033[1;97m'
local -r BIRed=$'\033[1;91m'
local -r BIGreen=$'\033[1;92m'
local -r BIYellow=$'\033[1;93m'
local -r UWhite=$'\033[4;37m'
local -r NC=$'\033[0m'
local -r Dim=$'\033[0;37m'

_ssh_ui_box_header "USER SSH LOGIN"

# --- Logic: Inbound SSH/Dropbear Sockets + Process Owner + WS Real-IP Map ---
local ws_log_file="${WS_LOG_FILE:-/var/log/ws-stunnel.log}"
local dropbear_journal_lines="${DROPBEAR_JOURNAL_LINES:-5000}"
local watch_window="${SSH_CHECK_WINDOW_SEC:-300}"
local min_age="${MIN_SESSION_AGE_SEC:-75}"
local limit_file="${LIMIT_FILE:-/etc/ssh/limit-user.conf}"
local default_limit="${DEFAULT_LIMIT:-1}"
local active_sock_idle="${STALE_SOCKET_IDLE_SEC:-90}"
local active_mapping_dir="${ACTIVE_MAPPING_DIR:-/run/ws-stunnel/active}"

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

    _cek_is_ipv4_literal() { [[ "$1" == *.* && "$1" != *:* ]]; }

    # Prefix /64 kanonik, sejalan dengan tendang.sh
    _cek_ipv6_prefix64() {
        local ip="$1" head tail fill i out
        local -a h=() g=() p=()
        ip="${ip%%\%*}"
        ip="${ip,,}"
        if [[ "$ip" == *"::"* ]]; then
            head="${ip%%::*}"
            tail="${ip#*::}"
            [[ -n "$head" ]] && IFS=':' read -ra h <<< "$head"
            [[ -n "$tail" ]] && IFS=':' read -ra g <<< "$tail"
            fill=$(( 8 - ${#h[@]} - ${#g[@]} ))
            out=""
            for ((i=0; i<${#h[@]}; i++)); do out+="${h[i]:-0}:"; done
            for ((i=0; i<fill; i++)); do out+="0:"; done
            for ((i=0; i<${#g[@]}; i++)); do out+="${g[i]:-0}:"; done
            ip="${out%:}"
        fi
        IFS=':' read -ra p <<< "$ip"
        printf '%x:%x:%x:%x::/64' \
            "$((16#${p[0]:-0}))" "$((16#${p[1]:-0}))" \
            "$((16#${p[2]:-0}))" "$((16#${p[3]:-0}))"
    }

    _cek_identity() {
        if _cek_is_ipv4_literal "$1"; then printf '%s' "$1"; else _cek_ipv6_prefix64 "$1"; fi
    }

    _cek_group_key() {
        if _cek_is_ipv4_literal "$1"; then
            local -a o=()
            IFS='.' read -ra o <<< "$1"
            printf 'v4:%s.%s' "${o[0]:-0}" "${o[1]:-0}"
        else
            printf 'v6:%s' "$(_cek_ipv6_prefix64 "$1")"
        fi
    }

# 1. Build WS Map (mapping file primary, log fallback)
local -A PORT_TO_REAL_IP=()
local mapping_used=0
if [ -d "$active_mapping_dir" ]; then
    for _mf in "$active_mapping_dir"/*; do
        [ -e "$_mf" ] || continue
        _mname="${_mf##*/}"
        [[ "$_mname" =~ ^([0-9]+)-([0-9]+)-([a-f0-9]{32})$ ]] || continue
        _mbp="${BASH_REMATCH[1]}"
        _msp="${BASH_REMATCH[2]}"
        _mtok="${BASH_REMATCH[3]}"
        IFS='|' read -r _tok _mip < "$_mf" || continue
        [[ "$_tok" == "$_mtok" && -n "$_mip" ]] || continue
        _mip=$(_cek_norm_ip "$_mip")
        _cek_is_loopback "$_mip" && continue
        PORT_TO_REAL_IP["$_msp"]="$_mip"
        mapping_used=$((mapping_used + 1))
    done
fi
local ws_source="MAPPING"
if [ "$mapping_used" -eq 0 ]; then
    ws_source="LOG"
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
fi

# 1b. Socket idle age (ss -tnoi) supaya socket mati tidak dihitung sesi
local -A SOCKET_IDLE_SEC=()
local _last_key=""
while IFS= read -r _line; do
    if [[ "$_line" =~ ^ESTAB[[:space:]]+[0-9]+[[:space:]]+[0-9]+[[:space:]]+([^[:space:]]+)[[:space:]]+([^[:space:]]+) ]]; then
        _last_key="${BASH_REMATCH[1]}|${BASH_REMATCH[2]}"
        continue
    fi
    [ -n "$_last_key" ] || continue
    if [[ "$_line" =~ lastrcv:([0-9]+) ]]; then
        SOCKET_IDLE_SEC["$_last_key"]="${BASH_REMATCH[1]}"
        _last_key=""
    elif [[ "$_line" =~ lastsnd:([0-9]+) ]] && [ -z "${SOCKET_IDLE_SEC[$_last_key]:-}" ]; then
        SOCKET_IDLE_SEC["$_last_key"]="${BASH_REMATCH[1]}"
    fi
done < <(ss -H -tnoi 2>/dev/null)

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
local -A PS_ETIME=()
local -A PRIV_TO_CHILD=()
# Format ps bisa 5 kolom (dengan etimes) atau 4 kolom (tanpa etimes, mis. stub
# test). Kolom ketiga dideteksi numerik untuk membedakannya.
while read -r pid ppid f3 f4 f5; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    local etime owner args
    if [[ "$f3" =~ ^[0-9]+$ ]]; then
        etime="$f3"; owner="$f4"; args="$f5"
    else
        etime=0; owner="$f3"; args="$f4${f5:+ $f5}"
    fi
    PS_USER["$pid"]="$owner"
    PS_ARGS["$pid"]="$args"
    PS_ETIME["$pid"]="$etime"
    if [[ "$owner" != "root" && "$owner" != "sshd" && "$args" == sshd:* ]]; then
        PRIV_TO_CHILD["$ppid"]="$pid"
    fi
done < <(ps -eo pid=,ppid=,etimes=,user:64=,args= 2>/dev/null)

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
local -A USER_IDENT=()        # "user|identity" -> 1 kalau ada peer aktif
local -A USER_IDENT_GROUP=()  # "user|identity" -> grup /16 atau /64
local -A USER_IDENT_SHOW=()   # "user|identity" -> alamat yang ditampilkan
local -A USER_IDENT_IDLE=()   # "user|identity" -> detik idle (> ambang)
local -A USER_PROTO=()
local -A USER_UNKNOWN_N=()
local -A USER_MAPPED_N=()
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
    local session_age=0
    if [ "$is_sshd" -eq 1 ]; then
        for p in $pids; do
            local owner="${PS_USER[$p]:-}"
            if [[ -n "$owner" && "$owner" != "root" && "$owner" != "sshd" ]]; then
                user="$owner"
                session_age="${PS_ETIME[$p]:-0}"
                break
            fi
        done
        if [ -z "$user" ]; then
            for p in $pids; do
                local child="${PRIV_TO_CHILD[$p]:-}"
                if [ -n "$child" ]; then
                    user="${PS_USER[$child]:-}"
                    session_age="${PS_ETIME[$child]:-${PS_ETIME[$p]:-0}}"
                    break
                fi
            done
        fi
    elif [ "$is_dropbear" -eq 1 ]; then
        _cek_load_dropbear
        user="${DROPBEAR_KEY_TO_USER[${remote_ip}:${remote_port}]:-}"
        for p in $pids; do
            [ "${PS_ETIME[$p]:-0}" != "0" ] && session_age="${PS_ETIME[$p]:-0}"
        done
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

    # Menu ini menampilkan sesi nyata apa adanya; penilaian usia/idle milik
    # tendang.sh. Socket lama tetap tampil supaya operator tidak buta.
    if _cek_is_loopback "$real_ip"; then
        USER_UNKNOWN_N["$user"]=$(( ${USER_UNKNOWN_N[$user]:-0} + 1 ))
        continue
    fi

    local idle_sec="${SOCKET_IDLE_SEC["${local_addr}|${remote_addr}"]:-}"
    [[ "$idle_sec" =~ ^[0-9]+$ ]] || idle_sec=""

    local ident group id_key
    ident=$(_cek_identity "$real_ip")
    group=$(_cek_group_key "$real_ip")
    id_key="${user}|${ident}"
    USER_IDENT["$id_key"]=1
    USER_IDENT_GROUP["$id_key"]="$group"
    USER_IDENT_SHOW["$id_key"]="$real_ip"
    if [ -n "$idle_sec" ] && [ "$idle_sec" -gt "$active_sock_idle" ]; then
        USER_IDENT_IDLE["$id_key"]="$idle_sec"
    fi
    USER_MAPPED_N["$user"]=$(( ${USER_MAPPED_N[$user]:-0} + 1 ))
    [ -n "${USER_PROTO[$user]:-}" ] || USER_PROTO["$user"]="$([ "$is_sshd" -eq 1 ] && echo sshd || echo dropbear)"
done < <(ss -H -tnp 2>/dev/null)

# 4. Collapse CGNAT /16 dan hitung estimasi perangkat
local -A GRP_DEV=()
local -A USER_V4=()
local -A USER_V6=()
for id_key in "${!USER_IDENT[@]}"; do
    local _u="${id_key%%|*}"
    local _g="${USER_IDENT_GROUP[$id_key]:-}"
    GRP_DEV["${_u}|${_g}"]="1"
done
for _gk in "${!GRP_DEV[@]}"; do
    local _u="${_gk%%|*}"
    local _g="${_gk#*|}"
    local _n=()
    for id_key in "${!USER_IDENT[@]}"; do
        [[ "${id_key%%|*}" == "$_u" ]] || continue
        [[ "${USER_IDENT_GROUP[$id_key]}" == "$_g" ]] || continue
        _n+=("x")
    done
    if [[ "$_g" == v4:* ]]; then
        USER_V4["$_u"]=$(( ${USER_V4[$_u]:-0} + 1 ))
    else
        USER_V6["$_u"]=$(( ${USER_V6[$_u]:-0} + 1 ))
    fi
done

    # Limit per user
    _cek_limit_of() {
        local u="$1" v
        v=$(awk -v user="$u" '$1==user {print $2; found=1; exit} END{if(!found) print ""}' "$limit_file" 2>/dev/null)
        if [[ ! "$v" =~ ^[0-9]+$ ]] || [ "$v" -le 0 ]; then v="$default_limit"; fi
        printf '%s' "$v"
    }

# 6. Status WARN dari tendang.sh
local -A USER_WARN=()
for _wf in "${RUN_LOCK_DIR:-/run/ssh-autokill}"/*.warn; do
    [ -e "$_wf" ] || continue
    local _wu
    _wu=$(basename "$_wf" .warn)
    local _wts
    _wts=$(awk 'NF{print $1; exit}' "$_wf" 2>/dev/null)
    [[ "$_wts" =~ ^[0-9]+$ ]] || continue
    USER_WARN["$_wu"]="$_wts"
done

# --- Header ringkasan, sejajar dengan menu cek user Xray ---
printf ' %sMode: %s%s%s | %sWS: %s%s%s | %sSesi min: %ss%s\n' \
    "$BIWhite" "$BIYellow" "Balanced (strict-ish)" "$NC" \
    "$BIWhite" \
    "$([ "$ws_source" = "MAPPING" ] && printf '%s' "$BIGreen" || printf '%s' "$BIYellow")" \
    "$ws_source" "$NC" \
    "$BIWhite" "$min_age" "$NC"
printf ' %s%-16s%s | %s%-9s%s | %s%s%s\n' \
    "$BIYellow" "Username" "$NC" "$BIYellow" "Est HP" "$NC" \
    "$BIYellow" "Pola & Status" "$NC"
_ssh_ui_divider

local _lines=0
local _total_hp=0
local _warn_cnt=0
local _unknown_cnt=0
local _over_cnt=0

for _u in $(printf '%s\n' "${!USER_V4[@]}" "${!USER_V6[@]}" "${!USER_UNKNOWN_N[@]}" | sort -u); do
    [ -n "$_u" ] || continue
    local _v4="${USER_V4[$_u]:-0}"
    local _v6="${USER_V6[$_u]:-0}"
    local _dev="$_v4"
    [ "$_v6" -gt "$_dev" ] && _dev="$_v6"
    local _unk="${USER_UNKNOWN_N[$_u]:-0}"
    local _lim
    _lim=$(_cek_limit_of "$_u")

    local _pola="SINGLE" _status="SAFE" _color="$BIGreen"
    if [ "$_dev" -eq 0 ] && [ "$_unk" -gt 0 ]; then
        _pola="LOOPBACK"
        [ "$_unk" -ge 2 ] && _pola="LOOPBACK x${_unk}"
        _status="UNKNOWN"
        _color="$BIYellow"
        _unknown_cnt=$((_unknown_cnt + 1))
        printf ' %s%-16s%s | %s%-9s%s | %s[%s]%s %s%s%s\n' \
            "$BIWhite" "$_u" "$NC" "$BIYellow" "- / ${_lim}" "$NC" \
            "$BIYellow" "$_pola" "$NC" "$_color" "$_status" "$NC"
    else
        if [ "$_dev" -gt 1 ]; then
            local _grp_spans=0
            for _gk in "${!GRP_DEV[@]}"; do
                [[ "${_gk%%|*}" == "$_u" ]] || continue
                _grp_spans=$((_grp_spans + 1))
            done
            if [ "$_grp_spans" -gt 1 ]; then _pola="MULTI-NET"; else _pola="MULTI-HP"; fi
        fi
        if [ "$_dev" -gt "$_lim" ]; then
            _status="OVER LIMIT"
            _color="$BIRed"
            _over_cnt=$((_over_cnt + 1))
        elif [ -n "${USER_WARN[$_u]:-}" ]; then
            _status="WARN 1/2"
            _color="$BIRed"
            _warn_cnt=$((_warn_cnt + 1))
        elif [ "$_dev" -eq 1 ] && [ "$_unk" -gt 0 ]; then
            _status="SAFE +UNK"
            _color="$BIYellow"
        fi
        _total_hp=$((_total_hp + _dev))
        printf ' %s%-16s%s | %s%-9s%s | %s[%s]%s %s%s%s\n' \
            "$BIWhite" "$_u" "$NC" "$BIWhite" "~${_dev}/${_lim} HP" "$NC" \
            "$BIYellow" "$_pola" "$NC" "$_color" "$_status" "$NC"
    fi
    _lines=$((_lines + 1))

    for id_key in "${!USER_IDENT[@]}"; do
        [[ "${id_key%%|*}" == "$_u" ]] || continue
        local _idle="${USER_IDENT_IDLE[$id_key]:-}"
        local _tag="LIVE" _tagcolor="$BIGreen"
        if [ -n "$_idle" ]; then
            _tag="IDLE ${_idle}s"
            _tagcolor="$BIYellow"
        fi
        printf '   %s %-36s %s[%s]%s\n' \
            "$Dim" "${USER_IDENT_SHOW[$id_key]}" \
            "$_tagcolor" "$_tag" "$NC"
    done
done

if [ "$_lines" -eq 0 ]; then
    printf ' %sNo active SSH user login%s\n' "$BIYellow" "$NC"
else
    _ssh_ui_divider
    printf ' %sActive: %s akun | Est: ~%s HP | Warn: %s | Over: %s | Unknown: %s%s\n' \
        "$BIWhite" "$_lines" "$_total_hp" "$_warn_cnt" "$_over_cnt" "$_unknown_cnt" "$NC"
fi

echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"

if [ -f "/etc/openvpn/server/openvpn-tcp.log" ]; then
        echo " "
        echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
        echo -e "${BIRed} ║                  ${BIWhite}${UWhite}> OPENVPN TCP USER LOGIN <${NC}               ${BIRed}║${NC}"
        echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
        echo -e " ${BIYellow}Username  |  IP Address  |  Connected Since${NC}"
        echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
        cat /etc/openvpn/server/openvpn-tcp.log | grep -w "^CLIENT_LIST" | cut -d ',' -f 2,3,8 | sed -e 's/,/      /g' > /tmp/vpn-login-tcp.txt
        cat /tmp/vpn-login-tcp.txt
        echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
fi

if [ -f "/etc/openvpn/server/openvpn-udp.log" ]; then
        echo " "
        echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
        echo -e "${BIRed} ║                  ${BIWhite}${UWhite}> OPENVPN UDP USER LOGIN <${NC}               ${BIRed}║${NC}"
        echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
        echo -e " ${BIYellow}Username  |  IP Address  |  Connected Since${NC}"
        echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
        cat /etc/openvpn/server/openvpn-udp.log | grep -w "^CLIENT_LIST" | cut -d ',' -f 2,3,8 | sed -e 's/,/      /g' > /tmp/vpn-login-udp.txt
        cat /tmp/vpn-login-udp.txt
        echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
fi
echo "";

rm -f /tmp/login-db-pid.txt
rm -f /tmp/login-db.txt
rm -f /tmp/vpn-login-tcp.txt
rm -f /tmp/vpn-login-udp.txt
read -n 1 -s -r -p " Press any key to back on menu"

menu-ssh
}
function member(){
clear && printf '\033[3J'
_ssh_ui_box_header "MEMBER SSH"
echo -e " ${BIYellow}USERNAME          EXP DATE          STATUS${NC}"
_ssh_ui_divider
while read expired
do
AKUN="$(echo $expired | cut -d: -f1)"
ID="$(echo $expired | grep -v nobody | cut -d: -f3)"
exp="$(format_ssh_exp "$AKUN")"
status="$(passwd -S $AKUN | awk '{print $2}' )"
if [[ $ID -ge 1000 ]]; then
if [[ "$status" = "L" ]]; then
printf " ${BIWhite}%-17s${NC} ${BIYellow}%-17s${NC} ${BIRed}%s${NC}\n" "$AKUN" "$exp" "LOCKED"
else
printf " ${BIWhite}%-17s${NC} ${BIYellow}%-17s${NC} ${BIGreen}%s${NC}\n" "$AKUN" "$exp" "UNLOCKED"
fi
fi
done < /etc/passwd
JUMLAH="$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd | wc -l)"
_ssh_ui_divider
echo -e " ${BIWhite}Account number: $JUMLAH user${NC}"
_ssh_ui_box_footer
read -n 1 -s -r -p " Press any key to back on menu"
menu-ssh
}
function renew(){
clear && printf '\033[3J'
_ssh_ui_box_header "RENEW USER SSH"
echo -e " ${BIYellow}USERNAME          EXP DATE          STATUS${NC}"
_ssh_ui_divider
while read expired
do
AKUN="$(echo $expired | cut -d: -f1)"
ID="$(echo $expired | grep -v nobody | cut -d: -f3)"
exp="$(format_ssh_exp "$AKUN")"
status="$(passwd -S $AKUN | awk '{print $2}' )"
if [[ $ID -ge 1000 ]]; then
if [[ "$status" = "L" ]]; then
printf " ${BIWhite}%-17s${NC} ${BIYellow}%-17s${NC} ${BIRed}%s${NC}\n" "$AKUN" "$exp" "LOCKED"
else
printf " ${BIWhite}%-17s${NC} ${BIYellow}%-17s${NC} ${BIGreen}%s${NC}\n" "$AKUN" "$exp" "UNLOCKED"
fi
fi
done < /etc/passwd
_ssh_ui_box_footer
echo
read -p " Username : " User
egrep "^$User" /etc/passwd >/dev/null
if [ $? -eq 0 ]; then
read -p " Day Extend : " Days
fallback=$(LC_ALL=C chage -l "$User" | awk -F': ' '/Account expires/{print $2}')
current_exp=$(account_expiry_lookup "$User" ssh "$fallback") || current_exp=0
if ! Expire_On=$(account_expiry_target "$Days" "$current_exp"); then
    echo "Invalid renewal duration"; return 1
fi
account_expiry_fields "$Expire_On" || return 1
Expiration="$EXPIRY_OS_DATE"
Expiration_Display="$EXPIRY_DISPLAY"
was_locked=$(passwd -S "$User" 2>/dev/null | awk '{print $2}')
if ! usermod -e "$Expiration" "$User"; then
    echo "Failed to update system expiry"; return 1
fi
if ! account_expiry_store "$User" "$Expire_On" ssh; then
    echo "Failed to save expiry database"; return 1
fi
passwd -u "$User"
if [[ "$was_locked" == "L" ]]; then
    rm -f "/tmp/lock-$User" "/run/ssh-autokill/$User.unlock" "/run/ssh-autokill/$User.warn" 2>/dev/null || true
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $User - UNLOCKED (renewed)" >> /root/log-limit.txt 2>/dev/null || true
    if declare -F send_account_status_notif >/dev/null 2>&1; then
        send_account_status_notif "ssh" "$User" "unlocked" "renewed" "{\"previous_lock\":\"multi_ip\"}"
    fi
fi
clear && printf '\033[3J'
_ssh_ui_box_header "RENEW USER SSH"
echo -e ""
echo -e " ${BIYellow}Username    : ${BIWhite}$User${NC}"
echo -e " ${BIYellow}Days Added  : ${BICyan}$Days Days${NC}"
echo -e " ${BIYellow}Expires on  : ${BIGreen}$Expiration_Display${NC}"
echo -e ""
_ssh_ui_box_footer
else
clear && printf '\033[3J'
_ssh_ui_box_header "RENEW USER SSH"
echo -e ""
echo -e " ${BIRed}Username Doesnt Exist${NC}"
echo -e ""
_ssh_ui_box_footer
fi
read -n 1 -s -r -p " Press any key to back on menu"
menu-ssh
}
function autokill(){
clear && printf '\033[3J'
Info="${BIGreen}[ON]${NC}"
Error="${BIRed}[OFF]${NC}"
cek=$(grep -c -E "^# Autokill" /etc/cron.d/tendang)
if [[ "$cek" = "1" ]]; then
sts="${Info}"
else
sts="${Error}"
fi
clear && printf '\033[3J'
_ssh_ui_box_header "AUTOKILL SSH"
echo -e " ${BIYellow}Status Autokill : ${sts}"
_ssh_ui_divider
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} AutoKill After 5 Minutes                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} AutoKill After 10 Minutes                        ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} AutoKill After 15 Minutes                        ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Turn Off AutoKill/MultiLogin                     ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Menu                                             ${BIRed}║${NC}"
_ssh_ui_box_footer
echo -e ""
read -p " Select From Options [1-4 or x] : " AutoKill
echo -e ""
case $AutoKill in
                1|01)
                echo -e ""
                sleep 1
                clear && printf '\033[3J'
                echo "# Autokill" > /etc/cron.d/tendang
                mkdir -p /etc/ssh /run/ssh-autokill
                rm -f /run/ssh-autokill/lastscan /run/ssh-autokill/*.warn
                echo "5" > /etc/ssh/autokill-duration.conf
                echo "* * * * *  root /usr/bin/tendang" >>/etc/cron.d/tendang && chmod 644 /etc/cron.d/tendang
                echo "" > /root/log-limit.txt
                _ssh_ui_divider
                echo -e " ${BIGreen}AutoKill Lock : ${BIWhite}5 Minutes ${BIYellow}(Check: 5m)${NC}"
                _ssh_ui_divider
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1
                ;;
                2|02)
                echo -e ""
                sleep 1
                clear && printf '\033[3J'
                echo "# Autokill" > /etc/cron.d/tendang
                mkdir -p /etc/ssh /run/ssh-autokill
                rm -f /run/ssh-autokill/lastscan /run/ssh-autokill/*.warn
                echo "10" > /etc/ssh/autokill-duration.conf
                echo "* * * * *  root /usr/bin/tendang" >>/etc/cron.d/tendang && chmod 644 /etc/cron.d/tendang
                echo "" > /root/log-limit.txt
                _ssh_ui_divider
                echo -e " ${BIGreen}AutoKill Lock : ${BIWhite}10 Minutes ${BIYellow}(Check: 5m)${NC}"
                _ssh_ui_divider
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1
                ;;
                3|03)
                echo -e ""
                sleep 1
                clear && printf '\033[3J'
                echo "# Autokill" > /etc/cron.d/tendang
                mkdir -p /etc/ssh /run/ssh-autokill
                rm -f /run/ssh-autokill/lastscan /run/ssh-autokill/*.warn
                echo "15" > /etc/ssh/autokill-duration.conf
                echo "* * * * *  root /usr/bin/tendang" >>/etc/cron.d/tendang && chmod 644 /etc/cron.d/tendang
                echo "" > /root/log-limit.txt
                _ssh_ui_divider
                echo -e " ${BIGreen}AutoKill Lock : ${BIWhite}15 Minutes ${BIYellow}(Check: 5m)${NC}"
                _ssh_ui_divider
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1
                ;;
                4|04)
                rm -fr /etc/cron.d/tendang /etc/cron.d/tendan
                rm -f /etc/ssh/autokill-duration.conf
                rm -rf /run/ssh-autokill
                echo "" > /root/log-limit.txt
                _ssh_ui_divider
                echo -e " ${BIRed}AutoKill MultiLogin Turned Off${NC}"
                _ssh_ui_divider
                service cron reload >/dev/null 2>&1
                service cron restart >/dev/null 2>&1
                ;;
                x|X)
                menu-ssh
                ;;
                *)
                echo -e " ${BIRed}Please enter a correct number${NC}"
                ;;
        esac
read -n 1 -s -r -p " Press any key to back on menu"
menu-ssh
}
function editlimit(){
clear && printf '\033[3J'
_ssh_ui_box_header "EDIT LIMIT LOGIN SSH"
read -p " Username : " Login
if id -u "$Login" >/dev/null 2>&1; then
        read -p " Limit login (1/2/3) : " limitlogin
        if [ -z "$limitlogin" ]; then
                limitlogin=1
        fi
        limit_file="/etc/ssh/limit-user.conf"
        mkdir -p /etc/ssh
        if [ -f "$limit_file" ]; then
                awk -v user="$Login" '$1!=user' "$limit_file" > "${limit_file}.tmp" && mv "${limit_file}.tmp" "$limit_file"
        fi
        echo "$Login $limitlogin" >> "$limit_file"
        _ssh_ui_divider
        echo -e " ${BIGreen}Limit login ${BIWhite}$Login ${BIGreen}diatur ke ${BICyan}$limitlogin${NC}"
        _ssh_ui_box_footer
else
        _ssh_ui_divider
        echo -e " ${BIRed}Username Doesnt Exist${NC}"
        _ssh_ui_box_footer
fi
read -n 1 -s -r -p " Press any key to back on menu"
menu-ssh
}
function manual_lock_unlock(){
clear && printf '\033[3J'
_ssh_ui_box_header "MANUAL LOCK/UNLOCK SSH"
echo ""
read -p " Username : " Login
if id -u "$Login" >/dev/null 2>&1; then
    status=$(passwd -S "$Login" | awk '{print $2}')
    if [[ "$status" == "L" ]]; then
        echo -e " ${BIYellow}Status saat ini : ${BIRed}[LOCKED]${NC}"
        read -p " Apakah anda ingin meng-UNLOCK user ini? (y/n) : " confirm
        if [[ "$confirm" == "y" || "$confirm" == "Y" ]]; then
            usermod -U "$Login"
            mkdir -p /run/ssh-autokill
            rm -f "/tmp/lock-$Login" "/run/ssh-autokill/$Login.unlock" "/run/ssh-autokill/$Login.warn"
            echo "$(date '+%Y-%m-%d %H:%M:%S') - $Login - UNLOCKED (manual)" >> /root/log-limit.txt
            if declare -F send_account_status_notif >/dev/null 2>&1; then
                send_account_status_notif "ssh" "$Login" "unlocked" "manual" "{\"previous_lock\":\"multi_ip\"}"
            fi
            echo -e " ${BIGreen}User $Login telah di-UNLOCK.${NC}"
        else
            echo -e " ${BIYellow}Dibatalkan.${NC}"
        fi
    else
        echo -e " ${BIYellow}Status saat ini : ${BIGreen}[UNLOCKED]${NC}"
        read -p " Apakah anda ingin meng-LOCK user ini? (y/n) : " confirm
        if [[ "$confirm" == "y" || "$confirm" == "Y" ]]; then
            usermod -L "$Login"
            touch "/tmp/lock-$Login"
            pkill -u "$Login"
            if declare -F send_account_status_notif >/dev/null 2>&1; then
                send_account_status_notif "ssh" "$Login" "locked" "manual" "{}"
            fi
            echo -e " ${BIRed}User $Login telah di-LOCK dan sesi diputus.${NC}"
        else
            echo -e " ${BIYellow}Dibatalkan.${NC}"
        fi
    fi
else
    echo -e " ${BIRed}Username tidak ditemukan.${NC}"
fi
_ssh_ui_box_footer
read -n 1 -s -r -p " Press any key to back on menu"
menu-ssh
}

function trialssh(){
    clear && printf '\033[3J'
    _ssh_ui_box_header "TRIAL SSH"

    rand_suffix=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)
    user="trialSSH${rand_suffix}"
    pass=$(head /dev/urandom | tr -dc A-Za-z0-9 | head -c 3)

    read -p "Masa Aktif (Menit): " masa_aktif_menit

    if [[ -z "$masa_aktif_menit" || ! "$masa_aktif_menit" =~ ^[0-9]+$ ]]; then
        echo -e "${EROR} Input tidak valid!"
        sleep 2
        menu-ssh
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
    _ssh_ui_box_header "TRIAL SSH ACCOUNT"
    echo -e " ${BIYellow}Username   : ${BIWhite}$user${NC}"
    echo -e " ${BIYellow}Password   : ${BIWhite}$pass${NC}"
    echo -e " ${BIYellow}Expired    : ${BIGreen}$masa_aktif_menit Menit${NC}"
    _ssh_ui_divider
    echo -e " ${BIYellow}Host       : ${BIWhite}$domain${NC}"
    echo -e " ${BIYellow}OpenSSH    : ${BICyan}$opensh${NC}"
    echo -e " ${BIYellow}Dropbear   : ${BICyan}$db${NC}"
    echo -e " ${BIYellow}SSH-WS     : ${BICyan}$portsshws${NC}"
    echo -e " ${BIYellow}SSH-SSL-WS : ${BICyan}$wsssl${NC}"
    echo -e " ${BIYellow}SSL/TLS    : ${BICyan}$ssl${NC}"
    echo -e " ${BIYellow}UDPGW      : ${BICyan}7100-7300${NC}"
    _ssh_ui_divider
    echo -e " ${BIYellow}Payload WS :${NC}"
    echo -e " ${BICyan}GET / [protocol][crlf]Host: $domain[crlf]Connection: Keep-Alive[crlf]Connection: Upgrade[crlf]Upgrade: websocket[crlf][crlf]${NC}"
    _ssh_ui_box_footer

    read -n 1 -s -r -p " Press any key to back on menu"
    menu-ssh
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
12) clear && printf '\033[3J' ; slowdns ; menu-ssh ;;
0|x|X|"") clear && printf '\033[3J' ; menu ;;
*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu-ssh ;;
esac
