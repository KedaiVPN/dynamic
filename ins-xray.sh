#!/bin/bash
# =========================================
# Quick Setup | Script Setup Manager
# Edition : Stable Edition V1.0
# Auther  : Kedai SSH
# (C) Copyright 2022
# =========================================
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
IP=$(curl -s ipinfo.io/ip )
IP=$(curl -sS ipv4.icanhazip.com)
IP=$(curl -sS ifconfig.me )

# // Exporting Network Interface
export NETWORK_IFACE="$(ip route show to default | awk '{print $5}')"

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


clear && printf '\033[3J'
# source /var/lib/scrz-prem/ipvps.conf # This is usually missing on fresh installs

# Fix Domain Detection Logic
mkdir -p /etc/xray
domain=""

# Try reading from file first
if [[ -f /etc/xray/domain ]]; then
    domain=$(cat /etc/xray/domain)
fi

# Try reading from ipvps.conf if still empty
if [[ -z "$domain" ]] && [[ -f /var/lib/scrz-prem/ipvps.conf ]]; then
    source /var/lib/scrz-prem/ipvps.conf
    domain=$domain # Usually exported in conf
fi

# If still empty, ask user
if [[ -z "$domain" ]]; then
    echo -e "${EROR} Domain Not Found!"
    exit 1
fi

echo -e "[ ${GREEN}INFO${NC} ] Checking... "
sleep 1
echo -e "[ ${GREEN}INFO$NC ] Setting ntpdate"
sleep 1
# domain=$(cat /root/domain) # Use the verified $domain variable instead
export DEBIAN_FRONTEND=noninteractive
echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections
apt_with_retry install -y iptables iptables-persistent || true
apt_with_retry install -y curl socat xz-utils wget apt-transport-https gnupg gnupg2 dnsutils lsb-release || true
apt_with_retry install -y socat cron bash-completion ntpdate || true
#ntpdate pool.ntp.org
ntpdate -u pool.ntp.org
apt_with_retry install -y chrony || true
timedatectl set-ntp true
#systemctl enable chronyd && systemctl restart chronyd
systemctl enable chrony && systemctl restart chrony
timedatectl set-timezone Asia/Jakarta
#chronyc sourcestats -v
#chronyc tracking -v
apt_with_retry install -y curl pwgen openssl netcat cron unzip python3 || true

# Make Folder & Log XRay & Log Trojan
rm -fr /var/log/xray
#rm -fr /var/log/trojan
rm -fr /home/vps/public_html
mkdir -p /var/log/xray
#mkdir -p /var/log/trojan
mkdir -p /home/vps/public_html
# chown www-data.www-data /var/log/xray # Moved to after touch
chown www-data.www-data /etc/xray
chmod +x /var/log/xray
#chmod +x /var/log/trojan
touch /var/log/xray/access.log
touch /var/log/xray/error.log
touch /var/log/xray/access2.log
touch /var/log/xray/error2.log
# Make Log Autokill & Log Autoreboot
rm -fr /root/log-limit.txt
rm -fr /root/log-xray-limit.txt
rm -fr /root/log-reboot.txt
touch /root/log-limit.txt
touch /root/log-xray-limit.txt
touch /root/log-reboot.txt
touch /home/limit
echo "" > /root/log-limit.txt
echo "" > /root/log-reboot.txt
mkdir -p /etc/xray/limit
touch /etc/xray/limit/vmess /etc/xray/limit/vless /etc/xray/limit/trojan
touch /etc/xray/limit/lock-vmess /etc/xray/limit/lock-vless /etc/xray/limit/lock-trojan
touch /etc/xray/limit/usage-vmess /etc/xray/limit/usage-vless /etc/xray/limit/usage-trojan

# FIX PERMISSIONS: Ensure www-data owns all logs we just created
chown -R www-data:www-data /var/log/xray
chmod -R 755 /var/log/xray

# Install Wondershaper
cd /root/
apt_with_retry install -y wondershaper make git || true
git clone https://github.com/magnific0/wondershaper.git >/dev/null 2>&1 || true
if [ -d wondershaper ]; then
    cd wondershaper
    make install >/dev/null 2>&1 || true
    cd
fi
rm -fr /root/wondershaper
echo > /home/limit

