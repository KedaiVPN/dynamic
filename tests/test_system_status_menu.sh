#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# 1. menu4.sh displays [08] SYSTEM STATUS (not RUNNING STATUS) and still runs `running`
if grep -Fq -- 'RUNNING STATUS' "$ROOT/menu4.sh"; then
    echo 'FAIL: menu4.sh still contains old RUNNING STATUS label' >&2
    exit 1
fi
grep -Fq -- '08${BIRed}]${BIWhite} SYSTEM STATUS                ${BIRed}║${NC}' "$ROOT/menu4.sh" || {
    echo 'FAIL: menu4.sh missing aligned [08] SYSTEM STATUS entry' >&2
    exit 1
}
grep -Fq -- '8) clear && printf '\''\033[3J'\'' ; running ;;' "$ROOT/menu4.sh" || {
    echo 'FAIL: menu4.sh [08] no longer invokes running' >&2
    exit 1
}

# 2. update.sh refreshes both menu4.sh and running.sh
grep -Fq -- 'update_local_script "menu4.sh" "/usr/bin/menu"' "$ROOT/update.sh" || {
    echo 'FAIL: update.sh does not refresh /usr/bin/menu' >&2
    exit 1
}
grep -Fq -- 'update_local_script "running.sh" "/usr/bin/running"' "$ROOT/update.sh" || {
    echo 'FAIL: update.sh does not refresh /usr/bin/running' >&2
    exit 1
}

# 3. running.sh contains header + all new service rows
for label in \
    '> SYSTEM STATUS <' \
    'HAProxy                 : $status_haproxy' \
    'Nginx                   : $status_nginx' \
    'UDP Custom              : $status_udp_custom' \
    'BadVPN UDPGW 7100-7300  : $status_badvpn' \
    'SlowDNS                 : $status_slowdns' \
    'API Backend             : $status_api_backend' \
    'VPS Monitor             : $status_vps_monitor'; do
    grep -Fq -- "$label" "$ROOT/running.sh" || {
        printf 'FAIL: running.sh missing expected output line: %s\n' "$label" >&2
        exit 1
    }
done

# 4. Functional test of new service checks with mocked systemctl
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/check_services.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
BIGreen='[GREEN]'
BIYellow='[YELLOW]'
BIRed='[RED]'
NC='[NC]'

systemctl() {
    local action="$1"
    local unit="$2"
    if [[ "$action" == "is-enabled" ]]; then
        if [[ "$unit" == "slowdns.service" && -n "${MOCK_SLOWDNS_ENABLED:-}" ]]; then
            printf '%s\n' "$MOCK_SLOWDNS_ENABLED"
            [[ "$MOCK_SLOWDNS_ENABLED" == "enabled" ]]
            return
        fi
        return 1
    fi
    if [[ "$action" != "show" ]]; then
        echo "unexpected systemctl action: $*" >&2
        return 1
    fi
    case "$unit" in
        haproxy.service) printf 'ActiveState=%s\n' "${MOCK_HAPROXY:-inactive}" ;;
        nginx.service) printf 'ActiveState=%s\n' "${MOCK_NGINX:-inactive}" ;;
        udp-custom.service) printf 'ActiveState=%s\n' "${MOCK_UDP:-inactive}" ;;
        api-backend.service) printf 'ActiveState=%s\n' "${MOCK_API:-inactive}" ;;
        geovpn-api.service) printf 'ActiveState=%s\n' "${MOCK_GEOVPN_API:-inactive}" ;;
        vps-monitor.service) printf 'ActiveState=%s\n' "${MOCK_MONITOR:-inactive}" ;;
        slowdns.service) printf 'ActiveState=%s\n' "${MOCK_SLOWDNS:-inactive}" ;;
        badvpn-udpgw@7100.service) printf 'ActiveState=%s\n' "${MOCK_BADVPN_7100:-inactive}" ;;
        badvpn-udpgw@7200.service) printf 'ActiveState=%s\n' "${MOCK_BADVPN_7200:-inactive}" ;;
        badvpn-udpgw@7300.service) printf 'ActiveState=%s\n' "${MOCK_BADVPN_7300:-inactive}" ;;
        *) printf 'ActiveState=inactive\n' ;;
    esac
}
EOF

