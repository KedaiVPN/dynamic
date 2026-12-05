#!/usr/bin/env bash
# Execute real provisioning scripts only inside private mount/PID namespaces.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if [[ $# == 0 ]]; then
    for case_name in create create-failures api-trial terminal renew delete install actual-helper renew-busy; do
        bash "$0" "$case_name"
    done
    exit 0
fi
if [[ ${SLOWDNS_WIRING_NS:-0} != 1 ]]; then
    export SLOWDNS_WIRING_NS=1
    exec unshare --mount --pid --fork --mount-proc bash "$0" "$@"
fi
mount --make-rprivate /
TMP=$(mktemp -d /root/.hermes/cache/scratch/slowdns-wiring.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP"/{etc,run,tmp,bin,localbin} "$TMP/etc"/{xray/limit,ssh,cron.d}
cp -a /etc/alternatives "$TMP/etc/"
mount --bind "$TMP/etc" /etc
mount --bind "$TMP/run" /run
mount --bind "$TMP/tmp" /tmp
mount --bind "$TMP/localbin" /usr/local/bin
export TEST_STATE="$TMP" TERM=xterm PATH="$TMP/bin:/usr/bin:/bin"
export SLOWDNS_ACCOUNT_LOCK_LIB="$TMP/package.sh" SLOWDNS_ACCOUNT_LOCK_CLI="$TMP/package.py"
export ACCOUNT_EXPIRY_LIB="$ROOT/account-expiry.sh" STATUS_NOTIF_LIB="$TMP/absent"
cat > "$TMP/bin/account-command" <<'MOCK'
#!/bin/bash
cmd=${0##*/}
u=${!#}
case "$cmd" in
 id|getent) grep -qxF "$u" "$TEST_STATE/users" ;;
 useradd) [[ ${FAIL_USERADD:-0} != 1 ]] || exit 1
     echo "$u" >> "$TEST_STATE/users"
     echo "$u:x:1200:1200::/home/$u:/bin/false" >> /etc/passwd
     echo "$u:\$fixture\$hash:20000:0:99999:7:::" >> /etc/shadow ;;
 userdel) [[ ${FAIL_USERDEL:-0} != 1 ]] || exit 1
     sed -i "/^$u$/d" "$TEST_STATE/users"
     sed -i "/^$u:/d" /etc/passwd /etc/shadow ;;
 usermod) if [[ $1 == -e ]]; then
     awk -F: -v OFS=: -v u="$u" -v e="$(date -d "$2" +%s)" '$1==u {$8=int(e/86400)} {print}' /etc/shadow > "$TEST_STATE/shadow-new"
     mv "$TEST_STATE/shadow-new" /etc/shadow
 fi ;;
 passwd) if [[ $1 == -S ]]; then echo "$u P 2026-01-01 0 99999 7 -1"; else cat >/dev/null; fi ;;
 chage) echo 'Account expires : 2030-01-01' ;;
 ps) exit 0 ;;
 *) exit 0 ;;
esac
MOCK
chmod +x "$TMP/bin/account-command"
for cmd in id getent useradd userdel passwd usermod chage ps systemctl loginctl clear menu sleep; do ln -s account-command "$TMP/bin/$cmd"; done
# The hook double verifies the real script has already created all 3 identities.
cat > "$TMP/package.sh" <<'LIB'
slowdns_register_package() {
    [[ ${FAIL_REGISTER:-0} != 1 ]] || return 1
    grep -qxF "$1" "$TEST_STATE/users" || return 1
    local p
    for p in vmess vless; do
        awk -v u="$1" -v id="$2" '$1==u && $2==id {ok=1} END {exit !ok}' "/etc/xray/limit/$p" || return 1
        grep -q "\"id\": \"$2\".*\"email\": \"$1\"" /etc/xray/config.json || return 1
    done
    for p in ssh vmess vless; do grep -qxF "$1 $p $3" /etc/expired-users.db || return 1; done
    printf '%s %s %s\n' "$@" >> "$TEST_STATE/registered"
}
slowdns_is_package() { awk -v u="$1" '$1==u {ok=1} END {exit !ok}' "$TEST_STATE/registered"; }
LIB
cat > "$TMP/package.py" <<'PY'
import os, sys
from pathlib import Path
p=Path(os.environ['TEST_STATE'])
a=sys.argv[1:]
with (p/'cli-calls').open('a') as f: f.write(' '.join(a)+'\n')
if a[0]=='is-locked': sys.exit(0 if (p/'locked').exists() else 1)
if a[0]=='forget':
    if os.environ.get('FAIL_FORGET')=='1': sys.exit(1)
    u=a[1]
    assert u not in (p/'users').read_text().splitlines(), 'forget before SSH deletion'
    assert not any(line.startswith(u+' ') for line in Path('/etc/expired-users.db').read_text().splitlines()), 'forget before DB deletion'
    for proto in ('vmess','vless'):
        assert not any(line.startswith(u+' ') for line in Path('/etc/xray/limit/'+proto).read_text().splitlines()), 'forget before Xray deletion'
    (p/'forgotten').write_text(u)
