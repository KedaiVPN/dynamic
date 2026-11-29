#!/bin/bash
# =========================================
# Quick Setup | Script Setup Manager
# Edition : Stable Edition V1.0
# Auther  : Kedai SSH
# (C) Copyright 2022
# =========================================

clear && printf '\033[3J'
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
export Server_URL="raw.githubusercontent.com/KedaiVPN/dynamic/main/test"
export Server1_URL="raw.githubusercontent.com/KedaiVPN/dynamic/main/limit"
export Server_Port="443"
export Server_IP="underfined"
export Script_Mode="Stable"
export Auther=".geovpn"

# // Root Checking
if [ "${EUID}" -ne 0 ]; then
		echo -e "${EROR} Please Run This Script As Root User !"
		exit 1
fi

# // Exporting IP Address
export IP=$( curl -s https://ipinfo.io/ip/ )

# // Exporting Network Interface
export NETWORK_IFACE="$(ip route show to default | awk '{print $5}')"



export DEBIAN_FRONTEND=noninteractive
MYIP=$(curl -sS ifconfig.me);
IP=$(curl -s ipinfo.io/ip )
IP=$(curl -sS ipv4.icanhazip.com)
IP=$(curl -sS ifconfig.me )
MYIP2="s/xxxxxxxxx/$MYIP/g";
NET=$(ip -o $ANU -4 route show to default | awk '{print $5}');
source /etc/os-release
ver=$VERSION_ID

#detail nama perusahaan
country=ID
state=Indonesia
locality=Indonesia
organization=www.aixxy.codes
organizationalunit=www.aixxy.codes
commonname=www.aixxy.codes
email=admin@aixxy.com

download_with_retry() {
    local url="$1"
    local dest="$2"
    local max_attempts="${3:-5}"
    local delay="${4:-2}"
    local tmp_file
    local attempt=1

    mkdir -p "$(dirname "$dest")"
    tmp_file=$(mktemp "${dest}.tmp.XXXXXX") || return 1

    while [ "$attempt" -le "$max_attempts" ]; do
        rm -f "$tmp_file"
        if command -v wget >/dev/null 2>&1; then
            if wget -q --timeout=20 --tries=1 -O "$tmp_file" "$url" && [ -s "$tmp_file" ]; then
                mv -f "$tmp_file" "$dest"
                return 0
            fi
        fi
        rm -f "$tmp_file"
        if command -v curl >/dev/null 2>&1; then
            if curl -fsSL --connect-timeout 15 --max-time 120 -o "$tmp_file" "$url" && [ -s "$tmp_file" ]; then
                mv -f "$tmp_file" "$dest"
                return 0
            fi
        fi
        rm -f "$tmp_file"
        if [ "$attempt" -lt "$max_attempts" ]; then
            sleep "$delay"
        fi
        attempt=$((attempt + 1))
    done
    return 1
}

apt_with_retry() {
    local max_attempts=3
    local attempt=1
    while [ "$attempt" -le "$max_attempts" ]; do
        if DEBIAN_FRONTEND=noninteractive apt-get \
            -o DPkg::Lock::Timeout=120 \
            -o Acquire::Retries=5 \
            -o Acquire::http::Timeout=30 \
            -o Acquire::https::Timeout=30 \
            "$@"; then
            return 0
        fi
        DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1 || true
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 update -y >/dev/null 2>&1 || true
        attempt=$((attempt + 1))
        sleep 2
    done
    return 1
}

# simple password minimal
download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/password" "/etc/pam.d/common-password" || exit 1
chmod +x /etc/pam.d/common-password

# go to root
cd

# Getting websocket dropbear
#wget -q -O /usr/local/bin/ws-dropbear "https://raw.githubusercontent.com/kenDevXD/0/main/ws-dropbear"
#chmod +x /usr/local/bin/ws-dropbear

# Installing Service
#cat > /etc/systemd/system/ws-dropbear.service << END
#[Unit]
#Description=Ssh Websocket By Akhir Zaman
#Documentation=https://xnxx.com
#After=network.target nss-lookup.target

#[Service]
#Type=simple
#User=root
#CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
#AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
#NoNewPrivileges=true
#ExecStart=/usr/bin/python3 -O /usr/local/bin/ws-dropbear 8880
#Restart=on-failure

#[Install]
#WantedBy=multi-user.target
#END

#systemctl daemon-reload >/dev/null 2>&1
#systemctl enable ws-dropbear >/dev/null 2>&1
#systemctl start ws-dropbear >/dev/null 2>&1
#systemctl restart ws-dropbear >/dev/null 2>&1

clear && printf '\033[3J'

# Getting websocket ssl stunnel
download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/ws-stunnel" "/usr/local/bin/ws-stunnel" || exit 1
chmod +x /usr/local/bin/ws-stunnel

# Installing Service Ovpn Websocket
cat > /etc/systemd/system/ws-stunnel.service << END
[Unit]
Description=Ovpn Websocket By Akhir Zaman
Documentation=https://xnxx.com
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/bin/python3 -O /usr/local/bin/ws-stunnel
Restart=on-failure

[Install]
WantedBy=multi-user.target
END

systemctl daemon-reload >/dev/null 2>&1
systemctl enable ws-stunnel >/dev/null 2>&1
systemctl start ws-stunnel >/dev/null 2>&1
systemctl restart ws-stunnel >/dev/null 2>&1

clear && printf '\033[3J'

cat > /etc/systemd/system/rc-local.service <<-END
[Unit]
Description=/etc/rc.local
ConditionPathExists=/etc/rc.local
[Service]
Type=forking
ExecStart=/etc/rc.local start
TimeoutSec=0
StandardOutput=tty
RemainAfterExit=yes
SysVStartPriority=99
[Install]
WantedBy=multi-user.target
END

# nano /etc/rc.local
cat > /etc/rc.local <<-END
#!/bin/sh -e
# rc.local
# By default this script does nothing.
exit 0
END

# Ubah izin akses
chmod +x /etc/rc.local
echo -e "
"
date
echo ""
# enable rc local
sleep 1
echo -e "[ ${green}INFO${NC} ] Checking... "
sleep 2
sleep 1
echo -e "[ ${green}INFO$NC ] Enable system rc local"
systemctl enable rc-local >/dev/null 2>&1
systemctl start rc-local.service >/dev/null 2>&1

# disable ipv6
sleep 1
echo -e "[ ${green}INFO$NC ] Disable ipv6"
echo 1 > /proc/sys/net/ipv6/conf/all/disable_ipv6 >/dev/null 2>&1
sed -i '$ i\echo 1 > /proc/sys/net/ipv6/conf/all/disable_ipv6' /etc/rc.local >/dev/null 2>&1

# set time GMT +7
sleep 1
echo -e "[ ${green}INFO$NC ] Set zona local time to Asia/Jakarta GMT+7"
ln -fs /usr/share/zoneinfo/Asia/Jakarta /etc/localtime

# set locale
sed -i 's/AcceptEnv/#AcceptEnv/g' /etc/ssh/sshd_config

# install badvpn
tesmatch=`screen -list | awk  '{print $1}' | grep -ow "badvpn" | sort | uniq`
if [ "$tesmatch" = "badvpn" ]; then
sleep 1
echo -e "[ ${green}INFO$NC ] Screen badvpn detected"
rm /root/screenlog > /dev/null 2>&1
    runningscreen=( `screen -list | awk  '{print $1}' | grep -w "badvpn"` ) # sed 's/\.[^ ]*/ /g'
    for actv in "${runningscreen[@]}"
    do
        cek=( `screen -list | awk  '{print $1}' | grep -w "badvpn"` )
        if [ "$cek" = "$actv" ]; then
        for sama in "${cek[@]}"; do
            sleep 1
            screen -XS $sama quit > /dev/null 2>&1
            echo -e "[ ${red}CLOSE$NC ] Closing screen $sama"
        done 
        fi
    done
else
echo -ne
fi
cd
echo -e "[ ${green}INFO$NC ] Installing badvpn for game support..."
#wget -q -O /usr/bin/badvpn-udpgw "https://raw.githubusercontent.com/kenDevXD/0/main/badvpn-udpgw64"
download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/newudpgw" "/usr/bin/badvpn-udpgw" || exit 1
chmod +x /usr/bin/badvpn-udpgw  >/dev/null 2>&1
pkill -x badvpn-udpgw >/dev/null 2>&1 || true
sed -i '/badvpn-udpgw/d' /etc/rc.local 2>/dev/null || true
cat > /etc/systemd/system/badvpn-udpgw@.service << 'UDPGWEOF'
[Unit]
Description=BadVPN UDPGW on port %i
After=network.target

[Service]
Type=simple
User=nobody
Group=nogroup
ExecStart=/usr/bin/badvpn-udpgw --listen-addr 127.0.0.1:%i --max-clients 1000 --max-connections-for-client 1000 --client-socket-sndbuf 0 --loglevel warning
Restart=always
RestartSec=2s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
UDPGWEOF
chmod 644 /etc/systemd/system/badvpn-udpgw@.service
systemctl daemon-reload >/dev/null 2>&1
systemctl enable --now badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1 || true
systemctl restart rc-local.service >/dev/null 2>&1 || true

# /etc/ssh/sshd_config
sed -i 's/Port 22/Port 22/g' /etc/ssh/sshd_config
sed -i '/Port 22/a Port 2253' /etc/ssh/sshd_config
echo "Port 22" >> /etc/ssh/sshd_config
echo "Port 40000" >> /etc/ssh/sshd_config
echo "X11Forwarding yes" >> /etc/ssh/sshd_config
echo "AllowTcpForwarding yes" >> /etc/ssh/sshd_config
echo "PermitRootLogin yes" >> /etc/ssh/sshd_config
echo "PubkeyAuthentication yes" >> /etc/ssh/sshd_config
echo "PasswordAuthentication yes" >> /etc/ssh/sshd_config
sed -i 's/#AllowTcpForwarding yes/AllowTcpForwarding yes/g' /etc/ssh/sshd_config
sed -i 's/PasswordAuthentication no/PasswordAuthentication yes/g' /etc/ssh/sshd_config
rm -f /etc/ssh/sshd_config.d/60-cloudimg-settings.conf

# SlowDNS Handshake Optimization
if ! grep -q "SlowDNS Handshake Optimization" /etc/ssh/sshd_config; then
    cat >> /etc/ssh/sshd_config << 'SSHEOF'

# SlowDNS Handshake Optimization
KexAlgorithms curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,diffie-hellman-group14-sha256,diffie-hellman-group-exchange-sha256
Ciphers chacha20-poly1305@openssh.com,aes128-ctr,aes256-ctr
MACs hmac-sha2-256-etm@openssh.com,hmac-sha2-256,hmac-sha1
HostKeyAlgorithms ssh-ed25519,ecdsa-sha2-nistp256,rsa-sha2-256,ssh-rsa
MaxStartups 60:30:200
SSHEOF
fi
if ! grep -qE '^[[:space:]]*MaxStartups[[:space:]]+60:30:200' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*MaxStartups[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'MaxStartups 60:30:200\n' >> /etc/ssh/sshd_config
fi
if ! grep -qE '^[[:space:]]*ClientAliveInterval[[:space:]]+20' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*ClientAliveInterval[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'ClientAliveInterval 20\n' >> /etc/ssh/sshd_config
fi
if ! grep -qE '^[[:space:]]*ClientAliveCountMax[[:space:]]+3' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*ClientAliveCountMax[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'ClientAliveCountMax 3\n' >> /etc/ssh/sshd_config
fi
if ! grep -qE '^[[:space:]]*TCPKeepAlive[[:space:]]+yes' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*TCPKeepAlive[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'TCPKeepAlive yes\n' >> /etc/ssh/sshd_config
fi

systemctl daemon-reload >/dev/null 2>&1
systemctl start ssh >/dev/null 2>&1
systemctl restart ssh >/dev/null 2>&1

# install dropbear
sleep 1
echo -e "[ ${green}INFO$NC ] Settings Dropbear"
if ! dpkg -s dropbear >/dev/null 2>&1 || [ ! -x /usr/sbin/dropbear ] || [ ! -f /etc/init.d/dropbear ]; then
    echo -e "[ ${green}INFO$NC ] Paket dropbear belum terpasang, menginstall dropbear..."
    apt_with_retry update -y >/dev/null 2>&1 || true
    if ! apt_with_retry install -y dropbear; then
        echo -e "[ ${RED}ERROR${NC} ] Gagal menginstall paket dropbear!"
        exit 1
    fi
fi
cat > /etc/default/dropbear <<-END
NO_START=0
DROPBEAR_PORT=143
DROPBEAR_EXTRA_ARGS="-b /etc/issue.net -p 109 -p 58080"
DROPBEAR_BANNER="/etc/issue.net"
DROPBEAR_RECEIVE_WINDOW=65536
END
systemctl unmask dropbear >/dev/null 2>&1 || true
systemctl daemon-reload >/dev/null 2>&1
systemctl enable dropbear >/dev/null 2>&1
systemctl restart dropbear >/dev/null 2>&1 || /etc/init.d/dropbear restart >/dev/null 2>&1 || true
cekker=$(cat /etc/shells | grep -w "/bin/false")
if [[ "$cekker" = "/bin/false" ]];then
echo -ne
else
echo "/bin/false" >> /etc/shells
echo "/usr/sbin/nologin" >> /etc/shells
fi

# Install Stunnel4
cd /root/
killall -9 stunnel4 >/dev/null 2>&1
killall -9 stunnel5 >/dev/null 2>&1
killall -9 stunnel >/dev/null 2>&1

# Install stunnel package and clean old certs
apt_with_retry -f install -y >/dev/null 2>&1 || true
apt_with_retry install -y stunnel4
mkdir -p /etc/stunnel
rm -f /etc/stunnel/stunnel.conf

# Membuat Sertifikat TLS khusus Stunnel agar tidak bentrok akses file dengan Xray/HAProxy
openssl req -new -newkey rsa:2048 -days 3650 -nodes -x509 \
    -subj "/C=ID/ST=Indonesia/L=Jakarta/O=VPN/OU=Premium/CN=Vpn-Premium" \
    -keyout /etc/stunnel/stunnel.pem \
    -out /etc/stunnel/stunnel.pem >/dev/null 2>&1
chmod 600 /etc/stunnel/stunnel.pem

# Download Config Stunnel4
cat > /etc/stunnel/stunnel.conf <<-END
pid = /run/stunnel4.pid
cert = /etc/stunnel/stunnel.pem
client = no
socket = a:SO_REUSEADDR=1
socket = l:TCP_NODELAY=1
socket = r:TCP_NODELAY=1

[dropbear]
accept = 447
connect = 127.0.0.1:109

[openssh]
accept = 777
connect = 127.0.0.1:22

[openvpn]
accept = 442
connect = 127.0.0.1:1194

END

# Konfigurasi Stunnel4
sed -i 's/ENABLED=0/ENABLED=1/g' /etc/default/stunnel4
systemctl daemon-reload >/dev/null 2>&1
systemctl stop stunnel4 >/dev/null 2>&1
systemctl enable stunnel4 >/dev/null 2>&1
systemctl start stunnel4 >/dev/null 2>&1
systemctl restart stunnel4 >/dev/null 2>&1

# Install bbr
sleep 1
echo -e "[ ${green}INFO$NC ] Install bbr"
#Optimasi Speed Mod By Kedai SSH
Add_To_New_Line(){
	if [ "$(tail -n1 $1 | wc -l)" == "0"  ];then
		echo "" >> "$1"
	fi
	echo "$2" >> "$1"
}

Check_And_Add_Line(){
	if [ -z "$(cat "$1" | grep "$2")" ];then
		Add_To_New_Line "$1" "$2"
	fi
}

Install_BBR(){
echo "#############################################"
echo "Install TCP_BBR..."
if [ -n "$(lsmod | grep bbr)" ];then
echo "TCP_BBR sudah diinstall."
echo "#############################################"
return 1
fi
echo "Mulai menginstall TCP_BBR..."
modprobe tcp_bbr
Add_To_New_Line "/etc/modules-load.d/modules.conf" "tcp_bbr"
Add_To_New_Line "/etc/sysctl.conf" "net.core.default_qdisc = fq"
Add_To_New_Line "/etc/sysctl.conf" "net.ipv4.tcp_congestion_control = bbr"
sysctl -p
if [ -n "$(sysctl net.ipv4.tcp_available_congestion_control | grep bbr)" ] && [ -n "$(sysctl net.ipv4.tcp_congestion_control | grep bbr)" ] && [ -n "$(lsmod | grep "tcp_bbr")" ];then
	echo "TCP_BBR Install Success."
else
	echo "Gagal menginstall TCP_BBR."
fi
echo "#############################################"
}

Optimize_Parameters(){
echo "#############################################"
echo "Optimasi Parameters..."
Check_And_Add_Line "/etc/security/limits.conf" "* soft nofile 51200"
Check_And_Add_Line "/etc/security/limits.conf" "* hard nofile 51200"
Check_And_Add_Line "/etc/security/limits.conf" "root soft nofile 51200"
Check_And_Add_Line "/etc/security/limits.conf" "root hard nofile 51200"
Check_And_Add_Line "/etc/sysctl.conf" "fs.file-max = 51200"
Check_And_Add_Line "/etc/sysctl.conf" "net.core.somaxconn = 65535"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_syncookies = 1"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_tw_reuse = 1"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_fin_timeout = 15"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_keepalive_time = 1200"
sed -i '/^[[:space:]]*net\.ipv4\.ip_local_port_range[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.ip_local_reserved_ports[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-xray-ports.conf << 'EOF'
net.ipv4.ip_local_port_range = 11000 65000
net.ipv4.ip_local_reserved_ports = 10000-10100
EOF
sysctl -w net.ipv4.ip_local_port_range="11000 65000" >/dev/null 2>&1 || true
sysctl -w net.ipv4.ip_local_reserved_ports="10000-10100" >/dev/null 2>&1 || true
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_max_syn_backlog = 65535"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_max_tw_buckets = 2000000"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_fastopen = 3"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_mem = 25600 51200 102400"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_rmem = 4096 87380 67108864"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_wmem = 4096 65536 67108864"
Check_And_Add_Line "/etc/sysctl.conf" "net.ipv4.tcp_mtu_probing = 1"
Check_And_Add_Line "/etc/sysctl.conf" "net.netfilter.nf_conntrack_max = 2000000"
sed -i '/^[[:space:]]*net\.core\.rmem_default[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.wmem_default[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.rmem_max[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.wmem_max[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.netdev_max_backlog[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-udp-buffer.conf << 'EOF'
net.core.rmem_default = 8388608
net.core.wmem_default = 8388608
net.core.rmem_max = 67108864
net.core.wmem_max = 67108864
net.core.netdev_max_backlog = 250000
EOF
sysctl -w net.core.rmem_default=8388608 >/dev/null 2>&1 || true
sysctl -w net.core.wmem_default=8388608 >/dev/null 2>&1 || true
sysctl -w net.core.rmem_max=67108864 >/dev/null 2>&1 || true
sysctl -w net.core.wmem_max=67108864 >/dev/null 2>&1 || true
sysctl -w net.core.netdev_max_backlog=250000 >/dev/null 2>&1 || true
sysctl --system >/dev/null 2>&1 || true
echo "Optimasi Parameters Selesai."
echo "#############################################"
}
Install_BBR
Optimize_Parameters
sleep 1
echo -e "[ ${green}INFO$NC ] Install successfully..."

# Limit systemd journal to 100MB and merge user-* journals into system.journal
if [ -d /etc/systemd ]; then
    mkdir -p /etc/systemd/journald.conf.d
    cat > /etc/systemd/journald.conf.d/99-limit.conf << 'JRNEOF'
[Journal]
SystemMaxUse=100M
RuntimeMaxUse=50M
SplitMode=none
JRNEOF
    if command -v systemctl >/dev/null 2>&1; then
        systemctl restart systemd-journald >/dev/null 2>&1 || true
    fi
    rm -f /var/log/journal/*/user-*.journal /run/log/journal/*/user-*.journal 2>/dev/null || true
    if command -v journalctl >/dev/null 2>&1; then
        journalctl --rotate >/dev/null 2>&1 || true
        journalctl --vacuum-size=100M >/dev/null 2>&1 || true
    fi
fi

# install fail2ban
if [ ! -d /etc/fail2ban ] || ! command -v fail2ban-server >/dev/null 2>&1; then
    echo -e "[ ${green}INFO$NC ] Paket fail2ban belum terpasang, menginstall fail2ban & python3-systemd..."
    apt_with_retry update -y >/dev/null 2>&1 || true
    apt_with_retry install -y fail2ban python3-systemd python3-pyinotify whois || true
fi
if [ -d /etc/fail2ban ]; then
    if ! python3 -c "import systemd.journal" >/dev/null 2>&1; then
        apt_with_retry update -y >/dev/null 2>&1 || true
        apt_with_retry install -y python3-systemd >/dev/null 2>&1 || true
    fi
    f2b_backend="auto"
    if python3 -c "import systemd.journal" >/dev/null 2>&1; then
        f2b_backend="systemd"
    fi
    cat > /etc/fail2ban/jail.local << F2BEOF
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1

[sshd]
enabled = true
port = 22,2253,40000
backend = ${f2b_backend}
F2BEOF
    systemctl unmask fail2ban >/dev/null 2>&1 || true
    systemctl enable fail2ban >/dev/null 2>&1 || true
else
    echo -e "[ ${RED}ERROR${NC} ] Direktori /etc/fail2ban tidak ditemukan, paket fail2ban gagal terpasang!"
    exit 1
fi
# Instal DDOS Flate
rm -fr /usr/local/ddos
mkdir -p /usr/local/ddos >/dev/null 2>&1
#clear && printf '\033[3J'
sleep 1
echo -e "[ ${green}INFO$NC ] Install DOS-Deflate"
sleep 1
echo -e "[ ${green}INFO$NC ] Downloading source files..."
download_with_retry "http://www.inetbase.com/scripts/ddos/ddos.conf" "/usr/local/ddos/ddos.conf" 2 1 || true
download_with_retry "http://www.inetbase.com/scripts/ddos/LICENSE" "/usr/local/ddos/LICENSE" 2 1 || true
download_with_retry "http://www.inetbase.com/scripts/ddos/ignore.ip.list" "/usr/local/ddos/ignore.ip.list" 2 1 || true
download_with_retry "http://www.inetbase.com/scripts/ddos/ddos.sh" "/usr/local/ddos/ddos.sh" 2 1 || true
if [ -s /usr/local/ddos/ddos.sh ]; then
    chmod 0755 /usr/local/ddos/ddos.sh
    cp -s /usr/local/ddos/ddos.sh /usr/local/sbin/ddos >/dev/null 2>&1 || true
    sleep 1
    echo -e "[ ${green}INFO$NC ] Create cron script every minute...."
    /usr/local/ddos/ddos.sh --cron > /dev/null 2>&1 || true
else
    echo -e "[ ${YELLOW}WARN${NC} ] Sumber DOS-Deflate eksternal tidak tersedia, melewati..."
fi
sleep 1
echo -e "[ ${green}INFO$NC ] Install successfully..."
sleep 1
echo -e "[ ${green}INFO$NC ] Config file at /usr/local/ddos/ddos.conf"

# Banner /etc/issue.net
rm -fr /etc/issue.net
rm -fr /etc/issue.net.save
sleep 1
echo -e "[ ${green}INFO$NC ] Settings banner"
download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/issue.net" "/etc/issue.net" || exit 1
chmod +x /etc/issue.net

# Membersihkan konfigurasi banner sshd yang duplikat jika ada
sed -i '/Banner \/etc\/issue.net/d' /etc/ssh/sshd_config
echo "Banner /etc/issue.net" >> /etc/ssh/sshd_config

systemctl restart ssh >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1 || true
systemctl restart dropbear >/dev/null 2>&1 || /etc/init.d/dropbear restart >/dev/null 2>&1 || true

# Blokir Torrent
echo -e "[ ${green}INFO$NC ] Set iptables"
sleep 1
sudo iptables -A FORWARD -m string --string "get_peers" --algo bm -j DROP
sudo iptables -A FORWARD -m string --string "announce_peer" --algo bm -j DROP
sudo iptables -A FORWARD -m string --string "find_node" --algo bm -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "BitTorrent" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "BitTorrent protocol" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "peer_id=" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string ".torrent" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "announce.php?passkey=" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "torrent" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "announce" -j DROP
sudo iptables -A FORWARD -m string --algo bm --string "info_hash" -j DROP
# Blokir outbound QUIC (UDP 443) khusus badvpn-udpgw (nobody) agar YouTube fallback ke TCP/443
if ! iptables -C OUTPUT -p udp -m owner --uid-owner nobody --dport 443 -m comment --comment badvpn-block-quic -j REJECT --reject-with icmp-port-unreachable >/dev/null 2>&1; then
    iptables -A OUTPUT -p udp -m owner --uid-owner nobody --dport 443 -m comment --comment badvpn-block-quic -j REJECT --reject-with icmp-port-unreachable >/dev/null 2>&1 || true
fi
sudo iptables-save > /etc/iptables.up.rules
sudo iptables-restore -t < /etc/iptables.up.rules
sudo netfilter-persistent save >/dev/null 2>&1
sudo netfilter-persistent reload >/dev/null 2>&1

# remove unnecessary files
sleep 1
echo -e "[ ${green}INFO$NC ] Clearing trash"
apt autoclean -y >/dev/null 2>&1

if dpkg -s unscd >/dev/null 2>&1; then
apt -y remove --purge unscd >/dev/null 2>&1
fi

# apt-get -y --purge remove samba* >/dev/null 2>&1
# apt-get -y --purge remove apache2* >/dev/null 2>&1
# apt-get -y --purge remove bind9* >/dev/null 2>&1
# apt-get -y remove sendmail* >/dev/null 2>&1
# apt autoremove -y >/dev/null 2>&1
# finishing
cd
echo -e "[ ${green}ok${NC} ] Restarting services"
/etc/init.d/cron restart >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting cron"
/etc/init.d/ssh restart >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting ssh"
systemctl restart dropbear >/dev/null 2>&1 || /etc/init.d/dropbear restart >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting dropbear"
systemctl restart ws-stunnel >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting ws-stunnel"
systemctl restart fail2ban >/dev/null 2>&1 || /etc/init.d/fail2ban restart >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting fail2ban"
/etc/init.d/stunnel4 restart >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting stunnel4"
systemctl restart vnstat >/dev/null 2>&1 || /etc/init.d/vnstat restart >/dev/null 2>&1
sleep 1
echo -e "[ ${green}ok${NC} ] Restarting vnstat"
# Memberi waktu agar backend server naik sebelum haproxy mengaksesnya
sleep 2
systemctl restart haproxy >/dev/null 2>&1
echo -e "[ ${green}ok${NC} ] Restarting HAProxy"
systemctl restart badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1
history -c
echo "unset HISTFILE" >> /etc/profile

cd
yellow() { echo -e "\\033[33;1m${*}\\033[0m"; }
sleep 1
yellow "SSH & OVPN install successfully"
sleep 5
clear && printf '\033[3J'
rm -fr /root/key.pem >/dev/null 2>&1
rm -fr /root/cert.pem >/dev/null 2>&1
rm -fr /root/ssh-vpn.sh >/dev/null 2>&1�
