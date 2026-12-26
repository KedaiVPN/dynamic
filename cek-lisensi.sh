#!/bin/bash

# Customer-facing VPN services that the licence lock may stop. The licence
# webhook must keep reaching this VPS, so haproxy (443 TLS), nginx (loopback
# 1010/1011) and api-backend are never stopped or disabled here.
LOCKED_SERVICES="xray stunnel4 dropbear ws-stunnel ws-dropbear slowdns udp-custom badvpn-udpgw@7100 badvpn-udpgw@7200 badvpn-udpgw@7300"
if [[ -r /usr/local/lib/dynamic/osCompat.sh ]]; then
    source /usr/local/lib/dynamic/osCompat.sh || exit 1
    stunnel_unit=$(os_unit stunnel4)
    LOCKED_SERVICES=${LOCKED_SERVICES/stunnel4/${stunnel_unit%.service}}
fi
# Snapshot of the services that were running when the lock landed. Unlock
# restores exactly that set, so a service the admin had left off stays off.
LOCK_STATE="/etc/xray/license_lock_state"
# Label of this script in License Manager; /api/check/<label> must match the row.
LICENSE_API_URL="https://license.kedaissh.com"
# Script Dynamic is registered under "tunneling" only (setup.sh verifies with the
# same label). Do not ask any other label here.
LICENSE_LABEL="tunneling"

# Ask the licence endpoint. Prints "valid"/"invalid" plus the payload lines;
# returns 2 on transport/parse failure so the caller can tell "no answer" from
# "not found".
function query_license_api() {
    local ip=$1 label=$2 response
    response=$(curl -fsS --max-time 15 --retry 2 \
        "${LICENSE_API_URL}/api/check/${label}?ip=${ip}" 2>/dev/null) || return 2
    [ -n "$response" ] || return 2
    python3 - "$response" <<'PY' 2>/dev/null || return 2
import json, sys
try:
    data = json.loads(sys.argv[1])
except Exception:
    sys.exit(1)
if data.get("valid") is True:
    print("valid")
    print(data.get("client_name") or "")
    print(data.get("expired_date") or "")
elif data.get("valid") is False:
    print("invalid")
else:
    sys.exit(1)
PY
}

