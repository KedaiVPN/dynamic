#!/usr/bin/env bash
# Sourceable SlowDNS package CLI adapter. This file never provisions/backfills.
# SLOWDNS_ACCOUNT_LOCK_HELPER can override the installed helper location.
# All helper env overrides pass through; inherited Xray fd9 needs an explicit
# SLOWDNS_XRAY_LOCK_FD=9 lease (the Python helper checks its inode and owner).
_slowdns_package_cli() {
    local helper="${SLOWDNS_ACCOUNT_LOCK_HELPER:-}"
    if [[ -z "$helper" ]]; then
        helper="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/slowdns-account-lock.py"
        [[ -f "$helper" ]] || helper=/usr/lib/slowdns-account-lock.py
    fi
    python3 "$helper" "$@"
}
slowdns_register_package() { _slowdns_package_cli register "$@"; }
slowdns_is_package() { _slowdns_package_cli is-package "$@" >/dev/null; }
slowdns_is_locked() { _slowdns_package_cli is-locked "$@" >/dev/null; }
slowdns_lock_package() { _slowdns_package_cli lock "$@"; }
slowdns_unlock_due() { _slowdns_package_cli unlock-due "$@"; }
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    _slowdns_package_cli "$@"
fi
