#!/bin/bash
# Interactive script: Notif Status Account Webhook

BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
NC='\033[0m'

CONF_DIR="/etc/nevermore-api"
CONF_FILE="${STATUS_NOTIF_CONF:-${CONF_DIR}/status-notif.conf}"
AUTH_FILE="${STATUS_NOTIF_AUTH_FILE:-${CONF_DIR}/auth.key}"
DOMAIN_FILE="${STATUS_NOTIF_DOMAIN_FILE:-/etc/xray/domain}"
NOTIF_LIB="${STATUS_NOTIF_LIB:-/usr/lib/status-notif.sh}"

if [[ -f "$NOTIF_LIB" ]]; then
    # shellcheck disable=SC1090
    . "$NOTIF_LIB"
fi

read_conf_val() {
    local key="$1"
    [[ -r "$CONF_FILE" ]] || return 0
    awk -v k="$key" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        {
            idx = index($0, "=")
            if (idx == 0) next
            lhs = substr($0, 1, idx - 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", lhs)
            if (lhs == k) {
                val = substr($0, idx + 1)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
                gsub(/\r$/, "", val)
                if ((val ~ /^".*"$/) || (val ~ /^\x27.*\x27$/)) {
                    val = substr(val, 2, length(val) - 2)
                }
                print val
                exit
            }
        }
    ' "$CONF_FILE" 2>/dev/null
}

write_conf() {
    local enabled="$1"
    local url="$2"
    mkdir -p "$(dirname "$CONF_FILE")"
    cat > "$CONF_FILE" <<EOF
NOTIF_ENABLED=$enabled
WEBHOOK_URL=$url
EOF
    chmod 600 "$CONF_FILE" 2>/dev/null || true
}

while true; do
    clear && printf '\033[3J'
    cur_enabled=$(read_conf_val "NOTIF_ENABLED")
    cur_url=$(read_conf_val "WEBHOOK_URL")
    cur_domain=""
    cur_auth_status="${BIRed}[BELUM ADA]${NC}"

    if [[ -r "$DOMAIN_FILE" ]]; then
        cur_domain=$(tr -d ' \t\r\n' < "$DOMAIN_FILE" 2>/dev/null || true)
    fi
    [[ -z "$cur_domain" ]] && cur_domain="-"

    if [[ -s "$AUTH_FILE" ]]; then
        cur_auth_status="${BIGreen}[TERPASANG]${NC}"
    fi

    if [[ "$cur_enabled" == "1" && -n "$cur_url" ]]; then
        sts_label="${BIGreen}[ENABLED]${NC}"
    else
        sts_label="${BIRed}[DISABLED]${NC}"
    fi

    display_url="$cur_url"
    [[ -z "$display_url" ]] && display_url="-"

    echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BIRed} ║            ${BIWhite}${UWhite}> NOTIF STATUS ACCOUNT WEBHOOK <${NC}            ${BIRed}║${NC}"
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
    echo -e "  ${BIYellow}Status       : ${sts_label}"
    echo -e "  ${BIYellow}Domain VPS   : ${BIWhite}${cur_domain}${NC}"
    echo -e "  ${BIYellow}Auth Key     : ${cur_auth_status}"
    echo -e "  ${BIYellow}Webhook URL  : ${BICyan}${display_url}${NC}"
    echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Set / Ubah Webhook URL                         ${BIRed}║${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Enable / Disable Notifikasi                    ${BIRed}║${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Test Kirim Webhook                             ${BIRed}║${NC}"
    echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Kembali ke Menu Features                       ${BIRed}║${NC}"
    echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
    read -rp " Select menu [01-03 or x]: " opt

    case "$opt" in
        1|01)
            echo ""
            echo -e " ${BIYellow}Contoh URL: ${BICyan}https://domain-web-kamu.com/api/webhooks/account-status${NC}"
            read -rp " Masukkan Webhook URL : " input_url
            input_url=$(echo "$input_url" | tr -d ' \t\r\n')
            if [[ -z "$input_url" ]]; then
                echo -e " ${BIRed}Webhook URL tidak boleh kosong.${NC}"
                read -n 1 -s -r -p " Press any key to continue..."
                continue
            fi
            if ! [[ "$input_url" =~ ^https?://[^[:space:]]+$ ]]; then
                echo -e " ${BIRed}Format URL tidak valid. Wajib diawali http:// atau https://${NC}"
                read -n 1 -s -r -p " Press any key to continue..."
                continue
            fi
            write_conf "1" "$input_url"
            echo ""
            echo -e " ${BIGreen}Webhook URL berhasil disimpan & diaktifkan!${NC}"
            echo -e " ${BIYellow}Config: ${BIWhite}${CONF_FILE}${NC}"
            if [[ ! -s "$AUTH_FILE" ]]; then
                echo -e " ${BIRed}Catatan: Auth key belum ada di ${AUTH_FILE}. Jalankan menu [11] GENERATE API KEY terlebih dahulu.${NC}"
            fi
            read -n 1 -s -r -p " Press any key to continue..."
            ;;
        2|02)
            echo ""
            if [[ "$cur_enabled" == "1" ]]; then
                write_conf "0" "$cur_url"
                echo -e " ${BIYellow}Notifikasi status akun berhasil di-NONAKTIFKAN.${NC}"
            else
                if [[ -z "$cur_url" ]]; then
                    echo -e " ${BIRed}Webhook URL belum diatur. Pilih menu [01] terlebih dahulu.${NC}"
                else
                    write_conf "1" "$cur_url"
                    echo -e " ${BIGreen}Notifikasi status akun berhasil di-AKTIFKAN.${NC}"
                fi
            fi
            read -n 1 -s -r -p " Press any key to continue..."
            ;;
        3|03)
            echo ""
            if [[ -z "$cur_url" ]]; then
                echo -e " ${BIRed}Webhook URL belum diatur. Pilih menu [01] terlebih dahulu.${NC}"
                read -n 1 -s -r -p " Press any key to continue..."
                continue
            fi
            if [[ ! -s "$AUTH_FILE" ]]; then
                echo -e " ${BIRed}Auth key tidak ditemukan di ${AUTH_FILE}. Jalankan [11] GENERATE API KEY.${NC}"
                read -n 1 -s -r -p " Press any key to continue..."
                continue
            fi
            if ! declare -F send_account_status_notif >/dev/null 2>&1; then
                echo -e " ${BIRed}Helper ${NOTIF_LIB} belum terpasang.${NC}"
                read -n 1 -s -r -p " Press any key to continue..."
                continue
            fi
            if [[ "$cur_enabled" != "1" ]]; then
                echo -e " ${BIYellow}Notifikasi sedang DISABLED; aktifkan terlebih dahulu sebelum test.${NC}"
                read -n 1 -s -r -p " Press any key to continue..."
                continue
            fi
            echo -e " ${BICyan}Mengirim test webhook ke ${cur_url}...${NC}"
            test_out=$(STATUS_NOTIF_SYNC=1 STATUS_NOTIF_VERBOSE=1 STATUS_NOTIF_CONF="$CONF_FILE" send_account_status_notif "ssh" "webhook-test" "test" "manual_test" '{"source":"vps_menu"}' 2>&1)
            rc=$?
            echo -e " ${BIWhite}${test_out}${NC}"
            if [[ $rc -eq 0 ]]; then
                echo -e " ${BIGreen}Test webhook berhasil diterima server website!${NC}"
            else
                echo -e " ${BIRed}Test webhook gagal. Periksa URL, auth key server di DB website, dan status Redis DB 3.${NC}"
            fi
            read -n 1 -s -r -p " Press any key to continue..."
            ;;
        x|X)
            exit 0
            ;;
        *)
            echo -e " ${BIRed}Pilihan tidak valid.${NC}"
            sleep 1
            ;;
    esac
done
