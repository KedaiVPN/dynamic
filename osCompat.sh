#!/bin/bash

os_supported() {
    case "$1:$2" in
        ubuntu:20.04|ubuntu:22.04|ubuntu:24.04|ubuntu:26.04|debian:11|debian:12|debian:13) return 0 ;;
        *) printf 'Dynamic: OS tidak didukung: %s %s\n' "$1" "$2" >&2; return 1 ;;
    esac
}

os_preflight() {
    local ID VERSION_ID tool
    [[ $EUID == 0 && -d /run/systemd/system && -r /etc/os-release ]] || {
        echo 'Dynamic membutuhkan root dan systemd aktif.' >&2; return 1
    }
    source /etc/os-release || return 1
    os_supported "${ID:-unknown}" "${VERSION_ID:-unknown}" || return 1
    for tool in apt-get apt-cache dpkg dpkg-query systemctl curl; do
        command -v "$tool" >/dev/null || { echo "Bootstrap membutuhkan $tool" >&2; return 1; }
    done
    [[ $(dpkg --print-architecture) == amd64 && $(uname -m) == x86_64 ]] || {
        echo 'Dynamic membutuhkan amd64/x86_64.' >&2; return 1
    }
    systemctl show --property=Version --value >/dev/null || return 1
    if [[ ${OS_MODE:-} == setup ]] && { systemctl is-active --quiet firewalld ||
        { command -v ufw >/dev/null && LC_ALL=C ufw status | grep -q '^Status: active'; }; }; then
        echo 'Firewall aktif: periksa kompatibilitas iptables-persistent sebelum instalasi.' >&2
        return 1
    fi
    DYNAMIC_OS="$ID:$VERSION_ID"
    [[ $DYNAMIC_OS != debian:11 ]] || echo 'Debian 11: dukungan legacy.' >&2
}

os_exim_loopback() {
    local config=/etc/exim4/update-exim4.conf.conf backup
    [[ ${DYNAMIC_OS:-} == debian:* && -f $config && -r /proc/sys/net/ipv6/conf/lo/disable_ipv6 ]] || return 0
    [[ $(</proc/sys/net/ipv6/conf/lo/disable_ipv6) == 1 ]] || return 0
    grep -Fxq "dc_eximconfig_configtype='local'" "$config" || return 0
    grep -Fxq "dc_local_interfaces='127.0.0.1 ; ::1'" "$config" || return 0
    systemctl is-enabled --quiet exim4 || return 0
    backup=$(mktemp "$config.XXXXXX") || return 1
    cp -p "$config" "$backup" || return 1
    if sed -i "s/^dc_local_interfaces='127[.]0[.]0[.]1 ; ::1'$/dc_local_interfaces='127.0.0.1'/" "$config" &&
        update-exim4.conf && systemctl restart exim4; then
        rm -f "$backup"
    else
        mv -f "$backup" "$config" && update-exim4.conf
        return 1
    fi
}

os_package_available() {
    LC_ALL=C apt-cache policy "$1" 2>/dev/null | awk '$1=="Candidate:" && $2!="(none)" && NF>1 {ok=1} END {exit !ok}'
}

os_resolve_package() {
    local requirement=$1 candidate
    case "$requirement" in
        ntpdate) set -- ntpdate ntpsec-ntpdate ;;
        netcat) set -- netcat-openbsd netcat-traditional ;;
        dnsutils) set -- bind9-dnsutils dnsutils ;;
    esac
    for candidate in "$@"; do
        if os_package_available "$candidate"; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    echo "${DYNAMIC_OS:-APT}: $requirement tidak tersedia ($*). Periksa sumber APT dan Universe pada Ubuntu." >&2
    return 1
}

os_install_required() {
    local requirement package
    local -a packages=()
    for requirement in "$@"; do
        package=$(os_resolve_package "$requirement") || return 1
        packages+=("$package")
    done
    apt_with_retry install -y "${packages[@]}" || return 1
    for package in "${packages[@]}"; do
        [[ $(dpkg-query -W -f='${db:Status-Status}' "$package") == installed ]] || {
            echo "Paket belum terpasang: $package" >&2; return 1
        }
    done
}

os_install_optional() {
    local package
    for package in "$@"; do
        if ! os_package_available "$package" || ! apt_with_retry install -y --no-install-recommends "$package"; then
            echo "Paket opsional dilewati: $package" >&2
        fi
    done
}

os_sync_clock() {
    local client
    for client in ntpdate ntpsec-ntpdate; do
        if command -v "$client" >/dev/null; then
            "$client" -u pool.ntp.org
            return
        fi
    done
    echo 'Klien sinkronisasi waktu tidak tersedia; chrony tetap dipakai.' >&2
}

os_node_ready() {
    local major
    major=$("${1:-/usr/bin/node}" -p 'process.versions.node.split(".")[0]' 2>/dev/null) || return 1
    [[ $major =~ ^[0-9]+$ && $major -ge 18 ]]
}