PY
reset_fixture() {
    : > "$TMP/users"; : > "$TMP/registered"; : > "$TMP/cli-calls"
    : > /etc/passwd; : > /etc/shadow; chmod 600 /etc/shadow
    rm -f "$TMP/locked" "$TMP/forgotten"
    mkdir -p /etc/slowdns/accounts
    rm -f /etc/slowdns/accounts/*.json
    : > /etc/expired-users.db; : > /etc/ssh/limit-user.conf
    printf '#vmess\n#vless\n' > /etc/xray/config.json
    : > /etc/xray/limit/vmess; : > /etc/xray/limit/vless
    mkdir -p "$TMP/slowdns"
    printf 'SLOWDNS_ENABLED="1"\nSLOWDNS_DOMAIN="vps.example.com"\nSLOWDNS_NS_DOMAIN="ns-vps.example.com"\n' > "$TMP/slowdns/slowdns.env"
    printf '%064d\n' 7 > "$TMP/slowdns/server.pub"
    export SLOWDNS_DIR="$TMP/slowdns" SLOWDNS_ENV_FILE="$TMP/slowdns/slowdns.env" SLOWDNS_KEY_FILE="$TMP/slowdns/server.pub"
}
fail() { echo "FAIL: $*" >&2; exit 1; }
case_name=${1:-create}
case "$case_name" in
 create)
    reset_fixture
    bash "$ROOT/api-modules/api-slowdns-create.sh" alice secret 1 0 1 > "$TMP/out"
    [[ $(wc -l < "$TMP/registered") == 1 ]] || fail 'API create did not register exactly once'
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["status"]=="success"' "$TMP/out"
    echo 'PASS: real API create registers complete three-protocol package'
    ;;
 create-failures)
    for mode in useradd register missing-config missing-vless invalid-user; do
        reset_fixture
        export FAIL_USERADD=0 FAIL_REGISTER=0
        raw_user=alice
        case "$mode" in
            useradd) export FAIL_USERADD=1 ;;
            register) export FAIL_REGISTER=1 ;;
            missing-config) rm /etc/xray/config.json ;;
            missing-vless) printf '#vmess\n' > /etc/xray/config.json ;;
            invalid-user) raw_user='../bad' ;;
        esac
        if bash "$ROOT/api-modules/api-slowdns-create.sh" "$raw_user" secret 1 0 1 > "$TMP/out"; then
            fail "API create reported success for $mode"
        fi
        [[ ! -s "$TMP/registered" ]] || fail "registered failed creation: $mode"
        ! grep -q '"status": "success"' "$TMP/out" || fail "success output for $mode"
        if [[ $mode == invalid-user ]]; then [[ ! -s "$TMP/users" ]] || fail 'invalid username created'; fi
    done
    echo 'PASS: API create rejects invalid/incomplete/failed provisioning and registry errors'
    ;;
 api-trial)
    reset_fixture
    bash "$ROOT/api-modules/api-slowdns-trial.sh" > "$TMP/out"
    [[ $(wc -l < "$TMP/registered") == 1 ]] || fail 'API trial did not register'
    read -r u uuid exp < "$TMP/registered"
    [[ $u == trialDNS* && $exp -ge $(date +%s) && $exp -le $(( $(date +%s) + 1800 )) ]] || fail 'trial identity/expiry mismatch'
    reset_fixture
    export FAIL_REGISTER=1
    if bash "$ROOT/api-modules/api-slowdns-trial.sh" > "$TMP/out"; then fail 'trial registry failure hidden'; fi
    export FAIL_REGISTER=0
    reset_fixture
    export FAIL_USERADD=1
    if bash "$ROOT/api-modules/api-slowdns-trial.sh" > "$TMP/out"; then fail 'trial useradd failure hidden'; fi
    [[ ! -s "$TMP/registered" ]] || fail 'registered failed trial'
    echo 'PASS: real API trial registers its precise 30-minute package, propagates failures'
    ;;
 terminal)
    for script in add-slowdns.sh trial-slowdns.sh; do
        reset_fixture
        if [[ $script == add-* ]]; then input=$'plain_terminal\nsecret\n1\n2\nx'; else input=$'17\nx'; fi
        printf '%s' "$input" | bash "$ROOT/$script" > "$TMP/out"
        [[ $(wc -l < "$TMP/registered") == 1 ]] || fail "$script did not register"
        read -r u uuid exp < "$TMP/registered"
        if [[ $script == add-* ]]; then
            [[ $u == plain_terminal ]] || fail 'terminal create unexpectedly renamed user'
        else
            [[ $u == trialDNS* && $exp -ge $(( $(date +%s) + 1015 )) && $exp -le $(( $(date +%s) + 1020 )) ]] || fail 'terminal trial lost requested 17-minute expiry'
        fi
        reset_fixture
        export FAIL_REGISTER=1
        if printf '%s' "$input" | bash "$ROOT/$script" > "$TMP/out"; then fail "$script registry failure hidden"; fi
        export FAIL_REGISTER=0
        reset_fixture
        export FAIL_USERADD=1
        if printf '%s' "$input" | bash "$ROOT/$script" > "$TMP/out"; then fail "$script failed create registered"; fi
        [[ ! -s "$TMP/registered" ]] || fail "$script registered failed create"
        export FAIL_USERADD=0
    done
    echo 'PASS: real terminal create and configurable-minute trial register only complete packages'
    ;;
 renew)
    for mode in known legacy locked invalid-user register-fail stale-registry; do
        reset_fixture
        u=plain_terminal
        printf '%s\n' "$u" > "$TMP/users"
        uuid=11111111-1111-1111-1111-111111111111
        exp=$(( $(date +%s) + 86400 ))
        for proto in ssh vmess vless; do echo "$u $proto $exp" >> /etc/expired-users.db; done
        for proto in vmess vless; do echo "$u $uuid 2030-01-01 0 0" >> "/etc/xray/limit/$proto"; done
        printf '#vms %s 2030-01-01\n},{"id": "%s","email": "%s"\n#vls %s 2030-01-01\n},{"id": "%s","email": "%s"\n' "$u" "$uuid" "$u" "$u" "$uuid" "$u" > /etc/xray/config.json
        [[ $mode == legacy || $mode == stale-registry ]] || echo "$u $uuid $exp" > "$TMP/registered"
        [[ $mode != stale-registry ]] || printf '{"stale":true}\n' > "/etc/slowdns/accounts/$u.json"
        [[ $mode != locked ]] || touch "$TMP/locked"
        [[ $mode != invalid-user ]] || u='../unsafe'
        [[ $mode != register-fail ]] || export FAIL_REGISTER=1
        cp /etc/expired-users.db "$TMP/before"
        if bash "$ROOT/api-modules/api-slowdns-renew.sh" "$u" 1 0 1 > "$TMP/out"; then rc=0; else rc=$?; fi
        case "$mode" in
            known) [[ $rc == 0 && $(wc -l < "$TMP/registered") == 2 ]] || fail 'renew did not refresh known registration' ;;
            legacy) [[ $rc == 0 && ! -s "$TMP/registered" ]] || fail 'legacy suffix/name account was auto registered' ;;
            locked|invalid-user|stale-registry) [[ $rc != 0 ]] || fail "$mode renewal allowed"; cmp /etc/expired-users.db "$TMP/before" || fail "$mode renew mutated expiry" ;;
            register-fail) [[ $rc != 0 ]] || fail 'renew registry failure hidden' ;;
        esac
        export FAIL_REGISTER=0
    done
    echo 'PASS: renewal refreshes known identity only; locked package stays locked and errors propagate'
    ;;
 delete)
    for mode in api terminal api-failed terminal-failed api-forget-failed invalid-user; do
        reset_fixture
        u=package_plain
        echo "$u" > "$TMP/users"
        for proto in ssh vmess vless; do echo "$u $proto 2000000000" >> /etc/expired-users.db; done
        for proto in vmess vless; do echo "$u uuid 2030-01-01 0 0" >> "/etc/xray/limit/$proto"; done
        printf '#vms %s 2030-01-01\n},{"id": "uuid","email": "%s"\n#vls %s 2030-01-01\n},{"id": "uuid","email": "%s"\n' "$u" "$u" "$u" "$u" > /etc/xray/config.json
        [[ $mode != *-failed || $mode == *forget* ]] || export FAIL_USERDEL=1
        [[ $mode != api-forget-failed ]] || export FAIL_FORGET=1
        [[ $mode != invalid-user ]] || u='../unsafe'
        if [[ $mode == terminal* ]]; then
            if printf '%s\nx' "$u" | bash "$ROOT/del-slowdns.sh" > "$TMP/out"; then rc=0; else rc=$?; fi
        else
            if bash "$ROOT/api-modules/api-slowdns-delete.sh" "$u" > "$TMP/out"; then rc=0; else rc=$?; fi
        fi
        case "$mode" in
            api|terminal) [[ $rc == 0 && -f "$TMP/forgotten" ]] || fail "$mode delete did not forget proven deletion" ;;
            *) [[ $rc != 0 && ! -f "$TMP/forgotten" ]] || fail "$mode falsely succeeded/forgot live identity" ;;
        esac
        export FAIL_USERDEL=0 FAIL_FORGET=0
    done
    echo 'PASS: real API/terminal delete forget only proven deletion, reject unsafe usernames and propagate failures'
    ;;
 install)
    # Overlay individual /usr directories: keep loaders, alternatives and tools.
    mkdir -p "$TMP"/{lib-upper,lib-work,bin-upper,bin-work,source}
    mount -t overlay overlay -o "lowerdir=/usr/lib,upperdir=$TMP/lib-upper,workdir=$TMP/lib-work" /usr/lib
    mount -t overlay overlay -o "lowerdir=/usr/bin,upperdir=$TMP/bin-upper,workdir=$TMP/bin-work" /usr/bin
    export FIXTURE_SOURCE="$TMP/source" WIRING_ROOT="$ROOT"
    for installer in setup.sh update.sh; do
        # Extract and execute actual installer functions, not a copied algorithm.
        python3 - "$ROOT/$installer" "$TMP/extracted.sh" <<'PY'
import re, sys
from pathlib import Path
s=Path(sys.argv[1]).read_text()
names=['install_slowdns_package_helpers']
if sys.argv[1].endswith('/setup.sh'): names += ['download_or_copy']
functions=[]
for name in names:
    m=re.search(r'^'+name+r'\(\) \{\n.*?^\}',s,re.M|re.S)
    assert m, 'mandatory installer function missing: '+name
    functions.append(m[0])
call=re.search(r'^install_slowdns_package_helpers\s*\|\| exit 1$',s,re.M)
assert call, 'mandatory installer call missing'
dependents=['tendang.sh','xray-iplock.sh','add-slowdns.sh','trial-slowdns.sh','del-slowdns.sh','api-slowdns-create.sh']
for dep in dependents:
    m=re.search(r'^(?:download_or_copy|update_local_script|update_api_module) "'+re.escape(dep)+r'"',s,re.M)
    if m: assert call.start()<m.start(), 'helper installed after '+dep
Path(sys.argv[2]).write_text('\n'.join(functions)+'\n')
PY
        for helper in slowdns-session-lock.py slowdns-session-evidence.py slowdns-account-lock.py slowdns-account-lock.sh; do
            [[ -s "$ROOT/$helper" ]] || fail "mandatory source missing: $helper"
            cp "$ROOT/$helper" "$TMP/source/$helper"
        done
        for state in off on; do
            rm -f /etc/cron.d/tendang /etc/cron.d/slowdns-session-lock
            [[ $state == off ]] || printf 'operator schedule\n' > /etc/cron.d/tendang
            bash -c '
                set -euo pipefail
                source "$1"
                repo_url=fixture REPO=fixture RED= GREEN= NC=
                download_with_retry() {
                    local name=${1%%\?*}; name=${name##*/}
                    [[ ${FAIL_HELPER:-} != "$name" ]] || return 1
                    cp "$FIXTURE_SOURCE/$name" "$2"
                }
                install_slowdns_package_helpers
            ' bash "$TMP/extracted.sh"
            for helper in slowdns-session-lock.py slowdns-session-evidence.py slowdns-account-lock.py slowdns-account-lock.sh; do
                cmp "$ROOT/$helper" "/usr/lib/$helper" || fail "$installer installed wrong bytes: $helper"
            done
            [[ $(stat -c %a /etc/cron.d/slowdns-session-lock) == 644 ]] || fail 'collector cron permissions'
            grep -qxF '* * * * * root /usr/bin/python3 /usr/lib/slowdns-session-lock.py' /etc/cron.d/slowdns-session-lock || fail 'missing first collector tick'
            grep -qxF '* * * * * root sleep 30 && /usr/bin/python3 /usr/lib/slowdns-session-lock.py' /etc/cron.d/slowdns-session-lock || fail 'missing second collector tick'
            if [[ $state == off ]]; then [[ ! -e /etc/cron.d/tendang ]] || fail "$installer enabled disabled AutoKill"; else grep -qxF 'operator schedule' /etc/cron.d/tendang || fail "$installer changed operator schedule"; fi
        done
        if FAIL_HELPER=slowdns-session-evidence.py bash -c '
            source "$1"
            repo_url=fixture REPO=fixture RED= GREEN= NC=
            download_with_retry() { local name=${1%%\?*}; name=${name##*/}; [[ $FAIL_HELPER != "$name" ]] && cp "$FIXTURE_SOURCE/$name" "$2"; }
            install_slowdns_package_helpers
        ' bash "$TMP/extracted.sh"; then fail "$installer hid required helper failure"; fi
    done
    echo 'PASS: actual setup/update helper distribution, mandatory failures, both collector ticks and AutoKill OFF preservation'
    ;;
 actual-helper)
    export SLOWDNS_ACCOUNT_LOCK_LIB="$ROOT/slowdns-account-lock.sh" SLOWDNS_ACCOUNT_LOCK_HELPER="$ROOT/slowdns-account-lock.py" SLOWDNS_ACCOUNT_LOCK_CLI="$ROOT/slowdns-account-lock.py"
    export SLOWDNS_ACCOUNTS_DIR=/etc/slowdns/accounts SLOWDNS_LOCK_STATE_DIR="$TMP/real-locks" SLOWDNS_LOCK_LOG="$TMP/audit"
    for script in api-modules/api-slowdns-create.sh api-modules/api-slowdns-trial.sh add-slowdns.sh trial-slowdns.sh; do
        reset_fixture
        rm -rf /etc/slowdns/accounts "$TMP/real-locks"
        printf '{"inbounds":[{"settings":{"clients":[{"id":"base","email":"base"\n#vmess\n}]}},{"settings":{"clients":[{"id":"base","email":"base"\n#vless\n}]}}]}\n' > /etc/xray/config.json
        case "$script" in
            api-modules/api-slowdns-create.sh) bash "$ROOT/$script" alice secret 2 0 1 > "$TMP/out" ;;
            api-modules/api-slowdns-trial.sh) bash "$ROOT/$script" > "$TMP/out" ;;
            add-slowdns.sh) printf 'plain_terminal\nsecret\n1\n2\nx' | bash "$ROOT/$script" > "$TMP/out" ;;
            trial-slowdns.sh) printf '17\nx' | bash "$ROOT/$script" > "$TMP/out" ;;
        esac
        u=$(awk 'NR==1 {print $1}' /etc/expired-users.db)
        [[ -f "/etc/slowdns/accounts/$u.json" ]] || fail "actual helper rejected $script"
        python3 -c 'import json,pathlib; s=pathlib.Path("/etc/xray/config.json").read_text(); json.loads("\n".join(x for x in s.splitlines() if not x.lstrip().startswith("#")))'
        bash "$ROOT/api-modules/api-slowdns-delete.sh" "$u" > "$TMP/delete-out"
        [[ ! -e "/etc/slowdns/accounts/$u.json" ]] || fail 'actual helper registry not forgotten'
    done
    reset_fixture
    rm -rf /etc/slowdns/accounts "$TMP/real-locks"
    printf '{"inbounds":[{"settings":{"clients":[{"id":"base","email":"base"\n#vmess\n}]}},{"settings":{"clients":[{"id":"base","email":"base"\n#vless\n}]}}]}\n' > /etc/xray/config.json
    bash "$ROOT/api-modules/api-slowdns-create.sh" alice secret 2 0 1 > "$TMP/out"
    u=$(awk 'NR==1 {print $1}' /etc/expired-users.db)
    cp "/etc/slowdns/accounts/$u.json" "$TMP/registration-before"
    bash "$ROOT/api-modules/api-slowdns-renew.sh" "$u" 1 0 1 > "$TMP/renew-out"
    python3 - "$TMP/registration-before" "/etc/slowdns/accounts/$u.json" <<'PY'