# nginx for debian & ubuntu
install_ssl(){
    if [ -f "/usr/bin/apt-get" ];then
            isDebian=`cat /etc/issue|grep Debian`
            if [ "$isDebian" != "" ];then
                    apt_with_retry install -y nginx certbot || true
                    sleep 3s
            else
                    apt_with_retry install -y nginx certbot || true
                    sleep 3s
            fi
    else
        yum install -y nginx certbot
        sleep 3s
    fi

    systemctl stop nginx.service

    if [ -f "/usr/bin/apt-get" ];then
            isDebian=`cat /etc/issue|grep Debian`
            if [ "$isDebian" != "" ];then
                    echo "A" | certbot certonly --renew-by-default --register-unsafely-without-email --standalone -d $domain
                    sleep 3s
            else
                    echo "A" | certbot certonly --renew-by-default --register-unsafely-without-email --standalone -d $domain
                    sleep 3s
            fi
    else
        echo "Y" | certbot certonly --renew-by-default --register-unsafely-without-email --standalone -d $domain
        sleep 3s
    fi
}

# Install HAProxy Config
mkdir -p /var/lib/haproxy
mkdir -p /etc/haproxy
mkdir -p /run/haproxy
chown -R haproxy:haproxy /run/haproxy 2>/dev/null || true
rm -fr /etc/haproxy/haproxy.cfg
cat >/etc/haproxy/haproxy.cfg <<EOF
# CFG LOADBALANCER NEWBIE STORE [ \$domain ]
global
    maxconn 100000
    ulimit-n 250000
    stats socket /run/haproxy/admin.sock mode 660 level admin expose-fd listeners
    stats timeout 1d

    log /dev/log local0
    log /dev/log local1 notice
    log /dev/log local0 info

    tune.h2.initial-window-size 2147483647
    tune.ssl.default-dh-param 2048

    pidfile /run/haproxy.pid

    user haproxy
    group haproxy
    daemon

    ssl-default-bind-ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384
    ssl-default-bind-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256

    ca-base /etc/ssl/certs
    crt-base /etc/ssl/private

defaults
    log global
    mode tcp
    option tcplog
    option dontlognull
    maxconn 100000
    option tcp-smart-accept
    option tcp-smart-connect
    option clitcpka
    timeout tarpit 1m
    timeout connect 60s          # Timeout connect ditingkatkan untuk mencegah timeout yang terlalu cepat
    timeout client  300s
    timeout server  300s
    timeout client-fin 15s
    timeout server-fin 15s

frontend http_frontend
    mode tcp
    bind *:80
    bind *:8080
    bind *:8880
    bind *:2080
    bind *:2082

    tcp-request inspect-delay 500ms
    tcp-request content accept if HTTP
    acl is_websocket hdr(Upgrade) -i websocket

    use_backend ws_proxy_backend if is_websocket
    default_backend dropbear_backend

frontend https_frontend
    bind *:443 ssl crt /etc/xray/xray.pem alpn h2,http/1.1
    mode tcp
    log global
    option tcplog
    tcp-request inspect-delay 500ms
    tcp-request content accept if { req.ssl_hello_type 1 }

    acl is_websocket_ssl hdr(Upgrade) -i websocket
    acl is_http11 ssl_fc_alpn -i http/1.1
    acl is_http2 ssl_fc_alpn -i h2

    use_backend ws_proxy_backend if is_websocket_ssl
    use_backend ws_proxy_backend if is_http11
    use_backend grpc_proxy_backend if is_http2
    default_backend dropbear_backend

backend dropbear_backend
    mode tcp               # Ubah dari mode http ke mode tcp untuk Dropbear (SSH)
    server dropbear_server 127.0.0.1:58080

backend ws_backend
    mode tcp
    server ws_server 127.0.0.1:1010

backend ws_proxy_backend
    mode tcp
    server ws_proxy_server 127.0.0.1:1011 send-proxy

backend grpc_backend
    mode tcp
    server grpc_server 127.0.0.1:1013

backend grpc_proxy_backend
    mode tcp
    server grpc_proxy_server 127.0.0.1:1014 send-proxy

frontend slowdns_demux
    bind 127.0.0.1:10053
    mode tcp
    tcp-request inspect-delay 2s
    tcp-request content accept if HTTP
    acl is_ssh payload(0,7) -m bin 5353482d322e30
    use_backend ssh_backend if is_ssh
    default_backend ws_backend

backend ssh_backend
    mode tcp
    server ssh_server 127.0.0.1:22
EOF

# install nginx (sudah diinstall di atas saat certbot)
apt_with_retry install -y nginx >/dev/null 2>&1 || true
cd
# wget -q -O /etc/nginx/nginx.conf "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/nginx.conf"
# Embed nginx.conf with Proxy Protocol support for Xray frontend
# Merging user optimizations
rm -fr /etc/nginx/nginx.conf
cat >/etc/nginx/nginx.conf <<EOF
user www-data;
worker_processes auto;
worker_rlimit_nofile 65536;
pid /var/run/nginx.pid;

