#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/osCompat.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
for version in 20.04 22.04 24.04 26.04; do os_supported ubuntu "$version"; done
for version in 11 12 13; do os_supported debian "$version"; done
if os_supported ubuntu 25.10 2>/dev/null || os_supported debian 10 2>/dev/null; then fail version; fi
apt-cache() {
    case "$2" in
        netcat|ntpdate|dnsutils|neofetch|missing) echo '  Candidate: (none)' ;;
        *) echo '  Candidate: 1.0' ;;
    esac
}
apt_with_retry() { echo "$*" >> "$work/apt"; [[ ${apt_ok:-yes} == yes ]]; }
dpkg-query() { echo "${pkg_status:-installed}"; }
os_install_required netcat ntpdate dnsutils
[[ $(cat "$work/apt") == 'install -y netcat-openbsd ntpsec-ntpdate bind9-dnsutils' ]] || fail candidates
if os_install_required cron missing 2>/dev/null; then fail missing; fi
[[ $(wc -l < "$work/apt") == 1 ]] || fail partial
os_install_optional neofetch htop 2>/dev/null
grep -q 'htop' "$work/apt" || fail optional
if apt_ok=no os_install_required cron; then fail apt; fi
if pkg_status=unpacked os_install_required cron 2>/dev/null; then fail unpacked; fi
node_mock() { echo "$major_mock"; }
if major_mock=12 os_node_ready node_mock; then fail node12; fi
major_mock=18 os_node_ready node_mock
major_mock=22 os_node_ready node_mock
systemctl() {
    case "$1" in
        is-active) [[ ${*: -1} == "${active:-none}" ]] ;;
        is-enabled) return 1 ;;
        show) echo "${load_state:-loaded}" ;;
        *) echo "$*" >> "$work/systemctl" ;;
    esac
}
[[ $(active=ssh.socket os_service_status ssh) == running ]] || fail socket
[[ $(os_service_status ssh) == stopped ]] || fail stopped
[[ $(active=stunnel4.service os_unit stunnel4) == stunnel4.service ]] || fail legacy
[[ $(load_state=not-found os_unit stunnel4) == stunnel@stunnel.service ]] || fail native
nginx() { return 1; }
haproxy() { return 1; }
sshd() { return 1; }
for name in nginx haproxy ssh; do
    if os_service_restart "$name"; then fail "$name invalid"; fi
