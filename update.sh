#!/bin/bash
# Script Auto Update untuk Fitur Timezone & Auto-Delete Presisi
# Update: Perbaikan ketidaksesuaian expired tahun 3031-3037 saat membuat akun via API
# Perbaikan dilakukan dengan membersihkan karakter Carriage Return (\r) pada parameter durasi,
# serta mengimplementasikan auto-detection format exp (jumlah hari, date string, atau UNIX timestamp).
# Created by Jules

# Warna
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

# Catat path absolut script ini sebelum working directory berubah (mis. cd /etc/nevermore-api/node)
UPDATE_SCRIPT_PATH=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    _update_script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
    if [ -n "$_update_script_dir" ]; then
        UPDATE_SCRIPT_PATH="${_update_script_dir}/$(basename "${BASH_SOURCE[0]}")"
    fi
fi

echo -e "[ ${GREEN}INFO${NC} ] Memulai Update..."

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

[[ $EUID == 0 ]] || exit 1
OS_MODE=update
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
os_stage_scripts \
    menu4.sh:0e20f4d6b1b0d6cc17899261cd58af9e5d762ab068fcfd1d9910a5d8569f3149 \
    cek-lisensi.sh:995279d2c15322de1c23a8c7bcef5c55177a28325f39b555d4260465324a0ecb \
    running.sh:be034fde2d704c149309c93b32d8066de8770bbca99089b44dde9a404e1ff74b \
    restart.sh:b6b47f69494b15b5078b63b4e4b5bfce110df624f74836cce4d83a48c2eee143 \
    install-api.sh:64f8eac857e7b26b636c50459fa9ea3510a3c7d6090f1a7fed65dad5a154a95c \
    ssl-renew.sh:d208b67819f872a48ee3bd43f7be2e055d57782319824658e2e715369145b8d2 || exit 1
os_files=(/usr/bin/menu /usr/local/bin/cek-lisensi "$OS_LIB" /usr/bin/running /usr/bin/restart /usr/bin/install-api /usr/bin/update /usr/local/bin/ssl_renew.sh
    /etc/default/dropbear /etc/haproxy/haproxy.cfg /etc/systemd/system/haproxy.service.d/override.conf
    /etc/ssh/sshd_config /etc/ssh/sshd_config.d/60-cloudimg-settings.conf /etc/fail2ban/jail.local
    /etc/nginx/conf.d/00-realip-cf.conf /etc/nginx/conf.d/xray.conf /etc/nginx/conf.d/xray-custom-paths.inc
    /etc/nevermore-api/node/server.js /etc/nevermore-api/node/package.json /etc/nevermore-api/node/package-lock.json)
os_snapshot "${os_files[@]}" || exit 1
OS_COMMITTED=0
trap 'if [[ $OS_COMMITTED == 0 ]]; then os_restore "${os_files[@]}"; fi; rm -rf -- "$OS_STAGE"' EXIT
mkdir -p /usr/local/lib/dynamic && os_publish osCompat.sh "$OS_LIB" 644 || exit 1
os_publish install-api.sh /usr/bin/install-api 755 || exit 1
os_publish ssl-renew.sh /usr/local/bin/ssl_renew.sh 755 || exit 1
os_ensure_node || exit 1
os_runtime_check node || exit 1

# 1. Update Timezone ke Asia/Jakarta
echo -e "[ ${GREEN}INFO${NC} ] Mengatur Timezone ke Asia/Jakarta..."
timedatectl set-timezone Asia/Jakarta
ln -fs /usr/share/zoneinfo/Asia/Jakarta /etc/localtime

# 1.5 Update cron job xp_otm
echo -e "[ ${GREEN}INFO${NC} ] Memastikan cron job auto-delete (xp_otm) terpasang..."
cat > /etc/cron.d/xp_otm <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
* * * * * root /usr/bin/xp
END
chmod 644 /etc/cron.d/xp_otm

# Clear only Xray bandwidth-lock history at 07:00. Keep SSH lock history intact.
cat > /etc/cron.d/clear-xray-limit <<-END
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
0 7 * * * root : > /root/log-xray-limit.txt
END
chmod 644 /etc/cron.d/clear-xray-limit

# Ensure Xray AutoLock Multi-Login IP is initialized and active by default (5 minutes)
mkdir -p /etc/xray/limit
touch /etc/xray/limit/ip-vmess /etc/xray/limit/ip-vless /etc/xray/limit/ip-trojan
touch /etc/xray/limit/iplock-vmess /etc/xray/limit/iplock-vless /etc/xray/limit/iplock-trojan
touch /etc/xray/limit/warn-vmess /etc/xray/limit/warn-vless /etc/xray/limit/warn-trojan
touch /etc/xray/limit/lastunlock-vmess /etc/xray/limit/lastunlock-vless /etc/xray/limit/lastunlock-trojan
if [ ! -f /etc/xray/autolock-duration.conf ] || ! grep -qE '^[0-9]+$' /etc/xray/autolock-duration.conf; then
    echo "5" > /etc/xray/autolock-duration.conf
fi
if [ ! -f /etc/xray/autolock-mode.conf ] || ! grep -qE '^(balanced|strict)$' /etc/xray/autolock-mode.conf; then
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

# 2. Download Script Baru
REPO="https://raw.githubusercontent.com/KedaiVPN/dynamic/main"

echo -e "[ ${GREEN}INFO${NC} ] Mendownload script yang termasuk dalam daftar update..."



# Static update list. Files not listed here are intentionally left untouched.
# Download, validate Bash syntax, then atomically replace the installed file.
update_local_script() {
    local script_name="$1"
    local target_file="$2"
    local kind="${3:-bash}"
    local tmp_file

    case "$script_name" in
        update.sh)
            if [[ -f $UPDATE_SCRIPT_PATH ]]; then
                cp "$UPDATE_SCRIPT_PATH" "$OS_STAGE/update.sh" && bash -n "$OS_STAGE/update.sh" || return 1
                os_publish update.sh "$target_file" 755
                return $?
            fi
            ;;
        running.sh|restart.sh|menu4.sh|cek-lisensi.sh)
            os_publish "$script_name" "$target_file" 755
            return $?
            ;;
    esac
    tmp_file=$(mktemp "${target_file}.update.XXXXXX")
    if ! download_with_retry "${REPO}/${script_name}?v=$(date +%s)" "$tmp_file" || [ ! -s "$tmp_file" ]; then
        rm -f "$tmp_file"
        echo -e "[ ${RED}SKIP${NC} ] ${script_name}: source unavailable; existing file was kept."
        return 0
    fi
    case "$kind" in
        bash)
            if ! bash -n "$tmp_file"; then
                rm -f "$tmp_file"
                echo -e "[ ${RED}SKIP${NC} ] ${script_name}: Bash validation failed; existing file was kept."
                return 0
            fi
            ;;
        python)
            if ! python3 -m py_compile "$tmp_file"; then
                rm -f "$tmp_file" "${tmp_file}c"
                echo -e "[ ${RED}SKIP${NC} ] ${script_name}: Python validation failed; existing file was kept."
                return 0
            fi
            rm -f "${tmp_file}c"
            ;;
        *)
            rm -f "$tmp_file"
            echo -e "[ ${RED}SKIP${NC} ] ${script_name}: unknown validator; existing file was kept."
            return 0
            ;;
    esac
    chmod 755 "$tmp_file"
    mv "$tmp_file" "$target_file"
    echo -e "[ ${GREEN}OK${NC} ] ${script_name} updated."
}