# Pull the licence row from License Manager and mirror it into the local files.
# Any transport or parse failure leaves the local files untouched: a License
# Manager outage must never lock a paying node by mistake.
function sync_license() {
    local ip parsed verdict client expired

    ip=$(curl -fsS --max-time 10 https://ipv4.icanhazip.com 2>/dev/null || \
         curl -fsS --max-time 10 https://api.ipify.org 2>/dev/null || true)
    ip=$(printf '%s' "$ip" | tr -d ' \r\n')
    [ -n "$ip" ] || return 1

    # No answer from the API: keep whatever licence the node already has.
    parsed=$(query_license_api "$ip" "$LICENSE_LABEL") || return 1

    verdict=$(printf '%s\n' "$parsed" | sed -n '1p')
    if [ "$verdict" == "valid" ]; then
        client=$(printf '%s\n' "$parsed" | sed -n '2p')
        expired=$(printf '%s\n' "$parsed" | sed -n '3p')
        [ -n "$client" ] && [ -n "$expired" ] || return 1
        date -d "$expired" >/dev/null 2>&1 || return 1
        mkdir -p /etc/xray
        echo "$client" > /etc/xray/license_client
        echo "$expired" > /etc/xray/license_exp
        return 0
    fi

    # Answered and the row is not valid for this label: removed or banned.
    if [ "$verdict" == "invalid" ]; then
        mkdir -p /etc/xray
        echo "Banned" > /etc/xray/license_client
        echo "2000-01-01" > /etc/xray/license_exp
        return 0
    fi
    return 1
}

# Hourly pull from License Manager. /etc/cron.d keeps it separate from the
# /etc/crontab rewrites that the lock state does. Only written when the content
# differs: the hourly run must not cause a cron reload every time.
function ensure_sync_cron() {
    mkdir -p /etc/cron.d || return 0
    local desired="/etc/cron.d/licence-sync"
    local body='SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
17 * * * * root /usr/local/bin/cek-lisensi --sync'
    if [ -f "$desired" ] && [ "$(cat "$desired" 2>/dev/null)" == "$body" ]; then
        return 0
    fi
    printf '%s\n' "$body" > "$desired"
    chmod 644 "$desired" 2>/dev/null || true
}

function disable_services() {
    local reason=$1
    local SERVER_IP=$(curl -s https://ipinfo.io/ip/)
    echo -e "────────────────────────────────────────────"
    echo -e " ⚠️       AKSES DI TOLAK         ⚠️"
    echo -e "────────────────────────────────────────────"
    echo -e "❌  SCRIPT LOCKED "
    echo -e "🔒 Your VPS  Has been Banned"
    echo -e "⚠️ Lisensi kedaluwarsa"
    echo -e "🌐 IP server anda: $SERVER_IP"
    echo -e "💡 Beli izin resmi hanya dari Admin!"
    echo -e "📞 Contact Admin:"
    echo -e "🌍 Telegram: https://t.me/Kedai_vpn"
    echo -e "📱 WhatsApp: https://wa.me/6287777694482"
    echo -e "────────────────────────────────────────────"
    
    if [ "$2" == "--check-only" ]; then
        exit 1
    fi

    # Send message to all terminals
    wall "⚠️ VPS BANNED / $reason. SCRIPT LOCKED ⚠️"

    # Snapshot once. The 3-minute cron must not overwrite it with the already
    # stopped services, or the set to restore on unlock is lost.
    if [ ! -f "$LOCK_STATE" ]; then
        local snapshot=""
        for svc in $LOCKED_SERVICES; do
            if systemctl is-active --quiet "$svc"; then
                snapshot="$snapshot$svc"$'\n'
            fi
        done
        mkdir -p "$(dirname "$LOCK_STATE")"
        printf '%s' "$snapshot" > "$LOCK_STATE"
    fi

    # Stop what is running. A service the admin already turned off is left off
    # and stays out of the snapshot, so unlock leaves it off too.
    for svc in $LOCKED_SERVICES; do
        if systemctl is-active --quiet "$svc"; then
            systemctl stop "$svc" 2>/dev/null
            systemctl disable "$svc" 2>/dev/null
        fi
    done

    # Update crontab to check every 3 minutes when expired/invalid
    sed -i "/cek-lisensi/d" /etc/crontab
    echo "*/3 * * * * root /usr/local/bin/cek-lisensi" >> /etc/crontab
    systemctl restart cron
    exit 1
}

function enable_services() {
    if [ "$1" == "--check-only" ]; then
        return 0
    fi

    # A lock is in force while a snapshot exists, or while the 3-minute cron
    # entry written by disable_services is still there (that entry is how an
    # older script without a snapshot marks a locked node). Without either, the
    # node is simply not locked: an admin who stopped xray by hand must not see
    # every service start again on the next daily check.
    local restore=""
    if [ -f "$LOCK_STATE" ]; then
        restore=$(cat "$LOCK_STATE")
    elif grep -q '^\*/3 .*cek-lisensi' /etc/crontab 2>/dev/null; then
        restore=$(printf '%s\n' $LOCKED_SERVICES)
    else
        return 0
    fi

    echo -e "✅ Lisensi Aktif. Menghidupkan ulang layanan VPS..."
    wall "✅ VPS UNBANNED / Lisensi Aktif. SCRIPT UNLOCKED ✅"

    while IFS= read -r svc; do
        [ -n "$svc" ] || continue
        systemctl enable "$svc" 2>/dev/null
        systemctl start "$svc" 2>/dev/null
    done <<< "$restore"

    rm -f "$LOCK_STATE"
}

# --sync pulls the current row from License Manager before the local check.
# Transport failures leave the local files as they are, so an outage never
# locks a node. The hourly cron calls this mode.
if [ "$1" == "--sync" ]; then
    sync_license
fi

if [ "$1" != "--check-only" ]; then
    ensure_sync_cron
fi

# Pengecekan hanya menggunakan file lokal (Hybrid Webhook Mode)
if [ ! -f /etc/xray/license_exp ]; then
    # Jika tidak ada file lisensi sama sekali, anggap belum terdaftar
    disable_services "Lisensi Tidak Ditemukan" "$1"
fi

local_exp=$(cat /etc/xray/license_exp)
# Validasi format tanggal untuk mencegah error date
if ! date -d "$local_exp" >/dev/null 2>&1; then
    disable_services "Format Lisensi Invalid" "$1"
fi

expiry_timestamp=$(date -d "$local_exp" +%s)
current_timestamp=$(date +%s)

if [ "$expiry_timestamp" -le "$current_timestamp" ]; then
    disable_services "Masa Aktif Sudah Habis" "$1"
fi

# Jika masih aktif, pastikan service berjalan
enable_services "$1"

if [ "$1" == "--check-only" ]; then
    exit 0
fi

# Pastikan cron berjalan 1 kali per hari saja untuk hemat resource,
# karena webhook akan memicu script ini secara instan saat ada perubahan.
# Hourly --sync hits this path too, so only rewrite when the entry changed.
if ! grep -qxF "10 0 * * * root /usr/local/bin/cek-lisensi" /etc/crontab 2>/dev/null || \
   [ "$(grep -c 'cek-lisensi' /etc/crontab 2>/dev/null)" -ne 1 ]; then
    sed -i '/cek-lisensi/d' /etc/crontab
    echo "10 0 * * * root /usr/local/bin/cek-lisensi" >> /etc/crontab
    systemctl restart cron
fi

exit 0
