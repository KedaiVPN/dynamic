#!/usr/bin/env bash
# Memastikan kegagalan SSL tidak lagi lolos diam-diam:
# 1. setup.sh berhenti bila acme.sh gagal menerbitkan cert (exit != 0 dan != 2).
# 2. setup.sh lanjut bila acme.sh exit 2 (cert masih valid, dilewati).
# 3. setup.sh memakai ec-384 (ec-256 ditolak acme.sh 3.1.x tanpa --force).
# 4. ins-xray.sh berhenti bila cert tidak ada, bukan hanya chmod gagal.
# 5. menu4.sh melaporkan kegagalan renew, bukan diam lalu restart haproxy.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=0

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok() { PASS=$((PASS + 1)); printf '  ok  %s\n' "$1"; }

# Ambil blok SSL dari setup.sh (dari 'Starting renew gen-ssl' sampai PEM).
extract_setup_ssl() {
    awk '/Starting renew gen-ssl/{flag=1} flag{print} /Create HAProxy PEM/{exit}' "$ROOT/setup.sh"
}

# Stub seluruh perintah sistem; acme.sh palsu mengembalikan $ACME_EXIT.
build_harness() {
    local acme_exit=$1 cert_present=$2
    local dir="$TMP/run-$acme_exit-$cert_present"
    mkdir -p "$dir/bin" "$dir/root/.acme.sh" "$dir/etc/xray"

    cat > "$dir/bin/acme" <<STUB
#!/usr/bin/env bash
# Sandbox: semua tulisan cert diarahkan ke \$SANDBOX_XRAY, bukan /etc/xray asli.
case "\$*" in
  *--issue*)
    if [ "\$ACME_REQUIRE_FORCE" = "1" ] && [[ "\$*" != *--force* ]]; then
      echo "Domain key exists, do you want to overwrite it?" >&2
      exit 1
    fi
    exit $acme_exit ;;
  *--installcert*) [ "$cert_present" = "1" ] || exit 1; printf 'CERT\n' > "\$SANDBOX_XRAY/xray.crt"; printf 'KEY\n' > "\$SANDBOX_XRAY/xray.key"; exit 0 ;;
esac
exit 0
STUB
    chmod +x "$dir/bin/acme"

    for cmd in systemctl lsof sleep; do
        printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/$cmd"
        chmod +x "$dir/bin/$cmd"
    done
    cat > "$dir/bin/download_with_retry" <<'STUB'
#!/usr/bin/env bash
cp "$(dirname "$0")/acme" "$2"
STUB
    chmod +x "$dir/bin/download_with_retry"

    # Arahkan path absolut script ke sandbox lewat prefiks dir.
    local block
    block=$(extract_setup_ssl | sed "s#/root/#$dir/root/#g; s#/etc/xray#$dir/etc/xray#g")
    cat > "$dir/run.sh" <<RUN
#!/usr/bin/env bash
set -e
domain=test.alternate-ai.my.id
PATH="$dir/bin:\$PATH"
SANDBOX_XRAY="$dir/etc/xray"
export SANDBOX_XRAY
GREEN='' RED=''
$block
echo REACHED_END
RUN
    chmod +x "$dir/run.sh"
    printf '%s' "$dir"
}

# 1. acme.sh gagal -> setup.sh harus berhenti.
dir=$(build_harness 1 0)
if (cd "$dir" && ./run.sh >"$TMP/out.log" 2>&1); then
    fail "setup.sh tetap lanjut saat acme.sh gagal menerbitkan cert"
fi
ok "setup.sh berhenti saat acme.sh gagal"

# 2. acme.sh exit 2 (skip, cert valid) -> harus lanjut.
dir=$(build_harness 2 1)
out=$(cd "$dir" && ./run.sh 2>&1) || fail "setup.sh berhenti padahal acme.sh exit 2 (skip renewal)"
grep -q REACHED_END <<<"$out" || fail "setup.sh tidak mencapai akhir saat acme.sh exit 2"
ok "setup.sh lanjut saat acme.sh exit 2 (cert masih valid)"

# 3. installcert berhasil tapi cert tidak terbentuk -> harus berhenti.
dir=$(build_harness 0 0)
if (cd "$dir" && ./run.sh >"$TMP/out.log" 2>&1); then
    fail "setup.sh lanjut padahal cert tidak terbentuk"
fi
ok "setup.sh berhenti saat cert tidak terbentuk"

# 4. ec-256 tidak boleh dipakai lagi sebagai argumen perintah di jalur SSL.
if extract_setup_ssl | grep -v '^[[:space:]]*#' | grep -q -- '-k ec-256'; then
    fail "setup.sh masih memakai ec-256 (ditolak acme.sh 3.1.x tanpa --force)"
fi
grep -q -- '-k ec-384' <(extract_setup_ssl) || fail "setup.sh tidak memakai ec-384"
ok "setup.sh memakai ec-384"

# 5. ins-xray.sh punya guard cert hilang sebelum membuat PEM.
grep -q 'Sertifikat SSL tidak ditemukan' "$ROOT/ins-xray.sh" || fail "ins-xray.sh tidak memvalidasi cert"
grep -q 'HAProxy gagal start' "$ROOT/ins-xray.sh" || fail "ins-xray.sh tidak memeriksa kegagalan haproxy"
ok "ins-xray.sh memvalidasi cert dan status haproxy"

# 6. menu4.sh tidak lagi mengabaikan kegagalan renew.
grep -q 'Gagal menerbitkan sertifikat' "$ROOT/menu4.sh" || fail "menu4.sh tidak melaporkan kegagalan renew"
grep -q 'HAProxy gagal start' "$ROOT/menu4.sh" || fail "menu4.sh tidak memeriksa kegagalan haproxy"
if grep -v '^[[:space:]]*#' "$ROOT/menu4.sh" | grep -q -- '-k ec-256'; then
    fail "menu4.sh masih memakai ec-256"
fi
ok "menu4.sh melaporkan kegagalan renew dan haproxy"

# 7. Domain key lama (ec-256) -> setup.sh harus menambahkan --force.
dir=$(build_harness 0 1)
mkdir -p "$dir/root/.acme.sh/test.alternate-ai.my.id_ecc"
printf "Le_Keylength='ec-256'\n" > "$dir/root/.acme.sh/test.alternate-ai.my.id_ecc/test.alternate-ai.my.id.conf"
out=$(cd "$dir" && ACME_REQUIRE_FORCE=1 ./run.sh 2>&1) || fail "setup.sh gagal menimpa domain key ec-256 (--force tidak dipakai)"
grep -q REACHED_END <<<"$out" || fail "setup.sh tidak selesai saat migrasi domain key"
ok "setup.sh memakai --force saat domain key lama ec-256"

# 8. menu4.sh juga harus menambahkan --force untuk domain key bukan ec-384.
grep -q 'issue_args+=(--force)' "$ROOT/menu4.sh" || fail "menu4.sh tidak menambahkan --force"
grep -q 'Le_Keylength' "$ROOT/menu4.sh" || fail "menu4.sh tidak memeriksa Le_Keylength"
ok "menu4.sh menambahkan --force saat domain key bukan ec-384"

printf 'PASS: SSL failure guard (%d cek)\n' "$PASS"