events {
    multi_accept on;
    worker_connections 2048;
}

http {
    gzip on;
    gzip_vary on;
    gzip_comp_level 5;
    gzip_types text/plain application/x-javascript text/xml text/css;
    autoindex on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    types_hash_max_size 2048;
    server_tokens off;
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    access_log /var/log/nginx/access.log;
    error_log /var/log/nginx/error.log;
    client_max_body_size 32M;
    client_header_buffer_size 8m;
    large_client_header_buffers 8 8m;
    fastcgi_buffer_size 8m;
    fastcgi_buffers 8 8m;
    fastcgi_read_timeout 600;
    
    # CloudFlare IPv4
    set_real_ip_from 199.27.128.0/21;
    set_real_ip_from 173.245.48.0/20;
    set_real_ip_from 103.21.244.0/22;
    set_real_ip_from 103.22.200.0/22;
    set_real_ip_from 103.31.4.0/22;
    set_real_ip_from 141.101.64.0/18;
    set_real_ip_from 108.162.192.0/18;
    set_real_ip_from 190.93.240.0/20;
    set_real_ip_from 188.114.96.0/20;
    set_real_ip_from 197.234.240.0/22;
    set_real_ip_from 198.41.128.0/17;
    set_real_ip_from 162.158.0.0/15;
    set_real_ip_from 104.16.0.0/12;

    # Incapsula
    set_real_ip_from 199.83.128.0/21;
    set_real_ip_from 198.143.32.0/19;
    set_real_ip_from 149.126.72.0/21;
    set_real_ip_from 103.28.248.0/22;
    set_real_ip_from 45.64.64.0/22;
    set_real_ip_from 185.11.124.0/22;
    set_real_ip_from 192.230.64.0/18;
    
    real_ip_header CF-Connecting-IP;

    include /etc/nginx/conf.d/*.conf;
}
EOF

#mkdir -p /home/vps/public_html
#wget -q -O /etc/nginx/conf.d/vps.conf "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/vps.conf"
rm -f /etc/nginx/conf.d/vps.conf

# Install Xray #
#==========#
# Use pinned verified Xray v26 release (supports statsonlineiplist -all and trustedXForwardedFor)
latest_version="v26.11.9"

# Detect Architecture
arch=$(uname -m)
if [[ "$arch" == "x86_64" ]]; then
    xraycore_link="https://github.com/XTLS/Xray-core/releases/download/$latest_version/Xray-linux-64.zip"
elif [[ "$arch" == "aarch64" ]]; then
    xraycore_link="https://github.com/XTLS/Xray-core/releases/download/$latest_version/Xray-linux-arm64-v8a.zip"
else
    echo -e "[ ${RED}ERROR${NC} ] Unsupported Architecture: $arch"
    exit 1
fi

echo -e "[ ${GREEN}INFO${NC} ] Downloading Xray $latest_version for $arch..."
cd `mktemp -d`
xray_downloaded=0
for xray_attempt in 1 2 3 4 5; do
    rm -f xray.zip
    if download_with_retry "$xraycore_link" "xray.zip" 3 2 && unzip -tq xray.zip >/dev/null 2>&1; then
        xray_downloaded=1
        break
    fi
    echo -e "[ ${YELLOW}WARN${NC} ] Gagal mengunduh arsip Xray (percobaan ${xray_attempt}/5), mencoba ulang..."
    sleep 2
done
if [ "$xray_downloaded" -ne 1 ]; then
    echo -e "[ ${RED}ERROR${NC} ] Failed to download valid Xray archive!"
    exit 1
fi
unzip -q xray.zip
if [[ -f "xray" ]]; then
    rm -rf xray.zip
    mv xray /usr/local/bin/xray
    chmod +x /usr/local/bin/xray
    echo -e "[ ${GREEN}INFO${NC} ] Xray installed successfully."
else
    echo -e "[ ${RED}ERROR${NC} ] Failed to extract xray binary!"
    # Try to find it if it's in a subfolder
    found_bin=$(find . -type f -name "xray" | head -n 1)
    if [[ -n "$found_bin" ]]; then
        mv "$found_bin" /usr/local/bin/xray
        chmod +x /usr/local/bin/xray
        echo -e "[ ${GREEN}INFO${NC} ] Xray installed successfully (from subfolder)."
    else
        echo -e "[ ${RED}ERROR${NC} ] Xray binary not found. Aborting."
        exit 1
    fi
fi
cd

# / / Make Main Directory
mkdir -p /usr/bin/xray
mkdir -p /etc/xray
mkdir -p /usr/local/etc/xray

# // Making Certificate
clear && printf '\033[3J'
echo -e "[ ${GREEN}INFO${NC} ] Starting renew cert... " 
sleep 2
echo -e "${OKEY} Starting Generating Certificate"
##Generate acme certificate
# Stop services first to free port 80/443
systemctl stop nginx
systemctl stop xray
# Kill any rogue process on 80/443
kill $(lsof -t -i:80) >/dev/null 2>&1
kill $(lsof -t -i:443) >/dev/null 2>&1

if [[ -n "$domain" ]]; then
    chown -R nobody:nogroup /etc/xray
    chmod 644 /etc/xray/xray.crt 2>/dev/null || true
    chmod 644 /etc/xray/xray.key 2>/dev/null || true

    # Sertifikat wajib ada. Tanpa cert, HAProxy crash-loop dan port 443 mati,
    # jadi instalasi harus berhenti di sini dengan pesan jelas.
    if [[ ! -s /etc/xray/xray.crt || ! -s /etc/xray/xray.key ]]; then
        echo -e "${EROR} Sertifikat SSL tidak ditemukan di /etc/xray. Jalankan menu Renew Certificate SSL dulu."
        exit 1
    fi

    # HAProxy requires combined PEM
    cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/xray/xray.pem
    chmod 644 /etc/xray/xray.pem

    echo -e "${OKEY} Your Domain : $domain"
else
    echo -e "${EROR} Domain Not Found! Certificate generation skipped."
    # We exit here because Xray won't start without certs
    exit 1
fi

# Hentikan Nginx dan hapus konfigurasi default agar tidak membajak port 80/443 saat HAProxy diinstall
systemctl stop nginx >/dev/null 2>&1
rm -fr /etc/nginx/sites-enabled/default
rm -fr /etc/nginx/sites-available/default

# Install HAProxy only after PEM certificates are generated to prevent crash loops
apt_with_retry -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" install -f -y haproxy || true

# Fix HAProxy Service agar tidak gampang crash-loop "Start request repeated too quickly"
mkdir -p /etc/systemd/system/haproxy.service.d
cat > /etc/systemd/system/haproxy.service.d/override.conf << EOF
[Unit]
StartLimitIntervalSec=0

[Service]
Restart=always
RestartSec=2
EOF
systemctl daemon-reload

# Ensure ws-stunnel is running on port 10015
if [ -f /usr/local/bin/ws-stunnel ]; then
    cat > /etc/systemd/system/ws-stunnel.service << END
[Unit]
Description=SSH Websocket Tunnel
Documentation=https://github.com/KedaiVPN
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/bin/python3 -O /usr/local/bin/ws-stunnel 10015
Restart=on-failure

[Install]
WantedBy=multi-user.target
END

    systemctl daemon-reload
    systemctl enable ws-stunnel
    systemctl restart ws-stunnel
else
    # Try to download if missing (fallback)
    download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/ws-stunnel" "/usr/local/bin/ws-stunnel" || exit 1
    chmod +x /usr/local/bin/ws-stunnel

    cat > /etc/systemd/system/ws-stunnel.service << END
[Unit]
Description=SSH Websocket Tunnel
Documentation=https://github.com/KedaiVPN
After=network.target nss-lookup.target

[Service]
Type=simple
User=root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/bin/python3 -O /usr/local/bin/ws-stunnel 10015
Restart=on-failure

[Install]
WantedBy=multi-user.target
END
    systemctl daemon-reload
    systemctl enable ws-stunnel
    systemctl restart ws-stunnel
fi

# nginx renew ssl
echo -n '#!/bin/bash
/etc/init.d/nginx stop
/etc/init.d/xray stop
"/root/.acme.sh"/acme.sh --cron --home "/root/.acme.sh" &> /root/renew_ssl.log
/etc/init.d/nginx start
/etc/init.d/xray start
' > /usr/local/bin/ssl_renew.sh
chmod +x /usr/local/bin/ssl_renew.sh
if ! grep -q 'ssl_renew.sh' /var/spool/cron/crontabs/root;then (crontab -l;echo "15 03 */3 * * /usr/local/bin/ssl_renew.sh") | crontab;fi


# Fixed Ports for Stability
vless=10001
vmess=10002
trojanws=10003
ssws=10004
vlessgrpc=10005
vmessgrpc=10006
trojangrpc=10007
ssgrpc=10008

# UPDATE log-install.txt so add-ws.sh knows the TLS port (443)
# We need to make sure 'Vmess TLS' grep returns '443'
sed -i 's/Vmess TLS         : .*/Vmess TLS         : 443/g' /root/log-install.txt
sed -i 's/Vmess None TLS    : .*/Vmess None TLS    : 80/g' /root/log-install.txt
sed -i 's/Vless TLS         : .*/Vless TLS         : 443/g' /root/log-install.txt
sed -i 's/Vless None TLS    : .*/Vless None TLS    : 80/g' /root/log-install.txt
sed -i 's/Trojan .*         : .*/Trojan WS         : 443/g' /root/log-install.txt

# nginx xray.conf - Behind HAProxy
# Keep custom aliases separate from the generated base configuration.
mkdir -p /etc/nginx/conf.d
touch /etc/nginx/conf.d/xray-custom-paths.inc
chmod 644 /etc/nginx/conf.d/xray-custom-paths.inc

cat >/etc/nginx/conf.d/00-realip-cf.conf <<'EOF'
# Cloudflare edge CIDRs so CF-Connecting-IP is only trusted when $remote_addr is Cloudflare
geo $is_cf_edge {
    default 0;
    173.245.48.0/20 1;
    103.21.244.0/22 1;
    103.22.200.0/22 1;
    103.31.4.0/22 1;
    141.101.64.0/18 1;
    108.162.192.0/18 1;
    190.93.240.0/20 1;
    188.114.96.0/20 1;
    197.234.240.0/22 1;
    198.41.128.0/17 1;
    162.158.0.0/15 1;
    104.16.0.0/13 1;
    104.24.0.0/14 1;
    172.64.0.0/13 1;
    131.0.72.0/22 1;
    2400:cb00::/32 1;
    2606:4700::/32 1;
    2803:f800::/32 1;
    2405:b500::/32 1;
    2405:8100::/32 1;
    2a06:98c0::/29 1;
    2c0f:f248::/32 1;
}

map $is_cf_edge $cf_connecting_ip_trusted {
    1 $http_cf_connecting_ip;
    default "";
}

map $cf_connecting_ip_trusted $client_real_ip {
    "" $remote_addr;
    default $cf_connecting_ip_trusted;
}
EOF

rm -fr /etc/nginx/conf.d/xray.conf
cat >/etc/nginx/conf.d/xray.conf <<EOF
server {
    listen 1010 so_keepalive=on reuseport;
    listen 1011 proxy_protocol so_keepalive=on reuseport;
    server_name 127.0.0.1 localhost $domain;

    set_real_ip_from 127.0.0.1;
    set_real_ip_from ::1;
    real_ip_header proxy_protocol;

    # User Optimization
    client_body_buffer_size 200K;
    client_header_buffer_size 2k;
    client_max_body_size 10M;
    large_client_header_buffers 3 1k;
    client_header_timeout 360s;
    keepalive_timeout 65s;

    root /home/vps/public_html;

    # License Manager webhook. HAProxy terminates TLS on 443 and forwards
    # HTTP/1.1 here, so the secret and payload never cross the internet in clear.
    location = /callback/licence {
        proxy_pass http://127.0.0.1:5888/callback/licence;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_read_timeout 15s;
        proxy_send_timeout 15s;
    }

    # Website account API (create, trial, renew, delete, status) over TLS.
    # The key travels in X-License-Auth; nothing sensitive appears in the URL.
    location ^~ /vps-api/ {
        proxy_pass http://127.0.0.1:5888/;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_set_header X-License-Auth \$http_x_license_auth;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }

    location / {
        proxy_redirect off;
        proxy_pass http://127.0.0.1:10015;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
    }

    location ~ \.php$ {
        include /etc/nginx/fastcgi_params;
        fastcgi_pass  127.0.0.1:9000;
        fastcgi_index index.php;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
    }

    # Additive custom WebSocket aliases; default routes below remain unchanged.
    include /etc/nginx/conf.d/xray-custom-paths.inc;

    # WebSocket Locations
    location ~ /vless {
        if (\$http_upgrade != "Websocket") {
            rewrite /(.*) /vless break;
        }
        proxy_redirect off;
        proxy_pass http://127.0.0.1:10001;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }

    location ~ /vmess {
        if (\$http_upgrade != "Websocket") {
            rewrite /(.*) /vmess break;
        }
        proxy_redirect off;
        proxy_pass http://127.0.0.1:10002;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }

    location ~ /trojan-ws {
        if (\$http_upgrade != "Websocket") {
            rewrite /(.*) /trojan-ws break;
        }
        proxy_redirect off;
        proxy_pass http://127.0.0.1:10003;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }

    location ~ /ss-ws {
        if (\$http_upgrade != "Websocket") {
            rewrite /(.*) /ss-ws break;
        }
        proxy_redirect off;
        proxy_pass http://127.0.0.1:10004;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }

    location ^~ /api/monitoring/stream {
        proxy_pass http://127.0.0.1:5890/api/monitoring/stream;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_buffering off;
        proxy_cache off;
        chunked_transfer_encoding off;
        proxy_read_timeout 24h;
    }



}

server {
    listen 1013 http2 so_keepalive=on reuseport;
    listen 1014 http2 proxy_protocol so_keepalive=on reuseport;
    server_name 127.0.0.1 localhost $domain;

    set_real_ip_from 127.0.0.1;
    set_real_ip_from ::1;
    real_ip_header proxy_protocol;

    # gRPC Locations
    location = /callback/licence {
        proxy_pass http://127.0.0.1:5888/callback/licence;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_read_timeout 15s;
        proxy_send_timeout 15s;
    }

        # Website account API (create, trial, renew, delete, status) over TLS.
    # The key travels in X-License-Auth; nothing sensitive appears in the URL.
    location ^~ /vps-api/ {
        proxy_pass http://127.0.0.1:5888/;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_set_header X-License-Auth \$http_x_license_auth;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }

location ^~ /api/monitoring/stream {
        proxy_pass http://127.0.0.1:5890/api/monitoring/stream;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$client_real_ip;
        proxy_set_header X-Forwarded-For \$client_real_ip;
        proxy_buffering off;
        proxy_cache off;
        chunked_transfer_encoding off;
        proxy_read_timeout 24h;
    }

    location ^~ /vless-grpc {
        proxy_redirect off;
        grpc_set_header Host \$host;
        grpc_pass grpc://127.0.0.1:10005;
        grpc_set_header X-Real-IP \$client_real_ip;
        grpc_set_header X-Forwarded-For \$client_real_ip;
        grpc_read_timeout 60s;
        grpc_send_timeout 60s;
    }

    location ^~ /vmess-grpc {
        proxy_redirect off;
        grpc_set_header Host \$host;
        grpc_pass grpc://127.0.0.1:10006;
        grpc_set_header X-Real-IP \$client_real_ip;
        grpc_set_header X-Forwarded-For \$client_real_ip;
        grpc_read_timeout 60s;
        grpc_send_timeout 60s;
    }

    location ^~ /trojan-grpc {
        proxy_redirect off;
        grpc_set_header Host \$host;
        grpc_pass grpc://127.0.0.1:10007;
        grpc_set_header X-Real-IP \$client_real_ip;
        grpc_set_header X-Forwarded-For \$client_real_ip;
        grpc_read_timeout 60s;
        grpc_send_timeout 60s;
    }

    location ^~ /ss-grpc {
        proxy_redirect off;
        grpc_set_header Host \$host;
        grpc_pass grpc://127.0.0.1:10008;
        grpc_set_header X-Real-IP \$client_real_ip;
        grpc_set_header X-Forwarded-For \$client_real_ip;
        grpc_read_timeout 60s;
        grpc_send_timeout 60s;
    }
}
EOF
#pw sodosok
openssl rand -base64 16 > /etc/xray/passwd
bijikk=$(openssl rand -base64 16 )
pelerr=$(cat /etc/xray/passwd)

# set uuid xray
uuid=$(cat /proc/sys/kernel/random/uuid)

# xray config - Simplified Backend Only
cat <<EOF> /etc/xray/config.json
{
  "log" : {
    "access": "/var/log/xray/access.log",
    "error": "/var/log/xray/error.log",
    "loglevel": "warning"
  },
  "inbounds": [
      {
      "listen": "127.0.0.1",
      "port": 10085,
      "protocol": "dokodemo-door",
      "settings": {
        "address": "127.0.0.1"
      },
      "tag": "api"
    },
   {
     "listen": "127.0.0.1",
     "port": 10001,
     "protocol": "vless",
     "tag": "vless-ws",
      "settings": {
          "decryption":"none",
            "clients": [
               {
                 "id": "${uuid}"                 
#vless
             }
          ]
       },
      "streamSettings":{
        "network": "ws",
           "wsSettings": {
               "path": "/vless"
         },
         "sockopt": {
           "trustedXForwardedFor": ["X-Forwarded-For"]
         }
       }
    },
    {
    "listen": "127.0.0.1",
    "port": 10002,
    "protocol": "vmess",
    "tag": "vmess-ws",
     "settings": {
           "clients": [
              {
                "id": "${uuid}",
                "alterId": 0
#vmess
            }
         ]
      },
      "streamSettings":{
        "network": "ws",
           "wsSettings": {
               "path": "/vmess"
         },
         "sockopt": {
           "trustedXForwardedFor": ["X-Forwarded-For"]
         }
       }
    },
    {
    "listen": "127.0.0.1",
    "port": 10003,
    "protocol": "trojan",
    "tag": "trojan-ws",
     "settings": {
         "decryption":"none",		
          "clients": [
             {
                "password": "${uuid}"
#trojanws
             }
         ],
        "udp": true
      },
      "streamSettings":{
          "network": "ws",
          "wsSettings": {
              "path": "/trojan-ws"
           },
          "sockopt": {
              "trustedXForwardedFor": ["X-Forwarded-For"]
           }
        }
    },
   {
        "listen": "127.0.0.1",
       "port": 10004,
       "protocol": "shadowsocks",
       "tag": "ss-ws",
       "settings": {
          "clients": [
          {
          "method": "aes-128-gcm",
         "password": "${uuid}"
#ssws
          }
         ],
         "network": "tcp,udp"
      },
      "streamSettings":{
         "network": "ws",
            "wsSettings": {
              "path": "/ss-ws"
          },
         "sockopt": {
            "trustedXForwardedFor": ["X-Forwarded-For"]
          }
       }
   },	
     {
       "listen": "127.0.0.1",
       "port": 10005,
       "protocol": "vless",
       "tag": "vless-grpc",
       "settings": {
        "decryption":"none",
          "clients": [
            {
              "id": "${uuid}"
#vlessgrpc
            }
         ]
      },
         "streamSettings":{
            "network": "grpc",
            "grpcSettings": {
               "serviceName": "vless-grpc"
          },
          "sockopt": {
               "trustedXForwardedFor": ["X-Forwarded-For"]
          }
       }
    },
    {
     "listen": "127.0.0.1",
     "port": 10006,
    "protocol": "vmess",
    "tag": "vmess-grpc",
     "settings": {
           "clients": [
              {
                "id": "${uuid}",
                "alterId": 0
#vmessgrpc
            }
         ]
      },
      "streamSettings":{
        "network": "grpc",
           "grpcSettings": {
               "serviceName": "vmess-grpc"
         },
         "sockopt": {
           "trustedXForwardedFor": ["X-Forwarded-For"]
         }
       }
    },
    {
       "listen": "127.0.0.1",
       "port": 10007,
       "protocol": "trojan",
       "tag": "trojan-grpc",
       "settings": {
         "decryption":"none",
            "clients": [
              {
                "password": "${uuid}"
#trojangrpc
              }
          ]
       },
        "streamSettings":{
        "network": "grpc",
          "grpcSettings": {
              "serviceName": "trojan-grpc"
        },
        "sockopt": {
              "trustedXForwardedFor": ["X-Forwarded-For"]
        }
     }
  },
  {
   "listen": "127.0.0.1",
   "port": 10008,
   "protocol": "shadowsocks",
   "tag": "ss-grpc",
   "settings": {
       "clients": [
         {
            "method": "aes-128-gcm",
            "password": "${uuid}"
#ssgrpc
          }
        ],
          "network": "tcp,udp"
     },
   "streamSettings":{
    "network": "grpc",
       "grpcSettings": {
          "serviceName": "ss-grpc"
         },
       "sockopt": {
          "trustedXForwardedFor": ["X-Forwarded-For"]
         }
      }
   }	
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "settings": {}
    },
	{
  "protocol": "freedom",
  "settings": {},
  "tag": "api"
    },

    {
      "protocol": "blackhole",
      "settings": {},
      "tag": "blocked"
    }
  ],
  "routing": {
    "rules": [
      {
        "type": "field",
        "ip": [
          "0.0.0.0/8",
          "10.0.0.0/8",
          "100.64.0.0/10",
          "169.254.0.0/16",
          "172.16.0.0/12",
          "192.0.0.0/24",
          "192.0.2.0/24",
          "192.168.0.0/16",
          "198.18.0.0/15",
          "198.51.100.0/24",
          "203.0.113.0/24",
          "::1/128",
          "fc00::/7",
          "fe80::/10"
        ],
        "outboundTag": "blocked"
      },
      {
        "inboundTag": [
          "api"
        ],
        "outboundTag": "api",
        "type": "field"
      },
      {
        "type": "field",
        "outboundTag": "blocked",
        "protocol": [
          "bittorrent"
        ]
      }
    ]
  },
  "stats": {},
  "api": {
    "services": [
      "HandlerService",
      "StatsService"
    ],
    "tag": "api"
  },
  "policy": {
    "levels": {
      "0": {
        "handshake": 15,
        "connIdle": 90,
        "uplinkOnly": 2,
        "downlinkOnly": 2,
        "statsUserOnline": true,
        "statsUserDownlink": true,
        "statsUserUplink": true
      }
    },
    "system": {
      "statsInboundUplink": true,
      "statsInboundDownlink": true,
      "statsOutboundUplink" : true,
      "statsOutboundDownlink" : true
    }
  }
}
EOF
# Installing Xray Service
rm -fr /etc/systemd/system/xray.service.d
rm -fr /etc/systemd/system/xray.service
cat <<EOF > /etc/systemd/system/xray.service
[Unit]
Description=Xray Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target

[Service]
User=www-data
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE                            
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/local/bin/xray run -config /etc/xray/config.json
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=10000
LimitNOFILE=1000000

[Install]
WantedBy=multi-user.target
EOF

echo -e "[ ${GREEN}ok${NC} ] Enable & Start & Restart & Xray"
systemctl daemon-reload >/dev/null 2>&1
systemctl enable xray >/dev/null 2>&1
systemctl start xray >/dev/null 2>&1
systemctl restart xray >/dev/null 2>&1
echo -e "[ ${GREEN}ok${NC} ] Enable & Start & Restart & Nginx"
systemctl daemon-reload >/dev/null 2>&1
systemctl enable nginx >/dev/null 2>&1
systemctl start nginx >/dev/null 2>&1
systemctl restart nginx >/dev/null 2>&1

echo -e "[ ${GREEN}ok${NC} ] Enable & Start & Restart & HAProxy"
sleep 2 # Jeda supaya Nginx tidak membajak port saat instalasi
systemctl daemon-reload >/dev/null 2>&1
systemctl enable haproxy >/dev/null 2>&1
systemctl start haproxy >/dev/null 2>&1
if ! systemctl restart haproxy; then
    echo -e "${EROR} HAProxy gagal start. Cek: systemctl status haproxy"
    echo -e "${EROR} Penyebab umum: /etc/xray/xray.pem tidak ada atau tidak valid."
    exit 1
fi

# Tuning TCP Keepalive & Retransmission untuk deteksi cepat zombie socket
sed -i '/^[[:space:]]*net\.ipv4\.tcp_keepalive_time[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.tcp_keepalive_intvl[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.tcp_keepalive_probes[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.tcp_retries2[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-xray-keepalive.conf << 'EOF'
net.ipv4.tcp_keepalive_time = 20
net.ipv4.tcp_keepalive_intvl = 5
net.ipv4.tcp_keepalive_probes = 3
net.ipv4.tcp_retries2 = 8
EOF
sysctl -w net.ipv4.tcp_keepalive_time=20 >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_keepalive_intvl=5 >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_keepalive_probes=3 >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_retries2=8 >/dev/null 2>&1 || true
sysctl --system >/dev/null 2>&1 || true

# Restart All Service
echo -e "$yell[SERVICE]$NC Restart All Service"
sleep 1
chown -R www-data:www-data /home/vps/public_html
# Enable & Restart & Xray & Trojan & Nginx & HAProxy
sleep 1
echo -e "[ ${GREEN}ok${NC} ] Restart & Xray & Nginx & ws-stunnel & dropbear"
systemctl daemon-reload >/dev/null 2>&1
systemctl restart xray >/dev/null 2>&1
systemctl restart nginx >/dev/null 2>&1
systemctl restart ws-stunnel >/dev/null 2>&1
systemctl restart dropbear >/dev/null 2>&1

sleep 2 # Beri waktu agar backend siap
echo -e "[ ${GREEN}ok${NC} ] Restart HAProxy"
if ! systemctl restart haproxy; then
    echo -e "${EROR} HAProxy gagal start setelah semua service dijalankan."
    exit 1
fi

# Output the NEW UUID and Ports
echo ""
echo "========================================================"
echo "   INSTALLATION COMPLETED - IMPORTANT INFORMATION"
echo "========================================================"
echo "   UUID         : $uuid"
echo "   Vless Port   : $vless"
echo "   Vmess Port   : $vmess"
echo "   Trojan Port  : $trojanws"
echo "   Domain       : $domain"
echo "========================================================"
echo "   NOTE: Please update your client with this NEW UUID!"
echo "   NOTE: If services are still OFF, check /var/log/xray/error.log"
echo "========================================================"

# Final check
sleep 3
if ! systemctl is-active --quiet xray; then
    echo -e "${RED}ERROR: Xray failed to start! Checking logs...${NC}"
    journalctl -u xray --no-pager -n 20
else
    echo -e "${GREEN}SUCCESS: Xray is running.${NC}"
fi