sed -n '/^haproxy_service=/,/^done$/p' "$ROOT/running.sh" >> "$TMP/check_services.sh"
sed -n '/^# STATUS SERVICE HAPROXY$/,/^# TOTAL RAM$/p' "$ROOT/running.sh" | sed '/^# TOTAL RAM$/d' >> "$TMP/check_services.sh"
cat >> "$TMP/check_services.sh" <<'EOF'
printf 'haproxy=%s\n' "$status_haproxy"
printf 'nginx=%s\n' "$status_nginx"
printf 'udp=%s\n' "$status_udp_custom"
printf 'badvpn=%s\n' "$status_badvpn"
printf 'slowdns=%s\n' "$status_slowdns"
printf 'api=%s\n' "$status_api_backend"
printf 'monitor=%s\n' "$status_vps_monitor"
EOF

# Scenario A: All core services active, SlowDNS inactive (optional)
out_a=$(MOCK_HAPROXY=active MOCK_NGINX=active MOCK_UDP=active MOCK_API=active MOCK_MONITOR=active \
    MOCK_BADVPN_7100=active MOCK_BADVPN_7200=active MOCK_BADVPN_7300=active MOCK_SLOWDNS=inactive \
    bash "$TMP/check_services.sh")
grep -Fq 'haproxy=[GREEN]Running (No Error)[NC]' <<< "$out_a"
grep -Fq 'nginx=[GREEN]Running (No Error)[NC]' <<< "$out_a"
grep -Fq 'udp=[GREEN]Running (No Error)[NC]' <<< "$out_a"
grep -Fq 'badvpn=[GREEN]Running (No Error)[NC]' <<< "$out_a"
grep -Fq 'slowdns=[YELLOW]Inactive (Optional)[NC]' <<< "$out_a"
grep -Fq 'api=[GREEN]Running (No Error)[NC]' <<< "$out_a"
grep -Fq 'monitor=[GREEN]Running (No Error)[NC]' <<< "$out_a"

# Scenario B: BadVPN partial (2/3), SlowDNS active, api-backend via geovpn-api fallback
out_b=$(MOCK_BADVPN_7100=active MOCK_BADVPN_7200=active MOCK_BADVPN_7300=inactive \
    MOCK_SLOWDNS=active MOCK_API=inactive MOCK_GEOVPN_API=active \
    bash "$TMP/check_services.sh")
grep -Fq 'badvpn=[YELLOW]Partial (2/3 Active)[NC]' <<< "$out_b"
grep -Fq 'slowdns=[GREEN]Running (No Error)[NC]' <<< "$out_b"
grep -Fq 'api=[GREEN]Running (No Error)[NC]' <<< "$out_b"
grep -Fq 'haproxy=[RED]Not Running (Error)[NC]' <<< "$out_b"

# Scenario C: BadVPN 0/3, SlowDNS failed
out_c=$(MOCK_SLOWDNS=failed bash "$TMP/check_services.sh")
grep -Fq 'badvpn=[RED]Not Running (Error)[NC]' <<< "$out_c"
grep -Fq 'slowdns=[RED]Failed (Error)[NC]' <<< "$out_c"

# Scenario D: SlowDNS enabled but stopped -> Not Running (Error)
out_d=$(MOCK_SLOWDNS=inactive MOCK_SLOWDNS_ENABLED=enabled bash "$TMP/check_services.sh")
grep -Fq 'slowdns=[RED]Not Running (Error)[NC]' <<< "$out_d"

# 5. Main menu unified status banner in menu4.sh
if grep -Fq -- 'SSH: $ressh' "$ROOT/menu4.sh" || grep -Fq -- 'DROPBEAR: $resdbr' "$ROOT/menu4.sh"; then
    echo 'FAIL: menu4.sh still contains old per-service ON/OFF banner' >&2
    exit 1
fi

cat > "$TMP/check_menu_banner.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
IYellow=''
BIGreen=''
BIRed=''
BIWhite=''
NC=''

