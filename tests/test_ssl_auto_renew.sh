#!/usr/bin/env bash
# Memastikan auto-renew SSL mengikuti alur renew manual:
# - skip tanpa menghentikan layanan saat sertifikat masih berlaku > 30 hari
# - hentikan nginx/xray/pemakai port 80, renew ec-384, installcert, rebuild xray.pem,
#   lalu start nginx/xray dan restart haproxy
# - paksa renew bila domain key lama bukan ec-384
# - selalu menyalakan kembali layanan walau renew gagal
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=0

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok() { PASS=$((PASS + 1)); printf '  ok  %s\n' "$1"; }

# Wiring install/update
bash -n "$ROOT/ssl-renew.sh"
grep -Fq 'os_publish ssl-renew.sh /usr/local/bin/ssl_renew.sh 755' "$ROOT/update.sh" || fail "update.sh tidak memasang ssl_renew.sh"
grep -Fq 'ssl-renew.sh:' "$ROOT/update.sh" || fail "update.sh tidak men-stage ssl-renew.sh"
grep -Fq 'ssl-renew.sh:' "$ROOT/setup.sh" || fail "setup.sh tidak men-stage ssl-renew.sh"
grep -Fq "15 03 */3 * * /usr/local/bin/ssl_renew.sh" "$ROOT/ins-xray.sh" || fail "ins-xray.sh tidak memasang cron ssl_renew"
grep -Fq "15 03 */3 * * /usr/local/bin/ssl_renew.sh" "$ROOT/update.sh" || fail "update.sh tidak memasang cron ssl_renew"
ok "wiring installer dan updater"

make_harness() {
    local checkend_rc=$1 issue_exit=$2 keylen=$3
    local dir
    dir=$(mktemp -d "$TMP/run.XXXXXX")
    mkdir -p "$dir/bin" "$dir/root/.acme.sh/example.test_ecc" "$dir/etc/xray" \
        "$dir/var/lib/scrz-prem" "$dir/usr/bin"
    printf 'IP=example.test\n' > "$dir/var/lib/scrz-prem/ipvps.conf"
    printf "Le_Keylength='%s'\n" "$keylen" > "$dir/root/.acme.sh/example.test_ecc/example.test.conf"
    printf 'OLD_CERT\n' > "$dir/etc/xray/xray.crt"
    printf 'OLD_KEY\n' > "$dir/etc/xray/xray.key"

    cat > "$dir/root/.acme.sh/acme.sh" <<'ACME'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ACME_LOG"
case "$*" in
  *--issue*) exit "${ACME_ISSUE_EXIT:-0}" ;;
  *--installcert*)
    printf 'NEW_CERT\n' > "$SANDBOX_ETC/xray.crt"
    printf 'NEW_KEY\n' > "$SANDBOX_ETC/xray.key"
    exit 0 ;;
esac
exit 0
ACME
    chmod +x "$dir/root/.acme.sh/acme.sh"
    cat > "$dir/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$EVENTS_FILE"
[ "$1" = "is-active" ] && exit 1
exit 0
STUB
    cat > "$dir/bin/lsof" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *-t*) exit 0 ;;
esac
printf 'COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\n'
[ -n "${PORT80_HOLDER:-}" ] && printf '%s\n' "$PORT80_HOLDER 123 root 4u IPv4 0 0t0 TCP *:80 (LISTEN)"
exit 0
STUB
    cat > "$dir/bin/openssl" <<'STUB'
#!/usr/bin/env bash
exit "${OPENSSL_CHECKEND_RC:-0}"
STUB
    chmod +x "$dir/bin/systemctl" "$dir/bin/lsof" "$dir/bin/openssl"

    sed -e "s#/var/lib/scrz-prem#$dir/var/lib/scrz-prem#g" \
        -e "s#/root/#$dir/root/#g" \
        -e "s#/etc/xray#$dir/etc/xray#g" \
        -e "s#/usr/bin/slowdns#$dir/usr/bin/slowdns#g" \
        "$ROOT/ssl-renew.sh" > "$dir/ssl_renew.sh"
    chmod +x "$dir/ssl_renew.sh"
    printf '%s' "$dir"
}

run_harness() {
    local dir=$1
    : > "$dir/events"
    : > "$dir/acme.log"
    PATH="$dir/bin:$PATH" \
    EVENTS_FILE="$dir/events" \
    ACME_LOG="$dir/acme.log" \
    SANDBOX_ETC="$dir/etc/xray" \
    ACME_ISSUE_EXIT="${4:-0}" \
    OPENSSL_CHECKEND_RC="${OPENSSL_CHECKEND_RC:-0}" \
    PORT80_HOLDER="${PORT80_HOLDER:-haproxy}" \
    "$dir/ssl_renew.sh"
}

# 1. Sertifikat masih >30 hari: skip total.
dir=$(make_harness 0 0 ec-384)
OPENSSL_CHECKEND_RC=0 PORT80_HOLDER=haproxy run_harness "$dir" 0 0 0
[ ! -s "$dir/events" ] || fail "sertifikat valid masih menghentikan layanan"
[ ! -s "$dir/acme.log" ] || fail "sertifikat valid masih memanggil acme.sh"
grep -q 'tidak perlu renew' "$dir/root/renew_ssl.log" || fail "log skip tidak ditulis"
ok "skip saat sertifikat masih berlaku"

# 2. Sertifikat jatuh tempo: mirror renew manual.
dir=$(make_harness 1 1 ec-384)
OPENSSL_CHECKEND_RC=1 run_harness "$dir" 0 0 0
[ -f "$dir/root/renew_ssl.log" ] || fail "log renew tidak dibuat"
grep -q 'stop nginx' "$dir/events" || fail "tidak stop nginx"
grep -q 'stop xray' "$dir/events" || fail "tidak stop xray"
grep -q 'stop haproxy' "$dir/events" || fail "tidak stop haproxy pemakai port 80"
grep -q -- '--issue -d example.test --standalone -k ec-384' "$dir/acme.log" || fail "issue ec-384 tidak dijalankan"
if grep -q -- '--force' "$dir/acme.log"; then fail "ec-384 tidak seharusnya memakai --force"; fi
grep -q 'installcert -d example.test' "$dir/acme.log" || fail "installcert tidak dijalankan"
grep -qx 'NEW_CERT' "$dir/etc/xray/xray.pem" || fail "xray.pem tidak di-rebuild"
grep -q 'start nginx' "$dir/events" || fail "nginx tidak dinyalakan lagi"
grep -q 'start xray' "$dir/events" || fail "xray tidak dinyalakan lagi"
grep -q 'restart haproxy' "$dir/events" || fail "haproxy tidak di-restart"
ok "renew penuh mengikuti manual renew"

# 3. Key lama ec-256: paksa migrasi dengan --force.
dir=$(make_harness 0 0 ec-256)
OPENSSL_CHECKEND_RC=0 run_harness "$dir" 0 0 0
grep -q -- '--issue -d example.test --standalone -k ec-384 --force' "$dir/acme.log" || fail "migrasi ec-256 tidak memakai --force"
ok "migrasi domain key ec-256 memakai --force"

# 4. Renew gagal: layanan tetap dinyalakan kembali.
dir=$(make_harness 1 1 ec-384)
set +e
OPENSSL_CHECKEND_RC=1 run_harness "$dir" 0 0 1
rc=$?
set -e
[ "$rc" -ne 0 ] || fail "renew gagal seharusnya mengembalikan exit non-zero"
grep -q 'start nginx' "$dir/events" || fail "nginx tidak dipulihkan saat renew gagal"
grep -q 'start xray' "$dir/events" || fail "xray tidak dipulihkan saat renew gagal"
grep -q 'restart haproxy' "$dir/events" || fail "haproxy tidak dipulihkan saat renew gagal"
ok "layanan tetap dipulihkan saat renew gagal"

printf 'PASS: SSL auto renew (%d cek)\n' "$PASS"
