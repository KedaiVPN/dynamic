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

# 5. Syntax checks
bash -n "$ROOT/menu4.sh"
bash -n "$ROOT/running.sh"

echo 'PASS: SYSTEM STATUS menu and extended service checks work as expected'