systemctl() {
    local action="$1"
    local unit="$2"
    if [[ "$action" == "is-enabled" ]]; then
        if [[ "$unit" == "slowdns.service" && -n "${MOCK_SLOWDNS_ENABLED:-}" ]]; then
            printf '%s\n' "$MOCK_SLOWDNS_ENABLED"
            [[ "$MOCK_SLOWDNS_ENABLED" == "enabled" ]]
            return
        fi
        return 1
    fi
    case "$unit" in
        ssh.service) printf 'ActiveState=%s\n' "${MOCK_SSH:-active}" ;;
        dropbear.service) printf 'ActiveState=%s\n' "${MOCK_DROPBEAR:-active}" ;;
        stunnel4.service) printf 'ActiveState=%s\n' "${MOCK_STUNNEL:-active}" ;;
        ws-stunnel.service) printf 'ActiveState=%s\n' "${MOCK_WS:-active}" ;;
        xray.service) printf 'ActiveState=%s\n' "${MOCK_XRAY:-active}" ;;
        nginx.service) printf 'ActiveState=%s\n' "${MOCK_NGINX:-active}" ;;
        haproxy.service) printf 'ActiveState=%s\n' "${MOCK_HAPROXY:-active}" ;;
        udp-custom.service) printf 'ActiveState=%s\n' "${MOCK_UDP:-active}" ;;
        fail2ban.service) printf 'ActiveState=%s\n' "${MOCK_FAIL2BAN:-active}" ;;
        cron.service) printf 'ActiveState=%s\n' "${MOCK_CRON:-active}" ;;
        vnstat.service) printf 'ActiveState=%s\n' "${MOCK_VNSTAT:-active}" ;;
        api-backend.service) printf 'ActiveState=%s\n' "${MOCK_API:-active}" ;;
        geovpn-api.service) printf 'ActiveState=%s\n' "${MOCK_GEOVPN_API:-inactive}" ;;
        vps-monitor.service) printf 'ActiveState=%s\n' "${MOCK_MONITOR:-active}" ;;
        badvpn-udpgw@7100.service) printf 'ActiveState=%s\n' "${MOCK_BADVPN_7100:-active}" ;;
        badvpn-udpgw@7200.service) printf 'ActiveState=%s\n' "${MOCK_BADVPN_7200:-active}" ;;
        badvpn-udpgw@7300.service) printf 'ActiveState=%s\n' "${MOCK_BADVPN_7300:-active}" ;;
        slowdns.service) printf 'ActiveState=%s\n' "${MOCK_SLOWDNS:-inactive}" ;;
        *) printf 'ActiveState=inactive\n' ;;
    esac
}
EOF

sed -n '/^_menu_svc_active_state() {$/,/^collect_menu_service_status$/p' "$ROOT/menu4.sh" >> "$TMP/check_menu_banner.sh"
echo 'render_menu_service_status' >> "$TMP/check_menu_banner.sh"

# Banner 1: All core active, SlowDNS optional inactive -> ALL SERVICES: RUNNING
b1=$(bash "$TMP/check_menu_banner.sh")
grep -Fq 'ALL SERVICES: RUNNING' <<< "$b1"

# Banner 2: SlowDNS enabled + active -> ALL SERVICES: RUNNING
b2=$(MOCK_SLOWDNS=active MOCK_SLOWDNS_ENABLED=enabled bash "$TMP/check_menu_banner.sh")
grep -Fq 'ALL SERVICES: RUNNING' <<< "$b2"

# Banner 3: SlowDNS enabled + inactive -> ERROR: SLOWDNS
b3=$(MOCK_SLOWDNS=inactive MOCK_SLOWDNS_ENABLED=enabled bash "$TMP/check_menu_banner.sh")
grep -Fq 'ERROR: SLOWDNS' <<< "$b3"

# Banner 4: XRAY down + BadVPN partial (2/3) -> ERROR: XRAY, BADVPN (2/3)
b4=$(MOCK_XRAY=inactive MOCK_BADVPN_7300=inactive bash "$TMP/check_menu_banner.sh")
grep -Fq 'ERROR: XRAY, BADVPN (2/3)' <<< "$b4"

# Banner 5: API fallback via geovpn-api -> ALL SERVICES: RUNNING
b5=$(MOCK_API=inactive MOCK_GEOVPN_API=active bash "$TMP/check_menu_banner.sh")
grep -Fq 'ALL SERVICES: RUNNING' <<< "$b5"

# Banner 6: Many errors wrap cleanly within 60 chars per line
b6=$(MOCK_SSH=inactive MOCK_DROPBEAR=inactive MOCK_STUNNEL=inactive MOCK_WS=inactive MOCK_XRAY=inactive MOCK_NGINX=inactive MOCK_HAPROXY=inactive MOCK_UDP=inactive MOCK_BADVPN_7100=inactive MOCK_BADVPN_7200=inactive MOCK_BADVPN_7300=inactive bash "$TMP/check_menu_banner.sh")
[[ $(printf '%s\n' "$b6" | wc -l) -ge 2 ]] || {
    echo "FAIL: expected multi-line wrap for many errors, got: $b6" >&2
    exit 1
}
while IFS= read -r l; do
    [[ ${#l} -le 60 ]] || {
        printf 'FAIL: wrapped error line too wide (%d chars): %s\n' "${#l}" "$l" >&2
        exit 1
    }
done <<< "$b6"

# 6. Syntax checks
bash -n "$ROOT/menu4.sh"
bash -n "$ROOT/running.sh"

echo 'PASS: SYSTEM STATUS menu, unified header status, and extended service checks work as expected'
