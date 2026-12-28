#!/bin/bash
clear && printf '\033[3J'

# // Visual Indicator for initial load
echo -e "\033[0;33m[ INFO ]\033[0m Sedang memverifikasi lisensi IP VPS Anda..."

# // Root Checking
if [ "${EUID}" -ne 0 ]; then
		echo -e "${EROR} Please Run This Script As Root User !"
		exit 1
fi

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

OS_MODE=setup
if ! command -v curl >/dev/null || [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then
    [[ -d /run/systemd/system && $(dpkg --print-architecture) == amd64 ]] || exit 1
    apt_with_retry update && apt_with_retry install -y ca-certificates curl wget || exit 1
fi
export HOME="${HOME:-/root}"
OS_SOURCE=''
if [[ -f ${BASH_SOURCE[0]:-} ]]; then
    OS_SOURCE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
fi
OS_STAGE=$(mktemp -d /root/.dynamic-stage.XXXXXX) || exit 1
trap 'rm -rf -- "$OS_STAGE"' EXIT
OS_LIB=/usr/local/lib/dynamic/osCompat.sh
OS_DIGEST=7ac58f20a42b55f219219e9059d7a120d406d4d83af9a91b8d31b9f568472c3c
if [[ -n $OS_SOURCE && -f $OS_SOURCE/osCompat.sh ]]; then
    cp "$OS_SOURCE/osCompat.sh" "$OS_STAGE/osCompat.sh" || exit 1
elif [[ -f $OS_LIB && $(sha256sum "$OS_LIB" | cut -d' ' -f1) == "$OS_DIGEST" ]]; then
    cp "$OS_LIB" "$OS_STAGE/osCompat.sh" || exit 1
else
    download_with_retry https://raw.githubusercontent.com/KedaiVPN/dynamic/main/osCompat.sh "$OS_STAGE/osCompat.sh" || exit 1
fi
printf '%s  %s\n' "$OS_DIGEST" "$OS_STAGE/osCompat.sh" | sha256sum -c --status && bash -n "$OS_STAGE/osCompat.sh" || {
    echo 'osCompat.sh tidak cocok. Gunakan installer dan helper dari revisi yang sama.' >&2
    exit 1
}
source "$OS_STAGE/osCompat.sh" && os_preflight || exit 1

# // License Verification (Vercel Backend)
function verify_license() {
    echo -e "\033[0;33m[ INFO ]\033[0m Sedang memverifikasi lisensi instalasi Anda..."
    local SERVER_IP
    SERVER_IP=$(curl -fsSL --retry 3 --max-time 10 ipv4.icanhazip.com 2>/dev/null || curl -fsSL --max-time 10 https://api.ipify.org 2>/dev/null || curl -fsSL --max-time 10 https://ifconfig.me 2>/dev/null || true)
    if [ -z "$SERVER_IP" ]; then
        echo -e "\033[0;31m[ ERROR ]\033[0m Gagal mengambil IP server. Periksa koneksi internet Anda."
        exit 1
    fi

    local VERCEL_API_URL="https://license.kedaissh.com"

    local sync_response
    sync_response=$(curl -fsSL --retry 3 --max-time 15 "${VERCEL_API_URL}/api/check/tunneling?ip=${SERVER_IP}" 2>/dev/null || echo "")
    
    local is_valid
    is_valid=$(echo "$sync_response" | grep -E -o '"valid"\s*:\s*true')
    client_name=$(echo "$sync_response" | grep -E -o '"client_name"\s*:\s*"[^"]+' | awk -F'"' '{print $4}')
    expiry_date_str=$(echo "$sync_response" | grep -E -o '"expired_date"\s*:\s*"[^"]+' | awk -F'"' '{print $4}')

    if [ -z "$is_valid" ] || [ -z "$client_name" ] || [ -z "$expiry_date_str" ]; then
        echo -e "────────────────────────────────────────────"
        echo -e " ⚠️       AKSES DI TOLAK         ⚠️"
        echo -e "────────────────────────────────────────────"
        echo -e "        ❌  SCRIPT LOCKED ❌"
        echo -e "  🔒 Your VPS  Has been Banned"
        echo -e "  ⚠️  Lisensi Tidak Terdaftar / Invalid ⚠️"
        echo -e "  IP Anda: $SERVER_IP"
        echo -e "  💡 Beli izin resmi hanya dari Admin!"
        echo -e "  📞 Contact Admin:"
        echo -e "  🌍 Telegram: https://t.me/Kedai_vpn"
        echo -e "  📱 WhatsApp: https://wa.me/6287777694482"
        echo -e "────────────────────────────────────────────"
        exit 1
    fi
    
    echo -e "\033[0;32m[ OKEY ]\033[0m Lisensi terverifikasi dari Vercel! (Client: $client_name, Expired: $expiry_date_str)"
    sleep 2
    
    mkdir -p /etc/xray
    echo "$client_name" > /etc/xray/license_client
    echo "$expiry_date_str" > /etc/xray/license_exp
}

verify_license
# // Cek old script
# Mode AUTO_INSTALL (dari daemon): re-install hanya bila FORCE_REINSTALL=1.
# Tanpa FORCE -> berhenti dengan exit code 10 (needs_confirmation) agar
# data server lama tidak pernah dihapus tanpa konfirmasi eksplisit.
if [[ -r /etc/xray/domain ]]; then
echo -e "[ \033[0;33mINFO\033[0m ] Having Script Detected !"
if [[ -n "$AUTO_INSTALL" ]]; then
    if [[ -z "$FORCE_REINSTALL" ]]; then
        echo -e "[ \033[0;31mSTOP\033[0m ] Script sudah terpasang. Kirim FORCE_REINSTALL=1 untuk ganti."
        exit 10
    fi
    echo -e "[ \033[0;33mINFO\033[0m ] FORCE_REINSTALL aktif, replacing script!"
else
echo -e "[ \033[0;33mINFO\033[0m ] If You Replacing Script, All Client Data On This VPS Will Be Cleanup !"
read -p "Are You Sure Wanna Replace Script ? (Y/N) " josdong
if [[ $josdong == "Y" ]] || [[ $josdong == "y" ]]; then
    clear && printf '\033[3J'
    echo -e "[ \033[0;33mINFO\033[0m ] Starting Replacing Script !"
elif [[ $josdong == "N" ]] || [[ $josdong == "n" ]]; then
    echo -e "[ \033[0;33mINFO\033[0m ] Action Canceled !"
    exit 1
else
    echo -e "[ \033[0;31mERROR\033[0m ] Your Input Is Wrong !"
    exit 1
fi
fi
clear && printf '\033[3J'
fi

os_stage_scripts \
    update.sh:a3933e41a6c856503c13fc984d6770a1113564053625368ef1ca60780d4ea4eb \
    menu4.sh:0e20f4d6b1b0d6cc17899261cd58af9e5d762ab068fcfd1d9910a5d8569f3149 \
    cek-lisensi.sh:995279d2c15322de1c23a8c7bcef5c55177a28325f39b555d4260465324a0ecb \
    running.sh:be034fde2d704c149309c93b32d8066de8770bbca99089b44dde9a404e1ff74b \
    restart.sh:b6b47f69494b15b5078b63b4e4b5bfce110df624f74836cce4d83a48c2eee143 \
    install-api.sh:64f8eac857e7b26b636c50459fa9ea3510a3c7d6090f1a7fed65dad5a154a95c \
    vnstat.sh:2f29516404a8bd2da664ce881de2fa7e1199135585cfabeaf0ec0004140a0b82 \
    ssh-vpn.sh:0d77ef270d6150cc2acdbbf921a75c2db7455b8b4a3bfb82a0b3753c1c7c473f \
    ins-xray.sh:de31b0dfdd9756973aa827de3de8bf3f48f4db6e2864f20a5b833b8aef641c58 \
    ssl-renew.sh:d208b67819f872a48ee3bd43f7be2e055d57782319824658e2e715369145b8d2 || exit 1
core_packages=(dpkg psmisc socat jq python3 tmux bzip2 gzip coreutils wget screen rsyslog
    net-tools zip unzip curl sed bc dos2unix dropbear fail2ban python3-systemd python3-pyinotify
    whois vnstat libsqlite3-dev libreadline-dev zlib1g-dev libssl-dev dirmngr gnupg easy-rsa git
    openssl lsof iptables iptables-persistent cron ntpdate xz-utils dnsutils lsb-release chrony
    build-essential gcc g++ automake make autoconf perl m4 libxml-parser-perl iproute2 openssh-server)
apt_with_retry update || exit 1
for requirement in "${core_packages[@]}" stunnel4 nginx haproxy netcat pwgen; do
    os_resolve_package "$requirement" >/dev/null || exit 1
done
mkdir -p /usr/local/lib/dynamic && os_publish osCompat.sh "$OS_LIB" 644 || exit 1

echo -e "\033[0;32m[ INFO ]\033[0m Cleaning up old directories and packages before starting..."
# // Remove Old Directories first so we don't wipe our newly inputted domain
rm -fr /usr/local/bin/xray
rm -fr /usr/local/bin/stunnel
rm -fr /usr/local/bin/stunnel4
rm -fr /etc/nginx
rm -fr /var/lib/scrz-prem/
rm -fr /usr/bin/xray
rm -fr /etc/xray
rm -fr /usr/local/etc/xray

# // Making Directory 
mkdir -p /usr/bin
mkdir -p /etc/nginx
mkdir -p /var/lib/scrz-prem/
mkdir -p /usr/bin/xray
mkdir -p /etc/xray
mkdir -p /usr/local/etc/xray

# // Input Domain
echo -e "\033[0;34m┌─────────────────────────────────────────┐\033[0m"
echo -e "                          ⇱ INSTALL DOMAIN ⇲            "
echo -e "\033[0;34m└─────────────────────────────────────────┘\033[0m"
if [[ -n "$AUTO_INSTALL" && -n "$DOMAIN" ]]; then
    # Mode otomatis dari daemon installer — domain sudah dikirim via env
    domain="$DOMAIN"
    echo -e "[ \033[0;32mOKEY\033[0m ] Domain diterima dari env: $domain"
else
    read -rp "Masukkan Domain Anda: " domain
fi
echo "IP=$domain" > /var/lib/scrz-prem/ipvps.conf
echo $domain > /etc/xray/domain

# // Restore License to the newly created /etc/xray/ folder
echo "$client_name" > /etc/xray/license_client
echo "$expiry_date_str" > /etc/xray/license_exp

# // Install Basic Packages
echo -e "\033[0;32m[ INFO ]\033[0m Updating and installing basic packages..."
export DEBIAN_FRONTEND=noninteractive


apt_with_retry upgrade -y || true
os_install_required bzip2 gzip coreutils screen dpkg wget curl zip unzip socat || exit 1

# // Exporting Language to UTF-8
export LANG='en_US.UTF-8'
export LANGUAGE='en_US.UTF-8'

# // Export Color & Information
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export PURPLE='\033[0;35m'
export CYAN='\033[0;36m'
export LIGHT='\033[0;37m'
export NC='\033[0m'
BIRed='\033[1;91m'
red='\e[1;31m'
bo='\e[1m'
red='\e[1;31m'
green='\e[0;32m'
yell='\e[1;33m'
tyblue='\e[1;36m'
purple() { echo -e "\\033[35;1m${*}\\033[0m"; }
tyblue() { echo -e "\\033[36;1m${*}\\033[0m"; }
yellow() { echo -e "\\033[33;1m${*}\\033[0m"; }
green() { echo -e "\\033[32;1m${*}\\033[0m"; }
red() { echo -e "\\033[31;1m${*}\\033[0m"; }
# // Export Banner Status Information
export EROR="[${RED} ERROR ${NC}]"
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

# // Exporting Script Version
export VERSION="1.1"
 
# // Exporint IP AddressInformation
export IP=$( curl -s https://ipinfo.io/ip/ )

# // Set Time To Jakarta / GMT +7
ln -fs /usr/share/zoneinfo/Asia/Jakarta /etc/localtime

echo -e "${GREEN}Starting Installation............${NC}"
# // Go To Root Directory
cd /root/
# // Remove
for pkg_glob in 'nginx*' 'dropbear*' 'stunnel4*' 'apache2*' 'exim4*'; do
    apt_with_retry remove --purge "$pkg_glob" -y >/dev/null 2>&1 || true
done
apt_with_retry autoremove -y >/dev/null 2>&1 || true

# // Update
apt_with_retry update -y || true

# // Auto-answer iptables-persistent
echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections

# // Install Core Required Tools First (keeps critical services like dropbear & fail2ban
# // isolated from heavy optional/recommended packages such as ghostscript/libgs9)
os_install_required "${core_packages[@]}" || exit 1
os_install_optional iftop htop vim nano bash-completion ruby nmap neofetch screenfetch
gem install lolcat >/dev/null 2>&1 || true

# // Update & Upgrade
apt_with_retry update -y || true
apt_with_retry upgrade -y || true
apt_with_retry dist-upgrade -y || true


# // Clear
clear && printf '\033[3J'
clear && printf '\033[3J' && clear && printf '\033[3J' && clear && printf '\033[3J'
clear && printf '\033[3J';clear && printf '\033[3J';clear && printf '\033[3J'

echo -e "[ \033[0;32mINFO\033[0m ] Starting renew gen-ssl... " 
sleep 2
mkdir -p /root/.acme.sh /etc/xray
if ! download_with_retry "https://acme-install.netlify.app/acme.sh" "/root/.acme.sh/acme.sh"; then
    echo -e "\033[0;31m[ ERROR ]\033[0m Gagal mengunduh acme.sh."
    exit 1
fi
chmod +x /root/.acme.sh/acme.sh
/root/.acme.sh/acme.sh --upgrade --auto-upgrade || true
/root/.acme.sh/acme.sh --set-default-ca --server letsencrypt || true

# acme.sh 3.1.x menolak ec-256 tanpa --force (deprecated), dan mode standalone
# butuh port 80 bebas. HAProxy di instalasi ulang bisa masih memegang port itu,
# jadi semua service yang bisa membajak 80/443 dihentikan dulu.
for svc in haproxy nginx xray; do
    systemctl stop "$svc" >/dev/null 2>&1 || true
done
kill $(lsof -t -i:80) >/dev/null 2>&1 || true

# ec-384 adalah keylength ECDSA yang direkomendasikan Let's Encrypt sekarang.
# Server lama dengan domain key ec-256/RSA di path _ecc membutuhkan --force
# agar acme.sh mau menimpa domain key saat panjang kunci berubah.
acme_conf="/root/.acme.sh/${domain}_ecc/${domain}.conf"
issue_args=(--issue -d "$domain" --standalone -k ec-384)
if [ -f "$acme_conf" ] && ! grep -Eq "^Le_Keylength=['\"]?ec-384['\"]?$" "$acme_conf"; then
    issue_args+=(--force)
fi
# '|| issue_status=$?' wajib: setup.sh berjalan dengan set -e, jadi tanpa itu
# acme.sh exit 2 (cert masih valid) langsung mematikan instalasi.
issue_status=0
/root/.acme.sh/acme.sh "${issue_args[@]}" || issue_status=$?
# 0 = terbit/berhasil, 2 = cert masih valid dan dilewati (bukan kegagalan).
if [ "$issue_status" -ne 0 ] && [ "$issue_status" -ne 2 ]; then
    echo -e "\033[0;31m[ ERROR ]\033[0m Gagal menerbitkan sertifikat SSL untuk domain ${domain} (acme.sh exit ${issue_status})."
    echo -e "\033[0;31m[ ERROR ]\033[0m Pastikan domain mengarah ke VPS ini dan port 80 bisa diakses dari internet."
    exit 1
fi
if ! /root/.acme.sh/acme.sh --installcert -d "$domain" --fullchainpath /etc/xray/xray.crt --keypath /etc/xray/xray.key --ecc; then
    echo -e "\033[0;31m[ ERROR ]\033[0m Gagal memasang sertifikat ke /etc/xray."
    exit 1
fi
if [ ! -s /etc/xray/xray.crt ] || [ ! -s /etc/xray/xray.key ]; then
    echo -e "\033[0;31m[ ERROR ]\033[0m Sertifikat tidak terbentuk; HAProxy tidak akan bisa start. Instalasi dihentikan."
    exit 1
fi

# // Create HAProxy PEM
cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/xray/xray.pem
chmod 644 /etc/xray/xray.pem

echo -e "[ ${GREEN}INFO${NC} ] Renew gen-ssl done... " 
sleep 2

# // Tuning Conntrack Kernel
tuning_conntrack() {
    echo -e "[ \033[0;32mINFO\033[0m ] Tuning kernel conntrack..."

    # 1. Pastikan modul nf_conntrack dimuat otomatis saat boot sebelum systemd-sysctl
    mkdir -p /etc/modules-load.d
    cat > /etc/modules-load.d/conntrack.conf << 'EOF'
nf_conntrack
EOF

    # 2. Muat modul nf_conntrack jika belum termuat
    if ! lsmod 2>/dev/null | grep -q nf_conntrack; then
        modprobe nf_conntrack >/dev/null 2>&1 || true
    fi

    # 3. Terapkan langsung tanpa reboot
    sysctl -w net.netfilter.nf_conntrack_max=2000000 >/dev/null 2>&1 || true
    sysctl -w net.netfilter.nf_conntrack_tcp_timeout_time_wait=30 >/dev/null 2>&1 || true

    # 4. Buat permanen (tulis ulang / overwrite, JANGAN append)
    mkdir -p /etc/sysctl.d
    cat > /etc/sysctl.d/99-conntrack.conf << 'EOF'
net.netfilter.nf_conntrack_max = 2000000
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
EOF
    sysctl --system >/dev/null 2>&1 || true

    # 5. Verifikasi dan log
    local current_max=""
    if [ -r /proc/sys/net/netfilter/nf_conntrack_max ]; then
        current_max=$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null || true)
    fi

    if [ "$current_max" = "2000000" ]; then
        echo -e "[ \033[0;32mOKEY\033[0m ] nf_conntrack_max berhasil disetel: $current_max"
    else
        echo -e "[ \033[0;33mWARN\033[0m ] nf_conntrack_max bernilai '${current_max:-unknown}' (diharapkan 2000000), instalasi tetap dilanjutkan"
    fi
}

tuning_conntrack

# // Tuning Buffer Socket UDP Default & Backlog (mencegah packet drop saat burst SlowDNS/UDP Custom)
tuning_udp_buffer() {
    echo -e "[ \033[0;32mINFO\033[0m ] Tuning buffer socket UDP default..."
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
}

tuning_udp_buffer

# // Tuning TCP Keepalive & Retransmission (mempercepat pembersihan zombie socket saat mode pesawat / ganti BTS)
tuning_tcp_keepalive() {
    echo -e "[ \033[0;32mINFO\033[0m ] Tuning TCP keepalive & retransmission..."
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
}

tuning_tcp_keepalive

# // Enable Receive Packet Steering (RPS) agar interrupt RX UDP/53 terdistribusi ke semua vCPU
tuning_rps() {
    echo -e "[ \033[0;32mINFO\033[0m ] Mengaktifkan Receive Packet Steering (RPS)..."
    mkdir -p /usr/local/sbin /etc/systemd/system
    cat > /usr/local/sbin/enable-rps.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
cpus=$(nproc 2>/dev/null || echo 1)
if [ "$cpus" -le 1 ]; then
    exit 0
fi
if [ "$cpus" -gt 31 ]; then
    cpus=31
fi
mask=$(printf '%x' $(( (1 << cpus) - 1 )))
for q in /sys/class/net/*/queues/rx-*/rps_cpus; do
    case "$q" in /sys/class/net/lo/*) continue ;; esac
    [ -w "$q" ] && printf '%s' "$mask" > "$q" 2>/dev/null || true
done
EOF
    chmod 755 /usr/local/sbin/enable-rps.sh
    cat > /etc/systemd/system/network-rps.service << 'EOF'
[Unit]
Description=Enable Receive Packet Steering (RPS) on NIC RX queues
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/enable-rps.sh

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 /etc/systemd/system/network-rps.service
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable --now network-rps.service >/dev/null 2>&1 || true
}

tuning_rps

#install vnstat
echo -e "$white\033[0;34m┌─────────────────────────────────────────┐${NC}"
echo -e " \E[41;1;39m           ⇱ Install vnStat ⇲            \E[0m$NC"
echo -e "$white\033[0;34m└─────────────────────────────────────────┘${NC}"
sleep 1 
if ! bash "$OS_STAGE/vnstat.sh"; then
    echo "Instalasi vnstat.sh gagal." >&2
    exit 1
fi

#install ssh-vpn
echo -e "$white\033[0;34m┌─────────────────────────────────────────┐${NC}"
echo -e " \E[41;1;39m          ⇱ Install SSH / WS ⇲           \E[0m$NC"
echo -e "$white\033[0;34m└─────────────────────────────────────────┘${NC}"
sleep 1
if ! bash "$OS_STAGE/ssh-vpn.sh"; then
    echo "Instalasi ssh-vpn.sh gagal." >&2
    exit 1
fi

os_exim_loopback || echo "Peringatan: periksa konfigurasi loopback Exim4." >&2

#install udp-custom
echo -e "$white\033[0;34m┌─────────────────────────────────────────┐${NC}"
echo -e " \E[41;1;39m          ⇱ Install UDP Custom ⇲          \E[0m$NC"
echo -e "$white\033[0;34m└─────────────────────────────────────────┘${NC}"
sleep 1
if [ -s "udp-custom.sh" ]; then
    chmod +x udp-custom.sh && ./udp-custom.sh || exit 1
elif download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/udp-custom.sh" "udp-custom.sh"; then
    chmod +x udp-custom.sh && ./udp-custom.sh || exit 1
else
    echo -e "${RED}[ ERROR ] Gagal mengunduh udp-custom.sh.${NC}"
    exit 1
fi

#install ins-xray
echo -e "$white\033[0;34m┌─────────────────────────────────────────┐${NC}"
echo -e " \E[41;1;39m            ⇱ Install Xray ⇲             \E[0m$NC"
echo -e "$white\033[0;34m└─────────────────────────────────────────┘${NC}"
sleep 1 
if ! bash "$OS_STAGE/ins-xray.sh"; then
    echo "Instalasi ins-xray.sh gagal." >&2
    exit 1
fi

if [ -s "set-br.sh" ]; then
    chmod +x set-br.sh && ./set-br.sh
elif download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/set-br.sh" "set-br.sh"; then
    chmod +x set-br.sh && ./set-br.sh
else
    echo -e "${RED}[ ERROR ] Gagal mengunduh set-br.sh.${NC}"
    exit 1
fi

# // Download Data
echo -e "${GREEN}Download Data${NC}"
repo_url="https://raw.githubusercontent.com/KedaiVPN/dynamic/main"

download_or_copy() {
    local file_name=$1
    local target_path=$2
    if [ -s "/root/${file_name}" ]; then
        cp -f "/root/${file_name}" "$target_path"
    else
        if ! download_with_retry "${repo_url}/${file_name}" "$target_path"; then
            echo -e "${RED}[ ERROR ] Gagal mengunduh ${file_name} setelah beberapa percobaan.${NC}"
            exit 1
        fi
    fi
}

# Mandatory SlowDNS helpers precede every collector/provisioning dependent.
# This never creates /etc/cron.d/tendang: operator AutoKill OFF stays OFF.
install_slowdns_package_helpers() {
    local stage helper
    stage=$(mktemp -d /usr/lib/.slowdns-helpers.XXXXXX) || return 1
    for helper in slowdns-session-lock.py slowdns-session-evidence.py slowdns-account-lock.py slowdns-account-lock.sh; do
        download_or_copy "$helper" "$stage/$helper" || { rm -rf "$stage"; return 1; }
        if [[ ! -s "$stage/$helper" ]]; then
            rm -rf "$stage"
            return 1
        fi
        case "$helper" in
            *.py)
                if ! python3 -c 'import sys; compile(open(sys.argv[1], "rb").read(), sys.argv[1], "exec")' "$stage/$helper"; then
                    rm -rf "$stage"
                    return 1
                fi
                chmod 755 "$stage/$helper" || { rm -rf "$stage"; return 1; }
                ;;
            *.sh)
                if ! bash -n "$stage/$helper"; then
                    rm -rf "$stage"
                    return 1
                fi
                chmod 644 "$stage/$helper" || { rm -rf "$stage"; return 1; }
                ;;
        esac
    done
    for helper in slowdns-session-lock.py slowdns-session-evidence.py slowdns-account-lock.py slowdns-account-lock.sh; do
        mv -f "$stage/$helper" "/usr/lib/$helper" || { rm -rf "$stage"; return 1; }
    done
    rmdir "$stage" || return 1
    mkdir -p /etc/cron.d || return 1
    cat > /etc/cron.d/slowdns-session-lock <<'SLOWDNS_CRON'
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
* * * * * root /usr/bin/python3 /usr/lib/slowdns-session-lock.py
* * * * * root sleep 30 && /usr/bin/python3 /usr/lib/slowdns-session-lock.py
SLOWDNS_CRON
    chmod 644 /etc/cron.d/slowdns-session-lock || return 1
}
install_slowdns_package_helpers || exit 1

download_or_copy "add-ws.sh" "/usr/bin/add-ws"
download_or_copy "add-ssws.sh" "/usr/bin/add-ssws"
download_or_copy "add-socks.sh" "/usr/bin/add-socks"
download_or_copy "add-vless.sh" "/usr/bin/add-vless"
download_or_copy "add-tr.sh" "/usr/bin/add-tr"
# Orphan add-trgo.sh/menu-trgo.sh were removed; Trojan GO links share Xray's trojan-ws inbound.
download_or_copy "autoreboot.sh" "/usr/bin/autoreboot"
os_publish restart.sh /usr/bin/restart 755 || exit 1
download_or_copy "tendang.sh" "/usr/bin/tendang"
download_or_copy "clearlog.sh" "/usr/bin/clearlog"
os_publish running.sh /usr/bin/running 755 || exit 1
download_or_copy "cek-trafik.sh" "/usr/bin/cek-trafik"
download_or_copy "speedtes_cli.py" "/usr/bin/cek-speed"
download_or_copy "cek-bandwidth.sh" "/usr/bin/cek-bandwidth"
download_or_copy "cek-expired.sh" "/usr/bin/cek-expired"
download_or_copy "ram.sh" "/usr/bin/cek-ram"
download_or_copy "limit-speed.sh" "/usr/bin/limit-speed"
download_or_copy "xray-limit.sh" "/usr/bin/xray-limit"
download_or_copy "xray-iplock.sh" "/usr/bin/xray-iplock"
download_or_copy "menu-vless.sh" "/usr/bin/menu-vless"
download_or_copy "menu-vmess.sh" "/usr/bin/menu-vmess"
download_or_copy "menu-socks.sh" "/usr/bin/menu-socks"
download_or_copy "menu-ss.sh" "/usr/bin/menu-ss"
download_or_copy "menu-trojan.sh" "/usr/bin/menu-trojan"
download_or_copy "menu-ssh.sh" "/usr/bin/menu-ssh"
# bckpbot.sh has no source file in this repository; do not request it.
download_or_copy "usernew.sh" "/usr/bin/usernew"
os_publish menu4.sh /usr/bin/menu 755 || exit 1
download_or_copy "custom-path.sh" "/usr/bin/custom-path"
download_or_copy "slowdns.sh" "/usr/bin/slowdns"
download_or_copy "add-slowdns.sh" "/usr/bin/add-slowdns"
download_or_copy "trial-slowdns.sh" "/usr/bin/trial-slowdns"
download_or_copy "del-slowdns.sh" "/usr/bin/del-slowdns"
download_or_copy "renew-slowdns.sh" "/usr/bin/renew-slowdns"
chmod +x /usr/bin/renew-slowdns
download_or_copy "slowdns-config.sh" "/usr/lib/slowdns-config.sh"
download_or_copy "xray-paths.sh" "/usr/lib/xray-paths.sh"
download_or_copy "xray-account-detail.sh" "/usr/lib/xray-account-detail.sh"
download_or_copy "account-expiry.sh" "/usr/lib/account-expiry.sh"
download_or_copy "status-notif.sh" "/usr/lib/status-notif.sh"
download_or_copy "xray-api.sh" "/usr/lib/xray-api.sh"
download_or_copy "webmin.sh" "/usr/bin/wbm"
download_or_copy "xp.sh" "/usr/bin/xp"
os_publish update.sh /usr/bin/update 755 || exit 1
download_or_copy "dns.sh" "/usr/bin/dns"
download_or_copy "netf.sh" "/usr/bin/netf"
download_or_copy "bbr.sh" "/usr/bin/bbr"
download_or_copy "backup.sh" "/usr/bin/backup"
chmod +x /usr/bin/backup

download_or_copy "factory-reset.sh" "/usr/local/bin/factory-reset.sh"
chmod +x /usr/local/bin/factory-reset.sh

os_publish install-api.sh /usr/bin/install-api 755 || exit 1
chmod +x /usr/bin/install-api
if ! /usr/bin/install-api; then
    echo "ERROR: Failed to install API backend!"
    exit 1
fi
chmod +x /usr/bin/add-ws
chmod +x /usr/bin/add-ssws
chmod +x /usr/bin/add-socks
chmod +x /usr/bin/add-vless
chmod +x /usr/bin/add-tr
chmod +x /usr/bin/custom-path
chmod +x /usr/bin/slowdns
chmod +x /usr/bin/add-slowdns
chmod +x /usr/bin/trial-slowdns
chmod +x /usr/bin/del-slowdns
chmod 644 /usr/lib/slowdns-config.sh
# SlowDNS is optional. Fresh installs deploy the manager only; the operator
# enables it later from menu SSH → SLOWDNS after DNS delegation is configured.
chmod 644 /usr/lib/xray-paths.sh
chmod 644 /usr/lib/xray-account-detail.sh
chmod 644 /usr/lib/account-expiry.sh
chmod 644 /usr/lib/status-notif.sh
chmod 644 /usr/lib/xray-api.sh
chmod +x /usr/bin/usernew
chmod +x /usr/bin/autoreboot
chmod +x /usr/bin/restart
chmod +x /usr/bin/tendang
chmod +x /usr/bin/clearlog
chmod +x /usr/bin/running
chmod +x /usr/bin/cek-trafik
chmod +x /usr/bin/cek-speed
chmod +x /usr/bin/cek-bandwidth
chmod +x /usr/bin/cek-expired
chmod +x /usr/bin/cek-ram
chmod +x /usr/bin/limit-speed
chmod +x /usr/bin/xray-limit
chmod +x /usr/bin/xray-iplock
chmod +x /usr/bin/menu-vless
chmod +x /usr/bin/menu-vmess
chmod +x /usr/bin/menu-ss
chmod +x /usr/bin/menu-socks
chmod +x /usr/bin/menu-trojan
chmod +x /usr/bin/menu-ssh
chmod +x /usr/bin/menu
chmod +x /usr/bin/wbm
chmod +x /usr/bin/xp
chmod +x /usr/bin/update
chmod +x /usr/bin/dns
chmod +x /usr/bin/netf
chmod +x /usr/bin/bbr


# > install gotop
    gotop_link="https://github.com/NevermoreSSH/gotop/releases/download/gotopV4/gotop_v4.2.0_linux_amd64.deb"
    if download_with_retry "$gotop_link" "/tmp/gotop.deb"; then
        dpkg -i /tmp/gotop.deb >/dev/null 2>&1 || true
        rm -f /tmp/gotop.deb
    else
        echo -e "${YELLOW}[ WARN ] Gagal mengunduh gotop, melewati instalasi gotop.${NC}"
    fi


# // Download / Setup License Checker
os_publish cek-lisensi.sh /usr/local/bin/cek-lisensi 755 || exit 1
chmod +x /usr/local/bin/cek-lisensi

# Hourly licence refresh from License Manager, independent of the lock crontab.
mkdir -p /etc/cron.d
cat > /etc/cron.d/licence-sync <<'LICENCE_SYNC'
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
17 * * * * root /usr/local/bin/cek-lisensi --sync
LICENCE_SYNC
chmod 644 /etc/cron.d/licence-sync

# > Setup Crontab
echo "*/3 * * * * root /usr/local/bin/cek-lisensi" >> /etc/crontab
echo "0 1 * * * root delete" >> /etc/crontab
echo "0 2 * * * root cleaner" >> /etc/crontab
echo "0 4 * * * root /usr/bin/delete" >> /etc/crontab
echo "0 7 * * * root /usr/bin/cleaner" >> /etc/crontab
if [ ! -f /etc/cron.d/xray-limit ]; then
cat > /etc/cron.d/xray-limit <<-END
*/5 * * * * root /usr/bin/xray-limit
END
fi
mkdir -p /etc/xray/limit
touch /etc/xray/limit/ip-vmess /etc/xray/limit/ip-vless /etc/xray/limit/ip-trojan
touch /etc/xray/limit/iplock-vmess /etc/xray/limit/iplock-vless /etc/xray/limit/iplock-trojan
touch /etc/xray/limit/warn-vmess /etc/xray/limit/warn-vless /etc/xray/limit/warn-trojan
touch /etc/xray/limit/lastunlock-vmess /etc/xray/limit/lastunlock-vless /etc/xray/limit/lastunlock-trojan
if [ ! -f /etc/xray/autolock-duration.conf ]; then
    echo "5" > /etc/xray/autolock-duration.conf
fi
if [ ! -f /etc/xray/autolock-mode.conf ]; then
    echo "balanced" > /etc/xray/autolock-mode.conf
fi
if [ ! -f /etc/xray/autolock-disabled ] && [ ! -f /etc/cron.d/xray-iplock ]; then
cat > /etc/cron.d/xray-iplock <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
* * * * * root /usr/bin/xray-iplock
END
chmod 644 /etc/cron.d/xray-iplock
fi
cd


cat > /etc/cron.d/xp_otm <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
* * * * * root /usr/bin/xp
END
chmod 644 /etc/cron.d/xp_otm

cat > /etc/cron.d/cl_otm <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
2 1 * * * root /usr/bin/clearlog
END
chmod 644 /etc/cron.d/cl_otm

# Keep Xray bandwidth-lock history for the day, then clear only this history
# at 07:00 local server time. SSH multi-login history is intentionally untouched.
cat > /etc/cron.d/clear-xray-limit <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
0 7 * * * root : > /root/log-xray-limit.txt
END
chmod 644 /etc/cron.d/clear-xray-limit

cat > /home/re_otm <<-END
7
END

service cron restart >/dev/null 2>&1
service cron reload >/dev/null 2>&1

clear && printf '\033[3J'
cat> /root/.profile << END
# ~/.profile: executed by Bourne-compatible login shells.

if [ "$BASH" ]; then
  if [ -f ~/.bashrc ]; then
    . ~/.bashrc
  fi
fi

mesg n || true
clear && printf '\033[3J'
menu
END
chmod 644 /root/.profile

if [ -f "/root/log-install.txt" ]; then
rm -fr /root/log-install.txt 
fi
if [ -f "/etc/afak.conf" ]; then
rm -fr /etc/afak.conf 
fi
if [ ! -f "/etc/log-create-user.log" ]; then
echo "Log All Account " > /etc/log-create-user.log
fi
history -c
aureb=$(cat /home/re_otm)
b=11
if [ $aureb -gt $b ]
then
gg="PM"
else
gg="AM"
fi
echo "1.1" >> /home/.ver
curl -sS ifconfig.me > /etc/myipvps
echo " "
echo "====================-[ Kedai SSH TUNNELING ]-===================="
echo ""
echo "------------------------------------------------------------"
echo ""
echo ""
echo "   >>> Service & Port"  | tee -a log-install.txt
echo "   - OpenSSH                 : 22"  | tee -a log-install.txt
echo "   - SSH Websocket           : 80" | tee -a log-install.txt
echo "   - SSH SSL Websocket       : 443" | tee -a log-install.txt
echo "   - Stunnel5                : 447, 777" | tee -a log-install.txt
echo "   - Dropbear                : 109, 143" | tee -a log-install.txt
echo "   - Badvpn                  : 7100-7300" | tee -a log-install.txt
echo "   - Nginx                   : 81" | tee -a log-install.txt
echo "   - XRAY  Vmess TLS         : 443" | tee -a log-install.txt
echo "   - XRAY  Vmess None TLS    : 80" | tee -a log-install.txt
echo "   - XRAY  Vless TLS         : 443" | tee -a log-install.txt
echo "   - XRAY  Vless None TLS    : 80" | tee -a log-install.txt
echo "   - Trojan GRPC             : 443" | tee -a log-install.txt
echo "   - Trojan WS               : 443" | tee -a log-install.txt
echo "   - Trojan GO               : 443" | tee -a log-install.txt
echo "   - Sodosok WS/GRPC         : 443" | tee -a log-install.txt
echo ""  | tee -a log-install.txt
echo "   >>> Server Information & Other Features"  | tee -a log-install.txt
echo "   - Timezone                : Asia/Jakarta (GMT +7)"  | tee -a log-install.txt
echo "   - Fail2Ban                : [ON]"  | tee -a log-install.txt
echo "   - Dflate                  : [ON]"  | tee -a log-install.txt
echo "   - IPtables                : [ON]"  | tee -a log-install.txt
echo "   - Auto-Reboot             : [ON]"  | tee -a log-install.txt
echo "   - IPv6                    : [OFF]"  | tee -a log-install.txt
echo "   - Autoreboot Off          : $aureb:00 $gg GMT + 7" | tee -a log-install.txt
echo "   - Autobackup Data" | tee -a log-install.txt
echo "   - AutoKill Multi Login User" | tee -a log-install.txt
echo "   - Auto Delete Expired Account" | tee -a log-install.txt
echo "   - Fully automatic script" | tee -a log-install.txt
echo "   - VPS settings" | tee -a log-install.txt
echo "   - Admin Control" | tee -a log-install.txt
echo "   - Change port" | tee -a log-install.txt
echo "   - Restore Data" | tee -a log-install.txt
echo "   - Full Orders For Various Services" | tee -a log-install.txt
echo ""
echo ""
echo "------------------------------------------------------------"
echo ""
echo "===============-[ Script Mod By KEDAI SSH TUNNELING ]-==============="
echo -e ""
echo ""
echo "" | tee -a log-install.txt
# // Install Monitoring service di akhir (idempotent, aman untuk server baru/lama)
echo -e "\033[0;32m[INFO]\033[0m Menjalankan installer VPS Monitor (SSE)..."
if [ -s "monitor.sh" ]; then
    chmod +x monitor.sh && ./monitor.sh
elif download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/monitor.sh" "monitor.sh"; then
    chmod +x monitor.sh && ./monitor.sh
else
    echo -e "${YELLOW}[ WARN ] Gagal mengunduh monitor.sh, lewati instalasi VPS Monitor.${NC}"
fi

for required_service in ssh dropbear stunnel4 cron fail2ban vnstat ws-stunnel xray nginx haproxy udp-custom api-backend badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300; do
    if [[ $(os_service_status "$required_service") != running ]]; then
        echo "Layanan wajib tidak aktif: $required_service" >&2
        exit 1
    fi
done
os_runtime_check ssh nginx haproxy fail2ban node xray || exit 1
os_health_check fail2ban-sshd || exit 1
rm -fr /root/weleh.sh
rm -fr /root/vnstat.sh 

# // Auto provisioning saat instalasi dari License Manager.
# Chat id dan bot token dikirim License Manager; nilai sensitif tidak pernah
# masuk ke log instalasi karena modul hanya mencetak status singkat.
if [[ -n "$AUTO_INSTALL" && -n "$TELE_ID" && -n "$BOT_TOKEN" ]]; then
    echo -e "\033[0;32m[INFO]\033[0m Menyiapkan bot Telegram, auth key, dan auto backup..."
    if [[ -x /usr/local/bin/api-modules/api-auto-auth.sh ]]; then
        BOT_TOKEN="$BOT_TOKEN" TELE_ID="$TELE_ID" KEY_TOKEN="$KEY_TOKEN" \
        APP_BASE_URL="$APP_BASE_URL" JOB_ID="$JOB_ID" BACKUP_INTERVAL_HOURS=12 \
            /usr/local/bin/api-modules/api-auto-auth.sh || echo -e "\033[0;33m[WARN]\033[0m Auto auth gagal, lanjut instalasi."
    else
        echo -e "\033[0;33m[WARN]\033[0m api-auto-auth.sh tidak ditemukan, lewati auto auth."
    fi
fi
rm -fr /root/ssh-vpn.sh
rm -fr /root/udp-custom.sh
rm -fr /root/ins-xray.sh
rm -fr /root/monitor.sh
rm -fr /root/setup.sh
rm -fr /root/domain

history -c

# Mode manual tetap menunggu Enter seperti sebelumnya.
# Mode AUTO_INSTALL tidak boleh menggantung di prompt; reboot terjadwal agar
# SSH stream dapat selesai (exit 0) dan daemon menerima status sukses.
if [[ -n "$AUTO_INSTALL" ]]; then
    echo -e "[ \033[0;32mOKEY\033[0m ] Instalasi otomatis selesai. Reboot dalam 10 detik."
    systemd-run --quiet --on-active=10s --timer-property=AccuracySec=1s /usr/bin/systemctl reboot || exit 1
    exit 0
else
    read -p "$( echo -e "Press ${orange}[ ${NC}${green}Enter${NC} ${CYAN}]${NC} For Reboot") "
    reboot
fi
