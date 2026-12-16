#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# 1. Orphan Trojan-Go scripts must be removed from the repository
for orphan in add-trgo.sh menu-trgo.sh; do
    if [[ -e "$ROOT/$orphan" ]]; then
        printf 'FAIL: orphan script still exists in repository: %s\n' "$orphan" >&2
        exit 1
    fi
done

# 2. setup.sh and update.sh must not download or chmod removed orphan scripts
for needle in \
    'download_or_copy "add-trgo.sh"' \
    'download_or_copy "menu-trgo.sh"' \
    'chmod +x /usr/bin/add-trgo' \
    'chmod +x /usr/bin/menu-trgo'; do
    if grep -Fq -- "$needle" "$ROOT/setup.sh"; then
        printf 'FAIL: setup.sh still references removed orphan script (%s)\n' "$needle" >&2
        exit 1
    fi
done

for needle in \
    'update_local_script "add-trgo.sh"' \
    'update_local_script "menu-trgo.sh"'; do
    if grep -Fq -- "$needle" "$ROOT/update.sh"; then
        printf 'FAIL: update.sh still requests removed orphan script (%s)\n' "$needle" >&2
        exit 1
    fi
done

# 3. update.sh must refresh /usr/bin/running and clean up legacy orphan scripts on VPS
grep -Fq -- 'update_local_script "running.sh" "/usr/bin/running"' "$ROOT/update.sh" || {
    echo 'FAIL: update.sh does not refresh /usr/bin/running' >&2
    exit 1
}
grep -Fq -- 'rm -f /usr/bin/add-trgo /usr/bin/menu-trgo' "$ROOT/update.sh" || {
    echo 'FAIL: update.sh does not remove legacy /usr/bin/add-trgo and /usr/bin/menu-trgo' >&2
    exit 1
}

# 4. running.sh must check xray.service instead of nonexistent trojan-go.service
if grep -vE '^[[:space:]]*#' "$ROOT/running.sh" | grep -Fq -- 'trojan-go.service'; then
    echo 'FAIL: running.sh still checks nonexistent trojan-go.service' >&2
    exit 1
fi
grep -Fq -- 'trgo="$(systemctl show xray.service --no-page)"' "$ROOT/running.sh" || {
    echo 'FAIL: running.sh does not query xray.service for Trojan GO status' >&2
    exit 1
}

# 5. Functional check of the Trojan GO status logic extracted from running.sh
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/check_trgo.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
BIGreen='[GREEN]'
BIRed='[RED]'
NC='[NC]'
systemctl() {
    if [[ "$1" == "show" && "$2" == "xray.service" ]]; then
        printf 'Id=xray.service\nActiveState=%s\nInactiveEnterTimestamp=n/a\n' "$MOCK_XRAY_STATE"
    else
        echo "unexpected systemctl args: $*" >&2
        return 1
    fi
}
EOF
grep -E '^(trgo=|strgo=)' "$ROOT/running.sh" >> "$TMP/check_trgo.sh"
sed -n '/^# Status Service Trojan GO$/,/^fi$/p' "$ROOT/running.sh" >> "$TMP/check_trgo.sh"
echo 'printf "%s\n" "$status_trgo"' >> "$TMP/check_trgo.sh"

out_active=$(MOCK_XRAY_STATE=active bash "$TMP/check_trgo.sh")
[[ "$out_active" == '[GREEN]Running (No Error)[NC]' ]] || {
    printf 'FAIL: expected Running when xray is active, got: %s\n' "$out_active" >&2
    exit 1
}

out_inactive=$(MOCK_XRAY_STATE=inactive bash "$TMP/check_trgo.sh")
[[ "$out_inactive" == '[RED]Not Running (Error)[NC]' ]] || {
    printf 'FAIL: expected Not Running when xray is inactive, got: %s\n' "$out_inactive" >&2
    exit 1
}

# 6. Syntax validation
bash -n "$ROOT/running.sh"
bash -n "$ROOT/setup.sh"
bash -n "$ROOT/update.sh"

echo 'PASS: Trojan GO status follows xray.service and orphan trgo scripts are cleaned up'