os_ensure_node() {
    local installer
    if ! os_node_ready; then
        installer=$(mktemp) || return 1
        if ! download_with_retry https://deb.nodesource.com/setup_22.x "$installer" ||
           ! bash -n "$installer" || ! bash "$installer"; then
            rm -f "$installer"
            return 1
        fi
        rm -f "$installer"
        os_install_required nodejs || return 1
    fi
    os_node_ready || { echo 'API membutuhkan /usr/bin/node >= 18.' >&2; return 1; }
    if ! command -v npm >/dev/null; then
        os_install_required npm || return 1
    fi
    os_node_ready node && npm --version >/dev/null
}

os_unit() {
    local unit=$1.service
    if [[ $1 == stunnel4 ]] && ! systemctl is-active --quiet stunnel4.service &&
        { systemctl is-active --quiet stunnel@stunnel.service ||
        systemctl is-enabled --quiet stunnel@stunnel.service 2>/dev/null ||
        [[ $(systemctl show -p LoadState --value stunnel4.service) == not-found ]]; }; then
        unit=stunnel@stunnel.service
    fi
    printf '%s\n' "$unit"
}

os_service_status() {
    local unit
    unit=$(os_unit "$1")
    if systemctl is-active --quiet "$unit" || { [[ $1 == ssh ]] && systemctl is-active --quiet ssh.socket; }; then
        echo running
    else
        echo stopped
    fi
}

os_nginx_http2() {
    local version
    version=$(nginx -v 2>&1) || return 1
    [[ $version =~ nginx/([0-9.]+) ]] || return 0
    if dpkg --compare-versions "${BASH_REMATCH[1]}" ge 1.25.1; then
        sed -i -e '/^    listen 1013 http2 /i\    http2 on;' \
            -e '/^    listen 101[34] http2 /s/ http2 / /' "$1"
    fi
}

os_restart_ssh() {
    local socket_active=0 service_active=0
    sshd -t || return 1
    systemctl is-active --quiet ssh.socket && socket_active=1
    systemctl is-active --quiet ssh.service && service_active=1
    if [[ $socket_active == 1 ]]; then
        systemctl restart ssh.socket || return 1
    fi
    if [[ $service_active == 1 || $socket_active == 0 ]]; then
        systemctl restart ssh.service || return 1
    fi
    if [[ $socket_active == 0 ]]; then
        systemctl is-active --quiet ssh.service || return 1
    fi
}

os_service_restart() {
    local unit
    if [[ $1 == ssh ]]; then
        os_restart_ssh
        return
    fi
    unit=$(os_unit "$1")
    case "$1" in
        nginx) nginx -t || return 1 ;;
        haproxy) haproxy -c -f /etc/haproxy/haproxy.cfg || return 1 ;;
    esac
    if [[ $(systemctl show -p LoadState --value "$unit") == not-found && -x /etc/init.d/$1 ]]; then
        "/etc/init.d/$1" restart
    else
        systemctl restart "$unit" && systemctl is-active --quiet "$unit"
    fi
}

os_reload_ssh() {
    sshd -t || return 1
    if systemctl is-active --quiet ssh.socket; then
        systemctl restart ssh.socket || return 1
    fi
    if systemctl is-active --quiet ssh.service; then
        systemctl reload ssh.service || return 1
    elif ! systemctl is-active --quiet ssh.socket; then
        systemctl restart ssh.service && systemctl is-active --quiet ssh.service || return 1
    fi
}

os_apply_ssh() {
    local socket_active=0 attempt port listeners missing
    sshd -t && systemctl daemon-reload || return 1
    systemctl is-active --quiet ssh.socket && socket_active=1
    if [[ $socket_active == 1 ]]; then
        systemctl restart ssh.socket || return 1
        if systemctl is-active --quiet ssh.service; then
            systemctl reload-or-restart ssh.service || return 1
        fi
    else
        systemctl reload-or-restart ssh.service && systemctl is-active --quiet ssh.service || return 1
    fi
    for attempt in {1..21}; do
        listeners=$(ss -H -ltnp) || return 1
        missing=
        for port in 22 2253 40000; do
            if ! awk -v port="$port" -v sock="$socket_active" '
                    $4 ~ (":" port "$") {
                        if ($0 ~ /"sshd"/ || (sock == 1 && $0 ~ /"systemd"/)) found=1
                    }
                    END {exit !found}' <<< "$listeners"; then
                missing=$port
                break
            fi
        done
        [[ -n $missing ]] || return 0
        if [[ $attempt != 21 ]]; then sleep 0.5; fi
    done
    echo "Port SSH $missing belum siap setelah 10 detik." >&2
    return 1
}

