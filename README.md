 <p align="center">


<h2 align="center">
Auto Script Install XRAY/SSH Websocket Service
Mod By Kedai SSH
<img src="https://img.shields.io/badge/Release-v3.0-red.svg"></h2>

</p> 
### Kompatibilitas OS

Satu installer dan satu helper `osCompat.sh` untuk Ubuntu 20.04, 22.04, 24.04, 26.04 dan Debian 11, 12, 13 (amd64/x86_64, systemd, APT). Tidak ada salinan installer terpisah per distro.

| OS | Instalasi baru | Reboot | Updater | Status uji |
|---|:---:|:---:|:---:|---|
| Ubuntu 20.04 | Lulus | Lulus | Lulus | Teruji di VPS bersih |
| Ubuntu 22.04 | Lulus | Lulus | Lulus | Teruji di VPS bersih (sertifikat ulang memakai Let's Encrypt staging karena rate limit domain uji) |
| Ubuntu 24.04 | Lulus | Lulus | Lulus | Teruji di VPS bersih |
| Ubuntu 26.04 | Lulus | Lulus | Lulus | Teruji di VPS bersih |
| Debian 11 | Lulus | Lulus | Lulus | Teruji di VPS bersih; dukungan legacy, LTS reguler berakhir 31 Agustus 2026 |
| Debian 12 | Lulus | Lulus | Lulus | Teruji di VPS bersih |
| Debian 13 | Lulus | Lulus | Lulus | Teruji di VPS bersih |

Pengujian fungsional di Debian 11: akun SSH (port 22/2253/40000) dan TCP forwarding, VMess/VLESS/Trojan WS+TLS, API create/status/renew/delete, validasi konfigurasi Xray/Nginx/HAProxy/OpenSSH, jail Fail2ban sshd, menu status/restart, backup/restore, serta simulasi kegagalan updater (rollback berkas otomatis).

Prasyarat: VPS amd64 bersih dengan systemd dan APT berfungsi, sertifikat CA, akses port 80 untuk penerbitan SSL, dan DNS domain mengarah ke VPS. Periksa Universe di Ubuntu. Jangan gunakan installer untuk upgrade distro.

Ambil snapshot VPS dan pastikan konsol pemulihan tersedia. Jalankan installer atau updater terbaru dari direktori bersih. Jika checksum tidak cocok, jangan lewati validasi: ambil ulang seluruh revisi. Untuk pengembangan, jalankan `bash tests/test_os_compat.sh` setelah memperbarui SHA-256 skrip terkait di `update.sh`, kemudian `setup.sh`.

Updater menyimpan salinan berkas kompatibilitas di `/root/.dynamic-compat.*` dan mencoba memulihkannya bila langkah wajib gagal. Cadangan ini bukan rollback paket, seluruh aplikasi, atau data pengguna. Bila akses atau layanan tidak pulih, gunakan konsol dan snapshot VPS. Uji koneksi SSH kedua, status layanan, jail SSH, API dan protokol yang diaktifkan sebelum dan setelah reboot.

Catatan: `acme.sh` memakai Let's Encrypt produksi. Bila domain sudah mencapai rate limit Let's Encrypt, gunakan CA staging untuk pengujian atau tunggu jendela rate limit berakhir. Pesan kegagalan SSL tidak selalu berarti DNS/port 80 salah; periksa log `acme.sh`.

Auto-renew SSL dipasang di `/usr/local/bin/ssl_renew.sh` dengan cron `15 03 */3 * *` (tiap 3 hari pukul 03:15). Script hanya menghentikan nginx/xray/pemakai port 80 bila sertifikat tersisa <= 30 hari atau domain key masih bukan ec-384, lalu menjalankan alur yang sama dengan renew manual: terbitkan ec-384, pasang ulang sertifikat, bentuk ulang `/etc/xray/xray.pem`, dan restart HAProxy. Log ada di `/root/renew_ssl.log`.

<h2 align="center">Network VPN</h2>

<h2 align="center">

![Hits](https://img.shields.io/badge/SSH-Websocket-8020f3?style=for-the-badge&logo=Cloudflare&logoColor=white&edge_flat=false)
![Hits](https://img.shields.io/badge/XRAY-Vmess-f34b20?style=for-the-badge&logo=Cloudflare&logoColor=white&edge_flat=false)
![Hits](https://img.shields.io/badge/XRAY-VLess-f34b20?style=for-the-badge&logo=Cloudflare&logoColor=white&edge_flat=false)
![Hits](https://img.shields.io/badge/XRAY-Trojan-f34b20?style=for-the-badge&logo=Cloudflare&logoColor=white&edge_flat=false)
</h2>

PLEASE MAKE SURE YOUR DOMAIN SETTINGS IN YOUR CLOUDFLARE AS BELOW (SSL/TLS SETTINGS)<br>
<br>

1. Your SSL/TLS encryption mode is Full
2. Enable SSL/TLS Recommender ✅
3. Edge Certificates > Disable Always Use HTTPS (off)

### ♠️rebuild deb 11

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Debian 11 && reboot</code></pre>
### ♠️rebuild deb 12

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Debian 12 && reboot</code></pre>
### ♠️rebuild deb 13

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Debian 13 && reboot</code></pre>
### ♠️rebuild ubuntu 20.04

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Ubuntu 20.04 && reboot</code></pre>
### ♠️rebuild ubuntu 22

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Ubuntu 22.04 && reboot</code></pre>
### ♠️rebuild ubuntu 24

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Ubuntu 24.04 && reboot</code></pre>
### ♠️rebuild ubuntu 26

<pre><code>curl -O https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh && bash reinstall.sh Ubuntu 26.04 && reboot</code></pre>

♦️ Installation Link <br>

  ```html
wget -q https://raw.githubusercontent.com/KedaiVPN/dynamic/main/setup.sh && chmod +x setup.sh && screen -S setup ./setup.sh
  ```
♦️ Update
```html
wget -q -O update.sh https://raw.githubusercontent.com/KedaiVPN/dynamic/main/update.sh && chmod +x update.sh && ./update.sh
  ```

### Presisi expired dan perpanjangan akun

- Renew SSH, VMess, VLESS, Trojan, dan SlowDNS menyimpan Unix timestamp lengkap, termasuk jam dan menit.
- Perpanjangan jumlah hari dihitung dari `max(waktu sekarang, expired lama) + hari × 86400`. Sisa masa aktif tidak hilang; akun yang sudah expired dihitung dari waktu renew, selama akunnya masih ada.
- Terminal menampilkan waktu lengkap. Renew SlowDNS gabungan tersedia di **Menu SSH → SlowDNS → 8. Renew Account SlowDNS** dan menyinkronkan SSH, VMess, serta VLESS.
- Respons API create/renew/status tetap mempertahankan `expired` (tanggal) agar integrasi lama kompatibel, dengan tambahan `expired_timestamp` (detik Unix), `expired_at` (ISO 8601 beserta zona waktu), dan `expired_display` (tanggal, jam, menit, zona waktu).
- Input renew API tetap mendukung jumlah hari, timestamp detik/milidetik, dan tanggal/waktu absolut. Tanggal absolut tanpa jam berarti pukul `00:00` di zona waktu server.
- Akun lama memakai timestamp database jika tersedia; jika hanya tersisa tanggal, jam lama tidak dapat dipulihkan dan digunakan fallback tanggal tersebut.
- Penghapusan otomatis menggunakan timestamp melalui cron setiap menit. Tanggal expired Linux hanya batas pengaman harian setelah timestamp sebenarnya, bukan sumber perhitungan renew.
- Perintah **install** dan **update** di atas memasang helper `/usr/lib/account-expiry.sh`, menu terminal, dan modul API terbaru dari branch `main`; tidak perlu menyalin file manual. Setelah update, buka kembali menu terminal yang masih terbuka agar tidak memakai fungsi lama di memori.

♦️ Restore Migrasi (Dari Telegram)
```html
wget -qO restore-migrasi.sh https://raw.githubusercontent.com/KedaiVPN/dynamic/main/restore-migrasi.sh && chmod +x restore-migrasi.sh && ./restore-migrasi.sh
```
<b>
<br>

♦️ Clear Ghost Accounts (Hapus Akun Nyangkut/Tidak Terdaftar)
```html
wget -qO clear-ghost.sh https://raw.githubusercontent.com/KedaiVPN/dynamic/main/clear-ghost.sh && chmod +x clear-ghost.sh && ./clear-ghost.sh
```
<b>

[ FITUR & LAYANAN ] <br>
<br>
✅ **SSH & Dropbear:** Port 22, 109, 143<br>
✅ **UDP Custom**<br>
✅ **SSH Websocket TLS & NON-TLS:** Port 443/80<br>
✅ **XRAY Vmess Websocket & gRPC TLS & NON-TLS:** Port 443/80<br>
✅ **XRAY Vless Websocket & gRPC TLS & NON-TLS:** Port 443/80<br>
✅ **XRAY Trojan Websocket & gRPC TLS & NON-TLS:** Port 443/80<br>
✅ **Shadowsocks WS/gRPC:** Port 443<br>
<br>

[ FITUR SISTEM TERINTEGRASI ] <br>
<br>
✅ **HAProxy Load Balancer**<br>
✅ **Vercel License Manager**<br>
✅ **API Backend (Node.js)**<br>
✅ **Auto Backup & Restore (Rclone/Telegram)**<br>
✅ **Auto Delete Expired & Trash Cleaner**<br>
✅ **Auto Kill Multi-Login**<br>
✅ **Xray Quota & Bandwidth Limit**<br>
✅ **Factory Reset**<br>
✅ **TCP & Kernel Optimization**<br>
<br>

[ FITUR LAINNYA ] <br>
<br>
✅ **BBRPLUS 5.15.96** <br>
✅ **BANDWIDTH MONITOR** <br>
✅ **RAM MONITOR** <br>
✅ **DNS CHANGER** <br>
✅ **NETFLIX REGION CHECKER** <br>
✅ **CHECK LOGIN USER** <br>
✅ **CHECK CREATED CONFIG** <br>
✅ **AUTOMATIC CLEAR LOG** <br>
✅ **AUTOMATIC VPS REBOOT** <br>
✅ **VIRTUAL SWAPRAM** <br></br>


```
   [ Service & Port ]
   - OpenSSH                 : 22
   - SSH Websocket           : 80
   - SSH SSL Websocket       : 443
   - Stunnel5                : 447, 777
   - Dropbear                : 109, 143
   - Badvpn                  : 7100-7300
   - Nginx                   : 81
   - XRAY Vmess GRPC         : 443
   - XRAY Vmess TLS          : 443
   - XRAY Vmess None TLS     : 80
   - XRAY Vless GRPC         : 443
   - XRAY Vless TLS          : 443
   - XRAY Vless None TLS     : 80
   - XRAY Trojan GRPC        : 443
   - XRAY Trojan GO          : 443
   - XRAY Trojan WS          : 443
   - Sodosok WS/GRPC         : 443

   [ Server Information & Other Features ]
   - Timezone                : Asia/Jakarta (GMT +7)
   - Fail2Ban                : [ON]
   - Dflate                  : [ON]
   - IPtables                : [ON]
   - Auto-Reboot             : [ON] - 5.00 AM
   - IPv6                    : [OFF/ON]
   - Autoreboot Off          : [ON]
   - Autobackup Data         : [OFF]
   - AutoKill Multi Login User
   - Auto Delete Expired Account
   - Fully automatic script
   - VPS settings
   - Admin Control
   - Restore Data
   - Full Orders For Various Services
```
