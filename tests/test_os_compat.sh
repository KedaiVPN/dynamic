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
