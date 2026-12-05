"""Run real renewal modules in a disposable, private mount namespace."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
NOW = 1796267700  # 2026-12-03 10:15 WIB
OLD = 1796888220  # 2026-12-10 14:37 WIB
TARGET = OLD + 30 * 86400


def test_api():
    with tempfile.TemporaryDirectory(prefix='renewal-') as tmp:
        base = Path(tmp)
        for d in ('etc/xray/limit', 'etc/ssh', 'usr/lib', 'usr/local/bin', 'root', 'run', 'bin'):
            (base / d).mkdir(parents=True, exist_ok=True)
        (base / 'etc/xray/domain').write_text('vpn.example.com\n')
        (base / 'root/log-install.txt').write_text('SSH Websocket : 80\nSSH SSL Websocket : 443\nStunnel5 : 447\n')
        for lib in ('account-expiry.sh', 'xray-paths.sh', 'xray-account-detail.sh'):
            if (ROOT / lib).exists():
                (base / 'usr/lib' / lib).write_bytes((ROOT / lib).read_bytes())
        mocks = {
            'id': '[[ "$1" == -u ]] && echo 1001; exit 0',
            'passwd': '[[ "$1" == -S ]] && echo "$2 P"; exit 0',
            'chage': 'echo "Account expires : Dec 10, 2026"',
            'usermod': 'printf "%s\\n" "$*" >> "$FIXTURE/actions"; exit "${USERMOD_RC:-0}"',
            'systemctl': 'exit 0',
            'curl': 'echo 192.0.2.1',
            'date': f'if [[ "$#" == 1 && "$1" == +%s ]]; then echo {NOW}; else /usr/bin/date "$@"; fi',
        }
        (base / 'bin/awk').symlink_to('/usr/bin/mawk')
        for name, body in mocks.items():
            f = base / 'bin' / name
            f.write_text('#!/bin/bash\n' + body + '\n')
            f.chmod(0o755)
        xray = base / 'usr/local/bin/xray'
        xray.write_text('#!/bin/bash\nexit 0\n')
        xray.chmod(0o755)
        # Private mounts isolate hardcoded account state and lock/log paths.
        # Overlay /root rather than hiding it: repository and fixture live there.
        runner = '''set -e
mount --make-rprivate /
mount -t tmpfs tmpfs /mnt
mount --bind "$FIXTURE/etc" /etc
mount --bind "$FIXTURE/run" /run
mount --bind "$FIXTURE/usr/local/bin" /usr/local/bin
mkdir -p /mnt/root-lower /mnt/root-upper /mnt/root-work
mount --bind /root /mnt/root-lower
mount -t overlay overlay -o lowerdir=/mnt/root-lower,upperdir=/mnt/root-upper,workdir=/mnt/root-work /root
mount -t tmpfs tmpfs /tmp
exec /bin/bash "$@"
'''
        def run_module(module, args, extra=None):
            env = os.environ | {'FIXTURE': tmp, 'PATH': f'{base}/bin:' + os.environ['PATH'], 'TZ': 'Asia/Jakarta', 'STATUS_NOTIF_LIB': '/nonexistent',
                                'SLOWDNS_ACCOUNT_LOCK_LIB': str(ROOT / 'slowdns-account-lock.sh'),
                                'SLOWDNS_ACCOUNT_LOCK_HELPER': str(ROOT / 'slowdns-account-lock.py'),
                                'SLOWDNS_ACCOUNT_LOCK_CLI': str(ROOT / 'slowdns-account-lock.py'),
                                'SLOWDNS_ACCOUNTS_DIR': str(base / 'etc/slowdns/accounts'),
                                'SLOWDNS_LOCK_STATE_DIR': str(base / 'run/package-locks')}
            env.update(extra or {})
            # Ubuntu merged-/usr: binding /usr/lib must not hide lib dependencies.
            command = ['unshare', '-m', 'bash', '-c', runner, '_', str(ROOT / module), *map(str, args)]
            return subprocess.run(command, env=env, capture_output=True, text=True)
        def reset(epoch: int | str = OLD):
            (base / 'etc/expired-users.db').write_text(''.join(f'alice {p} {epoch}\n' for p in ('ssh', 'vmess', 'vless', 'trojan')))
            (base / 'etc/xray/config.json').write_text(''.join(f'{m}\n{tag} alice 2026-12-10\n}},{{"id": "fixture-uuid","email": "alice"\n' for m, tag in (('#vmess','#vms'),('#vmessgrpc','#vmsg'),('#vless','#vls'),('#vlessgrpc','#vlsg'),('#trojanws','#tr'),('#trojangrpc','#trg'))))
            for p in ('vmess', 'vless', 'trojan'):
                for prefix in ('', 'lock-', 'iplock-', 'ip-', 'lastunlock-', 'warn-', 'usage-'):
                    (base / f'etc/xray/limit/{prefix}{p}').write_text(f'alice fixture-uuid 2026-12-10 200 0\n' if not prefix else '')
        # Use ACCOUNT_EXPIRY_LIB override for the shared helper; legacy libraries
        # are patched in a scratch copy, never installed on the host.
        copies = base / 'scripts'
        copies.mkdir()
        for f in [*(ROOT / 'api-modules').glob('*.sh'), ROOT / 'renew-slowdns.sh']:
            text = f.read_text().replace('/usr/lib/xray-paths.sh', str(base / 'usr/lib/xray-paths.sh')).replace('/usr/lib/xray-account-detail.sh', str(base / 'usr/lib/xray-account-detail.sh'))
            (copies / f.name).write_text(text)
        original_run = run_module
        def run(module, args, extra=None):
            return original_run(str(copies / Path(module).name), args, {'ACCOUNT_EXPIRY_LIB': str(base / 'usr/lib/account-expiry.sh')} | (extra or {}))
        cases = [('ssh', ['alice', 30, 0, 1]), ('slowdns', ['alice', 30, 0, 1])] + [(p, [p, 'alice', 30, 200]) for p in ('vmess','vless','trojan')]
        for p, args in cases:
            reset()
            kind = 'xray' if p in ('vmess','vless','trojan') else p
            result = run(f'api-modules/api-{kind}-renew.sh', args)
            assert result.returncode == 0, (p, result.stdout, result.stderr)
            rows = (base / 'etc/expired-users.db').read_text().splitlines()
            expected_protocols = ('ssh','vmess','vless') if p == 'slowdns' else ('ssh' if p == 'ssh' else p,)
            for proto in expected_protocols:
                actual = [r.split()[2] for r in rows if r.startswith(f'alice {proto} ')]
                assert actual == [str(TARGET)], f'{p}: expiry lost precision: {actual}; expected {TARGET}'
            if p == 'slowdns':
                assert not list((base / 'etc/slowdns/accounts').glob('*.json')), 'legacy renewal must not adopt an unregistered user'
            data = json.loads(result.stdout)['data']
            assert data['expired'] == '2027-01-09'
            assert data['expired_timestamp'] == TARGET, (p, data)
            assert data['expired_at'] == '2027-01-09T14:37:00+07:00'
            assert '14:37' in data['expired_display']
            status = run(f'api-modules/api-{kind}-status.sh', [p, 'alice'] if kind == 'xray' else ['alice'])
            assert status.returncode == 0, status.stderr
            assert json.loads(status.stdout)['data']['expired_timestamp'] == TARGET
            print(f'PASS: {p} real API renew + status preserves timestamp')
        # Relative extensions, absolute API dates, legacy DB and trial conversion.
        for proto, args in cases:
            kind = 'xray' if proto in ('vmess', 'vless', 'trojan') else proto
            duration_idx = 2 if kind == 'xray' else 1
            for label, old, duration, expected in (
                ('expired', NOW-3600, 2, NOW+2*86400),
                ('trial conversion', NOW+600, 2, NOW+600+2*86400),
                ('legacy datetime', '2026-12-10 14:37:00', 30, TARGET),
                ('absolute seconds', OLD, TARGET+123, TARGET+123),
                ('absolute millis', OLD, (TARGET+123)*1000, TARGET+123),
                ('absolute datetime', OLD, '2027-01-09 15:48:00', TARGET+4260),
            ):
                reset(old)
                values = args.copy(); values[duration_idx] = duration
                result = run(f'api-{kind}-renew.sh', values)
                assert result.returncode == 0, (proto, label, result.stdout, result.stderr)
                assert json.loads(result.stdout)['data']['expired_timestamp'] == expected, (proto, label, result.stdout)
            reset()
            for i in range(2):
                result = run(f'api-{kind}-renew.sh', args)
                assert json.loads(result.stdout)['data']['expired_timestamp'] == OLD + (i+1)*30*86400
            reset()
            for bad in ('0', '-1', 'not-a-date', '10000000000000000000000000'):
                values = args.copy(); values[duration_idx] = bad
                result = run(f'api-{kind}-renew.sh', values)
                assert result.returncode != 0, (proto, bad, result.stdout)
                assert f'alice {"ssh" if kind != "xray" else proto} {OLD}' in (base/'etc/expired-users.db').read_text()
            for lock in ('lock-', 'iplock-') if kind == 'xray' else ():
                reset()
                (base/f'etc/xray/limit/{lock}{proto}').write_text('alice fixture-uuid 2026-12-10 200 0\n')
                (base/f'etc/xray/limit/{proto}').write_text('')
                result = run(f'api-{kind}-renew.sh', args)
                assert result.returncode == 0, result.stderr
                assert json.loads(result.stdout)['data']['expired_timestamp'] == TARGET
                assert 'alice' not in (base/f'etc/xray/limit/{lock}{proto}').read_text()
            reset()
            (base/'etc/expired-users.db').write_text('')
            result=run(f'api-{kind}-renew.sh', args)
            fallback_epoch=1796835600  # 10 Dec 2026, 00:00 WIB (date-only legacy)
            assert json.loads(result.stdout)['data']['expired_timestamp'] == fallback_epoch+30*86400
            print(f'PASS: {proto} expired/trial/legacy/absolute/repeated/invalid/fallback/locked cases')
        # SlowDNS renewal updates active and locked marker dates together.
        reset()
        result=run('api-slowdns-renew.sh', ['alice',30,0,1])
        config=(base/'etc/xray/config.json').read_text()
        for marker in ('#vms', '#vmsg', '#vls', '#vlsg'):
            assert f'{marker} alice 2027-01-09' in config, marker
        reset()
        failed = run('api-modules/api-ssh-renew.sh', ['alice',30,0,1], {'USERMOD_RC':'1'})
        assert json.loads(failed.stdout)['status'] == 'error'
        assert f'alice ssh {OLD}' in (base/'etc/expired-users.db').read_text()
        print('PASS: failed usermod does not report success or change DB')
        # Enforcement must ignore the old deadline and delete only at the new one.
        for clock, deleted in ((OLD+60, False), (TARGET-1, False), (TARGET, True)):
            reset(TARGET)
            xp = copies/'xp.sh'
            xp.write_text((ROOT/'xp.sh').read_text())
            date_mock = base/'bin/date'
            date_mock.write_text(f'#!/bin/bash\nif [[ "$#" == 1 && "$1" == +%s ]]; then echo {clock}; else /usr/bin/date "$@"; fi\n')
            userdel = base/'bin/userdel'
            userdel.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$FIXTURE/deleted"\n'); userdel.chmod(0o755)
            for cmd in ('loginctl', 'ps'):
                mock=base/'bin'/cmd; mock.write_text('#!/bin/bash\nexit 0\n'); mock.chmod(0o755)
            result=original_run(str(xp), [])
            assert result.returncode == 0, result.stderr
            rows=(base/'etc/expired-users.db').read_text()
            assert ('alice ssh' not in rows) == deleted, (clock, rows, result.stdout)
        date_mock.write_text(f'#!/bin/bash\nif [[ "$#" == 1 && "$1" == +%s ]]; then echo {NOW}; else /usr/bin/date "$@"; fi\n')
        print('PASS: real xp sweeper respects new epoch at old deadline, before and at expiry')
        reset()
        slowdns_terminal = run('renew-slowdns.sh', ['alice', 30], {'SLOWDNS_RENEW_MODULE': str(copies/'api-slowdns-renew.sh')})
        assert slowdns_terminal.returncode == 0, slowdns_terminal.stderr
        assert '14:37' in slowdns_terminal.stdout
        rows = (base/'etc/expired-users.db').read_text()
        for proto in ('ssh', 'vmess', 'vless'):
            assert f'alice {proto} {TARGET}' in rows
        print('PASS: SlowDNS terminal synchronizes all three protocols')
        # Exercise actual interactive renewal functions with fixture input.
        (base/'etc/passwd').write_text('alice:x:1001:1001::/nonexistent:/bin/false\n')
        for kind in ('ssh','vmess','vless','trojan'):
            reset()
            text = (ROOT / f'menu-{kind}.sh').read_text()
            marker = 'function renew(){' if kind == 'ssh' else 'function renewws(){'
            start = text.index(marker)
            end = text.index('\nfunction ', start + len(marker))
            fragment = text[start:end]
            script = copies / f'menu-{kind}.sh'
            script.write_text('''#!/bin/bash
. "$ACCOUNT_EXPIRY_LIB"
clear() { :; }; menu() { :; }
_ssh_ui_box_header() { :; }; _ssh_ui_box_footer() { :; }; _ssh_ui_divider() { :; }
_xray_ui_box_header() { :; }; _xray_ui_box_footer() { :; }; _xray_ui_divider() { :; }
format_ssh_exp() { echo fixture; }
xray_resolve_ip_limit() { echo 1; }
''' + fragment + ('\nrenew\n' if kind == 'ssh' else '\nrenewws\n'))
            env = {'ACCOUNT_EXPIRY_LIB': str(base/'usr/lib/account-expiry.sh')}
            # run_module uses stdin inherited: wrap the function call with fixture reads.
            script.write_text(script.read_text().rsplit('\n', 2)[0] + ('\nrenew' if kind == 'ssh' else '\nrenewws') + " <<'INPUT'\nalice\n30\n200\nx\nINPUT\n")
            result = original_run(str(script), [], env)
            assert result.returncode == 0, (kind, result.stderr)
            proto = kind
            actual = [r.split()[2] for r in (base/'etc/expired-users.db').read_text().splitlines() if r.startswith(f'alice {proto} ')]
            assert actual == [str(TARGET)], f'{kind} terminal left old expiry: {actual}'
            assert '14:37' in result.stdout, (kind, result.stdout)
            print(f'PASS: {kind} real terminal renew stores and displays time')

if __name__ == '__main__':
    test_api()
