#!/usr/bin/env bash
# Bash 4+, Debian/Ubuntu, curl, jq, GNU coreutils, sed. Run as root: bash migrasi-izin.sh
set -euo pipefail
umask 077
f=/usr/bin/running
b=/root/running.sebelum-migrasi
old=https://licence-manager-nu.vercel.app
new=https://license.kedaissh.com
die(){ printf 'BATAL: %s\n' "$1" >&2; exit 1; }
[[ $EUID == 0 && -f $f && -x $f && ! -L $f ]] || die 'Perlu root dan file running reguler yang dapat dieksekusi.'
for tool in curl jq sed date mktemp cmp cp mv grep; do command -v "$tool" >/dev/null || die "Perlu $tool"; done
if grep -Fxq "VERCEL_API_URL=\"$new\"" "$f" && ! grep -Fq "$old" "$f"; then echo 'URL sudah baru. Tidak ada perubahan.'; exit 0; fi
[[ $(grep -c '^VERCEL_API_URL=' "$f") == 1 ]] && grep -Fxq "VERCEL_API_URL=\"$old\"" "$f" || die 'Versi running berbeda. Periksa manual.'
grep -Fq '${VERCEL_API_URL}/api/check/tunneling?ip=${VPS_IP}' "$f" || die 'Format pengecekan berbeda.'
[[ ! -e $b && ! -L $b ]] || die "Backup sudah ada: $b. Periksa sebelum melanjutkan."
get(){ curl -q -fsS --connect-timeout 5 --max-time 12 --retry 2 --retry-max-time 30 --max-filesize 65536 "$1"; }
ip=$(get https://ipv4.icanhazip.com) || die 'Gagal membaca IPv4 publik.'
[[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || die 'Format IP tidak sesuai.'
IFS=. read -ra octets <<< "$ip"
for o in "${octets[@]}"; do ((10#$o <= 255)) || die 'IPv4 tidak valid.'; done
check(){
    get "$1/api/check/tunneling?ip=$ip" | jq -ces '
      select(length==1) | .[0] | select(.valid==true) |
      select(.client_name | type=="string" and test("\\S")) |
      select(.expired_date | type=="string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) |
      [.client_name,.expired_date]'
}
a=$(check "$old") || die 'Lisensi Vercel tidak terverifikasi. Periksa koneksi dan data lisensi.'
z=$(check "$new") || die 'Lisensi aaPanel tidak terverifikasi. Periksa koneksi dan data lisensi.'
[[ $a == "$z" ]] || die 'Nama atau tanggal lisensi berbeda. Sinkronkan data dulu.'
exp=$(jq -er '.[1]' <<< "$z")
until_ts=$(date -d "$exp" +%s) || die 'Tanggal tidak valid.'
((until_ts > $(date +%s))) || die 'Lisensi sudah kedaluwarsa.'
t=$(mktemp "${f}.tmp.XXXXXXXX")
trap 'rm -f -- "$t"' EXIT
cp -p -- "$f" "$t"
sed 's|^VERCEL_API_URL="https://licence-manager-nu\.vercel\.app"$|VERCEL_API_URL="https://license.kedaissh.com"|' "$f" > "$t"
bash -n "$t" || die 'Sintaks hasil perubahan tidak valid.'
grep -Fxq "VERCEL_API_URL=\"$new\"" "$t" || die 'URL baru tidak ditemukan.'
if grep -Fq "$old" "$t"; then die 'Ada URL lama lain, periksa manual.'; fi
cp -pn -- "$f" "$b"
cmp -s "$b" "$f" || die 'Backup tidak cocok.'
mv -fT -- "$t" "$f"
printf 'SUKSES: %s, berlaku saat running dipanggil berikutnya. Backup: %s\n' "$new" "$b"