import json,sys
old,new=[json.load(open(p)) for p in sys.argv[1:]]
assert old['registration_id']==new['registration_id'], 'renew replaced package registration identity'
assert new['expiry_epoch']>old['expiry_epoch'], 'renew did not advance registry expiry'
PY
    python3 "$ROOT/slowdns-account-lock.py" is-package "$u" > /dev/null || fail 'renew left registration unusable'
    cp /etc/expired-users.db "$TMP/before"
    cp "/etc/slowdns/accounts/$u.json" "$TMP/registration-before"
    python3 - "$TMP/real-locks/$u.json" <<'PY'
import json,os,sys
p=sys.argv[1]
with open(p,"w") as f: json.dump({"schema":1,"owner":"slowdns-account-lock/v1","username":os.path.basename(p)[:-5],"until_epoch":2000000000,"blocks":[],"phase":"preparing"},f)
os.chmod(p,0o600)
PY
    if bash "$ROOT/api-modules/api-slowdns-renew.sh" "$u" 1 0 1 > "$TMP/renew-out"; then fail 'pending package lock was renewed'; fi
    cmp /etc/expired-users.db "$TMP/before" || fail 'pending lock renewal changed canonical expiry'
    cmp "/etc/slowdns/accounts/$u.json" "$TMP/registration-before" || fail 'pending lock renewal changed registry'
    echo 'PASS: four real provisioning entrypoints execute actual registry helper, renew identity and forget lifecycle'
    ;;
 renew-busy)
    reset_fixture
    echo busy > "$TMP/users"
    echo 'busy ssh 2000000000' > /etc/expired-users.db
    cp /etc/expired-users.db "$TMP/before"
    exec 8>/run/xray-iplock.lock
    flock -x 8
    for script in api-modules/api-slowdns-renew.sh api-modules/api-slowdns-delete.sh api-modules/api-slowdns-create.sh api-modules/api-slowdns-trial.sh add-slowdns.sh trial-slowdns.sh del-slowdns.sh; do
        if printf 'free_user\nsecret\n1\n2\nx' | bash "$ROOT/$script" busy 1 0 1 > "$TMP/out"; then fail "$script ignored shared lifecycle mutex"; fi
        cmp /etc/expired-users.db "$TMP/before" || fail "contending $script mutated database"
    done
    echo 'PASS: all seven lifecycle entrypoints refuse shared lock contention before mutations'
    ;;
 *) fail "unknown case $case_name" ;;
esac
