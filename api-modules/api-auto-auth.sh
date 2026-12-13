#!/bin/bash
# Auto Auth Setup
# Non-interactive provisioning for License Manager installs:
#   - writes /etc/nevermore-api/bot.conf (Bot Token + Telegram chat id)
#   - keeps or generates /etc/nevermore-api/auth.key
#   - enables the 12-hour auto backup cron (backup.sh reads bot.conf)
#   - reports the key back to License Manager and sends it to Telegram
#
# Env: BOT_TOKEN, TELE_ID, KEY_TOKEN, APP_BASE_URL, JOB_ID, BACKUP_INTERVAL_HOURS
# Manual run example:
#   BOT_TOKEN=123:abc TELE_ID=123456789 bash api-auto-auth.sh

BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
NC='\033[0m'

BOT_CONF="/etc/nevermore-api/bot.conf"
AUTH_KEY_FILE="/etc/nevermore-api/auth.key"
AUTH_REQUIRED_FILE="/etc/nevermore-api/auth-required"
BACKUP_CRON="/etc/cron.d/autobackup"
BACKUP_INTERVAL_HOURS="${BACKUP_INTERVAL_HOURS:-12}"

log() { echo -e " $1"; }

valid_token() { [[ "$1" =~ ^[0-9]{5,}:[A-Za-z0-9_-]{20,}$ ]]; }
valid_chat() { [[ "$1" =~ ^-?[0-9]{5,20}$ ]]; }

if [[ -z "$BOT_TOKEN" || -z "$TELE_ID" ]]; then
    log "${BIRed}[ ERROR ] BOT_TOKEN dan TELE_ID wajib diisi.${NC}"
    exit 1
fi

if ! valid_token "$BOT_TOKEN"; then
    log "${BIRed}[ ERROR ] Format BOT_TOKEN tidak valid.${NC}"
    exit 1
fi

if ! valid_chat "$TELE_ID"; then
    log "${BIRed}[ ERROR ] Format TELE_ID tidak valid.${NC}"
    exit 1
fi

umask 077
mkdir -p /etc/nevermore-api

cat > "$BOT_CONF" <<EOF
BOT_TOKEN=$BOT_TOKEN
CHAT_ID=$TELE_ID
EOF
chmod 600 "$BOT_CONF"
log "${BIGreen}[ OK ] bot.conf disimpan.${NC}"

# Reuse the existing key on reinstall so active API clients stay valid.
if [[ -s "$AUTH_KEY_FILE" ]]; then
    key=$(tr -d ' \n\r' < "$AUTH_KEY_FILE")
else
    key=$(openssl rand -hex 32)
    printf '%s\n' "$key" > "$AUTH_KEY_FILE"
fi
chmod 600 "$AUTH_KEY_FILE"
touch "$AUTH_REQUIRED_FILE"
chmod 600 "$AUTH_REQUIRED_FILE"
log "${BIGreen}[ OK ] auth.key siap.${NC}"

if [[ -x /usr/bin/backup ]]; then
    cat > "$BACKUP_CRON" <<EOF
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
0 */$BACKUP_INTERVAL_HOURS * * * root /usr/bin/backup > /dev/null 2>&1
EOF
    chmod 644 "$BACKUP_CRON"
    service cron restart > /dev/null 2>&1 || true
    log "${BIGreen}[ OK ] Auto backup setiap ${BACKUP_INTERVAL_HOURS} jam aktif.${NC}"
else
    log "${BIYellow}[ WARN ] /usr/bin/backup tidak ditemukan, auto backup dilewati.${NC}"
fi

domain=$(cat /etc/xray/domain 2>/dev/null || hostname)

if [[ -n "$KEY_TOKEN" && -n "$APP_BASE_URL" && "$JOB_ID" =~ ^[0-9]+$ ]]; then
    body=$(printf '{"job_id":%s,"auth_key":"%s"}' "$JOB_ID" "$key")
    # Retry dengan backoff: callback bisa gagal sesaat (DNS, TLS, restart web).
    attempt=0
    max_attempts=4
    code=000
    while (( attempt < max_attempts )); do
        attempt=$((attempt + 1))
        code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 \
            --retry 0 \
            -X POST "${APP_BASE_URL%/}/api/daemon/install-key" \
            -H "Authorization: Bearer $KEY_TOKEN" \
            -H 'Content-Type: application/json' \
            --data "$body" 2>/dev/null) || code=000
        # 2xx = sukses; 4xx = permanen (token salah/kedaluwarsa), tidak diulang.
        if [[ "$code" =~ ^2[0-9][0-9]$ ]] || [[ "$code" =~ ^4[0-9][0-9]$ ]]; then
            break
        fi
        if (( attempt < max_attempts )); then
            log "${BIYellow}[ WARN ] Callback auth key gagal (HTTP $code), coba lagi ($attempt/$max_attempts)...${NC}"
            sleep $(( attempt * 3 ))
        fi
    done
    if [[ "$code" =~ ^2[0-9][0-9]$ ]]; then
        log "${BIGreen}[ OK ] Auth key tersimpan di License Manager.${NC}"
    else
        log "${BIRed}[ ERROR ] Gagal menyimpan auth key ke License Manager (HTTP $code).${NC}"
    fi
else
    log "${BIYellow}[ WARN ] KEY_TOKEN/APP_BASE_URL/JOB_ID kosong, auth key tidak dilaporkan.${NC}"
fi

msg="<b>API Auth Key VPS</b>%0A%0A<b>Domain:</b> <code>$domain</code>%0A<b>Key:</b> <code>$key</code>%0A%0AKey ini dipakai untuk autentikasi API dan webhook lisensi."
res=$(curl -s --max-time 20 -X POST "https://api.telegram.org/bot$BOT_TOKEN/sendMessage" \
    -d chat_id="$TELE_ID" -d text="$msg" -d parse_mode="HTML")

if [[ "$res" == *"\"ok\":true"* ]]; then
    log "${BIGreen}[ OK ] Auth key dikirim ke Telegram.${NC}"
else
    log "${BIRed}[ ERROR ] Gagal mengirim auth key ke Telegram.${NC}"
fi

exit 0
