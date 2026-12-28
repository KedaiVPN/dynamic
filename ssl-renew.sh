#!/bin/bash
set -u

DOMAIN=$(cut -d'=' -f2 /var/lib/scrz-prem/ipvps.conf 2>/dev/null | head -n1)
if [ -z "$DOMAIN" ] && [ -s /etc/xray/domain ]; then
    DOMAIN=$(head -n1 /etc/xray/domain)
fi

LOG=/root/renew_ssl.log
exec >>"$LOG" 2>&1

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Auto renew SSL check..."

if [ -z "$DOMAIN" ]; then
    echo "Domain tidak ditemukan; auto renew dibatalkan."
    exit 1
fi

ACME=/root/.acme.sh/acme.sh
ACME_CONF="/root/.acme.sh/${DOMAIN}_ecc/${DOMAIN}.conf"
CERT=/etc/xray/xray.crt
KEY=/etc/xray/xray.key
PEM=/etc/xray/xray.pem

if [ ! -x "$ACME" ]; then
    echo "acme.sh tidak ditemukan di $ACME."
    exit 1
fi

needs_renew=0
if [ ! -s "$CERT" ] || [ ! -s "$KEY" ]; then
    needs_renew=1
elif ! openssl x509 -in "$CERT" -noout -checkend 2592000 >/dev/null 2>&1; then
    needs_renew=1
elif [ -f "$ACME_CONF" ] && ! grep -Eq "^Le_Keylength=['\"]?ec-384['\"]?$" "$ACME_CONF"; then
    needs_renew=1
fi

if [ "$needs_renew" -eq 0 ]; then
    echo "Sertifikat masih berlaku lebih dari 30 hari; tidak perlu renew."
    exit 0
fi

restore_services() {
    if [ -s "$CERT" ] && [ -s "$KEY" ]; then
        cat "$CERT" "$KEY" > "$PEM"
        chmod 644 "$PEM"
    fi
    systemctl start nginx >/dev/null 2>&1 || true
    systemctl start xray >/dev/null 2>&1 || true
    systemctl restart haproxy >/dev/null 2>&1 || true
    if [ -x /usr/bin/slowdns ] && systemctl is-active --quiet slowdns.service 2>/dev/null; then
        /usr/bin/slowdns sync >/dev/null 2>&1 || true
    fi
}
trap restore_services EXIT

echo "Sertifikat perlu diperbarui; menghentikan layanan yang memakai port 80/443..."
systemctl stop nginx >/dev/null 2>&1 || true
systemctl stop xray >/dev/null 2>&1 || true

Cek=$(lsof -i:80 2>/dev/null | cut -d' ' -f1 | awk 'NR==2 {print $1}')
if [ -n "$Cek" ]; then
    echo "Port 80 digunakan oleh $Cek; menghentikan..."
    systemctl stop "$Cek" >/dev/null 2>&1 || true
fi
for pid in $(lsof -t -i:80 2>/dev/null); do
    kill "$pid" >/dev/null 2>&1 || true
done

"$ACME" --upgrade || true
"$ACME" --upgrade --auto-upgrade || true
"$ACME" --set-default-ca --server letsencrypt || true

issue_args=(--issue -d "$DOMAIN" --standalone -k ec-384)
if [ -f "$ACME_CONF" ] && ! grep -Eq "^Le_Keylength=['\"]?ec-384['\"]?$" "$ACME_CONF"; then
    issue_args+=(--force)
fi
"$ACME" "${issue_args[@]}"
issue_status=$?
if [ "$issue_status" -ne 0 ] && [ "$issue_status" -ne 2 ]; then
    echo "Gagal menerbitkan sertifikat untuk ${DOMAIN} (acme.sh exit ${issue_status})."
    exit "$issue_status"
fi

if ! "$ACME" --installcert -d "$DOMAIN" --fullchainpath "$CERT" --keypath "$KEY" --ecc; then
    echo "Gagal memasang sertifikat ke /etc/xray."
    exit 1
fi
if [ ! -s "$CERT" ] || [ ! -s "$KEY" ]; then
    echo "Sertifikat tidak terbentuk; HAProxy tidak bisa start."
    exit 1
fi

cat "$CERT" "$KEY" > "$PEM"
chmod 644 "$PEM"
echo "$DOMAIN" > /etc/xray/domain
echo "Renew SSL selesai."