# Data-only helper scripts are also syntax-validated before installing.
update_library_script() {
    local script_name="$1"
    local target_file="$2"
    local tmp_file

    tmp_file=$(mktemp "${target_file}.update.XXXXXX")
    if download_with_retry "${REPO}/${script_name}?v=$(date +%s)" "$tmp_file" && bash -n "$tmp_file"; then
        chmod 644 "$tmp_file"
        mv "$tmp_file" "$target_file"
        echo -e "[ ${GREEN}OK${NC} ] ${script_name} updated."
    else
        rm -f "$tmp_file"
        echo -e "[ ${RED}ERROR${NC} ] Failed to update ${script_name}; existing file was kept."
        return 1
    fi
}

# Mandatory SlowDNS helpers precede every collector/provisioning dependent.
# This never creates /etc/cron.d/tendang: operator AutoKill OFF stays OFF.
install_slowdns_package_helpers() {
    local stage helper
    stage=$(mktemp -d /usr/lib/.slowdns-helpers.XXXXXX) || return 1
    for helper in slowdns-session-lock.py slowdns-session-evidence.py slowdns-account-lock.py slowdns-account-lock.sh; do
        if ! download_with_retry "${REPO}/${helper}?v=$(date +%s)" "$stage/$helper"; then
            rm -rf "$stage"
            return 1
        fi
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

# Install required helper before publishing any dependent menu/API files.
update_library_script "account-expiry.sh" "/usr/lib/account-expiry.sh" || exit 1

# Refresh every terminal-side VMESS/VLESS/Trojan creator. Older servers used
# stale hardcoded /vmess,/vless,/trojan-ws values even after custom-path itself
# was installed; these scripts must read /usr/lib/xray-paths.sh too.
update_local_script "add-ws.sh" "/usr/bin/add-ws" || true
update_local_script "add-vless.sh" "/usr/bin/add-vless" || true
update_local_script "add-tr.sh" "/usr/bin/add-tr" || true
update_local_script "menu-vmess.sh" "/usr/bin/menu-vmess" || true
update_local_script "menu-vless.sh" "/usr/bin/menu-vless" || true
update_local_script "menu-trojan.sh" "/usr/bin/menu-trojan" || true
update_local_script "menu-ssh.sh" "/usr/bin/menu-ssh" || true
update_local_script "tendang.sh" "/usr/bin/tendang" || true
update_local_script "xray-limit.sh" "/usr/bin/xray-limit" || true
update_local_script "xray-iplock.sh" "/usr/bin/xray-iplock" || true
update_local_script "menu4.sh" "/usr/bin/menu" || exit 1
update_local_script "custom-path.sh" "/usr/bin/custom-path" || true

# Refresh all other account creators, menus, and utilities so branding & URLs are fully synced
# Remove legacy orphan Trojan-Go scripts from older installs (Trojan GO links use Xray trojan-ws)
rm -f /usr/bin/add-trgo /usr/bin/menu-trgo
update_local_script "add-ssws.sh" "/usr/bin/add-ssws" || true
update_local_script "add-socks.sh" "/usr/bin/add-socks" || true
update_local_script "usernew.sh" "/usr/bin/usernew" || true
update_local_script "menu-ss.sh" "/usr/bin/menu-ss" || true
update_local_script "menu-socks.sh" "/usr/bin/menu-socks" || true
update_local_script "autoreboot.sh" "/usr/bin/autoreboot" || true
update_local_script "restart.sh" "/usr/bin/restart" || exit 1
update_local_script "clearlog.sh" "/usr/bin/clearlog" || true
update_local_script "logcleaner.sh" "/usr/bin/cleaner" || true
update_local_script "running.sh" "/usr/bin/running" || exit 1
update_local_script "cek-trafik.sh" "/usr/bin/cek-trafik" || true
update_local_script "cek-bandwidth.sh" "/usr/bin/cek-bandwidth" || true
update_local_script "cek-expired.sh" "/usr/bin/cek-expired" || true
# ram.sh is Python and limit-speed.sh is Bash; use their correct validators.
update_local_script "ram.sh" "/usr/bin/cek-ram" python || true
update_local_script "limit-speed.sh" "/usr/bin/limit-speed" bash || true
# bckpbot.sh has no source file in this repository; do not request it.
update_local_script "backup.sh" "/usr/bin/backup" || true
update_local_script "restore.sh" "/usr/bin/restore" || true
update_local_script "webmin.sh" "/usr/bin/wbm" || true
update_local_script "xp.sh" "/usr/bin/xp" || true
update_local_script "dns.sh" "/usr/bin/dns" || true
update_local_script "netf.sh" "/usr/bin/netf" || true
update_local_script "bbr.sh" "/usr/bin/bbr" || true
update_local_script "factory-reset.sh" "/usr/local/bin/factory-reset.sh" || true
update_local_script "update.sh" "/usr/bin/update" || exit 1
# Licence lock script. Kept in the update list so a VPS that runs update.sh
# receives the release that leaves haproxy, nginx and api-backend running.
update_local_script "cek-lisensi.sh" "/usr/local/bin/cek-lisensi" || exit 1

update_slowdns_runtime() {
    local manager
    manager=$(mktemp /usr/bin/.slowdns-manager.XXXXXX) || return 1
    if ! download_with_retry "${REPO}/slowdns.sh?v=$(date +%s)" "$manager" || \
        ! bash -n "$manager" || ! grep -Fq 'update-binary) update_binary ;;' "$manager"; then
        rm -f "$manager"
        echo -e "[ ${RED}ERROR${NC} ] Manager SlowDNS terbaru gagal divalidasi; update binary dibatalkan."
        return 1
    fi
    if ! chmod 755 "$manager" || ! mv -f "$manager" /usr/bin/slowdns; then
        rm -f "$manager"
        return 1
    fi
    SLOWDNS_BINARY_URL="${REPO}/slowdns-linux-amd64?v=$(date +%s)" /usr/bin/slowdns update-binary
}
update_slowdns_runtime || exit 1

update_local_script "add-slowdns.sh" "/usr/bin/add-slowdns" || true
update_local_script "trial-slowdns.sh" "/usr/bin/trial-slowdns" || true
update_local_script "del-slowdns.sh" "/usr/bin/del-slowdns" || true
update_local_script "renew-slowdns.sh" "/usr/bin/renew-slowdns" || exit 1

# Runtime updates preserve keys, IPv4 settings and inactive service state.
# Installing or enabling SlowDNS remains opt-in from menu SSH → SLOWDNS.
update_library_script "slowdns-config.sh" "/usr/lib/slowdns-config.sh" || true
update_library_script "xray-paths.sh" "/usr/lib/xray-paths.sh" || true
update_library_script "xray-account-detail.sh" "/usr/lib/xray-account-detail.sh" || true
update_library_script "status-notif.sh" "/usr/lib/status-notif.sh" || true
update_library_script "xray-api.sh" "/usr/lib/xray-api.sh" || true
# # wget -q -O /usr/bin/xray-limit "${REPO}/xray-limit.sh" && chmod +x /usr/bin/xray-limit
# wget -q -O /home/.ver "${REPO}/test/versions"
# # wget -q -O /usr/bin/tendang "${REPO}/tendang.sh" && chmod +x /usr/bin/tendang
# # # # wget -q -O /usr/bin/menu-ssh "${REPO}/menu-ssh.sh" && chmod +x /usr/bin/menu-ssh
# Update UDP Custom for HTTP Custom app
# echo -e "[ ${GREEN}INFO${NC} ] Menerapkan patch UDP Custom..."
# wget -q -O /root/udp-custom.sh "${REPO}/udp-custom.sh"
# if [ -f "/root/udp-custom.sh" ]; then
#     chmod +x /root/udp-custom.sh
#     cd /root
#     ./udp-custom.sh
#     rm -f /root/udp-custom.sh
# else
#     echo -e "[ ${RED}ERROR${NC} ] Gagal mendownload udp-custom.sh"
# fi

# # wget -q -O /usr/bin/menu-vmess "${REPO}/menu-vmess.sh" && chmod +x /usr/bin/menu-vmess
# # wget -q -O /usr/bin/menu-vless "${REPO}/menu-vless.sh" && chmod +x /usr/bin/menu-vless
# # wget -q -O /usr/bin/menu-trojan "${REPO}/menu-trojan.sh" && chmod +x /usr/bin/menu-trojan
# # wget -q -O /usr/bin/menu-ss "${REPO}/menu-ss.sh" && chmod +x /usr/bin/menu-ss
# # wget -q -O /usr/bin/cek-trafik "${REPO}/cek-trafik.sh" && chmod +x /usr/bin/cek-trafik
# Scripts previously updated here are now handled safely with syntax validation by update_local_script above
# # wget -q -O /usr/local/bin/factory-reset.sh "${REPO}/factory-reset.sh" && chmod +x /usr/local/bin/factory-reset.sh

echo -e "[ ${GREEN}INFO${NC} ] Mengupdate rclone.conf..."
mkdir -p /root/.config/rclone
# wget -q -O /root/.config/rclone/rclone.conf "${REPO}/rclone.conf"

update_local_script "ws-stunnel" "/usr/local/bin/ws-stunnel" python || true
systemctl restart ws-stunnel >/dev/null 2>&1

# --- HOTFIX: APPLY DROPBEAR, HAPROXY, DAN BANNER FIX PADA SERVER YANG SUDAH JALAN ---

echo -e "[ ${GREEN}INFO${NC} ] Menerapkan patch & membersihkan cron..."

# Hapus backup ganda bawaan dari instalasi lama
sed -i '/root backup/d' /etc/crontab
sed -i '/root \/usr\/bin\/backup/d' /etc/crontab

# Hapus auto-reboot paksa dari instalasi lama
sed -i '/root reboot/d' /etc/crontab
sed -i '/root \/usr\/bin\/reboot/d' /etc/crontab

echo -e "[ ${GREEN}INFO${NC} ] Memastikan cron auto-renew SSL..."
{
    crontab -l 2>/dev/null | grep -v 'ssl_renew.sh' || true
    echo "15 03 */3 * * /usr/local/bin/ssl_renew.sh"
} | crontab -

os_exim_loopback || echo "Peringatan: periksa konfigurasi loopback Exim4." >&2
os_service_restart cron || exit 1

echo -e "[ ${GREEN}INFO${NC} ] Menerapkan patch Dropbear & HAProxy..."
# Fix Dropbear (install paket dropbear otomatis jika sebelumnya gagal terinstall)
if ! dpkg -s dropbear >/dev/null 2>&1 || [ ! -x /usr/sbin/dropbear ]; then
    echo -e "[ ${GREEN}INFO${NC} ] Dropbear belum terpasang, menginstall paket dropbear..."
    apt_with_retry update -y >/dev/null 2>&1 || true
    apt_with_retry install -y dropbear || exit 1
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
os_service_restart dropbear || exit 1

# Ensure vnstat is installed if missing
if ! command -v vnstat >/dev/null 2>&1; then
    echo -e "[ ${GREEN}INFO${NC} ] vnStat belum terpasang, menginstall paket vnstat..."
    apt_with_retry update -y >/dev/null 2>&1 || true
    os_install_required vnstat || exit 1
    systemctl enable vnstat >/dev/null 2>&1 || true
    os_service_restart vnstat || exit 1
fi

# Fix HAProxy
apt_with_retry -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" install -f -y haproxy || exit 1

mkdir -p /run/haproxy
chown -R haproxy:haproxy /run/haproxy 2>/dev/null || true

# Cegah error "Start request repeated too quickly"
mkdir -p /etc/systemd/system/haproxy.service.d
cat > /etc/systemd/system/haproxy.service.d/override.conf << EOF
[Unit]
StartLimitIntervalSec=0

[Service]
Restart=always
RestartSec=2
EOF
systemctl daemon-reload

sed -i 's/ tfo//g' /etc/haproxy/haproxy.cfg
sed -i '/chroot/d' /etc/haproxy/haproxy.cfg
sed -i '/option httplog/d' /etc/haproxy/haproxy.cfg

# Optimasi batas TCP dan antrean untuk mencegah internet timeout/port exhaustion
# Menaikkan ulimit-n ke 250000 karena HAProxy secara internal butuh FD minimal >200051 untuk melayani 100000 koneksi
sed -i '/stats socket/i \    maxconn 100000\n    ulimit-n 250000' /etc/haproxy/haproxy.cfg
sed -i '/option dontlognull/a \    maxconn 100000\n    option tcp-smart-accept\n    option tcp-smart-connect\n    timeout tarpit 1m' /etc/haproxy/haproxy.cfg
# Mencegah duplikasi jika skrip di run berkali-kali
sed -i '/maxconn 100000/d' /etc/haproxy/haproxy.cfg
sed -i '/ulimit-n 200000/d' /etc/haproxy/haproxy.cfg
sed -i '/ulimit-n 250000/d' /etc/haproxy/haproxy.cfg
sed -i '/option tcp-smart-accept/d' /etc/haproxy/haproxy.cfg
sed -i '/option tcp-smart-connect/d' /etc/haproxy/haproxy.cfg
sed -i '/option clitcpka/d' /etc/haproxy/haproxy.cfg
sed -i '/timeout tarpit 1m/d' /etc/haproxy/haproxy.cfg
sed -i '/timeout client-fin/d' /etc/haproxy/haproxy.cfg
sed -i '/timeout server-fin/d' /etc/haproxy/haproxy.cfg
sed -i '/stats socket/i \    maxconn 100000\n    ulimit-n 250000' /etc/haproxy/haproxy.cfg
sed -i '/option dontlognull/a \    maxconn 100000\n    option tcp-smart-accept\n    option tcp-smart-connect\n    option clitcpka\n    timeout tarpit 1m\n    timeout client-fin 15s\n    timeout server-fin 15s' /etc/haproxy/haproxy.cfg


# Meneruskan traffic HTTP murni (SSE/API) ke Nginx, bukan ke Dropbear
sed -i '/acl is_http2/d' /etc/haproxy/haproxy.cfg
sed -i '/acl is_http11/d' /etc/haproxy/haproxy.cfg
sed -i '/use_backend ws_backend if is_http11/d' /etc/haproxy/haproxy.cfg
sed -i '/use_backend ws_proxy_backend if is_http11/d' /etc/haproxy/haproxy.cfg

sed -i '/acl is_websocket_ssl hdr(Upgrade) -i websocket/a \    acl is_http11 ssl_fc_alpn -i http/1.1\n    acl is_http2 ssl_fc_alpn -i h2' /etc/haproxy/haproxy.cfg
sed -i '/use_backend ws_\(proxy_\)\?backend if is_websocket_ssl/a \    use_backend ws_proxy_backend if is_http11' /etc/haproxy/haproxy.cfg

# Route public HTTP/HTTPS frontends through dedicated proxy-protocol Nginx listeners (1011/1014)
# while preserving non-proxy-protocol ws_backend (1010) for slowdns_demux.
python3 - <<'PY' /etc/haproxy/haproxy.cfg 2>/dev/null || true
import re, sys
path = sys.argv[1]
with open(path, 'r') as f:
    cfg = f.read()

cfg = re.sub(
    r'(^frontend\s+(?:http|https)_frontend[\s\S]*?)(?=^backend\s|^frontend\s|\Z)',
    lambda m: m.group(0)
        .replace('use_backend ws_backend', 'use_backend ws_proxy_backend')
        .replace('use_backend grpc_backend', 'use_backend grpc_proxy_backend'),
    cfg,
    flags=re.M,
)

# Ensure ws_backend stays on 1010 without send-proxy (for slowdns_demux)
cfg = re.sub(
    r'(^backend\s+ws_backend\b[\s\S]*?)(?=^backend\s|^frontend\s|\Z)',
    'backend ws_backend\n    mode tcp\n    server ws_server 127.0.0.1:1010\n\n',
    cfg,
    flags=re.M,
)

if not re.search(r'^backend\s+ws_proxy_backend\b', cfg, re.M):
    cfg += "\nbackend ws_proxy_backend\n    mode tcp\n    server ws_proxy_server 127.0.0.1:1011 send-proxy\n"
if not re.search(r'^backend\s+grpc_proxy_backend\b', cfg, re.M):
    cfg += "\nbackend grpc_proxy_backend\n    mode tcp\n    server grpc_proxy_server 127.0.0.1:1014 send-proxy\n"

with open(path, 'w') as f:
    f.write(cfg)
PY

# SlowDNS multiplexer (SSH / V2Ray)
if ! grep -q 'frontend slowdns_demux' /etc/haproxy/haproxy.cfg 2>/dev/null; then
    cat >> /etc/haproxy/haproxy.cfg << 'EOF'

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
fi

os_runtime_check haproxy || exit 1
systemctl daemon-reload >/dev/null 2>&1
systemctl enable haproxy >/dev/null 2>&1

# Fix Banner Issue.net (Hapus duplikasi SSHD)
if download_with_retry "${REPO}/issue.net" "/etc/issue.net"; then
    chmod +x /etc/issue.net
fi
sed -i '/Banner \/etc\/issue.net/d' /etc/ssh/sshd_config
echo "Banner /etc/issue.net" >> /etc/ssh/sshd_config
os_reload_ssh || exit 1

# Fix TCP Kernel (Mencegah port exhaustion / time_wait numpuk)
mkdir -p /etc/modules-load.d
cat > /etc/modules-load.d/conntrack.conf << 'EOF'
nf_conntrack
EOF
modprobe nf_conntrack >/dev/null 2>&1 || true

sed -i '/net.core.somaxconn/d' /etc/sysctl.conf
sed -i '/net.ipv4.tcp_fin_timeout/d' /etc/sysctl.conf
sed -i '/net.ipv4.tcp_max_syn_backlog/d' /etc/sysctl.conf
sed -i '/net.ipv4.tcp_max_tw_buckets/d' /etc/sysctl.conf
sed -i '/net.netfilter.nf_conntrack_max/d' /etc/sysctl.conf

echo "net.core.somaxconn = 65535" >> /etc/sysctl.conf
echo "net.ipv4.tcp_fin_timeout = 15" >> /etc/sysctl.conf
echo "net.ipv4.tcp_max_syn_backlog = 65535" >> /etc/sysctl.conf
echo "net.ipv4.tcp_max_tw_buckets = 2000000" >> /etc/sysctl.conf
echo "net.netfilter.nf_conntrack_max = 2000000" >> /etc/sysctl.conf

mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-conntrack.conf << 'EOF'
net.netfilter.nf_conntrack_max = 2000000
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
EOF
prev_rmem_default=$(sysctl -n net.core.rmem_default 2>/dev/null || echo 0)
sed -i '/^[[:space:]]*net\.core\.rmem_default[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.wmem_default[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.rmem_max[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.wmem_max[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.core\.netdev_max_backlog[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
cat > /etc/sysctl.d/99-udp-buffer.conf << 'EOF'
net.core.rmem_default = 8388608
net.core.wmem_default = 8388608
net.core.rmem_max = 67108864
net.core.wmem_max = 67108864
net.core.netdev_max_backlog = 250000
EOF
sed -i '/^[[:space:]]*net\.ipv4\.ip_local_port_range[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.ip_local_reserved_ports[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
cat > /etc/sysctl.d/99-xray-ports.conf << 'EOF'
net.ipv4.ip_local_port_range = 11000 65000
net.ipv4.ip_local_reserved_ports = 10000-10100
EOF
sed -i '/^[[:space:]]*net\.ipv4\.tcp_keepalive_time[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.tcp_keepalive_intvl[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.tcp_keepalive_probes[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
sed -i '/^[[:space:]]*net\.ipv4\.tcp_retries2[[:space:]]*=/d' /etc/sysctl.conf 2>/dev/null || true
cat > /etc/sysctl.d/99-xray-keepalive.conf << 'EOF'
net.ipv4.tcp_keepalive_time = 20
net.ipv4.tcp_keepalive_intvl = 5
net.ipv4.tcp_keepalive_probes = 3
net.ipv4.tcp_retries2 = 8
EOF
sysctl -w net.ipv4.ip_local_port_range="11000 65000" >/dev/null 2>&1 || true
sysctl -w net.ipv4.ip_local_reserved_ports="10000-10100" >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_keepalive_time=20 >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_keepalive_intvl=5 >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_keepalive_probes=3 >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_retries2=8 >/dev/null 2>&1 || true
sysctl -w net.core.rmem_default=8388608 >/dev/null 2>&1 || true
sysctl -w net.core.wmem_default=8388608 >/dev/null 2>&1 || true
sysctl -w net.core.rmem_max=67108864 >/dev/null 2>&1 || true
sysctl -w net.core.wmem_max=67108864 >/dev/null 2>&1 || true
sysctl -w net.core.netdev_max_backlog=250000 >/dev/null 2>&1 || true
sysctl -p >/dev/null 2>&1 || true
sysctl --system >/dev/null 2>&1 || true

# Enable Receive Packet Steering (RPS) across vCPUs
mkdir -p /usr/local/sbin /etc/systemd/system
cat > /usr/local/sbin/enable-rps.sh << 'RPSEOF'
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
RPSEOF
chmod 755 /usr/local/sbin/enable-rps.sh
cat > /etc/systemd/system/network-rps.service << 'RPSSVCEOF'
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
RPSSVCEOF
chmod 644 /etc/systemd/system/network-rps.service
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable --now network-rps.service >/dev/null 2>&1 || true

# Migrate BadVPN UDPGW from screen/rc.local to dedicated systemd unit (1M FD limit, nobody UID, no QUIC stall)
sed -i '/badvpn-udpgw/d' /etc/rc.local 2>/dev/null || true
badvpn_unit_tmp=$(mktemp /tmp/badvpn-udpgw.unit.XXXXXX)
cat > "$badvpn_unit_tmp" << 'UDPGWEOF'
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

badvpn_needs_restart=0
if [ ! -f /etc/systemd/system/badvpn-udpgw@.service ] || ! cmp -s "$badvpn_unit_tmp" /etc/systemd/system/badvpn-udpgw@.service; then
    mv -f "$badvpn_unit_tmp" /etc/systemd/system/badvpn-udpgw@.service
    chmod 644 /etc/systemd/system/badvpn-udpgw@.service
    systemctl daemon-reload >/dev/null 2>&1 || true
    badvpn_needs_restart=1
else
    rm -f "$badvpn_unit_tmp"
fi

for port in 7100 7200 7300; do
    if ! systemctl is-active --quiet "badvpn-udpgw@${port}" 2>/dev/null; then
        badvpn_needs_restart=1
    fi
done
if [ "$(pgrep -xc badvpn-udpgw 2>/dev/null || echo 0)" -gt 3 ]; then
    badvpn_needs_restart=1
fi

if [ "$badvpn_needs_restart" -eq 1 ]; then
    systemctl stop badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1 || true
    pkill -x badvpn-udpgw >/dev/null 2>&1 || true
    screen -wipe >/dev/null 2>&1 || true
    systemctl enable --now badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1 || true
else
    systemctl enable badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300 >/dev/null 2>&1 || true
fi

# Block outbound QUIC (UDP 443) ONLY for badvpn-udpgw (nobody) so YouTube/browsers fall back cleanly to TCP/443
if command -v iptables >/dev/null 2>&1; then
    need_iptables_save=0
    if ! iptables -C OUTPUT -p udp -m owner --uid-owner nobody --dport 443 -m comment --comment badvpn-block-quic -j REJECT --reject-with icmp-port-unreachable >/dev/null 2>&1; then
        if iptables -A OUTPUT -p udp -m owner --uid-owner nobody --dport 443 -m comment --comment badvpn-block-quic -j REJECT --reject-with icmp-port-unreachable >/dev/null 2>&1; then
            need_iptables_save=1
        fi
    elif [ -f /etc/iptables/rules.v4 ] && ! grep -Fq 'badvpn-block-quic' /etc/iptables/rules.v4 2>/dev/null; then
        need_iptables_save=1
    fi
    if [ "$need_iptables_save" -eq 1 ] && command -v iptables-save >/dev/null 2>&1 && [ -d /etc/iptables ]; then
        iptables-save > /etc/iptables/rules.v4.tmp 2>/dev/null || true
        if [ -s /etc/iptables/rules.v4.tmp ] && iptables-restore --test < /etc/iptables/rules.v4.tmp >/dev/null 2>&1; then
            chmod 600 /etc/iptables/rules.v4.tmp
            mv -f /etc/iptables/rules.v4.tmp /etc/iptables/rules.v4
        else
            rm -f /etc/iptables/rules.v4.tmp
        fi
    fi
fi

# Sync SlowDNS watchdog, migrate legacy upstream (127.0.0.1:22 -> 127.0.0.1:10053 demux),
# and apply new 8MB socket buffer if SlowDNS is already active (never auto-enable)
if systemctl is-active --quiet slowdns.service 2>/dev/null; then
    if [ -x /usr/bin/slowdns ]; then
        # One-time migration: pre-demux units point straight at sshd (:22) and would
        # reset every VMess/VLESS stream. Re-run sync so env+service get upstream 10053.
        if grep -q '127.0.0.1:22' /etc/systemd/system/slowdns.service 2>/dev/null && \
           ! grep -q '127.0.0.1:10053' /etc/systemd/system/slowdns.service 2>/dev/null; then
            /usr/bin/slowdns sync >/dev/null 2>&1 || true
        else
            /usr/bin/slowdns sync-watchdog >/dev/null 2>&1 || true
        fi
    fi
    if [ "${prev_rmem_default:-0}" -lt 8388608 ] 2>/dev/null; then
        systemctl restart slowdns.service >/dev/null 2>&1 || true
    fi
fi

# SlowDNS Handshake Optimization & Cloudimg SSH Drop-in Cleanup
sshd_needs_reload=0
if [ -f /etc/ssh/sshd_config.d/60-cloudimg-settings.conf ]; then
    rm -f /etc/ssh/sshd_config.d/60-cloudimg-settings.conf
    sshd_needs_reload=1
fi
if ! grep -q "SlowDNS Handshake Optimization" /etc/ssh/sshd_config; then
    cat >> /etc/ssh/sshd_config << 'SSHEOF'

# SlowDNS Handshake Optimization
KexAlgorithms curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,diffie-hellman-group14-sha256,diffie-hellman-group-exchange-sha256
Ciphers chacha20-poly1305@openssh.com,aes128-ctr,aes256-ctr
MACs hmac-sha2-256-etm@openssh.com,hmac-sha2-256,hmac-sha1
HostKeyAlgorithms ssh-ed25519,ecdsa-sha2-nistp256,rsa-sha2-256,ssh-rsa
MaxStartups 60:30:200
SSHEOF
    sshd_needs_reload=1
fi
if ! grep -qE '^[[:space:]]*MaxStartups[[:space:]]+60:30:200' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*MaxStartups[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'MaxStartups 60:30:200\n' >> /etc/ssh/sshd_config
    sshd_needs_reload=1
fi
if ! grep -qE '^[[:space:]]*ClientAliveInterval[[:space:]]+20' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*ClientAliveInterval[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'ClientAliveInterval 20\n' >> /etc/ssh/sshd_config
    sshd_needs_reload=1
fi
if ! grep -qE '^[[:space:]]*ClientAliveCountMax[[:space:]]+3' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*ClientAliveCountMax[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'ClientAliveCountMax 3\n' >> /etc/ssh/sshd_config
    sshd_needs_reload=1
fi
if ! grep -qE '^[[:space:]]*TCPKeepAlive[[:space:]]+yes' /etc/ssh/sshd_config; then
    sed -i '/^[[:space:]]*TCPKeepAlive[[:space:]]\+/d' /etc/ssh/sshd_config
    printf 'TCPKeepAlive yes\n' >> /etc/ssh/sshd_config
    sshd_needs_reload=1
fi
if [ "$sshd_needs_reload" -eq 1 ]; then
    os_reload_ssh || exit 1
fi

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

# Fail2Ban protection for all SSH ports (22, 2253, 40000) with localhost whitelisted
# Use systemd backend so logcleaner clearing /var/log/auth.log never resets fail2ban tracking
if [ ! -d /etc/fail2ban ] || ! command -v fail2ban-server >/dev/null 2>&1; then
    echo -e "[ ${GREEN}INFO${NC} ] Fail2Ban belum terpasang, menginstall fail2ban & python3-systemd..."
    apt_with_retry update -y >/dev/null 2>&1 || true
    apt_with_retry install -y fail2ban python3-systemd python3-pyinotify whois || exit 1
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
    os_runtime_check fail2ban || exit 1
    os_service_restart fail2ban || exit 1
    f2b_ready=0
    for attempt in {1..30}; do
        if fail2ban-client status sshd >/dev/null 2>&1; then
            f2b_ready=1
            break
        fi
        sleep 1
    done
    [[ $f2b_ready == 1 ]] || { echo 'Fail2ban belum siap setelah restart.' >&2; exit 1; }
    os_health_check fail2ban fail2ban-sshd || exit 1
else
    echo "Konfigurasi Fail2ban tidak tersedia." >&2
    exit 1
fi

# Fix Nginx Xray Routing Proxy (agar Vmess/Vless/Trojan bisa connect dari port 443 + forward real IP)
# Preserve custom aliases independently when rewriting the base template.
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

domain=$(cat /etc/xray/domain)
cat >/etc/nginx/conf.d/xray.conf <<EOF
server {
    listen 1010 so_keepalive=on reuseport;
    listen 1011 proxy_protocol so_keepalive=on reuseport;
    server_name 127.0.0.1 localhost \$domain;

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

    # Additive custom WebSocket aliases; default routes below remain unchanged.
    include /etc/nginx/conf.d/xray-custom-paths.inc;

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
}

server {
    listen 1013 http2 so_keepalive=on reuseport;
    listen 1014 http2 proxy_protocol so_keepalive=on reuseport;
    server_name 127.0.0.1 localhost \$domain;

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
os_nginx_http2 /etc/nginx/conf.d/xray.conf || exit 1
os_runtime_check nginx || exit 1
if [ -x /usr/bin/custom-path ] && [ -s /etc/xray/custom-path-aliases.conf ]; then
    /usr/bin/custom-path --sync >/dev/null 2>&1 || true
fi
# Ensure Xray config enables statsUserOnline in policy.levels.0 and trustedXForwardedFor for v26+ (preserve # markers intact)
XRAY_CONFIG_CHANGED=0
if [ -f /etc/xray/config.json ]; then
    py_rc=0
    python3 - <<'PY' /etc/xray/config.json 2>/dev/null || py_rc=$?
import re
import sys

path = sys.argv[1]
with open(path, 'r', errors='replace') as f:
    txt = f.read()

orig = txt

needle = '"statsUserDownlink": true,'
if needle in txt and '"statsUserOnline"' not in txt:
    txt = txt.replace(needle, '"statsUserOnline": true,\n        ' + needle, 1)

def find_matching_brace(s, open_idx):
    depth = 0
    in_str = False
    esc = False
    in_comment = False
    pos = open_idx
    n = len(s)
    while pos < n:
        ch = s[pos]
        if in_comment:
            if ch == '\n':
                in_comment = False
        elif in_str:
            if esc:
                esc = False
            elif ch == '\\':
                esc = True
            elif ch == '"':
                in_str = False
        else:
            if ch == '#':
                in_comment = True
            elif ch == '"':
                in_str = True
            elif ch == '{':
                depth += 1
            elif ch == '}':
                depth -= 1
                if depth == 0:
                    return pos
        pos += 1
    return -1

def ensure_level0_timeouts(cfg_txt):
    lvl_m = re.search(r'"levels"\s*:\s*\{\s*"0"\s*:\s*\{', cfg_txt)
    if not lvl_m:
        return cfg_txt
    open_idx = lvl_m.end() - 1
    close_idx = find_matching_brace(cfg_txt, open_idx)
    if close_idx == -1:
        return cfg_txt
    block = cfg_txt[open_idx:close_idx + 1]
    line_start = cfg_txt.rfind('\n', 0, lvl_m.start()) + 1
    base_indent = re.match(r'[ \t]*', cfg_txt[line_start:lvl_m.start()]).group(0)
    field_indent = base_indent + '  '
    defaults = [
        ('handshake', 15),
        ('connIdle', 90),
        ('uplinkOnly', 2),
        ('downlinkOnly', 2),
    ]
    missing = [(k, v) for k, v in defaults if not re.search(rf'"{k}"\s*:', block)]
    if not missing:
        return cfg_txt
    insert_pos = open_idx + 1
    ins = ''.join(f'\n{field_indent}"{k}": {v},' for k, v in missing)
    return cfg_txt[:insert_pos] + ins + cfg_txt[insert_pos:]

txt = ensure_level0_timeouts(txt)

def inject_trusted_xff(cfg_txt):
    out = []
    i = 0
    for m in re.finditer(r'"streamSettings"\s*:\s*\{', cfg_txt):
        if m.start() < i:
            continue
        open_idx = m.end() - 1
        close_idx = find_matching_brace(cfg_txt, open_idx)
        if close_idx == -1:
            continue
        out.append(cfg_txt[i:m.start()])
        block = cfg_txt[m.start():close_idx + 1]
        if '"trustedXForwardedFor"' not in block:
            sock_m = re.search(r'"sockopt"\s*:\s*\{', block)
            if sock_m:
                s_open = sock_m.end() - 1
                s_close = find_matching_brace(block, s_open)
                if s_close != -1:
                    s_inner = block[:s_close].rstrip()
                    line_start = block.rfind('\n', 0, sock_m.start()) + 1
                    s_indent = re.match(r'[ \t]*', block[line_start:sock_m.start()]).group(0)
                    has_fields = bool(block[s_open + 1:s_close].strip())
                    sep = ',\n' if has_fields else '\n'
                    block = (
                        s_inner
                        + sep
                        + s_indent
                        + '  "trustedXForwardedFor": ["X-Forwarded-For"]\n'
                        + s_indent
                        + block[s_close:]
                    )
            else:
                inner = cfg_txt[m.start():close_idx].rstrip()
                line_start = cfg_txt.rfind('\n', 0, m.start()) + 1
                indent = re.match(r'[ \t]*', cfg_txt[line_start:m.start()]).group(0)
                has_fields = bool(cfg_txt[open_idx + 1:close_idx].strip())
                sep = ',\n' if has_fields else '\n'
                block = (
                    inner
                    + sep
                    + indent
                    + '  "sockopt": {\n'
                    + indent
                    + '    "trustedXForwardedFor": ["X-Forwarded-For"]\n'
                    + indent
                    + '  }\n'
                    + indent
                    + '}'
                )
        out.append(block)
        i = close_idx + 1
    out.append(cfg_txt[i:])
    return ''.join(out)

txt = inject_trusted_xff(txt)

def ensure_handler_service(cfg_txt):
    api_m = re.search(r'"api"\s*:\s*\{', cfg_txt)
    if not api_m:
        return cfg_txt
    open_idx = api_m.end() - 1
    close_idx = find_matching_brace(cfg_txt, open_idx)
    if close_idx == -1:
        return cfg_txt
    block = cfg_txt[open_idx:close_idx + 1]
    if '"HandlerService"' in block:
        return cfg_txt
    svc_m = re.search(r'"services"\s*:\s*\[', block)
    if not svc_m:
        return cfg_txt
    ins_at = open_idx + svc_m.end()
    line_start = cfg_txt.rfind('\n', 0, open_idx + svc_m.start()) + 1
    indent = re.match(r'[ \t]*', cfg_txt[line_start:open_idx + svc_m.start()]).group(0)
    # Check if services array already has entries
    arr_end = cfg_txt.find(']', ins_at, close_idx)
    has_items = arr_end != -1 and bool(cfg_txt[ins_at:arr_end].strip())
    ins = f'\n{indent}  "HandlerService",' if has_items else f'\n{indent}  "HandlerService"\n{indent}'
    return cfg_txt[:ins_at] + ins + cfg_txt[ins_at:]

def find_matching_bracket(s, open_idx):
    depth = 0
    in_str = False
    esc = False
    in_comment = False
    pos = open_idx
    n = len(s)
    while pos < n:
        ch = s[pos]
        if in_comment:
            if ch == '\n':
                in_comment = False
        elif in_str:
            if esc:
                esc = False
            elif ch == '\\':
                esc = True
            elif ch == '"':
                in_str = False
        else:
            if ch == '#':
                in_comment = True
            elif ch == '"':
                in_str = True
            elif ch == '[':
                depth += 1
            elif ch == ']':
                depth -= 1
                if depth == 0:
                    return pos
        pos += 1
    return -1

def ensure_inbound_tags(cfg_txt):
    inb_m = re.search(r'"inbounds"\s*:\s*\[', cfg_txt)
    if not inb_m:
        return cfg_txt
    arr_open = inb_m.end() - 1
    arr_close = find_matching_bracket(cfg_txt, arr_open)
    if arr_close == -1:
        return cfg_txt

    PORT_TAG = {
        "10001": "vless-ws",
        "10002": "vmess-ws",
        "10003": "trojan-ws",
        "10004": "ss-ws",
        "10005": "vless-grpc",
        "10006": "vmess-grpc",
        "10007": "trojan-grpc",
        "10008": "ss-grpc",
    }

    out = [cfg_txt[:arr_open + 1]]
    pos = arr_open + 1
    in_comment = False
    in_str = False
    esc = False
    while pos < arr_close:
        ch = cfg_txt[pos]
        if in_comment:
            out.append(ch)
            if ch == '\n':
                in_comment = False
            pos += 1
            continue
        if in_str:
            out.append(ch)
            if esc:
                esc = False
            elif ch == '\\':
                esc = True
            elif ch == '"':
                in_str = False
            pos += 1
            continue
        if ch == '#':
            in_comment = True
            out.append(ch)
            pos += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            pos += 1
            continue
        if ch == '{':
            obj_close = find_matching_brace(cfg_txt, pos)
            if obj_close == -1 or obj_close > arr_close:
                out.append(cfg_txt[pos:arr_close])
                pos = arr_close
                break
            block = cfg_txt[pos:obj_close + 1]
            # Check if top-level "tag" already exists in this inbound object
            if not re.search(r'"tag"\s*:\s*"[^"]+"', block):
                port_m = re.search(r'"port"\s*:\s*(\d+)', block)
                proto_m = re.search(r'"protocol"\s*:\s*"([^"]+)"', block)
                net_m = re.search(r'"network"\s*:\s*"([^"]+)"', block)
                tag = None
                if port_m and port_m.group(1) in PORT_TAG:
                    tag = PORT_TAG[port_m.group(1)]
                elif proto_m and proto_m.group(1) in ("vless", "vmess", "trojan", "shadowsocks"):
                    p_short = "ss" if proto_m.group(1) == "shadowsocks" else proto_m.group(1)
                    n_short = net_m.group(1) if net_m else "in"
                    tag = f"{p_short}-{n_short}"
                if tag and proto_m:
                    insert_at = proto_m.end()
                    # Advance past trailing comma on protocol line if present
                    tail_m = re.match(r'[ \t]*,', block[insert_at:])
                    if tail_m:
                        insert_at += tail_m.end()
                        line_start = block.rfind('\n', 0, proto_m.start()) + 1
                        indent = re.match(r'[ \t]*', block[line_start:proto_m.start()]).group(0)
                        block = block[:insert_at] + f'\n{indent}"tag": "{tag}",' + block[insert_at:]
            out.append(block)
            pos = obj_close + 1
            continue
        out.append(ch)
        pos += 1
    out.append(cfg_txt[arr_close:])
    return ''.join(out)

txt = ensure_handler_service(txt)
txt = ensure_inbound_tags(txt)

if txt != orig:
    with open(path, 'w') as f:
        f.write(txt)
    sys.exit(10)
sys.exit(0)
PY
    if [ "$py_rc" -eq 10 ]; then
        XRAY_CONFIG_CHANGED=1
    fi
fi

# Upgrade default Xray-core binary to v26.11.9 if installed version is older than 26.11.9
TARGET_XRAY_VERSION="v26.11.9"
XRAY_BIN_PATH="/usr/local/bin/xray"
XRAY_UPGRADED=0
CURRENT_XRAY_VER=""
if [ -x "$XRAY_BIN_PATH" ]; then
    CURRENT_XRAY_VER=$("$XRAY_BIN_PATH" version 2>/dev/null | awk '/^Xray /{print $2; exit}')
fi
if python3 - "$CURRENT_XRAY_VER" "${TARGET_XRAY_VERSION#v}" <<'PY'
import sys
def parse_ver(s):
    parts = []
    for p in (s or "").lstrip("v").split("."):
        digits = "".join(c for c in p if c.isdigit())
        if digits:
            parts.append(int(digits))
    return tuple(parts)
cur = parse_ver(sys.argv[1])
tgt = parse_ver(sys.argv[2])
sys.exit(0 if (not cur or cur < tgt) else 1)
PY
then
    arch=$(uname -m)
    xraycore_link=""
    if [ "$arch" = "x86_64" ]; then
        xraycore_link="https://github.com/XTLS/Xray-core/releases/download/${TARGET_XRAY_VERSION}/Xray-linux-64.zip"
    elif [ "$arch" = "aarch64" ]; then
        xraycore_link="https://github.com/XTLS/Xray-core/releases/download/${TARGET_XRAY_VERSION}/Xray-linux-arm64-v8a.zip"
    fi
    if [ -n "$xraycore_link" ]; then
        echo -e "[ ${GREEN}INFO${NC} ] Upgrading Xray-core (${CURRENT_XRAY_VER:-missing} -> ${TARGET_XRAY_VERSION})..."
        xray_tmp_dir=$(mktemp -d)
        if download_with_retry "$xraycore_link" "${xray_tmp_dir}/xray.zip" 4 2 && unzip -tq "${xray_tmp_dir}/xray.zip" >/dev/null 2>&1; then
            unzip -oq "${xray_tmp_dir}/xray.zip" -d "$xray_tmp_dir" >/dev/null 2>&1 || true
            new_xray_bin="${xray_tmp_dir}/xray"
            if [ ! -f "$new_xray_bin" ]; then
                new_xray_bin=$(find "$xray_tmp_dir" -type f -name "xray" | head -n 1)
            fi
            if [ -n "$new_xray_bin" ] && [ -f "$new_xray_bin" ]; then
                chmod +x "$new_xray_bin"
                if [ ! -f /etc/xray/config.json ] || "$new_xray_bin" run -test -config /etc/xray/config.json >/dev/null 2>&1; then
                    mv -f "$new_xray_bin" "$XRAY_BIN_PATH"
                    chmod +x "$XRAY_BIN_PATH"
                    XRAY_UPGRADED=1
                    echo -e "[ ${GREEN}OK${NC} ] Xray-core upgraded to ${TARGET_XRAY_VERSION}."
                else
                    echo -e "[ ${RED}ERROR${NC} ] Xray ${TARGET_XRAY_VERSION} config validation failed; keeping existing binary."
                fi
            fi
        else
            echo -e "[ ${RED}ERROR${NC} ] Gagal mengunduh Xray ${TARGET_XRAY_VERSION}; mempertahankan versi lama."
        fi
        rm -rf "$xray_tmp_dir"
    fi
fi

if [ "$XRAY_CONFIG_CHANGED" -eq 1 ] || [ "$XRAY_UPGRADED" -eq 1 ]; then
    systemctl restart xray >/dev/null 2>&1 || true
fi
os_runtime_check nginx haproxy || exit 1
os_service_restart nginx && os_service_restart haproxy || exit 1
os_health_check nginx haproxy || exit 1
# --- END HOTFIX ---

# Hapus script menu backup lama yang sudah tidak digunakan
# rm -f /usr/bin/menu-bckp
# rm -f /usr/bin/bckpbot

# --- UPDATE API MODULES ONLY ---
# Hotfix: Seluruh API module create & renew kini dilengkapi dengan pembersih Carriage Return (\r)
# dan deteksi format input durasi otomatis (hari, string tanggal, UNIX timestamp detik/milidetik).
# Ini mencegah kerusakan perhitungan detik aritmetika bash yang menyebabkan expired tahun 3031-3037.
echo -e "[ ${GREEN}INFO${NC} ] Updating API Modules (with CRLF cleansing & Auto-Expiry Parser)..."
mkdir -p /usr/local/bin/api-modules
mkdir -p /etc/nevermore-api/node

update_api_module() {
    local script_name="$1"
    local verify_string="$2"
    local tmp_file="/tmp/${script_name}"
    local target_file="/usr/local/bin/api-modules/${script_name}"

    echo -e "[ ${GREEN}INFO${NC} ] Updating ${script_name}..."
    download_with_retry "${REPO}/api-modules/${script_name}?v=$(date +%s)" "$tmp_file" || true

    if [ -s "$tmp_file" ] && grep -q "$verify_string" "$tmp_file" && bash -n "$tmp_file"; then
        echo -e "[ ${GREEN}OK${NC} ] ${script_name} downloaded and verified."
        mv -f "$tmp_file" "$target_file"
        chmod +x "$target_file"
    else
        echo -e "[ ${RED}ERROR${NC} ] Failed to update ${script_name}!"
        rm -f "$tmp_file"
    fi
}

# Update API Bot Manager & Auth Gen Modules
update_api_module "api-bot-manager.sh" "Setup Telegram Bot"
update_api_module "api-auth-gen.sh" "Generate API Auth Key"
update_api_module "api-auto-auth.sh" "Auto Auth Setup"
update_api_module "api-status-notif.sh" "Notif Status Account"

# Update API Create Module
update_api_module "api-ssh-create.sh" "API Module"
update_api_module "api-slowdns-create.sh" "SlowDNS Create"
update_api_module "api-xray-create.sh" "grpc_link"

# Update API Trial Module
update_api_module "api-ssh-trial.sh" "API Module"
update_api_module "api-slowdns-trial.sh" "SlowDNS Trial"
update_api_module "api-xray-trial.sh" "grpc_link"

# Update API Status Modules
update_api_module "api-ssh-status.sh" "status_account"
update_api_module "api-slowdns-status.sh" "status_account"
update_api_module "api-xray-status.sh" "status_account"

# Update API Renew Module
update_api_module "api-ssh-renew.sh" "API Module"
update_api_module "api-slowdns-renew.sh" "SlowDNS Renew"
update_api_module "api-xray-renew.sh" "new_quota"

# Update API Delete Module
update_api_module "api-ssh-delete.sh" "API Module"
update_api_module "api-slowdns-delete.sh" "SlowDNS Delete"
update_api_module "api-xray-delete.sh" "API Module"

echo -e "[ ${GREEN}INFO${NC} ] Updating API Server Backend..."
download_with_retry "${REPO}/api/server.js?v=$(date +%s)" "/etc/nevermore-api/node/server.js" || exit 1

echo -e "[ ${GREEN}INFO${NC} ] Fixing Dependencies & Restarting API Service..."
cd /etc/nevermore-api/node || exit 1

# Perbaiki package.json kosong yang menyebabkan error 'Unexpected end of JSON input'
if [ ! -s "package.json" ]; then
    echo '{"name": "geovpn-api","version": "1.0.0","description": "VPN API","main": "server.js","dependencies": {"cors": "^2.8.5","express": "^4.18.2"}}' > package.json
fi

npm install || exit 1

# Unmask in case it was masked by failed installations
systemctl unmask api-backend >/dev/null 2>&1

# Ensure service file exists before restarting
if [ ! -f "/etc/systemd/system/api-backend.service" ]; then
    download_with_retry "${REPO}/api/api-backend.service" "/etc/systemd/system/api-backend.service" || true
    systemctl daemon-reload >/dev/null 2>&1
    systemctl enable api-backend >/dev/null 2>&1
fi

if systemctl is-active --quiet geovpn-api.service; then
    os_service_restart geovpn-api || exit 1
else
    os_service_restart api-backend || exit 1
fi
fail2ban-client status sshd >/dev/null || exit 1
OS_COMMITTED=1
echo -e "[ ${GREEN}OK${NC} ] API Service restarted."
echo -e "[ ${GREEN}INFO${NC} ] API Modules Update Completed."

# 3. Terapkan Fix 'Clear Ghosting' (Scrollback Buffer Wipe)
# Mengganti 'clear' biasa dengan 'clear && printf "\033[3J"' pada script yang didownload
echo -e "[ ${GREEN}INFO${NC} ] Menerapkan fix terminal ghosting..."

files_to_fix=(
    "/usr/bin/menu-vless"
    "/usr/bin/menu-trojan"
    "/usr/bin/menu-ssh"
    "/usr/bin/menu-vmess"
    "/usr/bin/menu-ss"
    "/usr/bin/cek-trafik"
    "/usr/bin/cek-expired"
    "/usr/bin/menu"
    "/usr/bin/backup"
    "/usr/bin/restore"
    "/usr/bin/running"
    "/usr/bin/restart"
)

for file in "${files_to_fix[@]}"; do
    if [ -f "$file" ]; then
        sed -i "s/\bclear\b/clear \&\& printf '\\\033[3J'/g" "$file"
    fi
done

echo -e "[ ${GREEN}INFO${NC} ] Update Selesai!"
echo -e "[ ${GREEN}INFO${NC} ] Menu Footer Layout telah di-update."
echo -e "[ ${GREEN}INFO${NC} ] Script Auto-Kill SSH/Dropbear telah diperbarui."

# Hourly licence refresh from License Manager. Written here as well so an
# existing VPS gets the schedule from update.sh even when its licence file is
# missing. The content is only rewritten when it differs, so cron keeps the
# same file mtime across repeated updates.
mkdir -p /etc/cron.d
LICENCE_SYNC_CRON='SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
17 * * * * root /usr/local/bin/cek-lisensi --sync'
if [ "$(cat /etc/cron.d/licence-sync 2>/dev/null)" != "$LICENCE_SYNC_CRON" ]; then
    printf '%s\n' "$LICENCE_SYNC_CRON" > /etc/cron.d/licence-sync
    chmod 644 /etc/cron.d/licence-sync
fi

# The restarts above bring back services a locked VPS had stopped. Re-assert the
# licence state from /etc/xray/license_exp so the lock survives an update.
# --sync refreshes the row from License Manager first, so an update also picks
# up a renewal whose webhook never arrived.
# A VPS with no licence file at all is left untouched here; the daily cron check
# owns that state and a freshly installed node must not be locked by update.sh.
if [ -f /etc/xray/license_exp ] && [ -x /usr/local/bin/cek-lisensi ]; then
    /usr/local/bin/cek-lisensi --sync >/dev/null 2>&1 || true
fi

echo -e "[ ${GREEN}INFO${NC} ] Timezone server sekarang: $(date)"

# Hapus file installer update.sh yang didownload manual tanpa menyentuh /usr/bin/update
cleanup_downloaded_update_script() {
    local self_path="${1:-$UPDATE_SCRIPT_PATH}"
    local root_update_path="${2:-/root/update.sh}"
    if [ -n "$self_path" ] && [ -f "$self_path" ] && [ "$(basename "$self_path")" = "update.sh" ]; then
        if [ "$self_path" != "/usr/bin/update" ] && [ ! -d "$(dirname "$self_path")/.git" ]; then
            rm -f "$self_path"
        fi
    fi
    if [ -n "$root_update_path" ] && [ -f "$root_update_path" ] && [ ! -d "$(dirname "$root_update_path")/.git" ]; then
        rm -f "$root_update_path"
    fi
}

cleanup_downloaded_update_script