os_runtime_check() {
    local feature
    for feature in "$@"; do
        case "$feature" in
            node)
                os_node_ready || { echo 'Runtime Node.js >= 18 tidak siap.' >&2; return 1; }
                ;;
            xray)
                local xray_bin=''
                for xray_bin in /usr/local/bin/xray /usr/bin/xray; do
                    [[ -x $xray_bin ]] && break
                done
                if [[ ! -x $xray_bin ]]; then
                    echo 'Binary xray tidak tersedia.' >&2
                    return 1
                fi
                if [[ -f /etc/xray/config.json ]] && ! "$xray_bin" run -test -config /etc/xray/config.json >/dev/null 2>&1; then
                    echo 'Konfigurasi Xray tidak valid.' >&2
                    return 1
                fi
                ;;
            nginx)
                nginx -t >/dev/null 2>&1 || { echo 'Konfigurasi Nginx tidak valid.' >&2; return 1; }
                ;;
            haproxy)
                haproxy -c -f /etc/haproxy/haproxy.cfg >/dev/null 2>&1 || { echo 'Konfigurasi HAProxy tidak valid.' >&2; return 1; }
                ;;
            fail2ban)
                if ! command -v fail2ban-client >/dev/null; then
                    echo 'fail2ban-client tidak tersedia.' >&2
                    return 1
                fi
                fail2ban-client -t >/dev/null 2>&1 || { echo 'Konfigurasi Fail2ban tidak valid.' >&2; return 1; }
                ;;
            ssh)
                sshd -t >/dev/null 2>&1 || { echo 'Konfigurasi OpenSSH tidak valid.' >&2; return 1; }
                ;;
            stunnel)
                if ! command -v stunnel >/dev/null && ! command -v stunnel4 >/dev/null; then
                    echo 'Binary Stunnel tidak tersedia.' >&2
                    return 1
                fi
                ;;
            *)
                echo "Pemeriksaan runtime tidak dikenal: $feature" >&2
                return 1
                ;;
        esac
    done
}

os_health_check() {
    local feature unit
    for feature in "$@"; do
        case "$feature" in
            ssh)
                [[ $(os_service_status ssh) == running ]] || { echo 'Layanan SSH tidak aktif.' >&2; return 1; }
                ;;
            dropbear|stunnel4|cron|vnstat|fail2ban|nginx|haproxy|api-backend|geovpn-api)
                unit=$(os_unit "$feature")
                systemctl is-active --quiet "$unit" || { echo "Layanan $feature tidak aktif." >&2; return 1; }
                ;;
            fail2ban-sshd)
                fail2ban-client status sshd >/dev/null 2>&1 || { echo 'Jail Fail2ban sshd tidak aktif.' >&2; return 1; }
                ;;
            *)
                echo "Pemeriksaan layanan tidak dikenal: $feature" >&2
                return 1
                ;;
        esac
    done
}

os_stage_scripts() {
    local item name hash target
    for item in "$@"; do
        name=${item%:*}
        hash=${item##*:}
        target="$OS_STAGE/$name"
        if [[ -n $OS_SOURCE && -f $OS_SOURCE/$name ]]; then
            cp "$OS_SOURCE/$name" "$target" || return 1
        else
            download_with_retry "https://raw.githubusercontent.com/KedaiVPN/dynamic/main/$name" "$target" || return 1
        fi
        printf '%s  %s\n' "$hash" "$target" | sha256sum -c --status && bash -n "$target" || {
            echo "Versi tidak cocok atau isi rusak: $name" >&2; return 1
        }
    done
}

os_publish() {
    local tmp
    tmp=$(mktemp "$2.XXXXXX") || return 1
    if ! install -m "$3" "$OS_STAGE/$1" "$tmp" || ! mv -fT "$tmp" "$2"; then
        rm -f "$tmp"
        return 1
    fi
}

os_snapshot() {
    local path service
    OS_BACKUP=$(mktemp -d /root/.dynamic-compat.XXXXXX) || return 1
    dpkg-query -W > "$OS_BACKUP/packages" || return 1
    for path in "$@"; do
        if [[ -e $path || -L $path ]]; then
            mkdir -p "$OS_BACKUP${path%/*}" || return 1
            cp -a "$path" "$OS_BACKUP$path" || return 1
        else
            printf '%s\n' "$path" >> "$OS_BACKUP/absent" || return 1
        fi
    done
    local -a services=(ssh.socket ssh.service)
    if [[ ${OS_MODE:-} == update ]]; then
        services+=(dropbear fail2ban nginx haproxy api-backend geovpn-api)
    fi
    for service in "${services[@]}"; do
        if systemctl is-active --quiet "$service"; then
            printf '%s\n' "$service" >> "$OS_BACKUP/active" || return 1
        fi
    done
    echo "Cadangan kompatibilitas: $OS_BACKUP" >&2
}

os_restore() {
    local path service
    for path in "$@"; do
        if [[ -e $OS_BACKUP$path || -L $OS_BACKUP$path ]]; then
            cp -a --remove-destination "$OS_BACKUP$path" "$path" || echo "Gagal memulihkan $path" >&2
        elif grep -Fxq "$path" "$OS_BACKUP/absent"; then
            rm -f -- "$path"
        fi
    done
    systemctl daemon-reload
    if [[ -f $OS_BACKUP/active ]]; then
        while read -r service; do
            case "$service" in
                ssh.socket) sshd -t && systemctl restart ssh.socket ;;
                ssh.service) sshd -t && systemctl reload-or-restart ssh.service ;;
                *) os_service_restart "$service" ;;
            esac || echo "Periksa pemulihan $service" >&2
        done < "$OS_BACKUP/active"
    fi
}