done
if os_apply_ssh; then fail sshd; fi
[[ ! -e $work/systemctl ]] || fail restart
(
    active=ssh.service
    sshd() { return 0; }
    sleep() { touch "$work/waited"; }
    ss() {
        [[ -f $work/waited ]] || return 0
        printf 'LISTEN 0 128 *:%s *:* users:(("sshd",pid=123,fd=3))\n' 22 2253 40000
    }
    os_apply_ssh || fail delayed
    ss() { printf 'LISTEN 0 128 *:%s *:* users:(("sshd",pid=123,fd=3))\n' 22 40000; }
    if os_apply_ssh 2>/dev/null; then fail incomplete; fi
)
# Ubuntu 24.04+ socket activation: ssh.service is idle, ssh.socket owns the
# listeners. A healthy socket setup must not be reported as a failure.
(
    active=ssh.socket
    sshd() { return 0; }
    sleep() { :; }
    ss() {
        printf 'LISTEN 0 128 *:%s *:* users:(("systemd",pid=1,fd=3))\n' 22 2253 40000
    }
    os_apply_ssh || fail socket-only
    os_service_restart ssh || fail socket-restart
)
# Restart SSH must use the socket when the service is idle, and must not
# restart ssh.service when only the socket is active.
(
    active=ssh.socket
    sshd() { return 0; }
    systemctl() {
        case "$1" in
            is-active) [[ ${*: -1} == "${active:-none}" ]] ;;
            show) echo loaded ;;
            *) printf '%s\n' "$*" >> "$work/sockctl" ;;
        esac
    }
    os_service_restart ssh || fail socketctl
    grep -qx 'restart ssh.socket' "$work/sockctl" || fail socket-unit
    if grep -q 'ssh.service' "$work/sockctl"; then fail socket-service; fi
)
# Without socket activation the classic ssh.service restart stays mandatory.
(
    active=ssh.service
    sshd() { return 0; }
    systemctl() {
        case "$1" in
            is-active) [[ ${*: -1} == "${active:-none}" ]] ;;
            show) echo loaded ;;
            *) printf '%s\n' "$*" >> "$work/sshsvc" ;;
        esac
    }
    os_service_restart ssh || fail classic-restart
    grep -qx 'restart ssh.service' "$work/sshsvc" || fail classic-unit
)
# A banner-only change must reload the idle service without restarting the
# socket (and must not fail when ssh.service is not running).
(
    active=ssh.socket
    sshd() { return 0; }
    systemctl() {
        case "$1" in
            is-active) [[ ${*: -1} == "${active:-none}" ]] ;;
            *) printf '%s\n' "$*" >> "$work/reloadctl" ;;
        esac
    }
    os_reload_ssh || fail reload
    grep -qx 'restart ssh.socket' "$work/reloadctl" || fail reload-socket
    if grep -q 'reload ssh.service' "$work/reloadctl"; then fail reload-service; fi
)
# Time sync must call the command that is actually installed (ntpsec-ntpdate
# on releases where the old ntpdate package is gone).
ntp_mock() { echo "$*" >> "$work/ntp"; }
ntpsec-ntpdate() { ntp_mock "$@"; }
command() {
    if [[ $1 == -v && $2 == ntpdate ]]; then return 1; fi
    if [[ $1 == -v && $2 == ntpsec-ntpdate ]]; then return 0; fi
    builtin command "$@"
}
os_sync_clock 2>/dev/null
unset -f command ntpsec-ntpdate
grep -q '^-u pool.ntp.org' "$work/ntp" || fail ntp
# Runtime and health verification must fail clearly on broken configs and
# succeed on the corresponding healthy mocks.
(
    nginx() { return 1; }
    haproxy() { return 0; }
    sshd() { return 0; }
    fail2ban-client() { return 0; }
    if os_runtime_check nginx 2>/dev/null; then fail runtime-nginx; fi
    os_runtime_check haproxy ssh fail2ban || fail runtime-ok
    os_health_check fail2ban-sshd || fail health-fail2ban
    nginx() { return 0; }
    os_runtime_check nginx || fail runtime-nginx-ok
)
(
    active=nginx.service
    os_health_check nginx || fail health-active
    active=other.service
    if os_health_check nginx 2>/dev/null; then fail health-inactive; fi
)
OS_STAGE=$work/stage
mkdir "$OS_STAGE"
OS_SOURCE=$ROOT
download_with_retry() { return 1; }
for script in setup.sh update.sh; do
    bash -n "$ROOT/$script"
    [[ $(sed -n 's/^OS_DIGEST=//p' "$ROOT/$script") == "$(sha256sum "$ROOT/osCompat.sh" | cut -d' ' -f1)" ]] || fail "$script helper digest"
    mapfile -t entries < <(awk '/^os_stage_scripts /{found=1; next} found {print $1; if (/exit 1/) exit}' "$ROOT/$script")
    [[ ${#entries[@]} -ge 5 ]] || fail "$script staging"
    os_stage_scripts "${entries[@]}"
done
OS_SOURCE=$work
printf 'damaged\n' > "$work/running.sh"
if os_stage_scripts "running.sh:$(sha256sum "$ROOT/running.sh" | cut -d' ' -f1)" 2>/dev/null; then fail checksum; fi
if os_stage_scripts missing.sh:bad; then fail download; fi
mktemp() { command mktemp -d "$work/backup.XXXXXX"; }
printf 'original\n' > "$work/file"
os_snapshot "$work/file" "$work/new"
unset -f mktemp
touch "$work/new"
os_publish restart.sh "$work/file" 755
[[ -x $work/file ]] || fail publish
os_restore "$work/file" "$work/new"
[[ $(cat "$work/file") == original && ! -e $work/new ]] || fail restore
echo 'PASS: OS matrix, APT, Node, services, staging, digest and recovery'
